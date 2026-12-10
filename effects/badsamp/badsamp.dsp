// effects/badsamp/badsamp.dsp
//
// Bad Samp (Broken Series #7: Contact Disruptor x Dying 90s Hardware Sampler)
// The broken hardware twin of Akai 950 — fuses a hot 90s sampler input stage,
// sagging variable sample clock, dying sample RAM (corrupted ADPCM headers +
// shorted stereo SRAM address pins + floating upper data-bus bit-XOR), and a
// resonant SSM2044 / S950 analog output LPF whose cutoff droops with PSU sag.

declare name "Bad Samp";
declare zd2_name "Bad Samp";
declare zd2_filename "XXBADSMP";
declare zd2_id "07001440";
declare version "1.00";
declare zd2_display "BAD SAMP";
declare zd2_badge "SM";
declare description "Dying 90s hardware sampler coupled with Contact Disruptor: hot sampler input preamp, corrupted 4-bit ADPCM headers, shorted SRAM address + floating data pins, and PSU-sagging resonant SSM2044/S950 analog LPF.";
declare zd2_dspload "36";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 10-Knob Broken Series Layout (matching Bad Desk) ---
// Page 1: Sampler Core & Analog Filter
drv_knob = hslider("[0]Drive[style:knob][tooltip:Hot 90s sampler analog input preamp overdrive (0..100).]", 0.45, 0.0, 1.0, 0.001);
corr_knob = hslider("[1]Corrupt[style:knob][tooltip:Corrupted 4-bit ADPCM header ringing and PSU sample-clock droop (0..100).]", 0.55, 0.0, 1.0, 0.001);
pins_knob = hslider("[2]Pins[style:knob][tooltip:Dying RAM SIMM faults: shorted SRAM address pins (A6..A10) + floating data-bus bit-XOR.]", 0.50, 0.0, 1.0, 0.001);
cut_knob = hslider("[3]Cut[style:knob][tooltip:Resonant SSM2044/S950 analog output LPF cutoff (250 Hz..18 kHz, sags on PSU faults).]", 0.72, 0.0, 1.0, 0.001);

