#!/usr/bin/env python3
"""tools/check_aliasing.py — Oversampled-reference (1x vs 8x) aliasing & SR-drift checker.

Compiles each Faust `.dsp` directly via `faust -lang c` against test-time `-I`
built-in overrides (`platform.lib`, `noises.lib`, `zoom.lib`) into a native
multi-rate DLL (`tests.c_harness.compile_c_to_dll`), and performs two checks:

1. **1x-vs-2x Sample-Rate Invariance (`SR_DRIFT`)**:
   - Runs a low-frequency two-tone signal (180 Hz + 430 Hz) at 1x (44.1 kHz)
     and 2x (88.2 kHz, sinc-decimated to 44.1 kHz) and checks that the
     steady-state 40..4000 Hz spectrum matches within `--max-sr-drift` (-20 dB),
     catching unscaled sample-rate-dependent magic numbers.

2. **1x-vs-8x Reference Chirp Aliasing**:
   - Runs a 1.5 s sine chirp (1 kHz -> 8 kHz) at 1x (44.1 kHz) and 8x (352.8 kHz,
     filtered by a 1025-tap Blackman-Harris sinc LPF at `fc = 20 kHz` and decimated 8:1),
     measuring excess Nyquist-folded ridge energy `max(0, P_1x - P_8x)` (`>= 500 Hz`).

Usage:
  python tools/check_aliasing.py                     # all effects
  python tools/check_aliasing.py baddesk rotsaw      # specific slugs
  python tools/check_aliasing.py --heavy             # also test 85% drive
  python tools/check_aliasing.py --threshold -40     # fail if > -40 dB
"""

from __future__ import annotations

import argparse
import array
import cmath
import ctypes
import hashlib
import math
import os
import re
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
CHIRP_SAMPLES = 66150  # 1.5 s sweep
WARMUP_SAMPLES = 2048
DRIFT_SAMPLES = 16384
FIR_HALF_BASE = 64
AMP = 0.34  # ~0.24 RMS nominal Zoom bus level
N_FFT = 1024
HOP = 512

OVERRIDE_DIR = ROOT / ".zig-cache" / "faust_aliasing_overrides"

_INTENTIONAL_ALIAS_RE = re.compile(
    r'^\s*declare\s+zd2_intentional_aliasing\s+"(true|yes|1)"\s*;',
    re.MULTILINE | re.IGNORECASE,
)


def has_intentional_aliasing_decl(dsp_path: Path) -> bool:
    """Return True if a `.dsp` file declares `declare zd2_intentional_aliasing "true";`."""
    if not dsp_path.is_file():
        return False
    return bool(_INTENTIONAL_ALIAS_RE.search(dsp_path.read_text(encoding="utf-8", errors="ignore")))
DRIVE_KNOB_NAMES = ("Dist", "Drive", "Gain", "Fuzz", "Fold", "Trim", "Sat", "Crush")

