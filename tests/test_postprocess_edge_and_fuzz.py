"""Edge-case and randomized fuzz test suite for zoom_faust_fx.postprocess.

Covers:
1. Targeted regression & edge cases across AST rewriting, smoother hoisting,
   Q31 LFO hoisting (including inner-loop fTemp CSE + hoisted si.smoo + dynamic
   phase expressions), float32 literals, int vs float division, selectn LUTs,
   redundant clamp elision, shift-loop unrolling, and 188 B state enforcement.
2. Randomized fuzzing of 50 synthetic Faust-C DSP kernels with static invariants
   on all 50 and full Zig native DLL compilation + KernelHarness audio execution
   on a diverse 12-kernel subset.
"""
from __future__ import annotations

import math
import random
import re
import shutil
import unittest
from pathlib import Path

from zoom_faust_fx.postprocess import (
    FaustMemoryLimitError,
    FaustMeta,
    convert_faust_c_to_zd2_kernel,
)
from zoom_faust_fx.postprocess.c_backend import _unroll_shift_loops_ast
from zoom_faust_fx.postprocess.emitter import build_manifest_dict
from zoom_faust_fx.postprocess.rewriter import (
    collapse_selectn_luts,
    elide_redundant_clamps_and_floor,
    enforce_float32_literals,
    hoist_block_rate_smoothers,
    rewrite_c_divisions_and_math,
)

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import c_harness
from c_harness import KernelHarness


def _has_zig() -> bool:
    try:
        return bool(c_harness.find_zig_exe())
    except Exception:
        return False


def _extract_lfo_section(kernel_c: str) -> str:
    start = kernel_c.find("/* ---- 4b. Stock-style Q31 LFO Loop 1")
    if start < 0:
        return ""
    end = kernel_c.find("/* ---- 5. FAUST sample-rate loop", start)
    return kernel_c[start:end] if end > start else kernel_c[start:]


