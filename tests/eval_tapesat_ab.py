"""Repeatable A/B evaluation & C674x disassembly profiler for the 3 TapeSat tiers.

Runs all three compiled C674x C kernels (`tapesat_hi`, `tapesat_mid`, `tapesat_lo`)
through `tests/c_harness.py` (exact same freestanding C code as the MS-70CDR+ pedal)
and measures:
  1. Memory footprint (on-chip `instance[2]` state bytes, SDRAM `instance[3]` bytes)
     and C674x instruction mix from `.audio.dis` (MPYSP, ADDSP/SUBSP, RCPSP, LDW/STW).
  2. Test A — Aliasing & THD: 5.5 kHz sine at Drive=85, Bias=50, Tone=80, Bump=0,
     Flutter=0, Level=80 (measures harmonic THD vs aliased inharmonic noise floor dBc).
  3. Test B — Drum Transient (Slew & Dynamic Self-Erasure): sharp impulsive transient
     with HF burst (2.5–10 kHz), measuring peak slew compression and attack-vs-tail HF
     self-erasure attenuation (dB).
  4. Test C — Dense Two-Tone / Chord Intermodulation (IMD): 110 Hz bass + 3500 Hz
     high tone (and 4-note dense chord), measuring IMD sidebands (3500 +/- 110/220 Hz)
     relative to the 3500 Hz carrier (dBc).
"""

from __future__ import annotations

import ctypes
import math
import os
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from tests.c_harness import KernelHarness
from zoom_faust_fx import benchmark, faust_bridge, find_stomphacks_dir

SR = 44100.0
TIERS = [
    ("Lux Tape", REPO_ROOT / "effects" / "luxtape" / "luxtape.dsp"),
]


def _set_knobs(
    h: KernelHarness,
    drive: float,
    bias: float,
    tone: float,
    bump: float,
    flutter: float,
    level_vol: float = 1.0,
    fmt_idx: int = 1,
    hiss: float = 0.0,
    mix: float = 1.0,
) -> None:
    """Set Format on slot 5 (0..5 -> 0..1, default 1=REEL) and the 8 tape knobs on slots 6..13."""
    h.coef[5] = float(fmt_idx) / 5.0
    h.coef[6] = drive
    h.coef[7] = bias
    h.coef[8] = tone
    h.coef[9] = bump
    h.coef[10] = flutter
    h.coef[11] = hiss
    h.coef[12] = mix
    h.coef[13] = level_vol


def _run_mono_as_stereo(h: KernelHarness, sig: list[float], warmup: int = 2048) -> list[float]:
    """Process a mono test signal through L=R and return the L channel output."""
    n = len(sig)
    total = warmup + n
    padded = [0.0] * warmup + list(sig)
    out = []
    # Process in 16-sample Zoom blocks
    for i in range(0, total, 16):
        chunk = padded[i : i + 16]
        if len(chunk) < 16:
            chunk = chunk + [0.0] * (16 - len(chunk))
        y_l, _ = h.run_block(chunk, chunk)
        out.extend(y_l)
    return out[warmup : warmup + n]


def _goertzel_mag(x: list[float], freq: float, sr: float = SR) -> float:
    """Hann-windowed DFT magnitude at an exact frequency `freq` (Hz)."""
    n = len(x)
    w = 2.0 * math.pi * freq / sr
    cr = math.cos(w)
    sr_ = math.sin(w)
    re_sum = 0.0
    im_sum = 0.0
    # Use Hann window to avoid spectral leakage
    c_acc = 1.0
    s_acc = 0.0
    for i, v in enumerate(x):
        win = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (n - 1)))
        wv = v * win
        re_sum += wv * c_acc
        im_sum -= wv * s_acc
        c_new = c_acc * cr - s_acc * sr_
        s_new = s_acc * cr + c_acc * sr_
        c_acc, s_acc = c_new, s_new
    return (2.0 / (0.5 * n)) * math.hypot(re_sum, im_sum)


def _db(val: float, ref: float = 1.0) -> float:
    return 20.0 * math.log10(max(val, 1e-12) / max(ref, 1e-12))


