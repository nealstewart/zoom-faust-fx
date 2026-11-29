"""
tests/test_faust_unit.py — Unit tests for the `tools/faust2zd2_pkg/` Faust
transpiler and C674x kernel emitter:

  1. `models.py`: `strip_c_comments`, `parse_faust_dsp_metadata` (declarations,
     UI controls `hslider`/`vslider`/`nentry`/`checkbox`/`button`, bracket tags,
     `stock_vol` heuristic, parameter ordering & deduplication).
  2. `rewriter.py`: `enforce_float32_literals` (zero `double` types/literals),
     `rewrite_c_divisions_and_math` (`/` and `/=` to `sh_fdiv`, `<math.h>`
     function redirects).
  3. `c_backend.py`: `convert_faust_c_to_zd2_kernel` (`faust -lang c`
     struct + `computemydsp` converter) + native C compilation and execution
     verification via `KernelHarness`.
  4. `emitter.py`: `build_manifest_dict` (linear, `log`, `exp`, `stock_vol`,
     discrete `values`, and trailing `footswitch` toggle generation).
"""

from __future__ import annotations

import math
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
if str(ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "tools"))

from zoom_faust_fx.faust_bridge import compile_dsp_to_kernel
from zoom_faust_fx.postprocess import (
    FaustMeta,
    FaustParam,
    build_manifest_dict,
    convert_faust_c_to_zd2_kernel,
    enforce_float32_literals,
    parse_faust_dsp_metadata,
    rewrite_c_divisions_and_math,
    strip_c_comments,
)
from tests.c_harness import KernelHarness, SH_FRAMES


class TestFaustModelsAndParser(unittest.TestCase):
    """Unit tests for `tools/faust2zd2_pkg/models.py`."""

    def test_strip_c_comments(self) -> None:
        src = """
        // single line comment
        declare name "TestFx"; /* inline block
        comment */
        process = _ * 0.5; // trailing
        """
        cleaned = strip_c_comments(src)
        self.assertNotIn("single line", cleaned)
        self.assertNotIn("inline block", cleaned)
        self.assertIn('declare name "TestFx";', cleaned)
        self.assertIn("process = _ * 0.5;", cleaned)

    def test_parse_faust_dsp_metadata_and_controls(self) -> None:
        dsp = """
        declare name "MySynthFx";
        declare zd2_filename "XXSYNTH";
        declare zd2_id "0x070011a0";
        declare version "1.20";
        declare zd2_display "SYNTH FX";
        declare zd2_badge "SY";
        declare description "Test synth effect.";
        declare zd2_dspload "19";
        declare author "waveformer";
        declare zd2_footswitch "true";

        // Out-of-order controls with bracket tags
        p_vol  = hslider("Level[4][tooltip:Master output level.]", 80, 0, 100, 1);
        p_freq = vslider("Freq[1][unit:Hz][scale:log][tooltip:Cutoff freq.]", 1000, 100, 10000, 1);
        p_mode = nentry("Mode[2][values:LP|BP|HP|NOTCH]", 1, 0, 3, 1);
        p_sw   = checkbox("Bright[3]");
        p_trig = button("Tap[5]");
        // Duplicate label should be deduplicated
        p_freq_dup = vslider("Freq[1][unit:Hz][scale:log]", 1000, 100, 10000, 1);
        process = _;
        """
        meta, params = parse_faust_dsp_metadata(dsp)
        self.assertEqual(meta.name, "MySynthFx")
        self.assertEqual(meta.filename, "XXSYNTH")
        self.assertEqual(meta.effect_id, "070011a0")
        self.assertEqual(meta.version, "1.20")
        self.assertEqual(meta.display, "SYNTH FX")
        self.assertEqual(meta.badge, "SY")
        self.assertEqual(meta.dspload, 19)
        self.assertEqual(meta.author, "waveformer")
        self.assertEqual(meta.footswitch, {})

        # 5 unique controls sorted by [1]..[5]
        self.assertEqual(len(params), 5)
        self.assertEqual([p.label for p in params], ["Freq", "Mode", "Bright", "Level", "Tap"])

        self.assertEqual(params[0].scale, "log")
        self.assertEqual(params[0].unit, "Hz")
        self.assertEqual(params[0].c_macro_name, "SH_PARAM_FREQ")

        self.assertEqual(params[1].values, ["LP", "BP", "HP", "NOTCH"])
        self.assertEqual(params[2].values, ["OFF", "ON"])
        # Level 0..100 init 80 auto-detects as stock_vol
        self.assertTrue(params[3].is_stock_vol)
        self.assertEqual(params[4].values, ["OFF", "TRIG"])

        # build_manifest_dict should append the trailing ON/OFF footswitch toggle
        manifest = build_manifest_dict(meta, params, "mysynth.c", 32)
        self.assertEqual(len(manifest["params"]), 6)
        self.assertEqual(manifest["params"][-1]["name"], "ON/OFF")
        self.assertTrue(manifest["params"][-1]["footswitch_toggle"])
        self.assertTrue(manifest["params"][-1]["trailing"])
        # Log-scaled Freq 100..10000 with init 1000 should land at click 50 of 100
        self.assertEqual(manifest["params"][0]["default"], 50)
        self.assertEqual(manifest["params"][3]["curve"], "stock_vol")


