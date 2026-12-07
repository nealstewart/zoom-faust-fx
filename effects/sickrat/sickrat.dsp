// effects/sickrat/sickrat.dsp
//
// Sick Rat (Broken Series #3: Contact Disruptor × ProCo RAT LM308)
// Starved LM308 op-amp slew-rate collapse + intermittent cold-soldered 1N914
// clipping diode leg + oxide-diode arc into the backwards RAT Filter LPF,
// with Ruetz-style sub-anchor control.
//
// Credits & Thanks: Hverv (Contact Disruptor), Scott Burnham & Steve Kiraly (ProCo RAT circuit).

declare name "Sick Rat";
declare zd2_name "Sick Rat";
declare zd2_filename "XXSICKRT";
declare zd2_id "070013b0";
declare version "1.00";
declare zd2_display "SICK RAT";
declare zd2_badge "SR";
declare description "Failing ProCo RAT LM308 distortion coupled with Contact Disruptor: sag-driven LM308 slew collapse, intermittent 1N914 diode lift, oxide-diode arc into the backwards RAT filter, and Ruetz sub-anchor. Thanks to Hverv, Scott Burnham & Steve Kiraly.";
declare credits "Hverv (Contact Disruptor), Scott Burnham & Steve Kiraly (ProCo RAT circuit)";
declare zd2_dspload "34";

import("stdfaust.lib");
import("helpers.lib");

// --- 6-Knob Broken Series Layout ---
// Page 1: Core ProCo RAT
dist_knob  = hslider("[0]Dist[style:knob][tooltip:LM308 gain + 1N914 silicon diode drive.]", 0.72, 0.0, 1.0, 0.001) : si.smoo;
fltr_knob  = hslider("[1]Fltr[style:knob][tooltip:Classic RAT backwards Filter tone control (0 = bright, 100 = dark).]", 0.25, 0.0, 1.0, 0.001) : si.smoo;
tight_knob = hslider("[2]Tight[style:knob][tooltip:Sub-anchor / Ruetz bass cut (0 = massive sub, 100 = tight RAT bark).]", 0.35, 0.0, 1.0, 0.001) : si.smoo;

