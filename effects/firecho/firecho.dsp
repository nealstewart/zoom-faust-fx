// effects/snesfir/snesfir.dsp
//
// Super Nintendo (SNES) Sony S-DSP 32 kHz 8-Tap FIR Echo
//
// Hardware Architecture Modeled:
//   1. True 32 kHz Sony S-DSP echo sample rate (fractional phase-accumulator
//      ZOH stepping at 32,000 / 44,100 = 0.72562358).
//   2. Stereo external SDRAM echo ring buffers (up to 480 ms, covering the
//      authentic 16..240 ms SNES EDL range plus extended echo times).
//   3. 8-tap signed 1.7 fixed-point FIR filter (`c_k / 128.0`, oldest-to-newest)
//      inside the echo feedback loop, reading 8 consecutive 32 kHz-spaced taps
//      (`1.378125` samples apart at 44.1 kHz) from the shared SDRAM ring buffer.
//   4. 4 authentic SNES FIR presets:
//        RAW    : [127,   0,   0,   0,   0,   0,   0,   0]
//        CHRONO : [ 12,  33,  43,  43,  19,  -2, -13,  -7]
//        DKC    : [ 88, -65, -37, -16,  -2,   7,  12,  12]
//        CAVE   : [ 16,  16,  16,  32,  32,  16,  16,  16] (stability-normalized)
//   5. Selectable 16-bit fixed-point saturation vs. classic SNES S-DSP signed
//      16-bit integer overflow wraparound (`SatWrap`).
//
// Credits & Thanks: Ken Kutaragi (SNES Sony S-DSP 8-tap FIR echo); Near (byuu) & Shay Green (blargg) (S-DSP echo documentation).

declare name "FIR Echo";
declare zd2_filename "XXFIRECH";
declare zd2_id "08001250";
declare version "1.00";
declare zd2_display "FIR ECHO";
declare zd2_badge "FE";
declare description "32 kHz stereo echo with 8-tap signed 1.7 fixed-point FIR filter (RAW, WARM, METAL, CAVE), beat-sync, and 16-bit sat/wrap. Thanks to Ken Kutaragi (SNES S-DSP FIR echo) and Near (byuu) & Shay Green (blargg) (S-DSP docs).";
declare credits "Ken Kutaragi (SNES Sony S-DSP 8-tap FIR echo); Near (byuu) & Shay Green (blargg) (S-DSP echo documentation)";
declare zd2_dspload "22";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 8 Knobs + Trailing Footswitch Toggle ----
fir_sel     = hslider("FIR[1][values:RAW|WARM|METAL|CAVE][tooltip:SNES S-DSP 8-tap signed 1.7 FIR preset (RAW, WARM, METAL, CAVE).]", 1, 0, 3, 1);
time_click  = hslider("Time[2][time_sync:20..700][tooltip:Echo time: 20..700 ms (clicks 0..680), then 1/16..1/4. synced to pedal BPM.]", 300, 0, 687, 1);
fdbk_knob   = hslider("Fdbk[3][tooltip:S-DSP EFB echo feedback (0..95).]", 62, 0, 95, 1) * 0.01 : si.smoo;
wrap_knob   = hslider("SatWrap[4][tooltip:0 = clean 16-bit saturation, 100 = classic SNES S-DSP signed 16-bit overflow wraparound.]", 30, 0, 100, 1) * 0.01 : si.smoo;
hpf_raw     = hslider("HPF[5][tooltip:Echo feedback low-cut filter (0 = 80 Hz tight floor, 35 = 150 Hz default, 100 = 650 Hz thin dub repeats).]", 35, 0, 100, 1) * 0.01;
attack_knob = hslider("Attack[6][tooltip:BBD-style transient softening on echo repeats (0 = crisp digital attack, 100 = soft compander clamp & smear).]", 0, 0, 100, 1) * 0.01 : si.smoo;
mix_knob    = hslider("Mix[7][tooltip:Dry/Wet echo blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 45, 0, 100, 1) * 0.01;
level_knob  = hslider("Level[8][curve:stock_vol][tooltip:Master output level (80 is unity gain).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. SNES S-DSP 8-Tap Signed 1.7 FIR & Beat-Sync Tables (Hoisted to Block-Rate) ----
// Coefficients are c_k / 128.0 ordered oldest (c0) to newest (c7).
sel4(m, v0, v1, v2, v3) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1,
    ba.if(m < 2.5, v2, v3)));

