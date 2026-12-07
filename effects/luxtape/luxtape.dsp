// effects/luxtape/luxtape.dsp
//
// Lux Tape Sat — Boutique 4x-Oversampled 6-Format Stereo Tape Saturation
//
// Built on the 4x-oversampled Jiles-Atherton hysteresis + pre/de-emphasis + head-bump
// foundation of `tapesat_hi`, upgraded for Strymon Deco / mastering-deck nonlinear
// coupling and feel within the TI TMS320C6745 on-chip state (<= 188 B) and VLIW budget:
//   1. Organic Transport Mechanics:
//      - Filtered-noise Brownian pinch-roller drift mixed with dual-rate wow & flutter.
//      - Signal-dependent capstan motor drag (bass transient envelope causes subtle
//        momentary pitch dip when Flutter > 0).
//      - FM-to-AM tape lift/skew coupling: flutter & drift modulate playhead spacing loss
//        (`fir_h1`) for subtle HF shimmer/dropouts.
//   2. 4x Oversampled (176.4 kHz) Jiles-Atherton Magnetic Hysteresis + Flux Ceiling:
//      - Compile-time-inlined `zm_ja_hyst_step` (4 quarter-steps/sample, zero Faust DAG
//        blowup) + 4x C^1 cubic soft flux ceiling + 2-stage decimation (4x->2x pair
//        average + 2-branch polyphase elliptic halfband IIR decimator, -36..-47 dB).
//   3. Physical AC Bias Modeling:
//      - Low Bias introduces smooth C^infty crossover/deadzone pinch (under-biased grit).
//      - High Bias smooths zero-crossings and increases bias HF self-erasure (`fir_h1`
//        & `de_emph`) with moderated DC asymmetry so waveforms thicken without early
//        one-sided hard clipping.
//   4. Preamp "Bloom" & Dynamic Head-Bump Saturation:
//      - Smooth asymmetric discrete FET / input-transformer stage across all formats
//        (stack DAT Desk in front if you want Tascam 424/M-series op-amp grit).
//      - Output transformer / reproduce-head soft-knee saturator after `head_bump` so
//        pushed 40-125 Hz resonance glues smoothly instead of sounding pokey.
//   5. Sweet-Spot Gain Staging, Modulation Noise & Parallel Mix:
//      - Auto-gain makeup tuned for a subtle +1.5..+2 dB perceived-RMS lift across Drive.
//      - Signal-envelope-modulated oxide grain (modulation noise) rather than static hiss.
//      - Phase-aligned parallel Dry/Wet `Mix` knob (zero comb-filtering at Flutter=0,
//        subtle Deco-style doubletracker bloom when Mix < 100 and Flutter > 0).
//
// Credits & Thanks: Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis model).

declare name "Lux Tape";
declare zd2_filename "XXLUXTAP";
declare zd2_id "070012d0";
declare version "1.00";
declare zd2_display "LUX TAPE";
declare zd2_badge "LT";
declare description "Boutique 4x-oversampled 6-format stereo tape saturation (30 IPS, 15 IPS, 7.5 IPS, CrO2, Ferric, VHS) with nonlinear bias physics, FET bloom, capstan drag, Brownian drift, FM-to-AM dropouts, modulation noise, and Strymon Deco-inspired parallel mix bloom. Thanks to Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis).";
declare credits "Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis model)";
declare zd2_dspload "53";

import("stdfaust.lib");
import("zoom.lib");
import("helpers.lib");

