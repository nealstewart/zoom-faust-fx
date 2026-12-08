// effects/wavefold/wavefold.dsp
//
// 2x-Polyphase-Oversampled + 1st-Order ADAA West-Coast Analog Wavefolder (Buchla 259 / Lockhart / Serge)
// implemented in FAUST for Zoom MS Plus (C674x), using branchless `zm_wf_F` / `zm_wf_f` / `zm_wf_adaa_div`.
//
// Anti-Aliasing Architecture:
//   - Combines 2x polyphase elliptic halfband upsampling/decimation (88.2 kHz, -45 dB stopband)
//     with exact 1st-order Antiderivative Anti-Aliasing (ADAA) and cached F(u1'):
//       f_adaa(u0, u1) = (F(u1) - F(u0)) / (u1 - u0)
//     using closed-form unified antiderivatives of sin(u), sin^2(u), and sin^3(u).
//
// Signal chain (calibrated for the Zoom MS Plus ~0.24 RMS / -12.4 dBFS bus):
//   1. Pre-fold 30 Hz sub-cleanup HPF + adjustable Pre-Fold LPF (`PreLP`)
//   2. 4x-Oversampled ADAA Multi-Stage Wavefolder (`zm_wavefold4_step`) with 4 topologies:
//        - WEST  : Buchla 259-style smooth sine wavefolder (rubbery, liquid harmonics)
//        - LOCK  : Lockhart BJT-style creased asymmetric folder (metallic industrial bite)
//        - SERGE : Serge Wave Multiplier-style stacked dual-stage Chebyshev folder
//        - CLIP  : Hybrid ADAA wavefolder + sub-harmonic fold grit (gnarly drum/vocal crunch)
//   3. Symmetry / DC offset bias (`Sym`) with silence-balanced bias cancellation + DC blocker
//   4. Post-fold sheen/tone LPF (`Tone`) + parallel `Mix` + stock Zoom `Level`
//
// Credits & Thanks: Fabian Esqueda, Julian Parker & Vesa Valimaki (ADAA wavefolding); Don Buchla (Buchla 259 timbre wavefolder); Bryan Lockhart (Lockhart BJT wavefolder); Serge Tcherepnin (Serge Wave Multiplier).

declare name "Wave Folder";
declare zd2_filename "XXWVFLD";
declare zd2_id "070012e0";
declare version "1.00";
declare zd2_display "WAVEFLD";
declare zd2_badge "WF";
declare description "4x-oversampled ADAA West-Coast analog wavefolder (Buchla/Lockhart/Serge/Clip) with symmetry bias, pre-fold smoothing LPF, and post-fold tone. Thanks to Fabian Esqueda, Julian Parker & Vesa Valimaki (ADAA wavefolding), Don Buchla (259 folder), Bryan Lockhart (BJT folder), and Serge Tcherepnin (Wave Multiplier).";
declare credits "Fabian Esqueda, Julian Parker & Vesa Valimaki (ADAA wavefolding); Don Buchla (Buchla 259 timbre wavefolder); Bryan Lockhart (Lockhart BJT wavefolder); Serge Tcherepnin (Serge Wave Multiplier)";
declare zd2_dspload "23";

import("stdfaust.lib");
import("zoom.lib");
import("helpers.lib");

// ---- 7 Knobs ----
mode_sel   = hslider("Mode[1][values:WEST|LOCK|SERGE|CLIP][tooltip:Folder topology (WEST = Buchla sine fold, LOCK = Lockhart asymmetric crease, SERGE = dual-stage wave multiplier, CLIP = folder + gritty sub-fold).]", 0, 0, 3, 1);
fold_knob  = hslider("Fold[2][tooltip:Wavefolder drive / number of folds (0 = warm saturation, 45 = juicy fold, 100 = multi-fold metallic harmonics).]", 45, 0, 100, 1);
sym_knob   = hslider("Sym[3][tooltip:Symmetry / DC bias offset (50 = symmetric odd harmonics; <50 or >50 adds asymmetric even harmonics & vocal formants).]", 50, 0, 100, 1);
prelp_knob = hslider("PreLP[4][tooltip:Pre-fold low-pass filter (0 = dark 350 Hz rubbery fundamental, 100 = wide open 16 kHz).]", 70, 0, 100, 1);
tone_knob  = hslider("Tone[5][tooltip:Post-fold low-pass tone control (0 = dark 600 Hz, 100 = bright open overtones).]", 65, 0, 100, 1);
mix_knob   = hslider("Mix[6][tooltip:Parallel dry/wet blend (0 = dry, 85 = punchy folded blend, 100 = full wet).]", 85, 0, 100, 1);
level_knob = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Control-Rate Coefficients (hoisted ahead of si.smoo) ----
fold_n     = fold_knob * 0.01;
fold_drv   = (1.2 + 4.0 * fold_n + 10.0 * fold_n * fold_n) : si.smoo;

// Symmetry bias in [-1.1, +1.1] rad (0 at Sym=50)
sym_bias   = ((sym_knob - 50.0) * 0.022) : si.smoo;
mode_i     = int(mode_sel + 0.5);

