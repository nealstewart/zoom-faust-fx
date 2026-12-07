// effects/bussat/bussat.dsp
//
// Bus Sat — High-Fidelity Stereo VCA Bus Compressor + 4x Oversampled Analog Saturation
//
// Designed for the Zoom MS-70CDR+ (TI TMS320C6745 DSP), maximizing audio fidelity
// and anti-aliasing within the on-chip state (<= 188 B) and VLIW cycle budget.
//
// DSP Architecture:
//   1. Stereo-Linked VCA Glue Stage (native rate):
//      - 2nd-order Butterworth sidechain HPF (`fi.highpass(2, sc_freq)`, 20..200 Hz).
//      - Stereo max-linked detector (`max(abs(scL), abs(scR))`) with slow attack
//        (5..40 ms) and dual-stage program-dependent auto-release (~55 ms peak /
//        ~320 ms glue) tailored for 1.5:1..6:1 mix cohesion.
//      - Smooth 4 dB soft-knee gain computer in dB space.
//   2. 4x Oversampled Anti-Aliased Analog Saturation (Post-Comp):
//      - Subtle HF pre-emphasis before saturation with dynamic core slew softening
//        (~4 ms rectified envelope modulating `shelf_a` downward on loud peaks).
//      - 4x oversampled asymmetric Padé `tanh` transformer / discrete Class-A
//        waveshaper (smooth C^inf H2+H3+H5 bloom via single `_rcpsp`, 0 sqrts).
//      - Native-rate analog randomness & component tolerance:
//        * Per-channel `asym` modulated by a ~12 ms rectified signal envelope +
//          ~0.4 Hz LCG-driven thermal drift.
//        * Deterministic L/R component tolerance (~1.5% drive, ~4% asymmetry).
//      - 2-stage decimation: 4x->2x pair average followed by a 2-branch polyphase
//        elliptic halfband IIR decimator (0.00 dB passband ripple <= 18 kHz).
//      - Post-saturation DC blocking via `fi.dcblocker` and combined de-emphasis /
//        silky `Tone` high-shelf tilt.
//   3. Phase-Aligned Parallel Blend:
//      - Dry path passes through the matching polyphase all-pass branch
//        `zm_allpass1(0.236471, l)` to compensate the halfband decimator's
//        group delay with zero comb filtering.
//
// Credits & Thanks: Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor).

declare name "Bus Sat";
declare zd2_filename "XXBUSSAT";
declare zd2_id "01001360";
declare version "1.00";
declare zd2_display "BUS SAT";
declare zd2_badge "BS";
declare description "High-fidelity stereo VCA bus compressor with 4x oversampled polyphase anti-aliased analog transformer saturation, tone tilt, and phase-aligned parallel mix. Thanks to Colin Sanders & Alan Smart (SSL VCA bus compressor).";
declare credits "Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor)";
declare zd2_dspload "28";

import("stdfaust.lib");
import("zoom.lib");

// ---- Page 1: VCA Glue & Analog Drive ----
// Smooth after block-rate nonlinear conversions (`db2linear`, `1/ratio`) so
// `sh_powf` and `sh_fdiv` hoist cleanly out of the 16-sample audio loop on C674x.
thresh_db   = hslider("Thresh[1][unit:dB][tooltip:Compression threshold (-24 to 0 dBFS, default -10 dB).]", -10.0, -24.0, 0.0, 0.5) : si.smoo;
ratio_raw   = hslider("Ratio[2][tooltip:Bus compression ratio (1.5:1 to 6.0:1, default 2.0:1).]", 2.0, 1.5, 6.0, 0.25);
drive_raw   = hslider("Drive[3][unit:dB][tooltip:Analog transformer/Class-A saturation drive (0 to +12 dB, default +3 dB).]", 3.0, 0.0, 12.0, 0.5);
makeup_raw  = hslider("Makeup[4][unit:dB][tooltip:Output makeup trim (-12 to +12 dB, default 0 dB).]", 0.0, -12.0, 12.0, 0.5);

