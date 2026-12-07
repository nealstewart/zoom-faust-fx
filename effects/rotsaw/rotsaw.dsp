// effects/rotsaw/rotsaw.dsp
//
// Rot Saw (Broken Series #2: Contact Disruptor × Boss HM-2 Swed Saw)
// Dying-9V Swedish chainsaw distortion coupled with Contact Disruptor:
// 110 Hz warm sub anchor around the HM-2 HPF, 9V-starved diode rails,
// in-loop oxide-diode arc exciting the 90 Hz / 1.15 kHz / 3.0 kHz gyrators,
// and sag-darkened dynamic ~6 kHz fizz tamer.
//
// Credits & Thanks: Hverv (Contact Disruptor), Yoshinori Ikegami (Boss HM-2 gyrator-EQ circuit).

declare name "Rot Saw";
declare zd2_name "Rot Saw";
declare zd2_filename "XXROTSAW";
declare zd2_id "070013a0";
declare version "1.00";
declare zd2_display "ROT SAW";
declare zd2_badge "RS";
declare description "Dying-9V Boss HM-2 chainsaw distortion coupled with Contact Disruptor: 110 Hz sub anchor, 9V-starved clipping rails, in-loop arc exciting the dual-band gyrators, and sag-darkened fizz tamer. Thanks to Hverv and Yoshinori Ikegami.";
declare credits "Hverv (Contact Disruptor), Yoshinori Ikegami (Boss HM-2 circuit)";
declare zd2_dspload "47";

import("stdfaust.lib");

// --- 6-Knob Broken Series Layout ---
// Page 1: Core Boss HM-2
dist_knob  = hslider("[0]Dist[style:knob][tooltip:Cascaded HM-2 chainsaw clipping gain (0..100).]", 0.68, 0.0, 1.0, 0.001) : si.smoo;
coll_knob  = hslider("[1]Col L[style:knob][tooltip:HM-2 ~90 Hz active gyrator low punch.]", 0.80, 0.0, 1.0, 0.001);
colh_knob  = hslider("[2]Col H[style:knob][tooltip:HM-2 ~1.15 kHz + ~3.0 kHz active gyrator chainsaw snarl.]", 0.78, 0.0, 1.0, 0.001);

// Page 2: Broken Contact Engine + Mix
shape_raw  = hslider("[3]Fault[style:knob][tooltip:Fault character from dense oxidized chatter (0) to sparse failing-jack cutouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob   = hslider("[4]Sag[style:knob][tooltip:Starved-9V rail collapse and contact dropout depth.]", 0.72, 0.0, 1.0, 0.001) : si.smoo;
recov_raw  = hslider("[5]Recov[style:knob][tooltip:Squared RC 9V rail recovery time (2 ms micro-crackle to 150 ms sag).]", 0.35, 0.0, 1.0, 0.001);
mix_knob   = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full starved chainsaw, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001) : si.smoo;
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
beta       = 0.5 + 2.0 * min(1.0, shape_raw * 2.0) + 7.5 * max(0.0, (shape_raw - 0.5) * 2.0);
makeup_f   = 1.0 / max(0.12, 1.0 - 0.88 * tau_base_c);

rec_ms     = (2.0 + 12.0 * shape_raw) + (136.0 * (recov_raw * recov_raw));
rel_coeff  = exp(-1.0 / (0.001 * rec_ms * SR));

// --- HM-2 Gyrator & Gain Parameters (Cranked for Industrial Annihilation) ---
base_gain  = 2.2 + 10.0 * dist_knob + 60.0 * dist_knob * dist_knob * dist_knob;
g_lo       = (coll_knob - 0.5) * ba.if(coll_knob >= 0.5, 16.0, 5.2);
g_h1       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 18.5, 5.6);
g_h2       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 11.5, 4.8);
eq_comp    = 1.0 - 0.34 * colh_knob;
makeup     = (0.48 + 0.04 * dist_knob) * eq_comp;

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
    alpha_sub = 1.0 - exp(-2.0 * PI * 110.0 / SR);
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

// --- Semiconductor Junction Thermal Follower ---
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

// --- 4x Oversampled Coupling-Cap + 9V-Starved HM-2 Clipper + Halfband Decimation ---
hm2_clip(x, asym, pos_lim, neg_lim) =
    ba.if(xc >= 0.0, pos_lim * s, (0.0 - neg_lim) * s) + 0.05
with {
    xw = x + asym * x * abs(x);
    xc = aa.clip(-1.0, 1.0, xw * 1.35);
    s  = xc * (1.5 - 0.5 * xc * xc);
};

hm2_cap_step(p_in, t_in, nb, asym_k, pos_lim, neg_lim, cap) =
    next_cap, y0, y1
with {
    stp      = 0.25 * (t_in - p_in);
    b        = nb - cap;
    c0       = hm2_clip(p_in + stp + b,       asym_k, pos_lim, neg_lim);
    c1       = hm2_clip(p_in + 2.0 * stp + b, asym_k, pos_lim, neg_lim);
    c2       = hm2_clip(t_in - stp + b,       asym_k, pos_lim, neg_lim);
    u3       = t_in + b;
    c3       = hm2_clip(u3,                   asym_k, pos_lim, neg_lim);
    y0       = 0.5 * (c0 + c1);
    y1       = 0.5 * (c2 + c3);
    i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
    next_cap = aa.clip(-0.38, 0.38, 0.9988 * cap + 0.0035 * i_cap);
};

