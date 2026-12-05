// effects/solina/solina.dsp
//
// ARP / Eminent Solina String Ensemble 3-Phase Dual-LFO BBD Chorus ("SOLINA")
// implemented in FAUST
//
// Hardware-Referenced Solina / TDA1022 Triple-BBD Specifications:
//   - Three parallel 512-stage TDA1022 BBD delay lines (40..120 kHz clock -> ~5.5 ms center)
//   - Dual 3-phase (0 / 120 / 240 deg) LFOs summed per voice:
//       * Slow "Chorus" LFO  : ~0.60 Hz (wide breathing spatial wash)
//       * Fast "Vibrato" LFO : ~6.00 Hz (shimmering bowed-string micro-pitch agitation)
//   - Analog Signal Path:
//       * 80 Hz wet HPF -> 2-pole 12 dB/oct Sallen-Key AA LPF (~11 kHz at Tone=50)
//       * Asymmetric TDA1022 MOSFET soft saturation (even + odd harmonics)
//       * 3x cubic Lagrange fractional delays + delay-coupled clock bandwidth breathing
//       * 2-pole 12 dB/oct Sallen-Key reconstruction LPF + DC blocker
//   - Four Modes: SOLNA (stereo), VP330 (darker vocal strings), WIDE (Haible), MONO (1974 sum)
//
// Credits & Thanks: Freek Sangster (Bucket-Brigade Device invention); Jurgen Haible (Solina Triple Chorus analysis & stereo expansion).

