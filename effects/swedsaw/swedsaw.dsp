// effects/swedsaw/swedsaw.dsp
//
// True-Stereo Boss HM-2 Heavy Metal ("Chainsaw") Distortion implemented in FAUST
// with shared 9V PSU/thermal sag and pre-gyrator capacitive PCB crosstalk.
//
// Credits & Thanks: Yoshinori Ikegami (Boss HM-2 Heavy Metal gyrator-EQ distortion circuit).

declare name "Swed Saw";
declare zd2_filename "XXSWDSAW";
declare zd2_id "07001140";
declare version "1.00";
declare zd2_display "SWED SAW";
declare zd2_badge "SW";
declare description "True-stereo high-gain Swedish chainsaw distortion with shared thermal sag, PCB crosstalk, and dual-band resonant mid/high gyrator EQ. Thanks to Yoshinori Ikegami (Boss HM-2 gyrator-EQ distortion circuit).";
declare credits "Yoshinori Ikegami (Boss HM-2 Heavy Metal gyrator-EQ distortion circuit)";
declare zd2_dspload "58";

import("stdfaust.lib");
import("zoom.lib");

// ---- 5 Knobs ----
dist_knob  = hslider("Dist[1][tooltip:Cascaded dual-stage chainsaw clipping gain (0..100; dime it for Swedish buzz!).]", 75, 0, 100, 1) * 0.01;
coll_knob  = hslider("Col L[2][tooltip:HM-2 ~90 Hz active gyrator low punch (50 = neutral, 100 = dimed wall).]", 75, 0, 100, 1) * 0.01;
colh_knob  = hslider("Col H[3][tooltip:HM-2 ~1.15 kHz + ~3.0 kHz active gyrator chainsaw snarl (50 = neutral, 100 = full buzz).]", 85, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[4][tooltip:Parallel dry/wet blend (100 = pure chainsaw, 65-85 keeps vocals razor-clear).]", 85, 0, 100, 1) * 0.01;
level_knob = hslider("Level[5][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);

// ---- 1. Thermal & Gyrator Control Parameters ----
SR         = ma.SR;
PI         = ma.PI;
pole_drift = exp(-2.0 * PI * 0.50 / SR);
drift      = aa.clip(-1.0, 1.0, ((1.0 - pole_drift) * 80.0 * no.noise) : (+ ~ *(pole_drift)));
base_gain  = 1.8 + 6.2 * dist_knob + 50.0 * dist_knob * dist_knob * dist_knob;

g_lo       = (coll_knob - 0.5) * ba.if(coll_knob >= 0.5, 15.2, 5.2);
g_h1       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 16.8, 5.6);
g_h2       = (colh_knob - 0.5) * ba.if(colh_knob >= 0.5, 9.6, 4.8);
eq_comp    = 1.0 - 0.30 * colh_knob;
makeup     = (0.48 + 0.04 * dist_knob) * eq_comp * level_knob;

// SR-relative time constants (ms) & filter cutoffs (Hz)
att_th     = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th     = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay  = exp(-1.0 / (0.001 * 18.9 * SR));
cap_charge = 1.0 - exp(-1.0 / (0.001 * 6.5 * SR));
pole_dc    = exp(-2.0 * PI * 28.1 / SR);
pole_in_hp = exp(-2.0 * PI * 163.3 / SR);

// ---- 2. Shared Semiconductor Junction Temperature Follower (`~` state) ----
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, att_th, rel_th) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// ---- 3. 4x Oversampled Coupling-Cap + Dual-Stage HM-2 Clipper + Polyphase Halfband ----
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

hm2_clip(x, asym, pos_lim, neg_lim) =
    0.5 * ((pos_lim - neg_lim) * s + (pos_lim + neg_lim) * s * s) + 0.05
    with {
        xc0 = aa.clip(-1.5, 1.5, x);
        xw  = x + 0.35 * asym * xc0 * xc0;
        xc  = aa.clip(-1.0, 1.0, xw * 0.85);
        xc2 = xc * xc;
        s   = xc * (1.875 - xc2 * (1.25 - 0.375 * xc2));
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

// ---- 4. Dynamic Diode-Conductance ~4.3 kHz Fizz Tamer (`~` state) ----
fizz_step(x_eq, fk, prev_y) = prev_y + fk * (x_eq - prev_y);
dyn_fizz_lpf(x_eq, fk) = (fizz_step(x_eq, fk) ~ _);

// ---- Per-Channel HM-2 Clipper + Dual-Gyrator EQ with 5% Hardware Cap Trim ----
hm2_clip_stage(x_hp, temp, ch_drift, cal) =
    c_out - (c_out : si.smooth(pole_dc))
    with {
        n_bias_ch = (0.067 * ch_drift + 0.030 * cal) * dist_knob;
        gain_t    = base_gain * (1.0 - 0.173 * temp + 0.171 * ch_drift + 0.008 * cal);
        asym_t    = (0.74 * temp + 0.18 * ch_drift + 0.040 * cal) * dist_knob;
        pos_lim_t = max(0.25, 0.88 * (1.0 - 0.58 * temp + 0.07 * ch_drift));
        neg_lim_t = min(-0.25, -0.96 * (1.0 - 0.203 * temp - 0.07 * ch_drift));
        c_out     = coupled_hm2(x_hp * gain_t, n_bias_ch, asym_t, pos_lim_t, neg_lim_t);
    };

hm2_eq_stage(x_clip, fk_fizz, f_lo, f_h1, f_h2) =
    dyn_fizz_lpf(
        fi.svf.bell(f_h2, 1.05, g_h2,
            fi.svf.bell(f_h1, 1.39, g_h1,
                fi.svf.bell(f_lo, 1.18, g_lo, x_clip)
            )
        ),
        fk_fizz
    ) * makeup;

// True-stereo parallel blend with shared thermal sag, PCB crosstalk & independent gyrator cap spread
process(xL, xR) = (xL + mix_knob * (wetL - xL)), (xR + mix_knob * (wetR - xR))
    with {
        sub_mid = (0.5 * (xL + xR)) : si.smooth(pole_in_hp);
        hpL     = xL - sub_mid;
        hpR     = xR - sub_mid;
        // Shared 9V rail thermal sag across L & R
        bus_pwr = min(1.0, 0.29 * max(abs(hpL), abs(hpR)) * base_gain);
        temp    = junction_temp(bus_pwr);
        fc_fizz = 4325.0 * (1.0 - 0.18 * temp);
        u_fizz  = min(1.30, 2.0 * PI * fc_fizz / SR);
        fk_fizz = u_fizz * (1.0 - u_fizz * (0.455 - 0.092 * u_fizz));
        // Dual HM-2 clippers + post-clipper PCB crosstalk (~-44 dB) into alternating +/-5.5% gyrator caps
        clipL   = hm2_clip_stage(hpL, temp, drift, 1.0);
        clipR   = hm2_clip_stage(hpR, temp, -drift, -1.0);
        wetL    = hm2_eq_stage(clipL + 0.006 * clipR, fk_fizz, 95.0, 1085.0, 3165.0);
        wetR    = hm2_eq_stage(clipR + 0.006 * clipL, fk_fizz, 85.0, 1215.0, 2835.0);
    };
