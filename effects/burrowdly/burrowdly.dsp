// effects/burrowdly/burrowdly.dsp
//
// Burrow Delay ("BURROW DL") — True-Stereo Dual Digital Delay inspired by the Strymon DIG
// implemented in FAUST for Zoom MS Plus pedals (44.1 kHz).
//
// DSP Architecture (Stereo-In -> Stereo-Out, 4 x 32,768-float SDRAM Ring Buffers = 524 KB):
//   1. True-Stereo Dual Delay Lines:
//        - Delay 1 (L/R): Master time (20..700 ms or BPM-synced 1/16..1/4.)
//        - Delay 2 (L/R): Synchronized subdivision ratio of Delay 1:
//            1/3 (Triplet), 1/2 (Eighth), GOLD (0.618 Golden Ratio),
//            3/4 (Dotted Eighth), 1/1 (Unison), 3/2 (Dotted Quarter, clamped <= 735 ms)
//        - Full 4-buffer stereo layout preserves stereo panning for panned pads and synths.
//   2. 3 Vintage-to-Modern Digital Delay Voicings (`Voice`):
//        - 24/96 : Pristine high-resolution studio digital delay (wideband, clean headroom)
//        - ADM   : Early-80s Adaptive Delta Modulation (slope-overload transient warmth,
//                  compander punch, ~10 kHz top-end rolloff)
//        - 12BIT : Mid-80s 12-bit PCM rack delay (dithered 12-bit quantization, warm
//                  ~7.2 kHz anti-aliasing LPF, subtle saturation)
//   3. 3 Dual-Delay Topologies x 3 Modulation Depths (`Route`):
//        - SER / SER+L / SER+D : True-stereo Series cascade (Delay 1 -> Delay 2)
//        - PNG / PNG+L / PNG+D : Stereo criss-cross Ping-Pong (L <-> R bouncing repeats)
//        - PAR / PAR+L / PAR+D : True-stereo Parallel dual delay (Delay 1 || Delay 2)
//        - Modulation: Off, Light (+-0.36 ms), Deep (+-1.4 ms) via dual quadrature Q31 LFOs
//   4. Bipolar Repeat Filter (`Tone`):
//        - 0..50  : Progressive 1-pole LPF darkening (~900 Hz .. wide open)
//        - 50..100: Progressive 1-pole HPF thinning (wide open .. ~1.2 kHz airy pad wash)
//   5. Independent Delay 2 Level (`D2 Lv`), Constant-Dry Dry/Wet (`Mix`, up to 100% wet),
//      Unity-calibrated stock `Level`, and trailing `ON/OFF` footswitch.
//
declare name "BurrowDly";
declare zd2_filename "XXBRWDLY";
declare zd2_id "080012f0";
declare version "1.00";
declare zd2_display "BURROW DL";
declare zd2_badge "BW";
declare description "True-stereo dual digital delay inspired by the Strymon DIG: 24/96, ADM, and 12-bit voicings; Series, Ping-Pong, and Parallel routings with Off/Light/Deep modulation; Golden Ratio & musical subdivisions; and bipolar repeat tone.";
declare zd2_dspload "35";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");

// ---- 9 Knobs + Trailing Footswitch Toggle ----
// Page 1: Core Delay & Rhythm
voice_sel  = hslider("Voice[1][values:24/96|ADM|12BIT][tooltip:Digital delay voicing (24/96 = crisp studio, ADM = early-80s adaptive delta modulation, 12BIT = mid-80s 12-bit PCM).]", 0, 0, 2, 1);
route_sel  = hslider("Route[2][values:SER|SER+L|SER+D|PNG|PNG+L|PNG+D|PAR|PAR+L|PAR+D][tooltip:Dual-delay routing (SER = Series, PNG = Ping-Pong, PAR = Parallel) + modulation depth (Off, +L = Light, +D = Deep).]", 1, 0, 8, 1);
time_click = hslider("Time[3][time_sync:20..700][tooltip:Delay 1 master time: 20..700 ms (clicks 0..680), then 1/16..1/4. synced to pedal BPM.]", 360, 0, 687, 1);
sub_sel    = hslider("Sub[4][values:1/3|1/2|GOLD|3/4|1/1|3/2][tooltip:Delay 2 time ratio relative to Delay 1 (GOLD = 0.618 Golden Ratio ambient wash).]", 2, 0, 5, 1);

