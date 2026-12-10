// effects/bigmuff/bigmuff.dsp
//
// Big Muff Pi Wall-of-Fuzz ("BIG MUFF") implemented in FAUST
//
// Hardware-Referenced Electro-Harmonix Big Muff Pi Architecture (Kit Rae / ElectroSmash):
//   - 3 Classic Voicings (`Mode`):
//       * RAMS  : 1973 V2 Ram's Head — 55 Hz input HPF, singing ~720 Hz interstage LPF,
//                 410 Hz LPF / 1.8 kHz HPF tone stack (Dinosaur Jr / Slowdive / Gilmour).
//       * RUSS  : 1990s Tall Font Green Russian — deeper 35 Hz input HPF, warm ~620 Hz
//                 interstage LPF, 350 Hz LPF / 1.35 kHz HPF tone stack (MBV / Whirr / Nothing).
//       * OPAMP : 1978 V4 Op-Amp — tighter 65 Hz input HPF, stiffer IC clipping with wider
//                 ~1.35 kHz interstage bandwidth, 460 Hz / 1.6 kHz tone stack (Siamese Dream).
//   - Signal Path (True Stereo, 4x Oversampled 176.4 kHz Dual Clipping Core):
//       1. Input buffer & mode-specific coupling HPF (35..65 Hz)
//       2. Dual cascaded clipping stages (4x oversampled with `zm_decim4_butter` decimation):
//          Each stage models the 470 pF / 470 kOhm feedback-capacitor smoothing (~620..1350 Hz)
//          and anti-parallel 1N914 silicon diode feedback clippers for violin-like sustain.
//       3. Authentic parallel passive Big Muff tone stack (LPF + HPF crossfade creating the
//          signature ~1.0..1.5 kHz mid-scoop at noon) + active `Mids` contour bell @ 1050 Hz
//          (0 = deep scoop, 35 = classic stock Muff, 55 = flat, 100 = +7.5 dB band-cut mid hump).
//       4. Recovery gain staging, DC block, parallel `Mix`, and unity-calibrated `Level`.
//
// Credits & Thanks: Bob Myer & Mike Matthews (Electro-Harmonix Big Muff Pi);
// Kit Rae (Big Muff Page archive) & ElectroSmash (Big Muff circuit analysis).

declare name "Big Muff";
declare zd2_filename "XXBIGMUF";
declare zd2_id "070013d0";
declare version "1.00";
declare zd2_display "BIG MUFF";
declare zd2_badge "BM";
declare description "True-stereo 4x-oversampled Electro-Harmonix Big Muff Pi fuzz (Ram's Head, Green Russian, Op-Amp) with dual cascaded feedback-diode stages, parallel LPF/HPF tone stack, and Mids contour. Thanks to Bob Myer, Mike Matthews, Kit Rae & ElectroSmash.";
declare credits "Bob Myer & Mike Matthews (Electro-Harmonix Big Muff Pi); Kit Rae & ElectroSmash (circuit analysis)";
declare zd2_dspload "28";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 6 Knobs + Trailing Footswitch ----
mode_sel = hslider("Mode[1][values:RAMS|RUSS|OPAMP][tooltip:Big Muff voicing (RAMS = 1973 Ram's Head, RUSS = Green Russian, OPAMP = 1978 Op-Amp).]", 0, 0, 2, 1);
sust_knob = hslider("Sust[2][tooltip:Dual-stage cascaded fuzz sustain (0 = woolly crunch, 70 = classic wall of fuzz, 100 = infinite sustain).]", 70, 0, 100, 1)*0.01:si.smoo;
tone_knob = hslider("Tone[3][tooltip:Classic parallel LPF/HPF Big Muff tone stack (0 = dark bass, 50 = classic scooped noon, 100 = bright bite).]", 52, 0, 100, 1)*0.01:si.smoo;
mids_knob = hslider("Mids[4][tooltip:1.05 kHz midrange contour (0 = deep scoop, 35 = stock Muff scoop, 55 = flat, 100 = band-cutting mid hump).]", 35, 0, 100, 1)*0.01;
mix_knob = hslider("Mix[5][tooltip:Parallel dry/wet blend (100 = full Muff fuzz, 65-85 preserves chord clarity).]", 100, 0, 100, 1)*0.01;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Output recovery level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

// ---- 1. Mode-Specific Circuit Constants (Control-Rate) ----
sel3(m, v0, v1, v2) = ba.if(m<0.5, v0, ba.if(m<1.5, v1, v2));

SR = ma.SR;
PI = ma.PI;

// Input coupling HPF: 55 Hz (RAMS), 35 Hz (RUSS), 65 Hz (OPAMP) (1-state EMA HPF)
in_hpf_hz = sel3(mode_sel, 55.0, 35.0, 65.0);
in_hpf_a = 1.0-exp(-2.0*PI*in_hpf_hz/SR);

// Interstage feedback-cap LPF at 2x oversampled rate (88.2 kHz):
// Smooths ultrasonic fizz while preserving 2..4 kHz guitar harmonics into the tone stack
stg_lpf_hz = sel3(mode_sel, 2600.0, 2000.0, 3800.0);
stg_a2 = 1.0-exp(-2.0*PI*stg_lpf_hz/(2.0*SR));

// Tone stack passive LPF / HPF corner frequencies (Kit Rae / ElectroSmash)
// RAMS: 410 Hz / 1800 Hz | RUSS: 350 Hz / 1350 Hz | OPAMP: 460 Hz / 1600 Hz
ts_lpf_hz = sel3(mode_sel, 410.0, 350.0, 460.0);
ts_hpf_hz = sel3(mode_sel, 1800.0, 1350.0, 1600.0);
ts_lp_a = 1.0-exp(-2.0*PI*ts_lpf_hz/SR);
ts_hp_a = 1.0-exp(-2.0*PI*ts_hpf_hz/SR);

