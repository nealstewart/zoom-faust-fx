/* effects/wavefold/helpers.h — Fast 2x-polyphase ADAA wavefolder core */

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_wf_sincos)
#pragma FUNC_ALWAYS_INLINE(sh_wf_F)
#pragma FUNC_ALWAYS_INLINE(sh_wf_f)
#pragma FUNC_ALWAYS_INLINE(sh_wf_adaa_div)
#endif

/* Single range-reduction parabolic sin/cos pair (0 branches, 0 CALLs). */
static inline void sh_wf_sincos(float x, float *out_s, float *out_c)
{
    float p = x * 0.318309886f;
    float half = (p + 1.0f) * 0.5f;
    int ih = (int)half;
    float fh = (float)ih;
    if (fh > half) fh -= 1.0f;
    float u = (half - fh) * 2.0f - 1.0f;
    float y = 4.0f * u * (1.0f - sh_fabsf(u));
    *out_s = y + 0.225f * (y * sh_fabsf(y) - y);

    /* Cosine = sin(x + pi/2) -> shift wrapped phase u by +0.5 in [-1, 1] without a 2nd SPTRUNC */
    float uc = u + 0.5f;
    if (uc > 1.0f) uc -= 2.0f;
    float yc = 4.0f * uc * (1.0f - sh_fabsf(uc));
    *out_c = yc + 0.225f * (yc * sh_fabsf(yc) - yc);
}

/* Unified branchless antiderivative F(u) across all 4 topologies (WEST/LOCK/SERGE/CLIP). */
static inline float sh_wf_F(
    float u, float fsc, float c1, float c3, float clin, float chalf, float dbl)
{
    float s, ch;
    sh_wf_sincos(fsc * u, &s, &ch);
    float c = ch + dbl * (2.0f * ch * ch - 1.0f - ch);
    float c_3 = c * c * c;
    return c1 * c + c3 * c_3 + clin * (u - s * c) + chalf * ch;
}

/* Unified branchless direct waveshaper f(u) (only evaluated when |du| <= 2e-3). */
static inline float sh_wf_f(
    float u, float fsc, float d1, float d2, float d3, float dhalf, float dbl)
{
    float sh, ch;
    sh_wf_sincos(fsc * u, &sh, &ch);
    float s = sh + dbl * (2.0f * sh * ch - sh);
    float s2 = s * s;
    return d1 * s + d2 * s2 + d3 * (s * s2) + dhalf * sh;
}

/* Branchless ADAA quotient (dF / du) with small-|du| fallback f0 (0 branches). */
static inline float sh_wf_adaa_div(float dF, float du, float f0)
{
    int big = (sh_fabsf(du) > 2.0e-3f) ? 1 : 0;
    float den = big ? du : 1.0f;
    float q = dF * sh_rcp(den);
    return big ? q : f0;
}