// ---- Page 2: Timing, Sidechain, Tone & Parallel Blend ----
attack_ms   = hslider("Attack[5][unit:ms][tooltip:Punch-preserving VCA attack time (5 to 40 ms, default 20 ms).]", 20.0, 5.0, 40.0, 1.0);
sc_freq     = hslider("SC HPF[6][unit:Hz][tooltip:2nd-order Butterworth sidechain high-pass filter (20 to 200 Hz, default 85 Hz).]", 85.0, 20.0, 200.0, 5.0);
tone_raw    = hslider("Tone[7][tooltip:Post-saturation HF tilt/roll-off (50 = flat, 0 = silky warm roll-off, 100 = airy tilt).]", 50.0, 0.0, 100.0, 1.0);
mix_pct     = hslider("Mix[8][unit:%][tooltip:Phase-aligned parallel dry/wet blend (0 to 100%, default 80%).]", 80.0, 0.0, 100.0, 1.0) * 0.01 : si.smoo;

// ---- Control-Rate Coefficients (Hoisted to Block-Rate; 0 Per-Sample pow/div) ----
att_a       = 1.0 - exp(-1.0 / (max(0.001, attack_ms * 0.001) * ma.SR));
rel_fast_a  = 1.0 - exp(-1.0 / (0.055 * ma.SR));
att_slow_a  = 1.0 - exp(-1.0 / (max(0.015, attack_ms * 0.003) * ma.SR));
rel_slow_a  = 1.0 - exp(-1.0 / (0.320 * ma.SR));
gain_sm_p   = exp(-1.0 / (0.0004 * ma.SR));

slope       = (1.0 - 1.0 / max(1.01, ratio_raw)) : si.smoo;
drive_lin   = ba.db2linear(drive_raw);
drive_norm  = drive_raw * 0.08333333; // 0..1 across 0..12 dB
makeup_lin  = ba.db2linear(makeup_raw);

// Auto-level compensation combined with Makeup into a single post-decimation gain
sat_in_g    = (drive_lin * 1.30) : si.smoo;
out_gain    = (makeup_lin / (1.30 * (1.0 + 0.65 * (drive_lin - 1.0)))) : si.smoo;
asym_amt    = (0.10 * (0.25 + 0.75 * drive_norm)) : si.smoo;

// 1-pole shelf pole (~4.2 kHz) for pre-emphasis & combined de-emphasis / Tone tilt
shelf_a     = 1.0 - exp(-2.0 * ma.PI * 4200.0 / ma.SR);
pre_amt     = (0.10 * drive_norm) : si.smoo;
tone_norm   = (tone_raw - 50.0) * 0.02; // -1..+1
post_amt    = (0.34 * tone_norm - 0.10 * drive_norm) : si.smoo;

// Native-rate analog drift & envelope EMA coefficients (sample-rate independent)
env12_a     = 1.0 - exp(-1.0 / (0.012 * ma.SR));          // ~12 ms bias/asym envelope
env4_a      = 1.0 - exp(-1.0 / (0.004 * ma.SR));          // ~4 ms transformer slew envelope
drift_a     = 1.0 - exp(-2.0 * ma.PI * 0.4 / ma.SR);      // ~0.4 Hz slow thermal drift

// 32-bit LCG noise (`no.noise`) -> decorrelated L/R ~0.4 Hz thermal drift in [-1, 1]
n_lcg       = no.noise;
n_lcg_r     = (n_lcg * 17.317) - float(int(n_lcg * 17.317));
drift_l     = aa.clip(-1.0, 1.0, zm_ema(drift_a, n_lcg)   * 120.0);
drift_r     = aa.clip(-1.0, 1.0, zm_ema(drift_a, n_lcg_r) * 120.0);

// ---- 1. Stereo-Linked Dual-Stage Auto-Release VCA Detector ----
env_ar(a_att, a_rel, x) = (step(x) ~ _)
    with {
        step(v, prev) = prev + ba.if(v > prev, a_att, a_rel) * (v - prev);
    };

soft_knee_gr_db(env) = gr_db
    with {
        env_db = ba.linear2db(max(env, 0.000001));
        over   = env_db - thresh_db;
        gr_db  = slope * ba.if(
            over <= -2.0,
            0.0,
            ba.if(over >= 2.0, over, (over + 2.0) * (over + 2.0) * 0.125)
        );
    };