class TestFaustRewriter(unittest.TestCase):
    """Unit tests for `tools/faust2zd2_pkg/rewriter.py`."""

    def test_enforce_float32_literals(self) -> None:
        code = "double x = 1.0 + 0.25 * 3.14159265e+00 - 1e-5 + .5 - 2.;"
        out = enforce_float32_literals(code)
        self.assertNotIn("double", out)
        self.assertIn("float x = 1.0f + 0.25f * 3.14159265e+00f - 1e-5f + .5f - 2.f;", out)

    def test_rewrite_c_divisions_and_math(self) -> None:
        code = """
        double a = sin(x) / cos(y);
        float b = (a + 1.0) / (2.0 * sqrt(z));
        b /= 3.5;
        float c = pow(10.0, db / 20.0) + tanh(u);
        """
        out = rewrite_c_divisions_and_math(code)
        self.assertNotIn("/", out)
        self.assertNotIn("double", out)
        self.assertIn("sh_fdiv(sh_sinf(x), sh_cosf(y))", out)
        self.assertIn("sh_fdiv((a + 1.0f), (2.0f * sh_sqrtf(z)))", out)
        self.assertIn("b = sh_fdiv(b, 3.5f);", out)
        self.assertIn("sh_powf(10.0f, sh_fdiv(db, 20.0f))", out)
        self.assertIn("sh_tanhf(u)", out)


