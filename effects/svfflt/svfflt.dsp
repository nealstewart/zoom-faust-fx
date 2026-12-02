// effects/svfflt/svfflt.dsp
//
// 2x-Oversampled 6-Type Circuit-Accurate ZDF Analog Filter for Zoom MS Plus (C674x).
// Faust handles UI, metadata, smoothing, HPF, pre-drive, DC-blocking, and gain staging;
// `effects/svfflt/helpers.h` executes ONLY the selected filter topology per sample:
//   - CLEAN  : Linear 12 dB/oct Cytomic/TPT SVF (k in [0.04, 2.0])
//   - MS20   : Exact Will Pirkle / Zavalishin Korg35 Sallen-Key (K in [0.01, 1.96], diode clip)
//   - LADDER : Exact Moog 24 dB/oct 4-pole ZDF Ladder (Lorenzo Della Cioppa (1-G) fix, k in [0, 3.90])
//   - DIODE  : Exact TB-303 ~18 dB/oct ZDF Diode Ladder (Zavalishin/Pirkle AN-6, k in [0, 16.4])
//   - WASP   : EDP Wasp SVF (CA3080 OTA input sat + 5V CD4069UB CMOS dual-integrator clip)
//   - SHERMN : Sherman Filterbank / Polivoks-style hot asymmetric nonlinear SVF
//
// Focused 6-knob layout: Type, Mode (LP/BP/HP), Freq, Res, Drive, Level.

declare name "SVF Filter";
declare zd2_filename "XXSVFFLT";
declare zd2_id "07001160";
declare version "2.20";
declare zd2_display "SVF FLT";
declare zd2_badge "SF";
declare description "2x-oversampled 6-type ZDF analog filter (CLEAN SVF, Korg35 MS-20, Moog 24 dB Ladder, TB-303 Diode Ladder, Wasp CMOS, Sherman) with LP/BP/HP modes.";
declare zd2_dspload "25";

import("stdfaust.lib");
import("zoom.lib");
import("helpers.lib");

// ---- 6 Focused Knobs ----
type_sel   = hslider("Type[1][values:CLEAN|MS20|LADDER|DIODE|WASP|SHERMN][tooltip:Analog filter circuit (CLEAN SVF, Korg35 MS20, 24 dB Moog LADDER, 303 DIODE ladder, WASP CMOS, SHERMN).]", 0, 0, 5, 1);
mode_sel   = hslider("Mode[2][values:LP|BP|HP][tooltip:Filter response (LP = low-pass, BP = band-pass, HP = high-pass).]", 0, 0, 2, 1);
freq_knob  = hslider("Freq[3][unit:Hz][tooltip:Filter cutoff frequency (80..12000 Hz).]", 1400, 80, 12000, 1);
res_knob   = hslider("Res[4][tooltip:Resonance amount (0..100; >75 pushes into self-oscillation).]", 35, 0, 100, 1);
drive_knob = hslider("Drive[5][tooltip:Pre-filter input drive (0..100).]", 30, 0, 100, 1);
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Master output level (80 is unity gain).]", 80, 0, 100, 1) : si.smoo;

// ---- Control-Rate Maps (nonlinear math hoisted ahead of si.smoo) ----
type_i     = int(type_sel + 0.5);
mode_i     = int(mode_sel + 0.5);

fc_clamped = aa.clip(80.0, 12000.0, freq_knob);
g_2x       = tan(ma.PI * fc_clamped / (2.0 * ma.SR)) : si.smoo;

res_n      = res_knob * 0.01;
res_curve  = (1.0 - (1.0 - res_n) * (1.0 - res_n)) : si.smoo;

drv_n      = drive_knob * 0.01;
drv_s      = drv_n : si.smoo;
pre_scale  = ba.selectn(6, type_i, 0.80, 1.15, 1.00, 1.20, 1.35, 1.75);
drv_g_raw  = 1.0 + (16.0 * pre_scale) * drv_n * drv_n;
drv_gain   = drv_g_raw : si.smoo;
// Partial makeup so high Drive pushes ~2x hotter into the filter's internal nonlinearities
drv_makeup = ((0.24 + 0.30 * drv_n) / ma.tanh(0.24 * drv_g_raw)) : si.smoo;

// ---- Stereo Orchestration ----
pre_drive(x) = ma.tanh(x * drv_gain) * drv_makeup;

flt_ch(ch, x) = y : fi.dcblocker : zm_soft_clip : *(level_knob)
    with {
        xh = fi.highpass(1, 30.0, x);
        xm = pre_drive(0.5 * (xh' + xh));
        xc = pre_drive(xh);
        y  = zm_vafilt(ch, xm, xc, g_2x, res_curve, drv_s, type_i, mode_i);
    };

process(xL, xR) = flt_ch(0, xL), flt_ch(1, xR);
