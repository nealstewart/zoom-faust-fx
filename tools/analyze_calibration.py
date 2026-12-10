#!/usr/bin/env python3
"""
tools/analyze_calibration.py — Native C-kernel signal analysis & calibration tool
for Zoom MS Plus Faust effects (`effects/<slug>/gen/<slug>.c`).

Zero external dependencies beyond Python's stdlib and `tests/c_harness.py`.

Features:
  - Manifest-aware parameter encoding (`lfo_sync` Q31 int32 phase increments,
    `stock_vol` output curves, discrete `values` selectors, `time_sync`, and
    continuous [0, 1] sliders).
  - Reuses a single compiled `KernelHarness` per effect via `.reset()` to avoid
    redundant SDRAM allocations and DLL lookups.
  - Pure-Python Goertzel harmonic analyzer and radix-2 Blackman-Harris FFT.

Profiles:
  --guitar              Electric guitar pickup & amp/cab calibration:
                        * Quiet/Nom/Loud: 0.05 / 0.15 / 0.35 RMS
                        * EQ bands: 82 Hz (low E), 120 Hz, 330 Hz, 725 Hz, 900 Hz, 1050 Hz, 3500 Hz
                        * Aliasing: 1319 Hz (24th fret high E) & 2637 Hz
  --electronic / --808  808 + 909 + 303 synth & drum-machine calibration:
                        * Quiet/Nom/Loud: 0.10 / 0.25 / 0.55 RMS (hot line/bus level)
                        * EQ bands: 55 Hz (808 sub), 110 Hz (303/909 punch), 330 Hz, 1000 Hz,
                                    2500 Hz (303 squelch), 8500 Hz (909 hat), 12000 Hz (air)
                        * Aliasing: 2637 Hz & 4186 Hz (bright acid/synth harmonics)

Examples:
  python tools/analyze_calibration.py --guitar bigmuff bluedrv jnglcmp harmtrm
  python tools/analyze_calibration.py --808 gnaw deskdrv busglue luxtape
  python tools/analyze_calibration.py --guitar --808 bigmuff
  python tools/analyze_calibration.py --guitar --all --no-aliasing
"""

from __future__ import annotations

import argparse
import ctypes
import json
import math
import pathlib
import sys
from typing import Dict, List, Optional, Sequence, Tuple

ROOT = pathlib.Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tests.c_harness import KernelHarness  # noqa: E402

SR = 44100.0
N_FFT = 4096

WIN_HANN = [0.5 - 0.5 * math.cos(2.0 * math.pi * i / N_FFT) for i in range(N_FFT)]
WIN_BH = [
    0.35875
    - 0.48829 * math.cos(2.0 * math.pi * i / N_FFT)
    + 0.14128 * math.cos(4.0 * math.pi * i / N_FFT)
    - 0.01168 * math.cos(6.0 * math.pi * i / N_FFT)
    for i in range(N_FFT)
]

DRIVE_CANDIDATES = ("Sust", "Gain", "Dist", "Drive", "Fuzz", "Trim", "Fold", "Comp")
EQ_LOW_DRIVE_PARAMS = frozenset({"Sust", "Gain", "Dist", "Drive", "Fuzz", "Trim"})
ALIAS_DRIVE_PARAMS = frozenset({"Sust", "Gain", "Dist", "Drive", "Fuzz", "Trim", "Fold"})
MODULATION_SLUGS = frozenset({"harmtrm", "junochr", "solina", "symph90", "xachr", "tzflng"})
EXPLORE_SKIP_PARAMS = frozenset({"Level", "Mix", "ON/OFF", "Makeup"})

PROFILES = {
    "guitar": {
        "label": "Guitar (Passive/Active Pickups + Amp/Cab)",
        "rms_levels": (0.05, 0.15, 0.35),
        "thd_freq": 330.0,
        "thd_rms": 0.15,
        "eq_freqs": [82, 120, 330, 725, 900, 1050, 3500],
        "eq_rms": 0.03,
        "alias_freqs": [1318.5, 2637.0],
        "alias_amp": 0.25,
        "default_effects": ["bigmuff", "bluedrv", "jnglcmp", "harmtrm"],
    },
    "electronic": {
        "label": "808 + 909 + 303 (Hot Line-Level Synth & Drum Bus)",
        "rms_levels": (0.10, 0.25, 0.55),
        "thd_freq": 110.0,
        "thd_rms": 0.25,
        "eq_freqs": [55, 110, 330, 1000, 2500, 8500, 12000],
        "eq_rms": 0.04,
        "alias_freqs": [2637.0, 4186.0],
        "alias_amp": 0.354,
        "default_effects": ["gnaw", "deskdrv", "busglue", "luxtape"],
    },
}


# ---- Core Math & FFT Primitives (Pure Python) ----


def rms(xs: Sequence[float]) -> float:
    if not xs:
        return 0.0
    return math.sqrt(sum(v * v for v in xs) / len(xs))


def db(x: float) -> float:
    return 20.0 * math.log10(max(x, 1e-12))