class TestPostprocessEdgeCases(unittest.TestCase):
    """Targeted edge cases for every major postprocessing pass."""

    def test_lfo_with_ftemp_cse_and_hoisted_smoother_compiles_and_oscillates(self) -> None:
        """Exact dual-oscillator pattern that broke octring: fTemp CSE + hoisted si.smoo."""
        faust_c = """
        typedef struct {
            float fHslider0;
            float fConst0;
            float fConst1;
            float fConst2;
            float fRec0[2];
            int iRec0[2];
            int fSampleRate;
        } mydsp;

        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Freq", &dsp->fHslider0, 35.0f, 0.0f, 100.0f, 1.0f);
        }

        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {
            dsp->fSampleRate = sample_rate;
            dsp->fConst0 = (float)sample_rate;
            dsp->fConst1 = 44.1f / dsp->fConst0;
            dsp->fConst2 = 1.0f - dsp->fConst1;
        }

        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* input1 = inputs[1];
            FAUSTFLOAT* output0 = outputs[0];
            FAUSTFLOAT* output1 = outputs[1];
            float fSlow0 = dsp->fConst1 * (0.01f * (float)dsp->fHslider0);
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);
                    dsp->fRec0[0] = fSlow0 + dsp->fConst2 * dsp->fRec0[1];
                    float fTemp0 = mydsp_faustpower2_f(dsp->fRec0[0]);
                    float fTemp1 = 40.0f + 1160.0f * fTemp0;
                    float fTemp2 = __sh_lfo_osc(fTemp1, dsp->iRec0[1]);
                    float fTemp3 = __sh_lfo_osc(1.008f * fTemp1, dsp->iRec0[1]);
                    output0[i0] = (FAUSTFLOAT)((float)input0[i0] * fTemp2);
                    output1[i0] = (FAUSTFLOAT)((float)input1[i0] * fTemp3);
                    dsp->fRec0[1] = dsp->fRec0[0];
                    dsp->iRec0[1] = dsp->iRec0[0];
                }
            }
        }
        """
        meta = FaustMeta(name="DualOsc", filename="XXDOSC", effect_id="070011fd")
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(faust_c, meta, [])
        lfo_sec = _extract_lfo_section(kernel_c)
        self.assertNotIn("fTemp0", lfo_sec)
        self.assertNotIn("fTemp1", lfo_sec)
        self.assertNotIn("st_fRec0_0", lfo_sec)
        self.assertIn("st_fRec0_1", lfo_sec)
        self.assertLessEqual(state_bytes, 188)

        if _has_zig():
            manifest = build_manifest_dict(meta, params, "dualosc.c", state_bytes)
            k = KernelHarness(kernel_c, manifest)
            x = [0.5] * 16
            ol, or_ = [], []
            for _ in range(32):
                a, b = k.run_block(x, x)
                ol.extend(a)
                or_.extend(b)
            # Both oscillators must actually oscillate (not stuck at 0.0!)
            self.assertGreater(max(abs(v) for v in ol), 0.25)
            self.assertGreater(max(abs(v) for v in or_), 0.25)
            self.assertGreater(max(abs(a - b) for a, b in zip(ol, or_)), 0.01)

    def test_lfo_dynamic_phase_with_ftemp_and_hoisted_smoother(self) -> None:
        """Dynamic phase arg in __sh_lfo_oscp referencing fTemp + hoisted si.smoo."""
        faust_c = """
        typedef struct {
            float fHslider0;
            float fHslider1;
            float fConst0;
            float fConst1;
            float fConst2;
            float fRec0[2];
            int iRec0[2];
            int fSampleRate;
        } mydsp;

        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Rate", &dsp->fHslider0, 2.0f, 0.1f, 10.0f, 0.1f);
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Phase", &dsp->fHslider1, 1.5f, 0.0f, 6.28f, 0.01f);
        }

        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {
            dsp->fSampleRate = sample_rate;
            dsp->fConst0 = (float)sample_rate;
            dsp->fConst1 = 44.1f / dsp->fConst0;
            dsp->fConst2 = 1.0f - dsp->fConst1;
        }

        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* output0 = outputs[0];
            float fSlow0 = (float)dsp->fHslider0;
            float fSlow1 = dsp->fConst1 * (float)dsp->fHslider1;
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);
                    dsp->fRec0[0] = fSlow1 + dsp->fConst2 * dsp->fRec0[1];
                    float fTemp0 = 0.5f * dsp->fRec0[0];
                    float fTemp1 = __sh_lfo_oscp(fSlow0, fTemp0, dsp->iRec0[1]);
                    output0[i0] = (FAUSTFLOAT)((float)input0[i0] * fTemp1);
                    dsp->fRec0[1] = dsp->fRec0[0];
                    dsp->iRec0[1] = dsp->iRec0[0];
                }
            }
        }
        """
        meta = FaustMeta(name="DynPhase", filename="XXDPHS", effect_id="070011fc")
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(faust_c, meta, [])
        lfo_sec = _extract_lfo_section(kernel_c)
        self.assertNotIn("fTemp0", lfo_sec)
        self.assertNotIn("st_fRec0_0", lfo_sec)
        self.assertIn("st_fRec0_1", lfo_sec)

    def test_smoother_not_hoisted_when_unsafe(self) -> None:
        """hoist_block_rate_smoothers must NOT hoist 3-tap, non-smoothing poles, or extra _1 reads."""
        inline_consts = [
            "    const float st_fConst1 = sh_fdiv(44.1f, st_fConst0);",
            "    const float st_fConst2 = 1.0f - st_fConst1;",
        ]
        pre = "float fSlow0 = st_fConst1 * fHslider0;"
        loop = """
        st_fRec0_0 = fSlow0 + 0.99f * st_fRec0_1;
        st_fRec1_0 = fSlow0 + 0.50f * st_fRec1_1;
        st_fRec2_0 = fSlow0 + 0.99f * st_fRec2_1;
        out0 = st_fRec0_0 + st_fRec0_2 + st_fRec1_0 + st_fRec2_0 + st_fRec2_1;
        st_fRec0_2 = st_fRec0_1;
        st_fRec0_1 = st_fRec0_0;
        st_fRec1_1 = st_fRec1_0;
        st_fRec2_1 = st_fRec2_0;
        """
        hoisted: list[str] = []
        new_pre, new_loop = hoist_block_rate_smoothers(pre, loop, inline_consts, hoisted_bases=hoisted)
        self.assertEqual(hoisted, [])
        self.assertEqual(new_pre, pre)
        self.assertEqual(new_loop, loop)

    def test_nested_float_div_and_int_div_separation(self) -> None:
        code = "int q = (int)i0 / (int)count; float y = (a / (b / c)) + (1.0f / (x + 1.0f));"
        out = rewrite_c_divisions_and_math(code)
        self.assertIn("(int)i0 / (int)count", out)
        self.assertIn("sh_fdiv(", out)
        self.assertNotIn("a /", out)
        self.assertNotIn("b /", out)

    def test_float32_literals_preserve_hex_comments_and_identifiers(self) -> None:
        code = "/* 0.5 */ float e0 = 1.5 + 1e-4 + 2.0e+03; int mask = 0x10; float fRec0 = 0.25f;"
        out = enforce_float32_literals(code)
        self.assertIn("1.5f", out)
        self.assertIn("1e-4f", out)
        self.assertIn("2.0e+03f", out)
        self.assertIn("0x10", out)
        self.assertIn("float e0 =", out)
        self.assertIn("float fRec0 = 0.25f;", out)

    def test_unroll_shift_loops_reverse_order(self) -> None:
        loop = """
        for (int j0 = 3; j0 > 0; j0 = j0 - 1) {
            dsp->fRec0[j0] = dsp->fRec0[j0 - 1];
        }
        """
        out = _unroll_shift_loops_ast(loop)
        self.assertNotIn("for (", out)
        p3 = out.find("dsp->fRec0[3] = dsp->fRec0[2];")
        p2 = out.find("dsp->fRec0[2] = dsp->fRec0[1];")
        p1 = out.find("dsp->fRec0[1] = dsp->fRec0[0];")
        self.assertTrue(0 <= p3 < p2 < p1, f"Bad unroll order:\n{out}")

    def test_selectn_lut_and_clamp_elision_guards(self) -> None:
        lut = "float y = (idx == 0) ? 0.1f : ((idx == 1) ? 0.5f : 0.9f);"
        lut_out = collapse_selectn_luts(lut)
        self.assertIn("0.1f", lut_out)
        self.assertIn("0.9f", lut_out)

        # Reassignment between clamp and floor must prevent unsafe elision
        clamp_code = """
        float u = sh_maxf(0.0f, sh_minf(1.0f, x));
        u = u + 2.5f;
        float v = sh_maxf(0.0f, sh_minf(1.0f, u));
        """
        clamp_out = elide_redundant_clamps_and_floor(clamp_code)
        self.assertEqual(clamp_out.count("sh_maxf("), 2)

    def test_state_memory_limit_enforced(self) -> None:
        """Struct exceeding 188 B (47 words after slot-0 elision) must raise FaustMemoryLimitError."""
        recs = "\n".join(f"            float fRec{i}[2];" for i in range(50))  # 50 persistent floats = 200 B
        updates = "\n".join(f"                    dsp->fRec{i}[0] = 0.5f * dsp->fRec{i}[1] + (float)input0[i0];" for i in range(50))
        shifts = "\n".join(f"                    dsp->fRec{i}[1] = dsp->fRec{i}[0];" for i in range(50))
        sum_expr = " + ".join(f"dsp->fRec{i}[0]" for i in range(50))
        faust_c = f"""
        typedef struct {{
            int fSampleRate;
{recs}
        }} mydsp;
        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {{}}
        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {{ dsp->fSampleRate = sample_rate; }}
        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {{
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* output0 = outputs[0];
            {{
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {{
{updates}
                    output0[i0] = (FAUSTFLOAT)({sum_expr});
{shifts}
                }}
            }}
        }}
        """
        with self.assertRaises(FaustMemoryLimitError):
            convert_faust_c_to_zd2_kernel(
                faust_c, FaustMeta(name="TooBig", filename="XXBIG", effect_id="070011fb"), []
            )


