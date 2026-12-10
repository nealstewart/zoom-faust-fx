// effects/badbus/badbus.dsp
//
// Bad Bus (Broken Series #4: Contact Disruptor x Failing I2S/S-PDIF Audio Bus)
// Pure digital counterpart to Bad Desk / Rot Saw / Sick Rat:
//   1. Word-clock PLL unlock: transients knock the sample clock down into harsh
//      zero-order-hold aliasing, then the PLL hunts back to full rate over Recov ms.
//   2. Signed 2's-complement integer wrap-around & MSB frame-slip: overflowing
//      bus words flip sign instantaneously (pure mathematical foldover, zero soft clip).
//   3. Floating / cold-soldered DAC data-bus pins: bistable fault intermittently
//      XOR-flips upper/mid DAC bits for authentic circuit-bent step-hash.
//   4. DAC ZOH freeze-latch on deep dropouts + 110 Hz sub-anchor preservation.

declare name "Bad Bus";
declare zd2_name "Bad Bus";
declare zd2_filename "XXBADBUS";
declare zd2_id "07001400";
declare version "1.00";
declare zd2_display "BAD BUS";
declare zd2_badge "BB";
declare description "Failing I2S/S-PDIF digital audio bus coupled with Contact Disruptor: word-clock PLL unlock, 2's-complement integer wrap-around, floating DAC data-pin bit-XOR, ZOH freeze-latch, and 110 Hz sub anchor.";
declare zd2_dspload "22";
declare zd2_intentional_aliasing "true";

import("stdfaust.lib");
import("zoom.lib");

// --- 9-Knob Broken Series Layout ---
// Page 1: Failing Digital Bus & DAC
wrap_knob = hslider("[0]Wrap[style:knob][tooltip:Bus overdrive into 2's-complement integer wrap-around and MSB frame-slip (0..100).]", 0.35, 0.0, 1.0, 0.001);
clock_knob = hslider("[1]Clock[style:knob][tooltip:Base word-clock divisor and PLL unlock floor (0 = full rate, 100 = deep staircase aliasing).]", 0.28, 0.0, 1.0, 0.001);
pins_knob = hslider("[2]Pins[style:knob][tooltip:Floating/cold-soldered DAC data-pin bit-XOR and quantization corruption (0..100).]", 0.45, 0.0, 1.0, 0.001);
tone_knob = hslider("[3]Tone[style:knob][tooltip:Post-DAC reconstruction LPF to tame wrap/aliasing fizz (0 = dark 2.2 kHz, 78 = crisp, 100 = raw 19.5 kHz).]", 0.78, 0.0, 1.0, 0.001);

// Page 2: Broken PLL/Contact Engine + Mix
shape_raw = hslider("[4]Fault[style:knob][tooltip:Fault character from dense oxidized serial jitter (0) to sparse bus dropouts (1).]", 0.40, 0.0, 1.0, 0.001);
sag_knob = hslider("[5]Sag[style:knob][tooltip:Coupled word-clock PLL unlock, frame-slip, pin-XOR, and ZOH latch depth.]", 0.65, 0.0, 1.0, 0.001);
recov_raw = hslider("[6]Recov[style:knob][tooltip:Squared PLL re-lock recovery time (2 ms micro-slip to 400 ms sluggish clock hunt).]", 0.32, 0.0, 1.0, 0.001);
mix_knob = hslider("[7]Mix[style:knob][tooltip:Parallel dry/wet blend (100 = full failing digital bus, 70-85 preserves punch).]", 0.85, 0.0, 1.0, 0.001);

// Page 3: Output Trim
level_knob = hslider("[8]Level[style:knob][curve:stock_vol][tooltip:Output level (80 is unity at nominal MS-70CDR+ bus level).]", 80, 0, 100, 1):si.smoo;

SR = ma.SR;
PI = ma.PI;

// --- Block-Rate Broken Series Coefficients (sweet-spot ~54 Hz fault bandwidth) ---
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

// Base word-clock phase step (SR-invariant: 44.1 kHz down to ~2.8 kHz)
sr_scale = 44100.0/SR;
clk_base = sr_scale/(1.0+14.5*clock_knob*clock_knob);

// Bus overdrive gain before 2's-complement wrap (unity at Wrap=0, brutal multi-fold scream at Wrap=1)
bus_gain = 1.0+1.8*wrap_knob+10.2*wrap_knob*wrap_knob;

// Base DAC bit-depth quantizer levels (from 12-bit clean down to 4-bit crunch)
q_levels = max(14.0, 2048.0*pow(0.007, pins_knob*0.82));

// Uniform [-1,+1) wrapped noise has RMS = 1/sqrt(3) ≈ 0.577 (+9 dB over 0.20 RMS drums).
// Compensate wrapped output RMS back to true unity (~0.20-0.23 RMS) across the entire Wrap sweep.
wrap_norm = 1.0/(1.0+1.65*wrap_knob);
pins_comp = 1.0/(1.0+0.82*pins_knob*pins_knob);
out_trim = 1.02*level_knob;

// Post-DAC reconstruction LPF (2.2 kHz .. 19.5 kHz, SR-relative)
fc_tone = 2200.0*pow(19500.0/2200.0, tone_knob);
alpha_tone = 1.0-exp(-2.0*PI*min(fc_tone, 0.45*SR)/SR);

// --- SR-Relative Filters & Envelope Followers ---
alpha_hpf = 1.0-exp(-2.0*PI*22.0/SR);
alpha_dc = 1.0-exp(-2.0*PI*18.0/SR);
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

// --- Shared Linked-Stereo PLL / Bus Fault Rail ---
coupled_bus_fault(bus_peak, sub_peak, n_shared) = (sag_bus, delta_sag)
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

