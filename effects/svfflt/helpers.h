/* effects/svfflt/helpers.h — Unrolled 2x-oversampled 6-type ZDF analog filter core (C674x)
 *
 * Strictly physical gain-staging: linear Drive gain feeds fixed physical
 * diode / transistor / CMOS rails inside the active topology, followed by
 * post-filter makeup trim in svfflt.dsp.
 *
 *   0: CLEAN  - Linear 12 dB/oct Cytomic/TPT SVF (k in [0.04, 2.0])
 *   1: MS20   - Exact Will Pirkle / Zavalishin Korg35 Sallen-Key (K in [0.01, 1.96], diode clip)
 *   2: LADDER - Exact Moog 24 dB/oct 4-pole ZDF Ladder (Lorenzo Della Cioppa (1-G) fix, k in [0, 3.90])
 *   3: DIODE  - Exact TB-303 ~18 dB/oct ZDF Diode Ladder (Zavalishin/Pirkle AN-6, k in [0, 16.4])
 *   4: WASP   - EDP Wasp SVF (CA3080 OTA input sat + 5V CD4069UB CMOS dual-integrator clip)
 *   5: SHERMN - Sherman Filterbank / Polivoks-style hot asymmetric nonlinear SVF
 */

#define SH_EXTRA_STATE_WORDS 12

typedef struct {
    float s[2][5];
    int last_type;
    int _pad;
} sh_extra_state_t;

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_extra_state_init)
#pragma FUNC_ALWAYS_INLINE(sh_extra_state_scrub)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_sclip)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_aclip)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_k35_sub)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_k35_2x)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_moog_sub)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_moog_2x)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_diode_sub)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_diode_2x)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_svf_sub)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_svf_2x)
#pragma FUNC_ALWAYS_INLINE(sh_vafilt_ch_impl)
#endif

static inline void sh_extra_state_init(sh_extra_state_t *st)
{
    st->s[0][0] = 0.0f; st->s[0][1] = 0.0f; st->s[0][2] = 0.0f; st->s[0][3] = 0.0f; st->s[0][4] = 0.0f;
    st->s[1][0] = 0.0f; st->s[1][1] = 0.0f; st->s[1][2] = 0.0f; st->s[1][3] = 0.0f; st->s[1][4] = 0.0f;
    st->last_type = -1;
    st->_pad = 0;
}

static inline void sh_extra_state_scrub(sh_extra_state_t *st)
{
    int c, i;
    for (c = 0; c < 2; c++) {
        for (i = 0; i < 5; i++) {
            float v = st->s[c][i];
            if (!(v > -1.0e12f && v < 1.0e12f)) st->s[c][i] = 0.0f;
        }
    }
}

static inline float sh_vafilt_sclip(float x)
{
    float xc = sh_clipf(x, -1.5f, 1.5f);
    return xc - 0.14814815f * xc * xc * xc;
}

static inline float sh_vafilt_aclip(float u, float drv, float inv_drv, float asym)
{
    float us = u * drv;
    float ua = us + asym * us * sh_fabsf(us);
    return sh_vafilt_sclip(ua) * inv_drv;
}

/* Type 1: Exact Will Pirkle / Zavalishin Korg35 Sallen-Key (MS-20, fixed silicon diodes) */
static inline float sh_vafilt_k35_sub(
    float x_in, float G, float K, float a0, float B3, float B2, int is_hp, int mode,
    float *ps1, float *ps2, float *ps3)
{
    float s1 = *ps1, s2 = *ps2, s3 = *ps3;
    float v1 = G * (x_in - s1);
    float y1 = v1 + s1;
    s1 = y1 + v1;
    float in_sk = is_hp ? (x_in - y1) : y1;
    float u = sh_vafilt_aclip((in_sk + s3 * B3 + s2 * B2) * a0, 1.35f, 0.7407407f, 0.32f);
    float v3 = G * (u - s3);
    float y3 = v3 + s3;
    s3 = y3 + v3;
    float fb_in = K * (is_hp ? u : y3);
    float v2 = G * (fb_in - s2);
    s2 = (v2 + s2) + v2;
    *ps1 = s1; *ps2 = s2; *ps3 = s3;
    return (mode == 0) ? y3 : ((mode == 1) ? (1.4f * (u - y3)) : u);
}