def goertzel_mag(xs: Sequence[float], freq: float, sr: float = SR) -> float:
    """Exact DFT bin magnitude at arbitrary `freq` via Goertzel's algorithm."""
    w = 2.0 * math.pi * freq / sr
    cos_w = math.cos(w)
    sin_w = math.sin(w)
    coeff = 2.0 * cos_w
    s1 = 0.0
    s2 = 0.0
    for x in xs:
        s0 = x + coeff * s1 - s2
        s2 = s1
        s1 = s0
    return math.hypot(s1 - s2 * cos_w, s2 * sin_w)


def fft_radix2(x: Sequence[float]) -> List[complex]:
    n = len(x)
    if n == 0 or (n & (n - 1)) != 0:
        raise ValueError(f"fft_radix2 requires a non-empty power-of-two length, got {n}")
    a = [complex(v, 0.0) for v in x]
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
        wlen = complex(math.cos(ang), math.sin(ang))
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


# ---- Manifest & Kernel Runner Helpers ----


def discover_effects() -> List[str]:
    """Return sorted slugs of all effects with generated C kernels and manifests."""
    effects_dir = ROOT / "effects"
    if not effects_dir.is_dir():
        return []
    slugs: List[str] = []
    for entry in sorted(effects_dir.iterdir()):
        if not entry.is_dir():
            continue
        slug = entry.name
        gdir = entry / "gen"
        if (gdir / f"{slug}.c").is_file() and (gdir / "manifest.json").is_file():
            slugs.append(slug)
    return slugs


def load_effect(slug: str) -> Tuple[str, dict]:
    if not slug or "/" in slug or "\\" in slug or slug in (".", ".."):
        raise FileNotFoundError(f"Invalid effect slug: '{slug}'")
    gdir = ROOT / "effects" / slug / "gen"
    c_path = gdir / f"{slug}.c"
    m_path = gdir / "manifest.json"
    if not c_path.is_file() or not m_path.is_file():
        raise FileNotFoundError(f"Missing generated kernel for '{slug}' in {gdir}")
    return c_path.read_text(encoding="utf-8"), json.loads(m_path.read_text(encoding="utf-8"))


def build_param_meta(manifest: dict) -> Dict[str, dict]:
    return {p["name"]: p for p in manifest.get("params", [])}


def set_param_value(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    name: str,
    norm_val: float,
) -> None:
    """
    Set a parameter from a normalized [0.0, 1.0] value while respecting its
    manifest encoding (`lfo_sync` Q31 int32, `stock_vol` curve, discrete
    `values` selectors, or continuous [0, 1] float).
    """
    if name not in kh.param_slots:
        return
    u = max(0.0, min(1.0, float(norm_val)))
    slot = kh.param_slots[name]
    meta = param_meta.get(name, {})

    if meta.get("lfo_sync"):
        ls = meta["lfo_sync"]
        min_hz = int(ls["min_dhz"]) * 0.1
        max_hz = int(ls["max_dhz"]) * 0.1
        hz = min_hz + u * (max_hz - min_hz)
        q31 = max(0, min(0x20000000, int(round(hz * 97391.548))))
        icoef_view = ctypes.cast(kh.coef, ctypes.POINTER(ctypes.c_int32))
        icoef_view[slot] = q31
    elif meta.get("q31_default") is not None:
        # Preserve integer Q31 default rather than corrupting with float bits.
        return
    elif meta.get("curve") == "stock_vol":
        p_max = float(meta.get("max", 100))
        click = u * p_max
        val = (click / 80.0) if click <= 80.0 else (1.0 + (click - 80.0) / 40.0)
        kh.coef[slot] = val
    elif "values" in meta:
        n_vals = len(meta["values"])
        if n_vals > 1:
            idx = int(round(u * (n_vals - 1)))
            kh.coef[slot] = idx / float(n_vals - 1)
        else:
            kh.coef[slot] = 0.0
    else:
        kh.coef[slot] = u


def prepare_harness(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    params: Optional[Dict[str, float]] = None,
) -> None:
    """Reset the harness to manifest defaults and apply optional overrides."""
    kh.reset()
    if params:
        for k, v in params.items():
            set_param_value(kh, param_meta, k, v)


def run_buffer(
    kh: KernelHarness,
    samples: Sequence[float],
    n_pre_silence: int = 2048,
    n_post_silence: int = 2048,
) -> List[float]:
    """Run a mono buffer through stereo L/R and return L aligned to `samples`."""
    zeros = [0.0] * 16
    for _ in range(0, n_pre_silence, 16):
        kh.run_block(zeros, zeros)
    outL: List[float] = []
    n = len(samples)
    for b in range(0, n, 16):
        blk = list(samples[b : b + 16])
        if len(blk) < 16:
            blk.extend([0.0] * (16 - len(blk)))
        oL, _ = kh.run_block(blk, blk)
        outL.extend(oL[: min(16, n - b)])
    for _ in range(0, n_post_silence, 16):
        kh.run_block(zeros, zeros)
    return outL


# ---- Synthetic Drum Generators (Cached) ----


def _lcg_noise(n: int, seed: int = 0x12345678) -> List[float]:
    """Deterministic white noise in [-1, 1] for reproducible drum sweeps."""
    s = seed & 0xFFFFFFFF
    out: List[float] = []
    for _ in range(n):
        s = (1664525 * s + 1013904223) & 0xFFFFFFFF
        out.append(((s >> 8) / 8388608.0) - 1.0)
    return out


