// effects/luxtdly/luxtdly.dsp
//
// Lux Tape Delay ("LUX TDLY") — True-Stereo Multi-Head 6-Format Tape Echo
//
// Expands `luxtape`'s 4x-oversampled Jiles-Atherton magnetic hysteresis and 6-format
// tape physics directly into a regenerative true-stereo multi-head tape echo loop
// (2 x 65,536-float SDRAM ring buffers = 512 KB, up to 1200 ms + BPM sync):
//   1. 4 Multi-Head Tape Echo Topologies (`Mode`):
//        - SINGLE : Classic single-head stereo tape echo (subtle 1.015x R head-gap spread)
//        - DUAL   : Dual playhead stereo bounce (Main 1.0*T + staggered 0.667*T L / 0.5*T R)
//        - TRI    : RE-201 Space Echo 3-head pattern (0.333*T + 0.667*T + 1.0*T)
//        - PING   : True stereo Ping-Pong tape echo (L -> R -> L bouncing repeats)
//   2. 6 Physical Tape Formats Inside the Feedback Loop (`Format`):
//        - 30IPS (AES mastering), REEL (15 IPS studio), 7.5IPS (vintage reel),
//          CRO2 (Type II chrome), FERRIC (Type I warm), VHS (linear video tape)
//        - Every repeat passes through discrete FET preamp bloom, format pre-emphasis,
//          4x-oversampled (176.4 kHz) Jiles-Atherton magnetic hysteresis + polyphase
//          elliptic halfband decimator, DC blocker, de-emphasis, and bandwidth ceiling
//          so repeats progressively warm, thicken, and self-limit into musical tape
//          self-oscillation near max feedback.
//   3. Organic Transport Mechanics (`Flutter` & `Time`):
//        - Dual-rate quadrature wow & flutter LFOs + Brownian pinch-roller drift
//        - Bass-weighted capstan motor drag (transient pitch dip on heavy low end)
//        - FM-to-AM playhead spacing-loss modulation (flutter & drift shimmer HF loss)
//        - Mechanical capstan inertia on `Time` sweeps for authentic tape pitch-warble
//        - Signal-gated oxide modulation noise (zero idle noise when input is silent)
//   4. Constant-Dry Dry/Wet `Mix`, Unity-Calibrated Stock `Level`, and Trailing `ON/OFF` Footswitch.
//
// Credits & Thanks: Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis model).

declare name "Lux TDly";
declare zd2_filename "XXLUXTDL";
declare zd2_id "080013c0";
declare version "1.00";
declare zd2_display "LUX TDLY";
declare zd2_badge "TD";
declare description "True-stereo multi-head 6-format tape echo expanding Lux Tape's 4x-oversampled Jiles-Atherton hysteresis, FET bloom, capstan drag, Brownian drift, and FM-to-AM dropouts into a regenerative tape delay loop (Single, Dual, Tri-head, Ping-Pong) with BPM sync and trailing bypass. Thanks to Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis).";
declare credits "Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis model)";
declare zd2_dspload "48";
declare zd2_footswitch "true";
declare zd2_sdram_limit "705600";

import("stdfaust.lib");
import("zoom.lib");
import("helpers.lib");

// ---- 9 Knobs + Trailing Footswitch Toggle (3 Pages on Zoom MS-70CDR+) ----
// Page 1: Tape Transport & Head Topology
mode_sel = hslider("Mode[1][values:SINGLE|DUAL|TRI|PING][tooltip:Tape head topology (SINGLE = classic stereo tape echo, DUAL = staggered 2-head bounce, TRI = RE-201 3-head wash, PING = stereo ping-pong).]", 0, 0, 3, 1);
fmt_sel = hslider("Format[2][values:30IPS|REEL|7.5IPS|CRO2|FERRIC|VHS][tooltip:Tape format inside the echo loop (30IPS = mastering AES, REEL = 15 IPS studio, 7.5IPS = vintage reel, CRO2 = Type II chrome, FERRIC = Type I warm, VHS = linear video tape).]", 1, 0, 5, 1);
time_click = hslider("Time[3][time_sync:20..1200][tooltip:Tape delay time: 20..1200 ms (clicks 0..1180), then 1/16..1/4. synced to pedal BPM.]", 340, 0, 1187, 1);
fdbk_k = hslider("Fdbk[4][tooltip:Tape loop feedback / regeneration (0..98%; blooms into warm magnetic self-oscillation near max).]", 48, 0, 98, 1);