# Self-contained freestanding math & sh_* intrinsics for Zig `/NOENTRY` DLL builds
# (double-backed transcendentals keep `1 - exp(-2*pi*fc/SR)` accurate up to 352.8 kHz).
_FREESTANDING_MATH_C = r"""
static inline float sh_fabsf(float x) { return (x < 0.0f) ? -x : x; }
static inline float sh_minf(float a, float b) { return (a < b) ? a : b; }
static inline float sh_maxf(float a, float b) { return (a > b) ? a : b; }
static inline float sh_clipf(float x, float lo, float hi) { return sh_minf(sh_maxf(x, lo), hi); }
static inline float sh_rcp(float x) {
    float ax = sh_fabsf(x);
    return ((x < 0.0f) ? -1.0f : 1.0f) / (ax < 1.0e-18f ? 1.0e-18f : ax);
}
static inline float sh_rcp_pos(float d) { return 1.0f / (d > 1.0e-18f ? d : 1.0e-18f); }
static inline float sh_floorf(float x) { int i = (int)x; float f = (float)i; return (f > x) ? (f - 1.0f) : f; }
static inline float sh_ceilf(float x)  { int i = (int)x; float f = (float)i; return (f < x) ? (f + 1.0f) : f; }
static inline float sh_roundf(float x) { return sh_floorf(x + 0.5f); }
static inline float sh_fmodf(float x, float y) { return x - (float)((int)(x * sh_rcp(y))) * y; }
static inline float sh_sqrtf(float x) {
    if (!(x > 1.0e-18f)) return 0.0f;
    union { float f; uint32_t u; } v = { x };
    v.u = 0x5f3759dfu - (v.u >> 1);
    float r = v.f;
    r = r * (1.5f - 0.5f * x * r * r);
    r = r * (1.5f - 0.5f * x * r * r);
    return x * r;
}
static inline float sh_tanhf(float x)  {
    float c = sh_clipf(x, -3.0f, 3.0f), c2 = c * c;
    return c * (27.0f + c2) / (27.0f + 9.0f * c2);
}
static inline float ta_expf(float x) {
    double xd = (double)x;
    if (xd < -80.0) return 0.0f;
    if (xd > 80.0) xd = 80.0;
    double t = xd * 1.4426950408889634;
    int i = (int)(t >= 0.0 ? (t + 0.5) : (t - 0.5));
    double r = (t - (double)i) * 0.6931471805599453;
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666
             + r * (0.041666666666666664 + r * (0.008333333333333333 + r * 0.001388888888888889)))));
    union { uint64_t u; double d; } sc;
    sc.u = (uint64_t)(i + 1023) << 52;
    return (float)(p * sc.d);
}
static inline float ta_logf(float x) {
    if (!(x > 1.0e-37f)) return -85.0f;
    union { double d; uint64_t u; } v;
    v.d = (double)x;
    int e = (int)((v.u >> 52) & 0x7ffu) - 1023;
    v.u = (v.u & 0x000fffffffffffffull) | 0x3ff0000000000000ull;
    double m = v.d;
    if (m > 1.4142135623730951) { m *= 0.5; e += 1; }
    double u = (m - 1.0) / (m + 1.0), u2 = u * u;
    return (float)(2.0 * u * (1.0 + u2 * (0.3333333333333333 + u2 * (0.2 + u2 * 0.14285714285714285)))
                 + (double)e * 0.6931471805599453);
}
static inline float sh_log10f(float x) { return ta_logf(x) * 0.4342944819f; }
static inline float ta_powf(float a, float b) { return (a <= 0.0f) ? 0.0f : ta_expf(b * ta_logf(a)); }
static inline float ta_sinf(float x) {
    double xd = (double)x;
    long long k = (long long)((xd * 0.15915494309189535) + (xd >= 0.0 ? 0.5 : -0.5));
    double r = xd - (double)k * 6.283185307179586;
    if (r > 1.5707963267948966) r = 3.141592653589793 - r;
    else if (r < -1.5707963267948966) r = -3.141592653589793 - r;
    double r2 = r * r;
    return (float)(r * (1.0 - r2 * (0.16666666666666666 - r2 * (0.008333333333333333
             - r2 * (0.0001984126984126984 - r2 * 2.7557319223985893e-6)))));
}
static inline float ta_cosf(float x) { return ta_sinf(x + 1.5707963267948966f); }
static inline float sh_sinf(float x) { return ta_sinf(x); }
static inline float sh_cosf(float x) { return ta_cosf(x); }
static inline float ta_tanf(float x) {
    float c = ta_cosf(x);
    if (c > -1.0e-7f && c < 1.0e-7f) c = (c < 0.0f) ? -1.0e-7f : 1.0e-7f;
    return ta_sinf(x) / c;
}
static inline float sh_atanf(float x) {
    float ax = sh_fabsf(x), z = (ax > 1.0f) ? (1.0f / ax) : ax, z2 = z * z;
    float a = z * (0.9998660f + z2 * (-0.3302995f + z2 * (0.1801410f + z2 * (-0.0851330f + z2 * 0.0208351f))));
    if (ax > 1.0f) a = 1.570796327f - a;
    return (x < 0.0f) ? -a : a;
}
static inline float sh_atan2f(float y, float x) {
    if (x > 0.0f) return sh_atanf(y / x);
    if (x < 0.0f) return sh_atanf(y / x) + ((y >= 0.0f) ? 3.141592653f : -3.141592653f);
    return (y > 0.0f) ? 1.570796327f : ((y < 0.0f) ? -1.570796327f : 0.0f);
}
"""