static inline float sh_vafilt_k35_2x(
    float *s, float xm, float xc, float g, float res_c, int mode)
{
    float K = 0.01f + 1.95f * res_c;
    float inv1g = sh_rcp_pos(1.0f + g);
    float G = g * inv1g;
    float a0 = sh_rcp_pos(1.0f - K * G + K * G * G);
    int is_hp = (mode == 2) ? 1 : 0;
    float B3 = is_hp ? inv1g : ((K - K * G) * inv1g);
    float B2 = is_hp ? (-G * inv1g) : (-inv1g);
    float s1 = s[0], s2 = s[1], s3 = s[2], yp = s[4];
    float y_a = sh_vafilt_k35_sub(xm, G, K, a0, B3, B2, is_hp, mode, &s1, &s2, &s3);
    float y_b = sh_vafilt_k35_sub(xc, G, K, a0, B3, B2, is_hp, mode, &s1, &s2, &s3);
    s[0] = s1; s[1] = s2; s[2] = s3; s[4] = y_b;
    return 0.25f * yp + 0.5f * y_a + 0.25f * y_b;
}

/* Type 2: Exact Moog 24 dB/oct 4-pole ZDF Transistor Ladder (fixed differential pair) */
static inline float sh_vafilt_moog_sub(
    float x_raw, float comp, float inv_comp, float G, float omG, float G2, float G3, float k, float a0, int mode,
    float *ps1, float *ps2, float *ps3, float *ps4)
{
    float s1 = *ps1, s2 = *ps2, s3 = *ps3, s4 = *ps4;
    float x_in = x_raw * comp;
    float S = omG * (G3 * s1 + G2 * s2 + G * s3 + s4);
    float u = sh_vafilt_sclip((x_in - k * S) * a0 * 0.95f) * 1.0526316f;
    float v1 = G * (u - s1);  float y1 = v1 + s1; s1 = y1 + v1;
    float v2 = G * (y1 - s2); float y2 = v2 + s2; s2 = y2 + v2;
    float v3 = G * (y2 - s3); float y3 = v3 + s3; s3 = y3 + v3;
    float v4 = G * (y3 - s4); float y4 = sh_vafilt_sclip((v4 + s4) * 0.85f) * 1.1764706f;
    s4 = y4 + v4;
    *ps1 = s1; *ps2 = s2; *ps3 = s3; *ps4 = s4;
    return (mode == 0) ? y4
         : ((mode == 1) ? (2.0f * (y2 - y3))
                        : ((u - 4.0f * y1 + 6.0f * y2 - 4.0f * y3 + y4) * inv_comp));
}

static inline float sh_vafilt_moog_2x(
    float *s, float xm, float xc, float g, float res_c, int mode)
{
    float G = g * sh_rcp_pos(1.0f + g);
    float omG = 1.0f - G;
    float G2 = G * G;
    float G3 = G2 * G;
    float G4 = G2 * G2;
    float k = 3.90f * res_c;
    float a0 = sh_rcp_pos(1.0f + k * G4);
    float comp = 1.0f + 0.55f * k;
    float inv_comp = sh_rcp_pos(comp);
    float s1 = s[0], s2 = s[1], s3 = s[2], s4 = s[3], yp = s[4];
    float y_a = sh_vafilt_moog_sub(xm, comp, inv_comp, G, omG, G2, G3, k, a0, mode, &s1, &s2, &s3, &s4);
    float y_b = sh_vafilt_moog_sub(xc, comp, inv_comp, G, omG, G2, G3, k, a0, mode, &s1, &s2, &s3, &s4);
    s[0] = s1; s[1] = s2; s[2] = s3; s[3] = s4; s[4] = y_b;
    return 0.25f * yp + 0.5f * y_a + 0.25f * y_b;
}

