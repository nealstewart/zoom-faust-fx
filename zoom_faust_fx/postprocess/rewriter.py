"""
tools/faust2zd2_pkg/rewriter.py — Bare-metal C674x call-free math header (`_rcpsp`, `_rsqrsp`,
Padé/parabolic approximations) and C expression rewriter (`a / b` -> `sh_fdiv(a, b)`,
32-bit float literal enforcement).
"""

from __future__ import annotations

import math
import re
from typing import Optional

from tree_sitter import Node

from .c_ast import (
    CTypeEnv,
    Edit,
    apply_edits,
    find_nodes,
    node_text,
    parse_c,
    unwrap_parens,
)
from .models import strip_c_comments

# ============================================================================
# Bare-Metal C674x Call-Free Math Header (0 CALLs, 0 B14, _rcpsp / _rsqrsp)
# ============================================================================

C674X_FAUST_HEADER = r"""/* ============================================================================
 * Bare-Metal TI TMS320C674x Call-Free Math & Reciprocal Intrinsics for FAUST
 * (Guarantees 0 CALL instructions and 0 B14 global references in cl6x output)
 * ============================================================================ */
#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_rcp)
#pragma FUNC_ALWAYS_INLINE(sh_rcp_pos)
#pragma FUNC_ALWAYS_INLINE(sh_fdiv)
#pragma FUNC_ALWAYS_INLINE(sh_fabsf)
#pragma FUNC_ALWAYS_INLINE(sh_floorf)
#pragma FUNC_ALWAYS_INLINE(sh_fmodf)
#pragma FUNC_ALWAYS_INLINE(sh_sqrtf)
#pragma FUNC_ALWAYS_INLINE(sh_sinf)
#pragma FUNC_ALWAYS_INLINE(sh_cosf)
#pragma FUNC_ALWAYS_INLINE(sh_tanf)
#pragma FUNC_ALWAYS_INLINE(sh_tanhf)
#pragma FUNC_ALWAYS_INLINE(sh_expf)
#pragma FUNC_ALWAYS_INLINE(sh_exp2f)
#pragma FUNC_ALWAYS_INLINE(sh_floor_log2f)
#pragma FUNC_ALWAYS_INLINE(sh_exp2_floor_log2f)
#pragma FUNC_ALWAYS_INLINE(sh_logf)
#pragma FUNC_ALWAYS_INLINE(sh_powf)
#pragma FUNC_ALWAYS_INLINE(sh_minf)
#pragma FUNC_ALWAYS_INLINE(sh_maxf)
#pragma FUNC_ALWAYS_INLINE(sh_clipf)
#pragma FUNC_ALWAYS_INLINE(sh_ceilf)
#pragma FUNC_ALWAYS_INLINE(sh_roundf)
#pragma FUNC_ALWAYS_INLINE(sh_signf)
#pragma FUNC_ALWAYS_INLINE(sh_atanf)
#pragma FUNC_ALWAYS_INLINE(sh_atan2f)
#pragma FUNC_ALWAYS_INLINE(sh_asinf)
#pragma FUNC_ALWAYS_INLINE(sh_acosf)
#pragma FUNC_ALWAYS_INLINE(sh_sinhf)
#pragma FUNC_ALWAYS_INLINE(sh_coshf)
#pragma FUNC_ALWAYS_INLINE(sh_log2f)
#pragma FUNC_ALWAYS_INLINE(sh_log10f)
#pragma FUNC_ALWAYS_INLINE(sh_dread_3)
#pragma FUNC_ALWAYS_INLINE(sh_dread_2)
#pragma FUNC_ALWAYS_INLINE(sh_dread_1)
#pragma FUNC_ALWAYS_INLINE(sh_dread_1_fast)
#pragma FUNC_ALWAYS_INLINE(sh_dread_i)
#pragma FUNC_ALWAYS_INLINE(faustmaxi)
#pragma FUNC_ALWAYS_INLINE(faustmini)
#pragma FUNC_ALWAYS_INLINE(mydsp_faustpower2_f)
#pragma FUNC_ALWAYS_INLINE(mydsp_faustpower3_f)
#pragma FUNC_ALWAYS_INLINE(mydsp_faustpower4_f)
#pragma FUNC_ALWAYS_INLINE(sh_phase_u32)
#endif

#ifndef SH_DELAY_LEN
#define SH_DELAY_LEN  1024u
#define SH_DELAY_MASK 1023u
#endif

/* Fractional 4-point (3rd-order) cubic Lagrange delay reader (`de.fdelay3` in stdfaust.lib/delays.lib) */
static inline float sh_dread_3(const float * restrict buf, uint32_t wpos, float d)
{
    float d_off = d - 0.99999f;
    if (d_off < 0.0f) d_off = 0.0f;
    else if (d_off > (float)(SH_DELAY_LEN - 4u)) d_off = (float)(SH_DELAY_LEN - 4u);
    int n = (int)d_off;
    float fd = 1.0f + d_off - (float)n;
    float fdm1 = fd - 1.0f;
    float fdm2 = fd - 2.0f;
    float fdm3 = fd - 3.0f;
    uint32_t i0 = (wpos - (uint32_t)n) & SH_DELAY_MASK;
    uint32_t i1 = (i0 - 1u) & SH_DELAY_MASK;
    uint32_t i2 = (i0 - 2u) & SH_DELAY_MASK;
    uint32_t i3 = (i0 - 3u) & SH_DELAY_MASK;
    float c0 = -fdm1 * fdm2 * fdm3 * 0.16666667f;
    float c1 =  fd   * fdm2 * fdm3 * 0.5f;
    float c2 = -fd   * fdm1 * fdm3 * 0.5f;
    float c3 =  fd   * fdm1 * fdm2 * 0.16666667f;
    return buf[i0] * c0 + buf[i1] * c1 + buf[i2] * c2 + buf[i3] * c3;
}

/* Fractional 3-point (2nd-order) quadratic Lagrange delay reader (`de.fdelay2` in stdfaust.lib/delays.lib) */
static inline float sh_dread_2(const float * restrict buf, uint32_t wpos, float d)
{
    float d_off = d - 0.49999f;
    if (d_off < 0.0f) d_off = 0.0f;
    else if (d_off > (float)(SH_DELAY_LEN - 4u)) d_off = (float)(SH_DELAY_LEN - 4u);
    int n = (int)d_off;
    float fd = 0.5f + d_off - (float)n;
    float fdm1 = fd - 1.0f;
    float fdm2 = fd - 2.0f;
    uint32_t i0 = (wpos - (uint32_t)n) & SH_DELAY_MASK;
    uint32_t i1 = (i0 - 1u) & SH_DELAY_MASK;
    uint32_t i2 = (i0 - 2u) & SH_DELAY_MASK;
    float c0 =  0.5f * fdm1 * fdm2;
    float c1 = -fd   * fdm2;
    float c2 =  0.5f * fd   * fdm1;
    return buf[i0] * c0 + buf[i1] * c1 + buf[i2] * c2;
}

/* Fractional 2-point (1st-order) linear Lagrange delay reader (`de.fdelay` / `de.fdelay1` in stdfaust.lib/delays.lib) */
static inline float sh_dread_1(const float * restrict buf, uint32_t wpos, float d)
{
    if (d < 0.0f) d = 0.0f;
    else if (d > (float)(SH_DELAY_LEN - 4u)) d = (float)(SH_DELAY_LEN - 4u);
    int id = (int)d;
    float f = d - (float)id;
    uint32_t i0 = (wpos - (uint32_t)id) & SH_DELAY_MASK;
    uint32_t i1 = (i0 - 1u) & SH_DELAY_MASK;
    float s0 = buf[i0], s1 = buf[i1];
    return s0 + f * (s1 - s0);
}

/* Statically-bounded 2-point linear delay reader (0 runtime clamps; memory-safe via SH_DELAY_MASK) */
static inline float sh_dread_1_fast(const float * restrict buf, uint32_t wpos, float d)
{
    int id = (int)d;
    float f = d - (float)id;
    uint32_t i0 = (wpos - (uint32_t)id) & SH_DELAY_MASK;
    uint32_t i1 = (i0 - 1u) & SH_DELAY_MASK;
    float s0 = buf[i0], s1 = buf[i1];
    return s0 + f * (s1 - s0);
}

/* Integer delay tap reader on a power-of-two ring buffer (`de.delay` in stdfaust.lib/delays.lib) */
static inline float sh_dread_i(const float * restrict buf, uint32_t wpos, float d)
{
    int id = (int)(d + 0.5f);
    if (id < 0) id = 0;
    else if (id > (int)SH_DELAY_MASK) id = (int)SH_DELAY_MASK;
    return buf[(wpos - (uint32_t)id) & SH_DELAY_MASK];
}

/* Single-cycle C674x RCPSP instruction + 1 Newton-Raphson step (~16-bit audio precision) */
static inline float sh_rcp(float x)
{
#if defined(__TI_COMPILER_VERSION__) && !defined(__clang__)
    float ax = _fabsf(x);
#else
    float ax = (x < 0.0f) ? -x : x;
#endif
    float s  = (x < 0.0f) ? -1.0f : 1.0f;
    if (ax < 1.0e-18f) ax = 1.0e-18f;
#ifdef __TI_COMPILER_VERSION__
    float r = _rcpsp(ax);
    r = r * (2.0f - ax * r);
    return s * r;
#else
    return (s * 1.0f) / ax;
#endif
}

/* Fast positive-denominator reciprocal (`den > 0`, e.g. `27 + 9*x^2` in tanh) */
static inline float sh_rcp_pos(float den)
{
    if (!(den > 1.0e-18f)) den = 1.0e-18f;
#ifdef __TI_COMPILER_VERSION__
    float r = _rcpsp(den);
    return r * (2.0f - den * r);
#else
    return 1.0f / den;
#endif
}

static inline float sh_fdiv(float num, float den)
{
    return num * sh_rcp(den);
}

static inline float sh_fabsf(float x)
{
#if defined(__TI_COMPILER_VERSION__) && !defined(__clang__)
    return _fabsf(x);
#else
    return (x < 0.0f) ? -x : x;
#endif
}

static inline float sh_minf(float a, float b)
{
    return (a < b) ? a : b;
}

static inline float sh_maxf(float a, float b)
{
    return (a > b) ? a : b;
}

static inline float sh_clipf(float x, float lo, float hi)
{
    float t = (x < lo) ? lo : x;
    return (t > hi) ? hi : t;
}

static inline float sh_floorf(float x)
{
    int i = (int)x;
    float fi = (float)i;
    return (fi > x) ? (fi - 1.0f) : fi;
}

static inline float sh_ceilf(float x)
{
    int i = (int)x;
    float fi = (float)i;
    return (fi < x) ? (fi + 1.0f) : fi;
}

static inline float sh_roundf(float x)
{
    return sh_floorf(x + 0.5f);
}

static inline float sh_signf(float x)
{
    return (x > 0.0f) ? 1.0f : ((x < 0.0f) ? -1.0f : 0.0f);
}

static inline float sh_fmodf(float x, float y)
{
    float q = x * sh_rcp(y);
    int iq = (int)q;
    return x - ((float)iq) * y;
}

static inline float sh_sqrtf(float x)
{
    if (!(x > 1.0e-18f)) return 0.0f;
#ifdef __TI_COMPILER_VERSION__
    float rs = _rsqrsp(x);
    rs = rs * (1.5f - 0.5f * x * rs * rs);
    rs = rs * (1.5f - 0.5f * x * rs * rs);
    return x * rs;
#else
    union { float f; uint32_t u; } v;
    v.f = x;
    v.u = 0x5f3759dfu - (v.u >> 1);
    float rs = v.f;
    rs = rs * (1.5f - 0.5f * x * rs * rs);
    rs = rs * (1.5f - 0.5f * x * rs * rs);
    return x * rs;
#endif
}

/* Parabolic sine approximation on radians x (<0.08% THD, 0 CALLs) */
static inline float sh_sinf(float x)
{
    float p = x * 0.318309886f;
    float half = (p + 1.0f) * 0.5f;
    int ih = (int)half;
    float fh = (float)ih;
    if (fh > half) fh -= 1.0f;
    float u = (half - fh) * 2.0f - 1.0f;
    float au = (u < 0.0f) ? -u : u;
    float y = 4.0f * u * (1.0f - au);
    float ay = (y < 0.0f) ? -y : y;
    return y + 0.225f * (y * ay - y);
}

static inline float sh_cosf(float x)
{
    return sh_sinf(x + 1.570796327f);
}

/* Padé [3/2] tangent approximation on [0, pi/2.2] for audio filter design */
static inline float sh_tanf(float x)
{
    float c = sh_clipf(x, -1.42f, 1.42f);
    float c2 = c * c;
    return c * (15.0f - c2) * sh_rcp(15.0f - 6.0f * c2);
}

/* Padé [3/2] rational tanh saturator (denominator 27 + 9*c2 >= 27.0f > 0) */
static inline float sh_tanhf(float x)
{
    float c = sh_clipf(x, -3.0f, 3.0f);
    float c2 = c * c;
    return c * (27.0f + c2) * sh_rcp_pos(27.0f + 9.0f * c2);
}

/* Fast IEEE-754 + cubic polynomial expf(x) */
static inline float sh_expf(float x)
{
    float c = sh_clipf(x, -20.0f, 20.0f);
    float t = c * 1.44269504f;
    int i = (int)t;
    float fi = (float)i;
    if (fi > t) { i -= 1; fi -= 1.0f; }
    float f = t - fi;
    float p = 1.0f + f * (0.6931472f + f * (0.2402265f + f * 0.0555041f));
    union { uint32_t u; float f; } scale;
    scale.u = (uint32_t)((i + 127) << 23);
    return p * scale.f;
}

/* Fast IEEE-754 + cubic polynomial exp2f(x) = 2^x (avoids sh_logf(2.0f) in pow(2.0f, x)) */
static inline float sh_exp2f(float x)
{
    float t = sh_clipf(x, -28.0f, 28.0f);
    int i = (int)t;
    float fi = (float)i;
    if (fi > t) { i -= 1; fi -= 1.0f; }
    float f = t - fi;
    float p = 1.0f + f * (0.6931472f + f * (0.2402265f + f * 0.0555041f));
    union { uint32_t u; float f; } scale;
    scale.u = (uint32_t)((i + 127) << 23);
    return p * scale.f;
}

/* Exact floor(log2(x)) for x > 0 via IEEE-754 biased exponent extraction (0 transcendentals) */
static inline float sh_floor_log2f(float x)
{
    if (!(x > 1.0e-18f)) return -60.0f;
    union { float f; uint32_t u; } v;
    v.f = x;
    int exp2 = (int)((v.u >> 23) & 0xFFu) - 127;
    return (float)exp2;
}

/* Exact 2^(floor(log2(x))) for x > 0 via IEEE-754 exponent bit-mask (1 bitwise AND, 0 calls) */
static inline float sh_exp2_floor_log2f(float x)
{
    if (!(x > 1.0e-18f)) return 1.0e-18f;
    union { float f; uint32_t u; } v;
    v.f = x;
    v.u &= 0x7F800000u;
    return v.f;
}

/* Fast IEEE-754 exponent extraction + Padé logf(x) */
static inline float sh_logf(float x)
{
    if (!(x > 1.0e-18f)) return -41.4f;
    union { float f; uint32_t u; } v;
    v.f = x;
    int exp2 = (int)((v.u >> 23) & 0xFFu) - 127;
    v.u = (v.u & 0x007FFFFFu) | 0x3F800000u;
    float m = v.f;
    float z = (m - 1.0f) * sh_rcp(m + 1.0f);
    float z2 = z * z;
    float ln_m = 2.0f * z * (1.0f + z2 * (0.3333333f + z2 * 0.2f));
    return ((float)exp2) * 0.69314718f + ln_m;
}

static inline float sh_powf(float base, float exponent)
{
    if (!(base > 1.0e-18f)) return 0.0f;
    return sh_expf(exponent * sh_logf(base));
}

static inline float sh_log2f(float x)
{
    return 1.44269504f * sh_logf(x);
}

static inline float sh_log10f(float x)
{
    return 0.43429448f * sh_logf(x);
}

/* Full-range rational arctangent approximation (< 0.0015 rad error, 0 CALLs) */
static inline float sh_atanf(float x)
{
    float s = (x < 0.0f) ? -1.0f : 1.0f;
    float a = (x < 0.0f) ? -x : x;
    int inv = (a > 1.0f) ? 1 : 0;
    float z = inv ? sh_rcp_pos(a) : a;
    float z2 = z * z;
    float r = z * (0.9998660f + z2 * (-0.3302995f + z2 * (0.1801410f + z2 * (-0.0851330f + 0.0208351f * z2))));
    float ang = inv ? (1.57079633f - r) : r;
    return s * ang;
}

static inline float sh_atan2f(float y, float x)
{
    if (x > 0.0f) return sh_atanf(y * sh_rcp_pos(x));
    if (x < 0.0f) {
        float r = sh_atanf(y * sh_rcp(x));
        return (y >= 0.0f) ? (r + 3.14159265f) : (r - 3.14159265f);
    }
    return (y > 0.0f) ? 1.57079633f : ((y < 0.0f) ? -1.57079633f : 0.0f);
}

static inline float sh_asinf(float x)
{
    float c = sh_clipf(x, -0.999999f, 0.999999f);
    return sh_atanf(c * sh_rcp_pos(sh_sqrtf(1.0f - c * c)));
}

static inline float sh_acosf(float x)
{
    return 1.57079633f - sh_asinf(x);
}

static inline float sh_sinhf(float x)
{
    float e = sh_expf(x);
    return 0.5f * (e - sh_rcp_pos(e));
}

static inline float sh_coshf(float x)
{
    float e = sh_expf(x);
    return 0.5f * (e + sh_rcp_pos(e));
}

/* Faust 2.88+ C-backend inline integer & power helpers */
static inline int faust_wrap_add(int a, int b) { return a + b; }
static inline int faust_wrap_sub(int a, int b) { return a - b; }
static inline int faust_wrap_mul(int a, int b) { return a * b; }
static inline int faustmaxi(int a, int b) { return (a > b) ? a : b; }
static inline int faustmini(int a, int b) { return (a < b) ? a : b; }
static inline float mydsp_faustpower2_f(float x) { return x * x; }
static inline float mydsp_faustpower3_f(float x) { return x * x * x; }
static inline float mydsp_faustpower4_f(float x) { float x2 = x * x; return x2 * x2; }
/* Wrap arbitrary phase in cycles into Q32 uint32_t without signed int32_t overflow UB */
static inline uint32_t sh_phase_u32(float cyc)
{
    float f = cyc - sh_floorf(cyc);
    if (!(f >= 0.0f && f < 1.0f)) f = 0.0f;
    return (uint32_t)(int32_t)((f - 0.5f) * 4294967295.0f) + 0x80000000u;
}
"""


