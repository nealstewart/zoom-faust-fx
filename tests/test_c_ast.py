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
    enforce_float32_literals,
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


if __name__ == "__main__":
    unittest.main()
