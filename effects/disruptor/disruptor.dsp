// effects/disruptor/disruptor.dsp
//
// Contact Disruptor — by Hverv
// Envelope-driven unipolar AM contact disruptor with 110Hz sub anchor,
// bistable contact latch, squared RC recovery, and oxide-diode air-gap bleed.
//
// Credits & Thanks: Hverv (original Contact Disruptor effect design).

declare name "Contact Disruptor";
declare zd2_name "Disruptor";
declare zd2_filename "XXDISRPT";
declare zd2_id "07001370";
declare version "1.00";
declare zd2_display "DISRUPTOR";
declare zd2_badge "DR";
declare description "Envelope-driven unipolar AM contact disruptor with 110Hz sub anchor, bistable contact latch, squared RC recovery, and oxide-diode air-gap bleed. Thanks to Hverv (original Contact Disruptor effect design).";
declare credits "Hverv (original Contact Disruptor effect design)";
declare zd2_dspload "10";

import("stdfaust.lib");

// --- UI Parameters (Zoom MS-70CDR+ 6-Parameter Layout) ---
// Page 1: Core Fault & Trigger
shape_raw = hslider("[0]Shape[style:knob][tooltip:Fault character from dense oxidized contact chatter (0) to sparse failing-jack cutouts (1).]", 0.35, 0.0, 1.0, 0.001);
rate_raw  = hslider("[1]Rate[style:knob][tooltip:Contact fault noise bandwidth (4 Hz slow cable wiggle to 2 kHz sputter).]", 0.42, 0.0, 1.0, 0.001);
sens      = hslider("[2]Sens[style:knob][tooltip:Input envelope sensitivity driving contact disruption (1x to 24x).]", 0.55, 0.0, 1.0, 0.001) : si.smoo;

// Page 2: Depth, Recovery & Air-Gap Bleed
amp       = hslider("[3]Depth[style:knob][tooltip:Dropout attenuation depth (quadratic taper via squared RC curve).]", 0.72, 0.0, 1.0, 0.001) : si.smoo;
recov_raw = hslider("[4]Recov[style:knob][tooltip:Squared RC contact recovery time (2 ms micro-crackle to 150 ms sag).]", 0.30, 0.0, 1.0, 0.001);
bleed     = hslider("[5]Bleed[style:knob][tooltip:Oxide-diode HF air-gap bleed and inductive arc snap.]", 0.50, 0.0, 1.0, 0.001) : si.smoo;

// --- Constants & Sample-Rate Scaling ---
SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Nonlinear Coefficients (Hoisted out of 16-sample loop, then smoothed) ---
// 1-pole noise LPF bandwidth swept logarithmically from 4 Hz to 2.0 kHz,
// normalized to ~0.335 RMS so tau_base (0.35..0.88) spans 1.0 sigma (dense chatter)
// to 2.6 sigma (sparse failing-jack cutouts) across the entire Rate sweep.
fc_lp      = 4.0 * pow(2000.0 / 4.0, rate_raw);
alpha_lp_c = 1.0 - exp(-2.0 * PI * fc_lp / SR);
alpha_lp   = alpha_lp_c : si.smoo;
norm_lp    = (0.58 * sqrt((2.0 - alpha_lp_c) / max(1.0e-6, alpha_lp_c))) : si.smoo;

// Base 2-zone dead-zone threshold (0.35 Oxidized Mixer -> 0.88 Failing Cap/Jack)
tau_base_c = 0.35 + 0.25 * min(1.0, shape_raw * 2.0) + 0.28 * max(0.0, (shape_raw - 0.5) * 2.0);
tau_base   = tau_base_c : si.smoo;

// Cubic crest sharpening (0.5 -> 10.0) and inverse threshold makeup
beta       = (0.5 + 2.0 * min(1.0, shape_raw * 2.0) + 7.5 * max(0.0, (shape_raw - 0.5) * 2.0)) : si.smoo;
makeup     = (1.0 / max(0.12, 1.0 - 0.88 * tau_base_c)) : si.smoo;

// Base recovery from Shape (2 ms Mixer -> 14 ms Failing Cap) + Recov knob (0 -> 136 ms)
rec_ms     = (2.0 + 12.0 * shape_raw) + (136.0 * (recov_raw * recov_raw));
rel_coeff  = exp(-1.0 / (0.001 * rec_ms * SR)) : si.smoo;