def synth_808_kick(f_base: float, decay_ms: float, amp: float = 0.72) -> List[float]:
    """TR-808 style pitched sine kick with fast pitch drop and exponential decay."""
    n = int(SR * max(0.35, decay_ms * 0.001 * 2.2))
    tau = decay_ms * 0.001
    phase = 0.0
    out: List[float] = []
    for i in range(n):
        t = i / SR
        f = f_base + (f_base * 2.1) * math.exp(-t / 0.012)
        phase += 2.0 * math.pi * f / SR
        env = (1.0 - math.exp(-t / 0.0008)) * math.exp(-t / tau)
        out.append(amp * env * math.sin(phase))
    return out


def synth_909_kick(click_lvl: float, decay_ms: float, amp: float = 0.75) -> List[float]:
    """TR-909 style punchy kick with 260->60 Hz pitch sweep and high-mid beater click."""
    n = int(SR * max(0.30, decay_ms * 0.001 * 2.0))
    tau = decay_ms * 0.001
    noise = _lcg_noise(n, 0x909BD001)
    phase = 0.0
    out: List[float] = []
    for i in range(n):
        t = i / SR
        f = 58.0 + 210.0 * math.exp(-t / 0.018)
        phase += 2.0 * math.pi * f / SR
        body = math.sin(phase) * math.exp(-t / tau)
        click = click_lvl * noise[i] * math.exp(-t / 0.0035)
        out.append(amp * (body + click))
    return out


def synth_snare(body_hz: float, snappy: float, decay_ms: float, amp: float = 0.65) -> List[float]:
    """808/909 style snare: dual-mode resonant body + high-passed snappy wire noise."""
    n = int(SR * max(0.28, decay_ms * 0.001 * 2.2))
    tau_n = decay_ms * 0.001
    tau_b = min(0.11, tau_n * 0.55)
    noise = _lcg_noise(n, 0x8085D002)
    lp = 0.0
    a_hp = 1.0 - math.exp(-2.0 * math.pi * 1600.0 / SR)
    out: List[float] = []
    for i in range(n):
        t = i / SR
        lp += a_hp * (noise[i] - lp)
        hp_n = noise[i] - lp
        body = (
            0.65 * math.sin(2.0 * math.pi * body_hz * t)
            + 0.35 * math.sin(2.0 * math.pi * (body_hz * 1.62) * t)
        ) * math.exp(-t / tau_b)
        wire = snappy * hp_n * math.exp(-t / tau_n)
        out.append(amp * (body + wire))
    return out


def synth_hihat(hpf_hz: float, decay_ms: float, amp: float = 0.50) -> List[float]:
    """808/909 style metallic hi-hat: 6-oscillator inharmonic cluster + HPF noise."""
    n = int(SR * max(0.20, decay_ms * 0.001 * 2.5))
    tau = decay_ms * 0.001
    noise = _lcg_noise(n, 0x90944003)
    # Classic TR-808 6-square metallic ratio cluster
    ratios = (205.3, 304.4, 369.6, 522.7, 540.0, 800.0)
    lp = 0.0
    a_hp = 1.0 - math.exp(-2.0 * math.pi * hpf_hz / SR)
    out: List[float] = []
    for i in range(n):
        t = i / SR
        metal = sum(1.0 if math.sin(2.0 * math.pi * r * 10.5 * t) >= 0.0 else -1.0 for r in ratios) / 6.0
        raw = 0.6 * metal + 0.4 * noise[i]
        lp += a_hp * (raw - lp)
        hp = raw - lp
        out.append(amp * hp * math.exp(-t / tau))
    return out


_DRUM_SWEEPS_CACHE: Optional[List[Tuple[str, List[Tuple[str, List[float]]]]]] = None
_CANON_DRUMS_CACHE: Optional[List[Tuple[str, List[float]]]] = None


def get_drum_sweeps() -> List[Tuple[str, List[Tuple[str, List[float]]]]]:
    """Lazily synthesize and cache the 808/909 drum sweep buffers."""
    global _DRUM_SWEEPS_CACHE
    if _DRUM_SWEEPS_CACHE is None:
        _DRUM_SWEEPS_CACHE = [
            ("808 BD", [
                ("Tight 50Hz/160ms",   synth_808_kick(50.0, 160.0)),
                ("Classic 55Hz/450ms", synth_808_kick(55.0, 450.0)),
                ("Boom 62Hz/900ms",    synth_808_kick(62.0, 900.0)),
            ]),
            ("909 BD", [
                ("Dark 150ms",         synth_909_kick(0.15, 150.0)),
                ("Punch 280ms",        synth_909_kick(0.45, 280.0)),
                ("Heavy 460ms",        synth_909_kick(0.75, 460.0)),
            ]),
            ("808/909 SD", [
                ("Warm 170Hz/120ms",   synth_snare(170.0, 0.35, 120.0)),
                ("Mid  200Hz/220ms",   synth_snare(200.0, 0.65, 220.0)),
                ("Snap 240Hz/360ms",   synth_snare(240.0, 0.95, 360.0)),
            ]),
            ("808/909 HH", [
                ("Closed 7k/55ms",     synth_hihat(7000.0, 55.0)),
                ("Crisp  9.5k/110ms",  synth_hihat(9500.0, 110.0)),
                ("Open   10.5k/420ms", synth_hihat(10500.0, 420.0)),
            ]),
        ]
    return _DRUM_SWEEPS_CACHE


