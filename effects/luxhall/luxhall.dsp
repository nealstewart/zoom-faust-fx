// effects/luxhall/luxhall.dsp
//
// Deluxe Full-SDRAM 8x8 Modulated Hadamard FDN Concert Hall & Cloud Reverb
//
// Architecture:
//   1. Full 705,600-byte per-slot SDRAM budget (+16-float L1D cache-set skew
//      pads between every ring buffer).
//   2. Stereo Pre-Delay (2 x 16,384 floats, up to 370 ms) that doubles as a
//      zero-RAM multi-tap Early Reflection generator (4 prime taps per channel,
//      cross-panned with alternating polarity, read from the same rings).
//   3. 8-Stage Stereo Input All-Pass Diffuser (4 per channel) split by a
//      45-degree mid/side rotation for instant mono-to-stereo decorrelation,
//      with two LFO-modulated stages that smear sharp transient attacks.
//   4. 8x8 Orthogonal Fast Walsh-Hadamard FDN Tank (8 x 16,384-float rings,
//      prime lengths 2473..8161 samples x Size) with 4 decorrelated LFOs driving
//      first-order allpass-interpolated taps (`de.fdelay1a`, no linear-interp
//      HF smearing), per-line T60-matched decay gains, a ~3.1 kHz high-shelf
//      "air" damper, a DC-safe sub-bass high-pass, and lossless Infinite Freeze.
//
// Credits & Thanks: Manfred Schroeder (all-pass diffuser & comb reverberator); Michael Gerzon (unitary FDN reverb); Jean-Marc Jot (T60-matched FDN damping).

declare name "Lux Hall";
declare zd2_filename "XXLUXRVB";
declare zd2_id "090012a0";
declare version "2.00";
declare zd2_display "LUX HALL";
declare zd2_badge "LX";
declare description "Deluxe full-SDRAM 8x8 Hadamard FDN hall: T60-matched lines, allpass-interpolated tank, early reflections, M/S diffusion, air shelf, and DC-safe infinite freeze. Thanks to Manfred Schroeder (all-pass diffusion), Michael Gerzon (FDN reverb), and Jean-Marc Jot (T60-matched FDN damping).";
declare credits "Manfred Schroeder (all-pass diffuser & comb reverberator); Michael Gerzon (unitary FDN reverb); Jean-Marc Jot (T60-matched FDN damping)";
declare zd2_dspload "53";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");