// --- Fast Xorshift32 PRNG (Deterministic Seed, Zero Table Memory) ---
// Outputs normalized float in [-1.0, 1.0]
xorshift32(seed) = loop ~ _ : /(2147483648.0)
with {
    loop(s) = ba.if(s == 0, seed, s) : step1 : step2 : step3;
    step1(x) = x xor (x << 13);
    step2(x) = x xor (x >> 17);
    step3(x) = x xor (x << 5);
};

// --- Branchless 2-Zone Fault Shaper with Bistable Latch Input ---
// prev_sag lowers tau by 50% when latched (> 0.25) for coherent physical contact bounce
shape_fault(prev_sag, raw_noise) = shaped
with {
    lp_noise = raw_noise : *(alpha_lp) : + ~ *(1.0 - alpha_lp) : *(norm_lp);

    // Half-wave rectify (unipolar spacing/contact loss only)
    u = max(0.0, lp_noise);

    latched = prev_sag > 0.25;
    tau_eff = tau_base * ba.if(latched, 0.50, 1.0);

    n2 = max(0.0, u - tau_eff);
    shaped = min(1.0, n2 * makeup * (1.0 + beta * n2 * n2));
};

// --- Asymmetric Envelope Follower (0.35 ms attack / 45 ms release) ---
env_follower(x) = drive_in : abs : follow ~ _
with {
    in_gain = 1.0 + 23.0 * (sens * sens);
    drive_in = x * in_gain;
    att = 1.0 - exp(-1.0 / (0.00035 * SR));
    rel = 1.0 - exp(-1.0 / (0.045 * SR));
    follow(prev, cur) = prev + ba.if(cur > prev, att, rel) * (cur - prev);
};

// --- Coupled Bistable Fault + Instant Breakdown / Squared RC Recovery Loop ---
// Tightly couples shape_fault and sag_engine so prev_sag drives Schmitt hysteresis
coupled_fault_engine(seed, x) = (vca_gain, delta_sag, noise)
with {
    noise = xorshift32(seed);
    env = min(1.0, env_follower(x));
    depth = amp;

    // Single feedback loop carrying sag_state and emitting (sag_cur, d_sag)
    state_loop = loop ~ _
    with {
        loop(prev_sag) = (sag_cur, d_sag)
        with {
            spike = shape_fault(prev_sag, noise);
            target = min(0.995, depth * env * spike);

            decayed = prev_sag * rel_coeff;
            // Zero-lag instant breakdown attack (0.00 ms)
            sag_cur = max(target, decayed);
            d_sag = max(0.0, sag_cur - prev_sag);
        };
    };

    sag = state_loop : _, !;
    delta_sag = state_loop : !, _;

    // Concave squared RC recovery curve snaps back to bright unity gain
    vca_gain = max(0.0, 1.0 - (sag * sag));
};

// --- 110 Hz 1-Pole Sub-Bass Anchor Split ---
sub_split(x) = (x_sub, x_hi)
with {
    alpha_sub = 1.0 - exp(-2.0 * PI * 110.0 / SR);
    x_sub = x : *(alpha_sub) : + ~ *(1.0 - alpha_sub);
    x_hi = x - x_sub;
};

// --- Mono Channel Processor ---
disrupt_channel(seed, x) = out
with {
    engine = coupled_fault_engine(seed, x);
    vca_gain = engine : _, !, !;
    delta_sag = engine : !, _, !;
    noise = engine : !, !, _;

    dropout = 1.0 - vca_gain;

    // Split 110 Hz sub anchor (attenuated at only 15% depth) from upper bands
    bands = sub_split(x);
    x_sub = bands : _, !;
    x_hi = bands : !, _;
    sub_gain = 1.0 - 0.15 * dropout;

    // 1-sample differentiator with asymmetrical oxide-diode conduction
    dx = x - x';
    dx_diode = max(0.0, dx) + 0.30 * min(0.0, dx);

    // Inductive arc kickback transient on sharp downward contact breaks
    arc_pulse = (noise * 0.35 + 0.65) * delta_sag * (0.28 * bleed);

    // Sum sub-protected body, diode air-gap HF bleed, and inductive arc snap
    bleed_gain = 1.45 * bleed;
    out = (x_sub * sub_gain) + (x_hi * vca_gain) + (bleed_gain * dropout * dx_diode) + arc_pulse;
};

// --- Stereo Entry Point (Decorrelated Seeds, Exact Unity Bypass at Rest) ---
// Signed 32-bit safe seeds for xorshift32
process = disrupt_channel(1831480946), disrupt_channel(1357924680);
