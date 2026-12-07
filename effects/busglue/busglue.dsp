// effects/busglue/busglue.dsp
//
// Bus Glue — Transparent Feed-Forward Stereo VCA Mix-Bus Glue Compressor
//
// Designed to sit upstream of console and tape saturation stages on the
// Zoom MS-70CDR+ (TI TMS320C6745 DSP).
//
// DSP Architecture:
//   1. 80/20 Feed-Forward / Feedback Detector Blend + M/S Sidechain + ISP:
//      Blends 80% dry input with 20% previous-sample gain-reduced audio before
//      `fi.highpass(2, sc_freq)` to soften knee clamping on loud transients,
//      then converts to Mid/Side (`det = max(abs(scM), 0.7*abs(scS))`) and
//      applies a quadratic midpoint inter-sample peak estimator.
//   2. Log-Domain Crest-Adaptive Dual-Stage Envelope + 3 ms Peak Hold + Drift:
//      - Single `ba.linear2db` conversion before the envelopes (`+120 dB` offset
//        so zero-initialized state = -120 dBFS silence) for true constant-dB/s
//        VCA ballistics with subtle +/-0.13 dB (~1.5%) L/R trim offsets.
//      - 3 ms sample-counter peak hold on `env_fast` eliminates LF ripple/IMD.
//      - Crest-factor detector (~150 ms EMA vs fast peak) dynamically slows
//        `att_a` and speeds up `rel_fast_a` on transients, tightening on sustain.
//      - AUTO mode: parallel fast peak (~55 ms) + slow glue (~320 ms) via `max()`.
//      - ~0.5 Hz LCG thermal drift modulates threshold (+/-0.15 dB) & release (+/-3%).
//   3. 4 dB Soft-Knee Gain Computer (hoisted ratio/makeup, exp() gain):
//      Operates directly on the dB envelope (no second `linear2db`), with
//      `exp(-gr_db * 0.11512925)` gain conversion.
//   4. Linear Audio Path + Emergency Safety Ceiling (-0.3 dBFS):
//      100% linear below -0.63 dBFS with C1-continuous asymptotic ceiling at -0.3 dBFS.
//
// Credits & Thanks: Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor).

declare name "Bus Glue";
declare zd2_filename "XXBUSGLU";
declare zd2_id "01001350";
declare version "1.00";
declare zd2_display "BUS GLUE";
declare zd2_badge "BG";
declare description "Transparent feed-forward stereo VCA mix-bus glue compressor with 2nd-order SC HPF, 4 dB soft knee, dual-stage auto-release, subtle VCA trim drift, and parallel mix. Thanks to Colin Sanders & Alan Smart (SSL VCA bus compressor).";
declare credits "Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor)";
declare zd2_dspload "12";

import("stdfaust.lib");
import("zoom.lib");

// ---- Page 1: Core VCA Dynamics ----
thresh_db  = hslider("Thresh[1][unit:dB][tooltip:Compression threshold (-24 to 0 dBFS, default -10 dB).]", -10.0, -24.0, 0.0, 0.5) : si.smoo;
ratio_raw  = hslider("Ratio[2][tooltip:Mix-bus compression ratio (1.2:1 to 6.0:1, default 2.0:1).]", 2.0, 1.2, 6.0, 0.2);
attack_ms  = hslider("Attack[3][unit:ms][tooltip:Punch-preserving VCA attack time (5 to 40 ms, default 20 ms).]", 20.0, 5.0, 40.0, 1.0);
rel_sel    = hslider("Release[4][values:AUTO|40ms|60ms|80ms|100ms|140ms|200ms|300ms|400ms][tooltip:Release mode: AUTO dual-stage program-dependent, or 40..400 ms manual.]", 0, 0, 8, 1);

// ---- Page 2: Sidechain, Makeup & Parallel Blend ----
sc_freq    = hslider("SC HPF[5][unit:Hz][tooltip:2nd-order Butterworth sidechain high-pass filter (20 to 200 Hz, default 80 Hz).]", 80.0, 20.0, 200.0, 5.0);
makeup_raw = hslider("Makeup[6][unit:dB][tooltip:Linear output makeup trim (-12 to +12 dB, default +1.5 dB).]", 1.5, -12.0, 12.0, 0.5);
mix_pct    = hslider("Mix[7][unit:%][tooltip:Parallel dry/wet blend (0 to 100%, default 100%).]", 100.0, 0.0, 100.0, 1.0) * 0.01 : si.smoo;