/* Type 3: Exact TB-303 ~18 dB/oct ZDF Diode Ladder (fixed asymmetric diode pair) */
static inline float sh_vafilt_diode_sub(
    float x_in, float g, float inv1g, float alpha, float B1, float B2, float B3,
    float G2, float G3, float G4, float gam1, float gam2, float gam3,
    float SG1, float SG2, float SG3, float k, float a0, float lp_mk, float bp_mk, int mode,
    float *ps1, float *ps2, float *ps3, float *ps4)
{
    float s1 = *ps1, s2 = *ps2, s3 = *ps3, s4 = *ps4;
    float S4 = s4 * inv1g;
    float S3 = (S4 * (0.5f * g) + s3) * B3;
    float S2 = (S3 * (0.5f * g) + s2) * B2;
    float S1 = (S2 * g + s1) * B1;
    float Sigma = SG1 * S1 + SG2 * S2 + SG3 * S3 + S4;
    float u = sh_vafilt_aclip((x_in - k * Sigma) * a0, 1.10f, 0.9090909f, 0.35f);
    float in1 = u * gam1 + S2 + S1 * G2;
    float v1 = alpha * (in1 - s1); float y1 = v1 + s1; s1 = y1 + v1;
    float in2 = (y1 * gam2 + S3 + S2 * G3) * 0.5f;
    float v2 = alpha * (in2 - s2); float y2 = v2 + s2; s2 = y2 + v2;
    float in3 = (y2 * gam3 + S4 + S3 * G4) * 0.5f;
    float v3 = alpha * (in3 - s3); float y3 = v3 + s3; s3 = y3 + v3;
    float in4 = y3 * 0.5f;
    float v4 = alpha * (in4 - s4);
    float y4 = sh_vafilt_sclip((v4 + s4) * 0.85f) * 1.1764706f;
    s4 = y4 + v4;
    *ps1 = s1; *ps2 = s2; *ps3 = s3; *ps4 = s4;
    return (mode == 0) ? (y4 * lp_mk)
         : ((mode == 1) ? ((y2 - y3) * bp_mk)
                        : (u - 4.0f * y1 + 6.0f * y2 - 4.0f * y3 + y4));
}

static inline float sh_vafilt_diode_2x(
    float *s, float xm, float xc, float g, float res_c, int mode)
{
    float inv1g = sh_rcp_pos(1.0f + g);
    float alpha = g * inv1g;
    float G4 = 0.5f * g * inv1g;
    float B3 = sh_rcp_pos(1.0f + g - 0.5f * g * G4);
    float G3 = 0.5f * g * B3;
    float B2 = sh_rcp_pos(1.0f + g - 0.5f * g * G3);
    float G2 = 0.5f * g * B2;
    float B1 = sh_rcp_pos(1.0f + g - g * G2);
    float G1 = g * B1;
    float gam1 = 1.0f + G1 * G2;
    float gam2 = 1.0f + G2 * G3;
    float gam3 = 1.0f + G3 * G4;
    float SG3 = G4;
    float SG2 = G4 * G3;
    float SG1 = SG2 * G2;
    float Gamma = G1 * SG1;
    float g_cl = sh_clipf(g * 2.1f, 0.0f, 1.0f);
    float k = (16.4f - 4.5f * g_cl * g_cl) * res_c;
    float a0 = sh_rcp_pos(1.0f + k * Gamma);
    float lp_mk = 2.6f * (1.0f + 0.14f * k);
    float bp_mk = 4.2f * (1.0f + 0.08f * k);
    float s1 = s[0], s2 = s[1], s3 = s[2], s4 = s[3], yp = s[4];
    float y_a = sh_vafilt_diode_sub(xm, g, inv1g, alpha, B1, B2, B3, G2, G3, G4, gam1, gam2, gam3, SG1, SG2, SG3, k, a0, lp_mk, bp_mk, mode, &s1, &s2, &s3, &s4);
    float y_b = sh_vafilt_diode_sub(xc, g, inv1g, alpha, B1, B2, B3, G2, G3, G4, gam1, gam2, gam3, SG1, SG2, SG3, k, a0, lp_mk, bp_mk, mode, &s1, &s2, &s3, &s4);
    s[0] = s1; s[1] = s2; s[2] = s3; s[3] = s4; s[4] = y_b;
    return 0.25f * yp + 0.5f * y_a + 0.25f * y_b;
}