class TestFaustCBackendConverter(unittest.TestCase):
    """Unit tests for `tools/faust2zd2_pkg/c_backend.py` (Mode 1 `faust -lang c` converter)."""

    def test_convert_faust_c_to_zd2_kernel_and_execute_natively(self) -> None:
        dsp_text = """
        declare name "FaustCMod";
        declare zd2_filename "XXFSTC1";
        declare zd2_id "070011e0";
        import("stdfaust.lib");
        drive = hslider("Drive[1]", 50, 0, 100, 1);
        level = hslider("Level[2][curve:stock_vol]", 80, 0, 100, 1);
        process = _;
        """
        # Authentic `faust -lang c -cn mydsp` output structure
        faust_c_output = """
        typedef struct {
            int fSampleRate;
            FAUSTFLOAT fHslider0;
            FAUSTFLOAT fHslider1;
            float fRec0[2];
        } mydsp;

        void buildUserInterfacemydsp(mydsp* dsp, UIGlue* ui_interface) {
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Drive", &dsp->fHslider0, 50.0f, 0.0f, 100.0f, 1.0f);
            ui_interface->addHorizontalSlider(ui_interface->uiInterface, "Level", &dsp->fHslider1, 80.0f, 0.0f, 100.0f, 1.0f);
        }

        void computemydsp(mydsp* dsp, int count, FAUSTFLOAT** inputs, FAUSTFLOAT** outputs) {
            FAUSTFLOAT* input0 = inputs[0];
            FAUSTFLOAT* input1 = inputs[1];
            FAUSTFLOAT* output0 = outputs[0];
            FAUSTFLOAT* output1 = outputs[1];
            double fSlow0 = (1.0 + 0.04 * (double)dsp->fHslider0);
            double fSlow1 = (double)dsp->fHslider1 / (1.0 + 0.2 * fSlow0);
            for (int i0 = 0; i0 < count; i0 = i0 + 1) {
                double fTemp0 = (double)input0[i0];
                dsp->fRec0[0] = 0.5 * dsp->fRec0[1] + 0.5 * tanh(fTemp0 * fSlow0);
                output0[i0] = (FAUSTFLOAT)(dsp->fRec0[0] * fSlow1);
                output1[i0] = (FAUSTFLOAT)(dsp->fRec0[0] * fSlow1);
                dsp->fRec0[1] = dsp->fRec0[0];
            }
        }
        """
        meta, dsp_params = parse_faust_dsp_metadata(dsp_text)
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c_output, meta, dsp_params
        )

        # Verify all double types, "/" divisions, tanh(), and array states were rewritten
        self.assertNotIn("double", kernel_c)
        self.assertIn("sh_fdiv(", kernel_c)
        self.assertIn("sh_tanhf(", kernel_c)
        self.assertIn("st_fRec0_0", kernel_c)
        self.assertIn("st_fRec0_1", kernel_c)
        self.assertEqual(state_bytes, 16)

        manifest = build_manifest_dict(meta, params, "faustcmod.c", state_bytes)
        with KernelHarness(kernel_c, manifest) as h:
            sig = [0.25 * math.sin(2.0 * math.pi * i / 16.0) for i in range(SH_FRAMES)]
            out_l, out_r = h.run_block(sig, sig)
            self.assertEqual(out_l, out_r)
            for s in out_l:
                self.assertTrue(math.isfinite(s))
            self.assertGreater(sum(s * s for s in out_l), 1e-3)

    def test_zoom_q31_lfo_and_lfo_sync(self) -> None:
        """
        Verify stock-style Q31 LFOs (`zm_osc`, `zm_osccos`, `zm_lf_triangle`,
        `zm_lf_sh`, etc.) + `[zoom:lfo_sync]` / `[lfo_sync:...]` lower to:
          - Loop 1 streaming `ctx[9..10]` with shared `uint32_t lfo_ph_0`
          - `SH_EDIT_RATE` using `sh_smooth_i32` & `sh_note_to_ms`
          - `manifest.json` with `bpm_sync: true` & `lfo_sync` Hz/note config
          - Accurate quadrature output when executed natively in `KernelHarness`
        """
        dsp_text = """
        declare name "LfoQuad";
        declare zd2_filename "XXLFOQ";
        declare zd2_id "070011fa";
        import("stdfaust.lib");
        import("zoom.lib");

        rate  = hslider("Rate[1][zoom:lfo_sync]", 2.0, 0.1, 10.0, 0.1);
        depth = hslider("Depth[2]", 1.0, 0.0, 1.0, 0.01);

        s = zm_osc(rate);
        c = zm_osccos(rate);
        process(l, r) = l * (0.5 + 0.5 * depth * s), r * (0.5 + 0.5 * depth * c);
        """
        meta, params = parse_faust_dsp_metadata(dsp_text)
        self.assertEqual(len(params), 2)
        self.assertIsNotNone(params[0].lfo_sync)
        self.assertEqual(params[0].lfo_sync["min_dhz"], 1)
        self.assertEqual(params[0].lfo_sync["max_dhz"], 100)
        self.assertEqual(params[0].lfo_sync["step_dhz"], 1)
        self.assertIn("1/32", params[0].lfo_sync["notes"])
        self.assertIn("1/4", params[0].lfo_sync["notes"])

        with tempfile.TemporaryDirectory() as td:
            dsp_path = Path(td) / "lfoquad.dsp"
            dsp_path.write_text(dsp_text, encoding="utf-8")
            compiled = compile_dsp_to_kernel(dsp_path, search_dirs=[ROOT / "effects"])
        kernel_c = compiled.kernel_c
        manifest = compiled.manifest

        # Verify Loop 1, Q31 ramp stream, shared phase accumulator, and edit handler
        self.assertIn("Stock-style Q31 LFO Loop 1", kernel_c)
        self.assertIn("ctx[9]", kernel_c)
        self.assertIn("ctx[10]", kernel_c)
        self.assertIn("uint32_t lfo_ph_0;", kernel_c)
        self.assertNotIn("lfo_ph_1", kernel_c)  # zm_osc + zm_osccos share ONE phase accumulator
        self.assertIn("void SH_EDIT_RATE(", kernel_c)
        self.assertIn("sh_smooth_i32(", kernel_c)
        self.assertIn("sh_note_to_ms(", kernel_c)

        rate_entry = manifest["params"][0]
        self.assertTrue(rate_entry["bpm_sync"])
        self.assertEqual(rate_entry["lfo_sync"]["min_dhz"], 1)
        self.assertEqual(rate_entry["lfo_sync"]["max_dhz"], 100)
        self.assertEqual(rate_entry["default"], 19)  # (2.0 - 0.1) / 0.1 = 19
        self.assertEqual(rate_entry["max"], 109)     # 99 Hz clicks + 10 note divisions

        # Run natively in KernelHarness with DC=1.0 input to read out LFO waveforms directly
        with KernelHarness(kernel_c, manifest) as h:
            dc = [1.0] * SH_FRAMES
            s_vals: list[float] = []
            c_vals: list[float] = []
            # Run 0.5 s (~1378 blocks @ 2.0 Hz = 1 full cycle)
            for _ in range(1400):
                ol, or_ = h.run_block(dc, dc)
                s_vals.extend((v - 0.5) * 2.0 for v in ol)
                c_vals.extend((v - 0.5) * 2.0 for v in or_)
            self.assertGreater(max(s_vals), 0.98)
            self.assertLess(min(s_vals), -0.98)
            self.assertGreater(max(c_vals), 0.98)
            self.assertLess(min(c_vals), -0.98)
            # Quadrature identity: sin^2 + cos^2 ~= 1 everywhere
            r2 = [sv * sv + cv * cv for sv, cv in zip(s_vals[::64], c_vals[::64])]
            self.assertGreater(min(r2), 0.97)
            self.assertLess(max(r2), 1.03)


if __name__ == "__main__":
    unittest.main()