declare name "Solina Ens";
declare zd2_filename "XXSOLINA";
declare zd2_id "06001340";
declare version "1.10";
declare zd2_display "SOLINA";
declare zd2_badge "SO";
declare description "ARP/Eminent Solina-inspired 3-phase dual-LFO (0.6 Hz + 6 Hz) TDA1022 BBD string ensemble with Sallen-Key filters. Thanks to Freek Sangster (BBD invention) and Jurgen Haible (Solina Triple Chorus analysis & stereo expansion).";
declare credits "Freek Sangster (Bucket-Brigade Device invention); Jurgen Haible (Solina Triple Chorus analysis & stereo expansion)";
declare zd2_dspload "20";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 7 Knobs + Trailing Footswitch Toggle (2 Pages of 4 on Zoom MS-70CDR+) ----
mode_sel   = hslider("Mode[1][values:SOLNA|VP330|WIDE|MONO][tooltip:Ensemble voicing (SOLNA = stereo Solina, VP330 = dark vocal strings, WIDE = Haible wide, MONO = 1974 mono sum).]", 0, 0, 3, 1);
rate_knob  = hslider("Rate[2][tooltip:Dual-LFO rate scale (50 = authentic 0.60 Hz slow + 6.0 Hz fast Solina speeds; S-curve fine control around 35..65).]", 50, 0, 100, 1) * 0.01;
depth_knob = hslider("Depth[3][tooltip:3-phase TDA1022 BBD sweep depth (65 = classic Solina string swirl; 45..85 is lush sweet spot).]", 65, 0, 100, 1) * 0.01 : si.smoo;
shimm_knob = hslider("Shimm[4][tooltip:Fast 6 Hz vibrato shimmer balance (0 = pure slow 3-phase chorus, 50 = authentic Solina, 100 = intense bowed shimmer).]", 50, 0, 100, 1) * 0.01 : si.smoo;
tone_knob  = hslider("Tone[5][tooltip:12 dB/oct Sallen-Key BBD LPF & asymmetric saturation (0 = 14.5 kHz open, 50 = classic 11 kHz TDA1022, 100 = dark 4.2 kHz).]", 50, 0, 100, 1) * 0.01;
mix_knob   = hslider("Mix[6][tooltip:Dry/Wet blend (50 = classic chorus, 85 = lush Solina wash, 100 = authentic 100% wet hardware Solina).]", 85, 0, 100, 1) * 0.01;
level_knob = hslider("Level[7][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1) : si.smoo;

// ---- 1. Hardware-Calibrated Mode Tables & Sweet-Spot Tapers (Block-Rate) ----
sel4(m, v0, v1, v2, v3) =
    ba.if(m < 0.5, v0,
    ba.if(m < 1.5, v1,
    ba.if(m < 2.5, v2, v3)));

r_dev      = rate_knob - 0.5;
rate_trim  = max(0.35, 1.0 + 0.65 * r_dev + 3.6 * r_dev * r_dev * r_dev);

slow_hz    = sel4(mode_sel, 0.60, 0.48, 0.55, 0.60) * rate_trim;
fast_hz    = sel4(mode_sel, 6.00, 5.40, 6.20, 6.00) * rate_trim;

// Center TDA1022 BBD delay (~5.5 ms = 242 smp in SOLNA/MONO, ~6.4 ms in VP330/WIDE)
base_smps  = sel4(mode_sel, 242.0, 282.0, 295.0, 242.0);
d_scale    = depth_knob * (1.72 - 0.34 * depth_knob);
slow_exc   = d_scale * sel4(mode_sel, 92.0, 105.0, 112.0, 92.0);
shimm_taper = shimm_knob * (0.65 + 0.35 * shimm_knob);
fast_exc   = d_scale * shimm_taper * sel4(mode_sel, 32.0, 24.0, 34.0, 32.0);

g1L        = sel4(mode_sel, 0.85, 0.78, 0.95, 0.58);
g2L        = sel4(mode_sel, 0.58, 0.60, 0.45, 0.58);
g3L        = sel4(mode_sel, 0.15, 0.28, 0.00, 0.58);
g1R        = sel4(mode_sel, 0.15, 0.28, 0.00, 0.58);
g2R        = sel4(mode_sel, 0.58, 0.60, 0.45, 0.58);
g3R        = sel4(mode_sel, 0.85, 0.78, 0.95, 0.58);
tone_bias  = sel4(mode_sel, 0.00, 0.14, -0.06, 0.04);

// ---- 2. Block-Rate Sallen-Key BBD Filter, Asymmetric Saturation & Mix ----
tone_eff   = aa.clip(0.0, 1.0, tone_knob + tone_bias);
tone_taper = tone_eff * (0.72 + 0.28 * tone_eff);
// Block-rate 12 dB/oct Sallen-Key cutoff (0 -> 14.5 kHz, 50 -> 11.0 kHz TDA1022, 100 -> 4.2 kHz)
bbd_fc     = max(4200.0, 14500.0 - tone_taper * 10300.0);

bbd_drv    = 1.0 + tone_eff * 0.25;
bbd_inv    = 1.0 / bbd_drv;
asym_bias  = 0.05;
asym_dc    = zm_soft_clip(asym_bias);

mix_rad    = mix_knob * (ma.PI * 0.5);
dry_gain   = cos(mix_rad) : si.smoo;
wet_gain   = sin(mix_rad) : si.smoo;

// ---- 3. Dual 3-Phase (0, 120, 240 deg) LFOs ----
s_lo       = zm_osc(slow_hz);
c_lo       = zm_osccos(slow_hz);
lo1        = s_lo;
lo2        = -0.5 * s_lo + 0.8660254 * c_lo;
lo3        = -0.5 * s_lo - 0.8660254 * c_lo;

s_hi       = zm_osc(fast_hz);
c_hi       = zm_osccos(fast_hz);
hi1        = s_hi;
hi2        = -0.5 * s_hi + 0.8660254 * c_hi;
hi3        = -0.5 * s_hi - 0.8660254 * c_hi;

d1         = aa.clip(24.0, 960.0, base_smps * 0.92 + slow_exc * lo1 + fast_exc * hi1);
d2         = aa.clip(24.0, 960.0, base_smps * 1.00 + slow_exc * lo2 + fast_exc * hi2);
d3         = aa.clip(24.0, 960.0, base_smps * 1.08 + slow_exc * lo3 + fast_exc * hi3);

// Delay-coupled TDA1022 clock bandwidth breathing (40..120 kHz)
clk_a1     = aa.clip(0.62, 0.95, 0.95 - (d1 - 120.0) * 0.00075);
clk_a2     = aa.clip(0.62, 0.95, 0.95 - (d2 - 120.0) * 0.00075);
clk_a3     = aa.clip(0.62, 0.95, 0.95 - (d3 - 120.0) * 0.00075);

// ---- 4. 1970s TDA1022 Sallen-Key Conditioning ----
rc_hpf80(x) = x - zm_ema(0.0113, x);
bbd_sat(x)  = (zm_soft_clip_adaa(x * bbd_drv + asym_bias) - asym_dc) * bbd_inv;
bbd_pre(x)  = x : rc_hpf80 : zm_svf_lp(bbd_fc, 0.76) : bbd_sat;
bbd_post(x) = x : zm_svf_lp(bbd_fc, 0.76) : (_ <: _ - zm_ema(0.002, _));

// ---- 5. Stereo-In -> 3-Voice Analog-Modeled Solina String Ensemble ----
process(xL, xR) = (xL * dry_gain + wetL * wet_gain) * level_knob,
                  (xR * dry_gain + wetR * wet_gain) * level_knob
    with {
        inL  = bbd_pre(xL * 0.85 + xR * 0.15);
        inR  = bbd_pre(xR * 0.85 + xL * 0.15);

        v1   = zm_ema(clk_a1, de.fdelay3(1024, d1, inL));
        v2   = zm_ema(clk_a2, de.fdelay3(1024, d2, (inL + inR) * 0.5));
        v3   = zm_ema(clk_a3, de.fdelay3(1024, d3, inR));

        wetL = bbd_post((v1 * g1L + v2 * g2L + v3 * g3L) * 1.02);
        wetR = bbd_post((v1 * g1R + v2 * g2R + v3 * g3R) * 1.02);
    };
