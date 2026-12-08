// effects/rotsaw/rotsaw.dsp
//
// Rot Saw (Broken Series #2: Contact Disruptor × Boss HM-2 Swed Saw)
// Dying-9V Swedish chainsaw distortion coupled with Contact Disruptor:
// 110 Hz warm sub anchor around the HM-2 HPF, 9V-starved diode rails,
// in-loop oxide-diode arc exciting the 90 Hz / 1.15 kHz / 3.0 kHz gyrators,
// and sag-darkened dynamic ~6 kHz fizz tamer.
//
// Credits & Thanks: Yoshinori Ikegami (Boss HM-2 gyrator-EQ circuit).

declare name "Rot Saw";
declare zd2_name "Rot Saw";
declare zd2_filename "XXROTSAW";
declare zd2_id "070013a0";
declare version "1.00";
declare zd2_display "ROT SAW";
declare zd2_badge "RS";
declare description "Dying-9V Boss HM-2 chainsaw distortion coupled with Contact Disruptor: 110 Hz sub anchor, 9V-starved clipping rails, in-loop arc exciting the dual-band gyrators, and sag-darkened fizz tamer. Thanks to Yoshinori Ikegami.";
declare credits "Yoshinori Ikegami (Boss HM-2 circuit)";
declare zd2_dspload "44.83";

import("stdfaust.lib");
import("zoom.lib");

// --- 6-Knob Broken Series Layout ---
// Page 1: Core Boss HM-2
dist_knob  = hslider("[0]Dist[style:knob][tooltip:Cascaded HM-2 chainsaw clipping gain (0..100).]", 0.68, 0.0, 1.0, 0.001);
coll_knob  = hslider("[1]Col L[style:knob][tooltip:HM-2 ~90-110 Hz low punch.]", 0.80, 0.0, 1.0, 0.001);
colh_knob  = hslider("[2]Col H[style:knob][tooltip:HM-2 ~1.15 kHz + ~3.0 kHz active gyrator chainsaw snarl.]", 0.78, 0.0, 1.0, 0.001);

// Page 2: Broken Contact Engine + Mix
shape_raw  = hslider("[3]Fault[style:knob][tooltip:Fault character from dense oxidized chatter (0) to sparse failing-jack cutouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob   = hslider("[4]Sag[style:knob][tooltip:Starved-9V rail collapse and contact dropout depth.]", 0.72, 0.0, 1.0, 0.001);
recov_raw  = hslider("[5]Recov[style:knob][tooltip:Squared RC 9V rail recovery time (2 ms micro-crackle to 400 ms molten sag).]", 0.35, 0.0, 1.0, 0.001);
mix_knob   = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full starved chainsaw, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);
level_knob = hslider("[7]Level[style:knob][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Disruptor Coefficients (sweet-spot ~54 Hz fault bandwidth) ---
rate_c     = 0.42;
fc_lp      = 4.0 * pow(2000.0 / 4.0, rate_c);
alpha_lp   = 1.0 - exp(-2.0 * PI * fc_lp / SR);
norm_lp    = 0.58 * sqrt((2.0 - alpha_lp) / max(1.0e-6, alpha_lp));

tau_base_c = 0.35 + 0.25 * min(1.0, shape_raw * 2.0) + 0.28 * max(0.0, (shape_raw - 0.5) * 2.0);
tau_base   = tau_base_c;
beta       = 0.5 + 2.0 * min(1.0, shape_raw * 2.0) + 7.5 * max(0.0, (shape_raw - 0.5) * 2.0);
makeup_f   = 1.0 / max(0.12, 1.0 - 0.88 * tau_base_c);

rec_ms     = (2.0 + 18.0 * shape_raw) + (380.0 * (recov_raw * recov_raw));
rel_coeff  = exp(-1.0 / (0.001 * rec_ms * SR));
sag_eff    = sag_knob * (1.85 - 0.85 * sag_knob);

// --- HM-2 Gyrator & Gain Parameters (Clean EQ-Boost at 0 -> Industrial Annihilation at 100) ---
base_gain  = 0.85 + 7.5 * dist_knob + 60.0 * dist_knob * dist_knob * dist_knob;
g_lo       = (coll_knob - 0.5) * ba.if(coll_knob >= 0.5, 18.0, 16.0);
g_h1       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 18.5, 22.0);
g_h2       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 11.5, 16.0);
eq_comp    = 1.0 - 0.42 * max(0.0, (colh_knob - 0.5) * 2.0);
makeup     = (0.48 + 0.04 * dist_knob) * eq_comp;

// --- SR-Relative Helpers (cutoffs in Hz, time constants in ms) ---
alpha_dc   = 1.0 - exp(-2.0 * PI * 3.5 / SR);
att_th     = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th     = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay  = exp(-1.0 / (0.001 * 18.9 * SR));
cap_charge = 1.0 - exp(-1.0 / (0.001 * 6.5 * SR));

