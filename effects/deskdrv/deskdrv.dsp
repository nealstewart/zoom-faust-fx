// effects/deskdrv/deskdrv.dsp
//
// 1990s Mackie 1202 / CR-1604 Console Channel-Strip Overdrive implemented in
// FAUST
//
// DSP Architecture:
//   1. Gentle console input ~20 Hz sub-rumble HPF (`fi.highpass(1, 20)`) that
//      preserves 808/sub-bass fundamentals, plus subtle additive analog preamp
//      hiss scaled by Gain.
//   2. Shared Console ±15V Power-Rail Sag Envelope (`an.amp_follower_ud`,
//      4 ms attack / 80 ms release) + Dual Op-Amp Die Thermal Follower
//      (`junction_temp ~ _`) + subtle 1/f Brownian Drift (`no.lfnoise`).
//   3. 4x Oversampled (176.4 kHz) Mackie Mic-Preamp Saturation
//      (`mack_clip` cubic pre-warmth + asymmetric rail crush) with
//      `[1, 3, 3, 1]/8` sinc^3 decimation, coupling-capacitor bias shift,
//      and post-preamp DC blocker.
//   4. Post-Preamp 3-Band Mackie 1202 / CR-1604 Channel-Strip EQ (±15 dB):
//      - Low shelf  (80 Hz):  `fi.lowshelf(1, g_low_db, 80.0)`
//      - Mid bell   (2.5 kHz): `fi.svf.bell(2500.0, 1.11, g_mid_db)`
//      - High shelf (12 kHz): `fi.highshelf(1, g_high_db, 12000.0)`
//   5. 4x Oversampled Post-EQ Summing Bus Op-Amp Clipper (`bus_clip_4x`)
//      sharing the ±15V PSU rail sag so EQ boosts drive bus saturation,
//      followed by DC block, ~15 kHz op-amp HF/slew taming, and subtle
//      high-passed L<->R stereo bus PCB crosstalk (~-34 dB).
//
// Credits & Thanks: Greg Mackie (Mackie 1202/CR-1604 console preamp circuit).

declare name "Desk Drive";
declare zd2_filename "XXDESKDR";
declare zd2_id "07001130";
declare version "1.00";
declare zd2_display "DESK DRV";
declare zd2_badge "DK";
declare description "Overdriven compact analog console channel strip preamp with soft clipping and 3-band EQ. Thanks to Greg Mackie (1202/CR-1604 console preamp circuit).";
declare credits "Greg Mackie (Mackie 1202/CR-1604 console preamp circuit)";
declare zd2_dspload "35";

import("stdfaust.lib");
import("zoom.lib");

// ---- 6 Knobs (preserving existing Desk Drive layout & ID 07001130) ----
gain_knob  = hslider("Gain[1][tooltip:Console mic-preamp Trim overload (0 = warm glue, 100 = crushed gabber/EBM).]", 55, 0, 100, 1) * 0.01;
low_knob   = hslider("Low[2][tooltip:80 Hz Mackie channel-strip Low shelf (50 = flat, 0 = -15 dB cut, 100 = +15 dB boost).]", 50, 0, 100, 1) * 0.01;
mid_knob   = hslider("Mid[3][tooltip:2.5 kHz Mackie channel-strip Mid bell (50 = flat, 0 = -15 dB scoop, 100 = +15 dB bite).]", 60, 0, 100, 1) * 0.01;
high_knob  = hslider("High[4][tooltip:12 kHz Mackie channel-strip High shelf (50 = flat, 0 = -15 dB dark, 100 = +15 dB air).]", 45, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[5][tooltip:Parallel dry/wet blend (100 = full console strip).]", 100, 0, 100, 1) * 0.01;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Channel fader output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);

// ---- 1. Console Thermal, Noise & 3-Band Mackie EQ Parameters ----
SR         = ma.SR;
PI         = ma.PI;
nL         = no.noise;
// Smooth ~0.70 Hz thermal/Brownian drift derived from nL (saves 4 state words vs no.lfnoise)
pole_drift = exp(-2.0 * PI * 0.70 / SR);
drift      = aa.clip(-1.0, 1.0, ((1.0 - pole_drift) * 100.0 * nL) : (+ ~ *(pole_drift)));
base_gain  = 1.2 + 4.0 * gain_knob + 28.0 * gain_knob * gain_knob * gain_knob;
bias_base  = 0.04 * gain_knob;
hiss_amp   = 0.000004 + 0.000025 * gain_knob;

// Real Mackie 1202 / CR-1604 +-15 dB shelving & peaking ranges (50 = 0 dB)
g_low_db   = (low_knob  - 0.5) * 30.0;
g_mid_db   = (mid_knob  - 0.5) * 30.0;
g_high_db  = (high_knob - 0.5) * 30.0;

// Unity-calibrated makeup compensation near Level = 80 across Gain sweep
makeup     = (0.62 / (1.0 + 2.2 * gain_knob - 0.9 * gain_knob * gain_knob)) * level_knob;

// SR-relative time constants (ms) & filter cutoffs (Hz)
att_th      = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th      = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay   = exp(-1.0 / (0.001 * 18.9 * SR));
cap_charge  = 1.0 - exp(-1.0 / (0.001 * 6.5 * SR));
alpha_in_hp = 1.0 - exp(-2.0 * PI * 20.0 / SR);
alpha_dc    = 1.0 - exp(-2.0 * PI * 3.5 / SR);

// ---- 2. Op-Amp Die Temperature Follower (`~` state) ----
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, att_th, rel_th) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// ---- 3. 4x Oversampled Coupling-Cap + Preamp Clipper + Polyphase Halfband ----
// 1-state-word Direct Form II 1st-order allpass: H(z) = (g + z^-1) / (1 + g * z^-1)
ap1(g, x) = (step(x) ~ _) : !, _
    with {
        step(u, wp) = w, g * w + wp
            with { w = u - g * wp; };
    };

