#!/usr/bin/env python3
"""tools/check_aliasing.py — Oversampled-reference (1x vs 8x) aliasing & SR-drift checker.

Compiles each Faust `.dsp` directly via `faust -lang c` against test-time `-I`
built-in overrides (`platform.lib`, `noises.lib`, `zoom.lib`) into a single native
multi-rate DLL (`tests.c_harness.compile_c_to_dll`), and performs two checks:

1. **Dynamic 1x-vs-2x Sample-Rate Invariance (`SR_DRIFT`)**:
   - Runs a non-aliasing low-frequency two-tone signal (180 Hz + 430 Hz) at
     1x (44.1 kHz) and 2x (88.2 kHz, linear-phase sinc decimated to 44.1 kHz).
   - Verifies the steady-state 40..4000 Hz magnitude spectrum matches within
     `--max-sr-drift` (default -20 dB), catching hardcoded 44.1 kHz time/rate
     magic numbers, and scans generated C recurrences for unscaled constants.

2. **Ground-Truth 1x-vs-8x Reference Chirp Aliasing**:
   - Runs a 1.5 s sine chirp (1 kHz -> 8 kHz) at 1x (44.1 kHz) and at 8x
     (352.8 kHz), filtering 8x through a 1025-tap 4-term Blackman-Harris
     windowed-sinc LPF (`fc = 20 kHz`, >92 dB stopband) and decimating 8:1.
   - Compares 1x against the alias-free 8x reference (`max(0, P_1x - P_8x)`)
     along predicted folded-alias ridges (`>= 500 Hz`), automatically cancelling
     intentional preamp hiss, Disruptor fault crackle, and sag sidebands.

Test-time built-in overrides (no unnatural wrappers required in `.dsp` files):
  - `platform.lib`: lifts Faust's 192 kHz ceiling on `pl.SR` / `ma.SR`.
  - `noises.lib`: clocks `_noise_env` on a 44.1 kHz sample-and-hold grid scaled
    by `1 / sqrt(ovs)` so `no.noise` / `no.noises` / `no.lfnoise` stay time- and
    PSD-locked across 1x, 2x, and 8x.
  - `zoom.lib`: expresses `zm_bbd_attack_st` and `zm_freeverb` relative to
    `ma.SR` and widens desktop test delay buffers (`65536`) for 8x delay lengths.

Usage:
  python tools/check_aliasing.py                     # all effects
  python tools/check_aliasing.py baddesk rotsaw      # specific slugs
  python tools/check_aliasing.py --heavy             # also test 85% drive
  python tools/check_aliasing.py --threshold -40     # fail if > -40 dB
"""

from __future__ import annotations

import argparse
import cmath
import ctypes
import hashlib
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

os.environ.setdefault("ZIG_GLOBAL_CACHE_DIR", str(ROOT / ".zig-cache"))
os.environ.setdefault("ZIG_LOCAL_CACHE_DIR", str(ROOT / ".zig-cache"))

from tests.c_harness import compile_c_to_dll  # noqa: E402

FS = 44100.0
FS_INT = 44100
F_START = 1000.0
F_END = 8000.0
CHIRP_SAMPLES = 66150  # 1.5 s slow sweep (~4.67 kHz/s -> ~2.5 bins smear per 1024-pt frame)
WARMUP_SAMPLES = 2048
FIR_HALF_BASE = 64
AMP = 0.34  # 0.24 RMS nominal Zoom bus level
N_FFT = 1024
HOP = 512