// ---- Control-Rate Time Constants & Hoisted Gain Factors ----
rel_idx    = int(aa.clip(0.0, 8.0, floor(rel_sel + 0.5)));
is_auto    = ba.if(rel_idx == 0, 1.0, 0.0);
manual_ms  = ba.selectn(9, rel_idx, 100.0, 40.0, 60.0, 80.0, 100.0, 140.0, 200.0, 300.0, 400.0);

// 1-pole attack/release alphas using ma.SR (works accurately at 44.1 kHz & 48 kHz)
att_a      = 1.0 - exp(-1.0 / (max(0.001, attack_ms * 0.001) * ma.SR));
rel_fast_s = ba.if(is_auto > 0.5, 0.055, manual_ms * 0.001);
rel_fast_a = 1.0 - exp(-1.0 / (max(0.005, rel_fast_s) * ma.SR));

// Program-dependent slow stage (3x slower attack, 320 ms glue release)
att_slow_a = 1.0 - exp(-1.0 / (max(0.015, attack_ms * 0.003) * ma.SR));
rel_slow_a = 1.0 - exp(-1.0 / (0.320 * ma.SR));

// Micro-smoother (~0.4 ms) on final linear gain to eliminate knee-corner clicks
gain_sm_p  = exp(-1.0 / (0.0004 * ma.SR));

// 3 ms peak-hold counter for fast envelope (eliminates LF waveform ripple / IMD)
hold_samps = int(0.003 * ma.SR);

// Crest-factor detector time constants (~150 ms slow average vs fast peak)
avg150_a   = 1.0 - exp(-1.0 / (0.150 * ma.SR));
pk_att_a   = 1.0 - exp(-1.0 / (0.002 * ma.SR));
pk_rel_a   = 1.0 - exp(-1.0 / (0.035 * ma.SR));

// Hoist nonlinear conversions before `si.smoo` (0 per-sample pow/div on C674x)
slope      = (1.0 - 1.0 / max(1.01, ratio_raw)) : si.smoo;
makeup_lin = ba.db2linear(makeup_raw) : si.smoo;

// Tiny 32-bit LCG noise -> ~0.5 Hz slow VCA thermal drift in [-1, 1]
drift_a    = 1.0 - exp(-2.0 * ma.PI * 0.5 / ma.SR);
drift      = aa.clip(-1.0, 1.0, zm_ema(drift_a, no.noise) * 105.0);

thresh_dyn   = thresh_db + 0.15 * drift;
rel_fast_dyn = rel_fast_a * (1.0 + 0.03 * drift);

// ---- 1. Asymmetric Attack/Release Envelope Followers ----
env_ar(a_att, a_rel, x) = (step(x) ~ _)
    with {
        step(v, prev) = prev + ba.if(v > prev, a_att, a_rel) * (v - prev);
    };

// Attack/release follower with 3 ms (`hold_samps`) peak-hold counter before decay
env_ar_hold(a_att, a_rel, x) = (step(x) ~ (_, _)) : (_, !)
    with {
        step(v, prev, cnt) = next_env, next_cnt
            with {
                rising   = v > prev;
                holding  = cnt > 0;
                next_cnt = ba.if(rising, hold_samps, max(0, cnt - 1));
                next_env = ba.if(
                    rising,
                    prev + a_att * (v - prev),
                    ba.if(holding, prev, prev + a_rel * (v - prev))
                );
            };
    };

// ---- 2. Soft-Knee Gain Computer (Direct Log-Domain dB Input, exp() Gain) ----
// Knee width W = 4 dB -> half-width = 2 dB, 1 / (2 * W) = 0.125
soft_knee_gr_db(env_db) = slope * ba.if(
        over <= -2.0,
        0.0,
        ba.if(over >= 2.0, over, (over + 2.0) * (over + 2.0) * 0.125)
    )
    with {
        over = env_db - thresh_dyn;
    };