_C_MATH_SUBS = (
    ("fmaxf", "sh_maxf"), ("fminf", "sh_minf"), ("fabsf", "sh_fabsf"),
    ("expf", "ta_expf"), ("powf", "ta_powf"), ("sqrtf", "sh_sqrtf"),
    ("floorf", "sh_floorf"), ("ceilf", "sh_ceilf"), ("roundf", "sh_roundf"),
    ("fmodf", "sh_fmodf"), ("tanf", "ta_tanf"), ("sinf", "ta_sinf"),
    ("cosf", "ta_cosf"), ("atanf", "sh_atanf"), ("atan2f", "sh_atan2f"),
    ("logf", "ta_logf"), ("log10f", "sh_log10f"), ("tanhf", "sh_tanhf"),
)


def _fft_inplace(a: list[complex]) -> list[complex]:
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
        wlen = cmath.rect(1.0, -2.0 * math.pi / length)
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


_SIGNAL_CACHE: dict[tuple[str, int], ctypes.Array] = {}
_FIR_CACHE: dict[int, ctypes.Array] = {}


def _get_stimulus(kind: str, ovs: int) -> ctypes.Array:
    """Build time-aligned oversampled test signals once per (kind, ovs)."""
    key = (kind, ovs)
    if key in _SIGNAL_CACHE:
        return _SIGNAL_CACHE[key]

    sr = FS * ovs
    n_base = DRIFT_SAMPLES if kind == "drift" else (WARMUP_SAMPLES + CHIRP_SAMPLES)
    total_hi = (n_base + 2 * FIR_HALF_BASE) * ovs
    buf = array.array("f", [0.0]) * total_hi

    if kind == "drift":
        w1 = 2.0 * math.pi * 180.0 / sr
        w2 = 2.0 * math.pi * 430.0 / sr
        for i in range(total_hi):
            buf[i] = 0.20 * math.sin(w1 * i) + 0.14 * math.sin(w2 * i)
    else:
        warm_hi = (WARMUP_SAMPLES + FIR_HALF_BASE) * ovs
        dur = CHIRP_SAMPLES / FS
        rate = (F_END - F_START) / dur
        ph_end0 = 2.0 * math.pi * (F_START * dur + 0.5 * rate * dur * dur)
        for i in range(total_hi):
            if i < warm_hi:
                ph = 2.0 * math.pi * F_START * (i - warm_hi) / sr
            else:
                t = (i - warm_hi) / sr
                if t <= dur:
                    ph = 2.0 * math.pi * (F_START * t + 0.5 * rate * t * t)
                else:
                    ph = ph_end0 + 2.0 * math.pi * F_END * (t - dur)
            buf[i] = AMP * math.sin(ph)

    c_arr = (ctypes.c_float * total_hi).from_buffer(buf)
    c_arr._backing = buf  # type: ignore[attr-defined]
    _SIGNAL_CACHE[key] = c_arr
    return c_arr


def _get_sinc_fir(ovs: int) -> ctypes.Array:
    """Build 4-term Blackman-Harris windowed-sinc 20 kHz LPF taps once per ovs."""
    if ovs in _FIR_CACHE:
        return _FIR_CACHE[ovs]
    half = FIR_HALF_BASE * ovs
    length = 2 * half + 1
    fc_norm = 20000.0 / (FS * ovs)
    win = _bh_window(length)
    taps = [
        (2.0 * fc_norm if k == 0 else math.sin(2.0 * math.pi * fc_norm * k) / (math.pi * k)) * win[i]
        for i, k in enumerate(range(-half, half + 1))
    ]
    inv = 1.0 / sum(taps)
    buf = array.array("f", (t * inv for t in taps))
    c_arr = (ctypes.c_float * length).from_buffer(buf)
    c_arr._backing = buf  # type: ignore[attr-defined]
    _FIR_CACHE[ovs] = c_arr
    return c_arr


