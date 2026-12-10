// effects/harmtrm/harmtrm.dsp
//
// Stereo Brownface Harmonic / Bias / Opto Amp Tremolo ("HARM TRM") implemented in FAUST
//
// Hardware-Referenced Fender 6G12-A Brownface & Blackface Amp Tremolo Circuits:
//   - 3 Classic Amp Tremolo Modes (`Mode`):
//       * HARM : Fender 6G12-A Brownface "Harmonic Vibrato" — 1-pole RC LPF @ ~144 Hz
//                (220 kOhm / 5 nF) and 1-pole RC HPF @ ~636 Hz (250 pF / 1 MOhm) modulated
//                180-deg out of phase, creating the famous 144..636 Hz midrange transition
//                swirl (phaser / Uni-Vibe shimmer) with subtle 12AX7 tube warmth.
//       * BIAS : Tube bias-vary tremolo (Princeton / Tweed) — smooth rounded sine LFO
//                with subtle signal-dependent bias sag (loud strums bloom cleanly, tremolo
//                deepens naturally on decaying chords).
//       * OPTO : Blackface roach-optocoupler tremolo — asymmetrical photocell envelope
//                (faster LED rise, softer CdS decay trough) for classic surf / Smiths throb.
//   - Continuous `Spread` (0..100%) phase-shifts the Right channel LFO from 0 deg (classic
//     mono-linked amp tremolo) to 180 deg (wide stereo harmonic swirl / auto-pan).
//   - `Xover` trims the 6G12-A crossover pair around 144 Hz / 636 Hz (50 = authentic 6G12-A),
//     and `Rate` supports Zoom Tap Tempo / BPM sync (`[zoom:lfo_sync]`).
//
// Credits & Thanks: Leo Fender & Fender engineering team (6G12-A Brownface Harmonic Vibrato
// & Blackface optical/bias tremolo circuits); Merlin Blencowe / Valve Wizard (LFO analysis).

declare name "Harmonic Trem";
declare zd2_filename "XXHRMTRM";
declare zd2_id "06001400";
declare version "1.00";
declare zd2_display "HARM TRM";
declare zd2_badge "HT";
declare description "True-stereo Fender 6G12-A Brownface Harmonic Tremolo (144 Hz LPF / 636 Hz HPF out-of-phase split), Tube Bias-Vary, and Blackface Opto tremolo with stereo LFO spread and Tap Tempo sync. Thanks to Leo Fender & Valve Wizard.";
declare credits "Leo Fender (6G12-A Brownface Harmonic Tremolo & Blackface Opto/Bias Tremolo)";
declare zd2_dspload "12";
declare zd2_footswitch "true";

import("stdfaust.lib");
import("zoom.lib");

// ---- 6 Knobs + Trailing Footswitch ----
mode_sel = hslider("Mode[1][values:HARM|BIAS|OPTO][tooltip:Tremolo circuit (HARM = 6G12 Brownface harmonic, BIAS = tube bias-vary, OPTO = Blackface photocell).]", 0, 0, 2, 1);
rate_hz = hslider("Rate[2][zoom:lfo_sync][tooltip:LFO modulation speed (0.4..12.0 Hz, or Tap Tempo note subdivisions).]", 3.8, 0.4, 12.0, 0.1);
depth_knob = hslider("Depth[3][tooltip:Tremolo modulation depth (0 = dry tube warmth, 70 = lush vintage swirl, 100 = deep chop).]", 70, 0, 100, 1)*0.01:si.smoo;
xover_knob = hslider("Xover[4][tooltip:Harmonic crossover shift (50 = authentic 6G12-A 144 Hz / 636 Hz, 0 = darker, 100 = brighter).]", 50, 0, 100, 1)*0.01;
spread_k = hslider("Spread[5][tooltip:Stereo LFO phase spread (0 = mono-linked amp tremolo, 50 = 90-deg stereo swirl, 100 = 180-deg wide pan).]", 50, 0, 100, 1)*0.01:si.smoo;
level_knob = hslider("Level[6][curve:stock_vol][tooltip:Master output level (80 is unity).]", 80, 0, 100, 1):si.smoo;

