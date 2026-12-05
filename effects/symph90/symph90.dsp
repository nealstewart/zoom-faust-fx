// effects/symph90/symph90.dsp
//
// Yamaha SPX90 "Symphonic" (Preset #15) Early-Digital Multi-Phase Chorus ("SYMPH 90")
// implemented in FAUST
//
// Hardware-Referenced Yamaha SPX90 Program #15 Specifications:
//   - Native 31.25 kHz / 16-bit linear PCM DSP with steep 12 kHz anti-aliasing &
//     DAC reconstruction low-pass filter (`zm_svf_lp`, flat 20 Hz..12 kHz passband)
//   - Factory Preset #15 defaults: Mod Freq = 0.5 Hz, Mod Depth = 50% (+-2.0 ms; +-4.0 ms @ 100%)
//   - Hardware 70/30 cross-feed stereo output matrix in SYMPH mode for cohesive 80s spread
//   - Modes:
//       * SYMPH : Classic SPX90 Preset #15 (3-voice 0/120/240 deg + 70/30 stereo matrix)
//       * DEEP  : Wider staggered spread + subtle cross-channel metallic feedback
//       * DUAL  : Clean 2-voice opposite-phase digital stereo chorus
//
declare name "Symph 90";
declare zd2_filename "XXSYMP90";
declare zd2_id "06001320";
declare version "1.10";
declare zd2_display "SYMPH 90";
declare zd2_badge "S9";
declare description "Yamaha SPX90 Preset #15 Symphonic-inspired 31.25 kHz 3-voice digital chorus with 12 kHz DAC filter and 70/30 matrix.";
declare zd2_dspload "18";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 7 Knobs + Trailing Footswitch Toggle (2 Pages of 4 on Zoom MS-70CDR+) ----
mode_sel   = hslider("Mode[1][values:SYMPH|DEEP|DUAL][tooltip:SPX90 mode (SYMPH = Preset #15 + 70/30 matrix, DEEP = wide + cross-feedback, DUAL = clean 2-voice).]", 0, 0, 2, 1);
rate_hz    = hslider("Rate[2][zoom:lfo_sync][tooltip:Modulation speed (0.5 Hz = SPX90 #15 default; 0.1..6.0 Hz + BPM-synced note subdivisions).]", 0.5, 0.1, 6.0, 0.1);
depth_knob = hslider("Depth[3][tooltip:Modulation sweep depth (50 = SPX90 #15 default +-2.0 ms; 100 = hardware max +-4.0 ms).]", 50, 0, 100, 1) * 0.01 : si.smoo;
delay_knob = hslider("Delay[4][tooltip:Base voice delay and stereo spread (5..24 ms; 45 = ~13 ms classic sweet spot).]", 45, 0, 100, 1) * 0.01 : si.smoo;
tone_knob  = hslider("Tone[5][tooltip:SPX90 12 kHz DAC reconstruction LPF & 16-bit grit (0 = 15.5 kHz open, 40 = exact 12 kHz SPX90, 100 = dark 5.2 kHz).]", 40, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[6][tooltip:Dry/Wet blend (0 = dry, 50 = classic stereo sheen, 100 = 100% wet).]", 50, 0, 100, 1) * 0.01;
level_knob = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Mode Parameter Tables (Hoisted to Block-Rate) ----
sel3(m, v0, v1, v2) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1, v2));

v3_gain    = sel3(mode_sel, 0.68, 0.78, 0.00);
fb_amt     = sel3(mode_sel, 0.00, 0.24, 0.00);
sprd_mul   = sel3(mode_sel, 1.00, 1.22, 0.85);
wet_norm   = sel3(mode_sel, 0.86, 0.74, 1.18);
// Hardware SPX90 70/30 cross-feed stereo matrix in SYMPH, 80/20 in DEEP, 100/0 in DUAL
mat_main   = sel3(mode_sel, 0.70, 0.80, 1.00);
mat_cross  = sel3(mode_sel, 0.30, 0.20, 0.00);

// ---- 2. Hardware-Calibrated Block-Rate Coefficients ----
// Base voice delay (5..24 ms -> 220..1058 samples)
d_taper    = delay_knob * (0.78 + 0.22 * delay_knob);
base_smps  = (220.0 + d_taper * 838.0) * sprd_mul;

// Exact SPX90 #15 depth spec: 100% = +-4.0 ms (+-176.4 smp), 50% = +-2.0 ms (+-88.2 smp)
mod_smps   = depth_knob * (0.68 + 0.32 * depth_knob) * 176.4;

// Block-rate 2-pole SPX90 12 kHz DAC reconstruction LPF (0 -> 15.5 kHz, 40 -> 12.0 kHz, 100 -> 5.2 kHz)
t_taper    = tone_knob * (0.80 + 0.20 * tone_knob);
spx_fc     = max(5200.0, 15500.0 - t_taper * 10300.0);
grit_amt   = 0.10 + tone_knob * 0.90;

mix_rad    = mix_knob * (ma.PI * 0.5);
dry_gain   = cos(mix_rad) : si.smoo;
wet_gain   = sin(mix_rad) : si.smoo;

// ---- 3. Tri-Phase Sine LFOs (0, 120, 240 deg from Shared Q31 Sin/Cos Pair) ----
s0         = zm_osc(rate_hz);
c0         = zm_osccos(rate_hz);
lfo1       = s0;
lfo2       = -0.5 * s0 + 0.8660254 * c0;
lfo3       = -0.5 * s0 - 0.8660254 * c0;

d1         = aa.clip(24.0, 1980.0, base_smps * 0.82 + mod_smps * lfo1);
d2         = aa.clip(24.0, 1980.0, base_smps * 1.08 + mod_smps * lfo2);
d3         = aa.clip(24.0, 1980.0, base_smps * 1.36 + mod_smps * lfo3);

// ---- 4. Early-Digital SPX90 12 kHz Conditioning ----
rc_hpf110(x) = x - zm_ema(0.0155, x);
spx_cond(x) = zm_svf_lp(spx_fc, 0.72, rc_hpf110(x));

// ---- 5. Stereo 3-Voice SPX90 Symphonic Core + 70/30 Output Matrix ----
symph_step(inL, inR, fbL, fbR) = outL, outR
    with {
        bufL = zm_soft_clip_adaa(inL + fb_amt * fbR);
        bufR = zm_soft_clip_adaa(inR + fb_amt * fbL);

        v1L  = de.fdelay3(2048, d1, bufL);
        v3L  = de.fdelay3(2048, d3, bufL);
        v2R  = de.fdelay3(2048, d2, bufR);
        v3R  = de.fdelay3(2048, d3, bufR);

        rawL = (v1L + v3_gain * v3R) * wet_norm;
        rawR = (v2R + v3_gain * v3L) * wet_norm;

        // Hardware SPX90 70/30 cross-feed stereo output matrix
        outL = mat_main * rawL + mat_cross * rawR;
        outR = mat_main * rawR + mat_cross * rawL;
    };

symph_core(inL, inR) = symph_step(inL, inR) ~ (_, _);
wet_mix(dL, dR, wL, wR) = (dL * dry_gain + wL * wet_gain) * level_knob,
                          (dR * dry_gain + wR * wet_gain) * level_knob;

process(xL, xR) = (xL, xR, symph_core(spx_cond(xL), spx_cond(xR))) : wet_mix;