def test_aliasing_and_thd(h: KernelHarness) -> dict:
    """Test A: High-frequency 5500 Hz sine at Drive=0.85, Bias=0.50, Tone=0.80, Bump=0, Flutter=0."""
    _set_knobs(h, drive=0.85, bias=0.50, tone=0.80, bump=0.0, flutter=0.0, level_vol=1.0)
    f0 = 5500.0
    n = 4096
    amp = 0.45
    sig = [amp * math.sin(2.0 * math.pi * f0 * i / SR) for i in range(n)]
    y = _run_mono_as_stereo(h, sig, warmup=4096)

    # Fundamental & in-band harmonics (2*f0 = 11000, 3*f0 = 16500, 4*f0 = 22000)
    h1 = _goertzel_mag(y, f0)
    h2 = _goertzel_mag(y, 2 * f0)
    h3 = _goertzel_mag(y, 3 * f0)
    # Aliased harmonics of 5500 Hz at 44100 Hz:
    # 5*f0 = 27500 -> aliases to 44100 - 27500 = 16600 Hz
    # 6*f0 = 33000 -> aliases to 44100 - 33000 = 11100 Hz
    # 7*f0 = 38500 -> aliases to 44100 - 38500 = 5600 Hz
    # 9*f0 = 49500 -> aliases to 49500 - 44100 = 5400 Hz
    a5 = _goertzel_mag(y, 16600.0)
    a6 = _goertzel_mag(y, 11100.0)
    a7 = _goertzel_mag(y, 5600.0)
    a9 = _goertzel_mag(y, 5400.0)

    thd_pct = 100.0 * math.hypot(h2, h3) / max(h1, 1e-9)
    alias_rms = math.sqrt(a5 * a5 + a6 * a6 + a7 * a7 + a9 * a9)
    alias_dbc = _db(alias_rms, h1)
    even_odd_db = _db(h2, h3)
    return {
        "thd_pct": round(thd_pct, 2),
        "h2_dbc": round(_db(h2, h1), 1),
        "h3_dbc": round(_db(h3, h1), 1),
        "even_vs_odd_db": round(even_odd_db, 1),
        "alias_dbc": round(alias_dbc, 1),
    }


def test_drum_transient(h: KernelHarness) -> dict:
    """Test B: Snare-like transient (sharp 0.5 ms attack + 6 kHz HF snap + 180 Hz body)."""
    _set_knobs(h, drive=0.75, bias=0.45, tone=0.45, bump=0.40, flutter=0.0, level_vol=1.0)
    n = 4096
    sig = []
    for i in range(n):
        t = i / SR
        env_body = math.exp(-t / 0.035)
        env_snap = math.exp(-t / 0.008)
        v = 0.45 * env_body * math.sin(2.0 * math.pi * 180.0 * t) + 0.40 * env_snap * math.sin(2.0 * math.pi * 6000.0 * t)
        sig.append(v)

    y = _run_mono_as_stereo(h, sig, warmup=2048)
    in_max_slew = max(abs(sig[i] - sig[i - 1]) for i in range(1, n))
    out_max_slew = max(abs(y[i] - y[i - 1]) for i in range(1, n))
    slew_ratio_db = _db(out_max_slew, in_max_slew)

    # Compare 6 kHz energy during high-level attack (samples 0..256) vs quieter decay (512..1024)
    in_hf_atk = _goertzel_mag(sig[0:256], 6000.0)
    out_hf_atk = _goertzel_mag(y[0:256], 6000.0)
    in_hf_tail = _goertzel_mag(sig[512:1024], 6000.0)
    out_hf_tail = _goertzel_mag(y[512:1024], 6000.0)

    atk_hf_loss_db = _db(out_hf_atk, in_hf_atk)
    tail_hf_loss_db = _db(out_hf_tail, in_hf_tail)
    dyn_erasure_db = atk_hf_loss_db - tail_hf_loss_db  # Negative = extra HF loss on loud attack
    return {
        "slew_atten_db": round(slew_ratio_db, 2),
        "atk_6k_db": round(atk_hf_loss_db, 2),
        "tail_6k_db": round(tail_hf_loss_db, 2),
        "dyn_self_erase_db": round(dyn_erasure_db, 2),
    }


