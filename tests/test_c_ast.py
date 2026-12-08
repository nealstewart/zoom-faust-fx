"""Unit tests for `zoom_faust_fx.postprocess.c_ast` and AST-migrated passes."""

from __future__ import annotations

import unittest

from zoom_faust_fx.postprocess.c_ast import (
    Edit,
    analyze_slot0_liveness,
    apply_edits,
    parse_c,
)
from zoom_faust_fx.postprocess.c_backend import (
    _unwrap_faust_int_ops_ast,
    convert_faust_c_to_zd2_kernel,
)
from zoom_faust_fx.postprocess.models import FaustMeta
from zoom_faust_fx.postprocess.rewriter import (
    collapse_selectn_luts,
    elide_redundant_clamps_and_floor,
    enforce_float32_literals,
    hoist_block_rate_smoothers,
    rewrite_c_divisions_and_math,
)


class TestCAstHelpers(unittest.TestCase):
    def test_apply_edits_non_overlapping_and_overlap_guard(self) -> None:
        src = b"float x = 1.0 + 2.0;"
        out = apply_edits(src, [Edit(10, 13, "1.0f"), Edit(16, 19, "2.0f")])
        self.assertEqual(out, "float x = 1.0f + 2.0f;")

        with self.assertRaises(ValueError):
            apply_edits(src, [Edit(10, 15, "a"), Edit(12, 16, "b")])

    def test_slot0_liveness_straight_line_and_branches(self) -> None:
        code = """
        void f(mydsp* dsp) {
            dsp->fRec0[0] = 1.0f;
            float a = dsp->fRec0[0] + dsp->fRec0[1];
            dsp->fRec0[1] = dsp->fRec0[0];

            float b = dsp->fRec1[0];
            dsp->fRec1[0] = 2.0f;

            if (a > 0.0f) {
                dsp->fRec2[0] = 1.0f;
            } else {
                dsp->fRec2[0] = -1.0f;
            }
            float c = dsp->fRec2[0];

            if (a > 0.0f) {
                dsp->fRec3[0] = 1.0f;
            }
            float d = dsp->fRec3[0];
        }
        """
        sb, tree = parse_c(code)
        body = tree.root_node.children[0].child_by_field_name("body")
        assert body is not None
        eph = analyze_slot0_liveness(body, ["fRec0", "fRec1", "fRec2", "fRec3"], sb)
        self.assertEqual(eph, {"fRec0", "fRec2"})