sel8(m, v0, v1, v2, v3, v4, v5, v6, v7) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1,
    ba.if(m < 2.5, v2,
    ba.if(m < 3.5, v3,
    ba.if(m < 4.5, v4,
    ba.if(m < 5.5, v5,
    ba.if(m < 6.5, v6, v7)))))));

// Single-knob Zoom-style Time: 0..680 = 20..700 ms, 681..687 = 1/16..1/4. @ zm_bpm
time_ms = zm_time_sync_ms(time_click, 20.0, 700.0, zm_bpm);

// Stability normalization keeps peak passband gain <= 0.98 so EFB stays safe up to 95%:
//   RAW: 1.00 | CHRONO: 0.94 | DKC: 0.62 | CAVE: 0.78 (sum=160/128=1.25 -> 0.975)
fir_norm = sel4(fir_sel, 1.00, 0.94, 0.62, 0.78) * 0.0078125;  // * (1 / 128.0)

c0 = sel4(fir_sel, 127.0,  12.0,  88.0, 16.0) * fir_norm;
c1 = sel4(fir_sel,   0.0,  33.0, -65.0, 16.0) * fir_norm;
c2 = sel4(fir_sel,   0.0,  43.0, -37.0, 16.0) * fir_norm;
c3 = sel4(fir_sel,   0.0,  43.0, -16.0, 32.0) * fir_norm;
c4 = sel4(fir_sel,   0.0,  19.0,  -2.0, 32.0) * fir_norm;
c5 = sel4(fir_sel,   0.0,  -2.0,   7.0, 16.0) * fir_norm;
c6 = sel4(fir_sel,   0.0, -13.0,  12.0, 16.0) * fir_norm;
c7 = sel4(fir_sel,   0.0,  -7.0,  12.0, 16.0) * fir_norm;

// ---- 2. Block-Rate S-DSP Parameters ----
// Delay in 44.1 kHz samples (room for 7 extra 32 kHz taps = ~9.65 samples)
d_base   = aa.clip(32.0, 32600.0, zm_ms2samp(time_ms));
// Slight stereo offset (~2.2 ms on right) for authentic SNES stereo echo spread
d_l      = d_base;
d_r      = aa.clip(32.0, 32600.0, d_base + 96.0);
// Spacing of one 32 kHz S-DSP sample in 44.1 kHz frames: 44100 / 32000 = 1.378125
t32      = 1.378125;

// EFB feedback gain (capped safely at 0.94)
efb      = min(0.94, fdbk_knob);
dry_g    = min(1.0, 2.0 * (1.0 - mix_knob)) : si.smoo;
wet_g    = min(1.0, 2.0 * mix_knob) : si.smoo;

// Feedback-loop 1-pole HPF (80 Hz .. 650 Hz; control-rate exp ahead of si.smoo)
hpf_hz   = 80.0 + hpf_raw * hpf_raw * 570.0;
hpf_a    = (1.0 - exp(-6.2831853 * hpf_hz / ma.SR)) : si.smoo;

// Wraparound threshold: at higher SatWrap, lower wrap rail slightly so normal
// pedal signals (~0.25-0.6 peak) can kiss classic S-DSP 16-bit integer wraparound
wrap_thr = max(0.32, 0.98 - wrap_knob * 0.62);
wrap_inv = 1.0 / (2.0 * wrap_thr);

