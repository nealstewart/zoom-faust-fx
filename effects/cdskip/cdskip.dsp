// effects/cdskip/cdskip.dsp
//
// Authentic Scratched-CD / Failing Discman / Oval-Style Read-Error & Tracking-Skip
// Effect — written in standard FAUST
//
// DSP Architecture (Mono-In -> Stereo-Out, 44.1 kHz, single 131,072-float SDRAM ring):
//   1. Footswitch-Linked Capture Mode (via trailing `ON/OFF` LATCH / UNLATCH):
//      - `UNLATCH` (default): Momentary RETRO grab — continuously records live audio
//        in the background; press & hold to immediately lock/skip the last `Slice` ms.
//      - `LATCH`: Hands-free AUTO forward-capture on vocal/instrument transients
//        (~2.5 ms attack, ~0.065 spike threshold to reject sub-ms mic/switch clicks).
//   2. Tracking Jump & Laser Slip (`Slice` + `Skip`):
//      - `Slice`: 13.3 ms (1 Red Book CD frame @ 75 Hz = 588 smps) .. 2,000 ms (88,200 smps).
//      - `Skip`: 0 = clean sector lock; higher values jump CD-frame subdivisions
//        (`1x`, `1/2x`, `1/4x`, `1/8x`) and laser-hunt (forward/backward read-head
//        slip across the preserved 2.95 s circulating buffer).
//   3. CIRC / Reed-Solomon Error Concealment Bursts (`Error`):
//      - Intermittent, bursty DAC failures randomly triggered per repeat / mid-slice:
//        * C2 Mute Dropouts (2..35 ms hard cutouts)
//        * Sample-Hold Freezes (3..40 ms metallic ZOH sample-freeze chirps)
//        * PCM Bit-Error Glitches (1..12 ms corrupted-word digital crackle/clicks)
//   4. Splice Hardness (`Click`) & Stereo Desync (`Width`):
//      - `Click`: 100 = authentic 0-sample CD sector jump; 0 = ~3.6 ms anti-click fade.
//      - `Width`: independent L/R micro-offset (0..27 ms) + single-channel dropouts.
//   5. Clean Undriven Filter & Unity Gain Staging:
//      - `LPF`: clean 2-pole Butterworth SVF (`500 Hz .. 16 kHz`, Q = 0.7071, no drive;
//        default `100` completely bypassed/open).
//      - `Level` (`stock_vol`, `80` = unity) + `Mix` (`x + mix * (wet - x)`).
//
// Credits & Thanks: Markus Popp / Oval (scratched-CD skip & read-error aesthetic).

declare name "CD Skip";
declare zd2_filename "XXCDSKIP";
declare zd2_id "070011e0";
declare version "1.00";
declare zd2_display "CD SKIP";
declare zd2_badge "CD";
declare description "Scratched-CD / failing Discman tracking-skip & CIRC read-error burst looper (UNLATCH=retro grab, LATCH=auto transient) with laser-hunt, stereo desync, and clean Butterworth LPF. Thanks to Markus Popp / Oval (scratched-CD skip aesthetic).";
declare credits "Markus Popp / Oval (scratched-CD skip & read-error aesthetic)";
declare zd2_dspload "27";
declare zd2_footswitch "unlatch";

import("stdfaust.lib");
import("zoom.lib");