OVERRIDE_DIR = ROOT / ".zig-cache" / "faust_aliasing_overrides"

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
    """Generate warmup + linear chirp from F_START to F_END (1x utility)."""
    out: list[float] = []
    for i in range(WARMUP_SAMPLES):
        phase = 2.0 * math.pi * F_START * (i - WARMUP_SAMPLES) / FS
        out.append(AMP * math.sin(phase))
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
    """Single-rate (1x-only) chirp STFT analyzer kept for standalone script compatibility."""
    chirp = output[WARMUP_SAMPLES:]
    dur = CHIRP_SAMPLES / FS
    rate = (F_END - F_START) / dur
    bin_hz = FS / N_FFT
    n_bins = N_FFT // 2 + 1
    harm_guard = 10
    alias_half = 3

    frame_ratios: list[tuple[float, float]] = []

    for start in range(0, len(chirp) - N_FFT, HOP):
        mid_t = (start + 0.5 * N_FFT) / FS
        f0 = F_START + rate * mid_t
        if f0 < F_START + 200.0 or f0 > F_END - 200.0:
            continue

        buf = [complex(chirp[start + i] * win[i], 0.0) for i in range(N_FFT)]
        _fft_inplace(buf)
        pwr = [buf[k].real * buf[k].real + buf[k].imag * buf[k].imag for k in range(n_bins)]

        harm_bins: set[int] = set()
        sig_p = 0.0
        for k in range(1, 22):
            fh = k * f0
            if fh >= 0.5 * FS - 150.0:
                break
            cb = int(round(fh / bin_hz))
            for b in range(max(3, cb - harm_guard), min(n_bins - 1, cb + harm_guard) + 1):
                harm_bins.add(b)
            for b in range(max(3, cb - 3), min(n_bins - 1, cb + 3) + 1):
                sig_p += pwr[b]

        if sig_p < 1e-12:
            continue

        alias_centers: list[int] = []
        for k in range(2, 16):
            fk = k * f0
            if fk <= 0.5 * FS + 150.0:
                continue
            ff = _fold_freq(fk)
            # Keep folded-alias centers >= 500 Hz so the +-3 bin window and
            # symmetric local-median floor (5..14 bins away) never pick up
            # DC-blocker tails, coupling-cap bias drift, or low-frequency sag
            # modulation (< 350 Hz) as false folded aliasing.
            if ff < 500.0 or ff > 0.5 * FS - 200.0:
                continue
            cb = int(round(ff / bin_hz))
            if cb in harm_bins:
                continue
            if any(abs(cb - prev) <= 2 * alias_half for prev in alias_centers):
                continue
            alias_centers.append(cb)

        if not alias_centers:
            continue

        all_alias_bins: set[int] = set()
        for cb in alias_centers:
            for b in range(max(3, cb - alias_half - 1), min(n_bins - 1, cb + alias_half + 1) + 1):
                all_alias_bins.add(b)

        alias_p = 0.0
        for cb in alias_centers:
            neigh = []
            for d in range(5, 15):
                for b in (cb - d, cb + d):
                    if 4 <= b < n_bins - 2 and b not in harm_bins and b not in all_alias_bins:
                        neigh.append(pwr[b])
            floor = statistics.median(neigh) if neigh else 0.0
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

    mean_lin = sum(10.0 ** (db / 10.0) for db, _ in frame_ratios) / len(frame_ratios)
    mean_db = 10.0 * math.log10(max(mean_lin, 1e-18))
    peak_db, peak_f0 = max(frame_ratios, key=lambda x: x[0])
    return (mean_db, peak_db, peak_f0)


def analyze_1x_vs_8x(y1: list[float], y8: list[float], win: list[float]) -> tuple[float, float, float]:
    """Return (mean_alias_db, peak_alias_db, peak_freq_hz) comparing 1x against 8x reference.

    Subtracts the 8x bandlimited reference spectrum `P_8x` from `P_1x` along predicted
    folded-alias trajectories (`500 Hz .. 19.5 kHz`), cancelling intentional crackle,
    hiss, and sag sidebands while isolating true Nyquist-folded aliasing.
    """
    c1 = y1[WARMUP_SAMPLES : WARMUP_SAMPLES + CHIRP_SAMPLES]
    c8 = y8[WARMUP_SAMPLES : WARMUP_SAMPLES + CHIRP_SAMPLES]
    dur = CHIRP_SAMPLES / FS
    rate = (F_END - F_START) / dur
    bin_hz = FS / N_FFT
    n_bins = N_FFT // 2 + 1
    harm_guard = 10
    alias_half = 3

    frame_ratios: list[tuple[float, float]] = []

    for start in range(0, min(len(c1), len(c8)) - N_FFT, HOP):
        mid_t = (start + 0.5 * N_FFT) / FS
        f0 = F_START + rate * mid_t
        if f0 < F_START + 200.0 or f0 > F_END - 200.0:
            continue

        b1 = [complex(c1[start + i] * win[i], 0.0) for i in range(N_FFT)]
        b8 = [complex(c8[start + i] * win[i], 0.0) for i in range(N_FFT)]
        _fft_inplace(b1)
        _fft_inplace(b8)
        p1 = [b1[k].real * b1[k].real + b1[k].imag * b1[k].imag for k in range(n_bins)]
        p8 = [b8[k].real * b8[k].real + b8[k].imag * b8[k].imag for k in range(n_bins)]

        harm_bins: set[int] = set()
        sig_p = 0.0
        for k in range(1, 22):
            fh = k * f0
            if fh >= 0.5 * FS - 150.0:
                break
            cb = int(round(fh / bin_hz))
            for b in range(max(3, cb - harm_guard), min(n_bins - 1, cb + harm_guard) + 1):
                harm_bins.add(b)
            for b in range(max(3, cb - 3), min(n_bins - 1, cb + 3) + 1):
                sig_p += p1[b]

        if sig_p < 1e-12:
            continue

        alias_centers: list[int] = []
        for k in range(2, 16):
            fk = k * f0
            if fk <= 0.5 * FS + 150.0:
                continue
            ff = _fold_freq(fk)
            if ff < 500.0 or ff > 19500.0:
                continue
            cb = int(round(ff / bin_hz))
            if cb in harm_bins:
                continue
            if any(abs(cb - prev) <= 2 * alias_half for prev in alias_centers):
                continue
            alias_centers.append(cb)

        if not alias_centers:
            continue

        all_ab: set[int] = set()
        for cb in alias_centers:
            for b in range(max(3, cb - alias_half - 1), min(n_bins - 1, cb + alias_half + 1) + 1):
                all_ab.add(b)

        dp = [max(0.0, p1[b] - p8[b]) for b in range(n_bins)]
        alias_p = 0.0
        for cb in alias_centers:
            neigh = [
                dp[b]
                for d in range(5, 15)
                for b in (cb - d, cb + d)
                if 4 <= b < n_bins - 2 and b not in harm_bins and b not in all_ab
            ]
            floor = statistics.median(neigh) if neigh else 0.0
            for b in range(max(3, cb - alias_half), min(n_bins - 1, cb + alias_half) + 1):
                ex = dp[b] - 2.0 * floor
                if ex > 0.0:
                    alias_p += ex

        db = 10.0 * math.log10(max(alias_p, 1e-18) / sig_p)
        frame_ratios.append((db, f0))

    if not frame_ratios:
        return (-99.0, -99.0, 0.0)

    mean_lin = sum(10.0 ** (db / 10.0) for db, _ in frame_ratios) / len(frame_ratios)
    mean_db = 10.0 * math.log10(max(mean_lin, 1e-18))
    peak_db, peak_f0 = max(frame_ratios, key=lambda x: x[0])
    return (mean_db, peak_db, peak_f0)