// ---- 2. Asymmetric Transformer / Discrete Class-A Padé tanh Waveshaper ----
// Smooth asymptotic C^inf soft-odd saturation (`ma.tanh` -> single `_rcpsp`
// Padé [3/2] on C674x, 0 sqrts) with native-rate modulated 2nd-harmonic warmth.
analog_sat(asym, in_g, u) = ma.tanh(s + asym * s * s)
    with {
        s = u * in_g;
    };

// ---- 3. 4x Oversampled Analog Saturation + Polyphase Halfband Decimation ----
// Linearly interpolates x' -> x into 4 quarter-steps, evaluates `analog_sat`
// at 4x rate with constant-per-sample `asym`/`in_g`, averages pairs (4x -> 2x),
// and decimates 2x -> 1x through a 2-branch polyphase elliptic halfband IIR filter.
hb_decimate_2x(y0, y1) = 0.5 * (zm_allpass1(0.236471, y1) + zm_allpass1(0.714542, y0));

sat_4x(asym, in_g, x) = hb_decimate_2x(y0, y1)
    with {
        xp  = x';
        stp = 0.25 * (x - xp);
        c0  = analog_sat(asym, in_g, xp + stp);
        c1  = analog_sat(asym, in_g, xp + 2.0 * stp);
        c2  = analog_sat(asym, in_g, x  - stp);
        c3  = analog_sat(asym, in_g, x);
        y0  = 0.5 * (c0 + c1);
        y1  = 0.5 * (c2 + c3);
    };

// ---- 4. Dynamic Pre-Emphasis -> 4x Analog Sat -> DC Block -> De-Emph / Tone ----
pre_emph(a_dyn, x) = x + pre_amt * (x - zm_ema(a_dyn, x));
post_tone(x)       = x + post_amt * (x - zm_ema(shelf_a, x));

sat_channel(in_g, asym_base, drift, x) = x
    : pre_emph(shelf_a_dyn)
    : sat_4x(asym_dyn, in_g)
    : fi.dcblocker
    : post_tone
    : *(out_gain)
    with {
        ax          = abs(x);
        // ~12 ms rectified envelope + ~0.4 Hz thermal drift modulate asymmetry
        env12       = zm_ema(env12_a, ax);
        asym_dyn    = asym_base * (1.0 + 0.35 * min(1.0, env12 * 2.5) + 0.15 * drift);
        // ~4 ms rectified envelope softens pre-emphasis `shelf_a` downward on peaks
        env4        = zm_ema(env4_a, ax);
        shelf_a_dyn = shelf_a * (1.0 - 0.30 * min(1.0, env4 * 2.0));
    };

// ---- 5. Stereo Bus Compressor + 4x Sat + Phase-Aligned Parallel Mix ----
process(l, r) = (dryL + mix_pct * (wetL - dryL)),
                (dryR + mix_pct * (wetR - dryR))
    with {
        // Native-rate stereo-linked sidechain detector
        scL      = fi.highpass(2, sc_freq, l);
        scR      = fi.highpass(2, sc_freq, r);
        det      = max(abs(scL), abs(scR));

        env_fast = env_ar(att_a, rel_fast_a, det);
        env_slow = env_ar(att_slow_a, rel_slow_a, det);
        env      = max(env_fast, env_slow);

        // exp(-gr_db * ln(10)/20) avoids sh_logf(10) inside pow(10, x) per sample
        gr_db    = soft_knee_gr_db(env);
        gain_lin = exp(-gr_db * 0.11512925) : si.smooth(gain_sm_p);

        compL    = l * gain_lin;
        compR    = r * gain_lin;

        // Deterministic L/R analog component tolerance (~1.5% drive, ~4% asymmetry)
        wetL     = sat_channel(sat_in_g * 1.0075, asym_amt * 1.02, drift_l, compL);
        wetR     = sat_channel(sat_in_g * 0.9925, asym_amt * 0.98, drift_r, compR);

        // Phase-aligned dry path matching the polyphase halfband decimator's
        // passband all-pass phase response `A0(z)` (`zm_allpass1(0.236471)`)
        dryL     = zm_allpass1(0.236471, l);
        dryR     = zm_allpass1(0.236471, r);
    };