// ---- 9-Knob Control Surface (Format..Tone | Bump..Mix | Level) ----
fmt_sel = hslider("Format[1][values:30IPS|REEL|7.5IPS|CRO2|FERRIC|VHS][tooltip:Tape format (30IPS = mastering AES, REEL = 15 IPS studio, 7.5IPS = vintage reel, CRO2 = Type II chrome, FERRIC = Type I warm, VHS = linear video tape).]", 1, 0, 5, 1);
drive   = hslider("Drive[2][tooltip:Input gain / FET bloom / magnetic flux saturation intensity (0..100).]", 50, 0, 100, 1) * 0.01;
bias    = hslider("Bias[3][tooltip:AC bias physics: low = under-biased crossover grit, mid = sweet spot, high = warm over-biased HF self-erasure (0..100).]", 50, 0, 100, 1) * 0.01;
tone    = hslider("Tone[4][tooltip:High-frequency loss / playhead gap-spacing FIR / NAB-cassette contour (0..100).]", 55, 0, 100, 1) * 0.01;
bump    = hslider("Bump[5][tooltip:Low-frequency head bump / body resonance into output transformer saturation (40..125 Hz by format, 0..100).]", 45, 0, 100, 1) * 0.01;
flutter = hslider("Flutter[6][tooltip:Wow, flutter, Brownian drift, capstan drag, and FM-to-AM dropout depth (0..100).]", 25, 0, 100, 1) * 0.01;
hiss_kn = hslider("Hiss[7][tooltip:Signal-modulated oxide tape hiss & modulation noise floor (0 = silent, 40 = realistic deck floor, 100 = pushed lo-fi).]", 35, 0, 100, 1) * 0.01;
mix     = hslider("Mix[8][tooltip:Parallel dry/wet blend (0 = dry, 50 = parallel mastering glue / Deco bloom, 100 = 100% wet tape).]", 100, 0, 100, 1) * 0.01;
level   = hslider("Level[9][curve:stock_vol][tooltip:Output makeup trim (80 is unity at nominal MS-70CDR+ bus).]", 80, 0, 100, 1) : si.smoo;

SR      = ma.SR;
PI      = ma.PI;
fmt_i   = int(aa.clip(0.0, 5.0, floor(fmt_sel + 0.5)));

// Division-free 1 - exp(-2*pi*hz/SR) and 1 - exp(-1/(0.001*ms*SR)) helpers
// (keeps physical Hz/ms readability across all sample rates without inlining 9 copies of sh_expf into .text)
ema_hz(hz) = u * (1.0 - u * (0.47537 - u * (0.12210 - 0.01324 * u)))
    with { u = min(3.0, 2.0 * PI * hz / SR); };
ema_ms(ms) = u * (1.0 - 0.5 * u)
    with { u = min(0.25, 1.0 / (0.001 * ms * SR)); };

// ---- 0. Format Voicing Tables (Control-Rate, SR-Relative Hz & ms) ----
// Order: 0=30IPS, 1=REEL(15IPS), 2=7.5IPS, 3=CRO2, 4=FERRIC, 5=VHS
// Standard AES 35 us / NAB 50 us (3183.1 Hz) / IEC 70 us (2273.6 Hz) / IEC 120 us (1326.3 Hz) / VHS (1100 Hz)
fmt_pre_base   = ba.selectn(6, fmt_i, 0.28,   0.45,   0.65,   0.95,   1.25,   1.30);
fmt_pre_tone   = 0.38;
fmt_pre_hz     = ba.selectn(6, fmt_i, 9095.0, 3183.1, 2273.6, 2273.6, 1326.3, 1100.0);
fmt_pre_a      = ema_hz(fmt_pre_hz);

fmt_de_base    = ba.selectn(6, fmt_i, 0.30,   0.50,   0.56,   0.66,   0.74,   0.78);
fmt_de_a       = fmt_pre_a;

// Magnetic coercivity / headroom & asymmetry (auto-level trimmed via fmt_trim)
fmt_a0         = ba.selectn(6, fmt_i, 0.80, 0.72, 0.68, 0.62, 0.56, 0.54);
fmt_a_drv      = 0.32;
fmt_drv_scale  = ba.selectn(6, fmt_i, 0.90, 1.00, 1.12, 1.22, 1.35, 1.40);
fmt_asym       = ba.selectn(6, fmt_i, 0.85, 1.00, 1.15, 1.10, 1.35, 1.40);
fmt_trim       = ba.selectn(6, fmt_i, 1.18, 1.00, 0.78, 0.58, 0.44, 0.42);

// Playhead gap/spacing FIR, HF bandwidth ceiling (Hz), and DC/LF high-pass cutoff (Hz)
fmt_fir_max    = ba.selectn(6, fmt_i, 0.16,  0.24,  0.28,    0.32,   0.36,   0.38);
fmt_fir_tscale = 0.88;
fmt_bw_hz      = ba.selectn(6, fmt_i, 20000.0, 20000.0, 12035.0, 7572.0, 4865.0, 3823.0);
fmt_bw_lp_a    = ba.if(fmt_i <= 1, 1.0, ema_hz(fmt_bw_hz));
fmt_dc_hz      = ba.selectn(6, fmt_i, 10.5,  10.5,  10.5,    14.0,   14.0,   63.5);
fmt_dc_p       = 1.0 - ema_hz(fmt_dc_hz);