ap1_2ticks(g, u0, u1) = (tick2(u0, u1) ~ _) : !, _, _
    with {
        tick2(x0, x1, wp) = w1, y0, y1
            with {
                w0 = x0 - g * wp;
                y0 = g * w0 + wp;
                w1 = x1 - g * w0;
                y1 = g * w1 + w0;
            };
    };

hb_up4(x) = x0, x1, x2, x3
    with {
        u0 = ap1(0.236471, x);
        u1 = ap1(0.714542, x);
        b0 = ap1_2ticks(0.126000, u0, u1);
        b1 = ap1_2ticks(0.565000, u0, u1);
        x0 = b0 : _, !;
        x2 = b0 : !, _;
        x1 = b1 : _, !;
        x3 = b1 : !, _;
    };

hb_decim4(c0, c1, c2, c3) =
    0.5 * (ap1(0.236471, d1) + ap1(0.714542, d0))
    with {
        a  = ap1_2ticks(0.126000, c1, c3);
        b  = ap1_2ticks(0.565000, c0, c2);
        d0 = 0.5 * ((a : _, !) + (b : _, !));
        d1 = 0.5 * ((a : !, _) + (b : !, _));
    };

mack_clip(x, asym, pos_lim, neg_lim) =
    0.5 * ((pos_lim - neg_lim) * s + (pos_lim + neg_lim) * s * s)
    with {
        xc0 = aa.clip(-1.5, 1.5, x);
        xw  = x + 0.35 * asym * xc0 * xc0;
        xc  = aa.clip(-1.0, 1.0, xw * 0.72);
        xc2 = xc * xc;
        s   = xc * (1.875 - xc2 * (1.25 - 0.375 * xc2));
    };

mack_cap_step(asym_k, pos_lim, neg_lim, cap, x0, x1, x2, x3) =
    next_cap, c0, c1, c2, c3
    with {
        b        = bias_base - cap;
        c0       = mack_clip(x0 + b, asym_k, pos_lim, neg_lim);
        c1       = mack_clip(x1 + b, asym_k, pos_lim, neg_lim);
        c2       = mack_clip(x2 + b, asym_k, pos_lim, neg_lim);
        u3       = x3 + b;
        c3       = mack_clip(u3,     asym_k, pos_lim, neg_lim);
        i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
        next_cap = aa.clip(-0.38, 0.38, cap_decay * cap + cap_charge * i_cap);
    };

coupled_mack(x_scaled, asym_k, pos_lim, neg_lim) =
    hb_up4(x_scaled) : (mack_cap_step(asym_k, pos_lim, neg_lim) ~ _)
    : !, hb_decim4;

// ---- 4. 3-Band Mackie 1202 / CR-1604 Channel-Strip EQ ----
// Pre-warped symmetric 1st-order Baxandall shelves (exact +-7.5 dB midpoint at 80 Hz / 12 kHz)
fc_low_sym  = 80.0 * ba.db2linear(-0.5 * g_low_db);
fc_high_sym = (ma.SR / ma.PI) * atan(tan(ma.PI * 12000.0 / ma.SR) * ba.db2linear(0.5 * g_high_db));

