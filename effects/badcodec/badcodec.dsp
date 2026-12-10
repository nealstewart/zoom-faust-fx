// effects/badcodec/badcodec.dsp
//
// Bad Codec (Broken Series #6: Contact Disruptor x Failing Lossy Spectral Codec)
// 2000s Joint-Stereo MP3 / ATRAC / Bluetooth / VoIP perceptual codec breakdown:
//   1. Complementary 5-band subband filterbank (exact unity sum when clean:
//      <140 Hz sub anchor, 140-480 Hz, 480-1.4 kHz, 1.4-3.8 kHz, >3.8 kHz).
//   2. Joint-Stereo frame-clocked subband scale-factor quantization: coarse
//      bit-allocation steps per frame produce unmistakable underwater "MP3 birdies" & swish.
//   3. Bistable Packet-Loss Concealment (PLC): transients cause upper and mid
//      subbands to independently freeze, drop to zero (spectral Swiss-cheese),
//      or coarsen their quantization, then re-sync over Recov ms.
//   4. Protected <140 Hz sub-anchor so kicks stay grounded while the spectrum
//      dissolves into low-bitrate packet rot.

declare name "Bad Codec";
declare zd2_name "Bad Codec";
declare zd2_filename "XXBDCDEC";
declare zd2_id "07001420";
declare version "1.00";
declare zd2_display "BAD CDEC";
declare zd2_badge "BC";
declare description "Failing lossy spectral codec coupled with Contact Disruptor: 5-band complementary Joint-Stereo filterbank, frame-clocked scale-factor quantization, bistable packet-loss band freezing/drops, and <140 Hz sub anchor.";
declare zd2_dspload "26";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 8-Knob Broken Series Layout (2 Pages x 4 Knobs) ---
// Page 1: Lossy Perceptual Codec
rate_knob = hslider("[0]BitRt[style:knob][tooltip:Codec compression / bit-starvation (0 = 128 kbps shimmer, 100 = 16 kbps underwater chirp).]", 0.55, 0.0, 1.0, 0.001);
frame_knob = hslider("[1]Frame[style:knob][tooltip:Codec frame size (0 = 6 ms fast Bluetooth jitter, 100 = 45 ms choppy MDCT frame-freeze).]", 0.42, 0.0, 1.0, 0.001);
focus_knob = hslider("[2]Focus[style:knob][tooltip:Codec HF bandwidth ceiling & upper-band bit allocation (0 = narrow 3.8 kHz VoIP, 100 = full-band MP3).]", 0.62, 0.0, 1.0, 0.001);
shape_raw = hslider("[3]Fault[style:knob][tooltip:Packet-loss pattern from dense micro-dropouts (0) to sparse deep frame freezes (1).]", 0.40, 0.0, 1.0, 0.001);