MATH_REDIRECTS = {
    "fabsf": "sh_fabsf",
    "fabs": "sh_fabsf",
    "floorf": "sh_floorf",
    "floor": "sh_floorf",
    "ceilf": "sh_ceilf",
    "ceil": "sh_ceilf",
    "roundf": "sh_roundf",
    "round": "sh_roundf",
    "rintf": "sh_roundf",
    "rint": "sh_roundf",
    "fmodf": "sh_fmodf",
    "fmod": "sh_fmodf",
    "sqrtf": "sh_sqrtf",
    "sqrt": "sh_sqrtf",
    "sinf": "sh_sinf",
    "sin": "sh_sinf",
    "cosf": "sh_cosf",
    "cos": "sh_cosf",
    "tanf": "sh_tanf",
    "tan": "sh_tanf",
    "tanhf": "sh_tanhf",
    "tanh": "sh_tanhf",
    "atanf": "sh_atanf",
    "atan": "sh_atanf",
    "atan2f": "sh_atan2f",
    "atan2": "sh_atan2f",
    "asinf": "sh_asinf",
    "asin": "sh_asinf",
    "acosf": "sh_acosf",
    "acos": "sh_acosf",
    "sinhf": "sh_sinhf",
    "sinh": "sh_sinhf",
    "coshf": "sh_coshf",
    "cosh": "sh_coshf",
    "expf": "sh_expf",
    "exp": "sh_expf",
    "logf": "sh_logf",
    "log": "sh_logf",
    "log2f": "sh_log2f",
    "log2": "sh_log2f",
    "log10f": "sh_log10f",
    "log10": "sh_log10f",
    "powf": "sh_powf",
    "pow": "sh_powf",
    "fminf": "sh_minf",
    "fmaxf": "sh_maxf",
    "min": "sh_minf",
    "max": "sh_maxf",
}