/* Types 0/4/5: 2-pole Cytomic/TPT SVF (CLEAN / WASP fixed 5V CMOS+OTA / SHERMN fixed rails) */
static inline float sh_vafilt_svf_sub(
    float x_raw, float a1, float a2, float a3, float k,
    float fb_drv, float fb_inv, float fb_asym, float ic2_drv, float ic2_inv,
    int is_wasp, int mode, float *pic1, float *pic2)
{
    float ic1 = *pic1, ic2 = *pic2;
    float x_wasp = sh_vafilt_sclip(x_raw * 1.35f) * 0.7407407f;
    float x_in = is_wasp ? x_wasp : x_raw;
    float v3 = x_in - ic2;
    float v1 = a1 * ic1 + a2 * v3;
    float v2 = ic2 + a2 * ic1 + a3 * v3;
    ic1 = sh_vafilt_aclip(2.0f * v1 - ic1, fb_drv, fb_inv, fb_asym);
    ic2 = sh_vafilt_sclip((2.0f * v2 - ic2) * ic2_drv) * ic2_inv;
    *pic1 = ic1; *pic2 = ic2;
    return (mode == 0) ? v2 : ((mode == 1) ? v1 : (x_in - k * v1 - v2));
}

static inline float sh_vafilt_svf_2x(
    float *s, float xm, float xc, float g, float res_c, int type, int mode)
{
    float k = sh_maxf(0.04f, 2.0f - 1.96f * res_c);
    float a1 = sh_rcp_pos(1.0f + g * (g + k));
    float a2 = g * a1;
    float a3 = g * a2;
    float fb_drv = (type == 0) ? 0.40f : ((type == 4) ? 1.55f : 1.85f);
    float fb_inv = (type == 0) ? 2.50f : ((type == 4) ? 0.6451613f : 0.5405405f);
    float fb_asym = (type == 0) ? 0.0f : ((type == 4) ? 0.48f : 0.60f);
    float ic2_drv = (type == 4) ? 1.45f : ((type == 5) ? 1.15f : 0.40f);
    float ic2_inv = (type == 4) ? 0.6896552f : ((type == 5) ? 0.8695652f : 2.50f);
    int is_wasp = (type == 4) ? 1 : 0;
    float ic1 = s[0], ic2 = s[1], yp = s[4];
    float y_a = sh_vafilt_svf_sub(xm, a1, a2, a3, k, fb_drv, fb_inv, fb_asym, ic2_drv, ic2_inv, is_wasp, mode, &ic1, &ic2);
    float y_b = sh_vafilt_svf_sub(xc, a1, a2, a3, k, fb_drv, fb_inv, fb_asym, ic2_drv, ic2_inv, is_wasp, mode, &ic1, &ic2);
    s[0] = ic1; s[1] = ic2; s[4] = y_b;
    return 0.25f * yp + 0.5f * y_a + 0.25f * y_b;
}

static inline float sh_vafilt_ch_impl(
    sh_extra_state_t *st,
    int ch,
    float xm,
    float xc,
    float g,
    float res_c,
    int type,
    int mode)
{
    if (ch == 0 && type != st->last_type) {
        st->s[0][0] = 0.0f; st->s[0][1] = 0.0f; st->s[0][2] = 0.0f; st->s[0][3] = 0.0f; st->s[0][4] = 0.0f;
        st->s[1][0] = 0.0f; st->s[1][1] = 0.0f; st->s[1][2] = 0.0f; st->s[1][3] = 0.0f; st->s[1][4] = 0.0f;
        st->last_type = type;
    }

    float *s = st->s[ch];
    if (type == 1) return sh_vafilt_k35_2x(s, xm, xc, g, res_c, mode);
    if (type == 2) return sh_vafilt_moog_2x(s, xm, xc, g, res_c, mode);
    if (type == 3) return sh_vafilt_diode_2x(s, xm, xc, g, res_c, mode);
    return sh_vafilt_svf_2x(s, xm, xc, g, res_c, type, mode);
}

#define sh_vafilt_ch(ch, xm, xc, g, res_c, type, mode) \
    sh_vafilt_ch_impl(&pstate->extra, (ch), (xm), (xc), (g), (res_c), (type), (mode))