def _setup_faust_overrides() -> None:
    """Write test-time shadow `platform.lib`, `noises.lib`, and `zoom.lib`."""
    (OVERRIDE_DIR / "gen_dsp").mkdir(parents=True, exist_ok=True)

    # 1. Lift Faust's 192 kHz cap on pl.SR / ma.SR
    (OVERRIDE_DIR / "platform.lib").write_text(
        "SR = max(1.0, fconstant(int fSamplingFreq, <math.h>));\n"
        "BS = min(16384.0, max(1.0, fvariable(int count, <math.h>)));\n"
        "tablesize = 1 << 16;\n",
        encoding="utf-8",
    )

    # 2. Zero stochastic noise generators during deterministic chirp/two-tone tests
    (OVERRIDE_DIR / "noises.lib").write_text(
        "randomseed = 0;\n"
        "noise = 0.0;\n"
        "multirandom(N) = par(i, N, 0);\n"
        "multinoise(N) = par(i, N, 0.0);\n"
        "noises(N, i) = 0.0;\n"
        "dnoise(t, sx) = 0.0;\n"
        "lfnoise0(f) = 0.0;\n"
        "lfnoiseN(N, f) = 0.0;\n"
        "lfnoise(f) = 0.0;\n"
        "pink_noise = 0.0;\n"
        "pink_noise_vm(N) = 0.0;\n"
        "gnoise(N) = 0.0;\n"
        "sparse_noise(f) = 0.0;\n"
        "velvet_noise(a, f) = 0.0;\n"
        "colored_noise(N, b) = 0.0;\n",
        encoding="utf-8",
    )

    # 2b. Deterministic non-zero PRNG noise override for stomp loopers (`cdskip`, `stutrtch`)
    # so random SRR/BRR/CIRC-error rolls actually fire when stomped during the chirp.
    stomp_dir = OVERRIDE_DIR / "stomp_overrides"
    stomp_dir.mkdir(parents=True, exist_ok=True)
    (stomp_dir / "noises.lib").write_text(
        "randomseed = 0;\n"
        "noise = ((+(1) ~ _) * 0.61803398875) : (\\(x).(x - floor(x)));\n"
        "multirandom(N) = par(i, N, 0);\n"
        "multinoise(N) = par(i, N, noise);\n"
        "noises(N, i) = noise;\n"
        "dnoise(t, sx) = 0.0;\n"
        "lfnoise0(f) = 0.0;\n"
        "lfnoiseN(N, f) = 0.0;\n"
        "lfnoise(f) = 0.0;\n"
        "pink_noise = 0.0;\n"
        "pink_noise_vm(N) = 0.0;\n"
        "gnoise(N) = 0.0;\n"
        "sparse_noise(f) = 0.0;\n"
        "velvet_noise(a, f) = 0.0;\n"
        "colored_noise(N, b) = 0.0;\n",
        encoding="utf-8",
    )

    # 3. Make zoom.lib fixed-rate helpers SR-relative, widen delay lines for 8x,
    # and periodically stomp `zm_fsw_active` (60 ms live record -> 180 ms held grab)
    # so momentary loopers (`cdskip`, `stutrtch`) capture and glitch live chirp audio.
    zoom_src = (ROOT / "effects" / "zoom.lib").read_text(encoding="utf-8")
    zoom_src = zoom_src.replace(
        "zm_fsw_active = 1.0;",
        "zm_fsw_active = (((+(1) ~ _) % max(1, int(0.24 * ma.SR))) >= int(0.06 * ma.SR));",
    )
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