// Page 2: Magnetic Saturation, Tone, Mechanics & Mix
drive = hslider("Drive[5][tooltip:Record preamp FET bloom & Jiles-Atherton magnetic flux saturation inside the tape loop (0..100).]", 50, 0, 100, 1)*0.01;
tone = hslider("Tone[6][tooltip:Playhead HF contour, NAB/IEC de-emphasis & progressive repeat darkening (0 = dark vintage tape, 100 = bright fresh tape).]", 55, 0, 100, 1)*0.01;
flutter = hslider("Flutter[7][tooltip:Wow, flutter, Brownian pinch-roller drift, capstan drag, and FM-to-AM spacing-loss shimmer (0..100).]", 30, 0, 100, 1)*0.01;
mix_k = hslider("Mix[8][tooltip:Dry/Wet blend (0 = dry, 50 = unity dry + wet, 100 = 100% wet).]", 45, 0, 100, 1);

// Page 3: Output & Trails
level = hslider("Level[9][curve:stock_vol][tooltip:Master output level (80 is unity at nominal MS-70CDR+ bus).]", 80, 0, 100, 1):si.smoo;

SR = ma.SR;
PI = ma.PI;
BUF_N = 65536;
D_MIN = 4.0;
D_MAX = 65200.0;
// ~1478 ms ceiling (ample headroom for 1200 ms + wow/flutter/drag)

mode_i = int(aa.clip(0.0, 3.0, floor(mode_sel+0.5)));
fmt_i = int(aa.clip(0.0, 5.0, floor(fmt_sel+0.5)));

// Division-free 1 - exp(-2*pi*hz/SR) and 1 - exp(-1/(0.001*ms*SR)) helpers
ema_hz(hz) = u*(1.0-u*(0.47537-u*(0.12210-0.01324*u)))
    with {
        u = min(3.0, 2.0*PI*hz/SR);
    };
ema_ms(ms) = u*(1.0-0.5*u)
    with {
        u = min(0.25, 1.0/(0.001*ms*SR));
    };

// ---- 0. Format Voicing Tables (Control-Rate, SR-Relative Hz & ms) ----
// Order: 0=30IPS, 1=REEL(15IPS), 2=7.5IPS, 3=CRO2, 4=FERRIC, 5=VHS
fmt_pre_base = ba.selectn(6, fmt_i, 0.28, 0.45, 0.65, 0.95, 1.25, 1.30);
fmt_pre_tone = 0.34;
fmt_pre_hz = ba.selectn(6, fmt_i, 9095.0, 3183.1, 2273.6, 2273.6, 1326.3, 1100.0);
fmt_pre_a = ema_hz(fmt_pre_hz);

fmt_de_base = ba.selectn(6, fmt_i, 0.30, 0.48, 0.56, 0.66, 0.74, 0.78);
fmt_de_a = fmt_pre_a;

// Magnetic coercivity / headroom & asymmetry (auto-level trimmed via fmt_trim)
fmt_a0 = ba.selectn(6, fmt_i, 0.80, 0.72, 0.68, 0.62, 0.56, 0.54);
fmt_a_drv = 0.30;
fmt_drv_scale = ba.selectn(6, fmt_i, 0.90, 1.00, 1.12, 1.22, 1.35, 1.40);
fmt_asym = ba.selectn(6, fmt_i, 0.80, 0.95, 1.10, 1.05, 1.25, 1.30);
fmt_trim = ba.selectn(6, fmt_i, 1.16, 1.00, 0.80, 0.60, 0.46, 0.44);

// HF bandwidth ceiling (Hz) and loop DC/LF high-pass cutoff (Hz)
// Slightly higher LF floor inside the feedback loop (32..95 Hz) prevents sub-bass mud on long trails
fmt_bw_hz = ba.selectn(6, fmt_i, 16000.0, 12500.0, 8800.0, 6200.0, 4400.0, 3400.0);
fmt_dc_hz = ba.selectn(6, fmt_i, 32.0, 38.0, 45.0, 55.0, 65.0, 95.0);
fmt_dc_p = 1.0-ema_hz(fmt_dc_hz);

