/* effects/sickrat/helpers.h
 *
 * Smooth LM308 bipolar differential-pair transconductance slew-rate step:
 *   ds = ms * soft_sat(d * 0.9375)
 * Uses a division-free C^2-continuous quintic saturator matched to tanh(d * 0.9375)
 * (exact +/-1.0 ceiling, zero curvature jump at clamp, and 0 sh_rcp_pos
 * reciprocals across the 8 serial sub-steps per stereo frame).
 * Decouples the differential-pair knee width (~1.07 V -> * 0.50f into quintic)
 * from the sample-rate-scaled step ceiling `ms` so sag collapse and high-drive
 * 4x oversampling stay < -43 dB aliasing without sharpening into a comparator.
 */
#ifndef SICKRAT_HELPERS_H
#define SICKRAT_HELPERS_H

#ifdef __TI_COMPILER_VERSION__
#pragma FUNC_ALWAYS_INLINE(rat_slew_step)
#endif

static inline float rat_slew_step(float s, float target, float ms) {
    float u  = sh_clipf((target - s) * 0.50f, -1.0f, 1.0f);
    float u2 = u * u;
    return s + ms * u * (1.875f - u2 * (1.25f - 0.375f * u2));
}

#endif /* SICKRAT_HELPERS_H */
