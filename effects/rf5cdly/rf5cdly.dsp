// effects/segacddly/segacddly.dsp
//
// Sega CD / Mega-CD Ricoh RF5C164 8-Bit Sign-Magnitude PCM Ping-Pong Delay
//
// Hardware Architecture Modeled:
//   1. Ricoh RF5C164 8-bit sign-magnitude PCM encoding (1 sign bit + 7 magnitude
//      bits, 0..127 — authentic dual-zero crossover distinct from 2's complement).
//   2. Variable RF5C164 PCM clock (4.0 kHz .. 32.55 kHz) with random Sample &
//      Hold (`ba.latch` + `no.noise`) clock jitter (derived from `Rate`) modulating both
//      the PCM phase increment and subtle delay-tap clock drift, followed by a
//      Sega CD analog output reconstruction LPF.
//   3. Dual 32,768-sample external SDRAM stereo delay buffers (~512 KB, up to
//      740 ms per side) with 4 stereo routing modes (`PING`, `DUAL`, `MONO`, `WIDE`).
//   4. Stock-curve `Level` and momentary footswitch support (`ON/OFF = LATCH / UNLATCH`).
//
// Credits & Thanks: Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation).

declare name "RF5C Delay";
declare zd2_filename "XXRF5CDL";
declare zd2_id "08001230";
declare version "1.00";
declare zd2_display "RF5C DLY";
declare zd2_badge "RF";
declare description "Ricoh RF5C164 8-bit sign-magnitude PCM stereo ping-pong delay (up to 740 ms) with 4-32.55 kHz clock and random S&H clock jitter. Thanks to Charles MacDonald & Genesis Plus GX / MAME contributors (RF5C164 PCM docs).";
declare credits "Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation)";
declare zd2_dspload "20";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 9 Knobs (ClkJit folded into Rate) + Trailing Footswitch Toggle ----
// Note: smoothing (`si.smoo`) is applied AFTER block-rate parameter math (`exp`,
// `sqrt`, `1/mag_levels`, jitter curve) so Faust hoists all transcendentals and
// divisions out of the 16-sample C674x audio loop.
mode_sel    = hslider("Mode[1][values:PING|DUAL|MONO|WIDE][tooltip:RF5C164 stereo echo routing (Ping-Pong, Dual 1:0.75, Mono, Wide Inverted).]", 0, 0, 3, 1);
time_click  = hslider("Time[2][time_sync:20..740][tooltip:Delay time: 20..740 ms (clicks 0..720), then 1/16..1/4. synced to pedal BPM.]", 300, 0, 727, 1);
fdbk_knob   = hslider("Fdbk[3][tooltip:Echo feedback repeats (0..95).]", 52, 0, 95, 1) * 0.01;
rate_khz    = hslider("Rate[4][unit:kHz][tooltip:Ricoh RF5C164 PCM clock rate (4..33 kHz). Lower clocks also add S&H clock jitter & tap drift (33 = crystal-locked).]", 22, 4, 33, 1);
bits_knob   = hslider("Bits[5][tooltip:8-bit sign-magnitude PCM grit (0 = clean 16-bit CD-DA, 55 = authentic 8-bit RF5C164, 100 = crunchy 5-bit).]", 55, 0, 100, 1) * 0.01;
tone_knob   = hslider("Tone[6][tooltip:Sega CD analog output low-pass filter (0 = dark, 100 = bright).]", 62, 0, 100, 1) * 0.01;
attack_knob = hslider("Attack[7][tooltip:BBD-style transient softening on echo repeats (0 = crisp digital attack, 100 = soft compander clamp & smear).]", 0, 0, 100, 1) * 0.01;
mix_knob    = hslider("Mix[8][tooltip:Dry/Wet delay mix (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 42, 0, 100, 1) * 0.01;
level_knob  = hslider("Level[9][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// Clock jitter is folded into Rate: a stressed, underclocked RF5C164 drifts more.
// t = 0 at 33 kHz (crystal-locked) .. 1 at 4 kHz; t*(0.25 + 0.75*t) gives ~0.20
// at the 22 kHz default (matching the old ClkJit=20 default) and 1.0 at 4 kHz.
jit_t       = aa.clip(0.0, 1.0, (33.0 - rate_khz) / 29.0);
clkjit_knob = jit_t * (0.25 + 0.75 * jit_t);

// ---- 1. Block-Rate Parameters ----
time_ms = zm_time_sync_ms(time_click, 20.0, 740.0, zm_bpm);
d_base  = max(44.0, min(32550.0, zm_ms2samp(time_ms)));

// Feedback cap at 0.94 to stay musical & bounded (smoothed post-clamp)
fb      = min(0.94, fdbk_knob) : si.smoo;

// RF5C164 PCM clock phase increment (4,000 Hz .. 32,552 Hz)
clk_hz        = min(32552.0, rate_khz * 1000.0);
clk_step_base = aa.clip(0.068, 0.73814, clk_hz / ma.SR);
jit_depth     = clkjit_knob * (0.28 + 0.42 * clkjit_knob);
tap_jit_amt   = clkjit_knob * clkjit_knob * 18.0;

// 1-pole analog reconstruction LPF cutoff (1.2 kHz .. 11.5 kHz) — exp() at block rate
lpf_hz = 1200.0 + tone_knob * tone_knob * 10300.0;
lpf_a  = min(0.96, max(0.12, 1.0 - exp(-6.2831853 * lpf_hz / ma.SR))) : si.smoo;

// 8-bit sign-magnitude magnitude levels (block-rate reciprocal avoids per-sample division):
// Bits=0 -> bypassed (clean), Bits=55 -> 127 levels (authentic 8-bit sign+7-bit mag),
// Bits=100 -> 15 levels (5-bit sign+4-bit mag)
mag_levels = ba.if(bits_knob < 0.01, 0.0,
    max(15.0, floor(15.0 + (1.0 - bits_knob) * (1.0 - bits_knob) * 550.0)));
inv_mag    = 1.0 / max(1.0, mag_levels);

// True Ricoh RF5C164 sign-magnitude quantizer:
// `int()` truncates toward zero for both positive and negative values (creating
// the chip's characteristic dual-zero deadzone) via a single SPTRUNC+INTSP pair.
rf5c_quant(x) = ba.if(mag_levels < 1.0, x,
    int(aa.clip(-1.0, 1.0, x) * mag_levels) * inv_mag);

// Random Sample & Hold (`zm_lf_sh(200.0)` in Q31 Loop 1) for RF5C164 clock jitter:
// Stepped at ~200 Hz (~220 samples @ 44.1 kHz); at Rate=33 kHz, clk_step is crystal-locked.
sh_rand  = zm_lf_sh(200.0);
clk_step = aa.clip(0.068, 0.73814, clk_step_base * (1.0 + jit_depth * sh_rand));
tap_jit  = zm_ema(0.015, sh_rand) * tap_jit_amt;

// Mode flags (parenthesized for Faust `&` precedence!)
is_ping = (mode_sel < 0.5);
is_dual = (mode_sel > 0.5) & (mode_sel < 1.5);
is_mono = (mode_sel > 1.5) & (mode_sel < 2.5);
is_wide = (mode_sel > 2.5);

// Delay tap positions with subtle RF5C164 clock-drift modulation
// (MONO locks R to L so repeats stay truly centered even with clock jitter)
d_l = aa.clip(44.0, 32600.0, d_base + tap_jit);
d_r = aa.clip(44.0, 32600.0,
    ba.if(is_dual, d_base * 0.75, d_base) + ba.if(is_mono, tap_jit, 0.0 - tap_jit));

// Fractional-clock ZOH sample-and-hold driven by jittered RF5C164 phase increment
// Feedback state (ph, hold) is LAST so `(rf5c_sh_step(x) ~ (_, _))` binds `~ (_, _)` to (ph, hold).
rf5c_sh_step(x_in, ph, hold) = next_ph, next_hold, next_hold
    with {
        ph_sum    = ph + clk_step;
        tk        = ba.if(ph_sum >= 1.0, 1.0, 0.0);
        next_ph   = ph_sum - tk;
        next_hold = ba.if(tk > 0.5, x_in, hold);
    };

rf5c_sh(x) = (rf5c_sh_step(x) ~ (_, _)) : !, !, _;

// ---- 2. Constant-Dry Mix & Dual 32,768-Sample Stereo SDRAM Delay Tank (~512 KB) ----
// Mode 0 (PING): L feeds R, R feeds L (classic stepped-pan ping-pong)
// Mode 1 (DUAL): independent L/R with 1:0.75 time ratio
// Mode 2 (MONO): summed mono PCM delay
// Mode 3 (WIDE): cross-fed inverted-polarity stereo echo
dry_g   = min(1.0, 2.0 * (1.0 - mix_knob)) : si.smoo;
wet_g   = min(1.0, 2.0 * mix_knob) : si.smoo;

// Single unified stereo tank: feedback state (wL, wR) is LAST so `(segacd_step(xL, xR) ~ (_, _))`
// routes `nwL, nwR` back into `wL, wR` (feeding the 32,768-sample delay lines!).
segacd_step(inL, inR, wL, wR) = nwL, nwR, wetL, wetR
    with {
        tapL = de.fdelay1(32768, d_l, wL);
        tapR = de.fdelay1(32768, d_r, wR);

        // RF5C164 jittered sample-and-hold + sign-magnitude PCM quantization + analog LPF
        pcmL = zm_ema(lpf_a, rf5c_sh(rf5c_quant(tapL)));
        pcmR = zm_ema(lpf_a, rf5c_sh(rf5c_quant(tapR)));

        // Subtle DC blocker inside feedback loop
        fltL = pcmL - zm_ema(0.004, pcmL);
        fltR = pcmR - zm_ema(0.004, pcmR);

        // Stereo feedback routing by mode
        mono_in = 0.5 * (inL + inR);
        injL = ba.if(is_ping, mono_in, ba.if(is_mono, mono_in, inL));
        injR = ba.if(is_ping, 0.0,     ba.if(is_mono, mono_in, inR));

        fbL = ba.if(is_ping, fltR, ba.if(is_wide, 0.0 - fltR, fltL));
        fbR = ba.if(is_ping, fltL, ba.if(is_wide, fltL,       fltR));

        nwL = zm_sat16(injL + fb * fbL);
        nwR = zm_sat16(injR + fb * fbR);

        wetL = fltL;
        wetR = ba.if(is_mono, fltL, ba.if(is_wide, 0.0 - fltR, fltR));
    };

process(xL, xR) = (segacd_step(inL, inR) ~ (_, _)) : !, !, mixL, mixR
    with {
        in_att   = zm_bbd_attack_st(attack_knob, xL, xR);
        inL      = in_att : _, !;
        inR      = in_att : !, _;
        mixL(wL) = (xL * dry_g + zm_soft_clip(wL * 1.16) * wet_g) * level_knob;
        mixR(wR) = (xR * dry_g + zm_soft_clip(wR * 1.16) * wet_g) * level_knob;
    };
