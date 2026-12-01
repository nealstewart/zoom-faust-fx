"""Fast kernel-exact WASM preview compiler and automated native C kernel test runner."""

from __future__ import annotations

import base64
from collections import OrderedDict
import hashlib
import importlib.util
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

from .. import faust_bridge
from ..input_loader import _deep_merge_manifest

ROOT = Path(__file__).resolve().parent.parent.parent
EFFECTS_DIR = ROOT / "effects"
ZIG_CACHE_DIR = ROOT / ".zig-cache"

_CACHE_LOCK = threading.Lock()
_WASM_CACHE: OrderedDict[str, dict[str, Any]] = OrderedDict()
_WASM_CACHE_MAX = 32

_BUILD_WASM_MOD: Any = None


def _get_build_wasm_mod() -> Any:
    global _BUILD_WASM_MOD
    if _BUILD_WASM_MOD is None:
        mod_path = ROOT / "web" / "build_wasm.py"
        spec = importlib.util.spec_from_file_location("zoom_web_build_wasm", str(mod_path))
        if spec is None or spec.loader is None:
            raise RuntimeError(f"Cannot load {mod_path}")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _BUILD_WASM_MOD = mod
    return _BUILD_WASM_MOD


def _zig_env() -> dict[str, str]:
    env = dict(os.environ)
    cache_str = str(ZIG_CACHE_DIR)
    env.setdefault("ZIG_GLOBAL_CACHE_DIR", cache_str)
    env.setdefault("ZIG_LOCAL_CACHE_DIR", cache_str)
    ZIG_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    return env


def parse_dsp_error(exc: Exception, stage: str) -> dict[str, Any]:
    """Extract structured {stage, message, line, column, suggestion} from an exception."""
    raw = str(exc).strip()
    line: int | None = None
    col: int | None = None
    suggestion: str | None = None

    # Faust CLI format: "foo.dsp : 14 : ERROR : syntax error, unexpected ..."
    m_faust = re.search(r"\.dsp\s*:\s*(\d+)\s*:\s*(?:(\d+)\s*:\s*)?(?:ERROR|WARNING)\s*:\s*(.*)", raw, re.IGNORECASE)
    if m_faust:
        line = int(m_faust.group(1))
        if m_faust.group(2):
            col = int(m_faust.group(2))
    else:
        # Generic file:line:col format (clang / faust)
        m_generic = re.search(r":(\d+):(\d+):\s*(?:error|warning)?:?\s*(.*)", raw, re.IGNORECASE)
        if m_generic:
            line = int(m_generic.group(1))
            col = int(m_generic.group(2))

    m_alt = re.search(r"Alternative:\s*([^\n]+)", raw)
    if m_alt:
        suggestion = m_alt.group(1).strip()
    elif "power of two" in raw.lower():
        suggestion = "Replace the delay max size with the next power of two (e.g. 1024, 2048, 4096, 8192, 16384, 32768)."

    return {
        "ok": False,
        "stage": stage,
        "message": raw,
        "line": line,
        "column": col,
        "suggestion": suggestion,
    }


def _compile_dsp_to_kernel_and_manifest(
    dsp_code: str,
    manifest_override: dict[str, Any] | None,
    name: str,
) -> tuple[faust_bridge.FaustCompileOutput, dict[str, Any]]:
    stem = re.sub(r"[^A-Za-z0-9_-]+", "_", (name or "custom_fx").strip()).strip("_") or "custom_fx"
    with tempfile.TemporaryDirectory(prefix="zfx_preview_") as td:
        dsp_path = Path(td) / f"{stem}.dsp"
        dsp_path.write_text(dsp_code, encoding="utf-8")
        faust_out = faust_bridge.compile_dsp_to_kernel(
            dsp_path,
            search_dirs=[Path(td), EFFECTS_DIR],
        )

    manifest = dict(faust_out.manifest)
    if manifest_override:
        clean_ov = dict(manifest_override)
        if isinstance(clean_ov.get("id"), str) and clean_ov["id"].lower().startswith("0x"):
            clean_ov["id"] = clean_ov["id"][2:]
        manifest = _deep_merge_manifest(manifest, clean_ov)

    manifest.setdefault("name", name or "CustomFX")
    return faust_out, manifest