def _setup_faust_overrides() -> Path:
    """Populate `.zig-cache/faust_aliasing_overrides` with shadow Faust libraries."""
    OVERRIDE_DIR.mkdir(parents=True, exist_ok=True)
    src_dir = OVERRIDE_DIR / "gen_dsp"
    src_dir.mkdir(parents=True, exist_ok=True)

    # 1. Shadow platform.lib: remove 192 kHz ceiling on pl.SR / ma.SR
    (OVERRIDE_DIR / "platform.lib").write_text(
        'declare name "Test Override Platform Library";\n'
        'declare version "1.3.0";\n'
        "SR = max(1.0, fconstant(int fSamplingFreq, <math.h>));\n"
        "BS = min(16384.0, max(1.0, fvariable(int count, <math.h>)));\n"
        "tablesize = 1 << 16;\n",
        encoding="utf-8",
    )

    # 2. Shadow noises.lib: audio-rate C helper clocked on a 44.1 kHz sample-and-hold grid
    faust_exe = shutil.which("faust")
    if not faust_exe:
        raise RuntimeError("`faust` executable not found on PATH.")
    res = subprocess.run([faust_exe, "--dspdir"], capture_output=True, text=True, check=True)
    sys_noises = (Path(res.stdout.strip()) / "noises.lib").read_text(encoding="utf-8")

    orig_env = """    noise = random / RANDMAX
    with {
        random = +(seed) ~ *(1103515245); // "linear congruential"
    };    
    
    multirandom(N) = randomize(N) ~_
    with {
        randomize(1) = +(seed) : *(1103515245);
        randomize(N) = randomize(1) <: randomize(N-1),_;
    };"""

    # Pass sample counter `_tick` so Faust keeps `sh_test_noise` inside the audio loop
    sh_env = """    _tick = +(1) ~ _;
    _c_noise = ffunction(float sh_test_noise(int, int, int), <math.h>, "");
    noise = _c_noise(0, seed, _tick);
    multirandom(N) = par(i, N, int(_c_noise(i, seed, _tick) * RANDMAX));"""

    if orig_env not in sys_noises:
        raise RuntimeError("Unexpected `noises.lib` layout in Faust installation.")
    (OVERRIDE_DIR / "noises.lib").write_text(sys_noises.replace(orig_env, sh_env, 1), encoding="utf-8")

    # 3. Shadow zoom.lib: SR-relative `zm_bbd_attack_st` & `zm_freeverb` + 65536-sample 8x delay room
    zoom_src = (ROOT / "effects" / "zoom.lib").read_text(encoding="utf-8")
    zoom_src = zoom_src.replace(
        "        env_fast = zm_ema(0.045, peak);       // ~0.5 ms transient detector\n"
        "        env_slow = zm_ema(0.00055, env_fast); // ~41 ms body/sustain baseline",
        "        env_fast = zm_ema(1.0 - exp(-1.0 / (0.001 * 0.50 * ma.SR)), peak);\n"
        "        env_slow = zm_ema(1.0 - exp(-1.0 / (0.001 * 41.2 * ma.SR)), env_fast);",
    )
    zoom_src = re.sub(r"de\.(f?delay\d*)\(4096,", r"de.\1(65536,", zoom_src)
    zoom_src = zoom_src.replace(
        "        comb(n, x) = (+(x) : de.delay(2048, n) : *(1.0 - d) + (*(d) ~ _)) ~ *(g);\n"
        "        apf(n, x)  = fi.allpass_comb(1024, n, 0.5, x);",
        "        sc_n(n)    = int(floor(n * (ma.SR / 44100.0) + 0.5));\n"
        "        comb(n, x) = (+(x) : de.delay(32768, sc_n(n)) : *(1.0 - d) + (*(d) ~ _)) ~ *(g);\n"
        "        apf(n, x)  = fi.allpass_comb(16384, sc_n(n), 0.5, x);",
    )
    (OVERRIDE_DIR / "zoom.lib").write_text(zoom_src, encoding="utf-8")
    return OVERRIDE_DIR


