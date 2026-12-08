/* effects/scsprvb/helpers.h — Branchless Yamaha YMF292 SCSP PACK/UNPACK helper */

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(sh_scsp_pack)
#endif

/* Exact branchless IEEE-754 floating-point octave quantization matching SCSP PACK/UNPACK
 * (step size tracks 2^floor(log2(|x|)) with 0 branches, 0 log2/pow, 0 divisions).
 */
static inline float sh_scsp_pack(float x, float pack_steps, float inv_pack_steps)
{
    float ax = sh_fabsf(x);
    /* Clamp magnitude floor to 2^-4 = 0.0625f and ceiling to 1.0f matching original 4-tier range */
    float ac = sh_clipf(ax, 0.0625f, 1.0f);
    union { float f; unsigned int u; } v, oct, ioct;
    v.f = ac;
    oct.u = v.u & 0x7F800000u;           /* exact 2^floor(log2(ac)) in [0.0625, 1.0] */
    ioct.u = (254u << 23) - oct.u;       /* exact 1 / oct */
    float q_step = oct.f * inv_pack_steps;
    float inv_q = pack_steps * ioct.f;
    float qx = (float)((int)(x * inv_q)) * q_step;
    return (pack_steps < 1.0f) ? x : qx;
}