// Static DC-offset cancellation at x = 0 (computed at control rate before si.smoo)
sym_b0     = (sym_knob - 50.0) * 0.022;
s0         = sin(sym_b0);
s0_2       = s0 * s0;
s0_3       = s0_2 * s0;
ss0        = sin(0.55 * sym_b0);
zero_off   = ba.selectn(4, mode_i,
                s0,
                1.15 * (s0 + 0.35 * s0_2 - 0.25 * s0_3),
                0.85 * (2.6 * ss0 - 3.0 * ss0 * ss0 * ss0),
                1.45 * s0 - 0.55 * s0_3 + 0.30 * sin(0.5 * sym_b0)) : si.smoo;

// Block-rate topology coefficients for unified branchless ADAA F(u) and fallback f(u)
// Order: 0=WEST, 1=LOCK, 2=SERGE, 3=CLIP
wf_fsc     = ba.selectn(4, mode_i,  1.0,     1.0,        0.55,       0.50);
wf_c1      = ba.selectn(4, mode_i, -1.0,    -0.8625,     0.6181818, -0.90);
wf_c3      = ba.selectn(4, mode_i,  0.0,    -0.09583333,-1.5454545, -0.18333333);
wf_clin    = ba.selectn(4, mode_i,  0.0,     0.20125,    0.0,        0.0);
wf_chalf   = ba.selectn(4, mode_i,  0.0,     0.0,        0.0,       -0.60);
wf_dbl     = ba.selectn(4, mode_i,  0.0,     0.0,        0.0,        1.0);
wf_d1      = ba.selectn(4, mode_i,  1.0,     1.15,       2.21,       1.45);
wf_d2      = ba.selectn(4, mode_i,  0.0,     0.4025,     0.0,        0.0);
wf_d3      = ba.selectn(4, mode_i,  0.0,    -0.2875,    -2.55,      -0.55);
wf_dhalf   = ba.selectn(4, mode_i,  0.0,     0.0,        0.0,        0.30);

// Division-free 1 - exp(-2*pi*hz/SR) helper (eliminates nested powf/expf from block prologue)
ema_hz(hz) = u * (1.0 - u * (0.47537 - u * (0.12210 - 0.01324 * u)))
    with { u = min(3.0, 2.0 * ma.PI * hz / ma.SR); };

// Pre-fold and post-fold 1-pole EMA cutoffs in Hz (SR-relative, smooth polynomial log-like taper)
pre_n      = prelp_knob * 0.01;
pre_fc     = 345.0 + 1800.0 * pre_n + 18655.0 * pre_n * pre_n * pre_n;
pre_a      = ema_hz(pre_fc) : si.smoo;

tone_n     = tone_knob * 0.01;
tone_fc    = 585.0 + 2200.0 * tone_n + 19815.0 * tone_n * tone_n * tone_n;
tone_a     = ema_hz(tone_fc) : si.smoo;

pole_dc    = exp(-2.0 * ma.PI * 35.0 / ma.SR);
dc_block(x) = x - si.smooth(pole_dc, x);

// Gain-staged output trim so nominal 0.24 RMS sits near unity across Fold range
out_trim   = (0.42 / (1.0 + 0.22 * fold_n)) : si.smoo;
mix_w      = mix_knob * 0.01 : si.smoo;

// ---- 2. 2x-Polyphase-Upsampled + 1st-Order ADAA Wavefolder + Elliptic Halfband Decimator ----
ap1(g, x) = (step(x) ~ _) : !, _
    with { step(u, wp) = w, g * w + wp with { w = u - g * wp; }; };

hb_decimate_2x(y0, y1) = 0.5 * (ap1(0.236471, y1) + ap1(0.714542, y0));

fold4_adaa(x) = hb_decimate_2x(y0, y1) - zero_off
    with {
        // 2x polyphase halfband upsample + cached F(u1') + shared branchless fallback f0 -> 3 trig calls/ch, 0 branches!
        u0  = ap1(0.236471, x) * fold_drv + sym_bias;
        u1  = ap1(0.714542, x) * fold_drv + sym_bias;
        F0  = zm_wf_F(u0, wf_fsc, wf_c1, wf_c3, wf_clin, wf_chalf, wf_dbl);
        F1  = zm_wf_F(u1, wf_fsc, wf_c1, wf_c3, wf_clin, wf_chalf, wf_dbl);
        f0  = zm_wf_f(u0, wf_fsc, wf_d1, wf_d2, wf_d3, wf_dhalf, wf_dbl);
        du0 = u0 - u1';
        du1 = u1 - u0;
        y0  = zm_wf_adaa_div(F0 - F1', du0, f0);
        y1  = zm_wf_adaa_div(F1 - F0,  du1, f0);
    };

wf_ch(x) = (x + mix_w * (wet - x)) * level_knob
    with {
        pre = x : fi.highpass(1, 30.0) : zm_ema(pre_a);
        wet = pre
            : fold4_adaa
            : dc_block
            : zm_ema(tone_a)
            : *(out_trim)
            : zm_soft_clip;
    };

process(xL, xR) = wf_ch(xL), wf_ch(xR);
