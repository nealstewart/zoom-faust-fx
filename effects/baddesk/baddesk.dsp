// effects/baddesk/baddesk.dsp
//
// Bad Desk (Broken Series #1: Contact Disruptor × Analog Console Overdrive)
// Failing ±15V vintage mixing console channel strip with kick-driven sub-to-highs
// rail collapse, bistable contact latch, starved-rail asymmetric clipping,
// in-loop oxide-diode air-gap bleed, and dark console post-clip roll-off.
//
// Credits & Thanks: Hverv (Contact Disruptor architecture), Greg Mackie (1202/CR-1604 console preamp).

declare name "Bad Desk";
declare zd2_name "Bad Desk";
declare zd2_filename "XXBADDSK";
declare zd2_id "07001390";
declare version "1.00";
declare zd2_display "BAD DESK";
declare zd2_badge "BD";
declare description "Failing vintage analog console channel strip coupled with Contact Disruptor: Tascam-style 3-band Low/Mid/High EQ (+/-12 dB), kick-driven sub-to-highs rail collapse, starved-rail clipping, and in-loop oxide-diode bleed. Thanks to Hverv and Greg Mackie.";
declare credits "Hverv (Contact Disruptor), Greg Mackie (1202/CR-1604 console preamp)";
declare zd2_dspload "28";

import("stdfaust.lib");

// --- 8-Knob Layout (2 Pages x 4 Knobs) ---
// Page 1: Console Channel Strip (Gain + Tascam 3-Band EQ)
drive_raw = hslider("[0]Gain[style:knob][tooltip:Overdriven analog console preamp trim and sub transformer saturation.]", 0.62, 0.0, 1.0, 0.001) : si.smoo;
low_raw   = hslider("[1]Low[style:knob][tooltip:100 Hz Tascam Baxandall Low shelf pre-bus (50 = flat, +/-12 dB).]", 0.50, 0.0, 1.0, 0.001);
mid_raw   = hslider("[2]Mid[style:knob][tooltip:1.5 kHz Tascam Mid bell pre-bus (50 = flat, +/-12 dB).]", 0.55, 0.0, 1.0, 0.001);
high_raw  = hslider("[3]High[style:knob][tooltip:10 kHz Tascam Baxandall High shelf pre-bus (50 = flat, +/-12 dB).]", 0.45, 0.0, 1.0, 0.001);

