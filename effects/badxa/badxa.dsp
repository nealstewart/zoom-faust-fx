// effects/badxa/badxa.dsp
//
// Bad XA (Broken Series #8: Contact Disruptor x Failing 32-Bit XA-ADPCM & Gaussian SPU)
// Defaults to authentic 1995 22.05 kHz 4-bit XA-ADPCM + 4-point Gaussian DAC
// settings (no basic codec menu diving), and every knob progressively breaks
// the unit from a healthy 32-bit console SPU into a haunted, melting chip:
//   1. `Header`: Corrupts decoder XA block headers (filter index swapped between
//      XA 2 -> XA 3 -> XA 4 [122/64, -60/64] or FLAT + power-of-two shift flips).
//   2. `Gauss`: Twists the 512-entry 4-point Gaussian ROM interpolator (backwards
//      or MSB-flipped phase lookup, anti-Gaussian negative outer weights, and
//      inner-tap sign inversion / swap for ghostly glassy comb-shimmer).
//   3. `Clock`: Droops the 22.05 kHz SPU voice pitch register down through the
//      Gaussian interpolator and freezes stale shift-register taps (`h0/h1`).
//   4. Protected 110 Hz sub anchor so kicks/bass stay heavy while driving faults.
//
// Credits & Thanks: Ken Kutaragi (PS1 CXD2922Q SPU); Martin Korth (nocash) &
// Neill Corlett (PS1 SPU docs); Reed Ghazala (circuit-bending).

declare name "Bad XA";
declare zd2_name "Bad XA";
declare zd2_filename "XXBADXA";
declare zd2_id "07001450";
declare version "1.00";
declare zd2_display "BAD XA";
declare zd2_badge "BX";
declare description "Failing 32-bit era 4-bit XA ADPCM & 4-point Gaussian interpolator coupled with Contact Disruptor: defaults to authentic 22.05 kHz PS1 SPU tone and progressively breaks via corrupted XA headers, twisted Gaussian ROM weights/phase, and SPU clock droop. Thanks to Ken Kutaragi (PS1 SPU), Martin Korth (nocash), Neill Corlett, and Reed Ghazala.";
declare credits "Ken Kutaragi (PS1 CXD2922Q SPU); Martin Korth (nocash) & Neill Corlett (PS1 SPU docs); Reed Ghazala (circuit-bending)";
declare zd2_dspload "28";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 9-Knob Progressive Failure Layout ---
// Page 1: Progressive SPU Damage & Tone (0 = healthy 1995 PS1 SPU)
hdr_knob = hslider("[0]Header[style:knob][tooltip:XA header rot morph: 0=clean XA2 -> 33=hollow XA3/FLAT mismatch -> 66=resonant XA4 ring -> 100=shift-nibble 2x/4x bursts.]", 0.48, 0.0, 1.0, 0.001);
gaus_knob = hslider("[1]Gauss[style:knob][tooltip:Gaussian ROM morph: 0=warm PS1 blanket -> 33=backwards/MSB phase scramble -> 66=anti-Gaussian ringing halo -> 100=inverted-tap comb.]", 0.52, 0.0, 1.0, 0.001);
clk_knob = hslider("[2]Clock[style:knob][tooltip:SPU clock/buffer morph: 0=22.05 kHz VAG -> 33=Gaussian pitch droop -> 66=frozen h0/h1 smear -> 100=deep 3.5 kHz starve & voice stall.]", 0.38, 0.0, 1.0, 0.001);
tone_knob = hslider("[3]Tone[style:knob][tooltip:Post-SPU reconstruction LPF to tame header-burst & anti-Gaussian comb fizz (0=dark 1.8 kHz, 78=crisp, 100=raw 19 kHz).]", 0.78, 0.0, 1.0, 0.001);

