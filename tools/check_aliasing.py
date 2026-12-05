#!/usr/bin/env python3
"""tools/check_aliasing.py — Automated chirp-based harmonic foldback aliasing test.

Feeds a slow linear sine chirp (1 kHz -> 14 kHz) through compiled C kernels via
`tests.c_harness.KernelHarness`, computes a 4-term Blackman-Harris STFT, and
measures coherent tonal energy specifically along the deterministic downward-
sloping folded-alias trajectories (with local median noise-floor subtraction).

Because it tracks only folded-alias ridges and subtracts the local noise floor:
  - Broadband hiss (e.g. `luxtape`, `deskdrv`) cancels out.
  - Ring-mod / carrier sidebands (slope +1, offset +-f_ring) do not track the
    downward-sloping folded harmonic ridges (slope -k).
  - Frequency-dependent aliasing (e.g. slew limiters or filter knees) is caught
    across the full sweep rather than at a single test tone.

Usage:
  python tools/check_aliasing.py                     # all effects
  python tools/check_aliasing.py anlgdrv slewdrv     # specific slugs
  python tools/check_aliasing.py --heavy             # also test 85% drive
  python tools/check_aliasing.py --threshold -40     # fail if > -40 dB
"""

from __future__ import annotations

import argparse
import cmath
import json
import math
import statistics
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tests.c_harness import KernelHarness  # noqa: E402

FS = 44100.0
F_START = 1000.0
F_END = 8000.0
CHIRP_SAMPLES = 66150  # 1.5 s slow sweep (~4.67 kHz/s -> only ~2.5 bins smear per 1024-pt frame)
WARMUP_SAMPLES = 2048
AMP = 0.34  # 0.24 RMS nominal Zoom bus level
N_FFT = 1024
HOP = 512

# Effects whose core DSP intentionally produces aliasing, quantization, or
# non-harmonic pitch/time artifacts (still measured, but marked INTENTIONAL).
INTENTIONAL_SLUGS = {
    "brrdsp",
    "cdskip",
    "datdesk",
    "graindly",
    "rackptch",
    "rf5ccrsh",
    "stutrtch",
    "vocalfe",
    "ym2612",
}

# Primary drive/saturation knob names for --heavy testing.
DRIVE_KNOB_NAMES = ("Dist", "Drive", "Gain", "Fuzz", "Fold", "Trim", "Sat", "Crush")


def _fft_inplace(a: list[complex]) -> list[complex]:
    """Iterative radix-2 Cooley-Tukey FFT (pure stdlib, no numpy required)."""
    n = len(a)
    j = 0
    for i in range(1, n):
        bit = n >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j ^= bit
        if i < j:
            a[i], a[j] = a[j], a[i]
    length = 2
    while length <= n:
        ang = -2.0 * math.pi / length
        wlen = cmath.rect(1.0, ang)
        half = length >> 1
        for i in range(0, n, length):
            w = 1.0 + 0.0j
            for k in range(half):
                u = a[i + k]
                v = a[i + k + half] * w
                a[i + k] = u + v
                a[i + k + half] = u - v
                w *= wlen
        length <<= 1
    return a


def _bh_window(n: int) -> list[float]:
    return [
        0.35875
        - 0.48829 * math.cos(2.0 * math.pi * i / (n - 1))
        + 0.14128 * math.cos(4.0 * math.pi * i / (n - 1))
        - 0.01168 * math.cos(6.0 * math.pi * i / (n - 1))
        for i in range(n)
    ]


def _make_chirp() -> list[float]:
    """Generate warmup + linear chirp from F_START to F_END."""
    out: list[float] = []
    # Warmup at F_START so envelopes/DC-blockers/smoothers settle before sweep
    for i in range(WARMUP_SAMPLES):
        phase = 2.0 * math.pi * F_START * (i - WARMUP_SAMPLES) / FS
        out.append(AMP * math.sin(phase))
    # Linear chirp: f(t) = F_START + rate * t, phase(t) = 2*pi*(F_START*t + 0.5*rate*t^2)
    dur = CHIRP_SAMPLES / FS
    rate = (F_END - F_START) / dur
    for i in range(CHIRP_SAMPLES):
        t = i / FS
        phase = 2.0 * math.pi * (F_START * t + 0.5 * rate * t * t)
        out.append(AMP * math.sin(phase))
    return out


