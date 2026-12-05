// effects/tzflng/tzflng.dsp
//
// Eventide-Style Vocal Flanger & Post-Punk / Industrial Comb-Filter (Killing Joke
// style) written in standard FAUST, calibrated for expressive speech & vocal flanging.
//
// DSP Architecture (Mono-In -> Wide Stereo-Out):
//   1. Dry Alignment Delay (Exact Through-Zero at 2.5 ms):
//      Fixed 2.50 ms delay on the dry path (110 samples at 44.1 kHz) via
//      `de.delay(1024, 110.0, xL)` so the modulated wet tap sweeps smoothly
//      across and crosses through zero relative to dry for authentic tape-flange
//      phase cancellation.
//   2. Wet-Only Bandpass Filter (180 Hz .. 7.5 kHz):
//      Keeps dry vocal sub-fundamental solid while letting speech formants,
//      consonants, and air shimmer clearly through the comb notches.
//   3. Modulated Delay Line & Eventide "Wide" Stereo Output:
//      Cubic Hermite (`de.fdelay3`) interpolation across 0.5..8.0 ms (22..352
//      samples @ 44.1 kHz) with `sqrt` calibration so `ManMs = 2.5 ms` lands
//      at exact through-zero (110 samples). In `WIDE` mode, Left taps `T_mod`
//      and Right taps `0.5 * T_mod` with inverted wet polarity.
//   4. Anti-Tonal Dispersed Feedback Loop:
//      Bipolar feedback (-65%..+65%) with two 1st-order all-pass dispersers,
//      5 kHz damping LPF, and `ma.tanh` soft clipper.
//   5. Speech-Responsive Non-Periodic Modulator:
//      Combines a smooth vocal envelope follower (`an.amp_follower_ud(0.010, 0.160)`:
//      10 ms syllable attack, 160 ms glide release) with non-periodic micro-drift
//      (`no.lfnoise(0.35)` + `0.21 Hz` & `0.37 Hz` oscillators). At defaults
//      (`ManMs = 1.7 ms`, `Env = +65%`), spoken syllables sweep cleanly from
//      ~1.7 ms through the 2.5 ms zero-crossing up to ~4.5 ms and glide back.
//
// Credits & Thanks: Richard Factor & Tony Agnello (Eventide Instant Flanger / H910); Geordie Walker / Killing Joke (post-punk comb-flange sound).

declare name "TZ Flanger";
declare zd2_filename "XXTZFLNG";
declare zd2_id "06001190";
declare version "1.00";
declare zd2_display "TZ FLNG";
declare zd2_badge "TZ";
declare description "Through-zero stereo vocal & tape flanger with external SDRAM delay lines and all-pass feedback dispersion. Thanks to Richard Factor & Tony Agnello (Instant Flanger / H910) and Geordie Walker / Killing Joke (comb-flange sound).";
declare credits "Richard Factor & Tony Agnello (Eventide Instant Flanger / H910); Geordie Walker / Killing Joke (post-punk comb-flange sound)";
declare zd2_dspload "29";

import("stdfaust.lib");
import("zoom.lib");

