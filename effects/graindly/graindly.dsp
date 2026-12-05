// effects/graindly/graindly.dsp
//
// Stereo 4-Voice Granular Delay with Pitch / Reverse Grains, Spray Clouds and
// Filtered Regenerative Feedback (pairs before or after `luxhall`).
//
// Architecture:
//   1. Shared Stereo Ring Buffer: 2 x 65,536 floats (524,288 B SDRAM, ~1.486 s
//      @ 44.1 kHz). Every grain reader on a channel taps the SAME buffer input
//      signal with the SAME max size and an interval-bounded delay (<= 65,500),
//      so Faust merges all 4 readers into one power-of-two ring per channel.
//   2. 4-Voice Overlapping Grain Engine (per channel): one master phasor at
//      1 / grain_dur, staggered 0 / 0.25 / 0.50 / 0.75 into 4 voice phases,
//      each windowed by a trig-free parabola 4 p (1 - p).
//   3. Click-Free Parameter Latching: on each voice-phase wrap (window == 0),
//      sample-and-hold latches the grain's start delay (Time + Spray, incl. the
//      pitch pre-roll) and its read-head slope ((1 - rate) * grain length), so
//      read heads never jump mid-window. Spray offsets come from a stateless
//      double-hash of one shared 32-bit LCG (decorrelated L / R draws).
//   4. Pitch: stepped -12 / -7 / -5 / 0 / +5 / +7 / +12 semitones + REV (-1.0x),
//      mapped through a control-rate `ba.selectn` table (no pow()).
//   5. Feedback: summed 4-voice output (with 15% L/R cross-feed) -> Fdbk gain ->
//      1-pole Tone LPF (`zm_ema`) -> ~20 Hz DC-blocking HPF -> `zm_soft_clip`
//      -> back into the ring input, so high Fdbk swells into cascading pitched /
//      reversed clouds without DC creep or hard clipping.
//   6. Stereo: voices 1/3 of L cross-pan into R (and 0/2 of R into L), plus a
//      per-voice 0.7..5 ms decorrelation offset, so mono input opens into a
//      wide cloud even at Spray = 0.
//   7. C6745: no audio-rate pow / sin / cos / log / sqrt / division; all
//      nonlinear knob maps run at control rate BEFORE `si.smoo`.
//
// Credits & Thanks: Curtis Roads (microsound & granular synthesis theory); Barry Truax (real-time granular synthesis).

declare name "GrainDelay";
declare zd2_filename "XXGRNDLY";
declare zd2_id "080012b0";
declare version "1.00";
declare zd2_display "GRAINDLY";
declare zd2_badge "GD";
declare description "Stereo 4-voice granular delay: 1.48 s shared SDRAM buffer, stepped pitch / reverse grains, spray clouds, and toned DC-safe regenerative feedback. Thanks to Curtis Roads (granular synthesis theory) and Barry Truax (real-time granulation).";
declare credits "Curtis Roads (microsound & granular synthesis theory); Barry Truax (real-time granular synthesis)";
declare zd2_dspload "30";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");