// Page 2: Fault Rail & Blend
shape_raw = hslider("[4]Fault[style:knob][tooltip:Failure pattern from dense oxidized SPU chatter (0) to sparse scratched-disc dropouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob = hslider("[5]Sag[style:knob][tooltip:Master transient-triggered unit decay depth (0 = healthy 22.05 kHz PS1 SPU, 100 = haunted meltdown).]", 0.68, 0.0, 1.0, 0.001);
recov_raw = hslider("[6]Recov[style:knob][tooltip:Squared SPU recovery time (2 ms micro-glitch to 400 ms slow-healing Gaussian melt).]", 0.38, 0.0, 1.0, 0.001);
mix_knob = hslider("[7]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full failing PS1 SPU, 75-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);

// Page 3: Output Trim
level_knob = hslider("[8]Level[style:knob][curve:stock_vol][tooltip:Master output trim (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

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

// Fixed authentic PS1 22.05 kHz VAG voice clock (SR-invariant)
sr_scale = 44100.0/SR;
ps1_clk = 0.50*sr_scale;

// Unity-calibrated makeup trim + Header x Gauss cross-interaction compensator
hg_comp = 1.0/(1.0+0.36*hdr_knob*hdr_knob+0.62*hdr_knob*gaus_knob);
out_trim = 1.12*level_knob;

// Post-SPU reconstruction LPF (1.8 kHz .. 19 kHz, SR-relative)
fc_tone = 1800.0*pow(19000.0/1800.0, tone_knob);
alpha_tone = 1.0-exp(-2.0*PI*min(fc_tone, 0.45*SR)/SR);

// --- SR-Relative Utility Filters & Envelope Followers ---
alpha_hpf = 1.0-exp(-2.0*PI*22.0/SR);
alpha_dc = 1.0-exp(-2.0*PI*6.0/SR);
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

// --- Coupled Bistable SPU Fault Rail ---
shape_fault(prev_sag, raw_noise) = shaped
    with {
        lp_noise = raw_noise:*(alpha_lp):+~*(1.0-alpha_lp):*(norm_lp);
        u = max(0.0, lp_noise);
        tau_eff = tau_base*ba.if(prev_sag>0.18, 0.50, 1.0);
        n2 = max(0.0, u-tau_eff);
        shaped = min(1.0, n2*makeup_f*(1.0+beta*n2*n2));
    };

coupled_spu_fault(bus_peak, sub_peak, n_shared) = sag_bus
    with {
        env_hi = min(1.0, env_ud(0.00035, 0.045, bus_peak*9.0));
        env_sub = min(1.0, sub_peak*6.0);

        sag_bus = loop~_
            with {
                loop(prev_sag) = sag_cur
                    with {
                        spike = shape_fault(prev_sag, n_shared);
                        kick_sag = 0.44*sag_eff*env_sub;
                        fault_sag = sag_eff*env_hi*spike;
                        target = min(0.995, max(fault_sag, kick_sag));
                        decayed = prev_sag*rel_coeff;
                        sag_cur = max(target, decayed);
                    };
            };
    };

// --- Twisted 4-Point PS1 Gaussian ROM Interpolator (3-Zone Failure Morph) ---
// Zone 1 (0..35%):   ROM phase-index scramble + stereo tap-skew (liquid phase-smear)
// Zone 2 (35..70%):  Anti-Gaussian overshoot halo (negative outer weights w0/w3)
// Zone 3 (70..100%): Inner-tap sign inversion & swap (h1 <-> h3, -h2) with mid-cancel makeup
twisted_gauss(h0, h1, h2, h3, t, s_ch, n_ch) = y_out
    with {
        z1 = min(1.0, gaus_knob*2.85)*s_ch;
        z2 = aa.clip(0.0, 1.0, (gaus_knob-0.30)*2.50)*s_ch;
        z3 = aa.clip(0.0, 1.0, (gaus_knob-0.62)*2.65)*s_ch;

        // Zone 1: ROM phase-index scramble (backwards 1-t / MSB-flipped t+0.5)
        t_rev = 1.0-t;
        t_msb = t+0.5-floor(t+0.5);
        t_eff = ba.if((z1>0.25)&(n_ch>0.05),
            t_msb,
            t+z1*(t_rev-t)*ba.if(n_ch<=0.05, 1.0, 0.0));

        omt = 1.0-t_eff;
        t2 = t_eff*t_eff;
        t3 = t2*t_eff;

        // Exact PS1 4-point Gaussian weights (sum == 1.0)
        w0_c = 0.16666667*omt*omt*omt;
        w1_c = 0.16666667*(3.0*t3-6.0*t2+4.0);
        w2_c = 0.16666667*(0.0-3.0*t3+3.0*t2+3.0*t_eff+1.0);
        w3_c = 0.16666667*t3;

        // Zone 1 stereo outer-tap skew + Zone 2 anti-Gaussian overshoot halo (sum == 1.0!)
        skew = z1*0.42*n_ch;
        halo = z2*1.18;
        w0 = w0_c+skew-halo*0.38;
        w1 = w1_c-skew+halo*0.38;
        w2 = w2_c+skew+halo*0.38;
        w3 = w3_c-skew-halo*0.38;

        // Zone 3: Inner tap sign-inversion & swap (glassy inside-out comb + makeup for mid cancel)
        tap_flip = ba.if((z3>0.16)&(abs(n_ch)>0.20), 1.0, 0.0);
        s_h1 = ba.if(tap_flip>0.5, h3, h1);
        s_h2 = ba.if(tap_flip>0.5, -h2*0.72, h2);
        s_h3 = ba.if(tap_flip>0.5, h1, h3);
        z3_mkup = 1.0+0.34*tap_flip;

        y_raw = (w0*h0+w1*s_h1+w2*s_h2+w3*s_h3)*z3_mkup;
        y_out = aa.clip(-1.15, 1.15, y_raw);
    };

// --- Failing PS1 CXD2922Q XA-ADPCM + Twisted Gaussian Voice (`~` 8-wire state) ---
bad_xa_voice(x_in, sag_ch, n_ch) = (step(x_in, sag_ch, n_ch)~(_, _, _, _, _, _, _, _)):!, !, !, !, !, !, !, !, _
    with {
        step(u, s, nc, ph, p1, p2, env, h0, h1, h2, h3) = next_ph, next_p1, next_p2, next_env, next_h0, next_h1, next_h2, next_h3, interp_out
            with {
                // --- Clock 3-Zone Morph ---
                // Zone 1 (0..35%):   Gaussian pitch droop (22 kHz -> ~7.5 kHz)
                // Zone 2 (35..70%):  Frozen h0/h1 shift-register smear
                // Zone 3 (70..100%): Deep ~2.4 kHz clock starve + bold voice stalls
                cz1 = min(1.0, clk_knob*2.85)*s;
                cz2 = aa.clip(0.0, 1.0, (clk_knob-0.30)*2.50)*s;
                cz3 = aa.clip(0.0, 1.0, (clk_knob-0.62)*2.65)*s;

                clk_base_d = 1.0-0.22*clk_knob;
                clk_droop = max(0.11, clk_base_d*(1.0-0.62*cz1-0.32*cz3));
                r_step = max(0.052*sr_scale, ps1_clk*clk_droop);
                stall = ba.if((cz3>0.16)&(nc>0.08), 1.0, 0.0);
                ph_sum = ph+r_step*(1.0-stall);
                tk = ba.if((ph_sum>=1.0)&(stall<0.5), 1.0, 0.0);
                next_ph = ph_sum-floor(ph_sum);

                // Authentic PS1 XA 2 Encoder (115/64, -52/64)
                x_c = aa.clip(-1.15, 1.15, u);
                pred_e = aa.clip(-1.30, 1.30, 1.796875*p1-0.8125*p2);
                err = x_c-pred_e;
                abs_err = abs(err);
                e_init = ba.if(env<0.00024414, 0.015625, env);
                e_raw = ba.if(abs_err>e_init, e_init+0.45*(abs_err-e_init), e_init*0.945);
                e_upd = aa.clip(0.00024414, 0.5, e_raw);
                q_step = max(0.001, e_upd*0.26);
                nib = aa.clip(-8.0, 7.0, floor(err/q_step+0.5));

                // --- Header 3-Zone Morph ---
                // Zone 1 (0..35%):   Hollow filter mismatch (XA 2 -> XA 3 / FLAT)
                // Zone 2 (35..70%):  Resonant XA 4 (122/64, -60/64) + mild 1.45x step wobble
                // Zone 3 (70..100%): Full power-of-two shift-nibble bursts (2x / 3.4x / 0.45x)
                hz1 = min(1.0, hdr_knob*2.85)*s;
                hz2 = aa.clip(0.0, 1.0, (hdr_knob-0.30)*2.50)*s;
                hz3 = aa.clip(0.0, 1.0, (hdr_knob-0.62)*2.65)*s;

                is_xa4 = (hz2>0.14)&(nc>-0.10);
                is_flt = (hz1>0.34)&(nc<-0.28);
                is_xa3 = (hz1>0.16)&(nc<=-0.10)&(nc>=-0.28);

                k0_d = ba.if(is_xa4, 1.90625, ba.if(is_flt, 0.0, ba.if(is_xa3, 1.53125, 1.796875)));
                k1_d = ba.if(is_xa4, -0.9375, ba.if(is_flt, 0.0, ba.if(is_xa3, -0.859375, -0.8125)));
                pred_d = aa.clip(-1.30, 1.30, k0_d*p1+k1_d*p2);

                sh_z2 = ba.if((hz2>0.18)&(nc>0.12), 1.45, 1.0);
                sh_mul = ba.if((hz3>0.30)&(nc>0.24),
                    3.2,
                    ba.if((hz3>0.14)&(nc>-0.10),
                        1.95,
                        ba.if((hz3>0.24)&(nc<-0.40), 0.45, sh_z2)));

                raw_dec = aa.clip(-1.10, 1.10, pred_d+nib*q_step*sh_mul);
                is_sil = (abs(x_c)<1.0e-6)&(abs(p1)<1.0e-5)&(abs(p2)<1.0e-5);
                dec_s = ba.if(is_sil, 0.0, raw_dec);

                // Shift-register tap freeze (Zone 2 of Clock)
                frz_tap = ba.if((cz2>0.12)&(nc>-0.10), 1.0, 0.0);

                next_p1 = ba.if(tk>0.5, dec_s, p1);
                next_p2 = ba.if(tk>0.5, p1, p2);
                next_env = ba.if(tk>0.5, e_upd, env);

                next_h0 = ba.if((tk>0.5)&(frz_tap<0.5), h1, h0);
                next_h1 = ba.if((tk>0.5)&(frz_tap<0.5), h2, h1);
                next_h2 = ba.if(tk>0.5, h3, h2);
                next_h3 = ba.if(tk>0.5, dec_s, h3);

                interp_out = twisted_gauss(next_h0, next_h1, next_h2, next_h3, next_ph, s, nc)*hg_comp;
            };
    };

// --- Per-Channel Bad XA Processor ---
badxa_channel(sub_base, x_hi, sag_bus, n_ch) = out
    with {
        sag_ch = aa.clip(0.0, 0.995, sag_bus+0.12*sag_bus*n_ch);
        xa_y = tone_lpf(bad_xa_voice(x_hi, sag_ch, n_ch));
        sub_out = sub_base*(1.0-0.10*sag_ch*sag_ch);
        out = aa.clip(-0.98, 0.98, dc_block(sub_out+xa_y)*out_trim);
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
        sag_bus = coupled_spu_fault(bus_peak, sub_peak, n_shared);

        wetL = badxa_channel(sub_mid, hiL, sag_bus, nL);
        wetR = badxa_channel(sub_mid, hiR, sag_bus, nR);

        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
