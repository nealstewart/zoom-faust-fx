// effects/junochr/junochr.dsp
//
// Roland Juno-60 / Juno-106 / Alpha Juno Analog BBD Stereo Chorus ("JUNO CHR")
// implemented in FAUST
//
// Hardware-Referenced Roland Juno-60 & MN3009 Schematic Model:
//   - Dual 256-stage Panasonic MN3009 BBDs (10..200 kHz clock; ~24..77 kHz in I/II)
//   - Measured Juno-60 modes:
//       * I     : 0.513 Hz rounded triangle LFO, 1.66..5.35 ms (center 3.505 ms), 180-deg stereo
//       * II    : 0.863 Hz rounded triangle LFO, 1.66..5.35 ms (center 3.505 ms), 180-deg stereo
//       * I+II  : 9.75 Hz rounded triangle LFO, 3.30..3.70 ms (center 3.50 ms), in-phase rotary
//       * ALPHA : Variable-rate Alpha Juno dual-MN3009 stereo chorus (0.35..9.75 Hz)
//   - Analog Signal Path (per channel):
//       1. 80 Hz wet HPF -> +6 dB @ 2.2 kHz pre-emphasis shelf -> 2-pole Sallen-Key
//          anti-aliasing LPF (Q=0.78, ~10.2 kHz at Tone=50)
//       2. Asymmetric MN3009 MOSFET charge-transfer soft saturation (even + odd harmonics)
//       3. Cubic Lagrange fractional delay (`de.fdelay3(512, ...)`) + clock-coupled
//          bandwidth breathing (longer delay -> slightly darker clock response)
//       4. Pre-de-emphasis MN3009 thermal/clock hiss -> -6 dB @ 2.2 kHz de-emphasis shelf
//          -> 2-pole Sallen-Key reconstruction LPF -> DC blocker
//
// Credits & Thanks: Hideki Izuchi, Kazuhisa Takahashi & Akira Matsui (Roland Juno-60/106 BBD chorus); Freek Sangster (Bucket-Brigade Device invention).

declare name "JunoChorus";
declare zd2_filename "XXJNOCHR";
declare zd2_id "06001310";
declare version "1.10";
declare zd2_display "JUNO CHR";
declare zd2_badge "JN";
declare description "Roland Juno-60/106/Alpha analog MN3009 BBD stereo chorus with Sallen-Key filters, pre/de-emphasis, and I/II/I+II/Alpha modes. Thanks to Hideki Izuchi, Kazuhisa Takahashi & Akira Matsui (Juno-60/106 chorus) and Freek Sangster (BBD invention).";
declare credits "Hideki Izuchi, Kazuhisa Takahashi & Akira Matsui (Roland Juno-60/106 BBD chorus); Freek Sangster (Bucket-Brigade Device invention)";
declare zd2_dspload "17";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 7 Knobs + Trailing Footswitch Toggle (2 Pages of 4 on Zoom MS-70CDR+) ----
mode_sel   = hslider("Mode[1][values:I|II|I+II|ALPHA][tooltip:Juno chorus mode (I = 0.51 Hz wide, II = 0.86 Hz swirl, I+II = 9.75 Hz rotary, ALPHA = variable 0.35..9.75 Hz).]", 0, 0, 3, 1);
rate_knob  = hslider("Rate[2][tooltip:Fine rate trim around hardware speed in I/II/I+II (50 = authentic), or 0.35..9.75 Hz sweep in ALPHA.]", 50, 0, 100, 1) * 0.01;
depth_knob = hslider("Depth[3][tooltip:MN3009 BBD sweep depth (65 = measured Juno-60 hardware excursion, 0..100%).]", 65, 0, 100, 1) * 0.01 : si.smoo;
tone_knob  = hslider("Tone[4][tooltip:Sallen-Key BBD filter & asymmetric saturation (0 = 14.5 kHz open, 50 = classic 10.2 kHz Juno-60, 100 = dark 4.2 kHz).]", 50, 0, 100, 1) * 0.01;
noise_knob = hslider("Noise[5][tooltip:Pre-de-emphasis MN3009 BBD hiss floor (0 = silent, 15 = subtle vintage air, 100 = dusty hardware).]", 15, 0, 100, 1) * 0.01 : si.smoo;
mix_knob   = hslider("Mix[6][tooltip:Dry/Wet blend (0 = dry, 50 = classic 1:1 Juno stereo chorus, 100 = 100% wet BBD vibrato).]", 50, 0, 100, 1) * 0.01;
level_knob = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Hardware-Calibrated Mode Tables & Sweet-Spot Tapers (Block-Rate) ----
sel4(m, v0, v1, v2, v3) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1,
    ba.if(m < 2.5, v2, v3)));

// S-curve trim around 0.5 (fine 0.85x..1.15x control across 35..65, expanding to 0.40x..1.80x at extremes)
r_dev      = rate_knob - 0.5;
rate_trim  = max(0.40, 1.0 + 0.65 * r_dev + 3.2 * r_dev * r_dev * r_dev);

// ALPHA mode: generous resolution across 0.35..2.2 Hz (0..65%), accelerating to 9.75 Hz rotary at 100%
alpha_hz   = 0.35 + 1.95 * rate_knob + 7.45 * rate_knob * rate_knob * rate_knob;
eff_rate   = sel4(mode_sel, 0.513 * rate_trim, 0.863 * rate_trim, 9.75 * rate_trim, alpha_hz);