// ---- 9 Knobs (+ Trailing Footswitch Toggle) ----
time_click = hslider("Time[1][time_sync:0..1200][tooltip:Base delay offset: 0..1200 ms (clicks 0..1200), then 1/16..1/4. synced to pedal BPM.]", 420, 0, 1207, 1);
size_ms  = hslider("Size[2][unit:ms][tooltip:Grain window duration (25..250 ms).]", 90, 25, 250, 1);
pitch_i  = hslider("Pitch[3][values:-12|-7|-5|0|+5|+7|+12|REV][tooltip:Grain pitch in semitones, or REV for reversed (-1.0x) grains.]", 3, 0, 7, 1);
mix_k    = hslider("Mix[4][tooltip:Dry/Wet blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 40, 0, 100, 1);

spray_k  = hslider("Spray[5][tooltip:Randomizes each grain's read offset around Time for cloud / scatter textures (0..100).]", 20, 0, 100, 1);
fdbk_k   = hslider("Fdbk[6][tooltip:Regenerative grain feedback into the delay buffer (0..95).]", 35, 0, 95, 1);
tone_k   = hslider("Tone[7][tooltip:Feedback damping (0 = dark warm repeats, 100 = bright).]", 60, 0, 100, 1);
attack_k = hslider("Attack[8][tooltip:BBD-style transient softening on grain repeats (0 = crisp digital attack, 100 = soft compander clamp & smear).]", 0, 0, 100, 1);
level_k  = hslider("Level[9][curve:stock_vol][tooltip:Master output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Control-Rate Maps (nonlinear math hoisted ahead of si.smoo) ----
BUF_N    = 65536;     // per-channel ring size (power of two)
D_MAX    = 65500.0;   // hard read-head ceiling (keeps Faust's ring at exactly 65,536)
D_MIN    = 2.0;

time_ms  = zm_time_sync_ms(time_click, 0.0, 1200.0, zm_bpm);
time_s   = zm_ms2samp(time_ms) : si.smoo;                     // 0..52,920 samples (1.2 s)
g_inc    = 1000.0 / (size_ms * ma.SR) : si.smoo;              // grain phasor increment
g_len    = size_ms * 0.001 * ma.SR : si.smoo;                 // grain length in samples
spray_d  = spray_k * 220.5 : si.smoo;                         // +-0..500 ms scatter depth

// Stepped musical pitch table (control rate; latched per grain, so no smoothing)
rate     = ba.selectn(8, int(pitch_i + 0.5),
                      0.5, 0.66741993, 0.74915354, 1.0,
                      1.33483985, 1.49830708, 2.0, -1.0);
slope    = (1.0 - rate) * g_len;                              // read-head excursion per grain
pre_roll = max(0.0, rate - 1.0) * g_len;                      // up-pitch grains start late
excur    = abs(slope);

mix_m    = mix_k * 0.01;
dry_g    = min(1.0, 2.0 * (1.0 - mix_m)) : si.smoo;
wet_g    = min(1.0, 2.0 * mix_m) : si.smoo;
fb_g     = fdbk_k * 0.01 : si.smoo;
attack_g = attack_k * 0.01 : si.smoo;
tone_a   = 0.035 + 0.965 * (tone_k * 0.01) * (tone_k * 0.01) : si.smoo; // ~250 Hz .. open
DC_A     = 0.00285;                                           // ~20 Hz 1-pole (2 pi 20 / 44100)

// ---- 2. Grain Clock: 1 Master Phasor -> 4 Staggered Voice Phases ----
wrap1(x) = ba.if(x >= 1.0, x - 1.0, x);
master   = (+(g_inc) : wrap1) ~ _;
vph(k)   = wrap1(master + 0.25 * k);
// A forward phasor wraps exactly when its new value lands in [0, inc): this is the
// `p < p'` wrap edge without spending an extra state word per voice.
vtrig(k) = vph(k) < g_inc;
win(p)   = 4.0 * p * (1.0 - p);                               // trig-free parabolic window

// ---- 3. Per-Grain PRNG (1 shared LCG word, stateless hash for L/R decorrelation) ----
lcg      = +(12345) ~ *(1103515245);
rnd_L    = lcg * 4.656612875e-10;                             // [-1, 1)
rnd_R    = (lcg * 1664525 + 1013904223) * 4.656612875e-10;    // decorrelated 2nd draw

// Fixed per-voice stereo decorrelation offsets (samples, 0.7..5 ms)
offL(k)  = ba.selectn(4, k, 0.0, 151.0, 67.0, 223.0);
offR(k)  = ba.selectn(4, k, 113.0, 31.0, 197.0, 89.0);

// Latched grain parameters (sample-and-hold on each voice's wrap edge)
g_slope(k)     = slope : ba.sAndH(vtrig(k));
g_start(r, o, k) = start : ba.sAndH(vtrig(k))
    with {
        raw   = abs(time_s + spray_d * r) + o;                // reflect scatter off 0
        start = min(D_MAX - excur, max(D_MIN, raw)) + pre_roll;
    };

// One grain voice reading the shared ring `buf`
grain(r, o, k, buf) = de.fdelay1(BUF_N, d, buf) * win(p)
    with {
        p = vph(k);
        d = min(D_MAX, max(D_MIN, g_start(r, o, k) + g_slope(k) * p));
    };

// ---- 4. Stereo Granular Tank with Filtered Regenerative Feedback ----
fb_proc(x) = zm_soft_clip(lp - zm_ema(DC_A, lp))
    with {
        lp = zm_ema(tone_a, x * fb_g);
    };

CROSS_C = 0.80;   // same-side weight of the cross-panned voice pair
CROSS_S = 0.45;   // opposite-side weight
NORM    = 0.40;   // ~1 / (4-voice parabolic overlap sum, 2.5..2.75)

gtank(xL, xR, fbL, fbR) = nfbL, nfbR, wetL, wetR
    with {
        bufL = xL + fbL;
        bufR = xR + fbR;

        vL(k) = grain(rnd_L, offL(k), k, bufL);
        vR(k) = grain(rnd_R, offR(k), k, bufR);

        aL = vL(0) + vL(2);  bL = vL(1) + vL(3);
        aR = vR(1) + vR(3);  bR = vR(0) + vR(2);

        wetL = NORM * (aL + CROSS_C * bL + CROSS_S * aR);
        wetR = NORM * (aR + CROSS_C * bR + CROSS_S * aL);

        nfbL = fb_proc(0.85 * wetL + 0.15 * wetR);
        nfbR = fb_proc(0.85 * wetR + 0.15 * wetL);
    };

// ---- 5. Full Stereo Signal Chain (dry path untouched for clean pairing) ----
process(xL, xR) = (xL, xR, (gtank(inL, inR) ~ (_, _) : !, !, _, _)) : mix_out
    with {
        in_att = zm_bbd_attack_st(attack_g, xL, xR);
        inL    = in_att : _, !;
        inR    = in_att : !, _;
        mix_out(dL, dR, wL, wR) =
            (dL * dry_g + zm_soft_clip(wL * 1.45) * wet_g) * level_k,
            (dR * dry_g + zm_soft_clip(wR * 1.45) * wet_g) * level_k;
    };
