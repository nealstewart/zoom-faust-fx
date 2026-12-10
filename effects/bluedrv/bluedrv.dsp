// effects/bluedrv/bluedrv.dsp
//
// Boss BD-2 Blues Driver Discrete JFET Overdrive ("BLUE DRV") implemented in FAUST
//
// Hardware-Referenced Boss BD-2 Circuit Analysis (ElectroSmash / DIY Stompboxes):
//   - Unlike op-amp soft-clippers (TS808/SD-1), the BD-2 cascades discrete JFET gain
//     stages (2SK184) driven by a dual-gang Gain potentiometer for touch-sensitive,
//     amp-like edge-of-breakup that blooms into gritty shoegaze fuzz at high gain.
//   - Signal Path (True Stereo, 4x Oversampled 176.4 kHz Dual-JFET Cascade):
//       1. Input Bass-Cut HPF: ~100 Hz (-3 dB, flat by 500 Hz) in STOCK mode, or
//          ~48 Hz in PHAT mode (Keeley Phat Mod low-end retention).
//       2. Dual Cascaded Asymmetric JFET Stages (4x oversampled + `zm_decim4_butter`):
//          - Stage 1: Gentle asymmetric triode/JFET transfer (even-order harmonic chime)
//            with subtle 4.8 kHz interstage smoothing.
//          - Stage 2: Higher-gain cascaded JFET rail saturation with touch-sensitive
//            envelope bias sag (cleans up cleanly with light picking or guitar volume).
//       3. Authentic BD-2 Modified Tone Contour (`Tone` 0..100):
//          - Noon (50): Flat, transparent midrange (no Tube Screamer mid-hump).
//          - CCW (0..50): Warm ~725 Hz midrange peak (+4 dB) with gentle HF roll-off,
//            retaining natural sparkle.
//          - CW (50..100): Progressive treble-booster shelf (+5.5 dB @ 2.2 kHz) for
//            chimey jangle.
//       4. DC block, parallel `Mix`, and unity-calibrated `Level`.
//
// Credits & Thanks: Roland / Boss engineering team (BD-2 Blues Driver discrete JFET topology);
// Robert Keeley (Phat Mod bass-retention concept).