def get_canon_drums() -> List[Tuple[str, List[float]]]:
    """Return the 4 canonical drum hits used for per-knob exploration."""
    global _CANON_DRUMS_CACHE
    if _CANON_DRUMS_CACHE is None:
        sweeps = get_drum_sweeps()
        _CANON_DRUMS_CACHE = [
            ("808BD", sweeps[0][1][1][1]),
            ("909BD", sweeps[1][1][1][1]),
            ("SD",    sweeps[2][1][1][1]),
            ("HH",    sweeps[3][1][1][1]),
        ]
    return _CANON_DRUMS_CACHE


# ---- Measurement Primitives ----


def measure_drum_hit(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    hit: Sequence[float],
    params: Optional[Dict[str, float]] = None,
) -> Tuple[float, float, float, float]:
    """Return (peak_gain_db, rms_gain_db, crest_delta_db, tail_retention_db)."""
    if not hit:
        return 0.0, 0.0, 0.0, 0.0
    prepare_harness(kh, param_meta, params)
    y = run_buffer(kh, hit)
    in_pk = max(abs(v) for v in hit)
    out_pk = max(abs(v) for v in y) if y else 0.0
    in_r = rms(hit)
    out_r = rms(y)
    pk_db = db(out_pk / max(in_pk, 1e-12))
    rms_db = db(out_r / max(in_r, 1e-12))
    crest_delta = db(out_pk / max(out_r, 1e-12)) - db(in_pk / max(in_r, 1e-12))
    mid = len(hit) // 2
    tail_in = rms(hit[mid:])
    tail_out = rms(y[mid:])
    tail_db = db(tail_out / max(tail_in, 1e-12)) - rms_db
    return pk_db, rms_db, crest_delta, tail_db


def run_sine(
    kh: KernelHarness,
    f0: float,
    amp: float,
    n_warm: int = 8192,
    n_meas: int = N_FFT,
) -> Tuple[List[float], List[float]]:
    outL: List[float] = []
    outR: List[float] = []
    w = 2.0 * math.pi * f0 / SR
    for b in range(0, n_warm + n_meas, 16):
        blk = [amp * math.sin(w * (b + i)) for i in range(16)]
        oL, oR = kh.run_block(blk, blk)
        if b >= n_warm:
            outL.extend(oL)
            outR.extend(oR)
    return outL[:n_meas], outR[:n_meas]


def measure_thd_and_gain(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    params: Optional[Dict[str, float]],
    f0: float,
    rms_in: float,
) -> Tuple[float, float, float]:
    """Return (thd_percent, rms_gain_db, out_rms)."""
    amp = rms_in * math.sqrt(2.0)
    prepare_harness(kh, param_meta, params)
    yL, _ = run_sine(kh, f0, amp, n_warm=8192, n_meas=N_FFT)

    yw = [yL[i] * WIN_HANN[i] for i in range(N_FFT)]
    h1 = goertzel_mag(yw, f0)
    r_out = rms(yL)
    if h1 <= 1e-9 or r_out <= 1e-9:
        thd_pct = 0.0
    else:
        h_rest = math.sqrt(
            sum(goertzel_mag(yw, k * f0) ** 2 for k in range(2, 11) if k * f0 < SR * 0.49)
        )
        thd_pct = 100.0 * h_rest / h1
    return thd_pct, db(r_out / max(rms_in, 1e-12)), r_out


def measure_freq_response(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    params: Optional[Dict[str, float]],
    freqs: Sequence[float],
    rms_in: float,
) -> Dict[float, float]:
    amp = rms_in * math.sqrt(2.0)
    denom = max(rms_in, 1e-12)
    out: Dict[float, float] = {}
    for f0 in freqs:
        prepare_harness(kh, param_meta, params)
        yL, _ = run_sine(kh, f0, amp, n_warm=4096, n_meas=N_FFT)
        out[f0] = db(rms(yL) / denom)
    return out