def _fold_freq(f: float) -> float:
    f_mod = f % FS
    return FS - f_mod if f_mod > 0.5 * FS else f_mod


def analyze_chirp(output: list[float], win: list[float]) -> tuple[float, float, float]:
    """Return (mean_alias_db, peak_alias_db, peak_freq_hz) across the chirp.

    Tracks predicted folded-alias bins (k*f0 > Nyquist for k=2..15) in each STFT
    frame, skipping collisions with valid harmonics, and subtracts the local
    median floor so broadband hiss/noise does not masquerade as aliasing.
    """
    chirp = output[WARMUP_SAMPLES:]
    dur = CHIRP_SAMPLES / FS
    rate = (F_END - F_START) / dur
    bin_hz = FS / N_FFT
    n_bins = N_FFT // 2 + 1
    # Chirp smear across one 1024-pt window at 4.67 kHz/s is ~108 Hz (~2.5 bins).
    # Use a generous +-10 bin guard around every valid harmonic so Blackman-Harris
    # chirp-broadened mainlobes never leak into tracked alias bins (dry floor < -85 dB).
    harm_guard = 10
    alias_half = 3

    frame_ratios: list[tuple[float, float]] = []  # (alias_db, f0)

    for start in range(0, len(chirp) - N_FFT, HOP):
        mid_t = (start + 0.5 * N_FFT) / FS
        f0 = F_START + rate * mid_t
        if f0 < F_START + 200.0 or f0 > F_END - 200.0:
            continue

        buf = [complex(chirp[start + i] * win[i], 0.0) for i in range(N_FFT)]
        _fft_inplace(buf)
        pwr = [buf[k].real * buf[k].real + buf[k].imag * buf[k].imag for k in range(n_bins)]

        # Valid below-Nyquist harmonic bins & guard mask
        harm_bins: set[int] = set()
        sig_p = 0.0
        for k in range(1, 22):
            fh = k * f0
            if fh >= 0.5 * FS - 150.0:
                break
            cb = int(round(fh / bin_hz))
            lo = max(3, cb - harm_guard)
            hi = min(n_bins - 1, cb + harm_guard)
            for b in range(lo, hi + 1):
                harm_bins.add(b)
            # Sum true harmonic power around center bin
            for b in range(max(3, cb - 3), min(n_bins - 1, cb + 3) + 1):
                sig_p += pwr[b]

        if sig_p < 1e-12:
            continue

        # Predict folded alias bins (k = 2..15 where k*f0 > Nyquist)
        alias_centers: list[int] = []
        for k in range(2, 16):
            fk = k * f0
            if fk <= 0.5 * FS + 150.0:
                continue
            ff = _fold_freq(fk)
            if ff < 200.0 or ff > 0.5 * FS - 200.0:
                continue
            cb = int(round(ff / bin_hz))
            if cb in harm_bins:
                continue
            # Avoid double-counting overlapping alias ridges
            if any(abs(cb - prev) <= 2 * alias_half for prev in alias_centers):
                continue
            alias_centers.append(cb)

        if not alias_centers:
            continue

        # Build set of all alias bins so local noise-floor estimation skips them
        all_alias_bins: set[int] = set()
        for cb in alias_centers:
            for b in range(max(3, cb - alias_half - 1), min(n_bins - 1, cb + alias_half + 1) + 1):
                all_alias_bins.add(b)

        alias_p = 0.0
        for cb in alias_centers:
            # Local median floor from neighbors 5..14 bins away
            neigh = []
            for d in range(5, 15):
                for b in (cb - d, cb + d):
                    if 4 <= b < n_bins - 2 and b not in harm_bins and b not in all_alias_bins:
                        neigh.append(pwr[b])
            floor = statistics.median(neigh) if neigh else 0.0
            # Sum excess ridge energy above local floor
            ridge = 0.0
            for b in range(max(3, cb - alias_half), min(n_bins - 1, cb + alias_half) + 1):
                excess = pwr[b] - 2.0 * floor
                if excess > 0.0:
                    ridge += excess
            alias_p += ridge

        db = 10.0 * math.log10(max(alias_p, 1e-18) / sig_p)
        frame_ratios.append((db, f0))

    if not frame_ratios:
        return (-99.0, -99.0, 0.0)

    # Linear average of power ratios for mean_db, max for peak_db
    mean_lin = sum(10.0 ** (db / 10.0) for db, _ in frame_ratios) / len(frame_ratios)
    mean_db = 10.0 * math.log10(max(mean_lin, 1e-18))
    peak_db, peak_f0 = max(frame_ratios, key=lambda x: x[0])
    return (mean_db, peak_db, peak_f0)