// Head-bump / body TPT SVF bandpass resonator (Hz & Q, unconditionally float32-stable at all SRs)
fmt_hb_hz      = ba.selectn(6, fmt_i, 125.0, 85.0, 50.0, 45.0, 40.0, 65.0);
fmt_hb_q       = ba.selectn(6, fmt_i, 1.15,  1.20, 1.30, 1.25, 1.35, 1.30);
hb_gain        = 1.28;

// Transport wow/flutter rates (Hz) and depth multiplier
wow_hz         = ba.selectn(6, fmt_i, 0.38, 0.55, 0.75, 1.25, 1.40, 1.55);
flt_hz         = ba.selectn(6, fmt_i, 5.20, 6.35, 6.80, 7.20, 7.80, 8.40);
fmt_mod_scale  = ba.selectn(6, fmt_i, 0.65, 1.00, 1.20, 1.45, 1.80, 1.95);

// Format-scaled oxide tape hiss ceiling
fmt_hiss_max   = ba.selectn(6, fmt_i, 0.0040, 0.0060, 0.0140, 0.0500, 0.1100, 0.1600);
fmt_hiss_lvl   = fmt_hiss_max * hiss_kn * hiss_kn;

// Narrow-track stereo crosstalk & R azimuth skew (active on linear VHS)
fmt_xtalk      = ba.if(fmt_i == 5, 1.0, 0.0);

// ---- 1. Physical AC Bias Parameters & 4x-Oversampled Jiles-Atherton Hysteresis ----
// Constants from J. Chowdhury (DAFx-19 / CHOW Tape Model):
//   - Fixed coercivity/pinning k = 0.47875, inter-domain coupling alpha = 0.0016
//   - Reversibility c increases with Bias (low Bias = wide irreversible loop & natural
//     magnetic zero-crossing deadzone; high Bias = linearized reversible curve + HF self-erasure)
over_bias  = max(0.0, bias - 0.5) * 2.0;   // 0 for Bias<=50, 1 at Bias=100

ja_a       = fmt_a0 - fmt_a_drv * drive;
ja_inv_a   = 1.0 / ja_a;
ja_k       = 0.47875;
ja_c       = 0.05 + 0.85 * sqrt(bias);
ja_1mc     = 1.0 - ja_c;
ja_inv_k   = 1.0 / max(0.04, ja_1mc * ja_k);
ja_c_inv_a = ja_c * ja_inv_a;

// 4x oversampled midpoint hysteresis via compile-time-inlined `zm_ja_hyst_step`:
//   - Linearly interpolates h' -> h into 4 quarter-steps (0.25, 0.50, 0.75, 1.00)
//   - Runs 4 Jiles-Atherton hysteresis sub-steps (75.6 ms DC leak across 4x rate)
//   - Applies 4x C^1 cubic soft flux ceiling and pair-averages 4x -> 2x (y0, y1)
ja_leak = 1.0 - ema_ms(4.0 * 75.6);

ja_step_4x(h_prev, h_curr, m_prev) = m3, y0, y1
    with {
        stp = 0.25 * (h_curr - h_prev);
        h0  = h_prev + stp;
        h1  = h_prev + 2.0 * stp;
        h2  = h_curr - stp;
        m0  = zm_ja_hyst_step(m_prev, h_prev, h0,     ja_inv_a, ja_c_inv_a, ja_1mc, ja_inv_k, ja_leak);
        m1  = zm_ja_hyst_step(m0,     h0,     h1,     ja_inv_a, ja_c_inv_a, ja_1mc, ja_inv_k, ja_leak);
        m2  = zm_ja_hyst_step(m1,     h1,     h2,     ja_inv_a, ja_c_inv_a, ja_1mc, ja_inv_k, ja_leak);
        m3  = zm_ja_hyst_step(m2,     h2,     h_curr, ja_inv_a, ja_c_inv_a, ja_1mc, ja_inv_k, ja_leak);
        y0  = 0.5 * (zm_soft_clip(1.45 * m0) + zm_soft_clip(1.45 * m1));
        y1  = 0.5 * (zm_soft_clip(1.45 * m2) + zm_soft_clip(1.45 * m3));
    };