// Transport wow/flutter rates (Hz) and depth multiplier
wow_hz = ba.selectn(6, fmt_i, 0.38, 0.55, 0.75, 1.25, 1.40, 1.55);
flt_hz = ba.selectn(6, fmt_i, 5.20, 6.35, 6.80, 7.20, 7.80, 8.40);
fmt_mod_scale = ba.selectn(6, fmt_i, 0.65, 1.00, 1.25, 1.50, 1.85, 2.00);

// Format-scaled oxide modulation noise (strictly signal-gated so idle floor is 0.0)
fmt_hiss_max = ba.selectn(6, fmt_i, 0.0012, 0.0020, 0.0045, 0.0110, 0.0220, 0.0320);

// ---- 1. Mode Topology Tables (Control-Rate) ----
// Order: 0=SINGLE, 1=DUAL, 2=TRI, 3=PING
same_fb_mul = ba.selectn(4, mode_i, 0.90, 0.84, 0.80, 0.00);
cross_fb_mul = ba.selectn(4, mode_i, 0.10, 0.16, 0.20, 1.00);
r_time_mul = ba.selectn(4, mode_i, 1.015, 1.00, 1.00, 1.00);
head2_gain = ba.selectn(4, mode_i, 0.00, 0.62, 0.58, 0.00);
head1_gain = ba.selectn(4, mode_i, 0.00, 0.00, 0.45, 0.00);
wet_mode_nrm = ba.selectn(4, mode_i, 1.00, 0.78, 0.66, 1.00);
is_ping = ba.if(mode_i==3, 1.0, 0.0);

// ---- 2. Delay Time (BPM-Synced + Mechanical Capstan Inertia), Feedback & Mix ----
time_ms = zm_time_sync_ms(time_click, 20.0, 1200.0, zm_bpm);
// Mechanical capstan inertia (~28 ms EMA) for smooth tape-speed pitch slewing on Time turns
alpha_time = ema_ms(28.0);
time_s = zm_ema(alpha_time, aa.clip(441.0, 53500.0, zm_ms2samp(time_ms)));

// Feedback scales up to 1.04 at Fdbk=98% (magnetic hysteresis ceiling keeps self-oscillation warm & bounded)
fb_g = (fdbk_k*0.01)*1.06:si.smoo;

// Single-smoother constant-dry Zoom / Strymon mix
mix_s = (mix_k*0.01):si.smoo;
dry_g = min(1.0, 2.0*(1.0-mix_s));
wet_g = min(1.0, 2.0*mix_s);

// ---- 3. 4x-Oversampled Jiles-Atherton Magnetic Hysteresis (Sweet-Spot Bias = 0.52) ----
ja_a = fmt_a0-fmt_a_drv*drive;
ja_inv_a = 1.05/ja_a;
ja_k = 0.47875;
ja_c = 0.663;
// calibrated studio AC bias sweet spot (Bias ~= 52%)
ja_1mc = 1.0-ja_c;
ja_1mc_inv_k = ja_1mc/max(0.04, ja_1mc*ja_k);
ja_9c_inv_a = 9.0*ja_c*ja_inv_a;
ja_leak2 = 1.0-ema_ms(2.0*75.6);

ja_step_4x(h_prev, h_curr, m_prev) = m3, y0, y1
    with {
        stp = 0.25*(h_curr-h_prev);
        h2 = h_prev+2.0*stp;
        m1 = zm_ja_hyst2_step(m_prev, h_prev, stp, ja_inv_a, ja_9c_inv_a, ja_1mc_inv_k, ja_leak2);
        m3 = zm_ja_hyst2_step(m1, h2, stp, ja_inv_a, ja_9c_inv_a, ja_1mc_inv_k, ja_leak2);
        y0 = zm_soft_clip(1.45*m1);
        y1 = zm_soft_clip(1.45*m3);
    };