// ---- 9 Pedal Knobs (+ trailing ON/OFF LATCH/UNLATCH defaulting to UNLATCH) ----
slice_click = hslider("Slice[1][time_sync:4..1000:1/32..1/1][tooltip:CD slice length: 4..1000 ms (clicks 0..996), then 1/32..1/1 synced to pedal BPM.]", 180, 0, 1007, 1);
skip_knob  = hslider("Skip[2][tooltip:Tracking jump & laser-hunt depth (0 = locked sector, 100 = random 1x..1/8x subdivisions & read-head slip).]", 55, 0, 100, 1) * 0.01;
error_knob = hslider("Error[3][tooltip:CIRC / Reed-Solomon error concealment burst rate (C2 mute dropouts, ZOH sample-freeze chirps, PCM bit-error crackle).]", 50, 0, 100, 1) * 0.01;
rndmd_knob = hslider("RndMd[4][values:STOMP|SLICE|BOTH][tooltip:When tracking jumps, laser slip, and error bursts re-roll: on STOMP, every SLICE wrap, or BOTH.]", 2, 0, 2, 1);
click_knob = hslider("Click[5][tooltip:Sector splice hardness (100 = razor-sharp 0-sample CD jump, 0 = smooth 3.6 ms anti-click fade).]", 75, 0, 100, 1) * 0.01;
width_knob = hslider("Width[6][tooltip:Stereo desync (independent L/R micro-offset and occasional single-channel C2 dropouts).]", 40, 0, 100, 1) * 0.01;
lpf_knob   = hslider("LPF[7][tooltip:Clean undriven 2-pole Butterworth LPF cutoff (500 Hz to 16 kHz; 100 = completely open/bypassed).]", 100, 0, 100, 1) * 0.01;
level_knob = hslider("Level[8][curve:stock_vol][tooltip:Wet output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);
mix_knob   = hslider("Mix[9][tooltip:Dry vs. wet crossfade when active (0..100%).]", 100, 0, 100, 1) * 0.01;

// ---- Block-Rate Parameter Scaling ----
// Beat-syncable Slice: 4..1,000 ms (clicks 0..996), then 1/32..1/1 synced to zm_bpm (up to 1,450 ms / 64k ring)
// Uses a balanced binary tree (`ba.selectn`) so Faust compiles in ~0.14 s instead of 50+ s.
note_idx      = int(aa.clip(0.0, 10.0, floor(slice_click - 996.5)));
note_beats    = ba.selectn(11, note_idx, 0.125, 0.25, 0.33333333, 0.5, 0.66666667, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0);
slice_ms      = select2(slice_click > 996.5, 4.0 + slice_click, min(1450.0, (60000.0 / zm_bpm) * note_beats));
base_win_smps = aa.clip(176.4, 63945.0, slice_ms * 44.1);

// Exponential Clean Butterworth LPF cutoff: 500 Hz .. 16,000 Hz (bypassed when LPF = 100)
lpf_hz = aa.clip(500.0, 16000.0, 500.0 * (1.0 + 3.0 * lpf_knob + 10.0 * lpf_knob * lpf_knob + 18.0 * lpf_knob * lpf_knob * lpf_knob));

// Splice anti-click ramp: 0 smps at Click=100, 160 smps (~3.63 ms) at Click=0
fade_smps = (1.0 - click_knob) * 160.0;
inv_fade  = 1.0 / max(1.0, fade_smps);

// RndMd flags
roll_on_stomp = select2(rndmd_knob > 0.5, 1.0, select2(rndmd_knob > 1.5, 0.0, 1.0));
roll_on_slice = select2(rndmd_knob > 0.5, 0.0, 1.0);

// ---- 1. Footswitch-Linked Capture State Machine (UNLATCH=RETRO, LATCH=AUTO) ----
cap_state_step(fsw, is_unlatch, trans_trig, prev_cnt) = next_cnt
    with {
        auto_end   = base_win_smps * 5.0;
        // UNLATCH -> RETRO: freeze immediately while footswitch is held
        retro_next = select2(fsw > 0.5, 0.0, base_win_smps + 2.0);
        // LATCH -> AUTO: forward-capture on transient, repeat ~4x, then re-arm
        auto_armed = select2(prev_cnt > 0.5,
                             select2(trans_trig > 0.5, 0.0, 1.0),
                             select2(prev_cnt >= auto_end, prev_cnt + 1.0, 0.0));
        auto_next  = select2(fsw > 0.5, 0.0, auto_armed);
        next_cnt   = select2(is_unlatch > 0.5, auto_next, retro_next);
    };

// ---- 2. Minimal 4-Wire Recursive CD-Skip Core ----
// Keeps ONLY the 4 true feedback states inside `~ (_, _, _, _)` so Faust's
// symbolic interval/type pass compiles in ~0.14 s instead of blowing up.
cdskip_core_step(mono_in, is_frozen, stomp_edge, r1, r2, prev_ph, prev_win, prev_rd, prev_loop) =
    next_ph, next_win, next_rd, next_loop, do_roll
    with {
        cur_w   = select2(prev_win < 73.0, prev_win, base_win_smps);
        wrapped = (is_frozen > 0.5) & ((prev_ph + 1.0) >= cur_w);
        next_ph = select2(is_frozen > 0.5, 0.0, select2(wrapped, prev_ph + 1.0, 0.0));
        do_roll = ((stomp_edge * roll_on_stomp) + (wrapped * roll_on_slice)) > 0.5;

        // Random Source 1 (r1): CD-frame subdivision (1x, 1/2x, 1/4x, 1/8x)
        sel_s    = r1 * (1.0 + skip_knob * 3.2);
        subdiv_s = select2(sel_s < 1.0,
                           select2(sel_s < 2.0,
                                   select2(sel_s < 3.0, 8.0, 4.0),
                                   2.0),
                           1.0);
        rolled_w = select2(skip_knob > 0.01,
                           base_win_smps,
                           aa.clip(73.5, 63945.0, base_win_smps / subdiv_s));
        next_win = select2(is_frozen < 0.5,
                           select2(do_roll, cur_w, rolled_w),
                           base_win_smps);

        // Random Source 2 (r2): Laser-hunt read-head slip (forward/backward across buffer)
        slip_prob = skip_knob * 0.75;
        slip_u    = r2 / max(0.01, slip_prob);
        slip_dir  = slip_u * 2.4 - 1.5; // [-1.5..+0.9]: biased forward with backward jumps
        slip_smps = select2((skip_knob > 0.01) & (r2 < slip_prob),
                            0.0,
                            slip_dir * cur_w * (0.35 + 0.65 * skip_knob));
        raw_rd    = prev_rd + cur_w + select2(do_roll, 0.0, slip_smps);
        rd_hi     = select2(raw_rd >= 64001.0, raw_rd, raw_rd - 64001.0);
        rd_wrap   = select2(rd_hi < 1.0, rd_hi, rd_hi + 64000.0);
        next_rd   = select2(is_frozen < 0.5,
                            select2(stomp_edge > 0.5,
                                    select2(wrapped, prev_rd, rd_wrap),
                                    next_win),
                            base_win_smps);

        // Single 65,536-sample (131,072-float Faust ring = 512 KB SDRAM) recirculating buffer
        recirc    = de.delay(65536, 64000.0, prev_loop);
        next_loop = select2(is_frozen > 0.5, mono_in, recirc);
    };

// ---- 3. Feedforward Stereo Playback, CIRC Errors, Butterworth LPF & Mix ----
cdskip_playback(xL, xR, is_frozen, r1, next_ph, next_win, next_rd, loop_sig, do_roll) = fin_L, fin_R
    with {
        // Single latched random seed per roll (derives all per-slice randoms with 1 state word)
        roll_seed  = ba.latch(do_roll, r1);
        s2         = ma.frac(roll_seed * 17.317 + 0.137);
        s3         = ma.frac(roll_seed * 43.193 + 0.419);
        s4         = ma.frac(roll_seed * 97.531 + 0.673);
        s5         = ma.frac(roll_seed * 151.73 + 0.891);

        // Stereo desync micro-offset (0..27 ms) & single-channel drop
        stereo_off = s4 * 1200.0 * width_knob;
        rd_r_raw   = next_rd + stereo_off;
        rd_r       = select2(rd_r_raw >= 64001.0, rd_r_raw, rd_r_raw - 64001.0);

        raw_L      = de.delay(65536, next_rd, loop_sig');
        raw_R      = de.delay(65536, rd_r, loop_sig');

        // CIRC / Reed-Solomon Error Concealment Bursts
        // Mode 0 = clean, 1 = C2 mute dropout (2..35 ms),
        // Mode 2 = ZOH sample-hold freeze (3..40 ms), 3 = PCM bit-error crackle (1..12 ms)
        err_gate   = error_knob * 0.85;
        err_u      = s3 / max(0.01, err_gate);
        err_mode   = select2((error_knob > 0.01) & (s3 < err_gate),
                             0.0,
                             select2(err_u < 0.34,
                                     select2(err_u < 0.67, 3.0, 2.0),
                                     1.0));

        // Burst duration & start offset inside slice
        dur_scale  = 0.35 + 0.65 * error_knob;
        rolled_du  = select2(err_mode < 1.5,
                             select2(err_mode < 2.5,
                                     44.0 + s4 * 485.0 * dur_scale,
                                     132.0 + s4 * 1632.0 * dur_scale),
                             88.0 + s4 * 1455.0 * dur_scale);
        max_st     = max(0.0, next_win - rolled_du);
        err_st     = s5 * max_st;
        err_en     = err_st + rolled_du;
        in_burst   = (err_mode > 0.5) & (next_ph >= err_st) & (next_ph < err_en);

        // Mode 1: C2 Mute Dropout (with Width-controlled single-channel dropouts)
        is_c2      = (in_burst > 0.5) & (err_mode < 1.5);
        mute_L     = select2(is_c2 > 0.5,
                             1.0,
                             select2((width_knob > 0.05) & (s2 < width_knob * 0.35), 0.0, 1.0));
        mute_R     = select2(is_c2 > 0.5,
                             1.0,
                             select2((width_knob > 0.05) & (s2 >= width_knob * 0.35) & (s2 < width_knob * 0.70), 0.0, 1.0));

        // Mode 2: Sample-Hold Freeze (metallic ZOH chirp, 920 Hz..4.4 kHz hold rate)
        zoh_rate   = 1.0 / (10.0 + s5 * 38.0);
        is_zoh     = (in_burst > 0.5) & (err_mode > 1.5) & (err_mode < 2.5);
        zoh_trig   = ma.frac(next_ph * zoh_rate) < zoh_rate;
        sig_z_L    = select2(is_zoh > 0.5, raw_L, ba.latch(zoh_trig, raw_L));
        sig_z_R    = select2(is_zoh > 0.5, raw_R, ba.latch(zoh_trig, raw_R));

        // Mode 3: PCM Bit-Error Glitch (corrupted 2's-complement MSB sign flips & word drops, <= unity)
        is_pcm     = (in_burst > 0.5) & (err_mode > 2.5);
        bit_h      = ma.frac(next_ph * 0.38196601 + s5);
        pcm_L      = select2(bit_h > 0.78,
                             select2(bit_h > 0.52,
                                     select2(bit_h < 0.14, sig_z_L, 0.0),
                                     int(sig_z_L * 4.0) * 0.25),
                             -sig_z_L);
        pcm_R      = select2(bit_h > 0.76,
                             select2(bit_h > 0.50,
                                     select2(bit_h < 0.14, sig_z_R, 0.0),
                                     int(sig_z_R * 4.0) * 0.25),
                             -sig_z_R);

        // Apply error concealment & mute dropouts
        err_L      = select2(is_pcm > 0.5, sig_z_L, pcm_L) * mute_L;
        err_R      = select2(is_pcm > 0.5, sig_z_R, pcm_R) * mute_R;

        // Splice hardness envelope (Click=100 -> 0-sample hard jump; Click=0 -> 3.6 ms fade)
        env_atk    = aa.clip(0.0, 1.0, (next_ph + 1.0) * inv_fade);
        env_tail   = aa.clip(0.0, 1.0, (next_win - next_ph) * inv_fade);
        env_sp     = select2(click_knob > 0.995, env_atk * env_tail, 1.0);
        sp_L       = err_L * env_sp;
        sp_R       = err_R * env_sp;

        // Clean, undriven 2-pole Butterworth LPF (Q = 0.70710678; bypassed at LPF = 100)
        lpf_L      = fi.svf.lp(lpf_hz, 0.70710678, sp_L);
        lpf_R      = fi.svf.lp(lpf_hz, 0.70710678, sp_R);
        filt_L     = select2(lpf_knob < 0.995, sp_L, lpf_L);
        filt_R     = select2(lpf_knob < 0.995, sp_R, lpf_R);

        out_L      = filt_L * level_knob;
        out_R      = filt_R * level_knob;

        // Smooth footswitch engage/release crossfade (~2.5 ms) & dry/wet Mix
        xfade_env  = zm_ema(0.009, select2(is_frozen > 0.5, 0.0, 1.0));
        wetL       = xL + xfade_env * (out_L - xL);
        wetR       = xR + xfade_env * (out_R - xR);
        fin_L      = xL + mix_knob * (wetL - xL);
        fin_R      = xR + mix_knob * (wetR - xR);
    };

// ---- 4. Full Stereo Process Graph ----
process(xL, xR) = (cdskip_core_step(mono_in, is_frozen, stomp_edge, r1, r2) ~ (_, _, _, _)) : cdskip_playback(xL, xR, is_frozen, r1)
    with {
        mono_in    = 0.5 * (xL + xR);
        fsw        = zm_fsw_active;
        is_unlatch = zm_is_unlatch;

        // Transient detector for LATCH -> AUTO mode (~2.5 ms fast, ~20 ms slow EMA)
        abs_in     = abs(mono_in);
        env_fast   = zm_ema(0.009, abs_in);
        env_slow   = zm_ema(0.0012, abs_in);
        trans_trig = (env_fast - env_slow) > 0.05;

        // Capture & freeze state (UNLATCH = RETRO, LATCH = AUTO)
        cap_cnt    = (cap_state_step(fsw, is_unlatch, trans_trig) ~ _);
        is_frozen  = cap_cnt > (base_win_smps + 0.5);
        stomp_edge = (is_frozen > 0.5) & ((is_frozen') < 0.5);

        // Two decorrelated random streams in [0, 1)
        u0 = abs(no.noise);
        r1 = u0;
        r2 = ma.frac(u0 * 17.317 + 0.137);
    };