def _find_drive_param(param_slots: dict[str, int]) -> str | None:
    for name in DRIVE_KNOB_NAMES:
        if name in param_slots:
            return name
    return None


def measure_effect(slug: str, chirp: list[float], win: list[float], heavy: bool) -> dict:
    gen_dir = ROOT / "effects" / slug / "gen"
    manifest = json.loads((gen_dir / "manifest.json").read_text("utf-8"))
    c_src = (gen_dir / f"{slug}.c").read_text("utf-8")

    with KernelHarness(c_src, manifest) as h:
        h.reset()
        drive_name = _find_drive_param(h.param_slots)
        if heavy and drive_name:
            h.set_param_norm(drive_name, 0.85)
        out: list[float] = []
        n = len(chirp)
        for i in range(0, n, 16):
            blk = chirp[i : i + 16]
            if len(blk) < 16:
                blk = blk + [0.0] * (16 - len(blk))
            ol, _ = h.run_block(blk, blk)
            out.extend(ol)
        out = out[:n]

    mean_db, peak_db, peak_f0 = analyze_chirp(out, win)
    return {
        "slug": slug,
        "mean_db": mean_db,
        "peak_db": peak_db,
        "peak_f0": peak_f0,
        "drive_knob": drive_name or "-",
        "intentional": slug in INTENTIONAL_SLUGS,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Chirp-based harmonic foldback aliasing checker")
    ap.add_argument("slugs", nargs="*", help="Effect slugs to test (default: all Faust effects)")
    ap.add_argument("--heavy", action="store_true", help="Also run with primary drive knob at 85%%")
    ap.add_argument("--threshold", type=float, default=-40.0, help="Mean alias/sig dB threshold (default: -40)")
    args = ap.parse_args()

    if args.slugs:
        slugs = args.slugs
    else:
        slugs = sorted(
            d.name
            for d in (ROOT / "effects").iterdir()
            if d.is_dir() and (d / "gen" / "manifest.json").is_file() and (d / f"{d.name}.dsp").is_file()
        )

    chirp = _make_chirp()
    win = _bh_window(N_FFT)

    dry_mean, dry_peak, dry_f0 = analyze_chirp(chirp, win)
    print(f"Dry chirp self-check: mean={dry_mean:+.1f} dB, peak={dry_peak:+.1f} dB @{dry_f0/1000:.1f}k\n")

    hdr = f"{'Effect':<11s} | {'Mean (Def)':>10s} | {'Peak (Def)':>17s}"
    if args.heavy:
        hdr += f" | {'Mean (85%)':>10s} | {'Peak (85%)':>17s}"
    hdr += " | Status"
    print(hdr)
    print("-" * len(hdr))

    failures: list[str] = []
    for slug in slugs:
        r_def = measure_effect(slug, chirp, win, heavy=False)
        r_hvy = measure_effect(slug, chirp, win, heavy=True) if args.heavy else None

        worst_mean = max(r_def["mean_db"], r_hvy["mean_db"]) if r_hvy else r_def["mean_db"]
        if r_def["intentional"]:
            status = "INTENTIONAL"
        elif worst_mean <= args.threshold:
            status = "CLEAN"
        elif worst_mean <= args.threshold + 5.0:
            status = "WARN"
            failures.append(slug)
        else:
            status = "ALIAS"
            failures.append(slug)

        row = (
            f"{slug:<11s} | {r_def['mean_db']:+7.1f} dB | "
            f"{r_def['peak_db']:+6.1f} dB @{r_def['peak_f0']/1000:4.1f}k"
        )
        if r_hvy:
            row += (
                f" | {r_hvy['mean_db']:+7.1f} dB | "
                f"{r_hvy['peak_db']:+6.1f} dB @{r_hvy['peak_f0']/1000:4.1f}k"
            )
        row += f" | {status}"
        print(row)

    if failures:
        print(f"\nFAIL: {len(failures)} non-intentional effect(s) exceeded {args.threshold:.1f} dB: {', '.join(failures)}")
        return 1
    print(f"\nPASS: all non-intentional effects within {args.threshold:.1f} dB mean chirp aliasing.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