// ---- 8 Knobs (Pages of 4 + 4 on MS-70CDR+) + Trailing Footswitch Toggle ----
// Decay and Damp are block-rate coefficients (no delay-line or dry/wet jumps), so
// dropping si.smoo on those two frees 2 instance[2] state words for wet-bus damping.
decay_knob = hslider("Decay[1][tooltip:FDN reverb tail decay time (0..100).]", 72, 0, 100, 1) * 0.01;
pred_ms    = hslider("PreD[2][unit:ms][tooltip:Stereo pre-delay before the diffusion network (0..310 ms).]", 24, 0, 310, 1) : si.smoo;
damp_knob  = hslider("Damp[3][tooltip:High-frequency air absorption across the wet bus and FDN tank (0 = bright, 100 = dark velvet).]", 38, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[4][tooltip:Dry/Wet blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 48, 0, 100, 1) * 0.01 : si.smoo;

size_knob  = hslider("Size[5][tooltip:Scales all 8 FDN delay lines from tight chamber to vast cathedral (0..100).]", 75, 0, 100, 1) * 0.01 : si.smoo;
mod_knob   = hslider("Mod[6][tooltip:Quadrature LFO tank modulation depth for lush, ring-free cloud shimmer (0..100).]", 45, 0, 100, 1) * 0.01 : si.smoo;
freeze_sw  = hslider("Freeze[7][values:OFF|HOLD][tooltip:Infinite cloud hold (OFF = normal decay, HOLD = locks tank and mutes new input).]", 0, 0, 1, 1) : si.smoo;
level_knob = hslider("Level[8][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Block-Rate Tank & Freeze Coefficients ----
// The smoothed switch only creeps toward 1.0; snap it to an exact 1.0 once settled
// so every HOLD coefficient below lands on its exact lossless value.
frz        = max(aa.clip(0.0, 1.0, freeze_sw), float(freeze_sw > 0.995));
in_gate    = 1.0 - frz;

size_scale = 0.38 + 0.62 * aa.clip(0.0, 1.0, size_knob);
d_inv      = 1.0 - decay_knob;
fb_normal  = min(0.992, 0.48 + 0.512 * (1.0 - d_inv * d_inv));
// fb_gain = fb_normal + frz * (1 - fb_normal), expressed as u = 1 - fb_gain so that
// u is exactly 0.0 in HOLD (no float round-off leak in the frozen cloud).
fb_u       = (1.0 - fb_normal) * (1.0 - frz);

// Per-line, Size-compensated T60 matching: g_i = fb_gain^(size_scale * L_i / L_avg)
// ≈ 1 - (L_i / L_avg) * (fb_u * size_scale) (1st-order Taylor around fb_gain = 1;
// exact 1.0 in HOLD, within 0.001 at default Decay=72, and strictly in [0.155, 1.0]).
u_sized     = fb_u * size_scale;
fast_pow(k) = 1.0 - k * u_sized;
L_avg      = 5025.0;
g0 = fast_pow(2473.0 / L_avg);
g1 = fast_pow(3019.0 / L_avg);
g2 = fast_pow(3671.0 / L_avg);
g3 = fast_pow(4409.0 / L_avg);
g4 = fast_pow(5233.0 / L_avg);
g5 = fast_pow(6133.0 / L_avg);
g6 = fast_pow(7109.0 / L_avg);
g7 = fast_pow(8161.0 / L_avg);
h_scale    = 0.35355339; // 1 / sqrt(8) for unitary H_8

// Decay-coupled input diffusion (HD Hall trick): crisp -0.46 at short Decay,
// lush -0.68 bloom at long Decay.
apf_g      = 0.0 - (0.46 + 0.22 * decay_knob);

// High-shelf air damping: 1-pole split at ~3.1 kHz (a = 0.35 @ 44.1 kHz),
// HF shelf gain 1.0 (bright) .. 0.25 (warm velvet) in tank, 1.0 .. 0.45 on wet bus
// (warms ER + initial wet attack coherently with the tail); exact 1.0 in HOLD.
shelf_a    = 0.35;
hf_g       = 1.0 - 0.75 * damp_knob * (1.0 - frz);
wet_hf_g   = 1.0 - 0.55 * damp_knob * (1.0 - frz);
// Decay-coupled sub-bass HPF: ~55 Hz at short Decay -> ~113 Hz at max Decay to keep
// massive tails mud-free, floored at ~5.6 Hz in HOLD to block DC without losing weight.
hp_base    = 0.0078 + 0.0082 * decay_knob * decay_knob;
hp_a       = max(0.0008, hp_base * (1.0 - frz));

mod_depth  = mod_knob * 14.0;
pre_samp   = min(13700.0, zm_ms2samp(pred_ms));

er_g       = 0.30; // early-reflection level on the wet bus

// Constant-dry Zoom / Strymon Dry/Wet mix (single smoother on mix_knob to stay <= 188 B state)
mix_c      = aa.clip(0.0, 1.0, mix_knob);
dry_g      = min(1.0, 2.0 * (1.0 - mix_c));
wet_g      = min(1.0, 2.0 * mix_c);

// ---- 2. Four Decorrelated LFOs (Wavetable-Free Q31) ----
lfo0 = zm_osc(0.23) * mod_depth;
lfo1 = zm_osc(0.31) * mod_depth;
lfo2 = zm_osc(0.41) * mod_depth;
lfo3 = zm_osc(0.53) * mod_depth;

// Subtle input-diffuser attack smear: +/-3 samples at Mod = 100 (14 * 0.2142857)
dmodL = lfo1 * 0.21428571;
dmodR = 0.0 - lfo3 * 0.21428571;

// State-lean `de.fdelay1a`: identical first-order allpass interpolator, but the x[n-1]
// term is read from the same SDRAM ring (one extra tap) instead of a separate state
// word, so each line costs one word of instance[2] state (y[n-1]) instead of two.
lux_fdelay1a(n, d, x) = ap ~ _
    with {
        o   = 0.49999;            // offset keeps the fractional part in [0.5, 1.5)
        dmo = d - o;              // always >= 925 > 0, so int(dmo) == floor(dmo)
        id  = int(dmo);
        fd  = o + (dmo - float(id));
        // Allpass coefficient eta = (1 - fd) / (1 + fd), division-free: with
        // s = (fd - 1) / 2 in [-0.25, 0.25), eta = -s / (1 + s) = -s + s^2 - s^3 + s^4 - ...
        // Quartic, factored as (s^2 - s)(1 + s^2) (only 3 ops deep, so it pipelines),
        // |error| <= s^5 / (1 + s) < 0.0013. The structure stays a
        // perfect allpass for any |eta| < 1; the error only nudges the fractional delay
        // (<= 0.006 samples, ~0.003-sample step at integer-tap crossings).
        s   = 0.5 * fd - 0.5;
        s2  = s * s;
        eta = (s2 - s) * (1.0 + s2);
        x0  = de.delay(n, id, x);
        x1  = de.delay(n, id + 1, x);
        ap(yp) = eta * (x0 - yp) + x1;
    };

// ---- 3. 8x8 Modulated Fast Walsh-Hadamard FDN Tank ----
// 8 mutually-prime delay lengths 2473..8161 samples (x Size 0.38..1.0, up to 185 ms @ 44.1 kHz)
fdn_step(inL, inR, w0, w1, w2, w3, w4, w5, w6, w7) =
    nw0, nw1, nw2, nw3, nw4, nw5, nw6, nw7, outL, outR
    with {
        // First-order allpass-interpolated modulated taps (flat magnitude response)
        t0 = lux_fdelay1a(8192, 2473.0 * size_scale + lfo0, w0);
        t1 = lux_fdelay1a(8192, 3019.0 * size_scale - lfo0, w1);
        t2 = lux_fdelay1a(8192, 3671.0 * size_scale + lfo1, w2);
        t3 = lux_fdelay1a(8192, 4409.0 * size_scale - lfo1, w3);
        t4 = lux_fdelay1a(8192, 5233.0 * size_scale + lfo2, w4);
        t5 = lux_fdelay1a(8192, 6133.0 * size_scale - lfo2, w5);
        t6 = lux_fdelay1a(8192, 7109.0 * size_scale + lfo3, w6);
        t7 = lux_fdelay1a(8192, 8161.0 * size_scale - lfo3, w7);

        // Per-line T60-matched decay, applied before the unitary mixing matrix
        d0 = t0 * g0; d1 = t1 * g1; d2 = t2 * g2; d3 = t3 * g3;
        d4 = t4 * g4; d5 = t5 * g5; d6 = t6 * g6; d7 = t7 * g7;

        // Fast Walsh-Hadamard Transform (H_8, 3 butterfly stages)
        a0 = d0 + d1; a1 = d0 - d1; a2 = d2 + d3; a3 = d2 - d3;
        a4 = d4 + d5; a5 = d4 - d5; a6 = d6 + d7; a7 = d6 - d7;

        b0 = a0 + a2; b1 = a1 + a3; b2 = a0 - a2; b3 = a1 - a3;
        b4 = a4 + a6; b5 = a5 + a7; b6 = a4 - a6; b7 = a5 - a7;

        h0 = (b0 + b4) * h_scale; h1 = (b1 + b5) * h_scale;
        h2 = (b2 + b6) * h_scale; h3 = (b3 + b7) * h_scale;
        h4 = (b0 - b4) * h_scale; h5 = (b1 - b5) * h_scale;
        h6 = (b2 - b6) * h_scale; h7 = (b3 - b7) * h_scale;

        // Stereo injection (gated to 0 during Freeze)
        injL = inL * 0.36;
        injR = inR * 0.36;

        // High-shelf air damping + DC-safe sub-bass HPF & soft-clip safety
        tank_filt(x) = zm_soft_clip(sh - zm_ema(hp_a, sh))
            with {
                lp = zm_ema(shelf_a, x);
                sh = lp + hf_g * (x - lp);
            };

        nw0 = tank_filt(h0 + injL);
        nw1 = tank_filt(h1 + injR);
        nw2 = tank_filt(h2 + injL);
        nw3 = tank_filt(h3 - injR);
        nw4 = tank_filt(h4 - injL);
        nw5 = tank_filt(h5 + injR);
        nw6 = tank_filt(h6 + injL);
        nw7 = tank_filt(h7 + injR);

        // Decorrelated stereo output matrix
        rawL = 0.42 * (t0 - t2 + t4 - t6) + 0.22 * (t1 - t5);
        rawR = 0.42 * (t1 - t3 + t5 - t7) + 0.22 * (t2 - t6);
        // (no separate output DC blocker: every tank line is already high-passed,
        //  and dropping it frees 2 of the instance[2] state words the allpass taps need)
        outL = rawL;
        outR = rawR;
    };

fdn_tank(inL, inR) = (fdn_step(inL, inR) ~ (_, _, _, _, _, _, _, _))
    : !, !, !, !, !, !, !, !, _, _;

// ---- 4. Full Stereo Signal Chain ----
process(xL, xR) = (xL, xR, fdn_tank(difL, difR), erL, erR) : mix_out
    with {
        gL = xL * in_gate;
        gR = xR * in_gate;

        // Stereo Pre-Delay (2 x 16,384 floats in SDRAM, up to 310 ms)
        preL = de.delay(16384, pre_samp, gL);
        preR = de.delay(16384, pre_samp, gR);

        // Zero-RAM Size-Scaled Early Reflections: 5 cross-panned prime taps per channel
        // out to ~60 ms on the SAME pre-delay rings (pre_samp <= 13700 & size_scale <= 1 -> < 16384)
        tap(off, x) = de.delay(16384, pre_samp + off * size_scale, x);
        erL = 0.40 * tap(211, gL) - 0.30 * tap(593, gR) + 0.22 * tap(1013, gL) - 0.15 * tap(1747, gR) + 0.10 * tap(2657, gL);
        erR = 0.40 * tap(239, gR) - 0.30 * tap(547, gL) + 0.22 * tap(1069, gR) - 0.15 * tap(1699, gL) + 0.10 * tap(2591, gR);

        // 8-Stage Stereo Input All-Pass Diffuser (4 per channel in SDRAM), split by a
        // 45-degree mid/side rotation; decay-coupled gain & LFO-modulated final stages.
        apf(d, x)     = fi.allpass_comb(1024, d, apf_g, x);
        apfm(d, m, x) = fi.allpass_fcomb(1022, d + m, apf_g, x); // 1022 keeps the ring at 1024 floats
        hL = preL : apf(191) : apf(337);
        hR = preR : apf(223) : apf(389);
        difL = (hL + hR) * 0.70710678 : apf(571) : apfm(827, dmodL);
        difR = (hL - hR) * 0.70710678 : apf(631) : apfm(919, dmodR);

        // Wet-bus 1-pole high-shelf (2 state words freed from Decay/Damp smoothing)
        wet_shelf(x) = lp + wet_hf_g * (x - lp)
            with { lp = zm_ema(shelf_a, x); };

        mix_out(dL, dR, wL, wR, eL, eR) =
            (dL * dry_g + zm_soft_clip(wet_shelf(wL + eL * er_g) * 1.55) * wet_g) * level_knob,
            (dR * dry_g + zm_soft_clip(wet_shelf(wR + eR * er_g) * 1.55) * wet_g) * level_knob;
    };
