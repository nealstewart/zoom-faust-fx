// effects/wtdelay/wtdelay.dsp
//
// Live Wavetable-Capture Delay ("WT DELAY") — written in standard FAUST
//
// DSP Architecture (Two Parallel Delays: Amplitude Delay + Wavetable Delay):
//   1. Delay A — Stereo Amplitude / Dynamics Delay (256 KB SDRAM):
//      - Tracks the true input amplitude envelope (fast ~1.5 ms attack, smooth
//        ~25 ms release) and feeds it into a stereo feedback delay line
//        (`2 x de.delay(32768)`, 40..700 ms or BPM-synced 1/16..1/4.) with
//        selectable normal stereo (`Ping = OFF`) or true L->R->L ping-pong
//        (`Ping = ON`).
//      - Preserves natural playing dynamics (plucks, swells, soft notes) and
//        decays cleanly to zero with zero gates, compressors, or onset hacks.
//   2. Delay B — Raw Material / Wavetable Capture Delay (64 KB SDRAM):
//      - Gated 64-frame circular FIFO (`rwtable`, 64 x 256 samples) captures
//        auto-leveled single-cycle slices of incoming audio as raw wavetable
//        material, holding recent timbres while Delay A's echoes ring out.
//      - Dual stereo ZOH wavetable readers play back captured frames at `Pitch`
//        (-24..+24 st, subtle stereo micro-detune) while sequencing through
//        frame history in sync with `Time` (`Mode` + `Depth`), latching frame
//        switches strictly on phasor zero-crossings for click-free morphing.
//   3. Vocoder-Style Wet Output:
//      - Wet = `Wavetable(B) * Envelope(A)` -> `Tone` LPF -> soft clip ->
//        constant-dry Dry/Wet `Mix` -> stock `Level`.
//
// Credits & Thanks: Wolfgang Palm (PPG wavetable synthesis).

declare name "WT Delay";
declare zd2_filename "XXWTDLY";
declare zd2_id "08001270";
declare version "1.00";
declare zd2_display "WT DELAY";
declare zd2_badge "WT";
declare description "Two-parallel-delay wavetable echo: amplitude feedback delay modulating a live-captured 64-frame ZOH wavetable sequencer. Thanks to Wolfgang Palm (PPG wavetable synthesis).";
declare credits "Wolfgang Palm (PPG wavetable synthesis)";
declare zd2_dspload "28";

import("stdfaust.lib");
import("zoom.lib");

// ---- 10 Pedal Knobs (Normal Delay Layout + Wavetable Sequencer) ----
time_click = hslider("Time[1][time_sync:40..700][tooltip:Delay time: 40..700 ms (clicks 0..660), then 1/16..1/4. synced to pedal BPM (665 = 1/8.).]", 665, 0, 667, 1);
fdbk_knob  = hslider("Fdbk[2][tooltip:Amplitude delay feedback / repeats (0 = single echo, 95 = long fading wavetable trails).]", 50, 0, 95, 1) * 0.01;
pitch_st   = hslider("Pitch[3][unit:st][tooltip:Wavetable playback pitch in semitones (-24 to +24 st; 0 = native 1x speed).]", 0, -24, 24, 0.5);
depth_knob = hslider("Depth[4][tooltip:Wavetable frame-scan depth across captured raw material (0 = newest frame, 100 = wide history scan).]", 35, 0, 100, 1) * 0.01;
mode_sel   = hslider("Mode[5][values:SAW|STEP|TRI|RND][tooltip:History scan shape synced to Time (SAW = backward sweep, STEP = 4-step rhythmic, TRI = ping-pong, RND = random scatter).]", 0, 0, 3, 1);
rate_knob  = hslider("Rate[6][tooltip:Raw material frame capture rate into Delay B (0 = slow ~370 ms snapshots, 100 = continuous 5.8 ms slices).]", 65, 0, 100, 1) * 0.01;
tone_knob  = hslider("Tone[7][tooltip:Wet wavetable low-pass filter cutoff (warm dark pad to raw ZOH aliasing).]", 65, 0, 100, 1) * 0.01;
ping_sel   = hslider("Ping[8][values:OFF|ON][tooltip:Stereo echo routing (OFF = synced stereo echoes, ON = true L->R->L ping-pong bouncing echoes).]", 0, 0, 1, 1);
mix_knob   = hslider("Mix[9][tooltip:Dry/Wet delay mix (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 50, 0, 100, 1) * 0.01;
level_knob = hslider("Level[10][curve:stock_vol][tooltip:Master stereo output level (80 is unity).]", 80, 0, 100, 1) : zm_ema(0.005);

// ---- Constants (Power-of-Two Sizes for Mask-Only Indexing) ----
FRAME_LEN   = 256;
FRAME_MASK  = 255;
NUM_FRAMES  = 64;
FRAMES_MASK = 63;
TABLE_LEN   = 16384;   // 64 frames * 256 samples = 16,384 floats (64 KB SDRAM)
TABLE_MASK  = 16383;
MAX_HIST    = 62.0;    // 63 committed frames (0..62); 1 staging frame reserved for live writes

// ---- 4-Way Selector ----
sel4(m, v0, v1, v2, v3) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1,
    ba.if(m < 2.5, v2, v3)));

