"""Batch 2 adversarial tests covering the remaining postprocess & faust_bridge paths:
- 1-in/1-out and 1-in/2-out mono_tail emission
- rdtable / rwtable SDRAM array path & _rewrite_wavetable_oscs (os.osc)
- MAX_DELAY_LINES and MAX_SAFE_SDRAM_BYTES fail-closed limits
- delay_step_expr / wpos_step_tail with hoisted si.smoo
- extra_helpers_c / sh_extra_state_init hybrid C+Faust path
- 10-knob boundary, button(), [footswitch:toggle], negative ranges
- Behavioral verification of all 4 ba.selectn branches & hoisted si.smoo convergence
- Extreme math inputs (1e-7, 0.0, +/-50.0) across sh_fdiv/pow/exp/tanh/log/sqrt
- Real TI cl6x --c99 --silicon_version=6740 strict C674x compilation check
"""
from __future__ import annotations

import copy
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import c_harness
from c_harness import KernelHarness
from zoom_faust_fx.faust_bridge import compile_dsp_to_kernel
from zoom_faust_fx.postprocess import (
    FaustMemoryLimitError,
    FaustMeta,
    convert_faust_c_to_zd2_kernel,
)
from zoom_faust_fx.postprocess.emitter import _emit_c674x_kernel_from_parts, build_manifest_dict
from zoom_faust_fx.postprocess.models import FaustParam


def _has_faust_cli() -> bool:
    return bool(shutil.which("faust") or Path(r"C:\Program Files\Faust\bin\faust.exe").is_file())


def _has_zig() -> bool:
    try:
        return bool(c_harness.find_zig_exe())
    except Exception:
        return False


def _find_ti_cl6x() -> Path | None:
    env = os.environ.get("ZOOM_TI_CGT")
    candidates = []
    if env:
        candidates.append(Path(env) / "bin" / "cl6x.exe")
        candidates.append(Path(env) / "bin" / "cl6x")
    candidates.append(
        Path(r"C:\Users\neala\.gemini\antigravity\scratch\stomphacks-scratch\.tools\ti-cgt-c6000_8.5.0.LTS\bin\cl6x.exe")
    )
    for c in candidates:
        if c.is_file():
            return c
    return None


def _hdr(idx: int) -> str:
    return (
        f'declare name "AdvB2_{idx:02d}";\n'
        f'declare zd2_filename "XXB{idx:02d}";\n'
        f'declare zd2_id "0700{0x1B00 + idx:04x}";\n'
        f'declare version "1.00";\n'
        f'declare zd2_display "ADVB{idx:02d}";\n'
        f'declare zd2_badge "B{idx % 10}";\n'
        f'declare zd2_dspload "40";\n'
        f'import("stdfaust.lib");\n'
        f'import("zoom.lib");\n'
    )


