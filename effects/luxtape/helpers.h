/* effects/luxtape/helpers.h — Jiles-Atherton magnetic hysteresis C674x helper */

#ifdef __TI_COMPILER_VERSION__
/* Ensure Faust 2.88+ hoisted integer wrap helpers always inline on TI cl6x */
#define faust_wrap_add(a, b) ((int)((uint32_t)(a) + (uint32_t)(b)))
#define faust_wrap_sub(a, b) ((int)((uint32_t)(a) - (uint32_t)(b)))
#define faust_wrap_mul(a, b) ((int)((uint32_t)(a) * (uint32_t)(b)))
#pragma FUNC_ALWAYS_INLINE(sh_ja_hyst_step)
#endif

/* Compile-time inlined Jiles-Atherton magnetic hysteresis single sub-step
 * (Chowdhury DAFx-19 Padé Langevin + midpoint integration, 0 libm calls).
 */
static inline float sh_ja_hyst_step(
    float m_prev, float h_prev, float h_curr,
    float inv_a, float c_inv_a, float one_m_c, float inv_k, float leak)
{
    float dh = sh_clipf(h_curr - h_prev, -6.0f, 6.0f);
    float sgn_dh = sh_clipf(dh * 25.0f, -1.0f, 1.0f);
    float h_mid = 0.5f * (h_prev + h_curr);
    float he = h_mid + 0.0016f * m_prev;
    float q = sh_clipf(he * inv_a, -12.0f, 12.0f);
    float aq = sh_fabsf(q);
    float q2 = q * q;
    float inv_d = sh_rcp_pos(4.8f + 2.6f * aq + q2);
    float m_an = q * (1.6f + aq) * inv_d;
    float dm_rev = (7.68f + 9.6f * aq + 2.6f * q2) * inv_d * inv_d * c_inv_a;
    float diff = m_an - m_prev;
    float delta_m = sh_clipf(0.5f + 8.3333333f * (dh * diff), 0.0f, 1.0f);
    float s_diff = sgn_dh * diff;
    float eps = 0.0016f * s_diff;
    float inv_denom = inv_k * (1.0f + eps * inv_k);
    float dm_irrev = one_m_c * delta_m * s_diff * inv_denom;
    float dmdh = sh_clipf(dm_irrev + dm_rev, 0.0f, 2.5f);
    return sh_clipf(leak * (m_prev + dmdh * dh), -1.25f, 1.25f);
}
