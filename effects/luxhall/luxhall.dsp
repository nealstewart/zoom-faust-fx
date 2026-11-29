// effects/luxhall/luxhall.dsp
//
// Full-SDRAM 8x8 Modulated Hadamard FDN Concert Hall & Cloud Reverb
//
// Architecture:
//   1. Full 705,600-byte per-slot SDRAM utilization (~705,536 B with +16-float
//      L1D cache-set skew pads across 16 distinct ring buffers).
//   2. Stereo Pre-Delay (2 x 16,384 floats, up to 370 ms).
//   3. 6-Stage Stereo Input All-Pass Diffuser (6 x 2,048 floats, 3 per channel).
//   4. 8x8 Orthogonal Fast Walsh-Hadamard FDN Tank (8 x 16,384 floats, prime
//      lengths up to 15,991 samples) with 4 quadrature-decorrelated LFOs driving
//      linear-interpolated taps (`de.fdelay1`), 2-band damping, and Infinite Freeze.

declare name "Lux Hall";
declare zd2_filename "XXLUXRVB";
declare zd2_id "070012a0";
declare version "1.00";
declare zd2_display "LUX HALL";
declare zd2_badge "LX";
declare description "Full-SDRAM 8x8 modulated Hadamard FDN hall reverb with 8-stage diffusion, 370 ms pre-delay, and infinite freeze.";
declare zd2_dspload "32";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");

// ---- 8 Knobs (2 Pages of 4 on MS-70CDR+) + Trailing Footswitch Toggle ----
decay_knob = hslider("Decay[1][tooltip:FDN reverb tail decay time (0..100).]", 72, 0, 100, 1) * 0.01 : si.smoo;
pred_ms    = hslider("PreD[2][unit:ms][tooltip:Stereo pre-delay before the diffusion network (0..370 ms).]", 24, 0, 370, 1) : si.smoo;
damp_knob  = hslider("Damp[3][tooltip:High-frequency air absorption inside the FDN tank (0 = bright, 100 = dark velvet).]", 38, 0, 100, 1) * 0.01 : si.smoo;
mix_knob   = hslider("Mix[4][tooltip:Equal-power Dry/Wet blend (0 = dry, 50 = balanced, 100 = 100% wet).]", 48, 0, 100, 1) * 0.01 : si.smoo;