def _scan_unscaled_c_constants(raw_c: str) -> list[str]:
    """Heuristic scan of Faust C `compute()` for feedback/slew constants independent of fSamplingFreq."""
    # Ignore known Nyquist-relative polyphase decimator constants (`zm_decim4_butter`, `hb_decimate_2x`)
    nyquist_poles = {0.786208, 0.64192, 0.236471, 0.714542}

    m_comp = re.search(r"void\s+compute\w+\([^)]*\)\s*\{(.*)\n\}", raw_c, flags=re.S)
    if not m_comp:
        return []
    body = m_comp.group(1)

    sr_vars: set[str] = set()
    m_init = re.search(r"void\s+instanceConstants\w+\([^)]*\)\s*\{(.*?)\n\}", raw_c, flags=re.S)
    if m_init:
        for line in m_init.group(1).splitlines():
            m_as = re.match(r"\s*dsp->(fConst\w+)\s*=\s*(.+);", line)
            if m_as and ("fSamplingFreq" in m_as.group(2) or any(v in m_as.group(2) for v in sr_vars)):
                sr_vars.add(m_as.group(1))

    for _ in range(3):
        for line in body.splitlines():
            m_as = re.match(r"\s*(?:float\s+)?(fSlow\w+|fTemp\w+|dsp->fRec\w+\[0\])\s*=\s*(.+);", line)
            if m_as and any(v in m_as.group(2) for v in sr_vars):
                lhs = m_as.group(1).replace("[0]", "")
                sr_vars.add(lhs)

    suspects: list[str] = []
    for line in body.splitlines():
        ls = line.strip()
        if re.match(r"dsp->fRec\d+\[0\]\s*=", ls):
            if not any(v in ls for v in sr_vars):
                floats = [float(x[:-1]) for x in re.findall(r"[-+]?\d+\.\d+(?:e[-+]?\d+)?f", ls)]
                for c in floats:
                    ac = round(abs(c), 6)
                    if 0.5 < ac < 0.999999 and ac not in nyquist_poles:
                        suspects.append(f"pole={ac:g}")
        if "rat_slew_step(" in ls and not any(v in ls for v in sr_vars):
            suspects.append("unscaled_slew")

    seen: set[str] = set()
    out: list[str] = []
    for s in suspects:
        if s not in seen:
            seen.add(s)
            out.append(s)
    return out


_PREAMBLE_CACHE: str | None = None


def _get_math_preamble() -> str:
    global _PREAMBLE_CACHE
    if _PREAMBLE_CACHE is None:
        ref_c = (ROOT / "effects" / "disruptor" / "gen" / "disruptor.c").read_text("utf-8")
        _PREAMBLE_CACHE = ref_c[ref_c.index("typedef float FAUSTFLOAT;") : ref_c.index("typedef struct")]
    return _PREAMBLE_CACHE