// ---- 7 Pedal Knobs (Mapped to Zoom MS-70CDR+ Parameter Pages) ----
manual_ms   = hslider("ManMs[1][unit:ms][tooltip:Base delay / static comb tuning (0.5..6.0 ms; 2.5 ms is exact through-zero, 1.7 ms sweeps across TZ on speech).]", 1.7, 0.5, 6.0, 0.1) : si.smoo;
env_depth   = hslider("Env[2][tooltip:Speech/vocal envelope modulation depth and direction (-100..+100%).]", 65, -100, 100, 1) * 0.01 : si.smoo;
drift_depth = hslider("Drift[3][tooltip:Non-periodic micro-drift modulation depth (0..100%; 0 for frozen static comb).]", 40, 0, 100, 1) * 0.01 : si.smoo;
feedback    = hslider("Fdbk[4][tooltip:Bipolar all-pass dispersed feedback (-75..+75%; neg = hollow tape flange, pos = metallic bite).]", -55, -75, 75, 1) * 0.01 : si.smoo;
depth_mix   = hslider("Depth[5][tooltip:Bipolar wet blend (-100..+100%; neg = through-zero phase cancel, pos = additive flange).]", -85, -100, 100, 1) * 0.01 : si.smoo;
stereo_mode = hslider("Wide[6][values:MONO|WIDE][tooltip:Stereo mode (MONO = dual T_mod, WIDE = Eventide T_mod Left / inverted 0.5*T_mod Right).]", 1, 0, 1, 1);
level_knob  = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- Block-Rate Control Scaling ----
// Delay span is 0.5..10.0 ms (22..441 samples @ 44.1 kHz) so ManMs (0.5..6.0 ms)
// retains modulation headroom all the way to 6.0 ms (zero dead zone) while
// placing exact through-zero (110 samples) at ManMs = 2.5 ms.
man_norm  = max(0.0, (manual_ms - 0.5) / 9.5);
man_root  = sqrt(man_norm);
r_pol     = ba.if(stereo_mode > 0.5, -1.0, 1.0);
r_tap_mul = ba.if(stereo_mode > 0.5,  0.5, 1.0);
out_trim  = 1.0 / (1.0 + 0.32 * abs(depth_mix) + 0.28 * abs(depth_mix) * abs(feedback));

// ---- 1. Non-Periodic Modulator (Speech Envelope + Incommensurate Micro-Drift) ----
non_periodic_drift = 0.40 * no.lfnoise(0.35) + 0.35 * zm_osc(0.21) + 0.25 * zm_osc(0.37);

mod_delay_smps(x) = 22.0 + 419.0 * (m_clamped * m_clamped)
    with {
        vox_env   = an.amp_follower_ud(0.010, 0.160, x);
        env_push  = min(1.0, vox_env * 3.8) * env_depth * 0.45;
        drift_val = non_periodic_drift * drift_depth * 0.25;
        m_clamped = aa.clip(0.0, 1.0, man_root + env_push + drift_val);
    };

// ---- 2. Wet-Only Bandpass Filter (180 Hz HPF -> 7.5 kHz LPF) ----
wet_bandpass(x) = fi.lowpass(1, 7500.0, fi.highpass(1, 180.0, x));

// ---- 3. Anti-Tonal Dispersed Feedback Loop + Modulated Delay Line ----
flanger_tank_step(wet_in, t_mod, prev_tank_in) = wet_in + fb_sig
    with {
        fb_prev   = de.fdelay3(1024, t_mod, prev_tank_in);
        fb_damped = fi.lowpass(1, 5000.0, fb_prev);
        fb_ap1    = zm_allpass1(-0.42, fb_damped);
        fb_ap2    = zm_allpass1(0.37, fb_ap1);
        fb_sig    = ma.tanh(fb_ap2 * feedback);
    };
flanger_tank_sig(wet_in, t_mod) = (flanger_tank_step(wet_in, t_mod) ~ _);

// ---- 4. Complete Mono-In / Wide Stereo-Out Process ----
// Dry path delayed by 110 samples (2.50 ms @ 44.1 kHz) for exact through-zero crossing.
// Gentle Padé tanh peak safety keeps constructive comb peaks below 0 dBFS.
process(xL, xR) = ma.tanh((dry_aligned + depth_mix * wet_l) * out_trim) * level_knob,
                  ma.tanh((dry_aligned + depth_mix * r_pol * wet_r) * out_trim) * level_knob
    with {
        dry_aligned = de.delay(1024, 110.0, xL);
        t_mod       = mod_delay_smps(xL);
        wet_in      = wet_bandpass(xL);
        tank_sig    = flanger_tank_sig(wet_in, t_mod);
        wet_l       = de.fdelay3(1024, t_mod, tank_sig);
        wet_r       = de.fdelay3(1024, t_mod * r_tap_mul, tank_sig);
    };