def _compile_effect_dll(slug: str):
    """Compile `effects/<slug>/<slug>.dsp` into a native multi-SR DLL."""
    eff_dir = ROOT / "effects" / slug
    dsp_path = eff_dir / f"{slug}.dsp"
    dsp_src = dsp_path.read_text("utf-8")
    helper_h = (eff_dir / "helpers.h").read_text("utf-8") if (eff_dir / "helpers.h").is_file() else ""

    cn = f"alias_{slug}"
    is_stomp = "zm_fsw_active" in dsp_src
    h_tag = hashlib.sha256((dsp_src + "\0" + helper_h + ("\0v3s" if is_stomp else "\0v3")).encode("utf-8")).hexdigest()[:12]
    c_path = OVERRIDE_DIR / "gen_dsp" / f"{cn}_{h_tag}.c"

    if not c_path.is_file():
        inc_args = ["-I", str(eff_dir), "-I", str(ROOT / "effects")]
        if is_stomp:
            inc_args += ["-I", str(OVERRIDE_DIR / "stomp_overrides")]
        inc_args += ["-I", str(OVERRIDE_DIR)]
        res = subprocess.run(
            ["faust", "-lang", "c", "-cn", cn, "-o", str(c_path), *inc_args, str(dsp_path)],
            capture_output=True, text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"faust failed on {slug}:\n{res.stderr}")

    raw_c = c_path.read_text("utf-8")

    # Parse UI sliders to normalize `[curve:stock_vol]` Level knobs and locate the primary drive knob
    stock_vol = set(re.findall(r'hslider\(\s*"(?:\[[^\]]+\])?([^"\[]+)[^\"]*\[curve:stock_vol\]', dsp_src))
    parse_f = lambda s: float(re.sub(r"\(\s*FAUSTFLOAT\s*\)", "", s).strip().rstrip("fF"))
    sliders: dict[str, tuple[str, float, float, float, bool]] = {}
    for m in re.finditer(r'addHorizontalSlider\([^,]+,\s*"([^"]+)",\s*&dsp->(\w+),\s*([^,]+),\s*([^,]+),\s*([^,]+),', raw_c):
        clean = re.sub(r"\[[^\]]*\]", "", m.group(1)).strip()
        init_v, min_v, max_v = parse_f(m.group(3)), parse_f(m.group(4)), parse_f(m.group(5))
        is_sv = (clean in stock_vol) or (clean == "Level" and max_v == 100.0 and init_v == 80.0)
        sliders[clean] = (m.group(2), init_v, min_v, max_v, is_sv)

    drive_name = next((n for n in DRIVE_KNOB_NAMES if n in sliders), None)
    overrides = [f"    g_dsp.{fld} = 1.0f;" for fld, *_, is_sv in sliders.values() if is_sv]
    if drive_name:
        dfield, _, dmin, dmax, _ = sliders[drive_name]
        overrides.append(f"    if (heavy) g_dsp.{dfield} = {dmin + 0.85 * (dmax - dmin):.6f}f;")

    faust_c = re.sub(r'#include\s*(?:<(?:math|stdlib)\.h>|"helpers\.h")', "", raw_c)
    for fn_name, repl in _C_MATH_SUBS:
        faust_c = re.sub(rf"\b{fn_name}\b", repl, faust_c)
    for pat in (rf"{cn}\*\s+new{cn}\(\)\s*\{{[^}}]*\}}", rf"void\s+delete{cn}\([^)]*\)\s*\{{[^}}]*\}}"):
        faust_c = re.sub(pat, "", faust_c)
    for pat in (rf"void\s+metadata{cn}\([^)]*\)\s*\{{.*?\n\}}", rf"void\s+buildUserInterface{cn}\([^)]*\)\s*\{{.*?\n\}}"):
        faust_c = re.sub(pat, "", faust_c, flags=re.S)

    overrides_c = "\n".join(overrides)
    max_hi = (WARMUP_SAMPLES + CHIRP_SAMPLES + 2 * FIR_HALF_BASE) * 8

    has_extra_state = "SH_EXTRA_STATE_WORDS" in helper_h
    extra_state_decl = (
        "typedef struct { sh_extra_state_t extra; } _sh_pstate_t;\n"
        "static _sh_pstate_t g_pstate_storage;\n"
        "static _sh_pstate_t *const pstate = &g_pstate_storage;\n"
        if has_extra_state else ""
    )
    extra_state_init = "    sh_extra_state_init(&g_pstate_storage.extra);\n" if has_extra_state else ""

    wrapper = f"""
#include <stddef.h>
#include <stdint.h>
typedef float FAUSTFLOAT;

static uint8_t g_sig0_pool[262144];
static size_t g_sig0_pos = 0;
static inline void *calloc(size_t n, size_t sz) {{
    size_t bytes = (n * sz + 15u) & ~(size_t)15u;
    if (g_sig0_pos + bytes > sizeof(g_sig0_pool)) return (void *)0;
    uint8_t *p = g_sig0_pool + g_sig0_pos;
    g_sig0_pos += bytes;
    for (size_t i = 0; i < bytes; i++) p[i] = 0;
    return (void *)p;
}}
static inline void free(void *p) {{ (void)p; }}

{_FREESTANDING_MATH_C}
{helper_h}
{extra_state_decl}
{faust_c}

static {cn} g_dsp;
static float g_outL[{max_hi}];
static float g_outR[{max_hi}];

__declspec(dllexport) void run_dsp(
    int sr, int ovs, int heavy,
    const float *in_hi, int n_hi,
    const float *fir, int fir_half,
    float *out_base, int n_base
) {{
    g_sig0_pos = 0;
{extra_state_init}    init{cn}(&g_dsp, sr);
{overrides_c}

    FAUSTFLOAT *ins[2], *outs[2];
    for (int pos = 0; pos < n_hi; pos += 4096) {{
        int blk = (n_hi - pos > 4096) ? 4096 : (n_hi - pos);
        ins[0] = (FAUSTFLOAT *)(in_hi + pos);
        ins[1] = (FAUSTFLOAT *)(in_hi + pos);
        outs[0] = g_outL + pos;
        outs[1] = g_outR + pos;
        compute{cn}(&g_dsp, blk, ins, outs);
    }}

    if (ovs == 1) {{
        for (int n = 0; n < n_base; n++) out_base[n] = g_outL[n + {FIR_HALF_BASE}];
    }} else {{
        int taps = 2 * fir_half + 1;
        for (int n = 0; n < n_base; n++) {{
            int center = (n + {FIR_HALF_BASE}) * ovs + fir_half;
            float acc = 0.0f;
            for (int k = 0; k < taps; k++) {{
                int idx = center - k;
                if ((unsigned)idx < (unsigned)n_hi) acc += fir[k] * g_outL[idx];
            }}
            out_base[n] = acc;
        }}
    }}
}}
"""
    lib = compile_c_to_dll(wrapper)
    fn = lib.run_dsp
    fn.argtypes = [
        ctypes.c_int, ctypes.c_int, ctypes.c_int,
        ctypes.POINTER(ctypes.c_float), ctypes.c_int,
        ctypes.POINTER(ctypes.c_float), ctypes.c_int,
        ctypes.POINTER(ctypes.c_float), ctypes.c_int,
    ]
    fn.restype = None
    return fn