class TestAstRewriterAndBackend(unittest.TestCase):
    def test_rewriter_preserves_int_div_and_comments(self) -> None:
        code = """
        int count = 16;
        int idx = count / 2;
        float ratio = x / 2.0;
        float nested = (a / b) / (c / d);
        /* comment with 1.0 and a/b */
        """
        out = rewrite_c_divisions_and_math(code)
        self.assertIn("int idx = count / 2;", out)
        self.assertIn("sh_fdiv(x, 2.0f)", out)
        self.assertIn("sh_fdiv((sh_fdiv(a, b)), (sh_fdiv(c, d)))", out)
        self.assertIn("/* comment with 1.0 and a/b */", out)

        lit = enforce_float32_literals('const char *s = "1.0"; double v = 1.0;')
        self.assertIn('"1.0"', lit)
        self.assertIn("float v = 1.0f;", lit)

    def test_faustpower2_reciprocal_rewrite_and_reassignment_safety(self) -> None:
        # Pure identifier denominator rewrites ONLY when a sibling sh_fdiv(..., d) exists for CSE
        pure = """
        float y1 = a / d;
        float y2 = b / mydsp_faustpower2_f(d);
        float y3 = c / mydsp_faustpower2_f(solo);
        """
        out_pure = rewrite_c_divisions_and_math(pure)
        self.assertIn("sh_fdiv(a, d)", out_pure)
        self.assertIn("((b) * mydsp_faustpower2_f(sh_rcp(d)))", out_pure)
        self.assertIn("sh_fdiv(c, mydsp_faustpower2_f(solo))", out_pure)

        # Reassignments / side effects inside mydsp_faustpower2_f(...) must NOT be rewritten
        mutating = """
        float r1 = a / mydsp_faustpower2_f(d = x + 1.0f);
        float r2 = a / mydsp_faustpower2_f(d += 1.0f);
        float r3 = a / mydsp_faustpower2_f(d++);
        float r4 = a / mydsp_faustpower2_f(foo(d));
        """
        out_mut = rewrite_c_divisions_and_math(mutating)
        self.assertNotIn("mydsp_faustpower2_f(sh_rcp(", out_mut)
        self.assertIn("sh_fdiv(a, mydsp_faustpower2_f(d = x + 1.0f))", out_mut)
        self.assertIn("sh_fdiv(a, mydsp_faustpower2_f(d += 1.0f))", out_mut)
        self.assertIn("sh_fdiv(a, mydsp_faustpower2_f(d++))", out_mut)
        self.assertIn("sh_fdiv(a, mydsp_faustpower2_f(foo(d)))", out_mut)

        # Intervening reassignment between `a / d` and `b / mydsp_faustpower2_f(d)`:
        # must remain strictly ordered (no hoisting across the reassignment)
        reassigned = """
        float z1 = a / d;
        d = d + 1.0f;
        float z2 = b / mydsp_faustpower2_f(d);
        """
        out_re = rewrite_c_divisions_and_math(reassigned)
        idx_z1 = out_re.index("sh_fdiv(a, d)")
        idx_assign = out_re.index("d = d + 1.0f;")
        idx_z2 = out_re.index("((b) * mydsp_faustpower2_f(sh_rcp(d)))")
        self.assertLess(idx_z1, idx_assign)
        self.assertLess(idx_assign, idx_z2)

    def test_collapse_selectn_luts_and_reassignment_guard(self) -> None:
        code = """
        int iSlow1 = (int)(sh_maxf(0.0f, sh_minf(3.0f, sh_floorf((float)(fHslider1) + 0.5f))));
        int iSlow2 = iSlow1 >= 2;
        int iSlow3 = iSlow1 >= 1;
        int iSlow4 = iSlow1 >= 3;
        float fSlow5 = ((iSlow2) ? ((iSlow4) ? 0.4f : 0.3f) : ((iSlow3) ? 0.2f : 0.1f));
        float fSlow6 = ((iSlow2) ? ((iSlow4) ? -4.0f : -3.0f) : ((iSlow3) ? -2.0f : -1.0f));
        """
        out = collapse_selectn_luts(code)
        self.assertIn("static const float _sh_lut_0[4] = { 0.1f, 0.2f, 0.3f, 0.4f };", out)
        self.assertIn("static const float _sh_lut_1[4] = { -1.0f, -2.0f, -3.0f, -4.0f };", out)
        self.assertIn("_sh_lut_0[iSlow1]", out)
        self.assertIn("_sh_lut_1[iSlow1]", out)

        # If iSlow1 is ever reassigned, it must NOT collapse into a LUT
        mutated = code + "\niSlow1 = 0;\n"
        out_mut = collapse_selectn_luts(mutated)
        self.assertNotIn("_sh_lut_", out_mut)

    def test_elide_redundant_clamps_and_floor_with_reassignment_guard(self) -> None:
        code = """
        float d = sh_maxf(4.0f, sh_minf(248.0f, x));
        float dm = -0.999995f + d;
        int id = (int)(dm);
        float fl = sh_floorf(dm);
        int idx0 = faustmini(4096, faustmaxi(0, id));
        int idx3 = faustmini(4096, faustmaxi(0, 3 + id));
        """
        out = elide_redundant_clamps_and_floor(code)
        self.assertNotIn("sh_floorf", out)
        self.assertNotIn("faustmini", out)
        self.assertNotIn("faustmaxi", out)
        self.assertIn("((float)(int)(dm))", out)

        # Negative-possible floor and out-of-bounds clamp must be preserved
        unsafe = """
        float neg = sh_maxf(-5.0f, sh_minf(10.0f, x));
        float fl_neg = sh_floorf(neg);
        int idx_u = faustmini(4096, faustmaxi(0, (int)(neg)));
        """
        out_u = elide_redundant_clamps_and_floor(unsafe)
        self.assertIn("sh_floorf(neg)", out_u)
        self.assertIn("faustmaxi(0, (int)(neg))", out_u)

        # Mutated variables must NOT have their clamps or floor elided
        mut = code + "\ndm = -10.0f;\nid = -5;\n"
        out_m = elide_redundant_clamps_and_floor(mut)
        self.assertIn("sh_floorf(dm)", out_m)
        self.assertIn("faustmaxi(0, id)", out_m)

    def test_hoist_block_rate_smoothers(self) -> None:
        inline_consts = [
            "    const float st_fConst1 = sh_fdiv(44.1f, st_fConst0);",
            "    const float st_fConst2 = 1.0f - st_fConst1;",
        ]
        pre = "float fSlow0 = 0.001f * fHslider0;\nfloat fSlow1 = st_fConst1 * fHslider1;"
        loop = """
        st_fRec0_0 = fSlow0 + 0.999f * st_fRec0_1;
        st_fRec1_0 = fSlow1 + st_fConst2 * st_fRec1_1;
        st_fRec2_0 = 0.5f * in0 + 0.5f * st_fRec2_1;
        st_fRec3_0 = fSlow0 + 1.0f * st_fRec3_1;
        out0 = in0 * st_fRec0_0 + st_fRec1_0 + st_fRec2_0 + st_fRec3_0;
        st_fRec0_1 = st_fRec0_0;
        st_fRec1_1 = st_fRec1_0;
        st_fRec2_1 = st_fRec2_0;
        st_fRec3_1 = st_fRec3_0;
        """
        new_pre, new_loop = hoist_block_rate_smoothers(pre, loop, inline_consts)
        # fRec0 (0.999f) and fRec1 (st_fConst2) must be hoisted to block rate
        self.assertIn("st_fRec0_1 =", new_pre)
        self.assertIn("st_fRec1_1 =", new_pre)
        self.assertNotIn("st_fRec0_0", new_loop)
        self.assertNotIn("st_fRec1_0", new_loop)
        self.assertIn("in0 * st_fRec0_1 + st_fRec1_1", new_loop)
        # Audio filter fRec2 and ramp fRec3 (p == 1.0f) must stay in the sample loop
        self.assertIn("st_fRec2_0 = 0.5f * in0 + 0.5f * st_fRec2_1;", new_loop)
        self.assertIn("st_fRec3_0 = fSlow0 + 1.0f * st_fRec3_1;", new_loop)

    def test_unwrap_nested_faust_int_ops(self) -> None:
        expr = "int k = faust_wrap_add(faust_wrap_mul(i0, 2), faust_wrap_sub(j0, 1));"
        out = _unwrap_faust_int_ops_ast(expr)
        self.assertNotIn("faust_wrap_", out)
        self.assertEqual(out, "int k = ((((i0) * (2))) + (((j0) - (1))));")

    def test_nested_sh_lfo_call_with_faustpower(self) -> None:
        faust_c = """
        typedef struct {
            float fHslider0;
            float fRec0[2];
            int iRec0[2];
            int fSampleRate;
        } mydsp;

        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Rate", &dsp->fHslider0, 1.0f, 0.1f, 10.0f, 0.1f);
        }

        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {
            dsp->fSampleRate = sample_rate;
        }

        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* output0 = outputs[0];
            float fSlow0 = (float)dsp->fHslider0;
            /* C99 loop */
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);
                    dsp->fRec0[0] = 0.5f * (float)input0[i0];
                    float fTemp0 = __sh_lfo_osc(fSlow0 + 0.1f * mydsp_faustpower2_f(dsp->fRec0[1]), dsp->iRec0[1]);
                    output0[i0] = (FAUSTFLOAT)(dsp->fRec0[0] * fTemp0);
                    dsp->fRec0[1] = dsp->fRec0[0];
                    dsp->iRec0[1] = dsp->iRec0[0];
                }
            }
        }
        """
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c, FaustMeta(name="NestLfo", filename="XXNLFO", effect_id="070011ff"), []
        )
        self.assertEqual(len(params), 1)
        self.assertIn("Stock-style Q31 LFO Loop 1", kernel_c)
        self.assertIn("mydsp_faustpower2_f(st_fRec0_1)", kernel_c)
        self.assertIn("sh_lfo_0[i0]", kernel_c)
        self.assertLessEqual(state_bytes, 188)

    def test_hoisted_smoother_rewritten_in_q31_lfo_loop(self) -> None:
        """Regression: a block-rate hoisted si.smoo feeding __sh_lfo_osc must read st_fRecK_1, not dead st_fRecK_0."""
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
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Freq", &dsp->fHslider0, 100.0f, 40.0f, 1200.0f, 1.0f);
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
            float fSlow0 = dsp->fConst1 * (float)dsp->fHslider0;
            {
                int i0;
                for (i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                    dsp->iRec0[0] = faust_wrap_add(1, dsp->iRec0[1]);
                    dsp->fRec0[0] = fSlow0 + dsp->fConst2 * dsp->fRec0[1];
                    float fTemp0 = __sh_lfo_osc(dsp->fRec0[0], dsp->iRec0[1]);
                    output0[i0] = (FAUSTFLOAT)((float)input0[i0] * fTemp0);
                    dsp->fRec0[1] = dsp->fRec0[0];
                    dsp->iRec0[1] = dsp->iRec0[0];
                }
            }
        }
        """
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c, FaustMeta(name="SmooLfo", filename="XXSLFO", effect_id="070011fe"), []
        )
        self.assertEqual(len(params), 1)
        self.assertIn("st_fRec0_1 = _sh_s16_0 * fSlow0 + _sh_p16_0 * st_fRec0_1;", kernel_c)
        self.assertIn("sh_clipf((st_fRec0_1), 0.0f, 22050.0f) * 97391.548f", kernel_c)
        self.assertNotIn("(st_fRec0_0)", kernel_c)
        self.assertLessEqual(state_bytes, 188)

    def test_fold_inline_sr_consts_under_ti_guard(self) -> None:
        """Pure SH_SAMPLE_RATE-only st_fConst* are pre-folded for TI cl6x while preserving dynamic #else."""
        faust_c = """
        typedef struct {
            float fHslider0;
            float fConst0;
            float fConst1;
            float fConst2;
            int fSampleRate;
        } mydsp;

        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Gain", &dsp->fHslider0, 0.5f, 0.0f, 1.0f, 0.01f);
        }

        void instanceConstantsmydsp(mydsp* dsp, int sample_rate) {
            dsp->fSampleRate = sample_rate;
            dsp->fConst0 = (float)sample_rate;
            dsp->fConst1 = 44.1f / dsp->fConst0;
            dsp->fConst2 = expf(-219.91148f / dsp->fConst0);
        }

        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* output0 = outputs[0];
            float fSlow0 = dsp->fConst1 * dsp->fConst2 * (float)dsp->fHslider0;
            for (int i0 = 0; i0 < count; i0 = faust_wrap_add(i0, 1)) {
                output0[i0] = (FAUSTFLOAT)((float)input0[i0] * fSlow0);
            }
        }
        """
        kernel_c, _, _ = convert_faust_c_to_zd2_kernel(
            faust_c, FaustMeta(name="FoldConst", filename="XXFLDC", effect_id="070011fd"), []
        )
        self.assertIn("#ifdef __TI_COMPILER_VERSION__", kernel_c)
        self.assertIn("const float st_fConst0 = 44100.0f;", kernel_c)
        self.assertIn("const float st_fConst1 = 0.001f;", kernel_c)
        self.assertIn("const float st_fConst2 = 0.99502576f;", kernel_c)
        self.assertIn("const float st_fConst2 = sh_expf(sh_fdiv(-219.91148f, st_fConst0));", kernel_c)


if __name__ == "__main__":
    unittest.main()
