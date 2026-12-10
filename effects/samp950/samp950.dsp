// effects/samp950/samp950.dsp
//
// Samp 950 — Lo-Fi 12-Bit Hardware Sampler (Akai S950 / SP-1200 / MPC60 inspired)
// Models the classic 1988-1992 12-bit hardware sampler signal chain:
//   1. Hot analog input preamp stage (`Drive`) with subtle 100 Hz body punch
//      and smooth asymmetric op-amp saturation ("record hot at 12-bit").
//   2. Variable sampler voice clock (`Rate`: 7.5..48 kHz) with ZOH aliasing
//      and authentic 12-bit linear/companded DAC quantization (`Bits`: 16 -> 6 bit)
//      plus subtle zero-crossing DAC nonlinearity (exact 0 on silence).
//   3. Iconic resonant analog output low-pass filter (`Filter`: 180 Hz..18 kHz,
//      `Res`: warm self-saturated ZDF SVF resonance).
//   4. 4 hardware voicings (`950`, `1200`, `M60`, `RAW`) + parallel `Mix`.

declare name "Samp 950";
declare zd2_name "Samp 950";
declare zd2_filename "XXSMP950";
declare zd2_id "07001430";
declare version "1.00";
declare zd2_display "SAMP 950";
declare zd2_badge "95";
declare description "Lo-fi 12-bit hardware sampler inspired by the Akai S950, E-mu SP-1200, and MPC60: hot analog input preamp, 7.5-48 kHz variable clock, 12-bit DAC quantization, and resonant analog output low-pass filter.";
declare zd2_dspload "22";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 8-Knob Layout (2 Pages x 4 Knobs) ---
// Page 1: Sampler Input & 12-Bit Clock/DAC
mode_sel = hslider("[0]Mode[values:950|1200|M60|RAW][tooltip:Hardware sampler voicing (950=Akai S950, 1200=E-mu SP-1200, M60=MPC60/S900 punch, RAW=open 12-bit DAC).]", 0, 0, 3, 1);
rate_khz = hslider("[1]Rate[unit:kHz][tooltip:Variable sampler voice clock / bandwidth (7.5 kHz dusty jungle crunch to 48 kHz crisp 12-bit).]", 24, 7.5, 48, 0.5):si.smoo;
bits_knob = hslider("[2]Bits[style:knob][tooltip:DAC bit-depth & 12-bit companding grit (0 = 16-bit clean, 50 = authentic 12-bit S950, 100 = 6-bit crunch).]", 50, 0, 100, 1)*0.01:si.smoo;
drv_knob = hslider("[3]Drive[style:knob][tooltip:Hot analog sampler input preamp saturation (0 = clean, 35 = classic hot 12-bit record, 100 = slammed).]", 35, 0, 100, 1)*0.01:si.smoo;

