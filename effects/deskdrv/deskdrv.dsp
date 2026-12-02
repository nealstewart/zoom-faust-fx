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

declare name "Desk Drive";
declare zd2_filename "XXDESKDR";
declare zd2_id "07001130";
declare version "1.00";
declare zd2_display "DESK DRV";
declare zd2_badge "DK";
declare description "Overdriven compact analog console channel strip preamp with soft clipping and 3-band EQ.";
declare zd2_dspload "35";

import("stdfaust.lib");

// ---- 6 Knobs (preserving existing Desk Drive layout & ID 07001130) ----
gain_knob  = hslider("Gain[1][tooltip:Console mic-preamp Trim overload (0 = warm glue, 100 = crushed gabber/EBM).]", 55, 0, 100, 1) * 0.01 : si.smoo;
low_knob   = hslider("Low[2][tooltip:80 Hz Mackie channel-strip Low shelf (50 = flat, 0 = -15 dB cut, 100 = +15 dB boost).]", 50, 0, 100, 1) * 0.01 : si.smoo;
mid_knob   = hslider("Mid[3][tooltip:2.5 kHz Mackie channel-strip Mid bell (50 = flat, 0 = -15 dB scoop, 100 = +15 dB bite).]", 60, 0, 100, 1) * 0.01 : si.smoo;
high_knob  = hslider("High[4][tooltip:12 kHz Mackie channel-strip High shelf (50 = flat, 0 = -15 dB dark, 100 = +15 dB air).]", 45, 0, 100, 1) * 0.01 : si.smoo;
mix_knob   = hslider("Mix[5][tooltip:Parallel dry/wet blend (100 = full console strip).]", 100, 0, 100, 1) * 0.01 : si.smoo;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Channel fader output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Console Thermal, Noise & 3-Band Mackie EQ Parameters ----
nL        = no.noise;
// Smooth ~0.7 Hz thermal/Brownian drift derived from nL (saves 4 state words vs no.lfnoise)
drift     = aa.clip(-1.0, 1.0, (0.01 * nL) : (+ ~ *(0.9999)));
base_gain = 1.2 + 4.0 * gain_knob + 28.0 * gain_knob * gain_knob * gain_knob;
bias_base = 0.04 * gain_knob;
hiss_amp  = 0.000004 + 0.000025 * gain_knob;

// Real Mackie 1202 / CR-1604 +-15 dB shelving & peaking ranges (50 = 0 dB)
g_low_db  = (low_knob  - 0.5) * 30.0;
g_mid_db  = (mid_knob  - 0.5) * 30.0;
g_high_db = (high_knob - 0.5) * 30.0;

// Unity-calibrated makeup compensation near Level = 80 across Gain sweep
makeup    = (0.62 / (1.0 + 2.2 * gain_knob - 0.9 * gain_knob * gain_knob)) * level_knob;

// ---- 2. Op-Amp Die Temperature Follower (`~` state) ----
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, 0.000372, 0.000084) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// ---- 3. 4x Oversampled Coupling-Cap + Preamp Clipper (`~` state) ----
mack_clip(x, asym, pos_lim, neg_lim) =
    aa.clip(neg_lim, pos_lim, xc * (1.35 - 0.20 * xc * xc))
    with {
        xw = x + asym * x * abs(x);
        xc = aa.clip(-1.5, 1.5, xw);
    };

mack_cap_step(p_in, t_in, asym_k, pos_lim, neg_lim, cap) = next_cap, wet4
    with {
        stp      = 0.25 * (t_in - p_in);
        b        = bias_base - cap;
        c0       = mack_clip(p_in + stp + b,       asym_k, pos_lim, neg_lim);
        c1       = mack_clip(p_in + 2.0 * stp + b, asym_k, pos_lim, neg_lim);
        c2       = mack_clip(t_in - stp + b,       asym_k, pos_lim, neg_lim);
        u3       = t_in + b;
        c3       = mack_clip(u3,                   asym_k, pos_lim, neg_lim);
        wet4     = 0.125 * (c0 + 3.0 * (c1 + c2) + c3);
        i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
        next_cap = aa.clip(-0.38, 0.38, 0.9988 * cap + 0.0035 * i_cap);
    };

coupled_mack(x_scaled, asym_k, pos_lim, neg_lim) =
    (mack_cap_step(x_scaled', x_scaled, asym_k, pos_lim, neg_lim) ~ _) : !, _;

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
    aa.clip(neg_b, pos_b, xc * (1.0 - 0.12 * xc * xc))
    with {
        xc = aa.clip(-1.66, 1.66, x);
    };

bus_clip_4x(x, pos_b, neg_b) = 0.125 * (c0 + 3.0 * (c1 + c2) + c3)
    with {
        xp  = x';
        stp = 0.25 * (x - xp);
        c0  = bus_clip(xp + stp,       pos_b, neg_b);
        c1  = bus_clip(xp + 2.0 * stp, pos_b, neg_b);
        c2  = bus_clip(x  - stp,       pos_b, neg_b);
        c3  = bus_clip(x,              pos_b, neg_b);
    };

// Gentle 1-pole op-amp HF/slew taming (~15-16 kHz rolloff combined with 4x stages)
slew_lpf(x) = (0.90 * x) : (+ ~ *(0.10));

// 1-pole ~20 Hz console input sub-rumble HPF (preserves 808 fundamentals, state-efficient)
input_hpf(x) = x - ((0.002845 * x) : (+ ~ *(0.997155)));

// Capacitive PCB trace crosstalk (i = C * dV/dt, reuses slew_lpf delay for 0 extra state)
xtalk_cap(x) = 0.5 * (x - x');

// 1-pole ~3.5 Hz DC blocker (replaces fi.dcblocker to fit 188-byte state budget)
dc_block(x) = x - ((0.0005 * x) : (+ ~ *(0.9995)));

// ---- Complete Channel Strip (Preamp -> DC Block -> 3-Band EQ -> Bus Clipper -> HF Slew) ----
mack_channel(x_hp, hiss, gain_t, asym_t, pos_lim_t, neg_lim_t, pos_bus_t, neg_bus_t) =
    slew_lpf(bus_clip_4x(eq_out, pos_bus_t, neg_bus_t))
    with {
        pre_out = dc_block(coupled_mack((x_hp + hiss) * gain_t, asym_t, pos_lim_t, neg_lim_t));
        eq_out  = mack_eq(pre_out);
    };

// ---- Stereo Console Bus (shared ±15V PSU sag, dual op-amp thermal state, PCB crosstalk) ----
process(xL, xR) = (xL + mix_knob * (wetL - xL)),
                  (xR + mix_knob * (wetR - xR))
    with {
        hpL       = input_hpf(xL);
        hpR       = input_hpf(xR);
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

        // Subtle capacitive high-passed L<->R stereo bus PCB crosstalk (~-34 dB at HF)
        xtalkL    = 0.025 * xtalk_cap(busR);
        xtalkR    = 0.025 * xtalk_cap(busL);

        wetL      = (busL + xtalkL) * makeup;
        wetR      = (busR + xtalkR) * makeup;
    };