// Page 2: Broken Contact Engine + Mix
shape_raw  = hslider("[3]Fault[style:knob][tooltip:Fault character from dense oxidized chatter (0) to sparse failing-jack cutouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob   = hslider("[4]Sag[style:knob][tooltip:LM308 slew-rate collapse and intermittent 1N914 diode-lift depth.]", 0.72, 0.0, 1.0, 0.001) : si.smoo;
recov_raw  = hslider("[5]Recov[style:knob][tooltip:Squared RC recovery time (2 ms micro-crackle to 150 ms molten sludge).]", 0.35, 0.0, 1.0, 0.001);
mix_knob   = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full starved RAT, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001) : si.smoo;
level_knob = hslider("[7]Level[style:knob][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Disruptor Coefficients (sweet-spot ~54 Hz fault bandwidth) ---
rate_c     = 0.42;
fc_lp      = 4.0 * pow(2000.0 / 4.0, rate_c);
alpha_lp   = 1.0 - exp(-2.0 * PI * fc_lp / SR);
norm_lp    = 0.58 * sqrt((2.0 - alpha_lp) / max(1.0e-6, alpha_lp));

tau_base_c = 0.35 + 0.25 * min(1.0, shape_raw * 2.0) + 0.28 * max(0.0, (shape_raw - 0.5) * 2.0);
tau_base   = tau_base_c : si.smoo;
beta       = (0.5 + 2.0 * min(1.0, shape_raw * 2.0) + 7.5 * max(0.0, (shape_raw - 0.5) * 2.0)) : si.smoo;
makeup_f   = (1.0 / max(0.12, 1.0 - 0.88 * tau_base_c)) : si.smoo;

rec_ms     = (2.0 + 12.0 * shape_raw) + (136.0 * (recov_raw * recov_raw));
rel_coeff  = exp(-1.0 / (0.001 * rec_ms * SR)) : si.smoo;

// --- Core RAT Parameters (Cranked for Molten Industrial Filth) ---
base_gain  = 2.0 + 9.0 * dist_knob + 64.0 * dist_knob * dist_knob * dist_knob;
f_curve    = fltr_knob * (1.5 - 0.5 * fltr_knob);
makeup     = 0.54 - 0.10 * dist_knob;

// --- Fast Xorshift32 PRNG ---
xorshift32(seed) = loop ~ _ : /(2147483648.0)
with {
    loop(s)  = ba.if(s == 0, seed, s) : step1 : step2 : step3;
    step1(x) = x xor (x << 13);
    step2(x) = x xor (x >> 17);
    step3(x) = x xor (x << 5);
};

// --- Helpers ---
ap1(g, x) = (step(x) ~ _) : !, _
with {
    step(u, wp) = w, g * w + wp with { w = u - g * wp; };
};
hb_decimate_2x(y0, y1) = 0.5 * (ap1(0.236471, y1) + ap1(0.714542, y0));

sub_split(x) = (x_sub, x_hi)
with {
    fc_sub    = 95.0 + 115.0 * tight_knob;
    alpha_sub = 1.0 - exp(-2.0 * PI * fc_sub / SR);
    x_sub = x : *(alpha_sub) : + ~ *(1.0 - alpha_sub);
    x_hi  = x - x_sub;
};

dc_block(x) = x - ((0.0005 * x) : (+ ~ *(0.9995)));

env_ud(att_s, rel_s, x) = abs(x) : follow ~ _
with {
    att = 1.0 - exp(-1.0 / (att_s * SR));
    rel = 1.0 - exp(-1.0 / (rel_s * SR));
    follow(prev, cur) = prev + ba.if(cur > prev, att, rel) * (cur - prev);
};

// --- Shared Semiconductor Junction Thermal Follower ---
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, 0.000372, 0.000084) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// --- Bistable Fault Shaper ---
shape_fault(prev_sag, raw_noise) = shaped
with {
    lp_noise = raw_noise : *(alpha_lp) : + ~ *(1.0 - alpha_lp) : *(norm_lp);
    u        = max(0.0, lp_noise);
    tau_eff  = tau_base * ba.if(prev_sag > 0.25, 0.50, 1.0);
    n2       = max(0.0, u - tau_eff);
    shaped   = min(1.0, n2 * makeup_f * (1.0 + beta * n2 * n2));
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
            kick_sag  = 0.48 * sag_knob * env_sub;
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

// --- 4x Oversampled (176.4 kHz) LM308 Slew Limiter + 1N914 Silicon Diode Clipper ---
slew1(s, target, ms) = rat_slew_step(s, target, ms);

rat_clip(x, pos_sc, neg_sc, asym_k) =
    ba.if(xw >= 0.0, s * pos_sc, 0.0 - s * neg_sc)
with {
    xw = x + asym_k * x * abs(x);
    a  = abs(xw);
    q  = min(1.0, (a - 0.45) * 1.1111111);
    s  = ba.if(a > 0.45, 0.45 + 0.40 * q * (2.0 - q), a);
};

rat4_step(p, t, nb, ms, pos_sc, neg_sc, asym_k, s_prev, cap) =
    s3, next_cap, y0, y1
with {
    stp      = 0.25 * (t - p);
    b        = nb - cap;
    s0       = slew1(s_prev, p + stp, ms);
    c0       = rat_clip(s0 + b, pos_sc, neg_sc, asym_k);
    s1       = slew1(s0, p + 2.0 * stp, ms);
    c1       = rat_clip(s1 + b, pos_sc, neg_sc, asym_k);
    s2       = slew1(s1, t - stp, ms);
    c2       = rat_clip(s2 + b, pos_sc, neg_sc, asym_k);
    s3       = slew1(s2, t, ms);
    u3       = s3 + b;
    c3       = rat_clip(u3, pos_sc, neg_sc, asym_k);
    y0       = 0.5 * (c0 + c1);
    y1       = 0.5 * (c2 + c3);
    i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
    next_cap = aa.clip(-0.38, 0.38, 0.9988 * cap + 0.0035 * i_cap);
};

rat4_ovs(x, nb, ms, pos_sc, neg_sc, asym_k) =
    (rat4_step(x', x, nb, ms, pos_sc, neg_sc, asym_k) ~ (_, _))
    : !, !, hb_decimate_2x;

bus_clip(x) = xc * (1.0 - 0.18 * xc * xc)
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

// --- Dynamic Diode-Conductance Backwards RAT Filter ---
rat_lpf_step(ac, lp_k, prev_y) = prev_y + lp_k * (ac - prev_y);
dyn_rat_lpf(ac, lp_k) = (rat_lpf_step(ac, lp_k) ~ _);

// --- Blown-Speaker Sub-Band Anchor Saturator ---
sub_sat(x) = xc * (1.48 - 0.26 * xc * xc) * 0.42
with {
    xg = x * (1.6 + 4.4 * dist_knob);
    xc = aa.clip(-1.5, 1.5, xg);
};

// --- Per-Channel Sick Rat Stage ---
sick_rat_stage(x_hi, sag_bus, delta_sag, temp, n_ch, cal) = dc_block(c_out) * rail_comp
with {
    sag_ch  = aa.clip(0.0, 0.995, sag_bus + 0.09 * sag_bus * n_ch);
    sag2    = sag_ch * sag_ch;
    vca_hi  = max(0.0, 1.0 - sag2);
    dropout = 1.0 - vca_hi;

    dx       = x_hi - x_hi';
    bleed_in = (2.0 * dropout * dx) + (n_ch * 0.45 + 0.55) * delta_sag * 0.75;

    // Extreme cold-soldered 1N914 diode lift + hot drive into collapsing LM308 slew ceiling
    nb_ch       = (0.040 * cal + 0.55 * sag_ch) * (0.45 + 0.55 * dist_knob);
    gain_t      = base_gain * (1.0 - 0.14 * temp + 0.008 * cal) * (0.78 + 0.22 * vca_hi);
    pos_scale_t = max(0.10, (1.0 - 0.42 * temp) * (1.0 - 0.84 * sag2));
    neg_scale_t = max(0.32, (1.0 - 0.16 * temp) * (1.0 - 0.25 * sag2));
    asym_t      = (0.74 * temp + 0.95 * sag_ch + 0.050 * cal) * dist_knob;
    // Slew floor at 0.045 smears transients into jagged, ragged filth without muffling the highs
    max_slew_t  = max(0.045, (0.28 - 0.12 * dist_knob) * (1.0 - 0.30 * temp + 0.050 * cal) * (1.0 - 0.72 * sag2));
    rail_comp   = 1.0 + 1.45 * sag2;

    c_out = rat4_ovs((x_hi + bleed_in) * gain_t, nb_ch, max_slew_t, pos_scale_t, neg_scale_t, asym_t);
};

process(xL, xR) = (outL, outR)
with {
    nL       = xorshift32(1831480946);
    nR       = xorshift32(1357924680);
    n_shared = 0.7071 * (nL + nR);

    bL   = sub_split(xL);
    subL = bL : _, !;
    hiL  = bL : !, _;

    bR   = sub_split(xR);
    subR = bR : _, !;
    hiR  = bR : !, _;

    bus_peak = max(abs(xL), abs(xR));
    sub_peak = max(abs(subL), abs(subR));

    rail      = coupled_bus_sag(bus_peak, sub_peak, n_shared);
    sag_bus   = rail : _, !;
    delta_sag = rail : !, _;
    dropout   = 1.0 - max(0.0, 1.0 - sag_bus * sag_bus);

    bus_pwr = min(1.0, 0.338 * max(abs(hiL), abs(hiR)) * base_gain);
    temp    = junction_temp(bus_pwr);

    xtL   = 0.020 * (hiR - 0.85 * hiR');
    xtR   = 0.020 * (hiL - 0.85 * hiL');

    clipL = sick_rat_stage(hiL + xtL, sag_bus, delta_sag, temp, nL,  1.0);
    clipR = sick_rat_stage(hiR + xtR, sag_bus, delta_sag, temp, nR, -1.0);

    lp_kL = max(0.08, 0.900 * (0.88 - 0.72 * f_curve) * (1.0 - 0.25 * temp) * (1.0 - 0.35 * sag_bus * sag_bus));
    lp_kR = max(0.08, 1.100 * (0.88 - 0.72 * f_curve) * (1.0 - 0.25 * temp) * (1.0 - 0.35 * sag_bus * sag_bus));

    wetL  = dyn_rat_lpf(clipL, lp_kL) * makeup;
    wetR  = dyn_rat_lpf(clipR, lp_kR) * makeup;

    sub_amt = (1.0 - 0.65 * tight_knob) * (1.0 - 0.15 * dropout);
    sumL    = sub_sat(subL) * sub_amt + wetL * 1.65;
    sumR    = sub_sat(subR) * sub_amt + wetR * 1.65;
    fullL   = bus_clip_4x(sumL * 1.35) * 0.56 * level_knob;
    fullR   = bus_clip_4x(sumR * 1.35) * 0.56 * level_knob;
    dryL    = ap1(0.236471, xL);
    dryR    = ap1(0.236471, xR);
    outL    = dryL + mix_knob * (fullL - dryL);
    outR    = dryR + mix_knob * (fullR - dryR);
};
