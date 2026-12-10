// effects/deadram/deadram.dsp
//
// Dead RAM (Broken Series #5: Contact Disruptor x Corrupted ADPCM & Shorted SRAM)
// Circuit-bent 90s digital sampler / rack DSP failure:
//   1. Real-time 4-bit ADPCM predictor codec whose block header (shift & filter
//      nibble) gets corrupted by the bistable fault engine, causing the recursive
//      IIR predictor to ring, step-explode safely inside 16-bit rails, and decay
//      back over Recov ms.
//   2. Shorted SRAM address-bus pins (A6..A10) on a 4096-sample ring buffer:
//      instant, un-crossfaded power-of-two memory page jumps (64..1024 samples)
//      with stereo-offset fault thresholds.
//   3. Vintage 90s DAC reconstruction tone LPF + 110 Hz sub-anchor preservation.

declare name "Dead RAM";
declare zd2_name "Dead RAM";
declare zd2_filename "XXDEDRAM";
declare zd2_id "07001410";
declare version "1.00";
declare zd2_display "DEAD RAM";
declare zd2_badge "DM";
declare description "Circuit-bent 90s DSP coupled with Contact Disruptor: corrupted 4-bit ADPCM predictor headers, shorted SRAM power-of-two address pins, vintage DAC filter, and 110 Hz sub anchor.";
declare zd2_dspload "24";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 8-Knob Broken Series Layout (2 Pages x 4 Knobs) ---
// Page 1: Corrupted ADPCM & SRAM Hardware
adpcm_knob = hslider("[0]Adpcm[style:knob][tooltip:4-bit ADPCM nibble crunch and corrupted predictor header ringing (0..100).]", 0.52, 0.0, 1.0, 0.001);
pins_knob = hslider("[1]Pins[style:knob][tooltip:Shorted SRAM address-bus jump range (A6..A10 power-of-two page jumps).]", 0.48, 0.0, 1.0, 0.001);
tone_knob = hslider("[2]Tone[style:knob][tooltip:Vintage 90s DAC reconstruction LPF (0 = dark 3.2 kHz sampler blanket, 100 = raw digital).]", 0.62, 0.0, 1.0, 0.001);
shape_raw = hslider("[3]Fault[style:knob][tooltip:Fault character from dense address chatter (0) to sparse catastrophic RAM glitches (1).]", 0.40, 0.0, 1.0, 0.001);

