"""
tools/faust2zd2_pkg/rewriter.py — Bare-metal C674x call-free math header (`_rcpsp`, `_rsqrsp`,
Padé/parabolic approximations) and C expression rewriter (`a / b` -> `sh_fdiv(a, b)`,
32-bit float literal enforcement).
"""

from __future__ import annotations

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