// Page 2: Broken Contact Engine + Mix
rate_raw  = hslider("[4]Rate[style:knob][tooltip:Contact fault noise bandwidth (4 Hz slow cable wiggle to 2 kHz sputter).]", 0.42, 0.0, 1.0, 0.001);
shape_raw = hslider("[5]Fault[style:knob][tooltip:Fault character from dense oxidized fader chatter (0) to sparse failing-jack cutouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob  = hslider("[6]Sag[style:knob][tooltip:Coupled +/-15V rail-starvation and contact dropout depth.]", 0.72, 0.0, 1.0, 0.001) : si.smoo;
recov_raw = hslider("[7]Recov[style:knob][tooltip:Squared RC power-rail recovery time (2 ms micro-crackle to 150 ms sag).]", 0.35, 0.0, 1.0, 0.001);
mix_knob   = hslider("[8]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full broken console strip).]", 1.00, 0.0, 1.0, 0.001) : si.smoo;
level_knob = hslider("[9]Level[style:knob][curve:stock_vol][tooltip:Master output trim (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Coefficients ---
fc_lp      = 4.0 * pow(2000.0 / 4.0, rate_raw);
alpha_lp_c = 1.0 - exp(-2.0 * PI * fc_lp / SR);
alpha_lp   = alpha_lp_c : si.smoo;
norm_lp    = (0.58 * sqrt((2.0 - alpha_lp_c) / max(1.0e-6, alpha_lp_c))) : si.smoo;

tau_base_c = 0.35 + 0.25 * min(1.0, shape_raw * 2.0) + 0.28 * max(0.0, (shape_raw - 0.5) * 2.0);
tau_base   = tau_base_c : si.smoo;
beta       = (0.5 + 2.0 * min(1.0, shape_raw * 2.0) + 7.5 * max(0.0, (shape_raw - 0.5) * 2.0)) : si.smoo;
makeup_f   = (1.0 / max(0.12, 1.0 - 0.88 * tau_base_c)) : si.smoo;

rec_ms     = (2.0 + 12.0 * shape_raw) + (136.0 * (recov_raw * recov_raw));
rel_coeff  = exp(-1.0 / (0.001 * rec_ms * SR)) : si.smoo;

// Tascam 3-band active EQ gains (+/-12 dB, hoisted to block rate)
low_g      = (ba.db2linear((low_raw  - 0.5) * 24.0) - 1.0) : si.smoo;
mid_db     = (mid_raw  - 0.5) * 24.0;
high_g     = (ba.db2linear((high_raw - 0.5) * 24.0) - 1.0) : si.smoo;

// Fixed ~13.5 kHz analog console HF roll-off (leaves gritty upper-mid bite intact)
alpha_dark = 1.0 - exp(-2.0 * PI * 13500.0 / SR);

// Brutal console preamp gain (1.8x -> 42x) and unity-calibrated trim
pre_gain   = 1.8 + 6.2 * drive_raw + 34.0 * drive_raw * drive_raw * drive_raw;
out_trim   = (0.44 / (1.0 + 0.42 * drive_raw)) * level_knob;

// --- Fast Xorshift32 PRNG ---
xorshift32(seed) = loop ~ _ : /(2147483648.0)
with {
    loop(s)  = ba.if(s == 0, seed, s) : step1 : step2 : step3;
    step1(x) = x xor (x << 13);
    step2(x) = x xor (x >> 17);
    step3(x) = x xor (x << 5);
};

// --- Filters & Pre-Bus Tascam 3-Band EQ (100 Hz / 1.5 kHz / 10 kHz) ---
input_hpf(x) = x - ((0.002845 * x) : (+ ~ *(0.997155))); // ~20 Hz
dc_block(x)  = x - ((0.0005 * x) : (+ ~ *(0.9995)));     // ~3.5 Hz
dark_lpf(x)  = x : *(alpha_dark) : + ~ *(1.0 - alpha_dark);
hp1(p, x)    = x - si.smooth(p, x);
tascam_low(y)  = y + low_g  * si.smooth(0.985854, y);
tascam_high(y) = y + high_g * hp1(0.240548, y);
tascam_eq(y)   = y : tascam_low : fi.svf.bell(1500.0, 1.10, mid_db) : tascam_high;

sub_split(x) = (x_sub, x_hi)
with {
    alpha_sub = 1.0 - exp(-2.0 * PI * 110.0 / SR);
    x_sub = x : *(alpha_sub) : + ~ *(1.0 - alpha_sub);
    x_hi  = x - x_sub;
};

// --- Envelope Followers ---
env_ud(att_s, rel_s, x) = abs(x) : follow ~ _
with {
    att = 1.0 - exp(-1.0 / (att_s * SR));
    rel = 1.0 - exp(-1.0 / (rel_s * SR));
    follow(prev, cur) = prev + ba.if(cur > prev, att, rel) * (cur - prev);
};

// --- Coupled Bistable Fault Shaper ---
shape_fault(prev_sag, raw_noise) = shaped
with {
    lp_noise = raw_noise : *(alpha_lp) : + ~ *(1.0 - alpha_lp) : *(norm_lp);
    u        = max(0.0, lp_noise);
    tau_eff  = tau_base * ba.if(prev_sag > 0.25, 0.50, 1.0);
    n2       = max(0.0, u - tau_eff);
    shaped   = min(1.0, n2 * makeup_f * (1.0 + beta * n2 * n2));
};

// --- 4x Oversampled Starved-Rail Console Clipper + Polyphase Halfband Decimation ---
ap1(g, x) = (step(x) ~ _) : !, _
with {
    step(u, wp) = w, g * w + wp with { w = u - g * wp; };
};
hb_decimate_2x(y0, y1) = 0.5 * (ap1(0.236471, y1) + ap1(0.714542, y0));

starved_clip(x, asym, pos_rail, neg_rail, bias) =
    aa.clip(neg_rail, pos_rail, xc * (1.55 - 0.30 * xc * xc))
with {
    xb = x + bias;
    xw = xb + asym * xb * abs(xb);
    xc = aa.clip(-1.6, 1.6, xw);
};

starved_clip_4x(x, sag) = hb_decimate_2x(0.5 * (c0 + c1), 0.5 * (c2 + c3))
with {
    sag2     = sag * sag;
    bias     = (0.06 + 0.52 * sag) * (0.45 + 0.55 * drive_raw);
    pos_rail = max(0.08, 0.92 * (1.0 - 0.86 * sag2));
    neg_rail = min(-0.08, -0.84 * (1.0 - 0.60 * sag2));
    asym     = 0.32 + 0.85 * sag;
    xp       = x';
    stp      = 0.25 * (x - xp);
    c0       = starved_clip(xp + stp,       asym, pos_rail, neg_rail, bias);
    c1       = starved_clip(xp + 2.0 * stp, asym, pos_rail, neg_rail, bias);
    c2       = starved_clip(x  - stp,       asym, pos_rail, neg_rail, bias);
    c3       = starved_clip(x,              asym, pos_rail, neg_rail, bias);
};

bus_clip(x) = xc * (1.0 - 0.20 * xc * xc)
with { xc = aa.clip(-1.5, 1.5, x); };

bus_clip_4x(x) =
    0.125 * (bus_clip(xp + stp)
       + 3.0 * bus_clip(xp + 2.0 * stp)
       + 3.0 * bus_clip(x  - stp)
       +       bus_clip(x))
with {
    xp  = x';
    stp = 0.25 * (x - xp);
};

// --- Blown-Speaker Sub-Band Transformer Saturator ---
sub_sat(x) = xc * (1.50 - 0.28 * xc * xc) * 0.72
with {
    xg = x * (1.5 + 4.5 * drive_raw);
    xc = aa.clip(-1.5, 1.5, xg);
};

// --- Shared Linked-Stereo Sag & Fault Rail ---
coupled_bus_sag(bus_peak, sub_peak, n_shared) = (sag_bus, delta_sag)
with {
    env_hi  = min(1.0, env_ud(0.00035, 0.045, bus_peak * 10.0));
    env_sub = min(1.0, env_ud(0.0012,  0.085, sub_peak * 7.0));

    state_loop = loop ~ _
    with {
        loop(prev_sag) = (sag_cur, d_sag)
        with {
            spike     = shape_fault(prev_sag, n_shared);
            kick_sag  = 0.52 * sag_knob * env_sub;
            fault_sag = sag_knob * env_hi * spike;
            target    = min(0.995, max(fault_sag, kick_sag));
            decayed   = prev_sag * rel_coeff;
            sag_cur   = max(target, decayed);
            d_sag     = max(0.0, sag_cur - prev_sag);
        };
    };

    sag_bus   = state_loop : _, !;
    delta_sag = state_loop : !, _;
};

// --- Per-Channel Coupled Processor ---
coupled_channel(x_in, sag_bus, delta_sag, n_ch) = out
with {
    hiss = n_ch * (0.0015 + 0.006 * drive_raw);
    x    = input_hpf(x_in + hiss);

    bands = sub_split(x);
    x_sub = bands : _, !;
    x_hi  = bands : !, _;

    sag_ch  = aa.clip(0.0, 0.995, sag_bus + 0.10 * sag_bus * n_ch);
    vca_hi  = max(0.0, 1.0 - (sag_ch * sag_ch));
    dropout = 1.0 - vca_hi;

    sub_out = sub_sat(x_sub) * (1.0 - 0.15 * dropout);

    dx       = x_hi - x_hi';
    // Inject linear air-gap differentiator & arc BEFORE 4x asymmetric clipper (zero 1x rectifier aliasing)
    bleed_in = (1.6 * dropout * dx) + (n_ch * 0.45 + 0.55) * delta_sag * 0.65;

    // Keep drive HOT into the collapsing 4x oversampled rail + add oxide AM chatter grit
    chatter  = 1.0 + 0.45 * dropout * n_ch;
    hi_drive = (x_hi * (0.65 + 0.35 * vca_hi) * chatter + bleed_in) * pre_gain;
    hi_clip  = dc_block(starved_clip_4x(hi_drive, sag_ch));

    summed   = sub_out + hi_clip * (0.65 + 0.35 * vca_hi);
    eq_out   = tascam_eq(summed);
    darkened = dark_lpf(eq_out);
    // 4x oversampled summing-bus smash so Low/Mid/High boosts shred cleanly without foldback
    out      = bus_clip_4x(darkened * 1.55) * out_trim;
};

process(xL, xR) = (outL, outR)
with {
    nL       = xorshift32(1831480946);
    nR       = xorshift32(1357924680);
    n_shared = 0.7071 * (nL + nR);

    subL = sub_split(xL) : _, !;
    subR = sub_split(xR) : _, !;

    bus_peak = max(abs(xL), abs(xR));
    sub_peak = max(abs(subL), abs(subR));

    rail      = coupled_bus_sag(bus_peak, sub_peak, n_shared);
    sag_bus   = rail : _, !;
    delta_sag = rail : !, _;

    wetL = coupled_channel(xL, sag_bus, delta_sag, nL);
    wetR = coupled_channel(xR, sag_bus, delta_sag, nR);
    dryL = ap1(0.236471, xL);
    dryR = ap1(0.236471, xR);
    outL = dryL + mix_knob * (wetL - dryL);
    outR = dryR + mix_knob * (wetR - dryR);
};