mack_eq(y) = y
    : fi.lowshelf(1, g_low_db, fc_low_sym)
    : fi.svf.bell(2500.0, 1.11, g_mid_db)
    : fi.highshelf(1, g_high_db, fc_high_sym);

// ---- 5. 4x Oversampled Post-EQ Summing Bus Op-Amp Clipper ----
bus_clip(x, pos_b, neg_b) =
    0.5 * ((pos_b - neg_b) * s + (pos_b + neg_b) * s * s)
    with {
        xc = aa.clip(-1.0, 1.0, x * 0.66);
        s  = xc * (1.5 - 0.5 * xc * xc);
    };

bus_clip_4x(x, pos_b, neg_b) =
    0.125 * (bus_clip(xp + stp,       pos_b, neg_b)
       + 3.0 * bus_clip(xp + 2.0 * stp, pos_b, neg_b)
       + 3.0 * bus_clip(x  - stp,       pos_b, neg_b)
       +       bus_clip(x,              pos_b, neg_b))
    with {
        xp  = x';
        stp = 0.25 * (x - xp);
    };

// 1-pole ~20 Hz console input sub-rumble HPF (preserves 808 fundamentals, state-efficient)
input_hpf(x) = x - ((alpha_in_hp * x) : (+ ~ *(1.0 - alpha_in_hp)));

// 1-pole ~3.5 Hz DC blocker (replaces fi.dcblocker to fit 188-byte state budget)
dc_block(x) = x - ((alpha_dc * x) : (+ ~ *(1.0 - alpha_dc)));

// ---- Complete Channel Strip (Preamp -> DC Block -> 3-Band EQ -> Bus Clipper) ----
mack_channel(x_hp, hiss, gain_t, asym_t, pos_lim_t, neg_lim_t, pos_bus_t, neg_bus_t) =
    bus_clip_4x(eq_out, pos_bus_t, neg_bus_t)
    with {
        pre_out = dc_block(coupled_mack((x_hp + hiss) * gain_t, asym_t, pos_lim_t, neg_lim_t));
        eq_out  = mack_eq(pre_out);
    };

// ---- Stereo Console Bus (shared ±15V PSU sag, dual op-amp thermal state, PCB crosstalk) ----
process(xL, xR) = (dryL + mix_knob * (wetL - dryL)),
                  (dryR + mix_knob * (wetR - dryR))
    with {
        sub20     = (0.5 * (xL + xR)) : *(alpha_in_hp) : (+ ~ *(1.0 - alpha_in_hp));
        hpL       = xL - sub20;
        hpR       = xR - sub20;
        // Phase-aligned dry path matching 8-float hb_up4 + hb_decim4 + bus_clip_4x (~2.6 samples)
        dryL      = ap1(-0.44, hpL);
        dryR      = ap1(-0.44, hpR);
        hissL     = hiss_amp * nL;
        hissR     = -hiss_amp * nL;

        bus_peak  = max(abs(hpL), abs(hpR));
        // Realistic shared ±15V PSU rail sag (~4 ms attack, ~80 ms release)
        sag_env   = an.amp_follower_ud(0.0040, 0.080, bus_peak);
        inst_pwr  = min(1.0, 0.34 * bus_peak * base_gain);
        temp      = junction_temp(inst_pwr);

        // Subtle ~1-2% thermal & drift gain variation (no multiplicative white noise)
        gain_t    = base_gain * (1.0 - 0.018 * temp + 0.014 * drift);
        asym_t    = (0.55 * temp + 0.04 * drift) * gain_knob;

        // Preamp & Summing Bus rails modulated by shared PSU sag
        pos_lim_t = max(0.30, 0.92 * (1.0 - 0.22 * sag_env - 0.18 * temp + 0.02 * drift));
        neg_lim_t = min(-0.30, -0.84 * (1.0 - 0.18 * sag_env - 0.12 * temp - 0.02 * drift));
        pos_bus_t = max(0.55, 1.05 * (1.0 - 0.18 * sag_env));
        neg_bus_t = min(-0.55, -1.00 * (1.0 - 0.16 * sag_env));

        busL      = mack_channel(hpL, hissL, gain_t, asym_t, pos_lim_t, neg_lim_t, pos_bus_t, neg_bus_t);
        busR      = mack_channel(hpR, hissR, gain_t, asym_t, pos_lim_t, neg_lim_t, pos_bus_t, neg_bus_t);

        // Subtle L<->R stereo console bus PCB crosstalk (~-36 dB)
        xtalkL    = 0.016 * busR;
        xtalkR    = 0.016 * busL;

        wetL      = (busL + xtalkL) * makeup;
        wetR      = (busR + xtalkR) * makeup;
    };