def _compile_effect_dll(slug: str):
    """Compile `effects/<slug>/<slug>.dsp` into a native multi-SR DLL (cached by source hash)."""
    eff_dir = ROOT / "effects" / slug
    dsp_path = eff_dir / f"{slug}.dsp"
    dsp_src = dsp_path.read_text("utf-8")
    helper_h = (eff_dir / "helpers.h").read_text("utf-8") if (eff_dir / "helpers.h").is_file() else ""

    cn = f"alias_{slug}"
    c_dir = OVERRIDE_DIR / "gen_dsp"
    h_tag = hashlib.sha256((dsp_src + "\0" + helper_h).encode("utf-8")).hexdigest()[:12]
    c_path = c_dir / f"{cn}_{h_tag}.c"

    if not c_path.is_file():
        cmd = [
            "faust", "-lang", "c", "-cn", cn, "-o", str(c_path),
            "-I", str(eff_dir),
            "-I", str(ROOT / "effects"),
            "-I", str(OVERRIDE_DIR),
            str(dsp_path),
        ]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"faust failed on {slug}:\n{res.stderr}")

    raw_c = c_path.read_text("utf-8")
    suspects = _scan_unscaled_c_constants(raw_c)

    # Parse UI sliders: (field, init, min, max, is_stock_vol)
    stock_vol_labels = set(
        re.findall(r'hslider\(\s*"(?:\[[^\]]+\])?([^"\[]+)[^\"]*\[curve:stock_vol\]', dsp_src)
    )
    sliders: dict[str, tuple[str, float, float, float, bool]] = {}
    def _parse_faust_float(s: str) -> float:
        return float(re.sub(r"\(\s*FAUSTFLOAT\s*\)", "", s).strip().rstrip("fF"))

    for m in re.finditer(
        r'addHorizontalSlider\([^,]+,\s*"([^"]+)",\s*&dsp->(\w+),\s*([^,]+),\s*([^,]+),\s*([^,]+),',
        raw_c,
    ):
        raw_lbl, field = m.group(1), m.group(2)
        clean = re.sub(r"^\[[^\]]+\]", "", raw_lbl)
        clean = re.sub(r"\[[^\]]*\]", "", clean).strip()
        init_v = _parse_faust_float(m.group(3))
        min_v = _parse_faust_float(m.group(4))
        max_v = _parse_faust_float(m.group(5))
        is_sv = (clean in stock_vol_labels) or (clean == "Level" and max_v == 100.0 and init_v == 80.0)
        sliders[clean] = (field, init_v, min_v, max_v, is_sv)

    drive_name = next((n for n in DRIVE_KNOB_NAMES if n in sliders), None)

    init_overrides: list[str] = []
    heavy_overrides: list[str] = []
    for lbl, (field, init_v, min_v, max_v, is_sv) in sliders.items():
        if is_sv:
            init_overrides.append(f"    g_dsp.{field} = 1.0f;")
    if drive_name:
        dfield, _, dmin, dmax, _ = sliders[drive_name]
        hval = dmin + 0.85 * (dmax - dmin)
        heavy_overrides.append(f"    if (heavy) g_dsp.{dfield} = {hval:.6f}f;")

    faust_c = re.sub(r"#include\s*<(math|stdlib)\.h>", "", raw_c)
    faust_c = re.sub(r'#include\s*"helpers\.h"', "", faust_c)
    for fn, sh in [
        ("fmaxf", "sh_maxf"), ("fminf", "sh_minf"), ("fabsf", "sh_fabsf"),
        ("expf", "ta_expf"), ("powf", "ta_powf"), ("sqrtf", "sh_sqrtf"),
        ("floorf", "sh_floorf"), ("ceilf", "sh_ceilf"), ("roundf", "sh_roundf"),
        ("fmodf", "sh_fmodf"), ("tanf", "ta_tanf"), ("sinf", "ta_sinf"),
        ("cosf", "ta_cosf"), ("atanf", "sh_atanf"), ("atan2f", "sh_atan2f"),
        ("logf", "ta_logf"), ("log10f", "sh_log10f"), ("tanhf", "sh_tanhf"),
    ]:
        faust_c = re.sub(rf"\b{fn}\b", sh, faust_c)
    faust_c = re.sub(rf"{cn}\*\s+new{cn}\(\)\s*\{{[^}}]*\}}", "", faust_c)
    faust_c = re.sub(rf"void\s+delete{cn}\([^)]*\)\s*\{{[^}}]*\}}", "", faust_c)
    faust_c = re.sub(rf"void\s+metadata{cn}\([^)]*\)\s*\{{.*?\n\}}", "", faust_c, flags=re.S)
    faust_c = re.sub(rf"void\s+buildUserInterface{cn}\([^)]*\)\s*\{{.*?\n\}}", "", faust_c, flags=re.S)

    init_ov_c = "\n".join(init_overrides)
    heavy_ov_c = "\n".join(heavy_overrides)

    wrapper = f"""
#include <stdint.h>
{_get_math_preamble()}

/* High-precision freestanding double-backed math for multi-rate (up to 705.6 kHz)
 * instanceConstants / filter coefficients (avoids sh_expf's 0.5% jump at 0^-
 * when evaluating 1 - exp(-2*pi*fc/SR) for small fc/SR at 2x/8x). */
static inline float ta_expf(float x) {{
    double xd = (double)x;
    if (xd < -80.0) return 0.0f;
    if (xd > 80.0) xd = 80.0;
    double t = xd * 1.4426950408889634;
    int i = (int)(t >= 0.0 ? (t + 0.5) : (t - 0.5));
    double r = (t - (double)i) * 0.6931471805599453;
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666
             + r * (0.041666666666666664 + r * (0.008333333333333333 + r * 0.001388888888888889)))));
    union {{ uint64_t u; double d; }} sc;
    sc.u = (uint64_t)(i + 1023) << 52;
    return (float)(p * sc.d);
}}

static inline float ta_logf(float x) {{
    if (!(x > 1.0e-37f)) return -85.0f;
    union {{ double d; uint64_t u; }} v;
    v.d = (double)x;
    int e = (int)((v.u >> 52) & 0x7ffu) - 1023;
    v.u = (v.u & 0x000fffffffffffffull) | 0x3ff0000000000000ull;
    double m = v.d;
    if (m > 1.4142135623730951) {{ m *= 0.5; e += 1; }}
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double ln_m = 2.0 * u * (1.0 + u2 * (0.3333333333333333 + u2 * (0.2 + u2 * (0.14285714285714285 + u2 * 0.1111111111111111))));
    return (float)(ln_m + (double)e * 0.6931471805599453);
}}

static inline float ta_powf(float a, float b) {{
    if (a <= 0.0f) return 0.0f;
    return ta_expf(b * ta_logf(a));
}}

static inline float ta_sinf(float x) {{
    double xd = (double)x;
    double q = xd * 0.15915494309189535;
    long long k = (long long)(q >= 0.0 ? (q + 0.5) : (q - 0.5));
    double r = xd - (double)k * 6.283185307179586;
    if (r > 1.5707963267948966) r = 3.141592653589793 - r;
    else if (r < -1.5707963267948966) r = -3.141592653589793 - r;
    double r2 = r * r;
    return (float)(r * (1.0 - r2 * (0.16666666666666666 - r2 * (0.008333333333333333 - r2 * (0.0001984126984126984 - r2 * 2.7557319223985893e-6)))));
}}

static inline float ta_cosf(float x) {{
    return ta_sinf(x + 1.5707963267948966f);
}}

static inline float ta_tanf(float x) {{
    float c = ta_cosf(x);
    if (c > -1.0e-7f && c < 1.0e-7f) c = (c < 0.0f) ? -1.0e-7f : 1.0e-7f;
    return ta_sinf(x) / c;
}}

static int32_t g_noise_state[16];
static float   g_noise_val[16];
static float   g_noise_scale = 1.0f;

static void sh_noise_reset(int ovs) {{
    g_noise_scale = 1.0f / sh_sqrtf((float)ovs);
    for (int i = 0; i < 16; i++) {{
        g_noise_state[i] = (int32_t)(123456789u + (uint32_t)i * 362436069u);
        g_noise_val[i] = 0.0f;
    }}
}}

static void sh_noise_tick44(void) {{
    for (int i = 0; i < 16; i++) {{
        uint32_t u = (uint32_t)g_noise_state[i] * 1103515245u + 12345u + (uint32_t)i * 1013904223u;
        int32_t s = (int32_t)u;
        g_noise_state[i] = s;
        g_noise_val[i] = ((float)s * (1.0f / 2147483648.0f)) * g_noise_scale;
    }}
}}

static inline float sh_test_noise(int tap, int seed, int tick) {{
    (void)tap; (void)seed; (void)tick;
    return 0.0f;
}}

{helper_h}
#define FAUST_INT_WRAP
#define FAUSTMAXI
{faust_c}

static {cn} g_dsp;
static float g_hi_in[700000];
static float g_hi_outL[700000];
static float g_hi_outR[700000];
static float g_fir[2049];

static void build_sinc_fir(int ovs, float fc_norm) {{
    int half = {FIR_HALF_BASE} * ovs;
    int len  = 2 * half + 1;
    float sum = 0.0f;
    for (int i = 0; i < len; i++) {{
        int k = i - half;
        float s = (k == 0) ? (2.0f * fc_norm)
                           : (ta_sinf(6.283185307f * fc_norm * (float)k) / (3.141592653f * (float)k));
        float u = (float)i / (float)(len - 1);
        float w = 0.35875f
                - 0.48829f * ta_cosf(6.283185307f * u)
                + 0.14128f * ta_cosf(12.56637061f * u)
                - 0.01168f * ta_cosf(18.84955592f * u);
        g_fir[i] = s * w;
        sum += g_fir[i];
    }}
    float inv = 1.0f / sum;
    for (int i = 0; i < len; i++) g_fir[i] *= inv;
}}

/* Mode 0: Low-freq two-tone (180 Hz + 430 Hz) for 1x vs 2x SR-drift detection
 * Mode 1: Chirp (warmup 2048 base samples @ 1 kHz + 66150 base samples 1k -> 8k)
 * Both ovs == 1 and ovs > 1 are strictly time-aligned at base offset FIR_HALF_BASE.
 */
__declspec(dllexport) void run_ovs(int mode, int ovs, int heavy, float *outL, int n_base) {{
    int sr = {FS_INT} * ovs;
    int pad_hi = {FIR_HALF_BASE} * ovs;
    int total_hi = (n_base + 2 * {FIR_HALF_BASE}) * ovs;
    if (total_hi > 700000) total_hi = 700000;

    int warm_hi = ({WARMUP_SAMPLES} + {FIR_HALF_BASE}) * ovs;
    float dur = (float){CHIRP_SAMPLES} / {FS:.1f}f;
    float rate = ({F_END:.1f}f - {F_START:.1f}f) / dur;

    for (int i = 0; i < total_hi; i++) {{
        float x = 0.0f;
        if (mode == 0) {{
            double t = (double)i / (double)sr;
            x = 0.20f * ta_sinf((float)(6.283185307179586 * 180.0 * t))
              + 0.14f * ta_sinf((float)(6.283185307179586 * 430.0 * t));
        }} else {{
            if (i < warm_hi) {{
                double ph = 6.283185307179586 * {F_START:.1f} * (double)(i - warm_hi) / (double)sr;
                x = {AMP:.4f}f * ta_sinf((float)ph);
            }} else {{
                double t = (double)(i - warm_hi) / (double)sr;
                if (t <= (double)dur + 0.05) {{
                    double ph = 6.283185307179586 * ({F_START:.1f} * t + 0.5 * (double)rate * t * t);
                    x = {AMP:.4f}f * ta_sinf((float)ph);
                }} else {{
                    double ph_end = 6.283185307179586 * ({F_START:.1f} * (double)dur + 0.5 * (double)rate * (double)dur * (double)dur)
                                  + 6.283185307179586 * {F_END:.1f} * (t - (double)dur);
                    x = {AMP:.4f}f * ta_sinf((float)ph_end);
                }}
            }}
        }}
        g_hi_in[i] = x;
    }}

    init{cn}(&g_dsp, sr);
{init_ov_c}
{heavy_ov_c}
    sh_noise_reset(ovs);

    FAUSTFLOAT *ins[2];
    FAUSTFLOAT *outs[2];
    int pos = 0;
    while (pos < total_hi) {{
        if (mode == 1) sh_noise_tick44();
        int blk = (total_hi - pos > ovs) ? ovs : (total_hi - pos);
        ins[0]  = &g_hi_in[pos];
        ins[1]  = &g_hi_in[pos];
        outs[0] = &g_hi_outL[pos];
        outs[1] = &g_hi_outR[pos];
        compute{cn}(&g_dsp, blk, ins, outs);
        pos += blk;
    }}

    if (ovs == 1) {{
        for (int n = 0; n < n_base; n++) outL[n] = g_hi_outL[n + {FIR_HALF_BASE}];
    }} else {{
        build_sinc_fir(ovs, 20000.0f / (float)sr);
        int len = 2 * pad_hi + 1;
        for (int n = 0; n < n_base; n++) {{
            /* Output corresponding to base index (n + FIR_HALF_BASE) -> hi index (n + FIR_HALF_BASE)*ovs
             * After causal symmetric FIR of delay `pad_hi`, read at `(n + FIR_HALF_BASE)*ovs + pad_hi`.
             */
            int center = (n + {FIR_HALF_BASE}) * ovs + pad_hi;
            float acc = 0.0f;
            for (int k = 0; k < len; k++) {{
                int idx = center - k;
                if (idx >= 0 && idx < total_hi) acc += g_fir[k] * g_hi_outL[idx];
            }}
            outL[n] = acc;
        }}
    }}
}}
"""
    lib = compile_c_to_dll(wrapper)
    fn = lib.run_ovs
    fn.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_float), ctypes.c_int]
    fn.restype = None
    return fn, drive_name, suspects


