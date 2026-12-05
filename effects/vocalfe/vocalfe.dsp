// effects/vocalfe/vocalfe.dsp
//
// All-in-One Vocal Front-End implemented in FAUST (calibrated for male vocals).
//
// Signal Chain (Strictly in Order):
//   1. 2-Pole Butterworth HPF (60..160 Hz, default 80 Hz, Q = 1/sqrt(2) = 0.7071):
//      Removes stage rumble and plosive thumps while preserving male chest
//      fundamentals (G2 98 Hz / A2 110 Hz) via `fi.svf.hp(hpf_hz, 0.70710678)`.
//   2. Sidechain-Filtered Smart Vocal Gate:
//      - Detector sidechain only: 1-pole HPF (140 Hz) + 1-pole LPF (3.5 kHz)
//        so male chest voice reliably opens the gate while sub-bass/kick bleed
//        and cymbals do not falsely trigger it.
//      - Envelope follower: `an.amp_follower_ud(0.002, 0.045)` (2 ms fast attack
//        so consonants are never chopped, 45 ms release so low male fundamentals
//        never chatter).
//      - Hysteresis + Hold State Machine (`gate_hold_step ~ _`):
//        `thresh_close` set 5 dB below `thresh_open` (* 0.5623413), plus a
//        100 ms hold countdown (4410 samples @ 44.1 kHz) before closing.
//      - Gain smoother (`gate_gain_step ~ _`): fast open (~1.5 ms), slower close
//        (~100 ms), with a configurable floor clamp (`Floor` -40..0 dB, default
//        -18 dB) to tame live feedback without dead dropouts.
//   3. 2nd-Order Linkwitz-Riley (LR2) Relative Split-Band De-Esser (5.2 kHz Split):
//      - Targets male sibilance (5..8 kHz) while keeping 2..4 kHz presence flat.
//      - `an.amp_follower_ud(0.0008, 0.030)` (0.8 ms attack, 30 ms release).
//      - Relative detection compares HF envelope against broadband envelope;
//        max cut capped at -10 dB (`g >= 0.3162278`) to prevent lisping.
//   4. Output Soft Clipper / Peak Catcher:
//      - Padé [3/2] rational `ma.tanh` soft clipper with `Drive` (0..12 dB,
//        unity-calibrated at 0 dB) + stock Zoom `Level` output.

declare name "Vocal FE";
declare zd2_filename "XXVOCLFE";
declare zd2_id "01001180";
declare version "1.00";
declare zd2_display "VOCAL FE";
declare zd2_badge "VF";
declare description "All-in-One Vocal Front-End (male-vocal calibrated): 2-pole Butterworth HPF, sidechain-filtered smart gate with hold and floor clamp, 5.2 kHz LR2 relative de-esser, and Pade tanh peak catcher.";
declare zd2_dspload "24";

import("stdfaust.lib");

// ---- 6 Knobs (Mapped to Zoom MS-70CDR+ Parameter Pages; <=5 char names) ----
hpf_hz     = hslider("HPF[1][unit:Hz][tooltip:2-pole Butterworth high-pass cutoff (60..160 Hz; 80 Hz preserves male chest warmth).]", 80, 60, 160, 1) : si.smoo;
gate_db    = hslider("Gate[2][unit:dB][tooltip:Smart vocal gate open threshold (-55..-15 dBFS; close is 5 dB lower + 100 ms hold).]", -40, -55, -15, 1) : si.smoo;
floor_db   = hslider("Floor[3][unit:dB][tooltip:Gate closed floor clamp (-40..0 dB; default -18 dB tames feedback without dead dropouts).]", -18, -40, 0, 1) : si.smoo;
deess_knob = hslider("DeEss[4][tooltip:5.2 kHz relative split-band de-esser sensitivity (0..100; capped at -10 dB max cut).]", 50, 0, 100, 1) * 0.01 : si.smoo;
drive_db   = hslider("Drive[5][unit:dB][tooltip:Pre-clipper vocal drive / peak catcher saturation (0..12 dB; 0 dB is unity).]", 2, 0, 12, 0.5) : si.smoo;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Output level (80 is unity gain).]", 80, 0, 100, 1) : si.smoo;