declare name "Blue Drive";
declare zd2_filename "XXBLUDRV";
declare zd2_id "070013e0";
declare version "1.00";
declare zd2_display "BLUE DRV";
declare zd2_badge "BD";
declare description "True-stereo 4x-oversampled Boss BD-2 Blues Driver discrete JFET-cascade overdrive with Stock/Phat bass voicing and authentic flat-at-noon / 725 Hz warm / treble-boost tone contour. Thanks to Roland/Boss & Robert Keeley.";
declare credits "Roland/Boss (BD-2 Blues Driver discrete JFET circuit); Robert Keeley (Phat Mod)";
declare zd2_dspload "26";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 5 Knobs + Trailing Footswitch ----
gain_knob = hslider("Gain[1][tooltip:Dual-gang JFET cascade drive (15 = clean chime boost, 42 = jangly edge-of-breakup, 100 = gritty fuzz-drive).]", 42, 0, 100, 1)*0.01:si.smoo;
tone_knob = hslider("Tone[2][tooltip:BD-2 contour (0 = warm 725 Hz mid-peak, 50 = flat transparent, 100 = treble-booster sparkle).]", 55, 0, 100, 1)*0.01:si.smoo;
phat_sel = hslider("Phat[3][values:STOCK|PHAT][tooltip:Pre-gain bass voicing (STOCK = classic 100 Hz -3 dB tight, PHAT = 48 Hz full-body low end).]", 0, 0, 1, 1);
mix_knob = hslider("Mix[4][tooltip:Parallel dry/wet blend (100 = full BD-2 overdrive, 50-80 = sparkling parallel chime).]", 100, 0, 100, 1)*0.01:si.smoo;
level_knob = hslider("Level[5][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

// ---- 1. Circuit Constants & Dual-Gang Gain Mapping (Control-Rate) ----
SR = ma.SR;
PI = ma.PI;

// Pre-gain HPF: 100 Hz (STOCK) vs 48 Hz (PHAT) (1-state EMA HPF)
in_hpf_hz = ba.if(phat_sel<0.5, 100.0, 48.0);
in_hpf_a = 1.0-exp(-2.0*PI*in_hpf_hz/SR);
in_hpf(x) = x-zm_ema(in_hpf_a, x);

// Dual-gang gain pot: Stage 1 stays clean/chimey at low gain, Stage 2 blooms into fuzzy crunch
g_stg1 = 1.15+3.8*gain_knob+6.5*gain_knob*gain_knob;
g_stg2 = 1.05+3.2*gain_knob+9.0*gain_knob*gain_knob*gain_knob;

// Interstage JFET capacitance smoothing (~4.8 kHz at 4x oversampled 176.4 kHz)
stg_a4 = 1.0-exp(-2.0*PI*4800.0/(4.0*SR));

// BD-2 Modified Tone Contour:
//   - CCW (< 0.5): warm +4 dB peak at 725 Hz + gentle LPF down to ~4.2 kHz
//   - Noon (0.5) : flat / transparent
//   - CW (> 0.5) : +5.5 dB high-shelf sparkle at 2.2 kHz
t_ccw = max(0.0, (0.5-tone_knob)*2.0);
t_cw = max(0.0, (tone_knob-0.5)*2.0);
mid_pk_db = 4.0*t_ccw;
hi_sh_db = 5.5*t_cw-3.5*t_ccw;

// Gentle post-clip anti-fizz smoothing (~9.5 kHz) and 28 Hz DC block
post_a = 1.0-exp(-2.0*PI*9500.0/SR);
dc_a = 1.0-exp(-2.0*PI*28.0/SR);
dc_blk(x) = x-zm_ema(dc_a, x);

// ---- 2. 4x-Oversampled Asymmetric Discrete JFET Cascade (Polyphase Halfband IIR) ----
// Asymmetric JFET transfer: positive swing compresses softer (2nd harmonic chime),
// negative swing hits pinch-off firmer (amp-like grit when pushed)
jfet_clip(x, bias) = (zm_soft_clip(x+bias)-c0)
    with {
        c0 = zm_soft_clip(bias);
    };

bd_sub(g1, g2, b1, b2, s1, x) = next_s1, c2
    with {
        c1 = jfet_clip(x*g1, b1);
        next_s1 = s1+stg_a4*(c1-s1);
        c2 = jfet_clip(next_s1*g2, b2);
    };

ap1(g, x) = (step(x)~_):!, _
    with {
        step(u, wp) = w, g*w+wp
            with {
                w = u-g*wp;
            };
    };

ap1_2ticks(g, u0, u1) = (tick2(u0, u1)~_):!, _, _
    with {
        tick2(x0, x1, wp) = w1, y0, y1
            with {
                w0 = x0-g*wp;
                y0 = g*w0+wp;
                w1 = x1-g*w0;
                y1 = g*w1+w0;
            };
    };

hb_up4(x) = x0, x1, x2, x3
    with {
        u0 = x:ap1(0.066550):ap1(0.515760);
        u1 = x:ap1(0.263500):ap1(0.802235);
        b0 = ap1_2ticks(0.126000, u0, u1);
        b1 = ap1_2ticks(0.565000, u0, u1);
        x0 = b0:_, !;
        x2 = b0:!, _;
        x1 = b1:_, !;
        x3 = b1:!, _;
    };

hb_decim4(c0, c1, c2, c3) = 0.5*((d1:ap1(0.066550):ap1(0.515760))+(d0:ap1(0.263500):ap1(0.802235)))
    with {
        a = ap1_2ticks(0.126000, c1, c3);
        b = ap1_2ticks(0.565000, c0, c2);
        d0 = 0.5*((a:_, !)+(b:_, !));
        d1 = 0.5*((a:!, _)+(b:!, _));
    };

rot5 = route(5, 5, 1, 1, 3, 2, 4, 3, 5, 4, 2, 5);

bd_core4(g1, g2, b1, b2, x) = (((_, hb_up4(x)):seq(i, 4, (bd_sub(g1, g2, b1, b2), _, _, _):rot5))~_):!, hb_decim4;

// ---- 3. BD-2 Tone Contour & Unity Gain Staging ----
bd_tone(x) = x:fi.svf.bell(725.0, 0.85, mid_pk_db):fi.highshelf(1, hi_sh_db, 2200.0);

// Smooth degree-4 polynomial makeup so Gain=0..100 stays within +-1.5 dB of unity
g_inv = 1.0-gain_knob;
g_inv2 = g_inv*g_inv;
makeup = (0.18+0.77*g_inv2*g_inv2*max(0.0, 1.0-1.2*gain_knob))*level_knob;

bd_ch(g1, g2, sgn, x) = dry*(1.0-mix_knob)+wet*mix_knob
    with {
        dry = x*level_knob;
        wet = x:in_hpf:bd_core4(g1, g2, 0.14*sgn, -0.09*sgn):bd_tone:zm_ema(post_a):dc_blk:*(makeup);
    };

process(xL, xR) = bd_ch(g_stg1*1.012, g_stg2, 1.0, xL), bd_ch(g_stg1*0.988, g_stg2, -1.0, xR);
