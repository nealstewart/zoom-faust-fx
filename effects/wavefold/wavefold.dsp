// effects/wavefold/wavefold.dsp
//
// 4x-Oversampled + 1st-Order ADAA West-Coast Analog Wavefolder (Buchla 259 / Lockhart / Serge)
// implemented in FAUST for Zoom MS Plus (C674x), using `zm_wavefold4_step` (inlined C674x
// ffunction with pure-Faust fallback in `effects/zoom.lib`).
//
// Anti-Aliasing Architecture:
//   - Combines 4x oversampling (176.4 kHz, `[1, 3, 3, 1]/8` sinc^3 decimation) with
//     exact 1st-order Antiderivative Anti-Aliasing (ADAA) on the wavefolder core:
//       f_adaa(u0, u1) = (F(u1) - F(u0)) / (u1 - u0)
//     using closed-form antiderivatives of sin(u), sin^2(u), and sin^3(u).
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
declare zd2_dspload "25";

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

// Pre-fold and post-fold 1-pole EMA cutoffs in Hz (SR-relative)
pre_n      = prelp_knob * 0.01;
pre_fc     = 345.0 * pow(20800.0 / 345.0, pow(max(1.0e-6, pre_n), 1.22));
pre_a      = (1.0 - exp(-2.0 * ma.PI * pre_fc / ma.SR)) : si.smoo;

tone_n     = tone_knob * 0.01;
tone_fc    = 585.0 * pow(22600.0 / 585.0, pow(max(1.0e-6, tone_n), 1.35));
tone_a     = (1.0 - exp(-2.0 * ma.PI * tone_fc / ma.SR)) : si.smoo;

pole_dc    = exp(-2.0 * ma.PI * 35.0 / ma.SR);
dc_block(x) = x - si.smooth(pole_dc, x);

// Gain-staged output trim so nominal 0.24 RMS sits near unity across Fold range
out_trim   = (0.42 / (1.0 + 0.22 * fold_n)) : si.smoo;
mix_w      = mix_knob * 0.01 : si.smoo;

// ---- 2. 4x-Oversampled ADAA Wavefolder Channel ----
fold4_adaa(x) = zm_wavefold4_step(u', u, zero_off, mode_i) ~ _
    with {
        u = x * fold_drv + sym_bias;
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