def measure_aliasing(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    params: Optional[Dict[str, float]],
    f0: float,
    amp: float,
    guard_hz: float = 55.0,
) -> Tuple[float, float, float]:
    """Return (total_alias_dbc, worst_alias_dbc, worst_alias_hz)."""
    prepare_harness(kh, param_meta, params)
    yL, _ = run_sine(kh, f0, amp, n_warm=8192, n_meas=N_FFT)

    y = [yL[i] * WIN_BH[i] for i in range(N_FFT)]
    spec = fft_radix2(y)[: N_FFT // 2 + 1]
    pwr = [c.real * c.real + c.imag * c.imag for c in spec]
    bin_hz = SR / N_FFT
    guard = max(5.0 * bin_hz, guard_hz)

    sig_pwr = 0.0
    alias_pwr = 0.0
    peak_alias = 0.0
    peak_alias_hz = 0.0

    for idx, p in enumerate(pwr):
        f = idx * bin_hz
        if f < 45.0:
            continue
        is_harm = False
        k = 1
        while k * f0 < SR / 2.0 - guard:
            if abs(f - k * f0) <= guard:
                is_harm = True
                break
            k += 1
        if is_harm:
            sig_pwr += p
        else:
            alias_pwr += p
            if p > peak_alias:
                peak_alias = p
                peak_alias_hz = f

    if sig_pwr <= 1e-24:
        return -240.0, -240.0, 0.0
    peak_db = 10.0 * math.log10(max(peak_alias, 1e-30) / sig_pwr)
    tot_db = 10.0 * math.log10(max(alias_pwr, 1e-30) / sig_pwr)
    return tot_db, peak_db, peak_alias_hz


def measure_trem_envelope(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    params: Dict[str, float],
    f0: float,
    rms_in: float,
) -> Tuple[float, float, float, List[float]]:
    """Return (depth_db, avg_gain_db, lr_env_corr, envL)."""
    amp = rms_in * math.sqrt(2.0)
    prepare_harness(kh, param_meta, params)
    yL, yR = run_sine(kh, f0, amp, n_warm=8192, n_meas=32768)
    envL = [rms(yL[i : i + 256]) for i in range(0, len(yL), 256)]
    envR = [rms(yR[i : i + 256]) for i in range(0, len(yR), 256)]
    if not envL:
        return 0.0, -240.0, 0.0, []
    peak_env = max(envL)
    depth_db = 0.0 if peak_env <= 1e-9 else db(peak_env / max(min(envL), 1e-6))
    mL = sum(envL) / len(envL)
    mR = sum(envR) / len(envR)
    num = sum((a - mL) * (b - mR) for a, b in zip(envL, envR))
    den = math.sqrt(sum((a - mL) ** 2 for a in envL) * sum((b - mR) ** 2 for b in envR))
    return depth_db, db(rms(yL) / max(rms_in, 1e-12)), num / max(den, 1e-12), envL


# ---- Generic + Effect-Specific Analysis ----


def find_primary_drive_param(manifest: dict) -> Optional[str]:
    names = [p["name"] for p in manifest.get("params", [])]
    for candidate in DRIVE_CANDIDATES:
        if candidate in names:
            return candidate
    return None


def analyze_effect(
    slug: str,
    profile_name: str,
    run_aliasing: bool = True,
    run_matrix: bool = False,
) -> None:
    prof = PROFILES[profile_name]
    c_src, manifest = load_effect(slug)
    param_meta = build_param_meta(manifest)
    param_names = list(param_meta.keys())
    q_rms, n_rms, l_rms = prof["rms_levels"]

    print(f"\n==================== {slug.upper()} [{profile_name}] ====================")

    with KernelHarness(c_src, manifest) as kh:
        # 1. Dynamic transfer curve at default knobs (Quiet / Nom / Loud)
        gains: List[float] = []
        thds: List[float] = []
        for r_in in (q_rms, n_rms, l_rms):
            thd, gdb, _ = measure_thd_and_gain(kh, param_meta, None, prof["thd_freq"], r_in)
            gains.append(gdb)
            thds.append(thd)
        dyn_gr = gains[0] - gains[2]
        print(
            f"  Defaults @ {prof['thd_freq']:.0f}Hz | "
            f"Quiet({q_rms:.2f})={gains[0]:+5.1f}dB ({thds[0]:4.1f}% THD) | "
            f"Nom({n_rms:.2f})={gains[1]:+5.1f}dB ({thds[1]:4.1f}% THD) | "
            f"Loud({l_rms:.2f})={gains[2]:+5.1f}dB ({thds[2]:4.1f}% THD) | "
            f"DynComp={dyn_gr:4.1f}dB"
        )

        # 2. Primary drive/comp knob sweep (0 / 25 / 50 / 75 / 100)
        drv_param = find_primary_drive_param(manifest)
        if drv_param:
            print(f"  Sweep '{drv_param}' @ {prof['thd_freq']:.0f}Hz ({prof['thd_rms']:.2f} RMS):")
            for val in (0.0, 0.25, 0.50, 0.75, 1.0):
                thd, gdb, r_out = measure_thd_and_gain(
                    kh, param_meta, {drv_param: val}, prof["thd_freq"], prof["thd_rms"]
                )
                print(
                    f"    {drv_param}={int(val * 100):3d} | THD={thd:5.1f}% | Gain={gdb:+5.1f} dB | outRMS={r_out:.3f}"
                )

        # 3. Small-signal frequency response across profile bands
        eq_override = {drv_param: 0.05} if drv_param in EQ_LOW_DRIVE_PARAMS else None
        fr = measure_freq_response(kh, param_meta, eq_override, prof["eq_freqs"], prof["eq_rms"])
        fr_str = " | ".join(f"{int(f)}Hz={fr[f]:+5.1f}" for f in prof["eq_freqs"])
        print(f"  Small-signal EQ ({prof['eq_rms']:.2f} RMS): {fr_str} dB")

        # 4. Special-case deep checks (Tilt / Harmonic Tremolo)
        if "Tilt" in param_names:
            tilt_freqs = (prof["eq_freqs"][0], 900, prof["eq_freqs"][-1])
            print("  Tilt EQ sweep (0 / 50 / 65 / 100):")
            for t in (0.0, 0.50, 0.65, 1.0):
                ov: Dict[str, float] = {"Tilt": t}
                if "Comp" in param_names:
                    ov["Comp"] = 0.0
                tfr = measure_freq_response(kh, param_meta, ov, tilt_freqs, 0.04)
                print(
                    f"    Tilt={int(t * 100):3d} | "
                    + " | ".join(f"{int(f)}Hz={tfr[f]:+5.1f}" for f in tilt_freqs)
                    + " dB"
                )

        if slug == "harmtrm":
            lo_f = 55.0 if profile_name == "electronic" else 90.0
            hi_f = 2500.0 if profile_name == "electronic" else 1800.0
            d_lo, g_lo, _, e_lo = measure_trem_envelope(
                kh, param_meta, {"Mode": 0.0, "Depth": 0.70, "Spread": 0.0}, lo_f, n_rms
            )
            d_hi, g_hi, _, e_hi = measure_trem_envelope(
                kh, param_meta, {"Mode": 0.0, "Depth": 0.70, "Spread": 0.0}, hi_f, n_rms
            )
            if e_lo and e_hi:
                m1 = sum(e_lo) / len(e_lo)
                m2 = sum(e_hi) / len(e_hi)
                xcorr = sum((a - m1) * (b - m2) for a, b in zip(e_lo, e_hi)) / max(
                    math.sqrt(sum((a - m1) ** 2 for a in e_lo) * sum((b - m2) ** 2 for b in e_hi)),
                    1e-12,
                )
            else:
                xcorr = 0.0
            print(
                f"  HARM Depth=70 | {int(lo_f)}Hz={d_lo:4.1f}dB ({g_lo:+4.1f}dB) | "
                f"{int(hi_f)}Hz={d_hi:4.1f}dB ({g_hi:+4.1f}dB) | BandCorr={xcorr:+.2f}"
            )
            d_bq, _, _, _ = measure_trem_envelope(
                kh, param_meta, {"Mode": 0.5, "Depth": 0.70, "Spread": 0.0}, 500.0, q_rms
            )
            d_bl, _, _, _ = measure_trem_envelope(
                kh, param_meta, {"Mode": 0.5, "Depth": 0.70, "Spread": 0.0}, 500.0, l_rms
            )
            d_op, g_op, _, _ = measure_trem_envelope(
                kh, param_meta, {"Mode": 1.0, "Depth": 0.70, "Spread": 0.0}, 500.0, n_rms
            )
            print(
                f"  BIAS Bloom: Quiet={d_bq:4.1f}dB vs Loud={d_bl:4.1f}dB (delta={d_bq - d_bl:+.1f}dB) | "
                f"OPTO Depth=70: {d_op:4.1f}dB (gain={g_op:+4.1f}dB)"
            )

        # 4b. 808 + 909 Drum Tone & Decay Sweeps + Per-Drum Knob Exploration (electronic profile)
        if profile_name == "electronic":
            print("  808/909 Drum Tone & Decay Sweeps (default knobs):")
            for drum_name, variants in get_drum_sweeps():
                parts = []
                for v_label, hit in variants:
                    pk_db, rms_db, cr_d, tail_db = measure_drum_hit(kh, param_meta, hit)
                    parts.append(
                        f"{v_label}: pk={pk_db:+4.1f} rms={rms_db:+4.1f} cr={cr_d:+4.1f} tail={tail_db:+4.1f}dB"
                    )
                print(f"    {drum_name:10s} | " + " ; ".join(parts))

            # Knob exploration across the 4 canonical drums (0 / 50 / 100 for each tonal/dynamics knob)
            explore_knobs = [
                p["name"]
                for p in manifest.get("params", [])
                if p["name"] not in EXPLORE_SKIP_PARAMS
                and not p.get("footswitch_toggle")
                and p.get("q31_default") is None
            ]
            if explore_knobs:
                canon_drums = get_canon_drums()
                print("  Per-Drum Knob Exploration (rms dB at knob 0 -> 50 -> 100, plus [span]):")
                for kname in explore_knobs:
                    cells = []
                    for dlabel, hit in canon_drums:
                        vals = [
                            measure_drum_hit(kh, param_meta, hit, {kname: v})[1]
                            for v in (0.0, 0.5, 1.0)
                        ]
                        span = max(vals) - min(vals)
                        cells.append(f"{dlabel}:{vals[0]:+4.1f}/{vals[1]:+4.1f}/{vals[2]:+4.1f}({span:3.1f})")
                    print(f"    {kname:8s} | " + " | ".join(cells))

        # 5. Isolated 1D + 2D knob interaction matrix (optional --matrix)
        if run_matrix:
            run_knob_matrix(kh, param_meta, target_rms=prof["rms_levels"][1])

        # 6. Aliasing FFT sweep
        if run_aliasing:
            guard = 80.0 if slug in MODULATION_SLUGS else 55.0
            for f0 in prof["alias_freqs"]:
                tot_db, pk_db, pk_hz = measure_aliasing(
                    kh, param_meta, None, f0, prof["alias_amp"], guard_hz=guard
                )
                print(
                    f"  Aliasing (default) @ {f0:6.1f}Hz: Total={tot_db:6.1f} dBc | Worst={pk_db:6.1f} dBc @ {pk_hz:6.0f} Hz"
                )
                if drv_param in ALIAS_DRIVE_PARAMS:
                    tot_d, pk_d, pk_hzd = measure_aliasing(
                        kh, param_meta, {drv_param: 1.0}, f0, prof["alias_amp"], guard_hz=guard
                    )
                    print(
                        f"  Aliasing ({drv_param}=100) @ {f0:6.1f}Hz: Total={tot_d:6.1f} dBc | Worst={pk_d:6.1f} dBc @ {pk_hzd:6.0f} Hz"
                    )


def _lp1_series(xs: Sequence[float], fc: float) -> List[float]:
    a = 1.0 - math.exp(-2.0 * math.pi * fc / SR)
    y = 0.0
    out: List[float] = []
    for x in xs:
        y += a * (x - y)
        out.append(y)
    return out


def _make_matrix_loop(target_rms: float = 0.25, n_samples: int = 22050) -> Tuple[List[float], List[float]]:
    """0.5-second 120 BPM 808 kick + 909 snare/hat + 303 saw loop for fast 1D/2D sweeps."""
    l_out: List[float] = []
    r_out: List[float] = []
    rng = 0x12345678
    for i in range(n_samples):
        t = i / SR
        beat_t = t % 0.5
        kick = 0.55 * math.exp(-beat_t * 9.0) * math.sin(
            2.0 * math.pi * (55.0 + 95.0 * math.exp(-beat_t * 38.0)) * beat_t
        )
        sn_t = (t - 0.25) % 0.5
        rng = (1664525 * rng + 1013904223) & 0xFFFFFFFF
        noise = (rng / 2147483648.0) - 1.0
        snare = 0.35 * math.exp(-sn_t * 18.0) * (
            0.5 * math.sin(2.0 * math.pi * 195.0 * sn_t) + 0.7 * noise
        )
        hat_t = t % 0.125
        hat = 0.14 * math.exp(-hat_t * 55.0) * noise
        step = int(t * 8.0) % 4
        f_acid = (110.0, 165.0, 220.0, 146.8)[step]
        saw = (2.0 * ((t * f_acid) % 1.0) - 1.0) * 0.22 * math.exp(-((t * 8.0) % 1.0) * 3.5)
        l_out.append(kick + snare * 0.95 + hat * 0.8 + saw * 1.05)
        r_out.append(kick + snare * 1.05 + hat * 1.1 + saw * 0.92)
    sc = target_rms / max(rms(l_out), 1e-9)
    return [x * sc for x in l_out], [x * sc for x in r_out]


_MATRIX_OPEN_KNOBS = frozenset({"Tone", "Cut", "Filter", "Focus", "Mix", "Width", "Fltr"})


def _measure_matrix_point(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    dry_l: Sequence[float],
    dry_r: Sequence[float],
    overrides: Dict[str, float],
) -> Dict[str, float]:
    prepare_harness(kh, param_meta, overrides)
    wl: List[float] = []
    wr: List[float] = []
    n = len(dry_l)
    for i in range(0, n, 16):
        bl, br = kh.run_block(list(dry_l[i : i + 16]), list(dry_r[i : i + 16]))
        wl.extend(bl)
        wr.extend(br)
    skip = min(1024, n // 4)
    sl, wl, wr = dry_l[skip:n], wl[skip:n], wr[skip:n]
    dry_rms = rms(sl)
    wet_rms = rms(wl)
    pk = max(max(abs(x) for x in wl), max(abs(x) for x in wr))

    dry_sub = _lp1_series(sl, 120.0)
    wet_sub = _lp1_series(wl, 120.0)
    dry_hi = [a - b for a, b in zip(sl, dry_sub)]
    wet_hi = [a - b for a, b in zip(wl, wet_sub)]
    diff_hi = [a - b for a, b in zip(wet_hi, dry_hi)]
    dest = 100.0 * rms(diff_hi) / max(rms(dry_hi), 1e-9)

    dry_hf = [a - b for a, b in zip(sl, _lp1_series(sl, 4000.0))]
    wet_hf = [a - b for a, b in zip(wl, _lp1_series(wl, 4000.0))]
    hf_db = db(rms(wet_hf) / max(rms(dry_hf), 1e-9))

    mid = [0.5 * (a + b) for a, b in zip(wl, wr)]
    side = [0.5 * (a - b) for a, b in zip(wl, wr)]
    width = 100.0 * rms(side) / max(rms(mid), 1e-9)
    return {
        "gain": db(wet_rms / max(dry_rms, 1e-9)),
        "pk": pk,
        "dest": dest,
        "hf": hf_db,
        "w": width,
    }


def run_knob_matrix(
    kh: KernelHarness,
    param_meta: Dict[str, dict],
    target_rms: float,
) -> None:
    """Isolated 1D sweeps + 2D pairwise interaction grids for the first 4 continuous knobs."""
    cont_knobs = [
        name
        for name, meta in param_meta.items()
        if name not in EXPLORE_SKIP_PARAMS
        and not meta.get("values")
        and not meta.get("lfo_sync")
        and not meta.get("time_sync")
        and not meta.get("curve")
    ]
    knobs = cont_knobs[:4]
    if not knobs:
        return

    base: Dict[str, float] = {}
    for name in knobs:
        base[name] = 1.0 if name in _MATRIX_OPEN_KNOBS else 0.0
    if "Mix" in param_meta:
        base["Mix"] = 1.0
    if "Sag" in param_meta and "Sag" not in knobs:
        base["Sag"] = 0.85

    dry_l, dry_r = _make_matrix_loop(target_rms=target_rms)
    b0 = _measure_matrix_point(kh, param_meta, dry_l, dry_r, base)
    print(
        f"  Matrix Baseline ({', '.join(f'{k}={int(v*100)}%' for k, v in base.items())}): "
        f"gain={b0['gain']:+4.1f}dB | pk={b0['pk']:.2f} | dest={b0['dest']:3.0f}% | >4k={b0['hf']:+4.1f}dB | w={b0['w']:2.0f}%"
    )
    print("  Isolated 1D Sweeps (gain / hi-dest% / >4kHz / width%):")
    for k in knobs:
        parts = []
        for v in (0.0, 0.33, 0.66, 1.0):
            p = dict(base)
            p[k] = v
            r = _measure_matrix_point(kh, param_meta, dry_l, dry_r, p)
            flag = "!" if (abs(r["gain"] - b0["gain"]) > 4.0 or r["pk"] > 1.05) else ""
            parts.append(f"{int(v*100):3d}%:{r['gain']:+4.1f}/{r['dest']:3.0f}%/{r['hf']:+4.1f}/{r['w']:2.0f}w{flag}")
        print(f"    {k:8s} | " + " | ".join(parts))

    pairs: List[Tuple[str, str]] = []
    if len(knobs) >= 2:
        pairs.append((knobs[0], knobs[1]))
    if len(knobs) >= 3:
        pairs.append((knobs[0], knobs[2]))
        pairs.append((knobs[1], knobs[2]))
    if len(knobs) >= 4:
        pairs.append((knobs[0], knobs[3]))
    for ka, kb in pairs:
        print(f"  2D Interaction {ka} x {kb} (gain / hi-dest% / >4kHz):")
        for va in (0.0, 0.5, 1.0):
            cells = []
            for vb in (0.0, 0.5, 1.0):
                p = dict(base)
                p[ka] = va
                p[kb] = vb
                r = _measure_matrix_point(kh, param_meta, dry_l, dry_r, p)
                flag = "!" if (abs(r["gain"] - b0["gain"]) > 4.0 or r["pk"] > 1.05) else ""
                cells.append(f"{int(vb*100):3d}%:{r['gain']:+4.1f}/{r['dest']:3.0f}%/{r['hf']:+4.1f}{flag}")
            print(f"    {ka}={int(va*100):3d}% | " + " | ".join(cells))


def main(argv: Optional[Sequence[str]] = None) -> int:
    ap = argparse.ArgumentParser(
        description="Signal analysis & calibration audit for Zoom MS Plus Faust effects."
    )
    ap.add_argument(
        "--guitar",
        action="store_true",
        help="Run electric guitar calibration profile (pickup levels, 82..3500 Hz, 1319/2637 Hz aliasing).",
    )
    ap.add_argument(
        "--electronic",
        "--808",
        dest="electronic",
        action="store_true",
        help="Run 808+909+303 electronic calibration profile (hot bus levels, 55..12000 Hz, 2637/4186 Hz aliasing).",
    )
    ap.add_argument(
        "--all",
        action="store_true",
        help="Analyze every effect with a generated C kernel in effects/*/gen/.",
    )
    ap.add_argument(
        "--no-aliasing",
        action="store_true",
        help="Skip FFT aliasing measurements.",
    )
    ap.add_argument(
        "--matrix",
        action="store_true",
        help="Run isolated 1D knob sweeps and 2D pairwise interaction grids (flags >4 dB jumps or >1.05 peaks with '!').",
    )
    ap.add_argument(
        "effects",
        nargs="*",
        help="Effect slugs to analyze (defaults to representative effects for the selected profile).",
    )
    args = ap.parse_args(argv)

    if args.all and args.effects:
        ap.error("--all cannot be combined with explicit effect slugs.")

    selected_profiles: List[str] = []
    if args.guitar:
        selected_profiles.append("guitar")
    if args.electronic:
        selected_profiles.append("electronic")
    if not selected_profiles:
        selected_profiles = ["guitar", "electronic"]

    all_slugs = discover_effects() if args.all else []
    if args.all and not all_slugs:
        print("ERROR: No generated effects found under effects/*/gen/.", file=sys.stderr)
        return 1

    had_error = False
    for pname in selected_profiles:
        prof = PROFILES[pname]
        print("\n####################################################################")
        print(f"# PROFILE: {prof['label']}")
        print("####################################################################")
        if args.all:
            slugs = all_slugs
        elif args.effects:
            slugs = args.effects
        else:
            slugs = prof["default_effects"]

        for slug in slugs:
            try:
                analyze_effect(
                    slug,
                    pname,
                    run_aliasing=not args.no_aliasing,
                    run_matrix=args.matrix,
                )
            except (FileNotFoundError, RuntimeError, ValueError) as exc:
                print(f"ERROR [{slug}]: {exc}", file=sys.stderr)
                had_error = True

    return 1 if had_error else 0


if __name__ == "__main__":
    raise SystemExit(main())