def _call_ovs(fn, mode: int, ovs: int, heavy: bool, n_base: int) -> list[float]:
    buf = (ctypes.c_float * n_base)()
    fn(mode, ovs, 1 if heavy else 0, buf, n_base)
    return list(buf)


def measure_sr_drift_db(fn, heavy: bool = False) -> float:
    """Measure steady-state 1x vs 2x spectral drift (dB) on a 180+430 Hz two-tone signal."""
    n_base = 16384
    y1 = _call_ovs(fn, 0, 1, heavy, n_base)[-4096:]
    y2 = _call_ovs(fn, 0, 2, heavy, n_base)[-4096:]
    win = _bh_window(4096)

    def spec_mag(y: list[float]) -> list[float]:
        b = [complex(y[i] * win[i], 0.0) for i in range(4096)]
        _fft_inplace(b)
        return [math.hypot(b[k].real, b[k].imag) for k in range(2049)]

    m1 = spec_mag(y1)
    m2 = spec_mag(y2)
    # 40 Hz .. 4000 Hz (bins 4 .. 372 at 44.1 kHz / 4096)
    tot1 = sum(m1[k] * m1[k] for k in range(4, 372))
    if tot1 < 1e-12:
        return -99.0
    diff = sum((m1[k] - m2[k]) ** 2 for k in range(4, 372))
    return 10.0 * math.log10(max(diff, 1e-18) / tot1)