// ---- 2. 2-Branch Polyphase Elliptic Halfband IIR Decimator (88.2 kHz -> 44.1 kHz) ----
// 0.00 dB passband ripple <=18 kHz, -36..-47 dB stopband attenuation across 27..44.1 kHz.
hb_decimate_2x(y0, y1) = 0.5 * (zm_allpass1(0.236471, y1) + zm_allpass1(0.714542, y0));

tape_sat_4x(h) = (ja_step_4x(h', h) ~ _) : (!, _, _) : hb_decimate_2x;

// ---- 3. Format-Voiced Pre/De-Emphasis, Modulation Noise & Playhead Loss ----
lp1(a, x)   = si.smooth(1.0 - a, x);
dc_block(x) = x - si.smooth(fmt_dc_p, x);
pre_emph(x) = x + (fmt_pre_base + fmt_pre_tone * tone) * (x - lp1(fmt_pre_a, x));
// Over-bias increases HF self-erasure smoothly in de-emphasis
de_emph(x)  = x - (fmt_de_base + 0.12 * over_bias - 0.32 * tone) * (x - lp1(fmt_de_a, x));

// Dynamic 3-tap symmetric FIR playhead gap/spacing loss (modulated by flutter/drift for FM-to-AM dropouts)
fir_h1_base = min(0.42, fmt_fir_max * (1.0 - fmt_fir_tscale * tone) + 0.065 * over_bias);
playhead_fir_dyn(h1, x) = h1 * (x + x'') + (1.0 - 2.0 * h1) * x';

// Cassette/tape HF bandwidth ceiling (exact pass-through on 30IPS/REEL where fmt_bw_lp_a == 1.0)
bw_ceiling(x) = lp1(fmt_bw_lp_a, x);

// Format-tuned head-bump biquad resonator with dynamic reproduce-head / output-transformer
// soft-knee saturation on the resonant low-end body (keeps pushed 40-125 Hz fat & glued
// without adding 1x HF cubic aliasing to highs).
head_bump_sat(x) = x + zm_soft_clip(hb_res * 0.90) * 1.1111111
    with {
        hb_res = (bump * hb_gain) * fi.svf.bp(fmt_hb_hz, fmt_hb_q, x);
    };

// Asymmetric attack/release envelope follower (0 trig, 1 state word)
env_ar(att, rel, x) = (step(abs(x)) ~ _)
    with {
        step(v, prev) = prev + ba.if(v > prev, att, rel) * (v - prev);
    };

// Stereo-decorrelated band-limited oxide noise & Brownian transport drift
n_raw         = no.noise;
n_raw_r       = (n_raw * 17.317) - float(int(n_raw * 17.317));
alpha_hiss    = ema_hz(3823.0);
alpha_drift   = ema_hz(3.16);
// Warmer oxide grain profile (injected pre-dc_block so dc_block removes sub-LF, 1 state word/ch)
hiss_shape(n) = lp1(alpha_hiss, n);

// Heavily low-passed Brownian pinch-roller drift (2 state words total)
drift_l       = aa.clip(-1.0, 1.0, lp1(alpha_drift, n_raw) * 32.0);
drift_r       = aa.clip(-1.0, 1.0, lp1(alpha_drift, n_raw_r) * 32.0);

// ---- 4. Organic Wow, Flutter, Brownian Drift, Capstan Drag & FM-to-AM Dropouts ----
wow_l     = zm_osc(wow_hz);
wow_r     = zm_oscp(wow_hz, 1.5707963);
flt_l     = zm_osc(flt_hz);
flt_r     = zm_oscp(flt_hz, 2.0943951);

// 1.270 ms peak wow/flutter excursion (56.0 samples @ 44.1 kHz)
mod_depth = flutter * flutter * (0.001 * 1.270 * SR) * fmt_mod_scale;
// FM-to-AM spacing-loss coupling: subtle HF shimmer/dropouts synchronized with flutter & drift
drop_l    = max(0.0, 0.55 * flt_l + 0.45 * drift_l) * flutter * 0.095;
drop_r    = max(0.0, 0.55 * flt_r + 0.45 * drift_r) * flutter * 0.095;
fir_h1_l  = min(0.45, fir_h1_base + drop_l);
fir_h1_r  = min(0.45, fir_h1_base + drop_r);

// ---- 4b. Discrete FET / Input-Transformer Preamp "Bloom" ----
// Smooth C^infty 2nd-harmonic warmth across all formats (linear at Drive=0; stack DAT Desk in front for op-amp grit)
pre_stage(x) = ((u_b + 0.08 * drive * u_b * u_b) / (1.0 + 0.12 * drive * u_b * u_b)) / (1.0 + 0.82 * drive)
    with {
        u_b = x * (1.0 + 0.85 * drive);
    };

// Narrow-track VHS stereo crosstalk + subtle R azimuth skew (SR-scaled 0.0227 ms derivative)
xtalk_vhs(l, r) = yL, yR
    with {
        dt_sc = 0.001 * 0.02268 * SR;
        hpL   = (l - l') * dt_sc;
        hpR   = (r - r') * dt_sc;
        r_az  = r + fmt_xtalk * 0.35 * (r' - r) * dt_sc;
        yL    = l    + fmt_xtalk * (0.06 * r_az + 0.08 * hpR);
        yR    = r_az + fmt_xtalk * (0.06 * l    + 0.08 * hpL);
    };

// ---- 5. Complete Stereo Tape Channel (Sweet-Spot Auto-Gain & Parallel Mix) ----
in_gain   = (1.10 + 2.10 * drive + 3.40 * drive * drive * drive) * fmt_drv_scale;
// Moderated DC asymmetry so high Bias thickens rather than hard-clipping one side early
dc_asym   = 0.095 * bias * (0.35 + 0.65 * drive) * fmt_asym;
// Sweet-spot makeup: calibrated for unity [OK] at default Drive=50 & gently rising (+1.5..+2 dB) across Drive 0..100
makeup    = (2.15 / (1.0 + 1.95 * drive + 5.15 * drive * drive)) * fmt_trim;

tape_ch(hiss, h1_mod, d_mod, x) = x
    : pre_stage
    : pre_emph
    : *(in_gain)
    : +(dc_asym)
    : tape_sat_4x
    : +(hiss)
    : dc_block
    : de_emph
    : playhead_fir_dyn(h1_mod)
    : bw_ceiling
    : head_bump_sat
    : zm_fdelay3(d_mod);

process(l, r) = (l, r) <: (
        ((zm_delay(dry_dly) : zm_allpass1(0.236471)), (zm_delay(dry_dly) : zm_allpass1(0.236471))),
        ((tape_ch(hiss_l, fir_h1_l, d_l), tape_ch(hiss_r, fir_h1_r, d_r))
            : xtalk_vhs
            : (*(makeup), *(makeup)))
    ) : mix_st
    with {
        // Bass-weighted capstan drag (252 Hz LPF, 2.8 ms attack, 37.8 ms release) & modulation-noise envelope
        alpha_bass = ema_hz(252.0);
        att_drag   = ema_ms(2.8);
        rel_drag   = ema_ms(37.8);
        bass_in    = lp1(alpha_bass, 0.5 * (l + r));
        drag_env   = env_ar(att_drag, rel_drag, bass_in);
        drag_ms    = drag_env * (0.0567 + 0.3175 * drive) * flutter * (0.35 + 0.65 * flutter) * fmt_mod_scale;
        drag_samps = 0.001 * drag_ms * SR;

        // Signal-modulated oxide hiss (modulation noise: +-18% grain riding on loud notes)
        hiss_env   = 0.82 + 0.48 * min(1.0, drag_env * 2.8);
        hiss_l     = hiss_shape(n_raw)   * fmt_hiss_lvl * hiss_env;
        hiss_r     = hiss_shape(n_raw_r) * fmt_hiss_lvl * hiss_env;

        // Organic stereo transport delay: 2.812 ms center (124 samples @ 44.1 kHz; +1 sample in dry_dly for playhead FIR)
        base_dly = 0.001 * 2.8118 * SR;
        min_dly  = 0.001 * 0.0907 * SR;
        max_dly  = 0.001 * 5.6236 * SR;
        dry_dly  = int(floor(base_dly + 0.5)) + 1;
        d_l = aa.clip(min_dly, max_dly, base_dly + mod_depth * (0.55 * wow_l + 0.23 * flt_l + 0.22 * drift_l) + drag_samps);
        d_r = aa.clip(min_dly, max_dly, base_dly + mod_depth * (0.55 * wow_r + 0.23 * flt_r + 0.22 * drift_r) + drag_samps);

        mix_st(dl, dr, wl, wr) = (dl + mix * (wl - dl)) * level, (dr + mix * (wr - dr)) * level;
    };
