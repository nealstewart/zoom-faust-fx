"""20 adversarial real-Faust end-to-end tests targeting every postprocess component.

Each test compiles a real Faust .dsp via external `faust` CLI -> `zoom_faust_fx.postprocess`
(allowlist, models, c_ast, c_backend, rewriter, emitter) -> static C invariant checks ->
Zig native DLL compilation -> `KernelHarness` audio execution.
"""
from __future__ import annotations

import math
import re
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import c_harness
from c_harness import KernelHarness
from zoom_faust_fx.faust_bridge import compile_dsp_to_kernel


def _has_faust_cli() -> bool:
    return bool(shutil.which("faust") or Path(r"C:\Program Files\Faust\bin\faust.exe").is_file())


def _has_zig() -> bool:
    try:
        return bool(c_harness.find_zig_exe())
    except Exception:
        return False


def _hdr(idx: int) -> str:
    return (
        f'declare name "Adv{idx:02d}";\n'
        f'declare zd2_filename "XXA{idx:02d}";\n'
        f'declare zd2_id "0700{0x1A00 + idx:04x}";\n'
        f'declare version "1.00";\n'
        f'declare zd2_display "ADV{idx:02d}";\n'
        f'declare zd2_badge "A{idx % 10}";\n'
        f'declare zd2_dspload "40";\n'
        f'import("stdfaust.lib");\n'
        f'import("zoom.lib");\n'
    )


