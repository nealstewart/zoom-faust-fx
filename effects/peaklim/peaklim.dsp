// effects/peaklim/peaklim.dsp
//
// Peak Lim — Transparent Stereo Lookahead Brickwall Output Limiter
//
// Designed to sit at the very end of any Zoom MS-70CDR+ patch chain to protect
// the pedal's 0 dBFS (+/-1.0) DAC ceiling with zero coloration below threshold.
//
// DSP Architecture:
//   1. Input Trim (`Gain` 0..+12 dB) & Brickwall Ceiling (`Ceil` -6.0..-0.1 dBFS):
//      Hoisted `ba.db2linear` conversions before `si.smoo` (0 per-sample powf).
//   2. Stereo-Linked Inter-Sample Peak (ISP) Detector:
//      `det = max(abs(xL), abs(xR))` with quadratic midpoint ISP estimator so
//      stereo reverb/delay images never shift and inter-sample overs are caught.
//   3. Zero-Transcendental Attenuation Envelope + 1.45 ms (64-Sample) Lookahead:
//      - Tracks attenuation `att = 1 - g_tgt` (zero-initialized = exact 1.0 unity).
//      - Instant attack + 2 ms peak hold (`att_hold`) eliminates LF ripple/IMD.
//      - `AUTO` dual-stage release (`45 ms` fast transient + `250 ms` sustained)
//        or manual `20..300 ms`.
//      - 0.35 ms attack/release micro-smoother paired with 64-sample (`1.45 ms`)
//        lookahead delay lets gain settle >98% before the transient arrives.
//      - Optional `Soft` (0..100%) pre-ceiling gentle knee rounding.
//   4. Hard Brickwall Safety Clamp (`aa.clip(-ceil, ceil)`):
//      Guarantees mathematically that `|outL|, |outR| <= ceil_lin` on every sample.

declare name "Peak Lim";
declare zd2_filename "XXPEAKLM";
declare zd2_id "01001380";
declare version "1.00";
declare zd2_display "PEAK LIM";
declare zd2_badge "PL";
declare description "Transparent stereo lookahead brickwall output limiter (1.45 ms lookahead, ISP detector, 2 ms peak hold, dual-stage AUTO release, optional soft knee, and hard DAC safety ceiling).";
declare zd2_dspload "12";

import("stdfaust.lib");

// ---- 4 Knobs (1 Clean Page on Zoom MS-70CDR+; <=5 char names) ----
gain_db_raw = hslider("Gain[1][unit:dB][tooltip:Input trim / loudness boost into limiter (-12..+12 dB; 0 dB is transparent unity).]", 0.0, -12.0, 12.0, 0.5);
ceil_db_raw = hslider("Ceil[2][unit:dB][tooltip:Brickwall output ceiling (-6.0..-0.1 dBFS; default -0.5 dB protects DAC).]", -0.5, -6.0, -0.1, 0.1);
rel_sel     = hslider("Rel[3][values:AUTO|20ms|40ms|80ms|150ms|300ms][tooltip:Release mode: AUTO dual-stage program-dependent, or 20..300 ms manual.]", 0, 0, 5, 1);
soft_pct    = hslider("Soft[4][unit:%][tooltip:Pre-ceiling soft-knee rounding (0% = pure linear brickwall, 100% = gentle 3 dB knee).]", 0.0, 0.0, 100.0, 5.0) * 0.01 : si.smoo;

// ---- Block-Rate Hoisted Conversions & Time Constants ----
in_gain    = ba.db2linear(gain_db_raw) : si.smoo;
ceil_lin   = ba.db2linear(ceil_db_raw) : si.smoo;

rel_idx    = int(aa.clip(0.0, 5.0, floor(rel_sel + 0.5)));
is_auto    = ba.if(rel_idx == 0, 1.0, 0.0);
manual_s   = ba.selectn(6, rel_idx, 0.045, 0.020, 0.040, 0.080, 0.150, 0.300);