// ---- 1. 6G12-A Crossover Frequencies & Mode Selectors (Control-Rate) ----
sel3(m, v0, v1, v2) = ba.if(m<0.5, v0, ba.if(m<1.5, v1, v2));

SR = ma.SR;
PI = ma.PI;

// Shift factor: 0.55x at 0 -> 1.0x at 50 (144 Hz / 636 Hz) -> 1.85x at 100
xo_scale = 0.55+0.90*xover_knob+0.40*xover_knob*xover_knob;
fc_lp = 144.0*xo_scale;
fc_hp = 636.0*xo_scale;

// 1-pole RC filter alphas (matches 6G12-A 6 dB/oct passive RC splitters)
a_lp = 1.0-exp(-2.0*PI*fc_lp/SR);
a_hp = 1.0-exp(-2.0*PI*fc_hp/SR);

// Smooth tube bias-sag follower (~18 ms attack / ~140 ms release) for BIAS mode
bias_att = 1.0-exp(-1.0/(0.018*SR));
bias_rel = 1.0-exp(-1.0/(0.140*SR));

// ---- 2. Stereo Phase-Spread LFO with Circuit-Accurate Waveforms ----
// Single Q31 sawtooth phasor `pL` in [0, 1); Right channel offset by `0.5 * spread_k` (0..180 deg)
pL = zm_lf_sawpos(rate_hz);
pR_raw = pL+0.5*spread_k;
pR = ba.if(pR_raw>=1.0, pR_raw-1.0, pR_raw);

// Convert phase [0, 1) -> smooth raised-cosine in [0, 1] using cubic polynomial on triangle
// (zero audio-rate sin/cos transcendentals on C674x)
is_harm = ba.if(mode_sel<0.5, 1.0, 0.0);
is_bias = ba.if((mode_sel>0.5)&(mode_sel<1.5), 1.0, 0.0);
is_opto = ba.if(mode_sel>1.5, 1.0, 0.0);

lfo_wave(p) = ba.if(is_opto>0.5, u*u, u*u*(3.0-2.0*u))
    with {
        u = 1.0-abs(2.0*p-1.0);
        // triangle 0 -> 1 -> 0
    };

lfoL = lfo_wave(pL);
lfoR = lfo_wave(pR);

// ---- 3. Mode Processing (HARM / BIAS / OPTO) ----
// Harmonic Tremolo channel: LPF (~144 Hz) and HPF (~636 Hz) modulated 180-deg out of phase,
// with 1.18x recombination makeup to compensate for the 144..636 Hz passive midrange transition
harm_ch(lfo, x) = (lp*g_lo+hp*g_hi)*1.18
    with {
        lp = zm_ema(a_lp, x);
        hp = x-zm_ema(a_hp, x);
        // At depth=0 both bands sit at 1.0; at depth=1 they crossfade 0..1.70 out of phase
        g_lo = 1.0+depth_knob*(0.70-1.70*lfo);
        g_hi = 1.0+depth_knob*(1.70*lfo-1.00);
    };

// Tube Bias-Vary envelope follower: loud guitar transients gently reduce tremolo depth (classic amp bloom)
env_ar(a_att, a_rel, x) = (step(x)~_)
    with {
        step(v, prev) = prev+ba.if(v>prev, a_att, a_rel)*(v-prev);
    };

// Standard Amplitude Tremolo (BIAS & OPTO) with waveform-matched perceived-loudness makeup
amp_mk = ba.if(is_opto>0.5, 1.12, 0.38);
amp_trem(lfo, eff_d, x) = x*(1.0-eff_d*(1.0-lfo))*(1.0+amp_mk*eff_d);

process(xL, xR) = outL*level_knob, outR*level_knob
    with {
        sig_pk = max(abs(xL), abs(xR));
        sig_env = env_ar(bias_att, bias_rel, sig_pk);
        bias_d = depth_knob*max(0.35, 1.0-min(0.65, sig_env*1.4));
        amp_d = ba.if(is_bias>0.5, bias_d, depth_knob);

        outL = ba.if(is_harm>0.5, harm_ch(lfoL, xL), amp_trem(lfoL, amp_d, xL));
        outR = ba.if(is_harm>0.5, harm_ch(lfoR, xR), amp_trem(lfoR, amp_d, xR));
    };