// ---- Block-Rate Precomputed Thresholds & Gains ----
thresh_open  = ba.db2linear(gate_db);
thresh_close = thresh_open * 0.5623413;
gate_floor   = ba.db2linear(floor_db);

// DeEss knob (0..1): true-zero quadratic strength curve (0 = off, 50 = ~-4 dB on harsh 'S',
// 100 = tight ~-8..-10 dB) + relative HF/Full ratio from 0.32 down to 0.12
deess_ratio    = 0.32 - 0.20 * deess_knob;
deess_strength = 4.20 * deess_knob * deess_knob;

// Output soft-clipper drive & unity-calibrated ceiling compensation
clip_drive = ba.db2linear(drive_db);
clip_ceil  = 1.0 / (1.0 + 0.45 * (clip_drive - 1.0));

// ============================================================================
// STAGE 1: 2-Pole Butterworth HPF (60..160 Hz, Q = 1/sqrt(2) = 0.70710678)
// ============================================================================
stage1_hpf(x) = fi.svf.hp(hpf_hz, 0.70710678, x);

// ============================================================================
// STAGE 2: Sidechain-Filtered Smart Vocal Gate (140 Hz..3.5 kHz SC, Hold + Hysteresis)
// ============================================================================
gate_hold_step(env, cnt) =
    ba.if(cnt > 0.0,
          ba.if(env >= thresh_close, 4410.0, max(0.0, cnt - 1.0)),
          ba.if(env >= thresh_open,  4410.0, 0.0));
gate_hold_timer(env) = (gate_hold_step(env) ~ _);

// Asymmetric gain smoother: ~1.5 ms open (k=0.015), ~100 ms close (k=0.000227)
gate_gain_step(g_tgt, g_prev) =
    g_prev + ba.if(g_tgt > g_prev, 0.015, 0.000227) * (g_tgt - g_prev);
gate_smoother(g_tgt) = (gate_gain_step(g_tgt) ~ _);

stage2_gate(x) = x * g_smooth
    with {
        sc_bp    = fi.lowpass(1, 3500.0, fi.highpass(1, 140.0, x));
        sc_env   = an.amp_follower_ud(0.002, 0.045, sc_bp);
        hold_cnt = gate_hold_timer(sc_env);
        g_target = ba.if(hold_cnt > 0.0, 1.0, gate_floor);
        g_smooth = gate_smoother(g_target);
    };

// ============================================================================
// STAGE 3: 2nd-Order Linkwitz-Riley (LR2) Split-Band De-Esser (5.2 kHz Split)
// ============================================================================
// Exact exponential 1-pole `p = exp(-2*pi*5200/44100) = 0.476705` cascaded
// into LR2 (`x_lp2 - ds_g * x_hp2`): 0 dB flat all-pass when `ds_g = 1.0`,
// true 12 dB/oct 5..10+ kHz sibilance attenuation while keeping 2..4 kHz open.
stage3_deesser(x) = x_lp2 - ds_g * x_hp2
    with {
        x_lp1    = si.smooth(0.476705, x);
        x_lp2    = si.smooth(0.476705, x_lp1);
        x_hp1    = x - x_lp1;
        x_hp2    = x_hp1 - si.smooth(0.476705, x_hp1);
        sc_sib   = x_hp2;
        env_hi   = an.amp_follower_ud(0.0008, 0.030, sc_sib);
        env_full = an.amp_follower_ud(0.0008, 0.030, x);
        rel_thr  = deess_ratio * env_full;
        excess   = max(0.0, env_hi - rel_thr) / (rel_thr + 0.0001);
        raw_g    = 1.0 / (1.0 + deess_strength * excess);
        ds_g     = ba.if((deess_knob > 0.005) & (env_hi > 0.0005623), max(0.3162278, raw_g), 1.0);
    };

// ============================================================================
// STAGE 4: Output Soft Clipper / Peak Catcher (Padé [3/2] Rational tanh)
// ============================================================================
stage4_clipper(x) = ma.tanh(x * clip_drive) * clip_ceil * level_knob;

// ---- Mono-In / Mono-Out Master Chain ----
vocal_chain(x) = stage4_clipper(stage3_deesser(stage2_gate(stage1_hpf(x))));
process(xL, xR) = vocal_chain(xL);