alpha_sub  = 1.0 - exp(-2.0 * PI * 110.0 / SR);
sub_lp(x)  = x : *(alpha_sub) : + ~ *(1.0 - alpha_sub);

dc_block(x) = x - ((alpha_dc * x) : (+ ~ *(1.0 - alpha_dc)));

env_ud(att_s, rel_s, x) = abs(x) : follow ~ _
with {
    att = 1.0 - exp(-1.0 / (att_s * SR));
    rel = 1.0 - exp(-1.0 / (rel_s * SR));
    follow(prev, cur) = prev + ba.if(cur > prev, att, rel) * (cur - prev);
};

// --- Shared Semiconductor Junction Thermal Follower ---
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, att_th, rel_th) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// --- Bistable Fault Shaper ---
shape_fault(prev_sag, raw_noise) = shaped
with {
    lp_noise = raw_noise : *(alpha_lp) : + ~ *(1.0 - alpha_lp) : *(norm_lp);
    u        = max(0.0, lp_noise);
    tau_eff  = tau_base * ba.if(prev_sag > 0.18, 0.50, 1.0);
    n2       = max(0.0, u - tau_eff);
    shaped   = min(1.0, n2 * makeup_f * (1.0 + beta * n2 * n2));
};

// --- Shared Linked-Stereo Sag & Fault Rail ---
coupled_bus_sag(bus_peak, sub_peak, n_shared) = (sag_bus, delta_sag)
with {
    env_hi   = min(1.0, env_ud(0.00035, 0.045, bus_peak * 10.0));
    env_sub  = min(1.0, sub_peak * 6.5);

    state_loop = loop ~ _
    with {
        loop(prev_sag) = (sag_cur, d_sag)
        with {
            spike     = shape_fault(prev_sag, n_shared);
            kick_sag  = 0.48 * sag_eff * env_sub;
            fault_sag = sag_eff * env_hi * spike;
            target    = min(0.995, max(fault_sag, kick_sag));
            decayed   = prev_sag * rel_coeff;
            sag_cur   = max(target, decayed);
            d_sag     = max(0.0, sag_cur - prev_sag) * (0.001 * 0.0227 * SR);
        };
    };

    sag_bus   = state_loop : _, !;
    delta_sag = state_loop : !, _;
};

// --- 4x Oversampled Coupling-Cap + 9V-Starved HM-2 Clipper + Polyphase Halfband ---
hm2_clip(x, asym, pos_lim, neg_lim) =
    0.5 * ((pos_lim - neg_lim) * s + (pos_lim + neg_lim) * s * s) + 0.05
with {
    xc0 = aa.clip(-1.5, 1.5, x);
    xw  = x + 0.35 * asym * xc0 * xc0;
    xc  = aa.clip(-1.0, 1.0, xw * 0.90);
    xc2 = xc * xc;
    s   = xc * (1.875 - xc2 * (1.25 - 0.375 * xc2));
};