class TestPostprocessAdversarialBatch2(unittest.TestCase):
    """Covers remaining postprocess branches: mono_tail, tables, limits, extra C, behavior, TI cl6x."""

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_21_mono_1in_1out_and_1in_2out(self) -> None:
        src_1_1 = _hdr(21) + """
g = hslider("Gain[1]", 50, 0, 100, 1) * 0.01 : si.smoo;
process(x) = fi.lowpass(1, 1500.0, x) * (0.5 + g);
"""
        src_1_2 = _hdr(22) + """
g = hslider("Gain[1]", 50, 0, 100, 1) * 0.01 : si.smoo;
process(x) = x * (0.5 + g), -x * (0.5 + g);
"""
        has_zig = _has_zig()
        with tempfile.TemporaryDirectory() as td:
            for name, src, expect_neg_r in (("1in_1out", src_1_1, False), ("1in_2out", src_1_2, True)):
                p = Path(td) / f"{name}.dsp"
                p.write_text(src, encoding="utf-8")
                out = compile_dsp_to_kernel(p)
                if has_zig:
                    k = KernelHarness(out.kernel_c, out.manifest)
                    ol, or_ = [], []
                    for blk in range(16):
                        x = [0.25 * math.sin(2.0 * math.pi * 220.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                        a, b = k.run_block(x, [0.0] * 16)
                        ol.extend(a)
                        or_.extend(b)
                    self.assertGreater(max(abs(v) for v in ol), 0.1)
                    self.assertGreater(max(abs(v) for v in or_), 0.1)
                    if expect_neg_r:
                        # 1-in/2-out inverted R
                        self.assertAlmostEqual(ol[-1], -or_[-1], places=4)
                    else:
                        # 1-in/1-out mono_tail duplicates out0 -> out1
                        self.assertAlmostEqual(ol[-1], or_[-1], places=4)

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_22_rwtable_sdram_array_path(self) -> None:
        src = _hdr(23) + """
d = hslider("Delay[1]", 50, 1, 200, 1);
process(xL, xR) = tbl(xL), tbl(xR) with {
    idx = (+(1) ~ %(256));
    ridx = (idx - int(d) + 256) % 256;
    tbl(x) = rwtable(256, 0.0, idx, x, ridx);
};
"""
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "rwtable.dsp"
            p.write_text(src, encoding="utf-8")
            out = compile_dsp_to_kernel(p)
            if _has_zig():
                k = KernelHarness(out.kernel_c, out.manifest)
                ol, or_ = [], []
                for blk in range(32):
                    x = [0.25 * math.sin(2.0 * math.pi * 220.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                    a, b = k.run_block(x, x)
                    ol.extend(a)
                    or_.extend(b)
                self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in ol + or_))
                self.assertGreater(max(abs(v) for v in ol), 0.1)

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_23_wavetable_os_osc_rewrite(self) -> None:
        """faust_bridge._rewrite_wavetable_oscs must rewrite os.osc() cleanly without huge LUTs."""
        src = _hdr(24) + """
f = hslider("Freq[1]", 440, 80, 1200, 1);
process(xL, xR) = xL * os.osc(f), xR * os.osc(f * 1.01);
"""
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "os_osc.dsp"
            p.write_text(src, encoding="utf-8")
            out = compile_dsp_to_kernel(p)
            self.assertLessEqual(out.state_bytes, 188)
            if _has_zig():
                k = KernelHarness(out.kernel_c, out.manifest)
                ol, or_ = [], []
                for blk in range(32):
                    x = [0.4] * 16
                    a, b = k.run_block(x, x)
                    ol.extend(a)
                    or_.extend(b)
                self.assertGreater(max(ol), 0.25)
                self.assertLess(min(ol), -0.25)

    def test_24_sdram_delay_line_and_byte_limits_fail_closed(self) -> None:
        """Exceeding MAX_DELAY_LINES or MAX_SAFE_SDRAM_BYTES must raise FaustMemoryLimitError."""
        from zoom_faust_fx.postprocess.models import MAX_DELAY_LINES

        meta = FaustMeta(name="LimTest", filename="XXLIM", effect_id="07001b24")
        # Too many parallel SDRAM delay lines (> MAX_DELAY_LINES)
        with self.assertRaises(FaustMemoryLimitError):
            _emit_c674x_kernel_from_parts(
                meta=meta,
                params=[],
                state_vars=[("int", "iWpos", 1)],
                smoo_bindings=[],
                pre_loop="",
                loop_inner="out0 = in0; out1 = in1;",
                delay_line_count=MAX_DELAY_LINES + 1,
                delay_line_len=1024,
                delay_wpos_var="iWpos",
            )
        # Single huge SDRAM array exceeding MAX_SAFE_SDRAM_BYTES
        with self.assertRaises(FaustMemoryLimitError):
            _emit_c674x_kernel_from_parts(
                meta=meta,
                params=[],
                state_vars=[],
                smoo_bindings=[],
                pre_loop="",
                loop_inner="out0 = in0; out1 = in1;",
                sdram_arrays=[("float", "fHuge", 2_000_000)],
            )

    def test_25_delay_step_expr_rewrites_hoisted_smoother(self) -> None:
        """wpos_step_tail referencing a hoisted si.smoo must read st_fRec0_1, never dead st_fRec0_0."""
        meta = FaustMeta(name="StepDly", filename="XXSTEP", effect_id="07001b25")
        params = [FaustParam(label="Freeze", var_name="fHslider0", init=0.0, min_val=0.0, max_val=1.0, step=1.0)]
        kernel_c, state_bytes, _ = _emit_c674x_kernel_from_parts(
            meta=meta,
            params=params,
            state_vars=[
                ("float", "fConst0", 1),
                ("float", "fConst1", 1),
                ("float", "fConst2", 1),
                ("float", "fRec0", 2),
                ("int", "iWpos", 1),
            ],
            smoo_bindings=[],
            pre_loop="float fSlow0 = dsp->fConst1 * (float)dsp->fHslider0;",
            loop_inner=(
                "dsp->fRec0[0] = fSlow0 + dsp->fConst2 * dsp->fRec0[1];\n"
                "dline_0[st_iWpos] = in0;\n"
                "out0 = dline_0[(st_iWpos - 64u) & SH_DELAY_MASK];\n"
                "out1 = out0;\n"
                "dsp->fRec0[1] = dsp->fRec0[0];\n"
            ),
            init_const_lines=[
                "dsp->fConst0 = SH_SAMPLE_RATE;",
                "dsp->fConst1 = 44.1f / dsp->fConst0;",
                "dsp->fConst2 = 1.0f - dsp->fConst1;",
            ],
            delay_line_count=1,
            delay_line_len=1024,
            delay_wpos_var="iWpos",
            delay_step_expr="1.0f - dsp->fRec0[0]",
        )
        self.assertIn("st_fRec0_1 = _sh_s16_0 * fSlow0 + _sh_p16_0 * st_fRec0_1;", kernel_c)
        self.assertIn("1.0f - st_fRec0_1", kernel_c)
        self.assertNotIn("1.0f - st_fRec0_0", kernel_c)
        self.assertLessEqual(state_bytes, 188)

    def test_26_extra_helpers_c_and_extra_state_init(self) -> None:
        """Hybrid C+Faust kernel with extra_helpers_c and sh_extra_state_init compiles & runs."""
        extra_c = """
#define SH_EXTRA_STATE_WORDS 1
typedef struct {
    float scale;
} sh_extra_state_t;

static inline void sh_extra_state_init(sh_extra_state_t *st) {
    st->scale = 0.75f;
}

static inline float my_extra_gain(float x) {
    return x * 0.5f;
}
"""
        faust_c = """
        typedef struct {
            int fSampleRate;
        } mydsp;
        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {}
        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) { dsp->fSampleRate = sample_rate; }
        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* input1 = inputs[1];
            FAUSTFLOAT* output0 = outputs[0];
            FAUSTFLOAT* output1 = outputs[1];
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    output0[i0] = (FAUSTFLOAT)my_extra_gain((float)input0[i0]);
                    output1[i0] = (FAUSTFLOAT)my_extra_gain((float)input1[i0]);
                }
            }
        }
        """
        meta = FaustMeta(name="ExtraC", filename="XXEXT", effect_id="07001b26")
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c, meta, [], extra_helpers_c=extra_c
        )
        self.assertIn("sh_extra_state_init(&pstate->extra);", kernel_c)
        if _has_zig():
            manifest = build_manifest_dict(meta, params, "extra.c", state_bytes)
            k = KernelHarness(kernel_c, manifest)
            a, b = k.run_block([0.4] * 16, [-0.4] * 16)
            self.assertAlmostEqual(a[-1], 0.2, places=4)
            self.assertAlmostEqual(b[-1], -0.2, places=4)

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_27_10knobs_button_footswitch_and_negative_range(self) -> None:
        src = _hdr(27) + """
p1 = hslider("P1[1]", 0, -12, 12, 1) : si.smoo;
p2 = hslider("P2[2][scale:log]", 440, 80, 4000, 1) : si.smoo;
p3 = hslider("P3[3]", 50, 0, 100, 1) * 0.01;
p4 = hslider("P4[4]", 50, 0, 100, 1) * 0.01;
p5 = hslider("P5[5]", 50, 0, 100, 1) * 0.01;
p6 = hslider("P6[6]", 50, 0, 100, 1) * 0.01;
p7 = hslider("P7[7]", 50, 0, 100, 1) * 0.01;
p8 = hslider("P8[8]", 50, 0, 100, 1) * 0.01;
b9 = button("Trig[9]");
v10 = hslider("Level[10][curve:stock_vol]", 80, 0, 100, 1) : si.smoo;
process(xL, xR) = y(xL), y(xR) with {
    g = ba.db2linear(p1 * 0.25) * (0.2 + 0.1 * (p3 + p4 + p5 + p6 + p7 + p8) + 0.1 * b9) * v10;
    y(x) = fi.lowpass(1, p2, x) * g;
};
"""
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "10knobs.dsp"
            p.write_text(src, encoding="utf-8")
            out = compile_dsp_to_kernel(p)
            self.assertEqual(len(out.manifest["params"]), 10)
            if _has_zig():
                k = KernelHarness(out.kernel_c, out.manifest)
                ol, _ = k.run_block([0.2] * 16, [0.2] * 16)
                self.assertTrue(all(math.isfinite(v) for v in ol))

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_28_selectn4_all_branches_behavioral_accuracy(self) -> None:
        """Sweep Mode=0,1,2,3 and verify every ba.selectn(4) branch matches its exact formula."""
        src = _hdr(28) + """
m = hslider("Mode[1][style:menu{'Pass':0;'Half':1;'Neg':2;'Tanh':3}]", 0, 0, 3, 1);
process(xL, xR) = y(xL), y(xR) with {
    y(x) = ba.selectn(4, int(m), x, 0.5 * x, -x, ma.tanh(x * 2.0));
};
"""
        if not _has_zig():
            self.skipTest("Zig not available")
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "sel4_behav.dsp"
            p.write_text(src, encoding="utf-8")
            out = compile_dsp_to_kernel(p)
            x_val = 0.4
            expected = [x_val, 0.5 * x_val, -x_val, math.tanh(x_val * 2.0)]
            for mode_idx, exp_y in enumerate(expected):
                man = copy.deepcopy(out.manifest)
                man["params"][0]["default"] = mode_idx
                k = KernelHarness(out.kernel_c, man)
                a, b = k.run_block([x_val] * 16, [x_val] * 16)
                self.assertAlmostEqual(a[-1], exp_y, delta=0.015, msg=f"Mode {mode_idx} mismatch")
                self.assertAlmostEqual(b[-1], exp_y, delta=0.015, msg=f"Mode {mode_idx} R mismatch")

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_29_extreme_math_inputs_and_hoisted_smoo_convergence(self) -> None:
        """Verify sh_fdiv/pow/exp/tanh/log/sqrt at extreme inputs and hoisted si.smoo convergence."""
        src = _hdr(29) + """
target = hslider("Target[1]", 75, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = yL, yR with {
    ax = abs(xR);
    yL = target;
    yR = ma.tanh(xR * 50.0) * 0.25 + (xR / (0.000001 + ax)) * 0.25 + exp(0.0 - ax * 10.0) * 0.1 * pow(2.0, target) / (1.0 + log(1.0 + ax) + sqrt(ax));
};
"""
        if not _has_zig():
            self.skipTest("Zig not available")
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "math_ext.dsp"
            p.write_text(src, encoding="utf-8")
            out = compile_dsp_to_kernel(p)
            k = KernelHarness(out.kernel_c, out.manifest)
            # Run 400 blocks (~145 ms) so hoisted si.smoo converges to 0.75
            extremes = [1e-7, -1e-7, 0.0, 5.0, -5.0, 0.5, -0.5, 1e-4] * 2
            last_l = 0.0
            for _ in range(400):
                a, b = k.run_block(extremes, extremes)
                self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in a + b))
                last_l = a[-1]
            self.assertAlmostEqual(last_l, 0.75, delta=0.002)

    @unittest.skipUnless(_has_faust_cli() and _find_ti_cl6x() is not None, "faust CLI or TI cl6x not installed")
    def test_30_ti_cl6x_strict_c6740_compilation(self) -> None:
        """Compile adversarial kernels with real TI C674x cl6x (--c99 --opt_level=2 --silicon_version=6740)."""
        from test_postprocess_adversarial import ADVERSARIAL_PASS_CASES

        cl6x = _find_ti_cl6x()
        assert cl6x is not None
        ti_inc = cl6x.parent.parent / "include"
        selected = {
            "01_env_mod_lfo_rate",
            "05_all_11_lfo_shapes",
            "10_pow_db2lin_log_exp",
            "14_sdram_4line_cross_fb",
            "20_adaa_4x_cap_lfnoise",
        }
        with tempfile.TemporaryDirectory() as td:
            tdir = Path(td)
            for name, src in ADVERSARIAL_PASS_CASES:
                if name not in selected:
                    continue
                with self.subTest(cl6x_case=name):
                    dsp_p = tdir / f"{name}.dsp"
                    dsp_p.write_text(src, encoding="utf-8")
                    out = compile_dsp_to_kernel(dsp_p)
                    # Emit minimal sh_params.h matching c_harness / zd2_make_effect.py
                    hdr_lines = [
                        "#ifndef SH_PARAMS_H",
                        "#define SH_PARAMS_H",
                        "#define SH_FRAMES 16",
                        "#define SH_CH_B_OFFSET 16",
                        "#define SH_COEFF_BYPASS 0",
                        "#define SH_AUDIO_FN sh_audio_entry",
                    ]
                    for pi, pdict in enumerate(out.manifest.get("params", [])):
                        cname = pdict.get("c_macro") or pdict.get("name", f"P{pi}").upper()
                        cname = re.sub(r"[^A-Z0-9_]", "_", cname)
                        if not cname.startswith("SH_PARAM_"):
                            cname = f"SH_PARAM_{cname}"
                        hdr_lines.append(f"#define {cname} {pi + 1}")
                    hdr_lines.append("#endif")
                    (tdir / "sh_params.h").write_text("\n".join(hdr_lines) + "\n", encoding="utf-8")

                    c_p = tdir / f"{name}.c"
                    c_p.write_text(out.kernel_c, encoding="utf-8")
                    obj_p = tdir / f"{name}.obj"
                    res = subprocess.run(
                        [
                            str(cl6x),
                            "--c99",
                            "--opt_level=2",
                            "--silicon_version=6740",
                            "--abi=eabi",
                            "--endian=little",
                            "--object_format=elf",
                            "--symdebug:none",
                            "--mem_model:const=data",
                            "--mem_model:data=far_aggregates",
                            f"--include_path={tdir}",
                            f"--include_path={ti_inc}",
                            "-c",
                            str(c_p),
                            f"--output_file={obj_p}",
                        ],
                        capture_output=True,
                        text=True,
                        timeout=60,
                    )
                    self.assertEqual(
                        res.returncode,
                        0,
                        f"TI cl6x failed on {name}:\n{res.stdout}\n{res.stderr}",
                    )
                    self.assertTrue(obj_p.is_file() and obj_p.stat().st_size > 0)


if __name__ == "__main__":
    unittest.main()
