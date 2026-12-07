// effects/gnaw/gnaw.dsp
//
// True-Stereo Analog-Physics ProCo RAT Distortion implemented in FAUST (`~` recursive
// state feedback + `'` 1-sample delays) with shared 9V PSU/thermal coupling & PCB crosstalk.
//
// Includes ALL FOUR stateful analog-circuit dynamics + dual-channel stereo coupling:
//   1. Shared Semiconductor Junction Thermal State (`junction_temp(bus_pwr)` via `~` feedback):
//      Loud transients on either channel sag both channels' silicon diode Vf rails
//      and LM308 slew ceiling together (authentic shared 9V rail intermodulation).
//   2. 1/f Brownian Thermal Flicker & Opposing Stereo Component Drift (`+drift` / `-drift`).
//   3. Per-channel Interstage Coupling-Capacitor Charge / Blocking Distortion (`cap_clip`).
//   4. 4x Oversampled (176.4 kHz) Sub-Stepped LM308 Slew Limiter + Hard-Knee 1N914
//      Silicon Diode Clipper (`rat4_ovs` + 4-pole Butterworth decimation), subtle
//      high-passed capacitive PCB crosstalk, and dynamic RAT Filter LPF (`dyn_rat_lpf`).
//
// Credits & Thanks: Scott Burnham & Steve Kiraly (ProCo RAT LM308/diode circuit).

declare name "Gnaw";
declare zd2_filename "XXGNAW";
declare zd2_id "07001120";
declare version "1.00";
declare zd2_display "GNAW";
declare zd2_badge "GN";
declare description "True-stereo 4x oversampled ProCo RAT-style LM308 op-amp slew-rate limiter, silicon diode clipper, shared thermal sag, PCB crosstalk, and backwards tone filter. Thanks to Scott Burnham & Steve Kiraly (ProCo RAT circuit).";
declare credits "Scott Burnham & Steve Kiraly (ProCo RAT LM308/diode circuit)";
declare zd2_dspload "58";

import("stdfaust.lib");
import("zoom.lib");
import("helpers.lib");