ADVERSARIAL_PASS_CASES: list[tuple[str, str]] = [
    (
        "01_env_mod_lfo_rate",
        _hdr(1)
        + """
rate = hslider("Rate[1]", 40, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = xL * l1, xR * l2 with {
    env = an.amp_follower_ud(0.005, 0.050, max(abs(xL), abs(xR)));
    hz  = 2.0 + 20.0 * rate + 10.0 * env;
    l1  = zm_osc(hz);
    l2  = zm_osccos(hz);
};
""",
    ),
    (
        "02_cascaded_smoo_lfo",
        _hdr(2)
        + """
p = hslider("Rate[1]", 50, 0, 100, 1) * 0.01 : si.smoo : si.smoo;
process(xL, xR) = xL * (0.5 + 0.5 * zm_osc(1.0 + 30.0 * p)), xR * (0.5 + 0.5 * zm_oscp(1.0 + 30.0 * p, 3.14159 * p));
""",
    ),
    (
        "03_shared_ftemp_dual_osc",
        _hdr(3)
        + """
r = hslider("Rate[1]", 60, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = xL * zm_osc(f), xR * zm_osc(f * 1.02) with {
    f = 40.0 + 400.0 * r * r;
};
""",
    ),
    (
        "04_lfo_sync_hz_knob",
        _hdr(4)
        + """
r = hslider("Rate[1][lfo_sync:0.1..10.0]", 20, 0, 100, 1);
process(xL, xR) = xL * (0.5 + 0.5 * l), xR * (0.5 - 0.5 * l) with {
    hz = zm_lfo_sync_hz(r, 0.1, 10.0, 0.1, zm_bpm);
    l  = zm_osc(hz);
};
""",
    ),
    (
        "05_all_11_lfo_shapes",
        _hdr(5)
        + """
r = hslider("Rate[1]", 50, 0, 100, 1) * 0.01;
process(xL, xR) = xL * (0.5 + 0.05 * s1), xR * (0.5 + 0.05 * s2) with {
    f  = 2.0 + 10.0 * r;
    s1 = zm_osc(f) + zm_osccos(f) + zm_oscp(f, 1.0) + zm_lf_saw(f) + zm_lf_sawpos(f) + zm_lf_sawpos_phase(f, 0.5);
    s2 = zm_lf_triangle(f) + zm_lf_trianglepos(f) + zm_lf_squarewave(f) + zm_lf_squarewavepos(f) + zm_lf_sh(f);
};
""",
    ),
    (
        "06_negative_lfo_rate_clamp",
        _hdr(6)
        + """
r = hslider("Rate[1]", 10, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = xL * (0.5 + 0.4 * zm_osc(-5.0 + 10.0 * r)), xR * (0.5 + 0.4 * zm_lf_triangle(-2.0 + 4.0 * r));
""",
    ),
    (
        "07_high_freq_lfo_12khz",
        _hdr(7)
        + """
r = hslider("Freq[1]", 80, 0, 100, 1) * 0.01;
process(xL, xR) = xL * zm_osc(2000.0 + 10000.0 * r), xR * zm_osccos(2000.0 + 10000.0 * r);
""",
    ),
    (
        "09_nested_div_and_int_div",
        _hdr(9)
        + """
p = hslider("Amt[1]", 50, 0, 100, 1) * 0.01 : si.smoo;
m = hslider("Mode[2][style:menu{'A':0;'B':1;'C':2;'D':3}]", 2, 0, 3, 1);
process(xL, xR) = yL, yR with {
    im = int(m) / 2;
    k  = 0.5 + 0.25 * float(im);
    yL = k * (xL / (1.0 + abs(xR) / (0.5 + p)));
    yR = k * (xR / (1.0 + abs(xL) / (0.5 + p)));
};
""",
    ),
    (
        "10_pow_db2lin_log_exp",
        _hdr(10)
        + """
f = hslider("Freq[1][scale:log]", 440, 80, 4000, 1) : si.smoo;
g = hslider("Gain[2]", 50, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = yL, yR with {
    lin = ba.db2linear((g - 0.5) * 12.0);
    s   = exp(-0.5 * g) * pow(2.0, g * 0.5);
    yL  = fi.lowpass(1, f, xL) * lin * s / (1.0 + log(1.0 + abs(xL)));
    yR  = fi.lowpass(1, f, xR) * lin * s / (1.0 + log(1.0 + abs(xR)));
};
""",
    ),
    (
        "11_selectn4_const_and_nonconst",
        _hdr(11)
        + """
m = hslider("Mode[1][style:menu{'A':0;'B':1;'C':2;'D':3}]", 2, 0, 3, 1);
process(xL, xR) = yL, yR with {
    cg = ba.selectn(4, int(m), 0.4, 0.7, 1.0, 1.3);
    yL = cg * ba.selectn(4, int(m), xL, ma.tanh(xL * 3.0), xL - 0.3 * xL * xL * xL, -xL);
    yR = cg * ba.selectn(4, int(m), xR, ma.tanh(xR * 3.0), xR - 0.3 * xR * xR * xR, -xR);
};
""",
    ),
    (
        "12_nested_ba_if_and_div",
        _hdr(12)
        + """
t = hslider("Thresh[1]", 20, 0, 100, 1) * 0.001 : si.smoo;
process(xL, xR) = f(xL), f(xR) with {
    f(x) = ba.if(abs(x) > t, ba.if(x > 0.0, x / (1.0 + abs(x)), x / (1.0 + 1.5 * abs(x))), x * 0.25);
};
""",
    ),
    (
        "13_multi_tap_shift_loop",
        _hdr(13)
        + """
p = hslider("Spread[1]", 50, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = fir(xL), fir(xR) with {
    fir(x) = 0.4 * x + 0.2 * p * de.delay(8, 3, x) + 0.2 * p * de.delay(8, 6, x) + 0.2 * de.delay(8, 7, x);
};
""",
    ),
    (
        "14_sdram_4line_cross_fb",
        _hdr(14)
        + """
t = hslider("Time[1]", 40, 0, 100, 1) * 0.01 : si.smoo;
fb = hslider("FB[2]", 35, 0, 100, 1) * 0.006 : si.smoo;
process(xL, xR) = (xL, xR) : ((+, +) : (d1, d2)) ~ (*(fb), *(fb) : (_, _) : (swap_fb)) with {
    d1(u) = zm_fdelay3(aa.clip(8.0, 3900.0, 120.0 + 800.0 * t), u);
    d2(u) = zm_fdelay1(aa.clip(8.0, 3900.0, 160.0 + 900.0 * t), u);
    swap_fb(a, b) = zm_fdelay2(64.0, b), zm_fdelay(96.0, a);
};
""",
    ),
    (
        "15_time_sync32_and_unlatch_fsw",
        _hdr(15)
        + """
t = hslider("Time[1][time_sync:20..400]", 120, 20, 400, 1);
process(xL, xR) = yL, yR with {
    ms = zm_time_sync32_ms(t, 20, 400, zm_bpm);
    d  = aa.clip(4.0, 4000.0, zm_ms2samp(ms));
    g  = ba.if(zm_is_unlatch > 0.5, zm_fsw_active, 1.0);
    yL = xL + 0.4 * g * zm_fdelay(d, xL);
    yR = xR + 0.4 * g * zm_fdelay(d, xR);
};
""",
    ),
    (
        "16_svf_cascade_lfo_smoo",
        _hdr(16)
        + """
f = hslider("Freq[1]", 50, 0, 100, 1) * 0.01 : si.smoo;
g = hslider("Gain[2]", 70, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = ch(xL, l), ch(xR, -l) with {
    l = zm_osc(0.5 + 6.0 * f);
    fc = aa.clip(150.0, 6000.0, 400.0 + 3000.0 * f + 200.0 * l);
    db = (g - 0.5) * 16.0;
    ch(x, m) = x : fi.svf.bell(fc, 1.2, db) : fi.svf.lp(aa.clip(500.0, 10000.0, fc * 2.5 + 300.0 * m), 0.8) : fi.svf.hp(80.0, 0.707);
};
""",
    ),
    (
        "17_stock_vol_menu_checkbox",
        _hdr(17)
        + """
m = hslider("Mode[1][style:menu{'Clean':0;'Warm':1}]", 1, 0, 1, 1);
inv = checkbox("Inv[2]");
vol = hslider("Level[3][curve:stock_vol]", 80, 0, 100, 1) : si.smoo;
process(xL, xR) = y(xL), y(xR) with {
    sgn = ba.if(inv > 0.5, -1.0, 1.0);
    y(x) = sgn * vol * ba.if(m > 0.5, ma.tanh(x * 1.8), x);
};
""",
    ),
    (
        "18_nan_inf_input_resilience",
        _hdr(18)
        + """
fb = hslider("FB[1]", 50, 0, 100, 1) * 0.005 : si.smoo;
process(xL, xR) = ch(xL), ch(xR) with {
    ch(x) = (x : (+ : zm_fdelay(128.0) : fi.svf.lp(2500.0, 0.9)) ~ *(fb)) * (0.5 + 0.5 * an.amp_follower_ud(0.003, 0.04, abs(x)));
};
""",
    ),
    (
        "19_denormal_silence_decay",
        _hdr(19)
        + """
d = hslider("Decay[1]", 70, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = ch(xL), ch(xR) with {
    ch(x) = fi.dcblocker((x : (+ : fi.lowpass(1, 1200.0)) ~ *(0.85 * d))) + 0.001 * an.amp_follower_ud(0.002, 0.1, abs(x));
};
""",
    ),
    (
        "20_adaa_4x_cap_lfnoise",
        _hdr(20)
        + """
drv = hslider("Drive[1]", 60, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = ch(xL, dr), ch(xR, -dr) with {
    dr = no.lfnoise(0.01);
    g = 1.5 + 10.0 * drv * drv;
    cap_step(p, t, d, cap) = next_cap, c0, c1, c2, c3 with {
        stp = 0.25 * (t - p);
        b = 0.05 * d - cap;
        c0 = zm_soft_clip(p + stp + b);
        c1 = zm_soft_clip(p + 2.0 * stp + b);
        c2 = zm_soft_clip(t - stp + b);
        u3 = t + b;
        c3 = zm_soft_clip(u3);
        next_cap = aa.clip(-0.3, 0.3, 0.998 * cap + 0.004 * aa.clip(-1.0, 1.0, u3 - c3));
    };
    ch(x, d) = fi.dcblocker(((cap_step((x * g)', x * g, d) ~ _) : !, zm_decim4_butter)) : zm_soft_clip_adaa;
};
""",
    ),
]


@unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
class TestPostprocess20Adversarial(unittest.TestCase):
    """20 adversarial end-to-end tests covering every postprocess component."""

    def test_08_direct_audio_fm_into_hoisted_lfo_fails_closed(self) -> None:
        """Direct audio-rate FM into hoisted Q31 LFO must raise a clear ValueError, not emit broken C."""
        src = _hdr(8) + """
r = hslider("Rate[1]", 50, 0, 100, 1) * 0.01;
process(xL, xR) = xL * (0.5 + 0.4 * zm_osc(5.0 + 20.0 * r + 8.0 * abs(xL))), xR * (0.5 + 0.4 * zm_osc(5.0 + 20.0 * r));
"""
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "08_direct_audio_fm_lfo.dsp"
            p.write_text(src, encoding="utf-8")
            with self.assertRaises(ValueError) as ctx:
                compile_dsp_to_kernel(p)
            self.assertIn("audio-rate", str(ctx.exception))

    def test_19_adversarial_dsps_compile_and_execute(self) -> None:
        has_zig = _has_zig()
        with tempfile.TemporaryDirectory() as td:
            tdir = Path(td)
            for name, src in ADVERSARIAL_PASS_CASES:
                with self.subTest(case=name):
                    p = tdir / f"{name}.dsp"
                    p.write_text(src, encoding="utf-8")
                    out = compile_dsp_to_kernel(p)
                    kernel_c = out.kernel_c

                    lfo_s = kernel_c.find("/* ---- 4b. Stock-style Q31 LFO Loop 1")
                    loop_s = kernel_c.find("/* ---- 5. FAUST sample-rate loop")
                    if lfo_s >= 0:
                        lfo_sec = kernel_c[lfo_s:loop_s]
                        self.assertIsNone(re.search(r"\b[fi]Temp\d+\b", lfo_sec))
                        self.assertIsNone(re.search(r"\bst_[fi]Rec\d+_0\b", lfo_sec))
                        self.assertIsNone(re.search(r"\b(input\d+|in0|in1)\b", lfo_sec))
                    self.assertIsNone(
                        re.search(r"\b(sin|cos|tan|exp|log|pow|sqrt|fabs|floor|tanh)\s*\(", kernel_c[loop_s:])
                    )

                    if has_zig:
                        k = KernelHarness(kernel_c, out.manifest)
                        ol, or_ = [], []
                        if name == "18_nan_inf_input_resilience":
                            bad = [float("nan"), float("inf"), float("-inf"), 100.0, -100.0] + [0.2] * 11
                            for blk in range(16):
                                inb = bad if blk == 0 else [0.2 * math.sin(2.0 * math.pi * 220.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                                a, b = k.run_block(inb, inb)
                                ol.extend(a)
                                or_.extend(b)
                        elif name == "19_denormal_silence_decay":
                            for blk in range(64):
                                inb = [1e-30 if blk < 16 else 0.0] * 16
                                a, b = k.run_block(inb, inb)
                                ol.extend(a)
                                or_.extend(b)
                        else:
                            for blk in range(64):
                                xl = [0.25 * math.sin(2.0 * math.pi * 220.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                                xr = [0.25 * math.cos(2.0 * math.pi * 330.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                                a, b = k.run_block(xl, xr)
                                ol.extend(a)
                                or_.extend(b)

                        self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in ol + or_))
                        if name != "19_denormal_silence_decay":
                            self.assertGreater(max(abs(v) for v in ol), 1e-4)
                            self.assertGreater(max(abs(v) for v in or_), 1e-4)


if __name__ == "__main__":
    unittest.main()