def test_intermodulation(h: KernelHarness) -> dict:
    """Test C: Two-tone IMD (110 Hz bass @ 0.40 + 3500 Hz high @ 0.15) at Drive=0.75."""
    _set_knobs(h, drive=0.75, bias=0.45, tone=0.60, bump=0.40, flutter=0.0, level_vol=1.0)
    n = 8192
    f_lo, f_hi = 110.0, 3500.0
    sig = [
        0.40 * math.sin(2.0 * math.pi * f_lo * i / SR)
        + 0.15 * math.sin(2.0 * math.pi * f_hi * i / SR)
        for i in range(n)
    ]
    y = _run_mono_as_stereo(h, sig, warmup=4096)

    c_hi = _goertzel_mag(y, f_hi)
    sb_m1 = _goertzel_mag(y, f_hi - f_lo)
    sb_p1 = _goertzel_mag(y, f_hi + f_lo)
    sb_m2 = _goertzel_mag(y, f_hi - 2 * f_lo)
    sb_p2 = _goertzel_mag(y, f_hi + 2 * f_lo)

    imd_rms = math.sqrt(sb_m1**2 + sb_p1**2 + sb_m2**2 + sb_p2**2)
    return {
        "imd_dbc": round(_db(imd_rms, c_hi), 1),
        "imd2_dbc": round(_db(math.hypot(sb_m1, sb_p1), c_hi), 1),
        "imd3_dbc": round(_db(math.hypot(sb_m2, sb_p2), c_hi), 1),
    }


def profile_disassembly(dis_path: Path) -> dict:
    """Count dominant C674x instructions inside the audio kernel disassembly."""
    lines = dis_path.read_text(encoding="utf-8", errors="replace").splitlines()
    counts: Counter[str] = Counter()
    for raw in lines:
        s = re.sub(r"^\|\|\^?\s*", "", raw.strip())
        s = re.sub(r"^\[!?[AB]\d+\]\s*", "", s)
        m = re.match(r"^([A-Z0-9]+)\.[A-Z0-9]+", s)
        if not m:
            continue
        op = m.group(1)
        if op in ("MPYSP", "MPYDP", "MPY", "MPY32"):
            counts["FP_MUL"] += 1
        elif op in ("ADDSP", "SUBSP", "ADDDP", "SUBDP"):
            counts["FP_ADD_SUB"] += 1
        elif op in ("RCPSP", "RSQRSP"):
            counts["FP_RCP_DIV"] += 1
        elif op in ("LDW", "LDDW", "LDNDW", "STW", "STDW", "STNDW"):
            if "B15" in s:
                counts["STACK_SPILL"] += 1
            else:
                counts["MEM_LD_ST"] += 1
        elif op in ("CMPLTSP", "CMPGTSP", "CMPEQSP", "SPTRUNC", "INTSP", "ABSSP"):
            counts["FP_CMP_CVT"] += 1
    return dict(counts)


def main() -> None:
    sh_dir = find_stomphacks_dir()
    print(f"Using stomphacks_dir: {sh_dir}\n")
    for label, dsp_path in TIERS:
        out = faust_bridge.compile_dsp_to_kernel(dsp_path)
        sdram_floats = sum(
            int(m.group(1))
            for m in re.finditer(r"for \(int _k = 0; _k < (\d+); _k\+\+\)", out.kernel_c)
        )
        sdram_bytes = sdram_floats * 4

        with tempfile.TemporaryDirectory() as tmp:
            tp = Path(tmp)
            cp = tp / f"{dsp_path.stem}.c"
            cp.write_text(out.kernel_c, encoding="utf-8")
            dis_path = benchmark.compile_c_to_dis(cp, out.manifest, sh_dir, tp)
            bm = benchmark.analyze_dis_file(dis_path, eff_name=out.meta.name)
            inst_mix = profile_disassembly(dis_path)

        with KernelHarness(out.kernel_c, out.manifest) as h:
            res_a = test_aliasing_and_thd(h)
        with KernelHarness(out.kernel_c, out.manifest) as h:
            res_b = test_drum_transient(h)
        with KernelHarness(out.kernel_c, out.manifest) as h:
            res_c = test_intermodulation(h)

        print(f"=== {label}: {dsp_path.name} ===")
        print(f"  CPU: {bm.dspload_pct:.1f}% ({bm.total_estimated_cycles} cyc/blk, raw={bm.dspload_estimate}, {bm.loop_type}, iter={bm.iter_cyc} cyc)")
        print(f"  Memory: on-chip state={out.state_bytes} B / 188 B, SDRAM delay={sdram_bytes} B ({sdram_floats} floats), spills/iter={bm.loop_spills_per_iter}")
        print(f"  C674x Ops: {inst_mix}")
        print(f"  Test A (5.5 kHz Aliasing/THD): {res_a}")
        print(f"  Test B (Drum Transient/Slew):  {res_b}")
        print(f"  Test C (110+3500 Hz IMD):      {res_c}")
        print()


if __name__ == "__main__":
    main()
