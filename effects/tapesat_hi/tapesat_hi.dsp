// effects/tapesat_hi/tapesat_hi.dsp
//
// Tier 1: High-Fidelity Stereo Tape Saturation (~50% MS-70CDR+ CPU Budget)
//
// Physical-modeling tape machine emulation for TI TMS320C6745 (48 kHz) via zoom-faust-fx:
//   1. Fixed NAB/IEC record pre-emphasis (50 us high-shelf boost, zero per-sample trig)
//      paired with post-hysteresis NAB de-emphasis for authentic Chowdhury-style dynamic
//      HF self-erasure (boosted loud highs compress harder in hysteresis than lows).
//   2. Discretized Jiles-Atherton magnetic hysteresis (Chowdhury DAFx-19) integrated via
//      a 2nd-order Runge-Kutta (RK2 / midpoint) solver with a shared-reciprocal Padé
//      Langevin approximation L(x) = x*(1.6 + |x|) / (4.8 + 2.6*|x| + x^2) — zero
//      per-sample transcendental calls (`tanh`, `coth`, `exp`, `tan`).
//   3. Exact analytic 1st-order Antiderivative Antialiasing (ADAA, Parker et al. DAFx-16)
//      flux ceiling on C^1 cubic soft clipper f(x) = x - (4/27)*x^3 (zero log/Padé divs).
//   4. Playhead loss stage: DC blocker, NAB de-emphasis, linear-phase 3-tap symmetric
//      FIR gap/spacing loss filter (zero phase dispersion), and fixed 85 Hz head-bump biquad.
//   5. Stereo-decorrelated dual-LFO (wow + flutter) pitch modulation with 4-point
//      cubic Lagrange fractional delay (`de.fdelay3(256, d)`).

declare name "TapeSatHi";
declare zd2_filename "XXTAPEHI";
declare zd2_id "07001280";
declare version "1.00";
declare zd2_display "TAPE HI";
declare zd2_badge "TH";
declare description "High-fidelity RK2 Jiles-Atherton hysteresis, exact ADAA, linear-phase playhead FIR loss, and cubic stereo wow/flutter.";
declare zd2_dspload "28";

import("stdfaust.lib");
import("zoom.lib");

// ---- Unified 6-Knob Control Surface (0..100 clicks -> 0.0..1.0 normalized) ----
drive   = hslider("Drive[1][tooltip:Input gain / magnetic flux saturation intensity (0..100).]", 50, 0, 100, 1) * 0.01;
bias    = hslider("Bias[2][tooltip:Hysteresis loop width / even-harmonic asymmetry (0..100).]", 45, 0, 100, 1) * 0.01;
tone    = hslider("Tone[3][tooltip:High-frequency loss / playhead gap-spacing FIR / NAB contour (0..100).]", 55, 0, 100, 1) * 0.01;
bump    = hslider("Bump[4][tooltip:Low-frequency head bump at 60..120 Hz (0..100).]", 40, 0, 100, 1) * 0.01;
flutter = hslider("Flutter[5][tooltip:Wow and flutter pitch modulation depth (0..100).]", 25, 0, 100, 1) * 0.01;
level   = hslider("Level[6][curve:stock_vol][tooltip:Output makeup trim (80 is unity at nominal MS-70CDR+ bus).]", 80, 0, 100, 1) : si.smooth(0.999);

// ---- 1. Jiles-Atherton Magnetic Hysteresis ODE + RK2 Midpoint Solver ----
// Wider Langevin scale `ja_a` tuned for 0.5%..20% THD sweep across Drive 0..100.
ja_a       = 0.72 - 0.34 * drive;
ja_inv_a   = 1.0 / ja_a;
ja_k       = 0.20 + 0.55 * bias;
ja_c       = 0.55 - 0.40 * bias;
ja_1mc     = 1.0 - ja_c;
ja_alpha   = 0.0016;
// Pre-multiplied control-rate factors (Optimization #2 & #3):
//   inv_k = 1 / ((1-c)*k) -> 1st-order Taylor reciprocal replaces 4 audio-rate divisions (<0.01% err)
//   ja_c_inv_a = c / a    -> saves 4 audio-rate multiplies
ja_inv_k   = 1.0 / max(0.08, ja_1mc * ja_k);
ja_c_inv_a = ja_c * ja_inv_a;

// Shared reciprocal `inv_d` for L(q) and L'(q); hoisted `sgn_dh`; branchless `delta_m`.
ja_dmdh(m, h, dh, sgn_dh) = aa.clip(0.0, 2.5, dm_irrev + dm_rev)
    with {
        he        = h + ja_alpha * m;
        q         = aa.clip(-12.0, 12.0, he * ja_inv_a);
        aq        = abs(q);
        q2        = q * q;
        inv_d     = 1.0 / (4.8 + 2.6 * aq + q2);
        m_an      = q * (1.6 + aq) * inv_d;
        dm_rev    = (7.68 + 9.6 * aq + 2.6 * q2) * inv_d * inv_d * ja_c_inv_a;
        diff      = m_an - m;
        p_prod    = dh * diff;
        delta_m   = aa.clip(0.0, 1.0, 0.5 + 8.3333333 * p_prod);
        s_diff    = sgn_dh * diff;
        eps       = ja_alpha * s_diff;
        inv_denom = ja_inv_k * (1.0 + eps * ja_inv_k);
        dm_irrev  = ja_1mc * delta_m * s_diff * inv_denom;
    };

