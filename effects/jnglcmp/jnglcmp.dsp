// effects/jnglcmp/jnglcmp.dsp
//
// Optical Jangle Compressor + 900 Hz Tilt EQ ("JNGL CMP") implemented in FAUST
//
// Hardware-Referenced Diamond CPR-1 Optical Compressor Architecture:
//   - VTL5C3 Vactrol Feedback Optical Topology:
//       * Stereo-linked feedback sidechain (post-attenuation signal feeds a 2nd-order
//         110 Hz HPF double-filter to eliminate low-E pumping while tracking upper-string
//         jangle accurately).
//       * Authentic VTL5C3 CdS photocell ballistics: ~8 ms default attack (configurable
//         4..24 ms so initial pick snap slips through for chime) and dual-stage optical
//         release (~90 ms fast recovery + ~280 ms smooth photocell tail via `max()`).
//       * Musical 3:1 soft-knee compression calibrated for guitar pickups (-8 to -34 dBFS
//         threshold sweep with automatic level-compensated makeup).
//   - Classic 900 Hz +/-6 dB Tilt EQ (Ambler / Self seesaw topology):
//       * Single-knob fulcrum at 900 Hz: CCW warms lows & tames highs, 50 is dead flat,
//         CW adds sparkling jangle chime (+6 dB high shelf / -6 dB low shelf).
//   - True stereo with subtle OP275-style headroom safety ceiling, parallel `Mix`, and `Level`.
//
// Credits & Thanks: Diamond Pedals (CPR-1 VTL5C3 optical compressor & 900 Hz Tilt EQ);
// Douglas Self & Reg Williamson (Tilt EQ topology).

declare name "Jangle Comp";
declare zd2_filename "XXJNGLCP";
declare zd2_id "010013f0";
declare version "1.00";
declare zd2_display "JNGL CMP";
declare zd2_badge "JC";
declare description "True-stereo Diamond CPR-1-inspired VTL5C3 optical feedback guitar compressor (dual-stage optical release, 110 Hz SC HPF) with classic 900 Hz +/-6 dB jangle Tilt EQ and parallel mix. Thanks to Diamond Pedals.";
declare credits "Diamond Pedals (CPR-1 optical compressor & 900 Hz Tilt EQ)";
declare zd2_dspload "14";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 5 Knobs + Trailing Footswitch ----
comp_knob = hslider("Comp[1][tooltip:VTL5C3 optical compression amount (0 = transparent buffer, 45 = lush jangle sustain, 100 = deep squash).]", 45, 0, 100, 1)*0.01:si.smoo;
tilt_knob = hslider("Tilt[2][tooltip:900 Hz +/-6 dB seesaw Tilt EQ (0 = warm dark jazz, 50 = flat, 65-85 = sparkling jangle chime).]", 62, 0, 100, 1)*0.01:si.smoo;
attk_ms = hslider("Attk[3][unit:ms][tooltip:Optical attack time (4..24 ms; 8 ms lets guitar pick sparkle slip through).]", 8.0, 4.0, 24.0, 1.0);
mix_knob = hslider("Mix[4][tooltip:Parallel dry/wet blend (100 = full optical comp, 60-80 = natural transient blend).]", 100, 0, 100, 1)*0.01:si.smoo;
level_knob = hslider("Level[5][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

// ---- 1. VTL5C3 Optical Ballistics & Guitar-Calibrated Thresholds (Control-Rate) ----
SR = ma.SR;

// Threshold sweeps -8 dBFS (Comp=0) -> -34 dBFS (Comp=100) for passive & active guitar pickups
thresh_db = -8.0-26.0*comp_knob;
// Gentle musical 3:1 optical slope (with 8 dB soft knee)
slope = 0.6667*min(1.0, comp_knob*2.5);
// Automatic level-compensated makeup (+0..+9.5 dB) so Comp stays near perceived unity
auto_mk = ba.db2linear(9.5*comp_knob*comp_knob);

// VTL5C3 dual-stage optical attack/release alphas
att_fast_a = 1.0-exp(-1.0/(max(0.002, attk_ms*0.001)*SR));
rel_fast_a = 1.0-exp(-1.0/(0.090*SR));
// ~90 ms initial optical recovery
att_slow_a = 1.0-exp(-1.0/(max(0.008, attk_ms*0.003)*SR));
rel_slow_a = 1.0-exp(-1.0/(0.280*SR));
// ~280 ms CdS photocell decay tail
gain_sm_p = exp(-1.0/(0.0005*SR));
// 0.5 ms gain-change micro-smoother

// 900 Hz +/-6 dB Tilt EQ gain (0 -> -6 dB hi / +6 dB lo, 0.5 -> flat, 1.0 -> +6 dB hi / -6 dB lo)
tilt_db = (tilt_knob-0.5)*12.0;

// ---- 2. Asymmetric Optical Envelope Followers & Soft-Knee Gain Computer ----
env_ar(a_att, a_rel, x) = (step(x)~_)
    with {
        step(v, prev) = prev+ba.if(v>prev, a_att, a_rel)*(v-prev);
    };

// 8 dB soft-knee optical gain reduction (dB)
soft_knee_gr(over_db) = ba.if(over_db<=-4.0,
    0.0,
    ba.if(over_db>=4.0,
        over_db*slope,
        0.0625*(over_db+4.0)*(over_db+4.0)*slope));

// Feedback optical detector: 85% feedback / 15% feed-forward prevents overshoot on loud strums
opto_gain(l, r) = (step(l, r)~_):_
    with {
        step(xL, xR, prev_g) = next_g
            with {
                fb_g = 0.15+0.85*prev_g;
                scL = fi.highpass(2, 110.0, xL*fb_g);
                scR = fi.highpass(2, 110.0, xR*fb_g);
                pk = max(abs(scL), abs(scR));
                det_db = ba.linear2db(max(pk, 1e-6))+120.0;
                e_fast = env_ar(att_fast_a, rel_fast_a, det_db);
                e_slow = env_ar(att_slow_a, rel_slow_a, det_db);
                env_db = max(e_fast, e_slow)-120.0;
                gr_db = soft_knee_gr(env_db-thresh_db);
                raw_g = exp(-gr_db*0.11512925);
                next_g = si.smooth(gain_sm_p, raw_g);
            };
    };

// ---- 3. 900 Hz Seesaw Tilt EQ & Soft OP275 Headroom Ceiling ----
tilt_eq(x) = x:fi.lowshelf(1, -tilt_db, 900.0):fi.highshelf(1, tilt_db, 900.0);

// Transparent below 0.75, gentle safety clip before 1.0 DAC rail
op_ceil(x) = ba.if(ax<=0.75, x, sgn*(0.75+0.22*zm_soft_clip((ax-0.75)*4.0)))
    with {
        ax = abs(x);
        sgn = ba.if(x>=0.0, 1.0, -1.0);
    };

process(xL, xR) = (dryL*(1.0-mix_knob)+wetL*mix_knob), (dryR*(1.0-mix_knob)+wetR*mix_knob)
    with {
        g = opto_gain(xL, xR)*auto_mk;
        dryL = xL*level_knob;
        dryR = xR*level_knob;
        wetL = (xL*g:tilt_eq:op_ceil)*level_knob;
        wetR = (xR*g:tilt_eq:op_ceil)*level_knob;
    };
