/* effects/luxadly/helpers.h — Sony PS1 CXD2922Q 4-bit XA ADPCM & 4-Point Gaussian C674x helpers */

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_xa_adpcm_dec)
#pragma FUNC_ALWAYS_INLINE(sh_xa_interp)
#endif

/* Real-time Sony PS1 SPU 4-bit XA ADPCM decoder step (0 libm calls, 0 divisions).
 * Uses exact IEEE-754 exponent bit-masking to compute q_step = 2^(floor(log2(e_upd)) - 2)
 * and its exact reciprocal inv_q_step = 1 / q_step.
 * Includes a quiet-tail silence floor so high-feedback dual-delay loops decay cleanly to 0.
 */
static inline float sh_xa_adpcm_dec(
    float x_c, float pred, float err, float e_upd,
    float adpcm_blend, float drv_pre, float drv_post, float tk)
{
    if (tk < 0.5f) {
        return pred;
    }
    if (adpcm_blend <= 1.0e-5f) {
        return x_c;
    }
    if (sh_fabsf(x_c) < 1.5e-4f && e_upd < 4.0e-4f) {
        return 0.0f;
    }
    union { float f; unsigned int u; } eu, qu, iqu;
    eu.f = e_upd;
    /* e_upd is clamped in [0.00024414, 0.5], so biased exponent is in [115, 126]. */
    qu.u  = (eu.u & 0x7F800000u) - (2u << 23);
    iqu.u = (254u << 23) - qu.u;
    float scaled = sh_clipf((err * iqu.f) * drv_pre, -8.0f, 7.0f);
    float nib = (float)((int)(scaled + 16.5f) - 16);
    float q_out = pred + nib * qu.f * drv_post;
    return sh_clipf(x_c + adpcm_blend * (q_out - x_c), -1.20f, 1.20f);
}

/* Sony PS1 4-point Gaussian / Linear / ZOH DAC reconstruction interpolator.
 * - zoh_to_lin   in [0, 1]: 0 = ZOH staircase, 1 = linear
 * - lin_to_gauss in [0, 1]: 0 = ZOH/linear blend, 1 = authentic 4-point B-spline Gaussian
 */
static inline float sh_xa_interp(
    float h0, float h1, float h2, float h3,
    float t, float zoh_to_lin, float lin_to_gauss)
{
    float lin = h1 + t * (h2 - h1);
    float out_lin = h1 + zoh_to_lin * (lin - h1);
    if (lin_to_gauss <= 1.0e-5f) {
        return out_lin;
    }
    float t2 = t * t;
    float t3 = t2 * t;
    float omt = 1.0f - t;
    float w0 = 0.16666667f * omt * omt * omt;
    float w1 = 0.16666667f * (3.0f * t3 - 6.0f * t2 + 4.0f);
    float w2 = 0.16666667f * (-3.0f * t3 + 3.0f * t2 + 3.0f * t + 1.0f);
    float w3 = 0.16666667f * t3;
    float gauss = w0 * h0 + w1 * h1 + w2 * h2 + w3 * h3;
    return out_lin + lin_to_gauss * (gauss - out_lin);
}