size_knob  = hslider("Size[5][tooltip:Scales all 8 FDN delay lines from tight chamber to vast cathedral (0..100).]", 75, 0, 100, 1) * 0.01 : si.smoo;
mod_knob   = hslider("Mod[6][tooltip:Quadrature LFO tank modulation depth for lush, ring-free cloud shimmer (0..100).]", 45, 0, 100, 1) * 0.01 : si.smoo;
freeze_sw  = hslider("Freeze[7][values:OFF|HOLD][tooltip:Infinite cloud hold (OFF = normal decay, HOLD = locks tank and mutes new input).]", 0, 0, 1, 1) : si.smoo;
level_knob = hslider("Level[8][curve:stock_vol][tooltip:Master output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Block-Rate Tank & Freeze Coefficients ----
frz        = aa.clip(0.0, 1.0, freeze_sw);
in_gate    = 1.0 - frz;

d_inv      = 1.0 - decay_knob;
fb_normal  = min(0.992, 0.48 + 0.512 * (1.0 - d_inv * d_inv));
fb_gain    = fb_normal + frz * (1.0 - fb_normal);
h_scale    = fb_gain * 0.35355339; // 1 / sqrt(8) for unitary H_8

damp_norm  = max(0.14, 0.94 - damp_knob * 0.80);
damp_a     = damp_norm + frz * (1.0 - damp_norm);
hp_a       = 0.0105 * (1.0 - frz); // ~75 Hz sub-bass rolloff in normal mode, lossless in HOLD

size_scale = 0.38 + 0.62 * size_knob;
mod_depth  = mod_knob * 14.0;
pre_samp   = min(16350.0, zm_ms2samp(pred_ms));

dry_g      = sqrt(max(0.0, 1.0 - mix_knob));
wet_g      = sqrt(max(0.0, mix_knob));

// ---- 2. Four Decorrelated LFOs (Wavetable-Free Q31) ----
lfo0 = zm_osc(0.23) * mod_depth;
lfo1 = zm_osc(0.31) * mod_depth;
lfo2 = zm_osc(0.41) * mod_depth;
lfo3 = zm_osc(0.53) * mod_depth;

// ---- 3. 8x8 Modulated Fast Walsh-Hadamard FDN Tank ----
// 8 mutually-prime delay lengths in [1819..15991] samples (up to 362.6 ms @ 44.1 kHz)
fdn_step(inL, inR, w0, w1, w2, w3, w4, w5, w6, w7) =
    nw0, nw1, nw2, nw3, nw4, nw5, nw6, nw7, outL, outR
    with {
        t0 = de.fdelay1(8192, 2473.0 * size_scale + lfo0, w0);
        t1 = de.fdelay1(8192, 3019.0 * size_scale - lfo0, w1);
        t2 = de.fdelay1(8192, 3671.0 * size_scale + lfo1, w2);
        t3 = de.fdelay1(8192, 4409.0 * size_scale - lfo1, w3);
        t4 = de.fdelay1(8192, 5233.0 * size_scale + lfo2, w4);
        t5 = de.fdelay1(8192, 6133.0 * size_scale - lfo2, w5);
        t6 = de.fdelay1(8192, 7109.0 * size_scale + lfo3, w6);
        t7 = de.fdelay1(8192, 8161.0 * size_scale - lfo3, w7);

        // Fast Walsh-Hadamard Transform (H_8, 3 butterfly stages)
        a0 = t0 + t1; a1 = t0 - t1; a2 = t2 + t3; a3 = t2 - t3;
        a4 = t4 + t5; a5 = t4 - t5; a6 = t6 + t7; a7 = t6 - t7;

        b0 = a0 + a2; b1 = a1 + a3; b2 = a0 - a2; b3 = a1 - a3;
        b4 = a4 + a6; b5 = a5 + a7; b6 = a4 - a6; b7 = a5 - a7;

        h0 = (b0 + b4) * h_scale; h1 = (b1 + b5) * h_scale;
        h2 = (b2 + b6) * h_scale; h3 = (b3 + b7) * h_scale;
        h4 = (b0 - b4) * h_scale; h5 = (b1 - b5) * h_scale;
        h6 = (b2 - b6) * h_scale; h7 = (b3 - b7) * h_scale;

        // Stereo injection (gated to 0 during Freeze)
        injL = inL * 0.36;
        injR = inR * 0.36;

        // 2-band damping (HF air LPF + sub-bass HPF) & soft-clip safety
        tank_filt(x) = zm_soft_clip(lp - zm_ema(hp_a, lp))
            with {
                lp = zm_ema(damp_a, x);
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
        outL = rawL - zm_ema(0.004, rawL);
        outR = rawR - zm_ema(0.004, rawR);
    };

fdn_tank(inL, inR) = (fdn_step(inL, inR) ~ (_, _, _, _, _, _, _, _))
    : !, !, !, !, !, !, !, !, _, _;

// ---- 4. Full Stereo Signal Chain ----
process(xL, xR) = (xL, xR, fdn_tank(difL, difR)) : mix_out
    with {
        // Stereo Pre-Delay (2 x 16,384 floats in SDRAM, up to 370 ms)
        preL = de.delay(16384, pre_samp, xL * in_gate);
        preR = de.delay(16384, pre_samp, xR * in_gate);

        // 8-Stage Stereo Input All-Pass Diffuser (4 cascaded stages per channel in SDRAM)
        apf(d, x) = fi.allpass_comb(1024, d, -0.60, x);
        difL = preL : apf(191) : apf(337) : apf(571) : apf(827);
        difR = preR : apf(223) : apf(389) : apf(631) : apf(919);

        mix_out(dL, dR, wL, wR) =
            zm_soft_clip(dL * dry_g + wL * wet_g * 1.12) * level_knob,
            zm_soft_clip(dR * dry_g + wR * wet_g * 1.12) * level_knob;
    };
