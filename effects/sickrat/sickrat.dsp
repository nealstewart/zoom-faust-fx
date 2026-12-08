// effects/sickrat/sickrat.dsp
//
// Sick Rat (Broken Series #3: Contact Disruptor × ProCo RAT LM308)
// Starved LM308 op-amp slew-rate collapse + intermittent cold-soldered 1N914
// clipping diode leg + oxide-diode arc into the backwards RAT Filter LPF,
// with Ruetz-style sub-anchor control.
//
// Credits & Thanks: Scott Burnham & Steve Kiraly (ProCo RAT circuit).

declare name "Sick Rat";
declare zd2_name "Sick Rat";
declare zd2_filename "XXSICKRT";
declare zd2_id "070013b0";
declare version "1.00";
declare zd2_display "SICK RAT";
declare zd2_badge "SR";
declare description "Failing ProCo RAT LM308 distortion coupled with Contact Disruptor: sag-driven LM308 slew collapse, intermittent 1N914 diode lift, oxide-diode arc into the backwards RAT filter, and Ruetz sub-anchor. Thanks to Scott Burnham & Steve Kiraly.";
declare credits "Scott Burnham & Steve Kiraly (ProCo RAT circuit)";
declare zd2_dspload "50.18";

import("stdfaust.lib");
import("helpers.lib");

// --- 6-Knob Broken Series Layout ---
// Page 1: Core ProCo RAT
dist_knob  = hslider("[0]Dist[style:knob][tooltip:LM308 gain + 1N914 silicon diode drive.]", 0.72, 0.0, 1.0, 0.001);
fltr_knob  = hslider("[1]Fltr[style:knob][tooltip:Classic RAT backwards Filter tone control (0 = bright, 100 = dark).]", 0.25, 0.0, 1.0, 0.001);
tight_knob = hslider("[2]Tight[style:knob][tooltip:Sub-anchor / Ruetz bass cut (0 = massive sub, 100 = tight RAT bark).]", 0.35, 0.0, 1.0, 0.001);

