/* effects/luxadly/helpers.h — Branchless Sony PS1 CXD2922Q 4-bit XA ADPCM C674x helper */

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_xa_adpcm_dec)
#endif

/* Real-time Sony PS1 SPU 4-bit XA ADPCM decoder step (0 branches, 0 libm calls, 0 divisions).
 * Uses exact IEEE-754 exponent bit-masking to compute q_step = 2^(floor(log2(e_upd)) - 2)
 * and its exact reciprocal inv_q_step = 1 / q_step.
 * Includes a branchless quiet-tail silence floor so high-feedback dual-delay loops decay to 0.
 */
static inline float sh_xa_adpcm_dec(
    float x_c, float pred, float err, float e_upd,
    float adpcm_blend, float drv_pre, float drv_post)
{
    union { float f; unsigned int u; } eu, qu, iqu;
    eu.f = e_upd;
    /* e_upd is clamped in [0.00024414, 0.5], so biased exponent is in [115, 126]. */
    qu.u  = (eu.u & 0x7F800000u) - (2u << 23);
    iqu.u = (254u << 23) - qu.u;
    float scaled = sh_clipf((err * iqu.f) * drv_pre, -8.0f, 7.0f);
    float nib = (float)((int)(scaled + 16.5f) - 16);
    float q_out = pred + nib * qu.f * drv_post;
    float out = sh_clipf(x_c + adpcm_blend * (q_out - x_c), -1.20f, 1.20f);
    int quiet = (sh_fabsf(x_c) < 1.5e-4f) & (e_upd < 4.0e-4f);
    return quiet ? 0.0f : out;
}