// ---- 5 Knobs ----
dist_knob  = hslider("Dist[1][tooltip:LM308 gain + silicon diode distortion amount (0..100).]", 65, 0, 100, 1) * 0.01;
fltr_knob  = hslider("Fltr[2][tooltip:Classic RAT backwards Filter tone control (0 = bright, 100 = dark).]", 30, 0, 100, 1) * 0.01;
tight_knob = hslider("Tight[3][tooltip:Pre-clip bass cut / Ruetz mod (0 = fat 60 Hz, 100 = tight 320 Hz).]", 45, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[4][tooltip:Parallel dry/wet blend (100 = full distortion, 60-85 great on vocals).]", 85, 0, 100, 1) * 0.01;
level_knob = hslider("Level[5][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. 1/f Brownian Thermal Flicker & Base Circuit Parameters ----
SR         = ma.SR;
PI         = ma.PI;
pole_drift = exp(-2.0 * PI * 0.50 / SR);
drift      = aa.clip(-1.0, 1.0, ((1.0 - pole_drift) * 80.0 * no.noise) : (+ ~ *(pole_drift)));
tight_hz   = 60.0 + 260.0 * tight_knob;
base_gain  = 1.5 + 4.5 * dist_knob + 38.0 * dist_knob * dist_knob * dist_knob;
f_curve    = fltr_knob * (1.5 - 0.5 * fltr_knob);
makeup     = (0.56 - 0.10 * dist_knob) * level_knob;

// SR-relative time constants (ms) & filter cutoffs (Hz)
att_th     = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th     = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay  = exp(-1.0 / (0.001 * 18.9 * SR));
cap_charge = 1.0 - exp(-1.0 / (0.001 * 6.5 * SR));
pole_dc    = exp(-2.0 * PI * 35.0 / SR);
dc_block(x) = x - si.smooth(pole_dc, x);

// ---- 2. Shared Semiconductor Junction Temperature Follower (`~` recursive state) ----
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, att_th, rel_th) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// ---- 3. 4x Oversampled (176.4 kHz) LM308 Slew + Coupling-Cap 1N914 Diode + Polyphase Halfband ----
slew1(s, target, ms) = rat_slew_step(s, target, ms);

// Branchless C1-smooth asymmetric 1N914 diode clipper (unit small-signal slope, +0.85*pos_sc / -0.85*neg_sc rails)
rat_clip(x, pos_sc, neg_sc, asym_k) =
    0.425 * ((pos_sc + neg_sc) * s + (pos_sc - neg_sc) * s * s)
    with {
        xw = x + asym_k * x * abs(x);
        xc = aa.clip(-1.0, 1.0, xw * 0.7843137);
        s  = xc * (1.5 - 0.5 * xc * xc);
    };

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
    hb_up4(x) : (rat4_step(nb, ms, pos_sc, neg_sc, asym_k) ~ (_, _))
    : !, !, hb_decim4;

// ---- 4. Dynamic Diode-Conductance RAT Post-Filter (`~` state) ----
rat_lpf_step(ac, lp_k, prev_y) = prev_y + lp_k * (ac - prev_y);
dyn_rat_lpf(ac, lp_k) = (rat_lpf_step(ac, lp_k) ~ _);

// ---- True-Stereo Thermally Coupled RAT with Capacitive PCB Crosstalk & 5% Hardware Trim ----
rat_stage(x_hp, temp, ch_drift, cal) =
    dc_block(rat4_ovs(x_hp * gain_t, n_bias_ch, max_slew_t, pos_scale_t, neg_scale_t, asym_t))
    with {
        n_bias_ch   = (0.067 * ch_drift + 0.035 * cal) * dist_knob;
        gain_t      = base_gain * (1.0 - 0.173 * temp + 0.171 * ch_drift + 0.008 * cal);
        pos_scale_t = max(0.25, 1.0 - 0.58 * temp + 0.07 * ch_drift);
        neg_scale_t = max(0.25, 1.0 - 0.203 * temp - 0.07 * ch_drift);
        asym_t      = (0.74 * temp + 0.18 * ch_drift + 0.050 * cal) * dist_knob;
        // Physical LM308 slew rate in normalized units/ms (`0.001 * SR` base samples/ms)
        slew_per_ms = max(3.97, (11.47 - 5.29 * dist_knob) * (1.0 - 0.35 * temp + 0.07 * ch_drift + 0.050 * cal));
        max_slew_t  = slew_per_ms / (0.001 * SR);
    };

process(xL, xR) = (xL + mix_knob * (wetL - xL)), (xR + mix_knob * (wetR - xR))
    with {
        // Realistic +/-10% input & tone ceramic/film capacitor tolerance between L and R RAT channels
        hpL      = fi.highpass(1, tight_hz * 0.90, xL);
        hpR      = fi.highpass(1, tight_hz * 1.10, xR);
        // Shared 9V rail thermal sag (intermodulates both channels under stereo peaks)
        bus_pwr  = min(1.0, 0.338 * max(abs(hpL), abs(hpR)) * base_gain);
        temp     = junction_temp(bus_pwr);
        // Subtle capacitive stereo PCB crosstalk into the diode/LM308 clipper (SR-scaled 0.0227 ms derivative)
        xt_scale = 0.001 * 0.02268 * SR;
        xtL      = 0.020 * (0.15 * hpR + 0.85 * (hpR - hpR') * xt_scale);
        xtR      = 0.020 * (0.15 * hpL + 0.85 * (hpL - hpL') * xt_scale);
        clipL    = rat_stage(hpL + xtL, temp, drift, 1.0);
        clipR    = rat_stage(hpR + xtR, temp, -drift, -1.0);
        // Backwards RAT filter cutoff in Hz (~10.6 kHz wide-open down to ~1.06 kHz dark, sagging under thermal load)
        bright   = 1.0 - f_curve;
        fc_base  = (1058.0 + 9570.0 * bright * bright) * (1.0 - 0.39 * temp);
        u_ratL   = min(3.0, 2.0 * PI * max(590.0, 0.85 * fc_base * (1.0 + 0.09 * drift)) / SR);
        u_ratR   = min(3.0, 2.0 * PI * max(590.0, 1.18 * fc_base * (1.0 - 0.09 * drift)) / SR);
        lp_kL    = u_ratL * (1.0 - u_ratL * (0.47537 - u_ratL * (0.12210 - 0.01324 * u_ratL)));
        lp_kR    = u_ratR * (1.0 - u_ratR * (0.47537 - u_ratR * (0.12210 - 0.01324 * u_ratR)));
        wetL     = dyn_rat_lpf(clipL, lp_kL) * makeup;
        wetR     = dyn_rat_lpf(clipR, lp_kR) * makeup;
    };