def _parse_rw_block(code: str) -> tuple[bytes, Node, bool]:
    """
    Wrap `code` in a dummy function `void _sh_rw(void) {\n<code>\n}` for tree-sitter-c.
    If `code` is a bare expression (no `;` or `{`), append a temporary `;` so it
    parses as a clean `expression_statement`.
    """
    added_semi = ";" not in code and "{" not in code
    inner = f"{code};" if added_semi else code
    src_bytes, tree = parse_c(f"void _sh_rw(void) {{\n{inner}\n}}")
    body = tree.root_node.children[0].child_by_field_name("body")
    assert body is not None
    return src_bytes, body, added_semi


def _unwrap_rw_block(updated: str, added_semi: bool) -> str:
    first_nl = updated.find("\n")
    last_nl = updated.rfind("\n}")
    inner = updated[first_nl + 1 : last_nl]
    if added_semi and inner.endswith(";"):
        inner = inner[:-1]
    return inner


def enforce_float32_literals(code: str) -> str:
    """
    Ensures every floating-point literal in C code (e.g. `1.0`, `0.06`, `1e-5`,
    `3.14159265e+00`) carries a trailing `f` suffix so TI's `cl6x` compiler
    never promotes expressions to 64-bit `double` (`MPYSPDP`/`ADDDP`/`DPSP`)
    and never emits `.const` relocation loads for 64-bit float constants.
    """
    if not code.strip():
        return code
    src_bytes, body, added_semi = _parse_rw_block(code)
    edits: list[Edit] = []

    for ptype in find_nodes(body, "primitive_type"):
        if node_text(ptype, src_bytes) == "double":
            edits.append(Edit(ptype.start_byte, ptype.end_byte, "float"))

    for num in find_nodes(body, "number_literal"):
        txt = node_text(num, src_bytes)
        lower = txt.lower()
        is_hex = lower.startswith("0x")
        has_float = ("." in lower) or (not is_hex and "e" in lower) or (is_hex and "p" in lower)
        if not has_float:
            continue
        if lower.endswith("f"):
            continue
        if lower.endswith(("d", "l")):
            edits.append(Edit(num.start_byte, num.end_byte, txt[:-1] + "f"))
        else:
            edits.append(Edit(num.start_byte, num.end_byte, txt + "f"))

    if not edits:
        return code
    return _unwrap_rw_block(apply_edits(src_bytes, edits), added_semi)