def _run(fn, kind: str, ovs: int, heavy: bool) -> list[float]:
    stim = _get_stimulus(kind, ovs)
    n_base = DRIFT_SAMPLES if kind == "drift" else (WARMUP_SAMPLES + CHIRP_SAMPLES)
    fir = _get_sinc_fir(ovs) if ovs > 1 else None
    fir_half = FIR_HALF_BASE * ovs if ovs > 1 else 0
    out = (ctypes.c_float * n_base)()
    fn(FS_INT * ovs, ovs, int(heavy), stim, len(stim), fir, fir_half, out, n_base)
    res = list(out)
    if not all(math.isfinite(v) for v in res):
        raise RuntimeError(f"Non-finite (NaN/Inf) output at {ovs}x ({FS_INT * ovs} Hz, kind={kind}, heavy={heavy})")
    return res


def analyze_1x_vs_8x(y1: list[float], y8: list[float], win: list[float]) -> tuple[float, float, float]:
    """Compare 1x chirp output against sinc-decimated 8x reference along folded-alias ridges."""
    c1 = y1[WARMUP_SAMPLES : WARMUP_SAMPLES + CHIRP_SAMPLES]
    c8 = y8[WARMUP_SAMPLES : WARMUP_SAMPLES + CHIRP_SAMPLES]
    rate = (F_END - F_START) / (CHIRP_SAMPLES / FS)
    bin_hz = FS / N_FFT
    n_bins = N_FFT // 2 + 1
    harm_guard, alias_half = 10, 3

    frame_ratios: list[tuple[float, float]] = []
    for start in range(0, min(len(c1), len(c8)) - N_FFT, HOP):
        f0 = F_START + rate * ((start + 0.5 * N_FFT) / FS)
        if f0 < F_START + 200.0 or f0 > F_END - 200.0:
            continue

        b1 = _fft_inplace([complex(c1[start + i] * win[i], 0.0) for i in range(N_FFT)])
        b8 = _fft_inplace([complex(c8[start + i] * win[i], 0.0) for i in range(N_FFT)])
        p1 = [b1[k].real * b1[k].real + b1[k].imag * b1[k].imag for k in range(n_bins)]
        p8 = [b8[k].real * b8[k].real + b8[k].imag * b8[k].imag for k in range(n_bins)]

        harm_bins: set[int] = set()
        sig_p = 0.0
        for k in range(1, 22):
            if k * f0 >= 0.5 * FS - 150.0:
                break
            cb = int(round(k * f0 / bin_hz))
            harm_bins.update(range(max(3, cb - harm_guard), min(n_bins - 1, cb + harm_guard) + 1))
            sig_p += sum(p1[max(3, cb - 3) : min(n_bins - 1, cb + 3) + 1])
        if sig_p < 1e-12:
            continue

        alias_centers: list[int] = []
        for k in range(2, 16):
            fk = k * f0
            if fk <= 0.5 * FS + 150.0:
                continue
            f_mod = fk % FS
            ff = FS - f_mod if f_mod > 0.5 * FS else f_mod
            if 500.0 <= ff <= 19500.0:
                cb = int(round(ff / bin_hz))
                if cb not in harm_bins and all(abs(cb - p) > 2 * alias_half for p in alias_centers):
                    alias_centers.append(cb)
        if not alias_centers:
            continue

        all_ab = {
            b for cb in alias_centers
            for b in range(max(3, cb - alias_half - 1), min(n_bins - 1, cb + alias_half + 1) + 1)
        }
        dp = [max(0.0, p1[b] - p8[b]) for b in range(n_bins)]
        alias_p = 0.0
        for cb in alias_centers:
            neigh = [
                dp[b] for d in range(5, 15) for b in (cb - d, cb + d)
                if 4 <= b < n_bins - 2 and b not in harm_bins and b not in all_ab
            ]
            floor = statistics.median(neigh) if neigh else 0.0
            for b in range(max(3, cb - alias_half), min(n_bins - 1, cb + alias_half) + 1):
                if dp[b] > 2.0 * floor:
                    alias_p += dp[b] - 2.0 * floor

        frame_ratios.append((10.0 * math.log10(max(alias_p, 1e-18) / sig_p), f0))

    if not frame_ratios:
        return (-99.0, -99.0, 0.0)
    mean_lin = sum(10.0 ** (db / 10.0) for db, _ in frame_ratios) / len(frame_ratios)
    peak_db, peak_f0 = max(frame_ratios, key=lambda x: x[0])
    return (10.0 * math.log10(max(mean_lin, 1e-18)), peak_db, peak_f0)