// Page 2: Broken Contact Engine + Mix
shape_raw  = hslider("[3]Fault[style:knob][tooltip:Fault character from dense oxidized chatter (0) to sparse failing-jack cutouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob   = hslider("[4]Sag[style:knob][tooltip:LM308 slew-rate collapse and intermittent 1N914 diode-lift depth.]", 0.72, 0.0, 1.0, 0.001);
recov_raw  = hslider("[5]Recov[style:knob][tooltip:Squared RC recovery time (2 ms micro-crackle to 400 ms molten sludge).]", 0.35, 0.0, 1.0, 0.001);
mix_knob   = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full starved RAT, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);
level_knob = hslider("[7]Level[style:knob][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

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

// --- Core RAT Parameters (Cranked for Molten Industrial Filth) ---
base_gain  = 2.0 + 9.0 * dist_knob + 64.0 * dist_knob * dist_knob * dist_knob;
f_curve    = fltr_knob * (1.5 - 0.5 * fltr_knob);
makeup     = 0.54 - 0.10 * dist_knob;

// --- SR-Relative Constants & Helpers (cutoffs in Hz, time constants in ms) ---
alpha_dc   = 1.0 - exp(-2.0 * PI * 3.5 / SR);
att_th     = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th     = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay  = exp(-1.0 / (0.001 * 18.9 * SR));
cap_charge = 1.0 - exp(-1.0 / (0.001 * 6.5 * SR));

ap1(g, x) = (step(x) ~ _) : !, _
with {
    step(u, wp) = w, g * w + wp with { w = u - g * wp; };
};
hb_decimate_2x(y0, y1) = 0.5 * (ap1(0.236471, y1) + ap1(0.714542, y0));

fc_sub    = 95.0 + 115.0 * tight_knob;
alpha_sub = 1.0 - exp(-2.0 * PI * fc_sub / SR);
sub_lp(x) = x : *(alpha_sub) : + ~ *(1.0 - alpha_sub);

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
    env_hi  = min(1.0, env_ud(0.00035, 0.045, bus_peak * 10.0));
    env_sub = min(1.0, sub_peak * 6.5);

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

// --- 4x Oversampled (176.4 kHz) LM308 Slew Limiter + 1N914 Silicon Diode Clipper ---
slew1(s, target, ms) = rat_slew_step(s, target, ms);

// Branchless C1-smooth asymmetric 1N914 diode clipper (unit small-signal slope, +0.85*pos_sc / -0.85*neg_sc rails)
rat_clip(x, pos_sc, neg_sc, asym_k) =
    0.425 * ((pos_sc + neg_sc) * s + (pos_sc - neg_sc) * s * s)
with {
    xw = x + asym_k * x * abs(x);
    xc = aa.clip(-1.0, 1.0, xw * 0.7843137);
    s  = xc * (1.5 - 0.5 * xc * xc);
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

// 6-state elliptic polyphase halfband 1x->2x->4x upsampler (-63 dB @ 34..44k, -68 dB @ 70..88k, 0.0 dB to 16k)
hb_up4_rat(x) = x0, x1, x2, x3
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

hb_decim4_rat(c0, c1, c2, c3) =
    0.5 * ((d1 : ap1(0.066550) : ap1(0.515760)) + (d0 : ap1(0.263500) : ap1(0.802235)))
with {
    a  = ap1_2ticks(0.126000, c1, c3);
    b  = ap1_2ticks(0.565000, c0, c2);
    d0 = 0.5 * ((a : _, !) + (b : _, !));
    d1 = 0.5 * ((a : !, _) + (b : !, _));
};

rat4_step(nb, ms, pos_sc, neg_sc, asym_k, s_prev, cap, x0, x1, x2, x3) =
    s3, next_cap, c0, c1, c2, c3
with {
    b        = nb - cap;
    s0       = slew1(s_prev, x0, ms);
    c0       = rat_clip(s0 + b, pos_sc, neg_sc, asym_k);
    s1       = slew1(s0,     x1, ms);
    c1       = rat_clip(s1 + b, pos_sc, neg_sc, asym_k);
    s2       = slew1(s1,     x2, ms);
    c2       = rat_clip(s2 + b, pos_sc, neg_sc, asym_k);
    s3       = slew1(s2,     x3, ms);
    u3       = s3 + b;
    c3       = rat_clip(u3, pos_sc, neg_sc, asym_k);
    i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
    next_cap = aa.clip(-0.38, 0.38, cap_decay * cap + cap_charge * i_cap);
};

rat4_ovs(x, nb, ms, pos_sc, neg_sc, asym_k) =
    hb_up4_rat(x) : (rat4_step(nb, ms, pos_sc, neg_sc, asym_k) ~ (_, _))
    : !, !, hb_decim4_rat;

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
sick_rat_stage(x_hi, dx, sag_bus, delta_sag, temp, n_ch, cal) = dc_block(c_out) * rail_comp
with {
    sag_ch  = aa.clip(0.0, 0.995, sag_bus + 0.09 * sag_bus * n_ch);
    sag2    = sag_ch * sag_ch;
    vca_hi  = max(0.0, 1.0 - sag2);
    dropout = 1.0 - vca_hi;

    bleed_in = (2.0 * dropout * dx) + (n_ch * 0.45 + 0.55) * delta_sag * 0.75;

    // Cold-soldered 1N914 diode lift + collapsing LM308 slew ceiling & authentic sag choking
    nb_ch       = (0.040 * cal + 0.55 * sag_ch) * (0.45 + 0.55 * dist_knob);
    gain_t      = base_gain * (1.0 - 0.14 * temp + 0.008 * cal) * (0.28 + 0.72 * vca_hi);
    pos_scale_t = max(0.10, (1.0 - 0.42 * temp) * (1.0 - 0.84 * sag2));
    neg_scale_t = max(0.32, (1.0 - 0.16 * temp) * (1.0 - 0.25 * sag2));
    asym_t      = (0.74 * temp + 0.95 * sag_ch + 0.050 * cal) * dist_knob;
    // Physical LM308 slew rate in normalized units/ms (`0.001 * SR` samples/ms)
    slew_per_ms = max(1.98, (12.35 - 5.29 * dist_knob) * (1.0 - 0.30 * temp + 0.050 * cal) * (1.0 - 0.72 * sag2));
    max_slew_t  = slew_per_ms / (0.001 * SR);
    rail_comp   = 0.45 + 0.55 * vca_hi;

    c_out = rat4_ovs((x_hi + bleed_in) * gain_t, nb_ch, max_slew_t, pos_scale_t, neg_scale_t, asym_t);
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

    bus_pwr = min(1.0, 0.338 * max(abs(hiL), abs(hiR)) * base_gain);
    temp    = junction_temp(bus_pwr);

    // Shared capacitive differentiator serves both in-loop air-gap bleed and L<->R PCB crosstalk
    dxL   = (hiL - hiL') * (0.001 * 0.0227 * SR);
    dxR   = (hiR - hiR') * (0.001 * 0.0227 * SR);

    clipL = sick_rat_stage(hiL + 0.008 * dxR, dxL, sag_bus, delta_sag, temp, nL,  1.0);
    clipR = sick_rat_stage(hiR + 0.008 * dxL, dxR, sag_bus, delta_sag, temp, nR, -1.0);

    // Backwards RAT filter cutoff in Hz (~12 kHz wide-open down to ~500 Hz dark, sagging under load)
    // Division-free 4th-order Horner approx of 1 - exp(-2*pi*fc/SR) on u in [0, 3.0] (<0.4% err, 0 sh_fdiv)
    bright      = 1.0 - f_curve;
    fc_rat_base = (500.0 + 11500.0 * bright * bright) * (1.0 - 0.30 * temp) * (1.0 - 0.45 * sag_bus * sag_bus);
    u_ratL      = min(3.0, 2.0 * PI * max(280.0, 0.82 * fc_rat_base) / SR);
    u_ratR      = min(3.0, 2.0 * PI * max(280.0, 1.22 * fc_rat_base) / SR);
    lp_kL       = u_ratL * (1.0 - u_ratL * (0.47537 - u_ratL * (0.12210 - u_ratL * 0.01324)));
    lp_kR       = u_ratR * (1.0 - u_ratR * (0.47537 - u_ratR * (0.12210 - u_ratR * 0.01324)));

    wetL  = dyn_rat_lpf(clipL, lp_kL) * makeup;
    wetR  = dyn_rat_lpf(clipR, lp_kR) * makeup;

    sub_out = sub_sat(sub_mid) * 1.65 * (1.0 - tight_knob) * (1.0 - 0.15 * dropout);
    sumL    = sub_out + wetL * 1.65;
    sumR    = sub_out + wetR * 1.65;
    fullL   = bus_clip_4x(sumL * 1.25) * 0.49 * level_knob;
    fullR   = bus_clip_4x(sumR * 1.25) * 0.49 * level_knob;
    outL    = xL + mix_knob * (fullL - xL);
    outR    = xR + mix_knob * (fullR - xR);
};
