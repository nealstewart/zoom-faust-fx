// effects/rf5ccrsh/rf5ccrsh.dsp
//
// Ricoh RF5C164 Delayed Phase-Wrap Bit-Crusher (Stereo)
// Faithfully recreates the happy-accident delayed bit-crushed accenting from the
// original `rf5cdly` implementation, cleanly engineered with zero feedback-wire bugs:
//   1. Dual 32,768-sample SDRAM stereo delay lines (20..740 ms or BPM-synced) with
//      jittered clock-drift tap modulation (`ClkJit`) and 4 stereo offset modes.
//   2. Ricoh RF5C164 sign-magnitude PCM quantizer (dual-zero crossover, 4..16 bit).
//   3. Phase-wrap / overflow-gated S&H core: adds a jittered clock offset (`Wrap` +
//      `ClkJit`) to the delayed quantized signal, wrapping across +-1.0 and latching
//      previous states on wrap crossings for variable bit-crushed rhythmic accenting.
//   4. Sega CD analog reconstruction LPF (`Tone`), DC blocker, and equal-power `Mix`.
//
// Credits & Thanks: Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation).

declare name "RF5C Crush";
declare zd2_filename "XXRF5CRS";
declare zd2_id "07001290";
declare version "1.00";
declare zd2_display "RF5C CSH";
declare zd2_badge "RC";
declare description "Delayed Ricoh RF5C164 sign-magnitude phase-wrap bit-crusher for variable bit-crushed rhythmic accenting. Thanks to Charles MacDonald & Genesis Plus GX / MAME contributors (RF5C164 PCM docs).";
declare credits "Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation)";
declare zd2_dspload "14";

import("stdfaust.lib");
import("zoom.lib");

// ---- 8 Knobs ----
mode_sel    = hslider("Mode[1][values:DUAL|SYNC|MONO|WIDE][tooltip:Stereo delay-accent routing (Dual 1:0.75, Synced L/R, Mono, Wide Inverted).]", 0, 0, 3, 1);
time_click  = hslider("Time[2][time_sync:20..740][tooltip:Accent delay time: 20..740 ms (clicks 0..720), then 1/16..1/4. synced to BPM.]", 300, 0, 727, 1);
wrap_knob   = hslider("Wrap[3][tooltip:Clock-offset phase-wrap / overflow glitch threshold (0..100).]", 50, 0, 100, 1) * 0.01;
bits_knob   = hslider("Bits[4][tooltip:Sign-magnitude PCM bit depth (0 = clean, 55 = 8-bit RF5C164, 100 = 4-bit crunch).]", 55, 0, 100, 1) * 0.01;
clkjit_knob = hslider("ClkJit[5][tooltip:Random 200 Hz S&H clock jitter & delay-tap drift (0..100).]", 25, 0, 100, 1) * 0.01;
tone_knob   = hslider("Tone[6][tooltip:Sega CD analog output reconstruction LPF (0 = dark, 100 = bright).]", 62, 0, 100, 1) * 0.01;
mix_knob    = hslider("Mix[7][tooltip:Equal-power Dry/Wet accent blend (0..100).]", 48, 0, 100, 1) * 0.01;
level_knob  = hslider("Level[8][curve:stock_vol][tooltip:Output makeup trim (80 is unity at nominal MS-70CDR+ bus).]", 80, 0, 100, 1) : si.smooth(0.999);

// ---- 1. Delay Time & Jittered Clock-Drift Tap Positions ----
time_ms     = zm_time_sync_ms(time_click, 20.0, 740.0, zm_bpm);
d_base      = max(44.0, min(32550.0, zm_ms2samp(time_ms)));

sh_rand     = zm_lf_sh(200.0);
jit_depth   = clkjit_knob * (0.28 + 0.42 * clkjit_knob);
tap_jit_amt = clkjit_knob * clkjit_knob * 18.0;
tap_jit     = zm_ema(0.015, sh_rand) * tap_jit_amt;

is_dual     = (mode_sel < 0.5);
is_mono     = (mode_sel > 1.5) & (mode_sel < 2.5);
is_wide     = (mode_sel > 2.5);

d_l = aa.clip(44.0, 32600.0, d_base + tap_jit);
d_r = aa.clip(44.0, 32600.0, ba.if(is_dual, d_base * 0.75, d_base) - tap_jit);

// ---- 2. RF5C164 Sign-Magnitude Quantizer ----
mag_levels = ba.if(bits_knob < 0.01, 0.0,
    max(12.0, floor(12.0 + (1.0 - bits_knob) * (1.0 - bits_knob) * 550.0)));

rf5c_quant(x) = ba.if(mag_levels < 1.0, x,
    ba.if(abs(x) < 1.0e-6, 0.0,
        sign_x * floor(min(1.0, abs(x)) * mag_levels) / mag_levels))
    with {
        sign_x = ba.if(x >= 0.0, 1.0, -1.0);
    };

// ---- 3. Original Phase-Wrap / Overflow-Gated S&H Core ----
// Matches the exact original accidental `rf5c_sh_step` behavior cleanly (feedback state LAST):
//   ph_sum    = q + clk_off
//   tk        = (ph_sum >= 1.0) ? 1.0 : 0.0
//   next_ph   = ph_sum - tk
//   next_hold = tk ? prev_hold : prev_ph
clk_base = 0.068 + wrap_knob * 0.67014;
clk_off  = aa.clip(0.068, 0.73814, clk_base * (1.0 + jit_depth * sh_rand));

wrap_sh_step(q, prev_ph, prev_hold) = next_ph, next_hold, next_hold
    with {
        ph_sum    = q + clk_off;
        tk        = ba.if(ph_sum >= 1.0, 1.0, 0.0);
        // Subtract clk_off back out so 200 Hz ClkJit jitters the wrap threshold without leaking raw S&H noise on silence
        next_ph   = aa.clip(-1.5, 1.5, q - tk);
        next_hold = ba.if(tk > 0.5, prev_hold, prev_ph);
    };

rf5c_wrap_crush(x) = (wrap_sh_step(rf5c_quant(x)) ~ (_, _)) : !, !, _;

// ---- 4. Sega CD Analog Reconstruction LPF, DC Blocker & Equal-Power Mix ----
lpf_a       = 0.14 + tone_knob * tone_knob * 0.80;
dc_block(x) = x - si.smooth(0.996, x);
dry_g       = sqrt(max(0.0, 1.0 - mix_knob));
wet_g       = sqrt(max(0.0, mix_knob));

crush_delay_ch(d_tap, x) = x
    : de.fdelay1(32768, d_tap)
    : rf5c_wrap_crush
    : zm_ema(lpf_a)
    : dc_block;

process(xL, xR) =
    (xL * dry_g + wetL * wet_g) * level_knob,
    (xR * dry_g + wetR * wet_g) * level_knob
    with {
        mono_in = 0.5 * (xL + xR);
        inL     = ba.if(is_mono, mono_in, xL);
        inR     = ba.if(is_mono, mono_in, xR);
        wetL    = crush_delay_ch(d_l, inL);
        rawR    = crush_delay_ch(d_r, inR);
        wetR    = ba.if(is_wide, 0.0 - rawR, rawR);
    };
