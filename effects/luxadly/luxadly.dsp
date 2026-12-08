// effects/luxadly/luxadly.dsp
//
// LUXADLY ("LUXA DLY") — PlayStation 1 SPU True-Stereo Dual Digital Delay
// Combines the Strymon DIG / Burrower dual-delay architecture (`burrow.lib`)
// with the Sony PS1 CXD2922Q SPU 4-bit XA ADPCM codec and bipolar 4-point
// Gaussian DAC interpolator (`helpers.h`).
//
// DSP Architecture (Stereo-In -> Stereo-Out, 4 x 32,768-float SDRAM Ring Buffers = 524 KB):
//   1. True-Stereo Dual Delay Tank (`burrow.lib`):
//        - Delay 1 (L/R): Master time (20..700 ms or BPM-synced 1/16..1/4.)
//        - Delay 2 (L/R): Synchronized subdivision ratio of Delay 1
//          (1/3, 1/2, GOLD 0.618, 3/4, 1/1, 3/2)
//        - 3 Topologies x 3 Modulation Depths (`Route`):
//          SER / PNG / PAR x Off / +L / +D via dual quadrature Q31 LFOs
//   2. Per-Tap PlayStation 1 CXD2922Q SPU Codec (`SPU` inverse Rate + ADPCM macro):
//        - SPU = 0   : Clean 44.1 kHz / 16-bit PCM
//        - SPU = 50  : Classic ~22.05 kHz PS1 SPU 4-bit XA ADPCM (XA Filter 2 predictor)
//        - SPU = 100 : Dark 6 kHz downsampled loop + ADPCM slope-overload crunch
//   3. Bipolar PS1 4-Point Gaussian DAC (`Gauss`):
//        - 0..50  : Authentic 4-point Gaussian + progressive warm pillow LPF darkening
//        - 50     : Pure Sony CXD2922Q 4-point Gaussian interpolation
//        - 50..100: Morphs Gaussian -> Linear -> raw ZOH staircase + progressive airy HPF
//   4. Independent Delay 2 Level (`D2 Lv`), Constant-Dry Dry/Wet (`Mix`),
//      Unity-calibrated stock `Level`, and trailing `ON/OFF` footswitch.
//
// Credits & Thanks: Ken Kutaragi (PS1 CXD2922Q SPU); Martin Korth (nocash) & Neill Corlett (PS1 SPU/XA-ADPCM docs).

declare name "LUXADLY";
declare zd2_filename "XXLUXADL";
declare zd2_id "08001300";
declare version "1.00";
declare zd2_display "LUXA DLY";
declare zd2_badge "LX";
declare description "PlayStation 1 SPU dual digital delay (Strymon DIG-inspired Burrower engine): 4-bit XA ADPCM + inverse sample clock macro, bipolar 4-point Gaussian/ZOH+HPF DAC, Golden Ratio & rhythmic subdivisions, and Series/Ping-Pong/Parallel routing. Thanks to Ken Kutaragi (PS1 SPU) and Martin Korth (nocash) & Neill Corlett (SPU docs).";
declare credits "Ken Kutaragi (PS1 CXD2922Q SPU); Martin Korth (nocash) & Neill Corlett (PS1 SPU/XA-ADPCM docs)";
declare zd2_dspload "38";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");
import("burrow.lib");
import("helpers.lib");

// ---- 9 Knobs + Trailing Footswitch Toggle (3 Pages on Zoom MS-70CDR+) ----
// Page 1: Dual-Delay Core
route_sel  = hslider("Route[1][values:SER|SER+L|SER+D|PNG|PNG+L|PNG+D|PAR|PAR+L|PAR+D][tooltip:Dual-delay routing (SER = Series, PNG = Ping-Pong, PAR = Parallel) + modulation depth (Off, +L = Light, +D = Deep).]", 1, 0, 8, 1);
time_click = hslider("Time[2][time_sync:20..700][tooltip:Delay 1 master time: 20..700 ms (clicks 0..680), then 1/16..1/4. synced to pedal BPM.]", 360, 0, 687, 1);
sub_sel    = hslider("Sub[3][values:1/3|1/2|GOLD|3/4|1/1|3/2][tooltip:Delay 2 time ratio relative to Delay 1 (GOLD = 0.618 Golden Ratio ambient wash).]", 2, 0, 5, 1);
fdbk_k     = hslider("Fdbk[4][tooltip:Master repeat feedback / regeneration (0..95%; decays cleanly through PS1 SPU codec).]", 48, 0, 95, 1);