// Page 2: Resonance & Broken PSU/Contact Engine
res_knob = hslider("[4]Res[style:knob][tooltip:Warm self-saturated analog output filter resonance (turns digital grit into singing hardware tone).]", 0.32, 0.0, 1.0, 0.001);
shape_raw = hslider("[5]Fault[style:knob][tooltip:Fault pattern from dense RAM chatter (0) to sparse catastrophic SIMM/PSU dropouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob = hslider("[6]Sag[style:knob][tooltip:Coupled PSU sag depth: clock droop, ADPCM header flip, pin shorts, and analog filter cutoff droop.]", 0.68, 0.0, 1.0, 0.001);
recov_raw = hslider("[7]Recov[style:knob][tooltip:Squared PSU/clock recovery time (2 ms micro-glitch to 400 ms sluggish reboot).]", 0.35, 0.0, 1.0, 0.001);

// Page 3: Blend & Output Trim
mix_knob = hslider("[8]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full dying sampler, 75-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);
level_knob = hslider("[9]Level[style:knob][curve:stock_vol][tooltip:Master output trim (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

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

// SR-invariant base sampler clock (~22 kHz -> sags down toward ~3.5 kHz)
sr_scale = 44100.0/SR;
base_clk = (22000.0/44100.0)*sr_scale;
sram_scale = SR/44100.0;

// Hot input preamp drive & unity-calibrated compensation (flat across Drive x Corrupt 2D grid)
pre_gain = 1.0+drv_knob*(2.2+5.0*drv_knob);
pre_comp = 1.0/(1.0+drv_knob*(1.75+1.55*drv_knob));
corr_comp = 1.0/(1.0+0.72*corr_knob*corr_knob);

// Base analog output filter cutoff (250 Hz .. 18 kHz) & resonance damping
fc_base = 250.0*pow(18000.0/250.0, cut_knob);
svf_k = max(0.16, 1.414-1.254*sqrt(res_knob));

out_trim = 1.10*level_knob;

// --- SR-Relative Utility Filters & Envelope Followers ---
alpha_hpf = 1.0-exp(-2.0*PI*22.0/SR);
alpha_dc = 1.0-exp(-2.0*PI*8.0/SR);
alpha_sub = 1.0-exp(-2.0*PI*110.0/SR);

input_hpf(x) = x-((alpha_hpf*x):(+~*(1.0-alpha_hpf)));
dc_block(x) = x-((alpha_dc*x):(+~*(1.0-alpha_dc)));
sub_lp(x) = x:*(alpha_sub):+~*(1.0-alpha_sub);

env_ud(att_s, rel_s, x) = abs(x):follow~_
    with {
        att = 1.0-exp(-1.0/(att_s*SR));
        rel = 1.0-exp(-1.0/(rel_s*SR));
        follow(prev, cur) = prev+ba.if(cur>prev, att, rel)*(cur-prev);
    };

// --- Coupled Bistable PSU/Contact Fault Shaper ---
shape_fault(prev_sag, raw_noise) = shaped
    with {
        lp_noise = raw_noise:*(alpha_lp):+~*(1.0-alpha_lp):*(norm_lp);
        u = max(0.0, lp_noise);
        tau_eff = tau_base*ba.if(prev_sag>0.18, 0.50, 1.0);
        n2 = max(0.0, u-tau_eff);
        shaped = min(1.0, n2*makeup_f*(1.0+beta*n2*n2));
    };

coupled_psu_fault(bus_peak, sub_peak, n_shared) = sag_bus
    with {
        env_hi = min(1.0, env_ud(0.00035, 0.045, bus_peak*9.0));
        env_sub = min(1.0, sub_peak*6.0);

        sag_bus = loop~_
            with {
                loop(prev_sag) = sag_cur
                    with {
                        spike = shape_fault(prev_sag, n_shared);
                        kick_sag = 0.45*sag_eff*env_sub;
                        fault_sag = sag_eff*env_hi*spike;
                        target = min(0.995, max(fault_sag, kick_sag));
                        decayed = prev_sag*rel_coeff;
                        sag_cur = max(target, decayed);
                    };
            };
    };

// --- 1. Hot Analog Sampler Input Preamp ---
sampler_pre(x) = xc*(1.0-0.148148*xc*xc)*pre_comp
    with {
        xa = x*pre_gain;
        xc = aa.clip(-1.5, 1.5, xa+0.06*drv_knob*xa*xa);
    };

// --- 2. Corrupted 4-Bit ADPCM + Sagging Sampler Clock ---
corrupt_adpcm(x, sag_ch, n_ch) = (step(x, sag_ch, n_ch)~(_, _, _, _, _)):!, !, !, !, !, _
    with {
        step(u, s, nc, ph, p1, p2, env, hold) = next_ph, next_p1, next_p2, next_env, next_hold, out_y
            with {
                clk_s = max(0.06*sr_scale, base_clk*(1.0-0.78*s*(0.30+0.70*corr_knob)));
                ph_sum = ph+clk_s;
                tk = ba.if(ph_sum>=1.0, 1.0, 0.0);
                next_ph = ph_sum-floor(ph_sum);

                u_c = aa.clip(-1.10, 1.10, u);
                env_tgt = max(abs(u_c), env*0.90);
                new_env = max(0.002, env+0.28*(env_tgt-env));

                corrupt = s*(0.30+0.70*corr_knob);
                k0_enc = 1.45;
                k1_enc = -0.58;
                pred_e = k0_enc*p1+k1_enc*p2;

                step_q = max(0.001, new_env*(0.22+0.34*corr_knob));
                nib = aa.clip(-8.0, 7.0, floor((u_c-pred_e)/step_q+0.5));

                hdr_flip = 1.0+corrupt*(1.65+1.25*max(0.0, nc));
                k0_dec = k0_enc+0.40*corrupt*(0.4+0.6*nc);
                k1_dec = k1_enc-0.34*corrupt;
                pred_d = k0_dec*p1+k1_dec*p2;

                raw_dec = aa.clip(-1.05, 1.05, pred_d+nib*step_q*hdr_flip);
                is_sil = (abs(u_c)<1.0e-6)&(abs(p1)<1.0e-5)&(abs(p2)<1.0e-5);
                dec_s = ba.if(is_sil, 0.0, raw_dec);

                next_p1 = ba.if(tk>0.5, dec_s, p1);
                next_p2 = ba.if(tk>0.5, p1, p2);
                next_env = ba.if(tk>0.5, new_env, env);
                next_hold = ba.if(tk>0.5, dec_s, hold);

                blend = min(1.0, corr_knob*0.90+0.55*s);
                out_y = u+blend*(next_hold-u);
            };
    };

// --- 3. Dying RAM SIMM: Floating Data-Bus Bit-XOR + Shorted Address Pins ---
floating_data_pins(x, sag_ch, n_ch) = ba.if(abs(x)<1.0e-5, 0.0, y_out)
    with {
        w12 = int(aa.clip(-2047.0, 2047.0, x*2047.0));
        p_act = sag_ch*pins_knob;
        b7 = ba.if((p_act>0.18)&(abs(n_ch)>0.22), 128, 0);
        b8 = ba.if((p_act>0.42)&(abs(n_ch)>0.38), 256, 0);
        b9 = ba.if((p_act>0.68)&(abs(n_ch)>0.52), 512, 0);
        mask = b7+b8+b9;

        w_abs = ba.if(w12>=0, w12, -w12);
        w_mag = (w_abs)xor(mask);
        w_xor = ba.if(w12>=0, w_mag, -w_mag)/2047.0;
        y_out = x+pins_knob*min(1.0, sag_ch*1.2)*(w_xor-x);
    };

shorted_sram(x, sag_ch, n_ch, ch_bias) = x:de.delay(8192, d_int)
    with {
        p_act = sag_ch*pins_knob;
        a6 = ba.if((p_act>0.14)&(n_ch>-0.22+ch_bias), 64.0, 0.0);
        a7 = ba.if((p_act>0.28)&(n_ch>0.02-ch_bias), 128.0, 0.0);
        a8 = ba.if((p_act>0.44)&(n_ch>0.20+ch_bias), 256.0, 0.0);
        a9 = ba.if((p_act>0.60)&(n_ch>0.34-ch_bias), 512.0, 0.0);
        a10 = ba.if((p_act>0.76)&(n_ch>0.44+ch_bias), 1024.0, 0.0);
        d_raw = (a6+a7+a8+a9+a10)*sram_scale;
        d_int = int(aa.clip(0.0, 8190.0, d_raw));
    };

// --- 4. PSU-Sagging Resonant SSM2044 / S950 Analog Output Filter ---
// PSU sag droops the analog filter cutoff downward by up to 55% during deep faults,
// turning raw aliasing & RAM glitches into chewy, singing 90s hardware grit.
sagging_svf_lp(x, sag_ch) = (svf_step(x, sag_ch)~(_, _)):!, !, _
    with {
        svf_step(u, s, ic1, ic2) = next_ic1, next_ic2, v2
            with {
                fc_sag = aa.clip(180.0, 0.43*SR, fc_base*(1.0-0.55*s*s));
                // Fast call-free rational tan(pi*fc/SR) approximation (accurate to <1% below 0.43*SR)
                w = PI*fc_sag/SR;
                g = w*(1.0+0.333333*w*w+0.133333*w*w*w*w);
                a1 = 1.0/(1.0+g*(g+svf_k));
                a2 = g*a1;
                a3 = g*a2;

                v3 = u-ic2;
                v1 = a1*ic1+a2*v3;
                v2 = ic2+a2*ic1+a3*v3;
                v1_sat = aa.clip(-1.30, 1.30, v1);
                v1_nl = v1_sat*(1.0-0.12*v1_sat*v1_sat);
                next_ic1 = 2.0*v1_nl-ic1;
                next_ic2 = 2.0*v2-ic2;
            };
    };

// --- Per-Channel Dying 90s Sampler Processor ---
badsamp_channel(sub_base, x_hi, sag_bus, n_ch, ch_bias) = out
    with {
        sag_ch = aa.clip(0.0, 0.995, sag_bus+0.12*sag_bus*n_ch);

        // 1. Hot analog input preamp
        pre_y = sampler_pre(x_hi);

        // 2. Corrupted ADPCM header + sagging clock
        adpcm_y = corrupt_adpcm(pre_y, sag_ch, n_ch)*corr_comp;

        // 3. Dying RAM SIMM: floating data pins + shorted stereo address pins
        data_y = floating_data_pins(adpcm_y, sag_ch, n_ch);
        ram_y = shorted_sram(data_y, sag_ch, n_ch, ch_bias);

        // 4. PSU-sagging resonant SSM2044 / S950 analog output filter
        filt_y = sagging_svf_lp(ram_y, sag_ch);

        // 5. Recombine with 110 Hz sub anchor
        sub_out = sub_base*(1.0-0.10*sag_ch*sag_ch);
        out = aa.clip(-0.98, 0.98, dc_block(sub_out+filt_y)*out_trim);
    };

process(xL, xR) = (outL, outR)
    with {
        nL = no.noises(2, 0);
        nR = no.noises(2, 1);
        n_shared = 0.7071*(nL+nR);

        x_mid = 0.5*(xL+xR);
        sub_mid = sub_lp(input_hpf(x_mid));
        hiL = xL-sub_mid;
        hiR = xR-sub_mid;

        bus_peak = max(abs(xL), abs(xR));
        sub_peak = abs(sub_mid);
        sag_bus = coupled_psu_fault(bus_peak, sub_peak, n_shared);

        wetL = badsamp_channel(sub_mid, hiL, sag_bus, nL, 0.08);
        wetR = badsamp_channel(sub_mid, hiR, sag_bus, nR, -0.08);

        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
