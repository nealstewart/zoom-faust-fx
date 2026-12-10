/* effects/luxtdly/helpers.h — Fast C^inf 4x-oversampled Jiles-Atherton hysteresis helper
 * Shared with effects/luxtape/helpers.h for Lux Tape Delay.
 */

#ifdef __TI_COMPILER_VERSION__
/* Ensure Faust 2.88+ hoisted integer wrap helpers always inline on TI cl6x */
#define faust_wrap_add(a, b) ((int)((uint32_t)(a) + (uint32_t)(b)))
#define faust_wrap_sub(a, b) ((int)((uint32_t)(a) - (uint32_t)(b)))
#define faust_wrap_mul(a, b) ((int)((uint32_t)(a) * (uint32_t)(b)))
#pragma FUNC_ALWAYS_INLINE(sh_ja_rsqrt_ge9)
#pragma FUNC_ALWAYS_INLINE(sh_ja_hyst_sub)
#pragma FUNC_ALWAYS_INLINE(sh_ja_hyst2_step)
#endif

/* Guard-free fast reciprocal sqrt for strictly positive d >= 9.0f (1 NR step, ~16-bit audio). */
static inline float sh_ja_rsqrt_ge9(float d)
{
#ifdef __TI_COMPILER_VERSION__
    float rs = _rsqrsp(d);
    return rs * (1.5f - 0.5f * d * rs * rs);
#else
    union { float f; uint32_t u; } v;
    v.f = d;
    v.u = 0x5f3759dfu - (v.u >> 1);
    float rs = v.f;
    rs = rs * (1.5f - 0.5f * d * rs * rs);
    return rs * (1.5f - 0.5f * d * rs * rs);
#endif
}

/* Single Jiles-Atherton midpoint sub-step using C^inf Langevin L(q) = q / sqrt(9 + q^2),
 * L'(q) = 9 / (9 + q^2)^(3/2) = 9 * rs^3. Decoupling q = h_mid * inv_a from m_prev
 * allows cl6x to schedule all 4 sub-steps' rsqrt/m_an/dm_rev in VLIW parallel.
 */
static inline float sh_ja_hyst_sub(
    float m_prev, float h_mid, float dh, float sgn_dh, float dh_8p33,
    float inv_a, float c9_inv_a, float one_mc_inv_k)
{
    float q = h_mid * inv_a;
    float rs = sh_ja_rsqrt_ge9(9.0f + q * q);
    float m_an = q * rs;
    float dm_rev = c9_inv_a * rs * rs * rs;
    float diff = m_an - m_prev;
    float delta_m = sh_clipf(0.5f + dh_8p33 * diff, 0.0f, 1.0f);
    float dm_irrev = one_mc_inv_k * delta_m * (sgn_dh * diff);
    float dmdh = sh_clipf(dm_irrev + dm_rev, 0.0f, 2.5f);
    return m_prev + dmdh * dh;
}

/* Two consecutive Jiles-Atherton quarter-steps (hoists dh, sgn_dh, 8.3333333*dh once per pair).
 * Two calls per channel = 4x oversampling (176.4 kHz) into 2x soft-clip + polyphase halfband.
 */
static inline float sh_ja_hyst2_step(
    float m_prev, float h_start, float dh_raw,
    float inv_a, float c9_inv_a, float one_mc_inv_k, float leak2)
{
    float dh = sh_clipf(dh_raw, -6.0f, 6.0f);
    float sgn_dh = sh_clipf(dh * 25.0f, -1.0f, 1.0f);
    float dh_8p33 = 8.3333333f * dh;
    float m0 = sh_ja_hyst_sub(m_prev, h_start + 0.5f * dh_raw, dh, sgn_dh, dh_8p33, inv_a, c9_inv_a, one_mc_inv_k);
    float m1 = sh_ja_hyst_sub(m0,     h_start + 1.5f * dh_raw, dh, sgn_dh, dh_8p33, inv_a, c9_inv_a, one_mc_inv_k);
    return sh_clipf(leak2 * m1, -1.25f, 1.25f);
}
