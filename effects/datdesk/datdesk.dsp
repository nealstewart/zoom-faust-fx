// effects/datdesk/datdesk.dsp
//
// 1990s Detroit Live-to-DAT Chain: Tascam 424/M-Series Channel Strip ->
// Early 1990s DAT Front-End (Sony TCD-D7 / Panasonic SV-3700) implemented in FAUST
//
// DSP Architecture:
//   1. Input 20 Hz sub-preserving HPF (`fi.highpass(1, 20.0)`), shared +/-12V PSU
//      rail sag (`an.amp_follower_ud(0.004, 0.080)`), and subtle additive -10 dBV
//      preamp noise floor.
//   2. 4x Oversampled (176.4 kHz) Tascam uPC4570/NJM4565 Preamp Overdrive with
//      coupling-capacitor bias shift and `[1, 3, 3, 1]/8` sinc^3 decimation.
//   3. Pre-Bus Tascam Active 3-Band EQ (100 Hz Low shelf, 1.5 kHz Mid bell,
//      10 kHz High shelf, +/-12 dB) + subtle high-passed stereo PCB crosstalk.
//      Because EQ sits before the DAT stage, Low/Mid boosts slam the DAT input
//      op-amps and 0 dBFS ADC ceiling.
//   4. 4x Oversampled DAT Input Buffer Op-Amp: linear and tight up to ~72% of
//      rail, then a stiff, slightly glassy knee right below 0 dBFS (no tape mush),
//      allowing hottest peaks to push past +/-1.0 into the ADC ceiling.
//   5. Steep 4th-order Chebyshev-style Analog Anti-Aliasing Filter (~18.2 kHz)
//      introducing subtle top-end phase ringing without tape dulling.
//   6. Native-rate (non-oversampled) Early 16-Bit ADC Stage: exact hard 0 dBFS
//      digital splinter (`aa.clip(-1, 1)`), subtle zero-crossing DNL, 15-16 bit
//      ENOB quantization without shaped dither, and subtle DA/AD clock jitter.
//
declare name "DAT Desk";
declare zd2_filename "XXDATDSK";
declare zd2_id "070012c0";
declare version "1.00";
declare zd2_display "DAT DESK";
declare zd2_badge "DT";
declare description "Inspired by the 1990s Detroit live-to-DAT mixer-overdrive workflow: Tascam 424/M-series channel strip into a 1990s DAT front-end (op-amp buffer, steep AA filter, and hard 0 dBFS 16-bit ADC ceiling).";
declare zd2_dspload "67";

import("stdfaust.lib");

