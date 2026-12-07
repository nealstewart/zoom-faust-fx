// effects/vocalfe/vocalfe.dsp
//
// True-Stereo All-in-One Vocal Front-End implemented in FAUST (calibrated for male vocals).
//
// Signal Chain (True Stereo L/R with Stereo-Linked Gate & De-Esser Sidechains):
//   1. Dual 2-Pole Butterworth HPF (60..160 Hz, default 80 Hz, Q = 0.7071).
//   2. Stereo-Linked Smart Vocal Gate (140 Hz..3.5 kHz sidechain, 2 ms att / 45 ms rel,
//      5 dB hysteresis, 100 ms hold, Floor clamp) so stereo imaging never shifts.
//   3. Stereo-Linked 5.2 kHz LR2 Relative Split-Band De-Esser (0.8 ms att / 30 ms rel,
//      capped at -10 dB).
//   4. Dual Output Soft Clipper / Peak Catcher (Padé tanh, unity at Drive = 0 dB).

declare name "Vocal FE";
declare zd2_filename "XXVOCLFE";
declare zd2_id "01001180";
declare version "1.00";
declare zd2_display "VOCAL FE";
declare zd2_badge "VF";
declare description "True-stereo All-in-One Vocal Front-End (male-vocal calibrated): dual 2-pole Butterworth HPF, stereo-linked smart gate with hold and floor clamp, 5.2 kHz LR2 relative de-esser, and Pade tanh peak catcher.";
declare zd2_dspload "42";

import("stdfaust.lib");

// ---- 6 Knobs ----
hpf_hz     = hslider("HPF[1][unit:Hz][tooltip:2-pole Butterworth high-pass cutoff (60..160 Hz; 80 Hz preserves male chest warmth).]", 80, 60, 160, 1) : si.smoo;
gate_db    = hslider("Gate[2][unit:dB][tooltip:Smart vocal gate open threshold (-55..-15 dBFS; close is 5 dB lower + 100 ms hold).]", -40, -55, -15, 1) : si.smoo;
floor_db   = hslider("Floor[3][unit:dB][tooltip:Gate closed floor clamp (-40..0 dB; default -18 dB tames feedback without dead dropouts).]", -18, -40, 0, 1) : si.smoo;
deess_knob = hslider("DeEss[4][tooltip:5.2 kHz relative split-band de-esser sensitivity (0..100; capped at -10 dB max cut).]", 50, 0, 100, 1) * 0.01 : si.smoo;
drive_db   = hslider("Drive[5][unit:dB][tooltip:Pre-clipper vocal drive / peak catcher saturation (0..12 dB; 0 dB is unity).]", 2, 0, 12, 0.5) : si.smoo;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Output level (80 is unity gain).]", 80, 0, 100, 1) : si.smoo;

// ---- Block-Rate Precomputed Thresholds & Gains ----
thresh_open    = ba.db2linear(gate_db);
thresh_close   = thresh_open * 0.5623413;
gate_floor     = ba.db2linear(floor_db);
deess_ratio    = 0.32 - 0.20 * deess_knob;
deess_strength = 4.20 * deess_knob * deess_knob;
clip_drive     = ba.db2linear(drive_db);
clip_ceil      = 1.0 / (1.0 + 0.45 * (clip_drive - 1.0));

// ---- Stage 1: 2-Pole Butterworth HPF ----
stage1_hpf(x) = fi.svf.hp(hpf_hz, 0.70710678, x);

// ---- Stage 2: Stereo-Linked Smart Vocal Gate ----
gate_hold_step(env, cnt) =
    ba.if(cnt > 0.0,
          ba.if(env >= thresh_close, 4410.0, max(0.0, cnt - 1.0)),
          ba.if(env >= thresh_open,  4410.0, 0.0));
gate_hold_timer(env) = (gate_hold_step(env) ~ _);

gate_gain_step(g_tgt, g_prev) =
    g_prev + ba.if(g_tgt > g_prev, 0.015, 0.000227) * (g_tgt - g_prev);
gate_smoother(g_tgt) = (gate_gain_step(g_tgt) ~ _);

stereo_gate(xL, xR) = (xL * g_smooth), (xR * g_smooth)
    with {
        scL      = fi.lowpass(1, 3500.0, fi.highpass(1, 140.0, xL));
        scR      = fi.lowpass(1, 3500.0, fi.highpass(1, 140.0, xR));
        sc_env   = an.amp_follower_ud(0.002, 0.045, max(abs(scL), abs(scR)));
        hold_cnt = gate_hold_timer(sc_env);
        g_target = ba.if(hold_cnt > 0.0, 1.0, gate_floor);
        g_smooth = gate_smoother(g_target);
    };

// ---- Stage 3: Stereo-Linked 5.2 kHz LR2 Split-Band De-Esser ----
stereo_deesser(xL, xR) = (lp2L - ds_g * hp2L), (lp2R - ds_g * hp2R)
    with {
        lp1L     = si.smooth(0.476705, xL);
        lp2L     = si.smooth(0.476705, lp1L);
        hp1L     = xL - lp1L;
        hp2L     = hp1L - si.smooth(0.476705, hp1L);

        lp1R     = si.smooth(0.476705, xR);
        lp2R     = si.smooth(0.476705, lp1R);
        hp1R     = xR - lp1R;
        hp2R     = hp1R - si.smooth(0.476705, hp1R);

        env_hi   = an.amp_follower_ud(0.0008, 0.030, max(abs(hp2L), abs(hp2R)));
        env_full = an.amp_follower_ud(0.0008, 0.030, max(abs(xL), abs(xR)));
        rel_thr  = deess_ratio * env_full;
        excess   = max(0.0, env_hi - rel_thr) / (rel_thr + 0.0001);
        raw_g    = 1.0 / (1.0 + deess_strength * excess);
        ds_g     = ba.if((deess_knob > 0.005) & (env_hi > 0.0005623), max(0.3162278, raw_g), 1.0);
    };

// ---- Stage 4: Output Soft Clipper / Peak Catcher ----
stage4_clipper(x) = ma.tanh(x * clip_drive) * clip_ceil * level_knob;

// ---- True-Stereo Master Chain ----
process(xL, xR) = (stage1_hpf(xL), stage1_hpf(xR))
    : stereo_gate
    : stereo_deesser
    : (stage4_clipper, stage4_clipper);