// ---- Block-Rate Parameter Scaling ----
// Capture wait period between frames: 0 samples (back-to-back) up to 16,384 samples (~371 ms)
inv_rate   = 1.0 - rate_knob;
cap_period = inv_rate * inv_rate * 16384.0;

// Playback phase increment in samples/sample (0.25x .. 4.0x)
phase_inc_l = pow(2.0, pitch_st * 0.083333333);
phase_inc_r = phase_inc_l * 1.004;   // subtle stereo micro-detune

// Single-knob Zoom-style Time: 0..660 = 40..700 ms, 661..667 = 1/16..1/4. @ zm_bpm
delay_ms   = zm_time_sync_ms(time_click, 40.0, 700.0, zm_bpm);
delay_smps = int(aa.clip(1764.0, 30870.0, delay_ms * 44.1));

// History scan LFO locked to delay Time
scan_hz  = 1000.0 / max(40.0, delay_ms);
scan_inc = scan_hz * 0.000022675737;

// History scan depth across captured frames (0 .. 32 frames)
depth_frames = depth_knob * 32.0;

// Amplitude delay feedback gain (0.0 = single echo .. 0.90 = long fading trails)
fb_gain = fdbk_knob * 0.95;

// Low-threshold capture gate (-46 dBFS) so silence never overwrites captured frames
gate_thresh = 0.005;

// Wet wavetable 1-pole LPF alpha (0.045 dark ~320 Hz .. 0.88 bright ~14 kHz)
tone_alpha = 0.045 + tone_knob * tone_knob * 0.835;

// Constant-dry Zoom / Strymon dry/wet blend (Mix = 100% -> pure stereo send)
dry_gain = min(1.0, 2.0 * (1.0 - mix_knob)) : si.smoo;
wet_gain = min(1.0, 2.0 * mix_knob) : si.smoo;

// ---- 1. Delay B: Gated 64-Frame Circular FIFO Capture State Machine ----
// Uses 2 state variables (`prev_pos` and `prev_head`):
//   - `prev_pos <= 0.0`: IDLE / waiting (`wait = -prev_pos`)
//   - `prev_pos in [1.0, 256.0]`: CAPTURING sample `wsmp = prev_pos - 1.0`
//   - `prev_head` counts 0..63 on first fill, then wraps inside 64..127 so
//     `avail_hist = min(62, max(0, prev_head - 1))` prevents reading empty frames.
cap_fifo_step(gate_open, prev_pos, prev_head) =
    next_pos, next_head, widx, edge_win, committed_head, avail_hist
    with {
        is_cap    = prev_pos > 0.5;
        wait_cnt  = -prev_pos;
        start_now = (is_cap == 0) & (gate_open > 0.5) & (wait_cnt >= cap_period);
        at_end    = is_cap & (prev_pos >= 256.0);

        cur_wsmp  = ba.if(is_cap, prev_pos - 1.0, 0.0);
        widx      = ((int(prev_head) & FRAMES_MASK) * FRAME_LEN + (int(cur_wsmp) & FRAME_MASK)) & TABLE_MASK;

        // 4-sample edge micro-taper so sample 0 and 255 meet cleanly at 0.0
        edge_win  = min(1.0, cur_wsmp * 0.25) * min(1.0, (255.0 - cur_wsmp) * 0.25);

        // Newest fully committed frame is immediately behind the staging slot
        committed_head = (int(prev_head) + 63) & FRAMES_MASK;
        avail_hist     = min(MAX_HIST, max(0.0, prev_head - 1.0));

        next_pos  = ba.if(is_cap,
                          ba.if(at_end, 0.0, prev_pos + 1.0),
                          ba.if(start_now, 1.0, 0.0 - min(cap_period, wait_cnt + 1.0)));
        head_inc  = prev_head + 1.0;
        next_head = ba.if(at_end,
                          ba.if(head_inc >= 128.0, 64.0, head_inc),
                          prev_head);
    };

// ---- 2. Wavetable Playback Phasor (0 .. 256) with Zero-Crossing Reset ----
wt_phasor(inc) = ph, phase_reset
    with {
        step(prev)  = ba.if(prev + inc >= 256.0, prev + inc - 256.0, prev + inc);
        ph          = step ~ _;
        phase_reset = ph < inc;
    };

// ---- 3. Frame-History Scan Modulator (0.0 .. 1.0) ----
scan_mod(ph, rnd_src) = sel4(mode_sel, saw_m, step_m, tri_m, rnd_m)
    with {
        saw_m     = ph;
        step_m    = float(int(ph * 4.0)) * 0.25;
        tri_m     = 1.0 - abs(2.0 * ph - 1.0);
        step_trig = ph < scan_inc;
        rnd_m     = ba.latch(step_trig, rnd_src);
    };