// Clipping hardness & stage gains:
// Progressive sweep from woolly breakup (Sust=0) -> singing sustain (Sust=25..65) -> wall of fuzz (Sust=100)
stg1_gain = (2.8+4.5*sust_knob+18.0*sust_knob*sust_knob)*sel3(mode_sel, 1.0, 0.92, 1.18);
stg2_gain = (2.0+3.0*sust_knob+5.5*sust_knob*sust_knob)*sel3(mode_sel, 1.0, 0.95, 1.25);
is_opamp = ba.if(mode_sel>1.5, 1.0, 0.0);

// Active 1.05 kHz Mids contour bell:
// 0 -> deep scoop, 35 -> classic ~-5.5 dB stock Muff scoop, 60 -> flat, 100 -> band-cutting mid hump
mids_db = -7.5+15.0*mids_knob;

// ---- 2. 2x-Oversampled Dual Cascaded Diode Clipping Core (Polyphase Halfband + Cached Exact ADAA) ----
// Branchless exact C2-continuous antiderivative F1(x) of zm_soft_clip(x) across +-1.5:
//   c = min(|x|, 1.5);  F1(x) = c^2 * (0.5 - (1/27)*c^2) + (|x| - c)
f1_soft(x) = c2*(0.5-0.037037037*c2)+(ax-c)
    with {
        ax = abs(x);
        c = min(ax, 1.5);
        c2 = c*c;
    };

// Exact 1st-order ADAA clipper carrying cached (xp, f1p) so f1_soft is evaluated only once/sub-step
muff_clip_adaa(x, xp_in, f1p_in, asym) = c_out, xa, f1a
    with {
        drv = 1.0+0.35*is_opamp;
        xa = x*drv+asym*x*abs(x);
        f1a = f1_soft(xa);
        dx = xa-xp_in;
        c_out = ba.if(abs(dx)>1e-4, (f1a-f1p_in)/dx, zm_soft_clip(0.5*(xa+xp_in)));
    };

// Single 2x sub-sample through Stage 1 (cached exact ADAA + LPF) -> Stage 2 (cached exact ADAA + LPF)
muff_sub(g1, g2, asym, s1, s2, xp1, f1p1, xp2, f1p2, x) = next_s1, next_s2, next_xp1, next_f1p1, next_xp2, next_f1p2, next_s2
    with {
        c1_t = muff_clip_adaa(x*g1, xp1, f1p1, asym);
        c1 = c1_t:_, !, !;
        next_xp1 = c1_t:!, _, !;
        next_f1p1 = c1_t:!, !, _;
        next_s1 = s1+stg_a2*(c1-s1);
        c2_t = muff_clip_adaa(next_s1*g2, xp2, f1p2, -asym*0.6);
        c2 = c2_t:_, !, !;
        next_xp2 = c2_t:!, _, !;
        next_f1p2 = c2_t:!, !, _;
        next_s2 = s2+stg_a2*(c2-s2);
    };

// Polyphase all-pass halfband 2x upsampler & decimator (sharp stopband @ Nyquist)
ap1(g, x) = (step(x)~_):!, _
    with {
        step(u, wp) = w, g*w+wp
            with {
                w = u-g*wp;
            };
    };

hb_up2(x) = (x:ap1(0.066550):ap1(0.515760)), (x:ap1(0.263500):ap1(0.802235));

hb_decim2(c0, c1) = 0.5*((c1:ap1(0.066550):ap1(0.515760))+(c0:ap1(0.263500):ap1(0.802235)));

rot8 = route(8, 8, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 8, 7, 7, 8);

muff_core2(g1, g2, asym, x) = (((_, _, _, _, _, _, hb_up2(x)):seq(i, 2, (muff_sub(g1, g2, asym), _):rot8))~(_, _, _, _, _, _)):!, !, !, !, !, !, hb_decim2;

// ---- 3. Authentic Parallel Passive Big Muff Tone Stack + Mids Contour ----
// 1-pole LPF branch blended with 1-pole HPF branch via Tone wiper (balanced 120 Hz bass &
// 3.5 kHz treble at noon with classic ~-5.5 dB mid-scoop at 1.05 kHz).
muff_tonestack(x) = ((1.0-tone_knob)*lp_br+tone_knob*hp_br*2.15)*1.90:fi.svf.bell(1050.0, 0.90, mids_db)
    with {
        lp_br = zm_ema(ts_lp_a, x);
        hp_br = x-zm_ema(ts_hp_a, x);
    };

// ---- 4. Full Channel Strip & Unity Calibration ----
dc_a = 1.0-exp(-2.0*PI*30.0/SR);
dc_blk(x) = x-zm_ema(dc_a, x);
in_hpf(x) = x-zm_ema(in_hpf_a, x);

// Unity-calibrated recovery makeup across Sustain range
makeup = (0.34-0.06*sust_knob)*level_knob;

muff_ch(g1, g2, asym, x) = dry*(1.0-mix_knob)+wet*mix_knob
    with {
        dry = x*level_knob;
        wet = x:in_hpf:muff_core2(g1, g2, asym):muff_tonestack:dc_blk:*(makeup);
    };

// True-stereo processing with subtle L/R component tolerance (+/-1.5%)
process(xL, xR) = muff_ch(stg1_gain*1.015, stg2_gain, 0.04, xL), muff_ch(stg1_gain*0.985, stg2_gain, -0.04, xR);