// --- Signed 2's-Complement Integer Wrap-Around in [-1, +1) ---
wrap2s(x) = x-2.0*floor((x+1.0)*0.5);

// --- Floating / Cold-Soldered DAC Data-Pin Bit-XOR ---
// Operates on 12-bit signed word; zero-mean bipolar XOR so faults stay DC-clean,
// and exact 0 on silence (zero idle buzz).
dac_pin_corrupt(x, sag_ch, n_ch) = ba.if(abs(x)<1.0e-5, 0.0, y_out)
    with {
        // Quantize to current bus resolution
        q_step = max(8.0, q_levels*(1.0-0.78*sag_ch*pins_knob));
        xq = floor(aa.clip(-1.0, 1.0, x)*q_step+0.5)/q_step;

        // 12-bit signed integer word (-2047..+2047)
        w12 = int(aa.clip(-2047.0, 2047.0, xq*2047.0));

        // Bistable floating pin bitmask: flips upper DAC pins (bits 8, 9, 10)
        // during faults — sign-symmetric so bit-flips stay DC-clean while screaming
        p_act = (0.28+0.72*sag_ch)*pins_knob;
        b8 = ba.if((p_act>0.12)&(abs(n_ch)>0.15), 256, 0);
        b9 = ba.if((p_act>0.30)&(abs(n_ch)>0.28), 512, 0);
        b10 = ba.if((p_act>0.52)&(abs(n_ch)>0.42), 1024, 0);
        mask = b8+b9+b10;

        // Bitwise XOR on magnitude while preserving sign-symmetric zero mean
        w_abs = ba.if(w12>=0, w12, -w12);
        w_mag = (w_abs)xor(mask);
        w_xor = ba.if(w12>=0, w_mag, -w_mag)/2047.0;
        y_out = xq+pins_knob*min(1.0, 0.35+sag_ch*1.25)*(w_xor-xq);
    };

// --- Word-Clock PLL Unlock + ZOH Freeze-Latch ---
// Drops clock step on sag and freezes last word when deep bus dropout hits.
pll_zoh(x, sag_ch, freeze_trig) = (step(x, sag_ch, freeze_trig)~(_, _)):!, !, _
    with {
        step(u, s, frz, ph, hold) = next_ph, next_hold, next_hold
            with {
                // PLL unlocks downward on sag, hunting back smoothly as s decays
                pll_drop = 1.0-0.90*s*sqrt(s);
                clk_step = max(0.015*sr_scale, clk_base*pll_drop);
                ph_sum = ph+clk_step;
                tk = ba.if((ph_sum>=1.0)&(frz<0.5), 1.0, 0.0);
                next_ph = ba.if(ph_sum>=1.0, ph_sum-floor(ph_sum), ph_sum);
                next_hold = ba.if(tk>0.5, u, hold);
            };
    };

// --- Per-Channel Failing I2S Bus Processor ---
badbus_channel(sub_base, x_hi, sag_bus, delta_sag, n_ch, env_sig) = out
    with {
        sag_ch = aa.clip(0.0, 0.995, sag_bus+0.12*sag_bus*n_ch);
        freeze_trig = ba.if((sag_ch>0.74)&(n_ch>0.25), 1.0, 0.0);

        // 1. Frame-slip gain jump + 2's-complement integer wrap-around
        //    Re-impose a fast dynamic envelope so wrap scream explodes on hits
        //    and breathes with the groove instead of flattening into a +9 dB wall.
        slip_gain = bus_gain*(1.0+2.10*sag_ch*sag_ch*(0.35+0.65*wrap_knob));
        dyn_env = 0.22+0.78*sqrt(min(1.0, env_ud(0.001, 0.055, x_hi)*4.5));
        wrapped = wrap2s(x_hi*slip_gain)*wrap_norm*(1.0+wrap_knob*(dyn_env-1.0));

        // 2. Floating DAC data-bus pin bit-XOR & quantization (level-compensated)
        pinned = dac_pin_corrupt(wrapped, sag_ch, n_ch)*pins_comp;

        // 3. Word-clock PLL unlock & ZOH freeze-latch
        clocked = pll_zoh(pinned, sag_ch, freeze_trig);

        // 4. Signal-gated clock-edge feedthrough burst on fault attack
        clk_chirp = env_sig*delta_sag*(0.35+0.65*pins_knob)*n_ch*0.42;

        // 5. Post-DAC Tone LPF + recombine with 110 Hz sub anchor (sub stays untouched & solid)
        sub_out = sub_base*(1.0-0.10*sag_ch*sag_ch);
        summed = sub_out+tone_lpf(clocked+clk_chirp);

        out = aa.clip(-0.98, 0.98, dc_block(summed)*out_trim);
    };

process(xL, xR) = (outL, outR)
    with {
        nL = no.noises(2, 0);
        nR = no.noises(2, 1);
        n_shared = 0.7071*(nL+nR);

        // 110 Hz sub anchor + hi-band split
        x_mid = 0.5*(xL+xR);
        sub_mid = sub_lp(input_hpf(x_mid));
        hiL = xL-sub_mid;
        hiR = xR-sub_mid;

        bus_peak = max(abs(xL), abs(xR));
        sub_peak = abs(sub_mid);
        env_sig = min(1.0, env_ud(0.001, 0.060, bus_peak*4.0));

        rail = coupled_bus_fault(bus_peak, sub_peak, n_shared);
        sag_bus = rail:_, !;
        delta_sag = rail:!, _;

        wetL = badbus_channel(sub_mid, hiL, sag_bus, delta_sag, nL, env_sig);
        wetR = badbus_channel(sub_mid, hiR, sag_bus, delta_sag, nR, env_sig);

        outL = xL+mix_knob*(wetL-xL);
        outR = xR+mix_knob*(wetR-xR);
    };