def _has_nested_div(node: Node, src_bytes: bytes) -> bool:
    for sub in find_nodes(node, ("binary_expression", "assignment_expression")):
        op = sub.child_by_field_name("operator")
        if op is not None and node_text(op, src_bytes) in ("/", "/="):
            return True
    return False


def _is_float_two(node: Node, src_bytes: bytes) -> bool:
    u = unwrap_parens(node)
    if u.type != "number_literal":
        return False
    txt = node_text(u, src_bytes).rstrip("fF").strip()
    try:
        return float(txt) == 2.0
    except ValueError:
        return False


def _is_inv_ln2(node: Node, src_bytes: bytes) -> bool:
    u = unwrap_parens(node)
    if u.type != "number_literal":
        return False
    txt = node_text(u, src_bytes).rstrip("fF").strip()
    return txt.startswith("1.442695")


def rewrite_c_divisions_and_math(code: str, type_env: Optional[CTypeEnv] = None) -> str:
    """
    Rewrites all C floating-point division operators `lhs / rhs` into
    `sh_fdiv(lhs, rhs)`, redirects `<math.h>` function identifiers to
    call-free `sh_*` intrinsics, and suffixes all float literals with `f`.
    """
    if not code.strip():
        return code

    cur = code

    # 1. Redirect `<math.h>` calls to call-free `sh_*` intrinsics
    src_bytes, body, added_semi = _parse_rw_block(cur)
    math_edits: list[Edit] = []
    for call in find_nodes(body, "call_expression"):
        fn_node = call.child_by_field_name("function")
        if fn_node is not None and fn_node.type == "identifier":
            fn_name = node_text(fn_node, src_bytes)
            repl = MATH_REDIRECTS.get(fn_name)
            if repl is not None:
                math_edits.append(Edit(fn_node.start_byte, fn_node.end_byte, repl))
    if math_edits:
        cur = _unwrap_rw_block(apply_edits(src_bytes, math_edits), added_semi)

    # 2. Bottom-up AST rewrite of floating-point `/` and `/=` to `sh_fdiv(lhs, rhs)`
    #    (leaves integer/integer divisions untouched).
    if "/" in cur:
        for _ in range(64):
            src_bytes, body, added_semi = _parse_rw_block(cur)
            env = type_env.copy() if type_env is not None else CTypeEnv()
            for decl in find_nodes(body, "declaration"):
                env.register_declaration(decl, src_bytes)

            div_edits: list[Edit] = []
            # Collect bare-identifier denominators of `/` and existing `sh_fdiv(..., id)` calls
            # so the `mydsp_faustpower2_f(id)` reciprocal rewrite ONLY fires when a sibling
            # `sh_fdiv(..., id)` exists for cl6x to CSE with (avoids extra mul latency otherwise).
            sibling_div_ids: set[str] = set()
            for be in find_nodes(body, "binary_expression"):
                b_op = be.child_by_field_name("operator")
                b_rhs = be.child_by_field_name("right")
                if b_op is not None and b_rhs is not None and node_text(b_op, src_bytes) == "/":
                    ru = unwrap_parens(b_rhs)
                    if ru.type == "identifier":
                        sibling_div_ids.add(node_text(ru, src_bytes).strip())
            for ce in find_nodes(body, "call_expression"):
                c_fn = ce.child_by_field_name("function")
                c_args = ce.child_by_field_name("arguments")
                if c_fn is not None and c_args is not None and node_text(c_fn, src_bytes) == "sh_fdiv":
                    c_named = [c for c in c_args.children if c.is_named]
                    if len(c_named) == 2:
                        ru = unwrap_parens(c_named[1])
                        if ru.type == "identifier":
                            sibling_div_ids.add(node_text(ru, src_bytes).strip())

            for assign in find_nodes(body, "assignment_expression"):
                op = assign.child_by_field_name("operator")
                if op is None or node_text(op, src_bytes) != "/=":
                    continue
                lhs = assign.child_by_field_name("left")
                rhs = assign.child_by_field_name("right")
                if lhs is None or rhs is None or _has_nested_div(rhs, src_bytes):
                    continue
                lt = env.infer_expr_type(lhs, src_bytes)
                rt = env.infer_expr_type(rhs, src_bytes)
                if lt in ("int", "uint32_t") and rt in ("int", "uint32_t"):
                    continue
                lhs_txt = node_text(lhs, src_bytes).strip()
                rhs_txt = node_text(rhs, src_bytes).strip()
                div_edits.append(
                    Edit(assign.start_byte, assign.end_byte, f"{lhs_txt} = sh_fdiv({lhs_txt}, {rhs_txt})")
                )

            for bin_expr in find_nodes(body, "binary_expression"):
                op = bin_expr.child_by_field_name("operator")
                if op is None or node_text(op, src_bytes) != "/":
                    continue
                lhs = bin_expr.child_by_field_name("left")
                rhs = bin_expr.child_by_field_name("right")
                if lhs is None or rhs is None:
                    continue
                if _has_nested_div(lhs, src_bytes) or _has_nested_div(rhs, src_bytes):
                    continue
                lt = env.infer_expr_type(lhs, src_bytes)
                rt = env.infer_expr_type(rhs, src_bytes)
                if lt in ("int", "uint32_t") and rt in ("int", "uint32_t"):
                    continue
                lhs_txt = node_text(lhs, src_bytes).strip()
                rhs_txt = node_text(rhs, src_bytes).strip()
                # Peephole: `lhs / mydsp_faustpower2_f(id)` -> `((lhs) * mydsp_faustpower2_f(sh_rcp(id)))`
                # Lets cl6x CSE `sh_rcp(id)` with any sibling `sh_fdiv(..., id)` safely via SSA dataflow.
                rhs_unwrapped = rhs
                while rhs_unwrapped.type == "parenthesized_expression" and rhs_unwrapped.named_child_count == 1:
                    rhs_unwrapped = rhs_unwrapped.named_children[0]
                pow2_id = None
                if rhs_unwrapped.type == "call_expression":
                    fn_node = rhs_unwrapped.child_by_field_name("function")
                    args_node = rhs_unwrapped.child_by_field_name("arguments")
                    if (
                        fn_node is not None
                        and args_node is not None
                        and node_text(fn_node, src_bytes) == "mydsp_faustpower2_f"
                        and args_node.named_child_count == 1
                        and args_node.named_children[0].type == "identifier"
                    ):
                        pow2_id = node_text(args_node.named_children[0], src_bytes).strip()
                if pow2_id is not None and pow2_id in sibling_div_ids:
                    div_edits.append(
                        Edit(
                            bin_expr.start_byte,
                            bin_expr.end_byte,
                            f"(({lhs_txt}) * mydsp_faustpower2_f(sh_rcp({pow2_id})))",
                        )
                    )
                else:
                    div_edits.append(
                        Edit(bin_expr.start_byte, bin_expr.end_byte, f"sh_fdiv({lhs_txt}, {rhs_txt})")
                    )

            if not div_edits:
                break
            cur = _unwrap_rw_block(apply_edits(src_bytes, div_edits), added_semi)

    # 3. Enforce 32-bit float literals and eliminate `double`
    cur = enforce_float32_literals(cur)

    # 4. IEEE-754 exponent extraction peephole optimizations (AST-based):
    #    a) sh_floorf(sh_logf(x) * 1.442695...f) / sh_floorf(sh_log2f(x)) -> sh_floor_log2f(x)
    if "sh_floorf" in cur:
        src_bytes, body, added_semi = _parse_rw_block(cur)
        peep_edits: list[Edit] = []
        for call in find_nodes(body, "call_expression"):
            fn = call.child_by_field_name("function")
            args = call.child_by_field_name("arguments")
            if fn is None or args is None or node_text(fn, src_bytes) != "sh_floorf":
                continue
            named_args = [c for c in args.children if c.is_named]
            if len(named_args) != 1:
                continue
            inner = unwrap_parens(named_args[0])
            if inner.type == "call_expression":
                ifn = inner.child_by_field_name("function")
                iargs = inner.child_by_field_name("arguments")
                if ifn is not None and iargs is not None and node_text(ifn, src_bytes) == "sh_log2f":
                    inamed = [c for c in iargs.children if c.is_named]
                    if len(inamed) == 1:
                        peep_edits.append(
                            Edit(call.start_byte, call.end_byte, f"sh_floor_log2f({node_text(inamed[0], src_bytes).strip()})")
                        )
            elif inner.type == "binary_expression":
                op = inner.child_by_field_name("operator")
                if op is not None and node_text(op, src_bytes) == "*":
                    left = unwrap_parens(inner.child_by_field_name("left"))  # type: ignore[arg-type]
                    right = unwrap_parens(inner.child_by_field_name("right"))  # type: ignore[arg-type]
                    log_node = None
                    if left.type == "call_expression" and _is_inv_ln2(right, src_bytes):
                        log_node = left
                    elif right.type == "call_expression" and _is_inv_ln2(left, src_bytes):
                        log_node = right
                    if log_node is not None:
                        lfn = log_node.child_by_field_name("function")
                        largs = log_node.child_by_field_name("arguments")
                        if lfn is not None and largs is not None and node_text(lfn, src_bytes) == "sh_logf":
                            lnamed = [c for c in largs.children if c.is_named]
                            if len(lnamed) == 1:
                                peep_edits.append(
                                    Edit(call.start_byte, call.end_byte, f"sh_floor_log2f({node_text(lnamed[0], src_bytes).strip()})")
                                )
        if peep_edits:
            cur = _unwrap_rw_block(apply_edits(src_bytes, peep_edits), added_semi)

    #    b) sh_powf(2.0f, sh_floor_log2f(x) +/- k) -> (2^(+/-k) * sh_exp2_floor_log2f(x))
    #       and remaining sh_powf(2.0f, y) -> sh_exp2f(y)
    if "sh_powf" in cur:
        src_bytes, body, added_semi = _parse_rw_block(cur)
        pow_edits: list[Edit] = []
        for call in find_nodes(body, "call_expression"):
            fn = call.child_by_field_name("function")
            args = call.child_by_field_name("arguments")
            if fn is None or args is None or node_text(fn, src_bytes) != "sh_powf":
                continue
            named_args = [c for c in args.children if c.is_named]
            if len(named_args) != 2 or not _is_float_two(named_args[0], src_bytes):
                continue
            exp_node = unwrap_parens(named_args[1])
            replaced = False
            if exp_node.type == "call_expression":
                efn = exp_node.child_by_field_name("function")
                eargs = exp_node.child_by_field_name("arguments")
                if efn is not None and eargs is not None and node_text(efn, src_bytes) == "sh_floor_log2f":
                    enamed = [c for c in eargs.children if c.is_named]
                    if len(enamed) == 1:
                        pow_edits.append(
                            Edit(call.start_byte, call.end_byte, f"sh_exp2_floor_log2f({node_text(enamed[0], src_bytes).strip()})")
                        )
                        replaced = True
            elif exp_node.type == "binary_expression":
                op = exp_node.child_by_field_name("operator")
                if op is not None and node_text(op, src_bytes) in ("+", "-"):
                    left = unwrap_parens(exp_node.child_by_field_name("left"))  # type: ignore[arg-type]
                    right = unwrap_parens(exp_node.child_by_field_name("right"))  # type: ignore[arg-type]
                    if left.type == "call_expression" and right.type == "number_literal":
                        efn = left.child_by_field_name("function")
                        eargs = left.child_by_field_name("arguments")
                        if efn is not None and eargs is not None and node_text(efn, src_bytes) == "sh_floor_log2f":
                            enamed = [c for c in eargs.children if c.is_named]
                            if len(enamed) == 1:
                                val_txt = node_text(right, src_bytes).rstrip("fF").strip()
                                try:
                                    shift = float(val_txt) if node_text(op, src_bytes) == "+" else -float(val_txt)
                                    scale = 2.0 ** shift
                                    pow_edits.append(
                                        Edit(
                                            call.start_byte,
                                            call.end_byte,
                                            f"({scale:.8g}f * sh_exp2_floor_log2f({node_text(enamed[0], src_bytes).strip()}))",
                                        )
                                    )
                                    replaced = True
                                except ValueError:
                                    pass
            if not replaced:
                pow_edits.append(
                    Edit(call.start_byte, call.end_byte, f"sh_exp2f({node_text(named_args[1], src_bytes).strip()})")
                )
        if pow_edits:
            cur = _unwrap_rw_block(apply_edits(src_bytes, pow_edits), added_semi)

    return cur