// Page 2: Broken Contact / Bus Engine + Mix
sag_knob = hslider("[4]Sag[style:knob][tooltip:Coupled ADPCM header corruption and SRAM address-pin short depth.]", 0.68, 0.0, 1.0, 0.001);
recov_raw = hslider("[5]Recov[style:knob][tooltip:Squared SRAM/predictor recovery time (2 ms micro-glitch to 400 ms frozen corruption).]", 0.35, 0.0, 1.0, 0.001);
mix_knob = hslider("[6]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full failing DSP, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);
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

// SR-invariant ADPCM clock (18 kHz base -> drops to ~3.2 kHz under deep sag)
sr_scale = 44100.0/SR;
adpcm_clk = (18000.0/44100.0)*sr_scale;

// Vintage 90s DAC reconstruction filter (2.8 kHz .. 19 kHz, SR-relative)
fc_tone = 2800.0*pow(19000.0/2800.0, tone_knob);
alpha_tone = 1.0-exp(-2.0*PI*min(fc_tone, 0.45*SR)/SR);

// SRAM delay scale for SR invariance (4096 base at 44.1k, max 8192 for 88.2k test)
sram_scale = SR/44100.0;

adpcm_comp = 1.0/(1.0+0.72*adpcm_knob*adpcm_knob);
out_trim = 1.06*level_knob;

// --- SR-Relative Filters & Envelope Followers ---
alpha_hpf = 1.0-exp(-2.0*PI*22.0/SR);
alpha_dc = 1.0-exp(-2.0*PI*5.0/SR);
alpha_sub = 1.0-exp(-2.0*PI*110.0/SR);

input_hpf(x) = x-((alpha_hpf*x):(+~*(1.0-alpha_hpf)));
dc_block(x) = x-((alpha_dc*x):(+~*(1.0-alpha_dc)));
sub_lp(x) = x:*(alpha_sub):+~*(1.0-alpha_sub);
tone_lpf(x) = x:*(alpha_tone):+~*(1.0-alpha_tone);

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

// --- Shared Linked-Stereo Fault Rail ---
coupled_ram_fault(bus_peak, sub_peak, n_shared) = (sag_bus, delta_sag)
    with {
        env_hi = min(1.0, env_ud(0.00035, 0.045, bus_peak*9.0));
        env_sub = min(1.0, sub_peak*6.0);

        state_loop = loop~_
            with {
                loop(prev_sag) = (sag_cur, d_sag)
                    with {
                        spike = shape_fault(prev_sag, n_shared);
                        kick_sag = 0.45*sag_eff*env_sub;
                        fault_sag = sag_eff*env_hi*spike;
                        target = min(0.995, max(fault_sag, kick_sag));
                        decayed = prev_sag*rel_coeff;
                        sag_cur = max(target, decayed);
                        d_sag = max(0.0, sag_cur-prev_sag)*(0.001*0.0227*SR);
                    };
            };

        sag_bus = state_loop:_, !;
        delta_sag = state_loop:!, _;
    };

// --- Corrupted 4-Bit ADPCM Predictor Core ---
// Models a real-time 4-bit ADPCM codec where `sag_ch` corrupts the block header's
// shift nibble (step-scale jump) and filter predictor coefficients (underdamped
// ringing safely clamped inside the unit circle). Exact 0 on silence.
corrupt_adpcm(x, sag_ch, n_ch) = (step(x, sag_ch, n_ch)~(_, _, _, _, _)):!, !, !, !, !, _
    with {
        step(u, s, nc, ph, p1, p2, env, hold) = next_ph, next_p1, next_p2, next_env, next_hold, out_y
            with {
                clk_s = max(0.05*sr_scale, adpcm_clk*(1.0-0.78*s*adpcm_knob));
                ph_sum = ph+clk_s;
                tk = ba.if(ph_sum>=1.0, 1.0, 0.0);
                next_ph = ph_sum-floor(ph_sum);

                // Clean adaptive step-size tracker (zero-safe)
                u_c = aa.clip(-1.15, 1.15, u);
                env_tgt = max(abs(u_c), env*0.90);
                new_env = max(0.002, env+0.28*(env_tgt-env));

                // Clean 2nd-order ADPCM predictor (SNES/XA-style)
                // Fault corrupts header filter nibble -> resonant underdamped pole pair
                corrupt = s*(0.35+0.65*adpcm_knob);
                k0_enc = 1.45;
                k1_enc = -0.58;
                pred_e = k0_enc*p1+k1_enc*p2;

                // 4-bit signed nibble quantization (-8..+7) — coarser grit at high Adpcm
                step_q = max(0.001, new_env*(0.24+0.36*adpcm_knob));
                nib = aa.clip(-8.0, 7.0, floor((u_c-pred_e)/step_q+0.5));

                // Corrupted decoder header: shift-bit flip boosts step size & shifts predictor poles
                // (pole radius safely <= 0.96 so it rings/warbles like a dying sampler without NaN)
                hdr_flip = 1.0+corrupt*(1.85+1.40*max(0.0, nc));
                k0_dec = k0_enc+0.42*corrupt*(0.4+0.6*nc);
                k1_dec = k1_enc-0.36*corrupt;
                pred_d = k0_dec*p1+k1_dec*p2;

                // Decoded 16-bit clamped sample (exact 0 if input & state are silent)
                raw_dec = aa.clip(-1.05, 1.05, pred_d+nib*step_q*hdr_flip);
                is_sil = (abs(u_c)<1.0e-6)&(abs(p1)<1.0e-5)&(abs(p2)<1.0e-5);
                dec_s = ba.if(is_sil, 0.0, raw_dec);

                // Update state only on ADPCM clock ticks
                next_p1 = ba.if(tk>0.5, dec_s, p1);
                next_p2 = ba.if(tk>0.5, p1, p2);
                next_env = ba.if(tk>0.5, new_env, env);
                next_hold = ba.if(tk>0.5, dec_s, hold);

                // Blend clean input -> corrupted ADPCM
                blend = min(1.0, adpcm_knob*0.92+0.65*s);
                out_y = u+blend*(next_hold-u);
            };
    };

// --- Shorted SRAM Address-Pin Ring Buffer ---
// Hard integer power-of-two address jumps (64, 128, 256, 512, 1024 samples @ 44.1k)
// with zero crossfade smoothing — pure failing digital memory bus.
shorted_sram(x, sag_ch, n_ch, ch_bias) = x:de.delay(8192, d_int)
    with {
        p_act = sag_ch*pins_knob;
        a6 = ba.if((p_act>0.12)&(n_ch>-0.25+ch_bias), 64.0, 0.0);
        a7 = ba.if((p_act>0.26)&(n_ch>0.00-ch_bias), 128.0, 0.0);
        a8 = ba.if((p_act>0.42)&(n_ch>0.18+ch_bias), 256.0, 0.0);
        a9 = ba.if((p_act>0.58)&(n_ch>0.32-ch_bias), 512.0, 0.0);
        a10 = ba.if((p_act>0.74)&(n_ch>0.42+ch_bias), 1024.0, 0.0);
        d_raw = (a6+a7+a8+a9+a10)*sram_scale;
        d_int = int(aa.clip(0.0, 8190.0, d_raw));
    };

// --- Per-Channel Dead RAM Processor ---
deadram_channel(sub_base, x_hi, sag_bus, n_ch, ch_bias) = out
    with {
        sag_ch = aa.clip(0.0, 0.995, sag_bus+0.12*sag_bus*n_ch);

        // 1. Corrupted 4-bit ADPCM predictor stage
        adpcm_y = corrupt_adpcm(x_hi, sag_ch, n_ch);

        // 2. Shorted SRAM address-bus page jumps
        ram_y = shorted_sram(adpcm_y, sag_ch, n_ch, ch_bias);

        // 3. Vintage 90s DAC reconstruction filter + 110 Hz sub anchor
        filt_y = tone_lpf(ram_y)*adpcm_comp;
        sub_out = sub_base*(1.0-0.10*sag_ch*sag_ch);
        summed = sub_out+filt_y;

        out = aa.clip(-0.98, 0.98, dc_block(summed)*out_trim);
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

        rail = coupled_ram_fault(bus_peak, sub_peak, n_shared);
        sag_bus = rail:_, !;

        wetL = deadram_channel(sub_mid, hiL, sag_bus, nL, 0.08);
        wetR = deadram_channel(sub_mid, hiR, sag_bus, nR, -0.08);

        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