// Fast stage: instant attack, 2 ms peak hold, 45 ms (AUTO) or manual release
rel_fast_a = 1.0 - exp(-1.0 / (max(0.005, manual_s) * ma.SR));
hold_samps = int(0.002 * ma.SR);

// Slow stage (AUTO mode): 15 ms attack, 250 ms release for smooth sustained limiting
att_slow_a = 1.0 - exp(-1.0 / (0.015 * ma.SR));
rel_slow_a = 1.0 - exp(-1.0 / (0.250 * ma.SR));

// Lookahead-matched gain smoother (~0.35 ms tau -> >98% settled across 64-sample / 1.45 ms delay)
la_samps   = 64;
gain_sm_p  = exp(-1.0 / (0.00035 * ma.SR));

// ---- 1. Instant-Attack / Hold / Exponential-Release Attenuation Follower ----
att_env_hold(a_rel, x) = (step(x) ~ (_, _)) : (_, !)
    with {
        step(v, prev, cnt) = next_att, next_cnt
            with {
                rising   = v >= prev;
                holding  = cnt > 0;
                next_cnt = ba.if(rising, hold_samps, max(0, cnt - 1));
                next_att = ba.if(
                    rising,
                    v,
                    ba.if(holding, prev, prev + a_rel * (v - prev))
                );
            };
    };

// Slow asymmetric follower for AUTO dual-stage release
att_env_ar(a_att, a_rel, x) = (step(x) ~ _)
    with {
        step(v, prev) = prev + ba.if(v > prev, a_att, a_rel) * (v - prev);
    };

// ---- 2. Stereo Lookahead Brickwall Limiter ----
process(l, r) = outL, outR
    with {
        xL = l * in_gain;
        xR = r * in_gain;

        // Stereo-linked peak + quadratic midpoint inter-sample peak (ISP) estimator
        det     = max(abs(xL), abs(xR));
        mid_est = 0.5 * (det + det') + 0.125 * abs(det - 2.0 * det' + det'');
        det_pk  = max(det, mid_est);

        // Soft-knee onset (0% Soft -> hard knee right at ceil_lin; 100% Soft -> ~3 dB knee)
        knee_w  = 0.30 * soft_pct * ceil_lin;
        knee_lo = ceil_lin - knee_w;
        // Soft target peak smoothly bends toward ceil_lin across [knee_lo, ceil_lin + knee_w]
        u       = aa.clip(0.0, 1.0, (det_pk - knee_lo) / max(0.0001, 2.0 * knee_w));
        soft_pk = det_pk - 0.5 * knee_w * u * u;
        tgt_pk  = ba.if(det_pk <= knee_lo, det_pk, ba.if(det_pk >= ceil_lin + knee_w, ceil_lin, soft_pk));
        g_tgt   = ba.if(det_pk > 0.000001, min(1.0, tgt_pk / max(det_pk, 0.000001)), 1.0);

        // Track attenuation (0 = unity, 1 = mute) so 0-init state = instant unity
        att_tgt    = 1.0 - g_tgt;
        att_fast   = att_env_hold(rel_fast_a, att_tgt);
        att_slow   = att_env_ar(att_slow_a, rel_slow_a, att_tgt);
        att_env    = ba.if(is_auto > 0.5, max(att_fast, att_slow), att_fast);
        att_smooth = si.smooth(gain_sm_p, att_env);
        g_lim      = 1.0 - att_smooth;

        // 64-sample (~1.45 ms) lookahead delay + hard brickwall safety clamp at ceil_lin
        dL   = de.delay(la_samps, la_samps, xL);
        dR   = de.delay(la_samps, la_samps, xR);
        outL = aa.clip(-ceil_lin, ceil_lin, dL * g_lim);
        outR = aa.clip(-ceil_lin, ceil_lin, dR * g_lim);
    };