def _generate_fuzzed_faust_c(rng: random.Random, idx: int) -> tuple[str, bool]:
    """Generate a valid synthetic Faust-C DSP with randomized knobs, smoothers, LFOs, and math."""
    n_sliders = rng.randint(1, 5)
    n_smoo = rng.randint(0, min(3, n_sliders))
    n_filters = rng.randint(1, 3)
    n_lfos = rng.randint(0, 3)
    use_shift_loop = rng.random() < 0.35

    struct_fields = ["int fSampleRate;", "float fConst0;", "float fConst1;", "float fConst2;"]
    ui_lines = []
    pre_lines = []
    loop_lines = []
    shift_lines = []

    for s in range(n_sliders):
        struct_fields.append(f"float fHslider{s};")
        init_v = round(rng.uniform(0.15, 0.85), 2)
        ui_lines.append(
            f'ui_interface->addHorizontalSlider(ui_interface->uiInterface, "P{s}", &dsp->fHslider{s}, {init_v}f, 0.0f, 1.0f, 0.01f);'
        )
        if s < n_smoo:
            pre_lines.append(f"float fSlow{s} = dsp->fConst1 * (float)dsp->fHslider{s};")
        else:
            pre_lines.append(f"float fSlow{s} = (float)dsp->fHslider{s};")

    # Control-rate smoothers (candidates for block-rate hoisting)
    rec_idx = 0
    smoo_vars: list[str] = []
    for s in range(n_smoo):
        struct_fields.append(f"float fRec{rec_idx}[2];")
        pole = "dsp->fConst2" if rng.random() < 0.7 else "0.995f"
        c_term = f"fSlow{s}" if pole == "dsp->fConst2" else f"(0.005f * fSlow{s})"
        if pole == "dsp->fConst2":
            loop_lines.append(f"dsp->fRec{rec_idx}[0] = {c_term} + {pole} * dsp->fRec{rec_idx}[1];")
        else:
            pre_lines.append(f"float fSlow{n_sliders + s} = 0.005f * (float)dsp->fHslider{s};")
            loop_lines.append(f"dsp->fRec{rec_idx}[0] = fSlow{n_sliders + s} + {pole} * dsp->fRec{rec_idx}[1];")
        shift_lines.append(f"dsp->fRec{rec_idx}[1] = dsp->fRec{rec_idx}[0];")
        smoo_vars.append(f"dsp->fRec{rec_idx}[0]")
        rec_idx += 1

    # Optional Q31 LFOs driven by raw fSlow, hoisted si.smoo, or chained fTemp CSE
    lfo_vars: list[str] = []
    lfo_kinds = [
        "osc", "osccos", "oscp", "saw", "sawpos", "sawpos_phase",
        "sh", "squarewave", "squarewavepos", "triangle", "trianglepos",
    ]
    temp_idx = 0
    if n_lfos > 0:
        struct_fields.append("int iRec0[2];")
        loop_lines.append("dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);")
        shift_lines.append("dsp->iRec0[1] = dsp->iRec0[0];")

        for l in range(n_lfos):
            kind = rng.choice(lfo_kinds)
            rate_mode = rng.choice(["slow", "smoo", "ftemp_cse"])
            if rate_mode == "smoo" and smoo_vars:
                rate_src = f"(2.0f + 80.0f * {rng.choice(smoo_vars)})"
            elif rate_mode == "ftemp_cse":
                base_v = rng.choice(smoo_vars) if smoo_vars else f"fSlow{rng.randrange(n_sliders)}"
                t0 = f"fTemp{temp_idx}"
                temp_idx += 1
                t1 = f"fTemp{temp_idx}"
                temp_idx += 1
                loop_lines.append(f"float {t0} = mydsp_faustpower2_f({base_v});")
                loop_lines.append(f"float {t1} = 1.5f + 120.0f * {t0};")
                rate_src = f"({t1} * {round(rng.uniform(0.95, 1.05), 3)}f)"
            else:
                rate_src = f"(0.5f + 25.0f * fSlow{rng.randrange(n_sliders)})"

            out_t = f"fTemp{temp_idx}"
            temp_idx += 1
            if kind in ("oscp", "sawpos_phase"):
                if rng.random() < 0.5 and smoo_vars:
                    pt = f"fTemp{temp_idx}"
                    temp_idx += 1
                    loop_lines.append(f"float {pt} = 3.14159f * {rng.choice(smoo_vars)};")
                    loop_lines.append(f"float {out_t} = __sh_lfo_{kind}({rate_src}, {pt}, dsp->iRec0[1]);")
                else:
                    loop_lines.append(f"float {out_t} = __sh_lfo_{kind}({rate_src}, 0.25f, dsp->iRec0[1]);")
            else:
                loop_lines.append(f"float {out_t} = __sh_lfo_{kind}({rate_src}, dsp->iRec0[1]);")
            lfo_vars.append(out_t)

    # Audio-rate filter recurrences + randomized math operations
    sig_l = "(float)input0[i0]"
    sig_r = "(float)input1[i0]"
    for f in range(n_filters):
        depth = 4 if (use_shift_loop and f == 0) else 2
        struct_fields.append(f"float fRec{rec_idx}[{depth}];")
        ctrl = rng.choice(smoo_vars) if smoo_vars else f"fSlow{rng.randrange(n_sliders)}"
        op = rng.choice(["lpf", "div", "tanh", "pow_clamp", "trig", "sqrt_abs"])
        src_sig = sig_l if (f % 2 == 0) else sig_r
        if op == "lpf":
            expr = f"0.2f * ({src_sig}) + 0.8f * dsp->fRec{rec_idx}[1]"
        elif op == "div":
            expr = f"({src_sig}) / (1.0f + fabsf({ctrl}) / (1.0f + fabsf(dsp->fRec{rec_idx}[1])))"
        elif op == "tanh":
            expr = f"tanhf(({src_sig}) * (1.0f + 2.0f * {ctrl}))"
        elif op == "pow_clamp":
            expr = f"fmaxf(-1.0f, fminf(1.0f, ({src_sig}) * (0.5 + 0.5 * mydsp_faustpower2_f({ctrl}))))"
        elif op == "trig":
            expr = f"0.5f * ({src_sig}) * (0.7f + 0.3f * cosf(3.14f * {ctrl})) + 0.25f * dsp->fRec{rec_idx}[1]"
        else:
            expr = f"0.6f * ({src_sig}) / (0.5f + sqrtf(0.01f + ({src_sig}) * ({src_sig})))"

        loop_lines.append(f"dsp->fRec{rec_idx}[0] = {expr};")
        if depth == 4:
            shift_lines.append(
                f"for (int j0 = 3; j0 > 0; j0 = j0 - 1) {{ dsp->fRec{rec_idx}[j0] = dsp->fRec{rec_idx}[j0 - 1]; }}"
            )
        else:
            shift_lines.append(f"dsp->fRec{rec_idx}[1] = dsp->fRec{rec_idx}[0];")

        if f % 2 == 0:
            sig_l = f"dsp->fRec{rec_idx}[0]"
        else:
            sig_r = f"dsp->fRec{rec_idx}[0]"
        rec_idx += 1

    if lfo_vars:
        mod_l = f"(0.5f + 0.4f * {lfo_vars[0]})"
        mod_r = f"(0.5f + 0.4f * {lfo_vars[-1]})"
        sig_l = f"({sig_l}) * {mod_l}"
        sig_r = f"({sig_r}) * {mod_r}"

    loop_lines.append(f"output0[i0] = (FAUSTFLOAT)({sig_l});")
    loop_lines.append(f"output1[i0] = (FAUSTFLOAT)({sig_r});")

    faust_c = f"""
    typedef struct {{
        {" ".join(struct_fields)}
    }} mydsp;

    void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {{
        {" ".join(ui_lines)}
    }}

    void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {{
        dsp->fSampleRate = sample_rate;
        dsp->fConst0 = (float)sample_rate;
        dsp->fConst1 = 44.1f / dsp->fConst0;
        dsp->fConst2 = 1.0f - dsp->fConst1;
    }}

    void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {{
        FAUSTFLOAT* input0 = inputs[0];
        FAUSTFLOAT* input1 = inputs[1];
        FAUSTFLOAT* output0 = outputs[0];
        FAUSTFLOAT* output1 = outputs[1];
        {" ".join(pre_lines)}
        {{
            int i0;
            for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {{
                {chr(10).join("                " + l for l in loop_lines)}
                {chr(10).join("                " + l for l in shift_lines)}
            }}
        }}
    }}
    """
    return faust_c, (n_lfos > 0)