def _extract_float_literal(node: Node, src: bytes) -> Optional[str]:
    """Return canonical C float literal text if `node` is a pure numeric literal (with optional unary +/-)."""
    n = unwrap_parens(node)
    if n.type == "number_literal":
        txt = node_text(n, src).strip()
        return txt if txt.endswith(("f", "F")) else f"{txt}f"
    if n.type == "unary_expression":
        op = n.child_by_field_name("operator")
        arg = n.child_by_field_name("argument")
        if op is not None and arg is not None and node_text(op, src) in ("+", "-"):
            inner = unwrap_parens(arg)
            if inner.type == "number_literal":
                txt = node_text(inner, src).strip()
                lit = txt if txt.endswith(("f", "F")) else f"{txt}f"
                return f"-{lit}" if node_text(op, src) == "-" else lit
    return None


def collapse_selectn_luts(code: str) -> str:
    """Collapse constant block-rate `ba.selectn` ternary trees into `static const float` LUTs.

    Faust compiles `ba.selectn(N, idx, c0, c1, ...)` into `N - 1` nested ternaries per table.
    When an effect has many format/mode tables on the same bounded `idx` (0..N), dozens of
    nested ternary trees bloat the prologue CFG and can prevent TI `cl6x` from software-
    pipelining the inner audio loop. Replacing pure-constant trees with `static const float`
    arrays indexed by `idx` eliminates all prologue branches with bit-identical results.
    """
    if "?" not in code or "sh_minf" not in code:
        return code

    src_bytes, body, added_semi = _parse_rw_block(code)

    # 1. Identify variables that are ever reassigned/mutated or shadowed/redeclared across scopes.
    mutated: set[str] = set()
    decl_counts: dict[str, int] = {}
    for decl in find_nodes(body, "declaration"):
        for child in decl.children:
            if child.type == "init_declarator":
                d = child.child_by_field_name("declarator")
            elif child.type == "identifier":
                d = child
            else:
                continue
            if d is not None and d.type == "identifier":
                nm = node_text(d, src_bytes).strip()
                decl_counts[nm] = decl_counts.get(nm, 0) + 1
    for nm, cnt in decl_counts.items():
        if cnt > 1:
            mutated.add(nm)
    for assign in find_nodes(body, "assignment_expression"):
        lhs = assign.child_by_field_name("left")
        if lhs is not None and lhs.type == "identifier":
            mutated.add(node_text(lhs, src_bytes).strip())
    for upd in find_nodes(body, "update_expression"):
        arg = upd.child_by_field_name("argument")
        if arg is not None and arg.type == "identifier":
            mutated.add(node_text(arg, src_bytes).strip())

    # 2. Collect provably bounded top-level integer indices `0..N` and pure threshold predicates.
    idx_bounds: dict[str, int] = {}
    pred_map: dict[str, tuple[str, str, int]] = {}

    def _extract_clamped_int_upper(vnode: Node) -> Optional[int]:
        """Match exact AST `(int)(sh_maxf(0.0f, sh_minf(N.0f, expr)))` with no trailing arithmetic."""
        vn = unwrap_parens(vnode)
        if vn.type != "cast_expression":
            return None
        ty = vn.child_by_field_name("type")
        inner = vn.child_by_field_name("value")
        if ty is None or inner is None or node_text(ty, src_bytes).strip() != "int":
            return None
        c1 = unwrap_parens(inner)
        if c1.type != "call_expression":
            return None
        f1 = c1.child_by_field_name("function")
        a1 = c1.child_by_field_name("arguments")
        if f1 is None or a1 is None or node_text(f1, src_bytes).strip() != "sh_maxf":
            return None
        n1 = [c for c in a1.children if c.is_named]
        if len(n1) != 2 or node_text(unwrap_parens(n1[0]), src_bytes).strip() not in ("0.0f", "0.0", "0"):
            return None
        c2 = unwrap_parens(n1[1])
        if c2.type != "call_expression":
            return None
        f2 = c2.child_by_field_name("function")
        a2 = c2.child_by_field_name("arguments")
        if f2 is None or a2 is None or node_text(f2, src_bytes).strip() != "sh_minf":
            return None
        n2 = [c for c in a2.children if c.is_named]
        if len(n2) != 2:
            return None
        m_hi = re.fullmatch(r"(\d+)\.0f?", node_text(unwrap_parens(n2[0]), src_bytes).strip())
        if not m_hi:
            return None
        upper = int(m_hi.group(1))
        return upper if 3 <= upper <= 64 else None

    for decl in [c for c in body.children if c.type == "declaration"]:
        for child in decl.children:
            if child.type != "init_declarator":
                continue
            d = child.child_by_field_name("declarator")
            val = child.child_by_field_name("value")
            if d is None or val is None or d.type != "identifier":
                continue
            vname = node_text(d, src_bytes).strip()
            if vname in mutated:
                continue
            upper = _extract_clamped_int_upper(val)
            if upper is not None:
                idx_bounds[vname] = upper
                continue
            vn = unwrap_parens(val)
            if vn.type == "binary_expression":
                op = vn.child_by_field_name("operator")
                left = vn.child_by_field_name("left")
                right = vn.child_by_field_name("right")
                if (
                    op is not None
                    and left is not None
                    and right is not None
                    and node_text(op, src_bytes) in (">=", "<=", ">", "<", "==", "!=")
                    and left.type == "identifier"
                    and right.type == "number_literal"
                ):
                    idx_name = node_text(left, src_bytes).strip()
                    if idx_name in idx_bounds:
                        try:
                            k_val = int(node_text(right, src_bytes).strip())
                            pred_map[vname] = (idx_name, node_text(op, src_bytes), k_val)
                        except ValueError:
                            pass

    if not pred_map:
        return code

    def _eval_pred(op_s: str, k: int, thresh: int) -> bool:
        if op_s == ">=":
            return k >= thresh
        if op_s == "<=":
            return k <= thresh
        if op_s == ">":
            return k > thresh
        if op_s == "<":
            return k < thresh
        if op_s == "==":
            return k == thresh
        return k != thresh

    def _analyze_tree(node: Node) -> Optional[tuple[str, int, dict[int, str]]]:
        """If `node` is a pure constant ternary tree over one bounded idx, return (idx, depth, table)."""
        n = unwrap_parens(node)
        if n.type != "conditional_expression":
            return None
        cond = n.child_by_field_name("condition")
        cons = n.child_by_field_name("consequence")
        alt = n.child_by_field_name("alternative")
        if cond is None or cons is None or alt is None:
            return None
        cond_u = unwrap_parens(cond)
        if cond_u.type != "identifier":
            return None
        cname = node_text(cond_u, src_bytes).strip()
        if cname not in pred_map:
            return None
        idx_name, op_s, thresh = pred_map[cname]
        upper = idx_bounds[idx_name]

        def _eval_branch(bnode: Node) -> Optional[tuple[int, dict[int, str]]]:
            lit = _extract_float_literal(bnode, src_bytes)
            if lit is not None:
                return 0, {k: lit for k in range(upper + 1)}
            sub = _analyze_tree(bnode)
            if sub is None or sub[0] != idx_name:
                return None
            return sub[1], sub[2]

        t_res = _eval_branch(cons)
        f_res = _eval_branch(alt)
        if t_res is None or f_res is None:
            return None
        depth = 1 + max(t_res[0], f_res[0])
        table = {
            k: (t_res[1][k] if _eval_pred(op_s, k, thresh) else f_res[1][k])
            for k in range(upper + 1)
        }
        return idx_name, depth, table

    # 3. Walk top-down so we replace only outermost matching ternary trees (depth >= 2).
    lut_cache: dict[tuple[str, ...], str] = {}
    lut_decls: list[str] = []
    edits: list[Edit] = []

    def _visit(node: Node) -> None:
        if node.type == "conditional_expression":
            res = _analyze_tree(node)
            if res is not None and res[1] >= 2:
                idx_name, _depth, table = res
                upper = idx_bounds[idx_name]
                vals = tuple(table[k] for k in range(upper + 1))
                lut_name = lut_cache.get(vals)
                if lut_name is None:
                    lut_name = f"_sh_lut_{len(lut_decls)}"
                    lut_cache[vals] = lut_name
                    lut_decls.append(
                        f"    static const float {lut_name}[{upper + 1}] = {{ {', '.join(vals)} }};"
                    )
                edits.append(Edit(node.start_byte, node.end_byte, f"{lut_name}[{idx_name}]"))
                return
        for ch in node.children:
            _visit(ch)

    _visit(body)
    if not edits:
        return code

    rewritten = _unwrap_rw_block(apply_edits(src_bytes, edits), added_semi)
    return "\n".join(lut_decls) + "\n    " + rewritten.lstrip()