// Page 2: Feedback, Tone & Balance
fdbk_k     = hslider("Fdbk[5][tooltip:Master repeat feedback / regeneration (0..95%; saturates smoothly near max).]", 45, 0, 95, 1);
tone_k     = hslider("Tone[6][tooltip:Bipolar repeat filter (0 = dark warm LPF, 50 = neutral, 100 = airy HPF for pad washes).]", 50, 0, 100, 1);
d2_lv_k    = hslider("D2 Lv[7][tooltip:Delay 2 wet output level (0 = Delay 1 solo, 70 = balanced dual, 100 = Delay 2 prominent).]", 70, 0, 100, 1);
mix_k      = hslider("Mix[8][tooltip:Dry/Wet blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 45, 0, 100, 1);

// Page 3: Output & Trails
level_k    = hslider("Level[9][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Control-Rate Parameter Maps (Hoisted Ahead of si.smoo) ----
BUF_N = 32768;
D_MIN = 4.0;
D_MAX = 32550.0;  // ~738 ms ceiling (leaves headroom for +-62 sample modulation)

// Decode Route (0=SER, 1=PNG, 2=PAR) and Mod depth (0=Off, 1=Light, 2=Deep)
route_i = int(min(2.0, max(0.0, floor((route_sel + 0.1) * 0.33333334))));
mod_i   = int(min(2.0, max(0.0, floor(route_sel + 0.1) - 3.0 * route_i)));
voice_i = int(min(2.0, max(0.0, floor(voice_sel + 0.5))));
sub_i   = int(min(5.0, max(0.0, floor(sub_sel + 0.5))));

// Routing flags (smoothed lightly for click-free switching)
is_ser  = ba.if(route_i < 0.5, 1.0, 0.0) : si.smoo;
is_png  = ba.if((route_i > 0.5) & (route_i < 1.5), 1.0, 0.0) : si.smoo;
is_par  = ba.if(route_i > 1.5, 1.0, 0.0) : si.smoo;

// Modulation depth in samples: Off=0, Light=16 (~0.36 ms), Deep=62 (~1.4 ms)
mod_smps = ba.selectn(3, mod_i, 0.0, 16.0, 62.0) : si.smoo;

// Delay 1 & Delay 2 times in samples
time1_ms = zm_time_sync_ms(time_click, 20.0, 700.0, zm_bpm);
sub_mul  = ba.selectn(6, sub_i, 0.33333333, 0.5, 0.61803399, 0.75, 1.0, 1.5);
time1_s  = aa.clip(441.0, 30870.0, zm_ms2samp(time1_ms)) : si.smoo;
time2_s  = aa.clip(220.0, 32400.0, zm_ms2samp(time1_ms * sub_mul)) : si.smoo;

// Voice blend weights (control-rate smoothed so switching voices never clicks)
v_2496   = ba.if(voice_i < 0.5, 1.0, 0.0) : si.smoo;
v_adm    = ba.if((voice_i > 0.5) & (voice_i < 1.5), 1.0, 0.0) : si.smoo;
v_12bit  = ba.if(voice_i > 1.5, 1.0, 0.0) : si.smoo;

// Feedback gains
fb_g     = (fdbk_k * 0.01) * 0.96 : si.smoo;
fb_ser2  = fb_g * 0.76;   // gentle scaling on Delay 2 in Series so cascaded tails stay lush

// Bipolar Tone filter (0..50 = LPF darkening, 50 = flat, 50..100 = HPF airy thinning)
// LPF alpha: 0.12 (~900 Hz) at Tone=0 -> 1.0 (bypass) at Tone>=50
t_lo     = min(1.0, max(0.0, tone_k * 0.02));
lp_a     = (0.12 + 0.88 * t_lo * t_lo) : si.smoo;
// HPF alpha: 0.0 (bypass) at Tone<=50 -> 0.16 (~1.2 kHz) at Tone=100
t_hi     = min(1.0, max(0.0, (tone_k - 50.0) * 0.02));
hp_a     = (0.16 * t_hi * t_hi) : si.smoo;
DC_A     = 0.00285;       // ~20 Hz DC blocker inside feedback loop

// Delay 2 wet level & normalization so overall wet bus stays balanced
d2_g     = (d2_lv_k * 0.01) : si.smoo;
wet_norm = (1.0 / (1.0 + 0.55 * (d2_lv_k * 0.01))) : si.smoo;

// Constant-dry Zoom / Strymon Dry/Wet mix
mix_m    = mix_k * 0.01;
dry_g    = min(1.0, 2.0 * (1.0 - mix_m)) : si.smoo;
wet_g    = min(1.0, 2.0 * mix_m) : si.smoo;

// ---- 2. Dual Quadrature Modulation LFOs (Wavetable-Free Q31) ----
lfo1_s = zm_osc(0.41);
lfo1_c = zm_osccos(0.41);
lfo2_s = zm_osc(0.57);
lfo2_c = zm_osccos(0.57);

mod1_l =  lfo1_s * mod_smps;
mod1_r =  lfo1_c * mod_smps;
mod2_l = -lfo2_c * mod_smps;
mod2_r =  lfo2_s * mod_smps;

// ---- 3. Tiny LCG Dither for 12-Bit PCM Voice ----
lcg    = +(12345) ~ *(1103515245);
dith_l = lcg * 1.1e-13;
dith_r = (lcg * 1664525 + 1013904223) * 1.1e-13;

// ---- 4. Digital Delay Voice & Bipolar Tone Processor ----
// ADM slope-limiter: models early-80s Adaptive Delta Modulation slew-overload warmth
// (unity on gentle signals, soft-compressed slope on fast hot transients).
adm_slew(x) = slew_step(x) ~ _
    with {
        slew_step(in, prev) = prev + zm_soft_clip((in - prev) * 2.2) * 0.45454545;
    };

// Combined voice shaper (24/96, ADM, 12BIT) + bipolar Tone + DC block + soft ceiling
voice_tone(dith, x) = zm_soft_clip(dc_free)
    with {
        // 24/96: clean wideband pass-through
        y_2496  = x;
        // ADM: gentle slew-overload + warm ~10 kHz rolloff + subtle punchy saturation
        y_adm   = zm_ema(0.72, adm_slew(x * 1.08)) * 0.94;
        // 12BIT: warm ~7.2 kHz anti-aliasing LPF + dithered 12-bit PCM quantization
        pre12   = zm_ema(0.58, zm_soft_clip(x * 1.12) * 0.90);
        y_12bit = zm_quant12(pre12 + dith);

        voiced  = v_2496 * y_2496 + v_adm * y_adm + v_12bit * y_12bit;
        // Bipolar Tone: LPF below 50, HPF above 50
        toned_l = zm_ema(lp_a, voiced);
        toned   = toned_l - zm_ema(hp_a, toned_l);
        // 20 Hz DC blocker to guarantee zero drift at high feedback
        dc_free = toned - zm_ema(DC_A, toned);
    };

// ---- 5. True-Stereo 4-Buffer Dual Delay Tank ----
// 4 x 32,768-float SDRAM rings (524,288 B <= 705,600 B cap).
// Preserves full stereo panning in Series, Parallel, and criss-cross Ping-Pong.
burrow_tank(inL, inR, w1L, w1R, w2L, w2R) = nw1L, nw1R, nw2L, nw2R, wetL, wetR
    with {
        // In Ping-Pong, Delay 1 R uses time2_s and Delay 2 L uses time1_s so both
        // panned stereo pads and mono inputs bounce cleanly L <-> R.
        d1L = aa.clip(D_MIN, D_MAX, time1_s + mod1_l);
        d1R = aa.clip(D_MIN, D_MAX, (1.0 - is_png) * time1_s + is_png * time2_s + mod1_r);
        d2L = aa.clip(D_MIN, D_MAX, (1.0 - is_png) * time2_s + is_png * time1_s + mod2_l);
        d2R = aa.clip(D_MIN, D_MAX, time2_s + mod2_r);

        // 3-point quadratic Lagrange interpolation (smooth modulation, low SDRAM load)
        raw1L = de.fdelay2(BUF_N, d1L, w1L);
        raw1R = de.fdelay2(BUF_N, d1R, w1R);
        raw2L = de.fdelay2(BUF_N, d2L, w2L);
        raw2R = de.fdelay2(BUF_N, d2R, w2R);

        // Apply selected digital voicing + bipolar tone + DC blocker to each tap
        t1L = voice_tone(dith_l, raw1L);
        t1R = voice_tone(dith_r, raw1R);
        t2L = voice_tone(dith_l, raw2L);
        t2R = voice_tone(dith_r, raw2R);

        // Routing matrix for the 4 ring buffer write inputs:
        //   SER: w1 = in + fb*t1,       w2 = t1 + fb_ser2*t2       (true-stereo cascade)
        //   PNG: w1L = inL + fb*t2R,    w1R = inR + fb*t2L,
        //        w2R = t1L,             w2L = t1R                  (criss-cross L <-> R)
        //   PAR: w1 = in + fb*t1,       w2 = in + fb*t2            (true-stereo parallel)
        nw1L = zm_soft_clip(inL + (is_ser + is_par) * fb_g * t1L + is_png * fb_g * t2R);
        nw1R = zm_soft_clip(inR + (is_ser + is_par) * fb_g * t1R + is_png * fb_g * t2L);

        nw2L = zm_soft_clip(
            is_ser * (t1L + fb_ser2 * t2L)
            + is_png * t1R
            + is_par * (inL + fb_g * t2L)
        );
        nw2R = zm_soft_clip(
            is_ser * (t1R + fb_ser2 * t2R)
            + is_png * t1L
            + is_par * (inR + fb_g * t2R)
        );

        // Stereo wet mix with independent Delay 2 level and level normalization
        wetL = (t1L + d2_g * t2L) * wet_norm;
        wetR = (t1R + d2_g * t2R) * wet_norm;
    };

// ---- 6. Complete Stereo Process (Dry Path Untouched) ----
process(xL, xR) = (xL, xR, (burrow_tank(xL, xR) ~ (_, _, _, _) : !, !, !, !, _, _)) : mix_out
    with {
        mix_out(dL, dR, wL, wR) =
            (dL * dry_g + zm_soft_clip(wL) * wet_g) * level_k,
            (dR * dry_g + zm_soft_clip(wR) * wet_g) * level_k;
    };