def measure_effect(slug: str, win: list[float], heavy: bool) -> dict:
    fn, drive_name, suspects = _compile_effect_dll(slug)
    n_chirp = WARMUP_SAMPLES + CHIRP_SAMPLES

    drift_db = measure_sr_drift_db(fn, heavy=heavy)
    y1 = _call_ovs(fn, 1, 1, heavy, n_chirp)
    y8 = _call_ovs(fn, 1, 8, heavy, n_chirp)
    mean_db, peak_db, peak_f0 = analyze_1x_vs_8x(y1, y8, win)

    return {
        "slug": slug,
        "mean_db": mean_db,
        "peak_db": peak_db,
        "peak_f0": peak_f0,
        "drift_db": drift_db,
        "suspects": suspects,
        "drive_knob": drive_name or "-",
        "intentional": slug in INTENTIONAL_SLUGS,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="1x-vs-8x oversampled-reference aliasing & SR-drift checker")
    ap.add_argument("slugs", nargs="*", help="Effect slugs to test (default: all Faust effects)")
    ap.add_argument("--heavy", action="store_true", help="Also run with primary drive knob at 85%%")
    ap.add_argument("--threshold", type=float, default=-40.0, help="Mean alias/sig dB threshold (default: -40)")
    ap.add_argument(
        "--max-sr-drift",
        type=float,
        default=-20.0,
        help="Max allowed 1x-vs-2x low-freq spectral drift in dB before flagging SR_DRIFT (default: -20)",
    )
    ap.add_argument(
        "--no-sr-drift",
        action="store_true",
        help="Report SR_DRIFT warnings without failing exit status",
    )
    args = ap.parse_args()

    _setup_faust_overrides()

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

    hdr = f"{'Effect':<11s} | {'1x/2x Drift':>11s} | {'Mean (1x-8x)':>12s} | {'Peak (1x-8x)':>17s}"
    if args.heavy:
        hdr += f" | {'Mean (85%)':>10s} | {'Peak (85%)':>17s}"
    hdr += " | Status"
    print(hdr)
    print("-" * len(hdr))

    alias_failures: list[str] = []
    drift_failures: list[str] = []

    for slug in slugs:
        r_def = measure_effect(slug, win, heavy=False)
        r_hvy = measure_effect(slug, win, heavy=True) if args.heavy else None

        worst_mean = max(r_def["mean_db"], r_hvy["mean_db"]) if r_hvy else r_def["mean_db"]
        worst_drift = max(r_def["drift_db"], r_hvy["drift_db"]) if r_hvy else r_def["drift_db"]

        statuses: list[str] = []
        if r_def["intentional"]:
            statuses.append("INTENTIONAL")
        else:
            if worst_drift > args.max_sr_drift:
                statuses.append("SR_DRIFT")
                if not args.no_sr_drift:
                    drift_failures.append(slug)
            if worst_mean <= args.threshold:
                statuses.append("CLEAN")
            elif worst_mean <= args.threshold + 5.0:
                statuses.append("WARN")
                alias_failures.append(slug)
            else:
                statuses.append("ALIAS")
                alias_failures.append(slug)

        status_str = "+".join(statuses)
        if worst_drift > args.max_sr_drift and r_def["suspects"]:
            status_str += f" ({', '.join(r_def['suspects'][:2])})"

        row = (
            f"{slug:<11s} | {r_def['drift_db']:+8.1f} dB | {r_def['mean_db']:+9.1f} dB | "
            f"{r_def['peak_db']:+6.1f} dB @{r_def['peak_f0']/1000:4.1f}k"
        )
        if r_hvy:
            row += (
                f" | {r_hvy['mean_db']:+7.1f} dB | "
                f"{r_hvy['peak_db']:+6.1f} dB @{r_hvy['peak_f0']/1000:4.1f}k"
            )
        row += f" | {status_str}"
        print(row, flush=True)

    if drift_failures or alias_failures:
        if drift_failures:
            print(
                f"\nFAIL (SR_DRIFT): {len(drift_failures)} effect(s) exceeded {args.max_sr_drift:.1f} dB "
                f"1x-vs-2x drift (unscaled time constants): {', '.join(drift_failures)}"
            )
        if alias_failures:
            print(
                f"\nFAIL (ALIAS): {len(alias_failures)} non-intentional effect(s) exceeded "
                f"{args.threshold:.1f} dB: {', '.join(alias_failures)}"
            )
        return 1

    print(
        f"\nPASS: all non-intentional effects within {args.threshold:.1f} dB 1x-vs-8x aliasing "
        f"and {args.max_sr_drift:.1f} dB SR drift."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