coupled_hm2(x_scaled, nb, asym_k, pos_lim, neg_lim) =
    (hm2_cap_step(x_scaled', x_scaled, nb, asym_k, pos_lim, neg_lim) ~ _)
    : !, hb_decimate_2x;

// --- Dynamic Diode-Conductance ~6 kHz Fizz Tamer ---
fizz_step(x_eq, fk, prev_y) = prev_y + fk * (x_eq - prev_y);
dyn_fizz_lpf(x_eq, fk) = (fizz_step(x_eq, fk) ~ _);

// --- Blown-Speaker Sub-Band Transformer Saturator ---
sub_sat(x) = xc * (1.48 - 0.26 * xc * xc) * 0.42
with {
    xg = x * (1.6 + 4.4 * dist_knob);
    xc = aa.clip(-1.5, 1.5, xg);
};

// --- HM-2 Gyrator EQ + Coupled Dynamic Fizz Tamer ---
hm2_eq_stage(x_clip, temp, sag, f_lo, f_h1, f_h2) =
    dyn_fizz_lpf(
        fi.svf.bell(f_h2, 1.05, g_h2,
            fi.svf.bell(f_h1, 1.39, g_h1,
                fi.svf.bell(f_lo, 1.18, g_lo, x_clip)
            )
        ),
        max(0.28, 0.72 * (1.0 - 0.14 * temp - 0.28 * sag * sag))
    ) * makeup;

// --- Per-Channel Coupled HM-2 + Disruptor Clipper ---
swed_disr_clip(x_hi, sag_bus, delta_sag, temp, n_ch, cal) = dc_block(c_out) * rail_comp
with {
    sag_ch  = aa.clip(0.0, 0.995, sag_bus + 0.09 * sag_bus * n_ch);
    sag2    = sag_ch * sag_ch;
    vca_hi  = max(0.0, 1.0 - sag2);
    dropout = 1.0 - vca_hi;

    dx       = x_hi - x_hi';
    bleed_in = (2.0 * dropout * dx) + (n_ch * 0.45 + 0.55) * delta_sag * 0.75;

    // Keep HM-2 drive HOT into dying 9V rails + heavy bias choking for spluttering velcro fuzz
    nb_ch     = (0.035 * cal + 0.52 * sag_ch) * (0.45 + 0.55 * dist_knob);
    gain_t    = base_gain * (1.0 - 0.14 * temp + 0.008 * cal) * (0.78 + 0.22 * vca_hi);
    asym_t    = (0.74 * temp + 0.85 * sag_ch + 0.040 * cal) * dist_knob;
    pos_lim_t = max(0.14, 0.88 * (1.0 - 0.35 * temp - 0.72 * sag2));
    neg_lim_t = min(-0.14, -0.96 * (1.0 - 0.18 * temp - 0.48 * sag2));
    // Compensate collapsed rail amplitude so starved fuzz screams instead of hiding under the sub
    rail_comp = 1.0 + 1.35 * sag2;

    c_out = coupled_hm2((x_hi + bleed_in) * gain_t, nb_ch, asym_t, pos_lim_t, neg_lim_t);
};

bus_clip(x) = xc * (1.0 - 0.18 * xc * xc)
with { xc = aa.clip(-1.5, 1.5, x); };

bus_clip_2x(x) = 0.5 * (bus_clip(0.5 * (x + x')) + bus_clip(x));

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

    bus_pwr = min(1.0, 0.29 * max(abs(hiL), abs(hiR)) * base_gain);
    temp    = junction_temp(bus_pwr);

    clipL = swed_disr_clip(hiL, sag_bus, delta_sag, temp, nL,  1.0);
    clipR = swed_disr_clip(hiR, sag_bus, delta_sag, temp, nR, -1.0);

    eqL   = hm2_eq_stage(clipL + 0.006 * clipR, temp, sag_bus, 95.0, 1085.0, 3165.0);
    eqR   = hm2_eq_stage(clipR + 0.006 * clipL, temp, sag_bus, 85.0, 1215.0, 2835.0);

    sumL  = sub_sat(subL) * (1.0 - 0.15 * dropout) + eqL * 1.45;
    sumR  = sub_sat(subR) * (1.0 - 0.15 * dropout) + eqR * 1.45;
    // 4x oversampled post-sum output stage crush so sub & chainsaw snarl intermodulate cleanly
    wetL  = bus_clip_2x(sumL * 1.35) * 0.56 * level_knob;
    wetR  = bus_clip_2x(sumR * 1.35) * 0.56 * level_knob;
    dryL  = ap1(0.236471, xL);
    dryR  = ap1(0.236471, xR);
    outL  = dryL + mix_knob * (wetL - dryL);
    outR  = dryR + mix_knob * (wetR - dryR);
};