// Measured Juno-60 MN3009 center delay (~3.50 ms = 154.5 samples @ 44.1 kHz)
base_smps  = sel4(mode_sel, 154.6, 154.6, 154.4, 154.6);

// Depth curve: 0.65 -> 1.0x measured hardware excursion (+-81.4 smp in I/II, +-8.8 smp in I+II)
d_scale    = depth_knob * (1.72 - 0.34 * depth_knob);
nom_exc    = sel4(mode_sel, 81.4, 81.4, 8.8, 86.0);
mod_smps   = d_scale * nom_exc;

// Juno-60 phase topology: 180-deg opposite-phase stereo in I / II / ALPHA (-1.0),
// in-phase mono-modulated rotary shimmer in I+II (+1.0)
r_phase    = sel4(mode_sel, -1.0, -1.0, 1.0, -1.0);

// ---- 2. Block-Rate Sallen-Key Filter, Pre/De-Emphasis & Asymmetric BBD Constants ----
// Block-rate Sallen-Key 12 dB/oct cutoff (0 -> 14.5 kHz, 50 -> 10.2 kHz Juno-60, 100 -> 4.2 kHz dark)
tone_taper = tone_knob * (0.72 + 0.28 * tone_knob);
bbd_fc     = max(4200.0, 14500.0 - tone_taper * 10300.0);

// Asymmetric MN3009 MOSFET saturation drive & bias (adds warm 2nd-order even harmonics)
bbd_drv    = 1.0 + tone_knob * 0.25;
bbd_inv    = 1.0 / bbd_drv;
asym_bias  = 0.06;
asym_dc    = zm_soft_clip(asym_bias);

// Quarter-sine equal-power dry/wet blend (hoisted ahead of si.smoo)
mix_rad    = mix_knob * (ma.PI * 0.5);
dry_gain   = cos(mix_rad) : si.smoo;
wet_gain   = sin(mix_rad) : si.smoo;

// ---- 3. Softly Rounded Op-Amp Triangle LFO & MN3009 Delay Modulation ----
tri_raw    = zm_lf_triangle(eff_rate);
// Cubic corner rounding emulates the Juno op-amp integrator turnaround
tri_lfo    = tri_raw * (1.12 - 0.12 * tri_raw * tri_raw);
dL         = aa.clip(16.0, 480.0, base_smps + mod_smps * tri_lfo);
dR         = aa.clip(16.0, 480.0, base_smps + r_phase * mod_smps * tri_lfo);

// Delay-coupled MN3009 clock bandwidth breathing (77 kHz @ short delay -> 24 kHz @ long delay)
clk_aL     = aa.clip(0.58, 0.94, 0.94 - (dL - 60.0) * 0.0012);
clk_aR     = aa.clip(0.58, 0.94, 0.94 - (dR - 60.0) * 0.0012);

// ---- 4. Analog Pre-BBD & Post-BBD Conditioning (Compact 1st-Order RC + 2-Pole Sallen-Key) ----
// 80 Hz HPF -> +6 dB @ 2.2 kHz 1st-order RC pre-emphasis -> 12 dB/oct Sallen-Key AA -> asym BBD sat
bbd_sat(x)  = (zm_soft_clip_adaa(x * bbd_drv + asym_bias) - asym_dc) * bbd_inv;
rc_hpf80(x) = x - zm_ema(0.0113, x);
rc_pre(x)   = x + (x - zm_ema(0.27, x));        // +6 dB 1st-order RC shelf @ ~2.2 kHz
rc_de(x)    = x - 0.5 * (x - zm_ema(0.27, x));  // -6 dB complementary RC shelf @ ~2.2 kHz

bbd_pre(x)  = x
            : rc_hpf80
            : rc_pre
            : zm_svf_lp(bbd_fc, 0.78)
            : bbd_sat;

// Post-BBD: -6 dB @ 2.2 kHz RC de-emphasis -> 12 dB/oct Sallen-Key reconstruction LPF -> DC blocker
bbd_post(x) = x
            : rc_de
            : zm_svf_lp(bbd_fc, 0.78)
            : ( _ <: _ - zm_ema(0.002, _) );

// Pre-de-emphasis MN3009 hiss (passes through -6 dB de-emphasis & Sallen-Key LPF for velvety air)
hiss_raw   = no.noise : ( _ <: _ - zm_ema(0.07, _) );
hiss_lvl   = noise_knob * noise_knob * (0.4 + 0.6 * noise_knob) * 0.0032;

// ---- 5. Stereo-In -> Wide Stereo-Out Analog-Modeled Juno Chorus ----
process(xL, xR) = (xL * dry_gain + wetL * wet_gain) * level_knob,
                  (xR * dry_gain + wetR * wet_gain) * level_knob
    with {
        inL  = bbd_pre(xL);
        inR  = bbd_pre(xR);

        // Dual MN3009 BBD lines + delay-coupled clock bandwidth breathing
        delL = zm_ema(clk_aL, de.fdelay3(512, dL, inL));
        delR = zm_ema(clk_aR, de.fdelay3(512, dR, inR));

        // Inject opposite-polarity BBD hiss before de-emphasis & reconstruction filter (0 B extra state)
        hL   = hiss_raw * hiss_lvl;
        hR   = (0.0 - hiss_raw) * hiss_lvl;

        wetL = bbd_post(delL + hL) * 1.08;
        wetR = bbd_post(delR + hR) * 1.08;
    };