soft_knee_gain(env_db) = exp(-soft_knee_gr_db(env_db) * 0.11512925) : si.smooth(gain_sm_p);

// ---- 3. Emergency Safety Ceiling (-0.3 dBFS = 0.96605) ----
// Strictly 100% linear (identity) for |x| <= 0.93 (-0.63 dBFS);
// C1-continuous asymptotic ceiling between 0.93 and 0.96605 so DAC never hard-clips.
safety_ceiling(x) = ba.if(ax <= 0.93, x, sgn * (0.93 + 0.03605 * exc / (0.03605 + exc)))
    with {
        ax  = abs(x);
        sgn = ba.if(x >= 0.0, 1.0, -1.0);
        exc = max(0.0, ax - 0.93);
    };

// ---- 4. Stereo Hybrid FF/FB VCA Bus Compressor ----
comp_core(l, r) = (step(l, r) ~ (_, _))
    with {
        step(inL, inR, fbL, fbR) = compL, compR
            with {
                // 80% feed-forward / 20% feedback blend before 2nd-order SC HPF
                sc_in_L    = 0.8 * inL + 0.2 * fbL;
                sc_in_R    = 0.8 * inR + 0.2 * fbR;
                scL        = fi.highpass(2, sc_freq, sc_in_L);
                scR        = fi.highpass(2, sc_freq, sc_in_R);
                scM        = 0.5 * (scL + scR);
                scS        = 0.5 * (scL - scR);
                det        = max(abs(scM), 0.7 * abs(scS));

                // Quadratic midpoint inter-sample peak estimator
                mid_est    = 0.5 * (det + det') + 0.125 * abs(det - 2.0 * det' + det'');
                det_peak   = max(det, mid_est);

                // Crest-factor adaptive timing: compare fast peak vs ~150 ms average
                pk_fast    = env_ar(pk_att_a, pk_rel_a, det_peak);
                avg150     = zm_ema(avg150_a, det_peak);
                cf_bipolar = aa.clip(-1.0, 1.0, (pk_fast / (avg150 + 0.001) - 2.2) * 0.45);
                att_adapt  = att_a * (1.0 - 0.35 * cf_bipolar);
                rel_adapt  = rel_fast_dyn * (1.0 + 0.45 * cf_bipolar);

                // Log-domain conversion before envelopes (+120 dB shift so 0.0 state = -120 dBFS)
                // Subtle +/-0.13 dB (~1.5%) L/R analog VCA trim offset
                det_db_pos = ba.linear2db(max(det_peak, 0.000001)) + 120.0;
                det_db_L   = det_db_pos + 0.13;
                det_db_R   = max(0.0, det_db_pos - 0.13);

                // Log-domain dual-stage envelopes (3 ms peak hold on fast stage)
                env_fast_L = env_ar_hold(att_adapt, rel_adapt, det_db_L);
                env_slow_L = env_ar(att_slow_a, rel_slow_a, det_db_L);
                envL_db    = ba.if(is_auto > 0.5, max(env_fast_L, env_slow_L), env_fast_L) - 120.0;

                env_fast_R = env_ar_hold(att_adapt, rel_adapt, det_db_R);
                env_slow_R = env_ar(att_slow_a, rel_slow_a, det_db_R);
                envR_db    = ba.if(is_auto > 0.5, max(env_fast_R, env_slow_R), env_fast_R) - 120.0;

                // Direct dB soft-knee gain reduction (pre-makeup for clean FB loop)
                compL      = inL * soft_knee_gain(envL_db);
                compR      = inR * soft_knee_gain(envR_db);
            };
    };

process(l, r) = comp_core(l, r) : post_stage
    with {
        post_stage(compL, compR) = safety_ceiling(outL), safety_ceiling(outR)
            with {
                wetL = compL * makeup_lin;
                wetR = compR * makeup_lin;
                outL = l + mix_pct * (wetL - l);
                outR = r + mix_pct * (wetR - r);
            };
    };
