/* effects/slewdrv/helpers.h
 *
 * Smooth LM308 bipolar differential-pair transconductance slew-rate step:
 *   ds = ms * tanh((target - s) / (4.0 * ms))
 * Uses zero-libm preamble primitives (`sh_tanhf`, `sh_rcp_pos`) so it builds
 * cleanly on TI C674x, WebAssembly, and native test harnesses.
 */
#ifndef SLEWDRV_HELPERS_H
#define SLEWDRV_HELPERS_H

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(rat_slew_step)
#endif

static inline float rat_slew_step(float s, float target, float ms) {
    float d = target - s;
    return s + ms * sh_tanhf(d * sh_rcp_pos(4.0f * ms));
}

#endif /* SLEWDRV_HELPERS_H */
