// effects/octring/octring.dsp
//
// True-Stereo Hellektro Octave / Ring-Mod Gated Velcro Fuzz implemented in FAUST
// with shared starved-BJT PSU/thermal coupling, stereo-linked gate, and detuned stereo ring carrier.
//
// Credits & Thanks: Roger Mayer (Octavia full-wave rectifier octave-fuzz circuit).

declare name "Oct Ring";
declare zd2_filename "XXOCTRG";
declare zd2_id "07001150";
declare version "1.00";
declare zd2_display "OCT RING";
declare zd2_badge "SH";
declare description "True-stereo Hellektro Octave/Ring-Mod Fuzz: isolated dual full-wave rectifier octave gnarl, detuned stereo ring modulator, shared starved-BJT gate/sag, and 4x oversampled gated velcro fuzz. Thanks to Roger Mayer (Octavia octave-fuzz rectifier).";
declare credits "Roger Mayer (Octavia full-wave rectifier octave-fuzz circuit)";
declare zd2_dspload "42";

import("stdfaust.lib");
import("zoom.lib");

// ---- 6 Knobs ----
fuzz_knob  = hslider("Fuzz[1][tooltip:Gated velcro fuzz drive (0..100).]", 60, 0, 100, 1) * 0.01;
oct_knob   = hslider("Oct[2][tooltip:Octavia/Superfuzz full-wave rectifier upper-octave gnarl (0..100).]", 55, 0, 100, 1) * 0.01;
ring_knob  = hslider("Ring[3][tooltip:Internal sine-carrier Ring Modulator depth (0 = pure octave fuzz, 100 = full robotic ring).]", 35, 0, 100, 1) * 0.01;
freq_raw   = hslider("Freq[4][tooltip:Ring Mod carrier frequency (40 Hz demonic growl -> 1200 Hz metallic shriek).]", 35, 0, 100, 1) * 0.01;
freq_hz    = 40.0 + 1160.0 * freq_raw * freq_raw;
mix_knob   = hslider("Mix[5][tooltip:Parallel dry/wet blend (60-85 keeps vocals intelligible while ripping).]", 80, 0, 100, 1) * 0.01;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);

// ---- 1. Thermal & Carrier Setup ----
SR         = ma.SR;
PI         = ma.PI;
pole_drift = exp(-2.0 * PI * 0.50 / SR);
drift      = aa.clip(-1.0, 1.0, ((1.0 - pole_drift) * 80.0 * no.noise) : (+ ~ *(pole_drift)));
base_gain  = 2.2 + 40.0 * fuzz_knob * fuzz_knob;
dry_ring   = 1.0 - ring_knob;
makeup     = (0.40 + 0.42 * (1.0 - fuzz_knob) * (1.0 - fuzz_knob)) * level_knob;

// SR-relative time constants (ms) & filter cutoffs (Hz)
att_th     = 1.0 - exp(-1.0 / (0.001 * 61.0 * SR));
rel_th     = 1.0 - exp(-1.0 / (0.001 * 270.0 * SR));
cap_decay  = exp(-1.0 / (0.001 * 16.2 * SR));
cap_charge = 1.0 - exp(-1.0 / (0.001 * 5.4 * SR));
pole_dc    = exp(-2.0 * PI * 28.1 / SR);
alpha_rect = 1.0 - exp(-2.0 * PI * 35.2 / SR);
pole_hpL   = exp(-2.0 * PI * 108.2 / SR);
pole_hpR   = exp(-2.0 * PI * 132.5 / SR);

// ---- 2. Shared Starved-BJT Junction Temperature Follower (`~` state) ----
temp_step(pwr, prev_temp) = prev_temp + ba.if(pwr > prev_temp, att_th, rel_th) * (pwr - prev_temp);
junction_temp(pwr) = (temp_step(pwr) ~ _);

// ---- 3. 4x Oversampled Full-Wave Rectifier + Velcro Fuzz + Polyphase Halfband ----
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

oct_shape(x, dc) = x + oct_knob * ((sqrt(x * x + 0.0004) - 0.02 - dc) * 1.8 - x);

velcro_clip(x, asym, pos_lim, neg_lim) =
    0.5 * ((pos_lim - neg_lim) * s + (pos_lim + neg_lim) * s * s)
    with {
        xc0 = aa.clip(-1.5, 1.5, x);
        xw  = (x + 0.35 * asym * xc0 * xc0 + 0.05) * 0.78;
        xc  = aa.clip(-1.0, 1.0, xw);
        xc2 = xc * xc;
        s   = xc * (1.875 - xc2 * (1.25 - 0.375 * xc2));
    };