class TestPostprocessFuzz(unittest.TestCase):
    """Deterministic randomized fuzz test over 50 synthetic Faust-C DSP kernels."""

    def test_fuzz_50_synthetic_kernels_and_compile_subset(self) -> None:
        rng = random.Random(20261206)
        has_zig = _has_zig()
        compiled_count = 0

        for idx in range(50):
            faust_c, has_lfo = _generate_fuzzed_faust_c(rng, idx)
            meta = FaustMeta(
                name=f"Fuzz{idx}",
                filename=f"XXFZ{idx:02d}",
                effect_id=f"0700{0x1800 + idx:04x}",
            )
            kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(faust_c, meta, [])
            self.assertLessEqual(state_bytes, 188, f"Fuzz {idx} exceeded 188 B state")

            # Static invariants on every fuzzed kernel:
            lfo_sec = _extract_lfo_section(kernel_c)
            if has_lfo:
                self.assertTrue(lfo_sec, f"Fuzz {idx} missing Q31 LFO loop")
                # 1. No out-of-scope inner-loop fTemp/iTemp inside hoisted LFO section
                self.assertIsNone(
                    re.search(r"\b[fi]Temp\d+\b", lfo_sec),
                    f"Fuzz {idx} leaked inner-loop temp into Q31 LFO loop:\n{lfo_sec}",
                )
            # 2. Any block-rate hoisted st_fRecK_1 must not leave dead st_fRecK_0 reads in LFO or loop
            hoisted = re.findall(r"^\s*(st_fRec\d+)_1\s*=\s*_sh_s16_", kernel_c, re.MULTILINE)
            loop_start = kernel_c.find("/* ---- 5. FAUST sample-rate loop")
            body_after_4a = kernel_c[kernel_c.find("/* ---- 4b.") if has_lfo else loop_start :]
            for hb in hoisted:
                self.assertNotIn(
                    f"{hb}_0",
                    body_after_4a,
                    f"Fuzz {idx} left dead {hb}_0 read after hoisting!",
                )
            # 3. No raw double-precision libm calls in the compute body
            compute_body = kernel_c[loop_start:]
            self.assertIsNone(
                re.search(r"\b(sin|cos|tan|exp|log|pow|sqrt|fabs|floor|tanh)\s*\(", compute_body),
                f"Fuzz {idx} leaked double-precision libm call in compute body",
            )

            # Full Zig native DLL compile + KernelHarness audio execution on 12 diverse kernels
            if has_zig and idx < 12:
                manifest = build_manifest_dict(meta, params, f"fuzz{idx}.c", state_bytes)
                k = KernelHarness(kernel_c, manifest)
                in_l = [0.2 * math.sin(2.0 * math.pi * 220.0 * i / 44100.0) for i in range(128)]
                in_r = [0.2 * math.cos(2.0 * math.pi * 330.0 * i / 44100.0) for i in range(128)]
                ol, or_ = [], []
                for pos in range(0, 128, 16):
                    a, b = k.run_block(in_l[pos : pos + 16], in_r[pos : pos + 16])
                    ol.extend(a)
                    or_.extend(b)
                self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in ol), f"Fuzz {idx} bad L output")
                self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in or_), f"Fuzz {idx} bad R output")
                self.assertGreater(max(abs(v) for v in ol), 1e-4, f"Fuzz {idx} L output silent")
                compiled_count += 1

        if has_zig:
            self.assertEqual(compiled_count, 12)