// Page 2: Broken Packet-Loss Engine + Mix
sag_knob = hslider("[4]Sag[style:knob][tooltip:Coupled packet-loss band freeze, spectral dropout, and bit-starvation depth.]", 0.70, 0.0, 1.0, 0.001);
recov_raw = hslider("[5]Recov[style:knob][tooltip:Squared stream re-sync recovery time (2 ms micro-chirp to 400 ms frozen buffer).]", 0.35, 0.0, 1.0, 0.001);
mix_knob = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full broken codec, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);
level_knob = hslider("[7]Level[style:knob][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Broken Series Coefficients ---
rate_c = 0.42;
fc_lp = 4.0*pow(2000.0/4.0, rate_c);
alpha_lp = 1.0-exp(-2.0*PI*fc_lp/SR);
norm_lp = 0.58*sqrt((2.0-alpha_lp)/max(1.0e-6, alpha_lp));

tau_base_c = 0.35+0.25*min(1.0, shape_raw*2.0)+0.28*max(0.0, (shape_raw-0.5)*2.0);
tau_base = tau_base_c;
beta = 0.5+2.0*min(1.0, shape_raw*2.0)+7.5*max(0.0, (shape_raw-0.5)*2.0);
makeup_f = 1.0/max(0.12, 1.0-0.88*tau_base_c);

rec_ms = (2.0+18.0*shape_raw)+(380.0*(recov_raw*recov_raw));
rel_coeff = exp(-1.0/(0.001*rec_ms*SR));
sag_eff = sag_knob*(1.85-0.85*sag_knob);

// Codec frame rate: 220 Hz (4.5 ms) down to 15 Hz (66 ms), SR-relative
frame_hz = 220.0*pow(15.0/220.0, frame_knob);
frame_step = frame_hz/SR;

// Scale-factor window smoothing (~1.8 ms so frame transitions sound like MDCT windows)
alpha_win = 1.0-exp(-1.0/(0.0018*SR));

// Complementary 5-band crossover alphas (SR-relative)
a_b0 = 1.0-exp(-2.0*PI*140.0/SR);
a_b1 = 1.0-exp(-2.0*PI*480.0/SR);
a_b2 = 1.0-exp(-2.0*PI*1400.0/SR);
a_b3 = 1.0-exp(-2.0*PI*3800.0/SR);

// HF bandwidth ceiling (Focus: 0 = narrow 1.4 kHz VoIP/AM, 1 = full-band bright MP3)
b2_ceil = 0.72+0.36*focus_knob;
b3_ceil = 0.18+1.15*focus_knob;
b4_ceil = 0.05+1.45*focus_knob*focus_knob;

out_trim = 1.24*level_knob;

// --- SR-Relative Helpers ---
alpha_dc = 1.0-exp(-2.0*PI*12.0/SR);
dc_block(x) = x-((alpha_dc*x):(+~*(1.0-alpha_dc)));
lp1(a, x) = x:*(a):+~*(1.0-a);

env_ud(att_s, rel_s, x) = abs(x):follow~_
    with {
        att = 1.0-exp(-1.0/(att_s*SR));
        rel = 1.0-exp(-1.0/(rel_s*SR));
        follow(prev, cur) = prev+ba.if(cur>prev, att, rel)*(cur-prev);
    };

// --- Coupled Bistable Fault Shaper ---
shape_fault(prev_sag, raw_noise) = shaped
    with {
        lp_noise = raw_noise:*(alpha_lp):+~*(1.0-alpha_lp):*(norm_lp);
        u = max(0.0, lp_noise);
        tau_eff = tau_base*ba.if(prev_sag>0.18, 0.50, 1.0);
        n2 = max(0.0, u-tau_eff);
        shaped = min(1.0, n2*makeup_f*(1.0+beta*n2*n2));
    };

// --- Shared Linked-Stereo Packet-Loss Rail ---
coupled_pkt_fault(bus_peak, sub_peak, n_shared) = sag_bus
    with {
        env_hi = min(1.0, env_ud(0.00035, 0.045, bus_peak*9.0));
        env_sub = min(1.0, sub_peak*6.0);

        sag_bus = loop~_
            with {
                loop(prev_sag) = sag_cur
                    with {
                        spike = shape_fault(prev_sag, n_shared);
                        kick_sag = 0.42*sag_eff*env_sub;
                        fault_sag = sag_eff*env_hi*spike;
                        target = min(0.995, max(fault_sag, kick_sag));
                        decayed = prev_sag*rel_coeff;
                        sag_cur = max(target, decayed);
                    };
            };
    };

// --- Shared Codec Frame Clock ---
frame_tick = (step~_):!, _
    with {
        step(ph) = next_ph, tk
            with {
                ph_sum = ph+frame_step;
                tk = ba.if(ph_sum>=1.0, 1.0, 0.0);
                next_ph = ph_sum-tk;
            };
    };

// --- Joint-Stereo Subband Scale-Factor Quantizer & Packet-Loss Concealment ---
// Computes one linked scale-factor gain per band (saving state & modeling real
// Joint-Stereo MP3/AAC intensity coding), then applies per-channel coarse
// waveform quantization + stepped MDCT scale-factor birdies & packet-loss drops.
joint_band(bL, bR, tk, sag_bus, n_band, vuln, thresh_drop, thresh_frz) = (yL, yR)
    with {
        // Linked-stereo band energy
        e_cur = env_ud(0.0015, 0.025, 0.5*(abs(bL)+abs(bR)));
        starve = aa.clip(0.0, 1.0, (0.62*rate_knob+0.78*sag_bus)*vuln);

        // Packet-loss states: DROP (spectral hole) or FREEZE (PLC scale-factor hold)
        is_drop = ba.if((sag_bus*vuln>thresh_drop)&(n_band>0.0), 1.0, 0.0);
        is_frz = ba.if((sag_bus*vuln>thresh_frz)&(n_band<=0.0), 1.0, 0.0);

        g_step_loop = loop~_
            with {
                loop(prev_g) = next_g
                    with {
                        // Coarse MDCT scale-factor quantization (10 levels -> 2 levels)
                        q_lv = max(2.0, 10.0*(1.0-0.82*starve));
                        // Psychoacoustic noise-floor gate: drops quiet bands at low bitrates
                        gate_t = 0.002+0.095*starve*starve;
                        g_raw = ba.if(e_cur<gate_t, 0.0, 1.0);
                        // Stepped MDCT bin-quantization chirp wobble (0.15..1.85)
                        wobble = 1.0+starve*0.85*n_band;
                        g_mod = aa.clip(0.0, 1.85, floor((g_raw*wobble)*q_lv+0.5)/q_lv);
                        g_tgt = ba.if(is_drop>0.5, 0.0, g_mod);
                        upd = ba.if((tk>0.5)&(is_frz<0.5), 1.0, 0.0);
                        next_g = ba.if(upd>0.5, g_tgt, prev_g);
                    };
            };

        g_smoo = lp1(alpha_win, g_step_loop);

        // Per-band coarse MDCT-coefficient quantization (3..24 levels, exact 0 on silence)
        q_wav = max(3.0, 24.0*(1.0-0.88*starve));
        q_ch(u) = ba.if(abs(u)<1.0e-5, 0.0, u+starve*(floor(aa.clip(-1.0, 1.0, u)*q_wav+0.5)/q_wav-u));

        // Independent L/R stereo intensity-coding tilt & opposite-ear drop shimmer
        tilt = 0.48*starve*n_band;
        gL = max(0.0, g_smoo*(1.0+tilt));
        gR = max(0.0, g_smoo*(1.0-tilt));

        yL = q_ch(bL)*gL;
        yR = q_ch(bR)*gR;
    };

process(xL, xR) = (outL, outR)
    with {
        n0 = no.noises(2, 0);
        n1 = no.noises(2, 1);
        n_shared = 0.7071*(n0+n1);

        // Exact complementary 5-band split per channel (sum == input)
        b0L = lp1(a_b0, xL);
        r0L = xL-b0L;
        b1L = lp1(a_b1, r0L);
        r1L = r0L-b1L;
        b2L = lp1(a_b2, r1L);
        r2L = r1L-b2L;
        b3L = lp1(a_b3, r2L);
        b4L = r2L-b3L;

        b0R = lp1(a_b0, xR);
        r0R = xR-b0R;
        b1R = lp1(a_b1, r0R);
        r1R = r0R-b1R;
        b2R = lp1(a_b2, r1R);
        r2R = r1R-b2R;
        b3R = lp1(a_b3, r2R);
        b4R = r2R-b3R;

        sub_mid = 0.5*(b0L+b0R);
        bus_peak = max(abs(xL), abs(xR));
        sub_peak = abs(sub_mid);

        sag_bus = coupled_pkt_fault(bus_peak, sub_peak, n_shared);
        tk = frame_tick;

        // Band 0 (<140 Hz): Protected sub anchor
        sub_g = 1.0-0.14*sag_bus*sag_bus;
        y0L = b0L*sub_g;
        y0R = b0R*sub_g;

        // Bands 1..4: Increasing perceptual vulnerability (high bands starve & chirp first!)
        nb1 = n0;
        nb2 = n1;
        nb3 = 0.7071*(n0+n1);
        nb4 = 0.7071*(n0-n1);

        p1 = joint_band(b1L, b1R, tk, sag_bus, nb1, 0.65, 0.42, 0.24);
        p2 = joint_band(b2L, b2R, tk, sag_bus, nb2, 0.85, 0.32, 0.18);
        p3 = joint_band(b3L, b3R, tk, sag_bus, nb3, 1.00, 0.24, 0.13);
        p4 = joint_band(b4L, b4R, tk, sag_bus, nb4, 1.15, 0.16, 0.08);

        sumL = y0L+(p1:_, !)+(p2:_, !)*b2_ceil+(p3:_, !)*b3_ceil+(p4:_, !)*b4_ceil;
        sumR = y0R+(p1:!, _)+(p2:!, _)*b2_ceil+(p3:!, _)*b3_ceil+(p4:!, _)*b4_ceil;

        wetL = aa.clip(-1.15, 1.15, dc_block(sumL))*out_trim;
        wetR = aa.clip(-1.15, 1.15, dc_block(sumR))*out_trim;

        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