def elide_redundant_clamps_and_floor(code: str) -> str:
    """Eliminate provably redundant `faustmini`/`faustmaxi` clamps and non-negative `sh_floorf` calls.

    Uses sound forward interval analysis over unmutated local SSA declarations:
      - `faustmaxi(a, b)` -> `b` when `lo(b) >= hi(a)` (and symmetrically for `a`)
      - `faustmini(a, b)` -> `b` when `hi(b) <= lo(a)` (and symmetrically for `a`)
      - `sh_floorf(e)`    -> `((float)(int)(e))` when `0.0 <= lo(e)` and `hi(e) < 2^23`
    Never tracks or elides based on variables that are reassigned/mutated anywhere in `code`.
    """
    if "faustmini" not in code and "faustmaxi" not in code and "sh_floorf" not in code:
        return code

    cur = code
    for _ in range(8):
        src_bytes, body, added_semi = _parse_rw_block(cur)

        mutated: set[str] = set()
        decl_counts: dict[str, int] = {}
        for decl in find_nodes(body, "declaration"):
            for ch in decl.children:
                if ch.type == "init_declarator":
                    d = ch.child_by_field_name("declarator")
                elif ch.type == "identifier":
                    d = ch
                else:
                    continue
                if d is not None and d.type == "identifier":
                    nm = node_text(d, src_bytes).strip()
                    decl_counts[nm] = decl_counts.get(nm, 0) + 1
        for nm, cnt in decl_counts.items():
            if cnt > 1:
                mutated.add(nm)
        for a_node in find_nodes(body, "assignment_expression"):
            lhs = a_node.child_by_field_name("left")
            if lhs is not None and lhs.type == "identifier":
                mutated.add(node_text(lhs, src_bytes).strip())
        for u_node in find_nodes(body, "update_expression"):
            arg = u_node.child_by_field_name("argument")
            if arg is not None and arg.type == "identifier":
                mutated.add(node_text(arg, src_bytes).strip())

        intervals: dict[str, tuple[float, float]] = {}

        def _iv(node: Node) -> tuple[float, float]:
            n = unwrap_parens(node)
            if n.type == "number_literal":
                try:
                    v = float(node_text(n, src_bytes).rstrip("fFuUlL"))
                    return (v, v)
                except ValueError:
                    return (-math.inf, math.inf)
            if n.type == "unary_expression":
                op = n.child_by_field_name("operator")
                arg = n.child_by_field_name("argument")
                if op is not None and arg is not None:
                    lo, hi = _iv(arg)
                    op_s = node_text(op, src_bytes)
                    if op_s == "-":
                        return (-hi, -lo)
                    if op_s == "+":
                        return (lo, hi)
                return (-math.inf, math.inf)
            if n.type == "identifier":
                return intervals.get(node_text(n, src_bytes).strip(), (-math.inf, math.inf))
            if n.type == "cast_expression":
                ty = n.child_by_field_name("type")
                val = n.child_by_field_name("value")
                if ty is not None and val is not None:
                    lo, hi = _iv(val)
                    ty_s = node_text(ty, src_bytes).strip()
                    if ty_s == "int":
                        if math.isfinite(lo) and math.isfinite(hi) and -2147483648.0 < lo and hi < 2147483648.0:
                            return (float(math.trunc(lo)), float(math.trunc(hi)))
                        return (-math.inf, math.inf)
                    if ty_s in ("float", "FAUSTFLOAT"):
                        return (lo, hi)
                return (-math.inf, math.inf)
            if n.type == "binary_expression":
                op = n.child_by_field_name("operator")
                left = n.child_by_field_name("left")
                right = n.child_by_field_name("right")
                if op is not None and left is not None and right is not None:
                    la, ha = _iv(left)
                    lb, hb = _iv(right)
                    op_s = node_text(op, src_bytes)
                    if op_s == "+":
                        lo_r = la + lb
                        hi_r = ha + hb
                        return (
                            -math.inf if math.isnan(lo_r) else lo_r,
                            math.inf if math.isnan(hi_r) else hi_r,
                        )
                    if op_s == "-":
                        lo_r = la - hb
                        hi_r = ha - lb
                        return (
                            -math.inf if math.isnan(lo_r) else lo_r,
                            math.inf if math.isnan(hi_r) else hi_r,
                        )
                return (-math.inf, math.inf)
            if n.type == "call_expression":
                fn = n.child_by_field_name("function")
                args = n.child_by_field_name("arguments")
                if fn is None or args is None:
                    return (-math.inf, math.inf)
                fn_s = node_text(fn, src_bytes)
                named = [c for c in args.children if c.is_named]
                if fn_s in ("sh_maxf", "faustmaxi") and len(named) == 2:
                    la, ha = _iv(named[0])
                    lb, hb = _iv(named[1])
                    return (max(la, lb), max(ha, hb))
                if fn_s in ("sh_minf", "faustmini") and len(named) == 2:
                    la, ha = _iv(named[0])
                    lb, hb = _iv(named[1])
                    return (min(la, lb), min(ha, hb))
                if fn_s == "sh_floorf" and len(named) == 1:
                    la, ha = _iv(named[0])
                    return (
                        float(math.floor(la)) if math.isfinite(la) else -math.inf,
                        float(math.floor(ha)) if math.isfinite(ha) else math.inf,
                    )
            return (-math.inf, math.inf)

        for decl in [c for c in body.children if c.type == "declaration"]:
            for ch in decl.children:
                if ch.type != "init_declarator":
                    continue
                d_n = ch.child_by_field_name("declarator")
                v_n = ch.child_by_field_name("value")
                if d_n is None or v_n is None or d_n.type != "identifier":
                    continue
                nm = node_text(d_n, src_bytes).strip()
                if nm in mutated:
                    continue
                lo, hi = _iv(v_n)
                if math.isfinite(lo) or math.isfinite(hi):
                    intervals[nm] = (lo, hi)

        # Bottom-up edits: only replace calls whose children don't also have pending edits.
        edits: list[Edit] = []

        def _visit(node: Node) -> bool:
            child_edited = False
            for ch in node.children:
                if _visit(ch):
                    child_edited = True
            if child_edited or node.type != "call_expression":
                return child_edited
            fn = node.child_by_field_name("function")
            args = node.child_by_field_name("arguments")
            if fn is None or args is None:
                return False
            fn_s = node_text(fn, src_bytes)
            named = [c for c in args.children if c.is_named]
            if fn_s == "faustmaxi" and len(named) == 2:
                la, ha = _iv(named[0])
                lb, hb = _iv(named[1])
                if math.isfinite(la) and math.isfinite(hb) and la >= hb:
                    edits.append(Edit(node.start_byte, node.end_byte, f"({node_text(named[0], src_bytes).strip()})"))
                    return True
                if math.isfinite(lb) and math.isfinite(ha) and lb >= ha:
                    edits.append(Edit(node.start_byte, node.end_byte, f"({node_text(named[1], src_bytes).strip()})"))
                    return True
            elif fn_s == "faustmini" and len(named) == 2:
                la, ha = _iv(named[0])
                lb, hb = _iv(named[1])
                if math.isfinite(ha) and math.isfinite(lb) and ha <= lb:
                    edits.append(Edit(node.start_byte, node.end_byte, f"({node_text(named[0], src_bytes).strip()})"))
                    return True
                if math.isfinite(hb) and math.isfinite(la) and hb <= la:
                    edits.append(Edit(node.start_byte, node.end_byte, f"({node_text(named[1], src_bytes).strip()})"))
                    return True
            elif fn_s == "sh_floorf" and len(named) == 1:
                la, ha = _iv(named[0])
                if math.isfinite(la) and math.isfinite(ha) and la >= 0.0 and ha < 8388608.0:
                    edits.append(
                        Edit(node.start_byte, node.end_byte, f"((float)(int)({node_text(named[0], src_bytes).strip()}))")
                    )
                    return True
            return False

        _visit(body)
        if not edits:
            break
        cur = _unwrap_rw_block(apply_edits(src_bytes, edits), added_semi)

    return cur