// --- Polyphase Halfband 1x->2x->4x Upsampler & 4x->2x->1x Decimator ---
ap1(g, x) = (step(x) ~ _) : !, _
with {
    step(u, wp) = w, g * w + wp with { w = u - g * wp; };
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
    u0 = x : ap1(0.066550) : ap1(0.515760);
    u1 = x : ap1(0.263500) : ap1(0.802235);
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

hm2_cap_step(nb, asym_k, pos_lim, neg_lim, cap, x0, x1, x2, x3) =
    next_cap, c0, c1, c2, c3
with {
    b        = nb - cap;
    c0       = hm2_clip(x0 + b, asym_k, pos_lim, neg_lim);
    c1       = hm2_clip(x1 + b, asym_k, pos_lim, neg_lim);
    c2       = hm2_clip(x2 + b, asym_k, pos_lim, neg_lim);
    u3       = x3 + b;
    c3       = hm2_clip(u3,     asym_k, pos_lim, neg_lim);
    i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
    next_cap = aa.clip(-0.38, 0.38, cap_decay * cap + cap_charge * i_cap);
};

coupled_hm2(x_scaled, nb, asym_k, pos_lim, neg_lim) =
    hb_up4(x_scaled) : (hm2_cap_step(nb, asym_k, pos_lim, neg_lim) ~ _)
    : !, hb_decim4;

// --- Dynamic Diode-Conductance ~6 kHz Fizz Tamer ---
fizz_step(x_eq, fk, prev_y) = prev_y + fk * (x_eq - prev_y);
dyn_fizz_lpf(x_eq, fk) = (fizz_step(x_eq, fk) ~ _);

// --- Blown-Speaker Sub-Band Transformer Saturator ---
sub_sat(x) = xc * (1.48 - 0.26 * xc * xc) * 0.42
with {
    xg = x * (1.6 + 4.4 * dist_knob);
    xc = aa.clip(-1.5, 1.5, xg);
};

// --- HM-2 Chainsaw Gyrator EQ (1.15 kHz & 3.0 kHz stereo SVF bells) + Fizz Tamer ---
hm2_eq_stage(x_clip, fk_fizz, f_h1, f_h2) =
    dyn_fizz_lpf(
        fi.svf.bell(f_h2, 1.05, g_h2,
            fi.svf.bell(f_h1, 1.39, g_h1, x_clip)
        ),
        fk_fizz
    ) * makeup;

// --- Per-Channel Coupled HM-2 + Disruptor Clipper ---
swed_disr_clip(x_hi, dx, sag_bus, delta_sag, temp, n_ch, cal) = dc_block(c_out) * rail_comp
with {
    sag_ch  = aa.clip(0.0, 0.995, sag_bus + 0.09 * sag_bus * n_ch);
    sag2    = sag_ch * sag_ch;
    vca_hi  = max(0.0, 1.0 - sag2);
    dropout = 1.0 - vca_hi;

    bleed_in = (2.0 * dropout * dx) + (n_ch * 0.45 + 0.55) * delta_sag * 0.75;

    // Drive into dying 9V rails + bias choking for spluttering velcro dropouts
    nb_ch     = (0.035 * cal + 0.52 * sag_ch) * (0.45 + 0.55 * dist_knob);
    gain_t    = base_gain * (1.0 - 0.14 * temp + 0.008 * cal) * (0.28 + 0.72 * vca_hi);
    asym_t    = (0.74 * temp + 0.85 * sag_ch + 0.040 * cal) * dist_knob;
    pos_lim_t = max(0.20, 0.88 * (1.0 - 0.35 * temp - 0.72 * sag2));
    neg_lim_t = min(-0.20, -0.96 * (1.0 - 0.18 * temp - 0.48 * sag2));
    // Allow authentic dying-9V choking/dropout rather than boosting collapsed rails back to unity
    rail_comp = 0.45 + 0.55 * vca_hi;

    c_out = coupled_hm2((x_hi + bleed_in) * gain_t, nb_ch, asym_t, pos_lim_t, neg_lim_t);
};

bus_clip(x) = xc * (1.0 - 0.14814815 * xc * xc)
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

process(xL, xR) = (outL, outR)
with {
    nL       = no.noises(2, 0);
    nR       = no.noises(2, 1);
    n_shared = 0.7071 * (nL + nR);

    x_mid    = 0.5 * (xL + xR);
    sub_mid  = sub_lp(x_mid);
    hiL      = xL - sub_mid;
    hiR      = xR - sub_mid;

    bus_peak = max(abs(xL), abs(xR));
    sub_peak = abs(sub_mid);

    rail      = coupled_bus_sag(bus_peak, sub_peak, n_shared);
    sag_bus   = rail : _, !;
    delta_sag = rail : !, _;
    dropout   = 1.0 - max(0.0, 1.0 - sag_bus * sag_bus);

    bus_pwr = min(1.0, 0.29 * max(abs(hiL), abs(hiR)) * base_gain);
    temp    = junction_temp(bus_pwr);

    hi_mid = x_mid - sub_mid;
    dx_bus = (hi_mid - hi_mid') * (0.001 * 0.0227 * SR);

    clipL = swed_disr_clip(hiL, dx_bus, sag_bus, delta_sag, temp, nL,  1.0);
    clipR = swed_disr_clip(hiR, dx_bus, sag_bus, delta_sag, temp, nR, -1.0);

    // Shared dynamic ~6.5 kHz -> ~2.1 kHz fizz tamer coefficient (division-free 1 - exp(-2*pi*fc/SR))
    fc_fizz = max(2100.0, 6500.0 * (1.0 - 0.18 * temp - 0.36 * sag_bus * sag_bus));
    u_fizz  = min(1.30, 2.0 * PI * fc_fizz / SR);
    fk_fizz = u_fizz * (1.0 - u_fizz * (0.455 - 0.092 * u_fizz));

    // Mono 90 Hz HM-2 low gyrator bell delta (preserves stereo width while keeping 6-state halfband in 188B state)
    clip_mid = 0.5 * (clipL + clipR);
    lo_delta = fi.svf.bell(90.0, 1.18, g_lo, clip_mid) - clip_mid;

    eqL   = hm2_eq_stage(clipL + lo_delta + 0.006 * clipR, fk_fizz, 1150.0, 3000.0);
    eqR   = hm2_eq_stage(clipR + lo_delta + 0.006 * clipL, fk_fizz, 1150.0, 3000.0);

    sub_out = sub_sat(sub_mid) * (1.80 * coll_knob) * (1.0 - 0.15 * dropout);
    sumL    = sub_out + eqL * 1.45;
    sumR    = sub_out + eqR * 1.45;
    // 4x oversampled output-bus soft-clip so sub & chainsaw snarl intermodulate cleanly
    wetL    = bus_clip_4x(sumL * 1.05) * 0.66 * level_knob;
    wetR    = bus_clip_4x(sumR * 1.05) * 0.66 * level_knob;
    outL    = xL + mix_knob * (wetL - xL);
    outR    = xR + mix_knob * (wetR - xR);
};
