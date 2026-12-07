// effects/tzflng/tzflng.dsp
//
// True-Stereo Eventide-Style Vocal Flanger & Post-Punk / Industrial Comb-Filter
// (Killing Joke style) written in standard FAUST, calibrated for speech & stereo sources.
//
// DSP Architecture (True Stereo-In -> Wide Stereo-Out):
//   1. True-Stereo Dry Alignment Delay (Exact Through-Zero at 2.5 ms):
//      Fixed 2.50 ms delay (110 samples @ 44.1 kHz) on both dry L and dry R.
//   2. True-Stereo Wet-Only Bandpass Filter (180 Hz .. 7.5 kHz).
//   3. Dual-Channel Modulated Delay Tanks with Cross-Coupled All-Pass Feedback:
//      Left and Right have independent modulated delay tanks (`t_mod` on L,
//      `t_mod * r_tap_mul` on R in `WIDE` mode) with 15% cross-channel feedback
//      intermodulation in `WIDE` mode so stereo inputs swirl organically.
//   4. Shared Speech-Responsive Non-Periodic Modulator (`max(|xL|, |xR|)`):
//      Smooth 10 ms attack / 160 ms release envelope + non-periodic micro-drift
//      sweeping smoothly across the 2.5 ms through-zero crossing.
//
// Credits & Thanks: Richard Factor & Tony Agnello (Eventide Instant Flanger / H910); Geordie Walker / Killing Joke (post-punk comb-flange sound).

declare name "TZ Flanger";
declare zd2_filename "XXTZFLNG";
declare zd2_id "06001190";
declare version "1.00";
declare zd2_display "TZ FLNG";
declare zd2_badge "TZ";
declare description "True-stereo through-zero vocal & tape flanger with cross-coupled all-pass feedback dispersion. Thanks to Richard Factor & Tony Agnello (Instant Flanger / H910) and Geordie Walker / Killing Joke (comb-flange sound).";
declare credits "Richard Factor & Tony Agnello (Eventide Instant Flanger / H910); Geordie Walker / Killing Joke (post-punk comb-flange sound)";
declare zd2_dspload "46";

import("stdfaust.lib");
import("zoom.lib");

// ---- 7 Pedal Knobs ----
manual_ms   = hslider("ManMs[1][unit:ms][tooltip:Base delay / static comb tuning (0.5..6.0 ms; 2.5 ms is exact through-zero, 1.7 ms sweeps across TZ on speech).]", 1.7, 0.5, 6.0, 0.1) : si.smoo;
env_depth   = hslider("Env[2][tooltip:Speech/vocal envelope modulation depth and direction (-100..+100%).]", 65, -100, 100, 1) * 0.01 : si.smoo;
drift_depth = hslider("Drift[3][tooltip:Non-periodic micro-drift modulation depth (0..100%; 0 for frozen static comb).]", 40, 0, 100, 1) * 0.01 : si.smoo;
feedback    = hslider("Fdbk[4][tooltip:Bipolar all-pass dispersed feedback (-75..+75%; neg = hollow tape flange, pos = metallic bite).]", -55, -75, 75, 1) * 0.01 : si.smoo;
depth_mix   = hslider("Depth[5][tooltip:Bipolar wet blend (-100..+100%; neg = through-zero phase cancel, pos = additive flange).]", -85, -100, 100, 1) * 0.01 : si.smoo;
stereo_mode = hslider("Wide[6][values:MONO|WIDE][tooltip:Stereo mode (MONO = linked dual T_mod, WIDE = Eventide T_mod Left / inverted 0.5*T_mod Right + cross-feedback).]", 1, 0, 1, 1);
level_knob  = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- Block-Rate Control Scaling ----
man_norm  = max(0.0, (manual_ms - 0.5) / 9.5);
man_root  = sqrt(man_norm);
r_pol     = ba.if(stereo_mode > 0.5, -1.0, 1.0);
r_tap_mul = ba.if(stereo_mode > 0.5,  0.5, 1.0);
xfeed_amt = ba.if(stereo_mode > 0.5,  0.15, 0.0);
out_trim  = 1.0 / (1.0 + 0.32 * abs(depth_mix) + 0.28 * abs(depth_mix) * abs(feedback));

// ---- 1. Shared Stereo Speech Modulator ----
non_periodic_drift = 0.40 * no.lfnoise(0.35) + 0.35 * zm_osc(0.21) + 0.25 * zm_osc(0.37);

mod_delay_smps(x_pk) = 22.0 + 419.0 * (m_clamped * m_clamped)
    with {
        vox_env   = an.amp_follower_ud(0.010, 0.160, x_pk);
        env_push  = min(1.0, vox_env * 3.8) * env_depth * 0.45;
        drift_val = non_periodic_drift * drift_depth * 0.25;
        m_clamped = aa.clip(0.0, 1.0, man_root + env_push + drift_val);
    };

// ---- 2. Wet-Only Bandpass Filter (180 Hz HPF -> 7.5 kHz LPF) ----
wet_bandpass(x) = fi.lowpass(1, 7500.0, fi.highpass(1, 180.0, x));

// ---- 3. Dual-Channel Cross-Coupled Anti-Tonal Feedback Tank ----
ap_damp(sig) = sig : fi.lowpass(1, 5000.0) : zm_allpass1(-0.42) : zm_allpass1(0.37);

flanger_stereo_step(wet_inL, wet_inR, t_modL, t_modR, prevL, prevR) =
    (wet_inL + fbL), (wet_inR + fbR), tapL, tapR
    with {
        tapL = de.fdelay3(1024, t_modL, prevL);
        tapR = de.fdelay3(1024, t_modR, prevR);
        dL   = ap_damp(tapL);
        dR   = ap_damp(tapR);
        self_g = 1.0 - xfeed_amt;
        fbL  = ma.tanh((self_g * dL + xfeed_amt * dR) * feedback);
        fbR  = ma.tanh((self_g * dR + xfeed_amt * dL) * feedback);
    };

// ---- 4. Complete True-Stereo Process ----
process(xL, xR) = (dryL, dryR, ((flanger_stereo_step(wet_inL, wet_inR, t_modL, t_modR) ~ (_, _)) : !, !, _, _))
    : \(dL, dR, wL, wR).(
        ma.tanh((dL + depth_mix * wL) * out_trim) * level_knob,
        ma.tanh((dR + depth_mix * r_pol * wR) * out_trim) * level_knob
    )
    with {
        dryL    = de.delay(1024, 110.0, xL);
        dryR    = de.delay(1024, 110.0, xR);
        t_modL  = mod_delay_smps(max(abs(xL), abs(xR)));
        t_modR  = max(11.0, t_modL * r_tap_mul);
        wet_inL = wet_bandpass(xL);
        wet_inR = wet_bandpass(xR);
    };