// Page 2: Iconic S950 Resonant Analog LPF + Mix
filt_hz = hslider("[4]Filter[unit:Hz][tooltip:Iconic S950 / SSM2044 resonant analog output low-pass filter (180..18000 Hz).]", 11500, 180, 18000, 10):si.smoo;
res_knob = hslider("[5]Res[style:knob][tooltip:Warm self-saturated analog filter resonance (0 = flat Butterworth, 100 = singing S950/SSM2044 sweep).]", 22, 0, 100, 1)*0.01:si.smoo;
mix_knob = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full vintage sampler).]", 100, 0, 100, 1)*0.01:si.smoo;
level_knob = hslider("[7]Level[style:knob][curve:stock_vol][tooltip:Master output trim (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Hardware Voicing Tables ---
sel4(m, v0, v1, v2, v3) = ba.if(m<0.5, v0, ba.if(m<1.5, v1, ba.if(m<2.5, v2, v3)));

// Mode tweaks: S950 (balanced 12-bit + warm 100 Hz), SP12 (extra grit + steeper 3-pole),
// MPC (punchy mid-low snap), RAW (open digital output)
body_gain = sel4(mode_sel, 0.16, 0.10, 0.24, 0.00);
is_sp12 = ba.if((mode_sel>0.5)&(mode_sel<1.5), 1.0, 0.0);
is_raw = ba.if(mode_sel>2.5, 1.0, 0.0);
clk_mul = sel4(mode_sel, 1.00, 0.88, 1.08, 1.00);
dnl_amt = sel4(mode_sel, 0.0020, 0.0042, 0.0018, 0.0012);

// SR-relative voice clock phase step
clk_step = aa.clip(0.05, 1.0, (rate_khz*1000.0*clk_mul)/SR);

// Input preamp drive & unity-calibrated compensation (true 0 dB unity across Drive sweep)
pre_gain = 1.0+drv_knob*(2.4+5.6*drv_knob);
pre_comp = 1.0/(1.0+drv_knob*(2.20+2.10*drv_knob));

// Bit-depth quantizer levels: 0->4096 (clean), 50->180 (crunchy 12-bit at 0.25 RMS), 100->20 (6-bit)
q_levels = max(18.0, 4096.0*pow(0.0044, bits_knob));

// ZDF SVF analog LPF coefficients (SR-relative, clamped safely below Nyquist)
fc_clamped = aa.clip(180.0, 0.43*SR, filt_hz);
svf_g = tan(PI*fc_clamped/SR);
// Resonance damping k: 1.414 (Butterworth) down to 0.14 (singing warm self-saturated resonance)
svf_k = max(0.14, 1.414-1.274*sqrt(res_knob));
svf_a1 = 1.0/(1.0+svf_g*(svf_g+svf_k));
svf_a2 = svf_g*svf_a1;
svf_a3 = svf_g*svf_a2;

// Extra SP-1200 SSM2044 post-pole (adds 3rd-pole warmth when SP12 mode selected)
alpha_sp = 1.0-exp(-2.0*PI*min(fc_clamped*1.18, 0.44*SR)/SR);

// --- SR-Relative Utility Filters ---
alpha_hpf = 1.0-exp(-2.0*PI*22.0/SR);
alpha_dc = 1.0-exp(-2.0*PI*6.0/SR);
alpha_body = 1.0-exp(-2.0*PI*115.0/SR);

input_hpf(x) = x-((alpha_hpf*x):(+~*(1.0-alpha_hpf)));
dc_block(x) = x-((alpha_dc*x):(+~*(1.0-alpha_dc)));
lp1(a, x) = x:*(a):+~*(1.0-a);

// --- 1. Hot Analog Sampler Input Preamp ---
// Smooth Padé-like asymmetric op-amp clipper (warm 2nd+3rd harmonics, zero harsh fizz)
soft_sat(x) = xc*(1.0-0.148148*xc*xc)
    with {
        xa = x+0.06*drv_knob*x*x;
        xc = aa.clip(-1.5, 1.5, xa);
    };

analog_preamp(x) = soft_sat((x+body_gain*lp1(alpha_body, x))*pre_gain)*pre_comp;

// --- 2. Variable-Clock ZOH + 12-Bit Companded DAC Quantizer ---
sampler_dac(x) = (step(x)~(_, _)):!, !, _
    with {
        step(u, ph, hold) = next_ph, next_hold, next_hold
            with {
                ph_sum = ph+clk_step;
                tk = ba.if(ph_sum>=1.0, 1.0, 0.0);
                next_ph = ba.if(clk_step>=0.999, 0.0, ph_sum-floor(ph_sum));

                // Exact 0 on silence (zero idle buzz!)
                u_c = aa.clip(-1.05, 1.05, u);
                // Mild mu-law-like 12-bit companding curve for authentic S950 quiet-tail punch
                s_u = ba.if(u_c>=0.0, 1.0, -1.0);
                a_u = abs(u_c);
                q_in = ba.if(bits_knob<0.01,
                    u_c,
                    s_u*floor(a_u*q_levels+0.5)/q_levels);
                // Subtle zero-crossing DAC nonlinearity (gated off on silence)
                dnl = ba.if(a_u>1.0e-4, s_u*dnl_amt*bits_knob, 0.0);
                q_out = ba.if(a_u<1.0e-5, 0.0, q_in+dnl);

                next_hold = ba.if((tk>0.5)|(clk_step>=0.999), q_out, hold);
            };
    };

// --- 3. Iconic Akai S950 / SSM2044 Resonant ZDF SVF Analog LPF ---
// Gentle saturation inside the feedback path keeps high resonance warm & musical.
s950_filter(x) = ba.if(is_raw>0.5, x, out_f)
    with {
        svf_out = (svf_step(x)~(_, _)):!, !, _
            with {
                svf_step(u, ic1, ic2) = next_ic1, next_ic2, v2
                    with {
                        v3 = u-ic2;
                        v1 = svf_a1*ic1+svf_a2*v3;
                        v2 = ic2+svf_a2*ic1+svf_a3*v3;
                        // Warm analog op-amp soft limit on resonant peak
                        v1_sat = aa.clip(-1.35, 1.35, v1);
                        v1_nl = v1_sat*(1.0-0.11*v1_sat*v1_sat);
                        next_ic1 = 2.0*v1_nl-ic1;
                        next_ic2 = 2.0*v2-ic2;
                    };
            };
        sp_post = lp1(alpha_sp, svf_out);
        out_f = svf_out+is_sp12*(sp_post-svf_out);
    };

// --- Per-Channel S950 Processor ---
s950_ch(x) = x:input_hpf:analog_preamp:sampler_dac:s950_filter:dc_block:*(1.02*level_knob):aa.clip(-0.98, 0.98);

process(xL, xR) = (outL, outR)
    with {
        wetL = s950_ch(xL);
        wetR = s950_ch(xR);
        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