def _has_faust_cli() -> bool:
    return bool(shutil.which("faust") or Path(r"C:\Program Files\Faust\bin\faust.exe").is_file())


class TestRealFaustAdversarial(unittest.TestCase):
    """End-to-end real faust.EXE -> postprocess -> Zig DLL adversarial regression tests."""

    @unittest.skipUnless(_has_faust_cli(), "external faust CLI not installed")
    def test_unhoisted_env_and_cascaded_smoo_lfo_read_persistent_slot1(self) -> None:
        """Regression: unhoisted recurrences (an.amp_follower_ud, cascaded si.smoo) feeding zm_osc
        must read live st_fRecK_1 in section 4b, never dead 0.0f scratch st_fRecK_0."""
        import tempfile
        from zoom_faust_fx.faust_bridge import compile_dsp_to_kernel

        dsps = {
            "env_mod_lfo": """
declare name "AdvEnvLfo";
declare zd2_filename "XXADV1";
declare zd2_id "070019f1";
declare version "1.00";
declare zd2_display "ADV1";
declare zd2_badge "A1";
declare zd2_dspload "40";
import("stdfaust.lib");
import("zoom.lib");
rate = hslider("Rate[1]", 40, 0, 100, 1) * 0.01 : si.smoo;
process(xL, xR) = xL * l1, xR * l2 with {
    env = an.amp_follower_ud(0.005, 0.050, max(abs(xL), abs(xR)));
    hz  = 2.0 + 20.0 * rate + 10.0 * env;
    l1  = zm_osc(hz);
    l2  = zm_osccos(hz);
};
""",
            "cascaded_smoo_lfo": """
declare name "AdvCascSmoo";
declare zd2_filename "XXADV2";
declare zd2_id "070019f2";
declare version "1.00";
declare zd2_display "ADV2";
declare zd2_badge "A2";
declare zd2_dspload "40";
import("stdfaust.lib");
import("zoom.lib");
p = hslider("Rate[1]", 50, 0, 100, 1) * 0.01 : si.smoo : si.smoo;
process(xL, xR) = xL * (0.5 + 0.5 * zm_osc(1.0 + 30.0 * p)), xR * (0.5 + 0.5 * zm_oscp(1.0 + 30.0 * p, 3.14159 * p));
""",
        }

        has_zig = _has_zig()
        with tempfile.TemporaryDirectory() as td:
            for name, src in dsps.items():
                p = Path(td) / f"{name}.dsp"
                p.write_text(src, encoding="utf-8")
                out = compile_dsp_to_kernel(p)
                lfo_sec = _extract_lfo_section(out.kernel_c)
                self.assertTrue(lfo_sec, f"{name}: missing Q31 LFO section")
                self.assertIsNone(
                    re.search(r"\bst_[fi]Rec\d+_0\b", lfo_sec),
                    f"{name}: dead slot-0 read in Q31 LFO loop:\n{lfo_sec}",
                )
                self.assertIsNone(
                    re.search(r"\b[fi]Temp\d+\b", lfo_sec),
                    f"{name}: out-of-scope fTemp in Q31 LFO loop:\n{lfo_sec}",
                )
                if has_zig:
                    k = KernelHarness(out.kernel_c, out.manifest)
                    ol, or_ = [], []
                    for blk in range(128):
                        x = [0.3 * math.sin(2.0 * math.pi * 220.0 * (blk * 16 + i) / 44100.0) for i in range(16)]
                        a, b = k.run_block(x, x)
                        ol.extend(a)
                        or_.extend(b)
                    self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in ol + or_))
                    self.assertGreater(max(abs(v) for v in ol), 0.15)