// 2-branch polyphase elliptic halfband IIR decimator (88.2 kHz -> 44.1 kHz, -36..-47 dB stopband)
hb_decimate_2x(y0, y1) = 0.5*(zm_allpass1(0.236471, y1)+zm_allpass1(0.714542, y0));
tape_sat_4x(h) = (ja_step_4x(h', h)~_):(!, _, _):hb_decimate_2x;

// ---- 4. Preamp Bloom, Pre/De-Emphasis, Tone & Dynamic Spacing Loss ----
lp1(a, x) = si.smooth(1.0-a, x);
dc_block(x) = x-si.smooth(fmt_dc_p, x);
pre_emph(x) = x+(fmt_pre_base+fmt_pre_tone*tone)*(x-lp1(fmt_pre_a, x));
de_emph(x) = x-(fmt_de_base+0.10-0.34*tone)*(x-lp1(fmt_de_a, x));

// Discrete FET / input-transformer preamp bloom (division-free)
pre_norm = 1.0/(1.0+0.82*drive);
pre_stage(x) = (u_b+0.08*drive*u_b2)*(1.0-0.12*drive*min(2.0, u_b2))*pre_norm
    with {
        u_b = x*(1.0+0.85*drive);
        u_b2 = u_b*u_b;
    };

// Format-calibrated tape gain staging (unity repeat gain at Drive=50 so Fdbk behaves predictably)
in_gain = (1.05+1.95*drive+2.80*drive*drive*drive)*fmt_drv_scale;
dc_asym = 0.042*(0.35+0.65*drive)*fmt_asym;
makeup = (1.92/(1.0+1.85*drive+4.45*drive*drive))*fmt_trim;

// Tone-controlled HF bandwidth ceiling (modulated slightly by flutter/drift for FM-to-AM shimmer)
bw_hz_eff = min(18000.0, fmt_bw_hz*(0.28+1.15*tone*tone));
bw_a_base = ema_hz(bw_hz_eff);

// Asymmetric attack/release envelope follower (0 trig, 1 state word)
env_ar(att, rel, x) = (step(abs(x))~_)
    with {
        step(v, prev) = prev+ba.if(v>prev, att, rel)*(v-prev);
    };

// Stereo-decorrelated Brownian pinch-roller drift & signal-gated modulation noise
n_raw = no.noises(2, 0);
n_raw_r = no.noises(2, 1);
alpha_drift = ema_hz(3.16);
drift_l = aa.clip(-1.0, 1.0, lp1(alpha_drift, n_raw)*32.0);
drift_r = aa.clip(-1.0, 1.0, lp1(alpha_drift, n_raw_r)*32.0);

// ---- 5. Organic Wow, Flutter, Brownian Drift & FM-to-AM Dropouts ----
wow_l = zm_osc(wow_hz);
wow_r = zm_oscp(wow_hz, 1.5707963);
flt_l = zm_osc(flt_hz);
flt_r = zm_oscp(flt_hz, 2.0943951);

// Up to ~2.8 ms peak wow/flutter excursion at Flutter=100 (scales by format)
mod_depth = flutter*flutter*(0.001*2.80*SR)*fmt_mod_scale;

// FM-to-AM tape lift/skew coupling: flutter & drift modulate playhead HF bandwidth
drop_l = max(0.0, 0.55*flt_l+0.45*drift_l)*flutter*0.32;
drop_r = max(0.0, 0.55*flt_r+0.45*drift_r)*flutter*0.32;
bw_a_l = max(0.06, bw_a_base*(1.0-drop_l));
bw_a_r = max(0.06, bw_a_base*(1.0-drop_r));

// Complete tape record-to-reproduce channel placed inside the regenerative delay loop
tape_loop_ch(hiss, bw_a, x) = x:pre_stage:pre_emph:*(in_gain):+(dc_asym):tape_sat_4x:+(hiss):dc_block:de_emph:lp1(bw_a):*(makeup);

// ---- 6. Stereo Multi-Head SDRAM Tape Delay Tank (2 x 65,536 floats = 512 KB) ----
tape_echo_tank(xL, xR, hissL, hissR, modL, modR, wL, wR) = nwL, nwR, wetL, wetR
    with {
        // Head 3 (Main delay time T), Head 2 (0.667*T L / 0.5*T R in DUAL, 0.667*T in TRI),
        // Head 1 (0.333*T in TRI) — all sharing the same stereo SDRAM tape loop buffer!
        d3L = aa.clip(D_MIN, D_MAX, time_s+modL);
        d3R = aa.clip(D_MIN, D_MAX, time_s*r_time_mul+modR);
        d2L = aa.clip(D_MIN, D_MAX, time_s*0.6666667+modL*0.67);
        d2R = aa.clip(D_MIN, D_MAX, time_s*ba.if(mode_i==1, 0.5000000, 0.6666667)+modR*0.55);
        d1L = aa.clip(D_MIN, D_MAX, time_s*0.3333333+modL*0.33);
        d1R = aa.clip(D_MIN, D_MAX, time_s*0.3500000+modR*0.35);

        // 2-point linear Lagrange reads keep SDRAM bandwidth & C674x cycles lean for 3 heads
        t3L = de.fdelay1(BUF_N, d3L, wL);
        t3R = de.fdelay1(BUF_N, d3R, wR);
        t2L = de.fdelay1(BUF_N, d2L, wL);
        t2R = de.fdelay1(BUF_N, d2R, wR);
        t1L = de.fdelay1(BUF_N, d1L, wL);
        t1R = de.fdelay1(BUF_N, d1R, wR);

        // Feedback return (Head 3 + subtle Head 2 glue in TRI mode)
        fb_srcL = t3L+ba.if(mode_i==2, 0.18*t2L, 0.0);
        fb_srcR = t3R+ba.if(mode_i==2, 0.18*t2R, 0.0);
        fbL = (same_fb_mul*fb_srcL+cross_fb_mul*fb_srcR)*fb_g;
        fbR = (same_fb_mul*fb_srcR+cross_fb_mul*fb_srcL)*fb_g;

        // Ping-pong mono-to-L injection vs true-stereo injection
        injL = ba.if(is_ping>0.5, 0.7071068*(xL+xR), xL);
        injR = ba.if(is_ping>0.5, 0.0, xR);

        // Record head + magnetic tape hysteresis + reproduce EQ directly in the loop
        nwL = zm_soft_clip(tape_loop_ch(hissL, bw_a_l, injL+fbL));
        nwR = zm_soft_clip(tape_loop_ch(hissR, bw_a_r, injR+fbR));

        // Multi-head wet sum with mode-calibrated level normalization
        wetL = (t3L+head2_gain*t2L+head1_gain*t1L)*wet_mode_nrm;
        wetR = (t3R+head2_gain*t2R+head1_gain*t1R)*wet_mode_nrm;
    };

process(xL, xR) = (xL, xR, (tape_echo_tank(xL, xR, hiss_l, hiss_r, mod_l, mod_r)~(_, _):!, !, _, _)):mix_out
    with {
        // Bass-weighted capstan motor drag (252 Hz LPF, 2.8 ms attack, 37.8 ms release)
        alpha_bass = ema_hz(252.0);
        att_drag = ema_ms(2.8);
        rel_drag = ema_ms(37.8);
        bass_in = lp1(alpha_bass, 0.5*(xL+xR));
        drag_env = env_ar(att_drag, rel_drag, bass_in);
        drag_ms = drag_env*(0.08+0.42*drive)*flutter*(0.35+0.65*flutter)*fmt_mod_scale;
        drag_samps = 0.001*drag_ms*SR;

        // Signal-gated oxide modulation noise (strictly 0.0 when input is silent -> zero idle noise)
        mod_noise_amt = fmt_hiss_max*min(1.0, drag_env*3.5);
        hiss_l = n_raw*mod_noise_amt;
        hiss_r = n_raw_r*mod_noise_amt;

        mod_l = mod_depth*(0.55*wow_l+0.23*flt_l+0.22*drift_l)+drag_samps;
        mod_r = mod_depth*(0.55*wow_r+0.23*flt_r+0.22*drift_r)+drag_samps;

        mix_out(dL, dR, wL, wR) = (dL*dry_g+wL*wet_g)*level, (dR*dry_g+wR*wet_g)*level;
    };