// ---- 4. Single-Channel ZOH Wavetable Reader (Phase-Reset-Synced Frame Index) ----
wt_voice(widx, wsig, committed_head, avail_hist, inc, mod_norm) =
    rwtable(TABLE_LEN, 0.0, widx, wsig, ridx)
    with {
        ph_pair       = wt_phasor(inc);
        ph            = ph_pair : _, !;
        phase_reset   = ph_pair : !, _;

        // Target historical frame index clamped to actually captured frames
        offset_frames = int(aa.clip(0.0, avail_hist, mod_norm * depth_frames));
        target_frame  = (committed_head + NUM_FRAMES - offset_frames) & FRAMES_MASK;

        // Sync frame-index changes strictly to the phasor's zero-crossing reset
        latched_frame = int(ba.latch(phase_reset, float(target_frame))) & FRAMES_MASK;

        // Zero-Order Hold (integer phase readout) for raw, gritty wavetable aliasing
        zoh_idx       = int(ph) & FRAME_MASK;
        ridx          = (latched_frame * FRAME_LEN + zoh_idx) & TABLE_MASK;
    };

// ---- 5. Full Stereo Process (Two Parallel Delays) ----
process(xL, xR) = (xL * dry_gain + wetL * wet_gain) * level_knob,
                  (xR * dry_gain + wetR * wet_gain) * level_knob
    with {
        // Mono input sum with 1-pole DC blocker (centers single-cycle frames)
        mono_raw = 0.5 * (xL + xR);
        mono_in  = mono_raw - zm_ema(0.0015, mono_raw);

        // ---- Delay A: Amplitude / Dynamics Feedback Delay ----
        // Fast ~1.5 ms attack, smooth ~25 ms release tracks true playing dynamics
        env_step(x, prev) = ba.if(x > prev,
                                  prev + 0.015 * (x - prev),
                                  prev + 0.0009 * (x - prev));
        in_env    = env_step(abs(mono_in)) ~ _;
        gate_open = in_env > gate_thresh;

        // Stereo feedback delay of the amplitude envelope (2 x 128 KB SDRAM)
        // Ping = OFF: centered L/R echoes (instantly collapses any prior ping-pong);
        // Ping = ON : true L -> R -> L bouncing echoes
        is_ping = ping_sel > 0.5;
        env_dly_step(in_e, fbL, fbR) = wL, wR, outL, outR
            with {
                dL   = de.delay(32768, delay_smps, fbL);
                dR   = de.delay(32768, delay_smps, fbR);
                dMid = 0.5 * (dL + dR);
                injL = in_e;
                injR = ba.if(is_ping, 0.0, in_e);
                retL = ba.if(is_ping, dR, dMid);
                retR = ba.if(is_ping, dL, dMid);
                wL   = min(1.5, injL + retL * fb_gain);
                wR   = min(1.5, injR + retR * fb_gain);
                outL = ba.if(is_ping, dL, dMid);
                outR = ba.if(is_ping, dR, dMid);
            };
        env_dly_out  = (env_dly_step(in_env) ~ (_, _)) : !, !, _, _;
        // Gentle ~1 ms smoothing keeps Time-knob sweeps click-free
        env_smooth_l = (env_dly_out : _, !) : zm_ema(0.02);
        env_smooth_r = (env_dly_out : !, _) : zm_ema(0.02);

        // ---- Delay B: Raw Material / Wavetable Capture & Sequencer ----
        fifo_out       = (cap_fifo_step(gate_open) ~ (_, _)) : !, !, _, _, _, _;
        widx           = fifo_out : _, !, !, !;
        edge_win       = fifo_out : !, _, !, !;
        committed_head = fifo_out : !, !, _, !;
        avail_hist     = fifo_out : !, !, !, _;

        // Division-free auto-leveling so Delay B stores a consistent carrier
        // amplitude while Delay A owns 100% of the playback dynamics
        env_u    = min(1.0, in_env * 2.0);
        cap_gain = 1.8 + 6.0 * (1.0 - env_u) * (1.0 - env_u);
        wsig     = zm_soft_clip(mono_in * cap_gain) * edge_win;

        // Wavetable history modulation synced to Time
        // (same frame L/R when Ping = OFF so echoes don't pan; 90 deg offset when Ping = ON)
        scan_step(p) = ba.if(p + scan_inc >= 1.0, p + scan_inc - 1.0, p + scan_inc);
        scan_ph_l    = scan_step ~ _;
        rnd_l        = abs(no.noise);
        mod_l        = scan_mod(scan_ph_l, rnd_l);
        mod_r        = ba.if(is_ping, ma.frac(mod_l + 0.25), mod_l);

        // Dual stereo ZOH wavetable readers
        raw_l = wt_voice(widx, wsig, committed_head, avail_hist, phase_inc_l, mod_l);
        raw_r = wt_voice(widx, wsig, committed_head, avail_hist, phase_inc_r, mod_r);

        // ---- Vocoder-Style Wet Output: Wavetable(B) * Envelope(A) -> Tone ----
        wetL = zm_soft_clip((raw_l * env_smooth_l * 1.10) : zm_ema(tone_alpha));
        wetR = zm_soft_clip((raw_r * env_smooth_r * 1.10) : zm_ema(tone_alpha));
    };
