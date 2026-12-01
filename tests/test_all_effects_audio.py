"""
Integration test that compiles and executes every effect in `effects/*`
natively via `KernelHarness` (`zig clang`) and verifies:
  1. It produces finite, non-silent audio within hardware bounds `[-8, 8]`.
  2. Its processed audio differs from the dry input signal.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import List, Tuple
import unittest

from tests.c_harness import KernelHarness, SH_FRAMES

ROOT = Path(__file__).resolve().parent.parent
EFFECTS_DIR = ROOT / "effects"


def _discover_effect_kernels() -> List[Tuple[str, Path, Path]]:
    found: List[Tuple[str, Path, Path]] = []
    for d in sorted(EFFECTS_DIR.iterdir()):
        if not d.is_dir():
            continue
        slug = d.name
        candidates = [
            (d / "gen" / f"{slug}.c", d / "gen" / "manifest.json"),
            (d / f"{slug}.c", d / "manifest.json"),
        ]
        for c_path, m_path in candidates:
            if c_path.is_file() and m_path.is_file():
                found.append((slug, c_path, m_path))
                break
    return found


def _make_test_signal(num_samples: int) -> Tuple[List[float], List[float]]:
    in_l: List[float] = []
    in_r: List[float] = []
    sr = 44100.0
    for i in range(num_samples):
        t = i / sr
        # Multi-tone chord at ~-15 dBFS with slight L/R stereo difference
        s_l = 0.14 * math.sin(2.0 * math.pi * 220.0 * t) + 0.08 * math.sin(2.0 * math.pi * 554.37 * t)
        s_r = 0.14 * math.sin(2.0 * math.pi * 220.0 * t + 0.3) + 0.08 * math.sin(2.0 * math.pi * 659.25 * t)
        in_l.append(s_l)
        in_r.append(s_r)
    return in_l, in_r


class TestAllEffectsAudio(unittest.TestCase):
    def test_all_effects_produce_distinct_audio(self) -> None:
        effects = _discover_effect_kernels()
        self.assertGreater(len(effects), 0, "No effect kernels found in effects/*")

        n_blocks = 1400  # ~0.51 s @ 44.1 kHz
        in_l, in_r = _make_test_signal(n_blocks * SH_FRAMES)

        for slug, c_path, m_path in effects:
            with self.subTest(effect=slug):
                c_src = c_path.read_text(encoding="utf-8")
                manifest = json.loads(m_path.read_text(encoding="utf-8"))
                is_unlatch_default = any(
                    (p.get("footswitch_toggle") or p.get("footswitchToggle")) and p.get("default", 0) == 1
                    for p in manifest.get("params", [])
                )

                with KernelHarness(c_src, manifest) as h:
                    out_l: List[float] = []
                    out_r: List[float] = []
                    split_blk = n_blocks // 2

                    for b in range(n_blocks):
                        if is_unlatch_default:
                            h.set_bypass_fade(0.0 if b < split_blk else 1.0)
                        else:
                            h.set_bypass_fade(1.0)
                        s0 = b * SH_FRAMES
                        s1 = s0 + SH_FRAMES
                        ol, or_ = h.run_block(in_l[s0:s1], in_r[s0:s1])
                        out_l.extend(ol)
                        out_r.extend(or_)

                # Evaluate the last 0.20 s (8,820 samples) after warmup / engage
                tail = 8820
                ol_tail = out_l[-tail:]
                or_tail = out_r[-tail:]
                il_tail = in_l[-tail:]
                ir_tail = in_r[-tail:]

                for v in ol_tail + or_tail:
                    self.assertTrue(math.isfinite(v), f"{slug}: non-finite output sample {v}")
                    self.assertLessEqual(abs(v), 8.0, f"{slug}: output sample {v} exceeds +-8.0")

                rms_out = math.sqrt(
                    sum(x * x + y * y for x, y in zip(ol_tail, or_tail)) / (2.0 * tail)
                )
                diff_rms = math.sqrt(
                    sum((ol - il) ** 2 + (or_ - ir) ** 2 for ol, or_, il, ir in zip(ol_tail, or_tail, il_tail, ir_tail))
                    / (2.0 * tail)
                )

                self.assertGreater(rms_out, 1e-3, f"{slug}: produced near-silent audio (rms={rms_out:.6f})")
                self.assertGreater(diff_rms, 1e-4, f"{slug}: output matches dry input (diff_rms={diff_rms:.6f})")


if __name__ == "__main__":
    unittest.main()