velcro_cap_step(dc, rm, nb, gn, asym_k, pos_lim, neg_lim, cap, x0, x1, x2, x3) =
    next_cap, c0, c1, c2, c3
    with {
        b        = nb - cap;
        c0       = velcro_clip(oct_shape(x0, dc) * rm * gn + b, asym_k, pos_lim, neg_lim);
        c1       = velcro_clip(oct_shape(x1, dc) * rm * gn + b, asym_k, pos_lim, neg_lim);
        c2       = velcro_clip(oct_shape(x2, dc) * rm * gn + b, asym_k, pos_lim, neg_lim);
        u3       = oct_shape(x3, dc) * rm * gn + b;
        c3       = velcro_clip(u3,                              asym_k, pos_lim, neg_lim);
        i_cap    = aa.clip(-1.5, 1.5, u3 - c3);
        next_cap = aa.clip(-0.42, 0.42, cap_decay * cap + cap_charge * i_cap);
    };
coupled_velcro(x_hp, dc, rm, nb, gn, asym_k, pos_lim, neg_lim) =
    hb_up4(x_hp) : (velcro_cap_step(dc, rm, nb, gn, asym_k, pos_lim, neg_lim) ~ _)
    : !, hb_decim4;

// ---- 4. Dynamic Diode-Conductance ~4.1 kHz Fizz Tamer (`~` state) ----
fizz_step(x_dc, fk, prev_y) = prev_y + fk * (x_dc - prev_y);
dyn_fizz_lpf(x_dc, fk) = (fizz_step(x_dc, fk) ~ _);

// ---- Per-Channel OctRing with Shared Starved-BJT State & Analog Calibration Trim ----
octring_ch(x_hp, ring_mod, g_open, temp, ch_drift, cal) =
    dyn_fizz_lpf(
        gated - (gated : si.smooth(pole_dc)),
        fizz_k_t
    ) * makeup
    with {
        rect_dc   = ((sqrt(x_hp * x_hp + 0.0004) - 0.02) * alpha_rect) : (+ ~ *(1.0 - alpha_rect));
        n_bias_ch = (0.067 * ch_drift + 0.035 * cal) * fuzz_knob;
        gain_t    = base_gain * (1.0 - 0.173 * temp + 0.171 * ch_drift + 0.008 * cal);
        asym_t    = (0.74 * temp + 0.18 * ch_drift + 0.055 * cal) * fuzz_knob;
        pos_lim_t = max(0.25, 0.90 * (1.0 - 0.58 * temp + 0.07 * ch_drift));
        neg_lim_t = min(-0.25, -0.96 * (1.0 - 0.203 * temp - 0.07 * ch_drift));
        fc_fizz   = 4070.0 * (1.0 + 0.14 * cal) * (1.0 - 0.18 * temp);
        u_fizz    = min(1.30, 2.0 * PI * fc_fizz / SR);
        fizz_k_t  = u_fizz * (1.0 - u_fizz * (0.455 - 0.092 * u_fizz));
        gated     = coupled_velcro(x_hp, rect_dc, ring_mod, n_bias_ch, gain_t, asym_t, pos_lim_t, neg_lim_t) * g_open;
    };

// Phase-aligned true-stereo parallel blend with shared starved-BJT gate/sag & L/R calibration trim
process(xL, xR) = (dryL + mix_knob * (wetL - dryL)), (dryR + mix_knob * (wetR - dryR))
    with {
        // Phase-aligned dry path matching the 12-float hb_up4 + hb_decim4 round-trip (<0.58 dB comb error 50Hz..14kHz)
        dryL     = xL : ap1(-0.310) : ap1(-0.310);
        dryR     = xR : ap1(-0.310) : ap1(-0.310);
        // Realistic +/-10% input coupling cap tolerance (108.2 Hz vs 132.5 Hz)
        hpL      = xL - (xL : si.smooth(pole_hpL));
        hpR      = xR - (xR : si.smooth(pole_hpR));
        // Shared starved-BJT gate & thermal sag across both channels
        bus_pk   = max(abs(hpL), abs(hpR));
        gate_env = an.amp_follower_ud(0.002, 0.045, bus_pk);
        temp     = junction_temp(min(1.0, 0.338 * bus_pk * base_gain));
        g_thresh = 0.002 + 0.0014 * temp;
        g_open   = aa.clip(0.0, 1.0, (gate_env - g_thresh) * 100.0);
        // Subtle stereo carrier trim (0.8%) + 10% ceramic cap / BJT hardware tolerance
        rmL      = dry_ring + ring_knob * zm_osc(freq_hz);
        rmR      = dry_ring + ring_knob * zm_osc(freq_hz * 1.008);
        wetL     = octring_ch(hpL, rmL, g_open, temp, drift, 1.0);
        wetR     = octring_ch(hpR, rmR, g_open, temp, -drift, -1.0);
    };