def compile_preview_wasm(
    dsp_code: str,
    *,
    manifest_override: dict[str, Any] | None = None,
    name: str = "custom_fx",
) -> dict[str, Any]:
    """
    Compile Faust DSP through the real C674x postprocessor and Zig wasm32-freestanding
    so Studio previews the exact Zoom MS Plus C kernel in 16-sample blocks.
    """
    t0 = time.perf_counter()
    cache_key = hashlib.sha256(
        json.dumps(
            {"dsp": dsp_code, "manifest": manifest_override or {}, "name": name},
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()

    with _CACHE_LOCK:
        cached = _WASM_CACHE.get(cache_key)
        if cached is not None:
            _WASM_CACHE.move_to_end(cache_key)
            out = dict(cached)
            out["cached"] = True
            out["compile_ms"] = round((time.perf_counter() - t0) * 1000.0, 1)
            return out

    # Stage 1: Faust allowlist + codegen + C674x postprocess
    try:
        faust_out, manifest = _compile_dsp_to_kernel_and_manifest(dsp_code, manifest_override, name)
    except Exception as exc:
        stage = "allowlist" if "Disallowed" in str(exc) or "Unsupported" in str(exc) or "power-of-two" in str(exc) else "faust_codegen"
        return parse_dsp_error(exc, stage)

    # Stage 2: Zig wasm32-freestanding compilation
    try:
        bw = _get_build_wasm_mod()
        zig_exe = bw.find_zig_exe()
        sym = re.sub(r"[^A-Za-z0-9]", "", manifest["name"]) or "CustomFX"
        fn_name = f"Fx_SFX_{sym}"
        sh_params_h, enriched_params = bw.synthesize_sh_params_h(manifest)
        kernel_src = faust_out.kernel_c
        needs_sdram = ("instance[3]" in kernel_src) or ("dd[0]" in kernel_src)

        patched_src = kernel_src.replace('#include "sh_params.h"', sh_params_h)
        patched_src += bw.make_wasm_shim(fn_name, enriched_params, needs_sdram)

        zig_real = zig_exe.resolve()
        zig_inc_candidates = [
            zig_real.parent / "lib" / "include",
            zig_real.parent / "lib" / "zig" / "include",
            zig_real.parent.parent / "lib" / "zig" / "include",
            zig_exe.parent.parent / "lib" / "zig" / "include",
        ]
        zig_inc = next((p for p in zig_inc_candidates if p.is_dir()), None)

        env = _zig_env()
        with tempfile.TemporaryDirectory(prefix="zfx_wasm_") as td:
            c_file = Path(td) / "kernel.c"
            obj_file = Path(td) / "kernel.o"
            wasm_file = Path(td) / "kernel.wasm"
            c_file.write_text(patched_src, encoding="utf-8")

            cmd_cc = [
                str(zig_exe),
                "clang",
                "-target", "wasm32-freestanding",
                "-ffreestanding",
                "-fno-builtin",
                "-O2",
                "-c",
                "-Wno-unused-value",
                "-Wno-parentheses-equality",
                "-Wno-unused-variable",
            ]
            if zig_inc is not None:
                cmd_cc.extend(["-isystem", str(zig_inc)])
            cmd_cc.extend([str(c_file), "-o", str(obj_file)])

            res_cc = subprocess.run(cmd_cc, capture_output=True, text=True, env=env)
            if res_cc.returncode != 0:
                raise RuntimeError(f"zig clang wasm32 failed:\n{res_cc.stderr}\n{res_cc.stdout}")

            cmd_ld = [
                str(zig_exe),
                "wasm-ld",
                "--no-entry",
                "--export-dynamic",
                "--strip-all",
                str(obj_file),
                "-o", str(wasm_file),
            ]
            res_ld = subprocess.run(cmd_ld, capture_output=True, text=True, env=env)
            if res_ld.returncode != 0:
                raise RuntimeError(f"zig wasm-ld failed:\n{res_ld.stderr}\n{res_ld.stdout}")

            wasm_bytes = wasm_file.read_bytes()
    except Exception as exc:
        return parse_dsp_error(exc, "wasm_compile")

    compile_ms = round((time.perf_counter() - t0) * 1000.0, 1)
    mem_rep = None
    if faust_out.memory_report is not None:
        mr = faust_out.memory_report
        mem_rep = {
            "state_bytes": faust_out.state_bytes,
            "sdram_bytes": getattr(mr, "sdram_bytes", 0),
            "l2_bytes": getattr(mr, "l2_bytes", 0),
            "warnings": list(getattr(mr, "warnings", [])),
        }

    result = {
        "ok": True,
        "cached": False,
        "compile_ms": compile_ms,
        "wasm_base64": base64.b64encode(wasm_bytes).decode("ascii"),
        "wasm_size_bytes": len(wasm_bytes),
        "manifest": manifest,
        "params": enriched_params,
        "state_bytes": faust_out.state_bytes,
        "needs_sdram": needs_sdram,
        "mode_used": faust_out.mode_used,
        "kernel_c": faust_out.kernel_c,
        "memory_report": mem_rep,
        "warnings": [],
    }

    with _CACHE_LOCK:
        _WASM_CACHE[cache_key] = dict(result)
        if len(_WASM_CACHE) > _WASM_CACHE_MAX:
            _WASM_CACHE.popitem(last=False)

    return result


def _dbfs(x: float) -> float:
    return 20.0 * math.log10(max(abs(x), 1e-9))


def run_kernel_test_suite(
    dsp_code: str,
    *,
    manifest_override: dict[str, Any] | None = None,
    name: str = "custom_fx",
) -> dict[str, Any]:
    """
    Compile DSP -> C kernel -> native DLL via tests/c_harness.KernelHarness and run
    automated DSP verification checks:
      1. Silence stability (finite, noise floor, DC offset)
      2. Guitar-bus gain staging (RMS, gain delta, hot peaks, DAC clip %, bypass unity)
      3. Dry-vs-wet delta (non-silent and non-passthrough)
      4. Parameter sweep fuzzing & SH_STATE_GUARD integrity
    """
    t0 = time.perf_counter()

    try:
        faust_out, manifest = _compile_dsp_to_kernel_and_manifest(dsp_code, manifest_override, name)
    except Exception as exc:
        stage = "allowlist" if "Disallowed" in str(exc) or "Unsupported" in str(exc) else "faust_codegen"
        return parse_dsp_error(exc, stage)

    # Ensure Zig cache is set inside repo before compiling native DLL
    os.environ.setdefault("ZIG_GLOBAL_CACHE_DIR", str(ZIG_CACHE_DIR))
    os.environ.setdefault("ZIG_LOCAL_CACHE_DIR", str(ZIG_CACHE_DIR))
    ZIG_CACHE_DIR.mkdir(parents=True, exist_ok=True)

    if str(ROOT) not in sys.path:
        sys.path.insert(0, str(ROOT))

    try:
        from tests.c_harness import KernelHarness, SH_FRAMES, SH_STATE_GUARD
    except Exception as exc:
        return parse_dsp_error(exc, "harness_import")

    checks: list[dict[str, Any]] = []
    gain_staging: dict[str, Any] = {}

    try:
        with KernelHarness(faust_out.kernel_c, manifest) as h:
            # --- Check 1: Silence Stability ---
            sil_non_finite = 0
            sil_peak = 0.0
            sil_sum_l = 0.0
            sil_sum_r = 0.0
            sil_blocks = 120
            zeros = [0.0] * SH_FRAMES
            h.reset()
            h.set_bypass_fade(1.0)
            for _ in range(sil_blocks):
                ol, or_ = h.run_block(zeros, zeros)
                for vl, vr in zip(ol, or_):
                    if not (math.isfinite(vl) and math.isfinite(vr)):
                        sil_non_finite += 1
                    else:
                        sil_peak = max(sil_peak, abs(vl), abs(vr))
                        sil_sum_l += vl
                        sil_sum_r += vr
            sil_n = sil_blocks * SH_FRAMES
            sil_dc = max(abs(sil_sum_l / sil_n), abs(sil_sum_r / sil_n))
            sil_status = "fail" if sil_non_finite > 0 else ("warn" if sil_peak > 1e-2 or sil_dc > 5e-3 else "pass")
            checks.append(
                {
                    "id": "silence_stability",
                    "name": "Silence Stability",
                    "status": sil_status,
                    "detail": (
                        f"non_finite={sil_non_finite}, peak={sil_peak:.5f}, dc={sil_dc:.5f}"
                        if sil_status != "pass"
                        else f"Clean silence (peak={sil_peak:.6f}, dc={sil_dc:.6f})"
                    ),
                }
            )

            # --- Check 2: Guitar-Bus Gain Staging & Dry/Wet Delta ---
            h.reset()
            is_unlatch = any(
                (p.get("footswitch_toggle") or p.get("footswitchToggle")) and p.get("default", 0) == 1
                for p in manifest.get("params", [])
            )
            n_blocks = 1000  # ~0.36 s @ 44.1 kHz
            sr = 44100.0
            in_l: list[float] = []
            in_r: list[float] = []
            for i in range(n_blocks * SH_FRAMES):
                t = i / sr
                # ~0.24 RMS multi-tone guitar-like chord
                sl = 0.22 * math.sin(2.0 * math.pi * 220.0 * t) + 0.14 * math.sin(2.0 * math.pi * 329.63 * t) + 0.08 * math.sin(2.0 * math.pi * 554.37 * t)
                sr_s = 0.22 * math.sin(2.0 * math.pi * 220.0 * t + 0.25) + 0.14 * math.sin(2.0 * math.pi * 329.63 * t + 0.1) + 0.08 * math.sin(2.0 * math.pi * 659.25 * t)
                in_l.append(sl)
                in_r.append(sr_s)

            out_l: list[float] = []
            out_r: list[float] = []
            non_finite_audio = 0
            clamp_hits = 0
            dac_clips = 0
            split_blk = n_blocks // 3
            for b in range(n_blocks):
                h.set_bypass_fade(0.0 if (is_unlatch and b < split_blk) else 1.0)
                s0 = b * SH_FRAMES
                s1 = s0 + SH_FRAMES
                ol, or_ = h.run_block(in_l[s0:s1], in_r[s0:s1])
                for vl, vr in zip(ol, or_):
                    if not (math.isfinite(vl) and math.isfinite(vr)):
                        non_finite_audio += 1
                    else:
                        if abs(vl) > 8.0 or abs(vr) > 8.0:
                            clamp_hits += 1
                        if abs(vl) > 1.0 or abs(vr) > 1.0:
                            dac_clips += 1
                out_l.extend(ol)
                out_r.extend(or_)

            tail = min(8000, len(out_l))
            ol_t = out_l[-tail:]
            or_t = out_r[-tail:]
            il_t = in_l[-tail:]
            ir_t = in_r[-tail:]

            rms_in = math.sqrt(sum(x * x + y * y for x, y in zip(il_t, ir_t)) / (2.0 * tail))
            rms_out_l = math.sqrt(sum(x * x for x in ol_t) / tail)
            rms_out_r = math.sqrt(sum(y * y for y in or_t) / tail)
            rms_out = math.sqrt((rms_out_l * rms_out_l + rms_out_r * rms_out_r) / 2.0)
            diff_rms = math.sqrt(
                sum((ol - il) ** 2 + (or_ - ir) ** 2 for ol, or_, il, ir in zip(ol_t, or_t, il_t, ir_t))
                / (2.0 * tail)
            )
            peak_in = max(max(abs(x) for x in il_t), max(abs(y) for y in ir_t))
            peak_out = max(
                max((abs(x) for x in ol_t if math.isfinite(x)), default=0.0),
                max((abs(y) for y in or_t if math.isfinite(y)), default=0.0),
            )
            dc_out = max(abs(sum(ol_t) / tail), abs(sum(or_t) / tail))
            gain_db = _dbfs(rms_out) - _dbfs(rms_in)
            lr_bal_db = _dbfs(rms_out_l) - _dbfs(rms_out_r)
            dac_clip_pct = (dac_clips / float(n_blocks * SH_FRAMES)) * 100.0

            # Bypass unity check
            h.reset()
            h.set_bypass_fade(0.0)
            byp_out_l: list[float] = []
            byp_out_r: list[float] = []
            for b in range(64):
                s0 = b * SH_FRAMES
                s1 = s0 + SH_FRAMES
                ol, or_ = h.run_block(in_l[s0:s1], in_r[s0:s1])
                byp_out_l.extend(ol)
                byp_out_r.extend(or_)
            byp_rms = math.sqrt(sum(x * x + y * y for x, y in zip(byp_out_l[-512:], byp_out_r[-512:])) / 1024.0)
            byp_in_rms = math.sqrt(sum(x * x + y * y for x, y in zip(in_l[512:1024], in_r[512:1024])) / 1024.0)
            bypass_gain_db = _dbfs(byp_rms) - _dbfs(byp_in_rms)

            gain_staging = {
                "input_rms_dbfs": round(_dbfs(rms_in), 2),
                "output_rms_dbfs": round(_dbfs(rms_out), 2),
                "gain_db": round(gain_db, 2),
                "peak_in": round(peak_in, 4),
                "peak_out": round(peak_out, 4),
                "peak_out_dbfs": round(_dbfs(peak_out), 2),
                "dac_clip_pct": round(dac_clip_pct, 2),
                "clamp_hits": clamp_hits,
                "dc_offset": round(dc_out, 5),
                "lr_balance_db": round(lr_bal_db, 2),
                "bypass_gain_db": round(bypass_gain_db, 2),
            }

            if non_finite_audio > 0 or clamp_hits > 0:
                gs_status = "fail"
                gs_detail = f"non_finite={non_finite_audio}, clamp_hits(>8.0)={clamp_hits}, peak={peak_out:.3f}"
            elif dac_clip_pct > 5.0 or abs(gain_db) > 12.0 or abs(dc_out) > 0.05:
                gs_status = "warn"
                gs_detail = f"gain={gain_db:+.1f} dB, peak={peak_out:.2f}, clip={dac_clip_pct:.1f}%, dc={dc_out:.4f}"
            else:
                gs_status = "pass"
                gs_detail = f"gain={gain_db:+.1f} dB, peak={peak_out:.2f} ({_dbfs(peak_out):.1f} dBFS), bypass={bypass_gain_db:+.2f} dB"
            checks.append(
                {
                    "id": "gain_staging",
                    "name": "Gain Staging & Headroom",
                    "status": gs_status,
                    "detail": gs_detail,
                }
            )

            # --- Check 3: Dry vs Wet Delta ---
            if rms_out < 1e-4:
                dw_status = "fail"
                dw_detail = f"Output is silent (rms={rms_out:.6f}). Check routing or default parameter values."
            elif diff_rms < 1e-5:
                dw_status = "warn"
                dw_detail = f"Output matches dry input at default settings (diff_rms={diff_rms:.6f})."
            else:
                dw_status = "pass"
                dw_detail = f"Effect alters signal cleanly (rms_out={rms_out:.4f}, diff_rms={diff_rms:.4f})"
            checks.append(
                {
                    "id": "dry_wet_delta",
                    "name": "Signal Processing & Audibility",
                    "status": dw_status,
                    "detail": dw_detail,
                }
            )

            # --- Check 4: Parameter Sweep Fuzz & Guard Word Integrity ---
            h.reset()
            h.set_bypass_fade(1.0)
            fuzz_non_finite = 0
            fuzz_max_peak = 0.0
            param_list = list(h.param_slots.items())
            test_vals = [0.0, 0.25, 0.5, 0.75, 1.0, 0.0, 1.0]
            blk_idx = 0
            for _pname, slot in param_list:
                for v in test_vals:
                    h.coef[slot] = v
                    for _ in range(8):
                        s0 = (blk_idx % 200) * SH_FRAMES
                        ol, or_ = h.run_block(in_l[s0 : s0 + SH_FRAMES], in_r[s0 : s0 + SH_FRAMES])
                        blk_idx += 1
                        for vl, vr in zip(ol, or_):
                            if not (math.isfinite(vl) and math.isfinite(vr)):
                                fuzz_non_finite += 1
                            else:
                                fuzz_max_peak = max(fuzz_max_peak, abs(vl), abs(vr))
            # Also test all-zero and all-max corners
            for corner in (0.0, 1.0):
                for _pname, slot in param_list:
                    h.coef[slot] = corner
                for _ in range(16):
                    s0 = (blk_idx % 200) * SH_FRAMES
                    ol, or_ = h.run_block(in_l[s0 : s0 + SH_FRAMES], in_r[s0 : s0 + SH_FRAMES])
                    blk_idx += 1
                    for vl, vr in zip(ol, or_):
                        if not (math.isfinite(vl) and math.isfinite(vr)):
                            fuzz_non_finite += 1
                        else:
                            fuzz_max_peak = max(fuzz_max_peak, abs(vl), abs(vr))

            guard_ok = int(h.state_words[h.guard_word]) == SH_STATE_GUARD
            if not guard_ok:
                fuzz_status = "fail"
                fuzz_detail = f"SH_STATE_GUARD corrupted (expected 0x{SH_STATE_GUARD:08X}, got 0x{int(h.state_words[h.guard_word]):08X}) — state buffer overrun!"
            elif fuzz_non_finite > 0 or fuzz_max_peak > 8.0:
                fuzz_status = "fail"
                fuzz_detail = f"Parameter sweep unstable: non_finite={fuzz_non_finite}, max_peak={fuzz_max_peak:.3f}"
            else:
                fuzz_status = "pass"
                fuzz_detail = f"Tested {len(param_list)} param(s) across full range + corners (max_peak={fuzz_max_peak:.3f}, guard OK)"
            checks.append(
                {
                    "id": "param_fuzz",
                    "name": "Parameter Sweep & Memory Guard",
                    "status": fuzz_status,
                    "detail": fuzz_detail,
                }
            )
    except Exception as exc:
        return parse_dsp_error(exc, "native_test")

    has_fail = any(c["status"] == "fail" for c in checks)
    has_warn = any(c["status"] == "warn" for c in checks)
    summary = "FAIL" if has_fail else ("PASS (with warnings)" if has_warn else "PASS")
    duration_ms = round((time.perf_counter() - t0) * 1000.0, 1)

    return {
        "ok": True,
        "passed": not has_fail,
        "summary": summary,
        "checks": checks,
        "gain_staging": gain_staging,
        "state_bytes": faust_out.state_bytes,
        "duration_ms": duration_ms,
    }