def measure_sr_drift_db(fn, heavy: bool) -> float:
    """Measure steady-state 1x vs 2x spectral drift (dB) across 40..4000 Hz."""
    y1 = _run(fn, "drift", 1, heavy)[-4096:]
    y2 = _run(fn, "drift", 2, heavy)[-4096:]
    win = _bh_window(4096)
    f1 = _fft_inplace([complex(y1[i] * win[i], 0.0) for i in range(4096)])
    f2 = _fft_inplace([complex(y2[i] * win[i], 0.0) for i in range(4096)])
    m1 = [abs(f1[k]) for k in range(4, 372)]
    m2 = [abs(f2[k]) for k in range(4, 372)]
    tot1 = sum(v * v for v in m1)
    if tot1 < 1e-12:
        return -99.0
    diff = sum((a - b) ** 2 for a, b in zip(m1, m2))
    return 10.0 * math.log10(max(diff, 1e-18) / tot1)


def measure_effect(fn, win: list[float], heavy: bool) -> tuple[float, float, float, float]:
    drift_db = measure_sr_drift_db(fn, heavy)
    mean_db, peak_db, peak_f0 = analyze_1x_vs_8x(_run(fn, "chirp", 1, heavy), _run(fn, "chirp", 8, heavy), win)
    return drift_db, mean_db, peak_db, peak_f0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="1x-vs-8x oversampled-reference aliasing & SR-drift checker")
    ap.add_argument("slugs", nargs="*", help="Effect slugs to test (default: all Faust effects)")
    ap.add_argument("--heavy", action="store_true", help="Also run with primary drive knob at 85%%")
    ap.add_argument("--intentional", action="store_true", help="Treat all tested effects as intentional-aliasing (overrides .dsp declaration)")
    ap.add_argument("--threshold", type=float, default=-40.0, help="Max mean alias/sig dB for clean effects (default: -40)")
    ap.add_argument("--min-intentional-alias", type=float, default=-40.0, help="Min mean alias/sig dB required for intentional-aliasing effects (default: -40)")
    ap.add_argument("--max-sr-drift", type=float, default=-20.0, help="Max 1x-vs-2x SR drift in dB (default: -20)")
    ap.add_argument("--no-sr-drift", action="store_true", help="Report SR_DRIFT without failing exit status")
    args = ap.parse_args(argv)

    _setup_faust_overrides()
    slugs = args.slugs or sorted(
        d.name for d in (ROOT / "effects").iterdir()
        if d.is_dir() and (d / "gen" / "manifest.json").is_file() and (d / f"{d.name}.dsp").is_file()
    )
    win = _bh_window(N_FFT)

    hdr = f"{'Effect':<11s} | {'1x/2x Drift':>11s} | {'Mean (1x-8x)':>12s} | {'Peak (1x-8x)':>17s}"
    if args.heavy:
        hdr += f" | {'Mean (85%)':>10s} | {'Peak (85%)':>17s}"
    hdr += " | Status"
    print(hdr)
    print("-" * len(hdr))

    alias_failures: list[str] = []
    too_clean_failures: list[str] = []
    drift_failures: list[str] = []

    for slug in slugs:
        fn = _compile_effect_dll(slug)
        d0, m0, p0, f0 = measure_effect(fn, win, heavy=False)
        hvy = measure_effect(fn, win, heavy=True) if args.heavy else None

        worst_mean = max(m0, hvy[1]) if hvy else m0
        worst_drift = max(d0, hvy[0]) if hvy else d0

        statuses: list[str] = []
        is_intentional = args.intentional or has_intentional_aliasing_decl(ROOT / "effects" / slug / f"{slug}.dsp")
        if is_intentional:
            if worst_mean >= args.min_intentional_alias:
                statuses.append("INTENTIONAL")
            else:
                statuses.append("TOO_CLEAN")
                too_clean_failures.append(slug)
        else:
            if worst_drift > args.max_sr_drift:
                statuses.append("SR_DRIFT")
                if not args.no_sr_drift:
                    drift_failures.append(slug)
            if worst_mean <= args.threshold:
                statuses.append("CLEAN")
            else:
                statuses.append("WARN" if worst_mean <= args.threshold + 5.0 else "ALIAS")
                alias_failures.append(slug)

        row = f"{slug:<11s} | {d0:+8.1f} dB | {m0:+9.1f} dB | {p0:+6.1f} dB @{f0/1000:4.1f}k"
        if hvy:
            row += f" | {hvy[1]:+7.1f} dB | {hvy[2]:+6.1f} dB @{hvy[3]/1000:4.1f}k"
        print(f"{row} | {'+'.join(statuses)}", flush=True)

    if drift_failures:
        print(f"\nFAIL (SR_DRIFT): {', '.join(drift_failures)} exceeded {args.max_sr_drift:.1f} dB 1x-vs-2x drift.")
    if alias_failures:
        print(f"\nFAIL (ALIAS): {', '.join(alias_failures)} exceeded {args.threshold:.1f} dB.")
    if too_clean_failures:
        print(f"\nFAIL (TOO_CLEAN): {', '.join(too_clean_failures)} fell below {args.min_intentional_alias:.1f} dB minimum intentional aliasing.")
    if drift_failures or alias_failures or too_clean_failures:
        return 1

    print(
        f"\nPASS: clean effects <= {args.threshold:.1f} dB aliasing and <= {args.max_sr_drift:.1f} dB SR drift; "
        f"intentional effects >= {args.min_intentional_alias:.1f} dB aliasing."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