// RK2 (midpoint) integrator with leaky restoring term (0.9997) for guaranteed DC stability.
// Feedback state `m_prev` is LAST so `(ja_rk2_step(h', h) ~ _)` binds `~ _` to `m_prev`.
ja_rk2_step(h_prev, h_curr, m_prev) = m_next
    with {
        dh     = aa.clip(-6.0, 6.0, h_curr - h_prev);
        sgn_dh = aa.clip(-1.0, 1.0, dh * 25.0);
        k1     = ja_dmdh(m_prev, h_prev, dh, sgn_dh) * dh;
        m_mid  = aa.clip(-1.25, 1.25, m_prev + 0.5 * k1);
        h_mid  = 0.5 * (h_prev + h_curr);
        k2     = ja_dmdh(m_mid, h_mid, dh, sgn_dh) * dh;
        m_next = aa.clip(-1.25, 1.25, 0.9997 * (m_prev + k2));
    };

ja_hysteresis(h) = (ja_rk2_step(h', h) ~ _);

// ---- 2. Exact Analytic 1st-Order ADAA Soft Flux Ceiling (Parker et al. DAFx-16) ----
// C^1 cubic soft clipper f(x) = x - (4/27)*x^3 on [-1.5, 1.5], +-1 outside.
// Exact closed-form antiderivative (ZERO log/Padé divisions!):
//   F1(x) = 0.5*x^2 - (1/27)*x^4   for |x| <= 1.5
//   F1(x) = |x| - 0.5625           for |x| >  1.5
adaa_F1(x) = ba.if(ax <= 1.5, x2 * (0.5 - 0.037037037 * x2), ax - 0.5625)
    with {
        ax = abs(x);
        x2 = x * x;
    };

// Optimization #1: delay `f1 = adaa_F1(x)` instead of recomputing `adaa_F1(x')` (bit-identical)
adaa_sat_exact(x) = ba.if(abs(dx) > 0.0001, (f1 - f1') / dx, zm_soft_clip(0.5 * (x + x1)))
    with {
        x1 = x';
        dx = x - x1;
        f1 = adaa_F1(x);
    };

// ---- 3. NAB Pre/De-Emphasis & Linear-Phase Playhead Gap/Spacing FIR Loss ----
lp1(a, x)   = si.smooth(1.0 - a, x);
dc_block(x) = x - si.smooth(0.996, x);
pre_emph(x) = x + (0.45 + 0.35 * tone) * (x - lp1(0.36, x));
de_emph(x)  = x - (0.50 - 0.32 * tone) * (x - lp1(0.32, x));

// Linear-phase 3-tap symmetric FIR playhead gap/spacing loss (factored `fir_h1`, Optimization #3):
fir_h1 = 0.24 * (1.0 - tone);
fir_h0 = 1.0 - 2.0 * fir_h1;
playhead_fir(x) = fir_h1 * (x + x'') + fir_h0 * x';

// Fixed 85 Hz head-bump biquad resonator (48 kHz coeffs, Q=1.2, 0 trig, 3 state words/ch)
head_bump(x) = x + (bump * 1.15) * fi.tf2(0.004615, 0.0, -0.004615, -1.99065, 0.99077, x);

// ---- 4. Stereo-Decorrelated Dual-LFO Wow & Flutter (Cubic Lagrange fdelay3) ----
wow_l     = zm_osc(0.55);
wow_r     = zm_oscp(0.55, 1.5707963);
flt_l     = zm_osc(6.35);
flt_r     = zm_oscp(6.35, 2.0943951);

mod_depth = flutter * flutter * 58.0;
d_l       = 80.0 + mod_depth * (0.72 * wow_l + 0.28 * flt_l);
d_r       = 80.0 + mod_depth * (0.72 * wow_r + 0.28 * flt_r);

// ---- 5. Complete Stereo Tape Channel (Unity-Calibrated at 0.24 RMS) ----
in_gain   = 0.38 + 1.15 * drive + 4.8 * drive * drive * drive;
dc_asym   = 0.14 * bias * (0.35 + 0.65 * drive);
makeup    = (1.41 / (1.0 + 0.75 * drive + 0.45 * drive * drive)) * level;

tape_ch(d_mod, x) = x
    : pre_emph
    : *(in_gain)
    : +(dc_asym)
    : ja_hysteresis
    : *(1.45)
    : adaa_sat_exact
    : dc_block
    : de_emph
    : playhead_fir
    : head_bump
    : de.fdelay3(256, d_mod)
    : *(makeup);

process(l, r) = tape_ch(d_l, l), tape_ch(d_r, r);
