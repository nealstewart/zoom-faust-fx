/* effects/wavefold/helpers.h — 4x-oversampled 1st-order ADAA wavefolder C674x helper */

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_wavefold_F)
#pragma FUNC_ALWAYS_INLINE(sh_wavefold_f)
#pragma FUNC_ALWAYS_INLINE(sh_wavefold4_step)
#endif

static inline float sh_wavefold_F(float u, int mode)
{
    if (mode == 2) {
        float us = 0.55f * u;
        float cs = sh_cosf(us);
        float cs3 = cs * cs * cs;
        return 1.5454545f * (0.4f * cs - cs3);
    }
    float c = sh_cosf(u);
    if (mode == 0) {
        return -c;
    }
    float c3 = c * c * c;
    if (mode == 3) {
        return -0.90f * c - 0.18333333f * c3 - 0.60f * sh_cosf(0.5f * u);
    }
    float s = sh_sinf(u);
    return 1.15f * (-0.75f * c + 0.175f * (u - s * c) - 0.08333333f * c3);
}

static inline float sh_wavefold_f(float u, int mode)
{
    if (mode == 2) {
        float us = 0.55f * u;
        float ss = sh_sinf(us);
        return 0.85f * (2.6f * ss - 3.0f * ss * ss * ss);
    }
    float s = sh_sinf(u);
    if (mode == 0) {
        return s;
    }
    float s2 = s * s;
    float s3 = s2 * s;
    if (mode == 3) {
        return 1.45f * s - 0.55f * s3 + 0.30f * sh_sinf(0.5f * u);
    }
    return 1.15f * (s + 0.35f * s2 - 0.25f * s3);
}

static inline float sh_wavefold4_step(float u_prev, float u_curr, float zero_off, int mode, float lp_prev)
{
    float du = 0.25f * (u_curr - u_prev);
    float abs_du = sh_fabsf(du);
    int use_adaa = (abs_du > 1.0e-3f) ? 1 : 0;
    float inv_du = use_adaa ? sh_rcp(du) : 0.0f;
    float u = u_prev;
    float F_prev = use_adaa ? sh_wavefold_F(u, mode) : 0.0f;
    float lp = lp_prev;
    int k;
    for (k = 0; k < 4; k++) {
        float u_next = u + du;
        float y;
        if (use_adaa) {
            float F_next = sh_wavefold_F(u_next, mode);
            y = (F_next - F_prev) * inv_du;
            F_prev = F_next;
        } else {
            y = sh_wavefold_f(0.5f * (u + u_next), mode);
        }
        /* 176.4 kHz 1-pole anti-aliasing decimation LPF (~16 kHz cutoff) */
        lp += 0.435f * ((y - zero_off) - lp);
        u = u_next;
    }
    return lp;
}