def hoist_block_rate_smoothers(
    pre_loop_clean: str,
    loop_inner_clean: str,
    inline_const_decls: Optional[list[str]] = None,
    hoisted_bases: Optional[list[str]] = None,
) -> tuple[str, str]:
    """Hoist pure control-rate 1-pole smoothers (`si.smoo` / `si.smooth(p)`) to block rate (16 frames).

    Matches loop statements of the form:
        st_fRecK_0 = fSlowM + p * st_fRecK_1;
        ...
        st_fRecK_1 = st_fRecK_0;
    where `fSlowM` is loop-invariant, `p` is a smoothing pole in [0.90, 0.9999] (literal or
    `1.0f - st_fConst*` from Faust `si.smoo`), `st_fRecK_2` does not exist, and `st_fRecK_1`
    is not read anywhere else inside the loop.

    Replaces the 16-sample per-sample recurrence with the exact 16-sample closed form once per block:
        st_fRecK_1 = s16 * fSlowM + p16 * st_fRecK_1;
    where `p16 = p^16` and `s16 = (1 - p^16)/(1 - p) = (1+p)(1+p^2)(1+p^4)(1+p^8)` (0 divs, 0 powf).
    """
    if "st_fRec" not in loop_inner_clean:
        return pre_loop_clean, loop_inner_clean

    # Identify `st_fConst*` smoothing poles defined as `1.0f - ...` (Faust `si.smoo` expansion)
    smoo_const_poles: set[str] = set()
    const_src = "\n".join(inline_const_decls or []) + "\n" + pre_loop_clean
    for m_p in re.finditer(r"\b(st_fConst\d+)\s*=\s*1\.0f\s*-\s*st_fConst\d+\s*;", const_src):
        smoo_const_poles.add(m_p.group(1))

    # Match `st_fRecK_0 = <c> + <p> * st_fRecK_1;` or `st_fRecK_0 = <p> * st_fRecK_1 + <c>;`
    rec_pat_a = re.compile(
        r"^[ \t]*(st_fRec(\d+))_0\s*=\s*(fSlow\d+|st_fConst\d+|[0-9.eE+-]+f)\s*\+\s*"
        r"(st_fConst\d+|[0-9.eE+-]+f)\s*\*\s*\1_1\s*;\s*$",
        re.MULTILINE,
    )
    rec_pat_b = re.compile(
        r"^[ \t]*(st_fRec(\d+))_0\s*=\s*(st_fConst\d+|[0-9.eE+-]+f)\s*\*\s*\1_1\s*\+\s*"
        r"(fSlow\d+|st_fConst\d+|[0-9.eE+-]+f)\s*;\s*$",
        re.MULTILINE,
    )

    candidates: list[tuple[str, str, str, str]] = []  # (base, c_expr, p_expr, match_text)
    for pat, swap in ((rec_pat_a, False), (rec_pat_b, True)):
        for m in pat.finditer(loop_inner_clean):
            base = m.group(1)
            c_expr = m.group(4 if swap else 3).strip()
            p_expr = m.group(3 if swap else 4).strip()

            # Validate pole is strictly a smoothing pole in [0.90, 0.9999]
            if p_expr.startswith("st_fConst"):
                if p_expr not in smoo_const_poles:
                    continue
            else:
                try:
                    pv = float(p_expr.rstrip("fF"))
                except ValueError:
                    continue
                if not (0.90 <= pv <= 0.9999):
                    continue

            # Ensure 2-tap only (no `_2`), single assignment to `_0`, single shift `_1 = _0`,
            # and no other reads of `_1` inside the loop.
            if re.search(rf"\b{base}_2\b", loop_inner_clean):
                continue
            shift_pat = re.compile(rf"^[ \t]*{base}_1\s*=\s*{base}_0\s*;\s*$", re.MULTILINE)
            if len(shift_pat.findall(loop_inner_clean)) != 1:
                continue
            assign0_pat = re.compile(rf"\b{base}_0\s*=")
            if len(assign0_pat.findall(loop_inner_clean)) != 1:
                continue
            # `_1` must appear exactly twice in the loop: once in the recurrence, once on LHS of shift
            if len(re.findall(rf"\b{base}_1\b", loop_inner_clean)) != 2:
                continue

            candidates.append((base, c_expr, p_expr, m.group(0)))

    if not candidates:
        return pre_loop_clean, loop_inner_clean

    pole_helpers: dict[str, tuple[str, str]] = {}
    hoist_lines: list[str] = []
    new_loop = loop_inner_clean

    for base, c_expr, p_expr, rec_line in candidates:
        if p_expr not in pole_helpers:
            if p_expr.startswith("st_fConst"):
                pid = len(pole_helpers)
                p2 = f"_sh_p2_{pid}"
                p4 = f"_sh_p4_{pid}"
                p8 = f"_sh_p8_{pid}"
                p16 = f"_sh_p16_{pid}"
                s16 = f"_sh_s16_{pid}"
                hoist_lines.append(f"    float {p2} = {p_expr} * {p_expr};")
                hoist_lines.append(f"    float {p4} = {p2} * {p2};")
                hoist_lines.append(f"    float {p8} = {p4} * {p4};")
                hoist_lines.append(f"    float {p16} = {p8} * {p8};")
                hoist_lines.append(
                    f"    float {s16} = (1.0f + {p_expr}) * (1.0f + {p2}) * (1.0f + {p4}) * (1.0f + {p8});"
                )
                pole_helpers[p_expr] = (p16, s16)
            else:
                pv = float(p_expr.rstrip("fF"))
                p16_v = pv ** 16
                s16_v = (1.0 - p16_v) / (1.0 - pv)
                pole_helpers[p_expr] = (f"{p16_v:.8g}f", f"{s16_v:.8g}f")

        p16_expr, s16_expr = pole_helpers[p_expr]
        hoist_lines.append(f"    {base}_1 = {s16_expr} * {c_expr} + {p16_expr} * {base}_1;")

        # Remove recurrence line and shift line, then redirect remaining `_0` reads to `_1`
        new_loop = new_loop.replace(rec_line, "", 1)
        new_loop = re.sub(rf"^[ \t]*{base}_1\s*=\s*{base}_0\s*;\s*\r?\n?", "", new_loop, count=1, flags=re.MULTILINE)
        new_loop = re.sub(rf"\b{base}_0\b", f"{base}_1", new_loop)
        if hoisted_bases is not None:
            hoisted_bases.append(base)

    new_pre = pre_loop_clean.rstrip() + "\n" + "\n".join(hoist_lines)
    return new_pre, new_loop