// Page 2: PlayStation 1 SPU Character & Balance
spu_k      = hslider("SPU[5][tooltip:PlayStation 1 SPU degradation macro (0 = clean 44.1 kHz, 50 = classic 22.05 kHz 4-bit XA ADPCM, 100 = 6 kHz slope-overload crunch).]", 50, 0, 100, 1);
gauss_k    = hslider("Gauss[6][tooltip:Bipolar PS1 Gaussian DAC (0 = dark warm pillow LPF, 50 = authentic 4-pt Gaussian, 100 = crunchy ZOH + airy HPF pad wash).]", 50, 0, 100, 1);
d2_lv_k    = hslider("D2 Lv[7][tooltip:Delay 2 wet output level (0 = Delay 1 solo, 70 = balanced dual, 100 = Delay 2 prominent).]", 70, 0, 100, 1);
mix_k      = hslider("Mix[8][tooltip:Dry/Wet blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 45, 0, 100, 1);

// Page 3: Output & Trails
level_k    = hslider("Level[9][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. PS1 SPU & Bipolar Gaussian Maps (2 Smoothers Total to Stay Well Under 188 B State) ----
spu_raw      = spu_k * 0.01;
spu_s        = spu_raw : si.smoo;
gauss_s      = (gauss_k * 0.01) : si.smoo;

// Inverse clock rate: SPU=0 -> 44.1 kHz (1.0), SPU=50 -> ~22.05 kHz (0.50), SPU=100 -> ~8.5 kHz (0.193)
rate_inv     = 1.0 - spu_s;
rate_step    = min(1.0, 0.1927438 + rate_inv * (0.422 + 0.3852562 * rate_inv));

// 4-bit XA ADPCM blend (0..1 over SPU 0..50) and musical slope-overload drive (1..2.5x over SPU 50..100)
// drv_post is hoisted at block rate (0 audio-rate divisions).
adpcm_blend  = min(1.0, spu_s * 2.0);
drv_pre      = 1.0 + max(0.0, spu_s - 0.5) * 3.0;
drv_post     = 1.0 / (1.0 + max(0.0, spu_raw - 0.5) * 3.0);

// Bipolar Gauss (0..50 = dark pillow LPF + full 4-pt Gaussian; 50..100 = Gauss->Lin->ZOH + airy HPF)
g_lo         = min(1.0, max(0.0, gauss_s * 2.0));
g_hi         = min(1.0, max(0.0, (gauss_s - 0.5) * 2.0));

lp_post_a    = 0.12 + 0.88 * g_lo * g_lo;
// Single HPF doubles as 20 Hz DC blocker when Gauss <= 50, sweeping gradually (cubic) up to ~680 Hz airy HPF at 100
DC_A         = 0.00285;
hp_eff_a     = DC_A + 0.092 * g_hi * g_hi * g_hi;
lin_to_gauss = max(0.0, 1.0 - g_hi * 2.0);
zoh_to_lin   = max(0.0, 1.0 - max(0.0, g_hi - 0.5) * 2.0);

// ---- 2. Shared Master PS1 SPU Sample Clock (Single Clock Domain Across All 4 Taps) ----
spu_clock_step(ph) = next_ph, next_ph, tk
    with {
        ph_sum  = ph + rate_step;
        tk      = ba.if(ph_sum >= 1.0, 1.0, 0.0);
        next_ph = ph_sum - tk;
    };
spu_clk = (spu_clock_step ~ _) : !, _, _;
spu_ph  = spu_clk : _, !;
spu_tk  = spu_clk : !, _;

// Shared 4-point B-spline Gaussian / Linear / ZOH weights computed ONCE per sample for all 4 taps
spu_t2  = spu_ph * spu_ph;
spu_t3  = spu_t2 * spu_ph;
spu_omt = 1.0 - spu_ph;
spu_b0  = 0.16666667 * spu_omt * spu_omt * spu_omt;
spu_b1  = 0.16666667 * (3.0 * spu_t3 - 6.0 * spu_t2 + 4.0);
spu_b2  = 0.16666667 * (-3.0 * spu_t3 + 3.0 * spu_t2 + 3.0 * spu_ph + 1.0);
spu_b3  = 0.16666667 * spu_t3;
spu_al  = zoh_to_lin * spu_ph;
spu_lw1 = 1.0 - spu_al;
spu_gw0 = lin_to_gauss * spu_b0;
spu_gw1 = spu_lw1 + lin_to_gauss * (spu_b1 - spu_lw1);
spu_gw2 = spu_al  + lin_to_gauss * (spu_b2 - spu_al);
spu_gw3 = lin_to_gauss * spu_b3;

// ---- 3. Per-Tap PlayStation 1 CXD2922Q SPU 4-Bit XA ADPCM + Bipolar Gaussian Processor ----
// Uses h3 as p1 and h2 as p2 so the entire codec + 4-pt Gaussian buffer is just 5 state floats.
ps1_spu_step(x_in, env, h0, h1, h2, h3) =
    next_env, next_h0, next_h1, next_h2, next_h3, interp_out
    with {
        x_c        = aa.clip(-1.25, 1.25, x_in);
        // Sony CXD2922Q XA Filter 2 IIR predictor (exact 64ths: 115/64, -52/64)
        pred       = aa.clip(-1.35, 1.35, 1.796875 * h3 - 0.8125 * h2);
        err        = x_c - pred;
        abs_err    = abs(err);
        e_init     = ba.if(env < 0.00024414, 0.015625, env);
        e_raw      = ba.if(abs_err > e_init, e_init + 0.45 * (abs_err - e_init), e_init * 0.945);
        e_upd      = aa.clip(0.00024414, 0.5, e_raw);

        dec_upd    = zm_xa_adpcm_dec(x_c, pred, err, e_upd, adpcm_blend, drv_pre, drv_post);

        next_env   = ba.if(spu_tk > 0.5, e_upd,   env);
        next_h0    = ba.if(spu_tk > 0.5, h1,      h0);
        next_h1    = ba.if(spu_tk > 0.5, h2,      h1);
        next_h2    = ba.if(spu_tk > 0.5, h3,      h2);
        next_h3    = ba.if(spu_tk > 0.5, dec_upd, h3);

        interp_out = spu_gw0 * next_h0 + spu_gw1 * next_h1 + spu_gw2 * next_h2 + spu_gw3 * next_h3;
    };

ps1_spu_voice(x) = (ps1_spu_step(x) ~ (_, _, _, _, _)) : !, !, !, !, !, _;

// Complete per-tap processor: PS1 SPU codec -> multiplicative pillow/rate LPF -> airy HPF/DC block
lp_comb_a = aa.clip(0.08, 1.0, lp_post_a * aa.clip(0.32, 1.0, rate_step * 1.35 + g_hi * 0.65));
ps1_tap_proc(tap_idx, x) = zm_soft_clip(post_bp)
    with {
        voiced  = ps1_spu_voice(x);
        post_lp = zm_ema(lp_comb_a, voiced);
        post_bp = post_lp - zm_ema(hp_eff_a, post_lp);
    };

// ---- 3. Complete Stereo Process via Shared Burrower Engine ----
process(xL, xR) = burrow_dual_delay(
    ps1_tap_proc, route_sel, time_click, sub_sel, fdbk_k, d2_lv_k, mix_k, level_k, xL, xR
);