class TestStaticAnalysisBugClasses(unittest.TestCase):
    """Targeted tests for classic source-to-source static-analysis compiler bugs."""

    def test_selectn_lut_rejects_trailing_arithmetic_oob(self) -> None:
        """Prefix-regex bug: `(int)(sh_maxf(0.0f, sh_minf(3.0f, x))) + 1` can be 4 (OOB for float[4])."""
        code = """
        int idx = (int)(sh_maxf(0.0f, sh_minf(3.0f, x))) + 1;
        int p0 = (idx >= 2);
        int p1 = (idx >= 1);
        int p2 = (idx >= 3);
        float y = p0 ? (p2 ? 0.9f : 0.7f) : (p1 ? 0.4f : 0.1f);
        """
        out = collapse_selectn_luts(code)
        self.assertNotIn("_sh_lut_", out)

    def test_selectn_lut_rejects_shadowed_declarations(self) -> None:
        """Scope-shadowing bug: inner `int idx` must never cause outer `idx` ternary collapse."""
        code = """
        int idx = raw_idx;
        if (cond) {
            int idx = (int)(sh_maxf(0.0f, sh_minf(3.0f, x)));
        }
        int p0 = (idx >= 2);
        int p1 = (idx >= 1);
        int p2 = (idx >= 3);
        float y = p0 ? (p2 ? 0.9f : 0.7f) : (p1 ? 0.4f : 0.1f);
        """
        out = collapse_selectn_luts(code)
        self.assertNotIn("_sh_lut_", out)

    def test_clamp_elision_rejects_shadowed_inner_declaration(self) -> None:
        """Scope-shadowing bug: inner non-negative `u` must not elide `sh_floorf(u)` on outer `u`."""
        code = """
        float u = x;
        if (cond) {
            float u = sh_maxf(0.0f, sh_minf(10.0f, x));
        }
        float y = sh_floorf(u);
        """
        out = elide_redundant_clamps_and_floor(code)
        self.assertIn("sh_floorf(u)", out)

    def test_interval_arithmetic_inf_minus_inf_no_unsound_elision(self) -> None:
        """Interval NaN bug: `(+inf) - (+inf)` must widen to `(-inf, +inf)`, never NaN."""
        code = """
        float a = sh_maxf(0.0f, x);
        float b = sh_maxf(0.0f, y);
        float d = a - b;
        float z = sh_floorf(d);
        """
        out = elide_redundant_clamps_and_floor(code)
        self.assertIn("sh_floorf(d)", out)

    def test_mixed_int_float_division_promotion(self) -> None:
        """Mixed int/float division (`1 / fSlow0`, `fSlow0 / 2`) must use `sh_fdiv`, not integer `/`."""
        code = """
        float fSlow0 = 0.5f;
        int i0 = 4;
        int q = i0 / 2;
        float a = 1 / fSlow0;
        float b = fSlow0 / 2;
        """
        out = rewrite_c_divisions_and_math(code)
        self.assertIn("int q = i0 / 2;", out)
        self.assertIn("sh_fdiv(1, fSlow0)", out)
        self.assertNotIn("fSlow0 / 2", out)

    def test_enforce_float32_ignores_comments_and_strings(self) -> None:
        """Float32 literal rewriter must never corrupt numbers inside comments or string literals."""
        code = '/* 1.5 */ // 2.5\nconst char *s = "3.5";\nfloat x = 4.5 + 1e-3;'
        out = enforce_float32_literals(code)
        self.assertIn("/* 1.5 */", out)
        self.assertIn("// 2.5", out)
        self.assertIn('"3.5"', out)
        self.assertIn("4.5f", out)
        self.assertIn("1e-3f", out)

    def test_compile_time_struct_padding_guard_catches_oversized_extra_state(self) -> None:
        """Compile-time sizeof(faust_zd2_state_t) <= 188u guard must reject padded/oversized extra structs."""
        extra_c = """
#define SH_EXTRA_STATE_WORDS 1
typedef struct {
    double oversized_pad[30];
} sh_extra_state_t;
static inline void sh_extra_state_init(sh_extra_state_t *st) { st->oversized_pad[0] = 0.0; }
"""
        faust_c = """
        typedef struct { int fSampleRate; } mydsp;
        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {}
        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) { dsp->fSampleRate = sample_rate; }
        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0]; FAUSTFLOAT* output0 = outputs[0];
            { int i0; for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) { output0[i0] = input0[i0]; } }
        }
        """
        meta = FaustMeta(name="PadOverflow", filename="XXPAD", effect_id="070011f9")
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c, meta, [], extra_helpers_c=extra_c
        )
        self.assertIn("sizeof(faust_zd2_state_t) <= 188u", kernel_c)
        if _has_zig():
            manifest = build_manifest_dict(meta, params, "pad.c", state_bytes)
            with self.assertRaises(Exception):
                KernelHarness(kernel_c, manifest)

    def test_q31_lfo_extreme_rate_and_phase_no_signed_overflow(self) -> None:
        """Extreme Q31 LFO rate (> 22050 Hz) and phase (+/-10000 rad) must wrap/clamp cleanly without UB."""
        faust_c = """
        typedef struct {
            float fHslider0;
            int iRec0[2];
            int fSampleRate;
        } mydsp;
        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "P", &dsp->fHslider0, 1.0f, 0.0f, 1.0f, 0.01f);
        }
        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) { dsp->fSampleRate = sample_rate; }
        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0]; FAUSTFLOAT* input1 = inputs[1];
            FAUSTFLOAT* output0 = outputs[0]; FAUSTFLOAT* output1 = outputs[1];
            float fSlow0 = (float)dsp->fHslider0;
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);
                    float a = __sh_lfo_oscp(1.0e9f * fSlow0, 10000.0f * fSlow0, dsp->iRec0[1]);
                    float b = __sh_lfo_oscp(10.0f, -10000.0f * fSlow0, dsp->iRec0[1]);
                    output0[i0] = (FAUSTFLOAT)((float)input0[i0] * a);
                    output1[i0] = (FAUSTFLOAT)((float)input1[i0] * b);
                    dsp->iRec0[1] = dsp->iRec0[0];
                }
            }
        }
        """
        meta = FaustMeta(name="ExtQ31", filename="XXEQ31", effect_id="070011f8")
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(faust_c, meta, [])
        self.assertIn("sh_clipf(", kernel_c)
        self.assertIn("sh_phase_u32(", kernel_c)
        if _has_zig():
            manifest = build_manifest_dict(meta, params, "extq31.c", state_bytes)
            k = KernelHarness(kernel_c, manifest)
            for _ in range(8):
                a, b = k.run_block([0.4] * 16, [0.4] * 16)
                self.assertTrue(all(math.isfinite(v) and -8.0 < v < 8.0 for v in a + b))

    def test_slot0_liveness_rejects_dynamic_index_aliasing(self) -> None:
        """Dynamic index `dsp->fRec0[j]` must prevent slot-0 liveness elision."""
        from zoom_faust_fx.postprocess.c_ast import analyze_slot0_liveness, parse_c

        code = """
        void f(mydsp *dsp, int j) {
            dsp->fRec0[0] = 1.0f;
            float y = dsp->fRec0[j];
            dsp->fRec0[1] = dsp->fRec0[0];
        }
        """
        b, tree = parse_c(code)
        fn = tree.root_node.children[0]
        body = fn.child_by_field_name("body")
        assert body is not None
        self.assertEqual(analyze_slot0_liveness(body, ["fRec0"], b), set())

    def test_allowlist_comment_string_and_multiline_directive(self) -> None:
        """Allowlist must ignore comments/strings and still reject multiline `ffunction\\n(...)`."""
        from zoom_faust_fx.postprocess.allowlist import FaustAllowlistError, validate_faust_allowlist

        safe_dsp = '''
        /* ffunction(float evil(float), "", "") */
        declare description "mentions ffunction(x) and hbargraph(0, 1)";
        import("stdfaust.lib");
        process = _;
        '''
        validate_faust_allowlist(safe_dsp)  # must not raise

        evil_dsp = '''
        import("stdfaust.lib");
        f = ffunction
            (float evil(float), "", "");
        process = f;
        '''
        with self.assertRaises(FaustAllowlistError):
            validate_faust_allowlist(evil_dsp)


if __name__ == "__main__":
    unittest.main()