// ---- 3. 32 kHz S-DSP ZOH Clock & 16-Bit Saturation / Wraparound ----
snes_32k_step(x_in, ph, hold) = next_ph, next_hold, next_hold
    with {
        ph_sum    = ph + 0.72562358;  // 32,000 / 44,100 Hz
        tk        = ba.if(ph_sum >= 1.0, 1.0, 0.0);
        next_ph   = ph_sum - tk;
        next_hold = ba.if(tk > 0.5, x_in, hold);
    };

snes_32k_sh(x) = (snes_32k_step(x) ~ (_, _)) : !, !, _;

// Classic S-DSP signed 16-bit wraparound vs. smooth 16-bit saturation (branchless, exact 0 -> 0)
snes_sat_wrap(x) = sat_x * (1.0 - wrap_knob) + wrap_x * wrap_knob
    with {
        sat_x  = zm_sat16(x);
        // Signed two's-complement-style modular wrap into [-wrap_thr, +wrap_thr)
        wrap_x = aa.clip(-1.0, 1.0, x - (2.0 * wrap_thr) * floor((x + wrap_thr) * wrap_inv));
    };

// ---- 4. Per-Channel 8-Tap Signed 1.7 FIR Echo Loop in External SDRAM ----
// Reads ONE integer tap from external SDRAM per channel (2 SDRAM reads/frame instead of 32!)
// and derives all 8 consecutive 32 kHz-spaced taps (t32 = 1.378125 samples) from a local
// 10-sample register shift chain with exact linear interpolation.
snes_echo_step(d_smps, xin, w) = nw, wet_out
    with {
        // Single SDRAM tap + local 10-sample register shift chain (d0..d10)
        d0  = de.delay(32768, d_smps, w);
        d1  = d0';  d2  = d1';  d3  = d2';  d4  = d3';  d5  = d4';
        d6  = d5';  d7  = d6';  d8  = d7';  d9  = d8';  d10 = d9';

        // 8 consecutive 32 kHz-spaced taps (0, 1.378125, 2.75625, 4.134375, 5.5125, 6.890625, 8.26875, 9.646875)
        s7 = d0;
        s6 = d1 + 0.378125 * (d2 - d1);
        s5 = d2 + 0.756250 * (d3 - d2);
        s4 = d4 + 0.134375 * (d5 - d4);
        s3 = d5 + 0.512500 * (d6 - d5);
        s2 = d6 + 0.890625 * (d7 - d6);
        s1 = d8 + 0.268750 * (d9 - d8);
        s0 = d9 + 0.646875 * (d10 - d9);

        // 8-tap S-DSP FIR accumulator + 16-bit sat/wrap
        fir_sum = c0*s0 + c1*s1 + c2*s2 + c3*s3 + c4*s4 + c5*s5 + c6*s6 + c7*s7;
        fir_out = snes_sat_wrap(fir_sum);

        // 32 kHz S-DSP sample-and-hold + feedback-loop low-cut HPF (80..650 Hz)
        zoh_out = snes_32k_sh(fir_out);
        wet_out = zoh_out - zm_ema(hpf_a, zoh_out);

        // Write input + EFB * FIR output back into echo RAM
        nw      = snes_sat_wrap(xin + efb * wet_out);
    };

snes_echo_chan(d_smps, x_in) = (snes_echo_step(d_smps, x_in) ~ _) : !, _;

// ---- 5. Full Stereo Process ----
process(xL, xR) =
    (xL * dry_g + wetL * wet_g) * level_knob,
    (xR * dry_g + wetR * wet_g) * level_knob
    with {
        in_att = zm_bbd_attack_st(attack_knob, xL, xR);
        inL    = in_att : _, !;
        inR    = in_att : !, _;
        wetL   = snes_echo_chan(d_l, inL);
        wetR   = snes_echo_chan(d_r, inR);
    };