// ---- 7 Knobs (raw block-rate values; linear gains smoothed after pow/div) ----
trim_raw   = hslider("Trim[1][tooltip:Tascam -10 dBV preamp Trim overload (0 = clean strip, 100 = thick uPC4570/4565 crunch).]", 20, 0, 100, 1) * 0.01;
low_raw    = hslider("Low[2][tooltip:100 Hz Tascam Baxandall Low shelf pre-DAT (50 = flat, +/-12 dB).]", 50, 0, 100, 1) * 0.01;
mid_raw    = hslider("Mid[3][tooltip:1.5 kHz Tascam Mid bell pre-DAT (50 = flat, +/-12 dB).]", 55, 0, 100, 1) * 0.01;
high_raw   = hslider("High[4][tooltip:10 kHz Tascam Baxandall High shelf pre-DAT (50 = flat, +/-12 dB).]", 50, 0, 100, 1) * 0.01;
dat_raw    = hslider("DAT[5][tooltip:1990s DAT Rec Level into tight input op-amp buffer, steep AA filter, and hard 0 dBFS 16-bit ADC ceiling.]", 50, 0, 100, 1) * 0.01;
mix_raw    = hslider("Mix[6][tooltip:Parallel dry/wet blend (100 = full Tascam + DAT chain).]", 100, 0, 100, 1) * 0.01;
level_raw  = hslider("Level[7][curve:stock_vol][tooltip:Master output trim (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1);

// ---- Control-Rate Derived Parameters (hoisted out of per-sample loop) ----
pre_gain   = (1.0 + 3.0 * trim_raw + 15.0 * trim_raw * trim_raw * trim_raw) : si.smoo;
pre_asym   = 0.24 * trim_raw;
pre_bias   = 0.045 * trim_raw;
pre_hiss   = 0.000008 + 0.000045 * trim_raw * trim_raw;

low_g      = (ba.db2linear((low_raw  - 0.5) * 24.0) - 1.0) : si.smoo;
mid_db     = (mid_raw  - 0.5) * 24.0;
high_g     = (ba.db2linear((high_raw - 0.5) * 24.0) - 1.0) : si.smoo;

dat_gain   = (0.65 + 1.35 * dat_raw + 2.6 * dat_raw * dat_raw) : si.smoo;
dnl_amt    = 0.00035 * dat_raw * dat_raw;
q_steps    = 32768.0 - 16384.0 * dat_raw;   // 16-bit -> ~15-bit ENOB (block-rate)
q_inv      = 1.0 / q_steps;
jit_depth  = 0.032 * dat_raw;

// Gain compensation so Level=80 tracks unity across Trim and DAT
pre_comp   = 1.0 / (1.0 + 0.55 * trim_raw + 0.75 * trim_raw * trim_raw);
dat_comp   = 1.0 / (0.72 + 0.55 * dat_raw + 0.35 * dat_raw * dat_raw);
wet_gain   = (0.44 * pre_comp * dat_comp * level_raw * mix_raw) : si.smoo;
dry_gain   = 1.0 - mix_raw;

// SR-relative time constants (ms) & filter cutoffs (Hz)
SR          = ma.SR;
PI          = ma.PI;
cap_decay   = exp(-1.0 / (0.001 * 10.3 * SR));
cap_charge  = 1.0 - exp(-1.0 / (0.001 * 6.0 * SR));
pole_10hz   = exp(-2.0 * PI * 10.0 / SR);
pole_20hz   = exp(-2.0 * PI * 20.0 / SR);
pole_90hz   = exp(-2.0 * PI * 90.0 / SR);
pole_100hz  = exp(-2.0 * PI * 100.0 / SR);
pole_10khz  = exp(-2.0 * PI * 10000.0 / SR);

// ---- Stage 1: 4x Oversampled Tascam -10 dBV Preamp + Coupling Cap ----
tascam_clip(x, asym, pos_lim, neg_lim) =
    aa.clip(neg_lim, pos_lim, xc * (1.28 - 0.17 * xc * xc))
    with {
        xw = x + asym * x * abs(x);
        xc = aa.clip(-1.55, 1.55, xw);
    };

tascam_cap_step(p_in, t_in, pos_lim, neg_lim, cap) = next_cap, wet4
    with {
        stp      = 0.25 * (t_in - p_in);
        b        = pre_bias - cap;
        c0       = tascam_clip(p_in + stp + b,       pre_asym, pos_lim, neg_lim);
        c1       = tascam_clip(p_in + 2.0 * stp + b, pre_asym, pos_lim, neg_lim);
        c2       = tascam_clip(t_in - stp + b,       pre_asym, pos_lim, neg_lim);
        u3       = t_in + b;
        c3       = tascam_clip(u3,                   pre_asym, pos_lim, neg_lim);
        wet4     = 0.125 * (c0 + 3.0 * (c1 + c2) + c3);
        i_cap    = aa.clip(-1.4, 1.4, u3 - c3);
        next_cap = aa.clip(-0.22, 0.22, cap_decay * cap + cap_charge * i_cap);
    };

// 1-pole HPF helper (1 state word per channel, zero extra delay words)
hp1(p, x) = x - si.smooth(p, x);

tascam_pre(x, pos_lim, neg_lim) =
    ((tascam_cap_step(x', x, pos_lim, neg_lim) ~ _) : !, _) : hp1(pole_10hz);

// ---- Stage 2: Pre-Bus Tascam Active 3-Band EQ (100 Hz / 1.5 kHz / 10 kHz) ----
// 1st-order Baxandall shelves (+/-12 dB, 1-pole for compact C674x state) + SVF Mid bell (+/-12 dB)
tascam_low(y)  = y + low_g  * si.smooth(pole_100hz, y);
tascam_high(y) = y + high_g * hp1(pole_10khz, y);
tascam_eq(y)   = y : tascam_low : fi.svf.bell(1500.0, 1.10, mid_db) : tascam_high;

// ---- Stage 3: 4x Oversampled DAT Input Buffer Op-Amp (Tight, Glassy Knee) ----
// Stays linear up to |u| <= 0.72, then compresses with a C2-smooth cubic knee
// toward +/-1.14 (branchless & division-free for fast C674x scheduling) so
// moderate DAT adds tight op-amp sheen while hot peaks cross +/-1.0 and
// splinter cleanly at the native-rate 0 dBFS ADC ceiling.
dat_opamp_sample(u) = c + e * (1.0 - 0.7936508 * ae + 0.2099605 * e * e)
    with {
        c  = aa.clip(-0.72, 0.72, u);
        e  = aa.clip(-1.26, 1.26, u - c);
        ae = abs(e);
    };

dat_opamp_4x(x) = 0.125 * (c0 + 3.0 * (c1 + c2) + c3)
    with {
        px  = x';
        stp = 0.25 * (x - px);
        c0  = dat_opamp_sample(px + stp);
        c1  = dat_opamp_sample(px + 2.0 * stp);
        c2  = dat_opamp_sample(x - stp);
        c3  = dat_opamp_sample(x);
    };

// ---- Stage 4: Steep Early-90s Analog Anti-Aliasing Filter (~19.2 kHz) ----
// 4th-order Chebyshev-like cascade: stays bright & flat through ~15-17 kHz
// (compensating sinc^3 droop) with subtle glassy phase ringing near 18-19 kHz
// and a steep drop into Nyquist.
dat_aa_filter(x) = x : fi.svf.lp(19200.0, 0.90) : fi.svf.lp(19600.0, 2.30);

// ---- Stage 5: Native-Rate Early 16-Bit ADC (0 dBFS Splinter + DNL + Jitter) ----
dat_adc(x, jit_noise) = y_jit
    with {
        // Exact sample-level 0 dBFS converter splinter (non-oversampled)
        y_clip = aa.clip(-1.0, 1.0, x);
        // Subtle early-converter zero-crossing DNL (cheap rational, 0 transcendentals)
        y_dnl  = y_clip + dnl_amt * (y_clip / (0.0025 + abs(y_clip)));
        // 15-16 bit uniform quantization without modern noise-shaped dither
        y_q    = floor(y_dnl * q_steps + 0.5) * q_inv;
        // Subtle analog-in DA/AD sample-clock jitter (0..0.032 samples, zero static HF loss)
        jit_a  = aa.clip(0.0, 0.06, abs(jit_depth * jit_noise));
        y_jit  = y_q + jit_a * (y_q' - y_q);
    };

// ---- Complete Stereo Tascam Desk -> 90s DAT Chain ----
process(xL, xR) = outL, outR
    with {
        // Shared noise source for preamp hiss & HF-differenced clock jitter
        nL       = no.noise;
        nR       = nL';
        jitL     = 0.5 * (nL - nR);
        jitR     = -jitL;

        // Input 20 Hz HPF (shared by dry & wet for phase-aligned Mix) + additive -10 dBV preamp noise
        in_hpL   = hp1(pole_20hz, xL);
        in_hpR   = hp1(pole_20hz, xR);
        hpL      = in_hpL + pre_hiss * nL;
        hpR      = in_hpR + pre_hiss * nR;

        // Match 10 Hz DC blocker + 1-sample sinc^3 decimation latency on the dry path
        dryL     = hp1(pole_10hz, in_hpL)';
        dryR     = hp1(pole_10hz, in_hpR)';

        // Shared +/-12V PSU rail sag (90 Hz sidechain HPF, 4 ms attack, 110 ms release)
        sc_L     = hp1(pole_90hz, hpL);
        sc_R     = hp1(pole_90hz, hpR);
        bus_pk   = max(abs(sc_L), abs(sc_R));
        sag_env  = an.amp_follower_ud(0.004, 0.110, bus_pk);
        pos_lim  = max(0.45, 0.86 * (1.0 - 0.16 * sag_env));
        neg_lim  = min(-0.45, -0.80 * (1.0 - 0.13 * sag_env));

        // Stage 1: Tascam preamp
        preL     = tascam_pre(hpL * pre_gain, pos_lim, neg_lim);
        preR     = tascam_pre(hpR * pre_gain, pos_lim, neg_lim);

        // Stage 2: Pre-bus Tascam 3-band EQ + subtle capacitive stereo PCB crosstalk
        eqL      = tascam_eq(preL);
        eqR      = tascam_eq(preR);
        xt_sc    = 0.001 * 0.02268 * SR;
        xtL      = 0.022 * (0.15 * eqR + 0.85 * (eqR - eqR') * xt_sc);
        xtR      = 0.022 * (0.15 * eqL + 0.85 * (eqL - eqL') * xt_sc);
        busL     = (eqL + xtL) * dat_gain;
        busR     = (eqR + xtR) * dat_gain;

        // Stages 3-5: DAT op-amp buffer -> steep AA filter -> 0 dBFS 16-bit ADC
        datL     = dat_adc(dat_aa_filter(dat_opamp_4x(busL)), jitL);
        datR     = dat_adc(dat_aa_filter(dat_opamp_4x(busR)), jitR);

        // Stage 6: Clean output makeup + phase-aligned parallel dry/wet blend
        outL     = dry_gain * dryL + wet_gain * datL;
        outR     = dry_gain * dryR + wet_gain * datR;
    };
