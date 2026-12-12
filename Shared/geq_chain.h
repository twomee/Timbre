/*
 * geq_chain - up to GEQ_MAX_FILTERS biquad sections run in series, plus one
 * linear preamp gain. Realtime-safe: fixed size, no allocation, no locks.
 *
 * geq_chain_configure owns input validation (geq_design_filter does none): it
 * clamps every field, drops filters that would do nothing or be unstable, and
 * compacts the survivors into sections 0..sections-1.
 */
#ifndef GEQ_CHAIN_H
#define GEQ_CHAIN_H

#include <math.h>
#include <stdint.h>

#include "geq_dsp.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
	geq_biquad_coefs coefs[GEQ_MAX_FILTERS];
	geq_biquad_state state[GEQ_MAX_CHANNELS][GEQ_MAX_FILTERS];
	int sections;       /* filters actually run, after the guard / 0 dB skip */
	double output_gain; /* linear preamp */
	double sample_rate;
	int active; /* 0: identity, tick returns x unchanged */
} geq_chain;

/* History to 0, inactive, unity gain. */
void geq_chain_reset(geq_chain *c);

/* Clamps and designs `set` for `sample_rate`. History of sections whose index
 * survives is kept (no click on a small edit); sections beyond the new count
 * are zeroed so re-growing never resumes from stale history. */
void geq_chain_configure(geq_chain *c, const geq_filter_set *set, double sample_rate);

/* 1 if every running section's history of channel `ch` is finite (always 1
 * for an inactive chain or ch >= GEQ_MAX_CHANNELS). A NaN/Inf that gets into
 * the history recirculates forever, so callers reset the chain on 0. */
int geq_chain_state_finite(const geq_chain *c, uint32_t ch);

/* One sample through channel `ch`, transposed direct form II per section.
 * Returns x unchanged when !active or ch >= GEQ_MAX_CHANNELS. */
static inline double geq_chain_tick(geq_chain *c, double x, uint32_t ch)
{
	if (!c->active || ch >= GEQ_MAX_CHANNELS) return x;
	geq_biquad_state *st = c->state[ch];
	for (int b = 0; b < c->sections; b++) {
		const geq_biquad_coefs *k = &c->coefs[b];
		const double y = k->b0 * x + st[b].z1;
		st[b].z1 = k->b1 * x - k->a1 * y + st[b].z2;
		st[b].z2 = k->b2 * x - k->a2 * y;
		x = y;
	}
	return x * c->output_gain;
}

/* Saturating conversion of a [-1, 1) double sample, as the stream code does. */
static inline int16_t geq_sat_s16(double v)
{
	const double s = v * 32768.0;
	if (s >= 32767.0) return INT16_MAX;
	if (s <= -32768.0) return INT16_MIN;
	return (int16_t)lrint(s);
}

static inline int32_t geq_sat_s32(double v)
{
	const double s = v * 2147483648.0;
	if (s >= 2147483647.0) return INT32_MAX;
	if (s <= -2147483648.0) return INT32_MIN;
	return (int32_t)llrint(s);
}

/* dB response of the configured chain (sections + preamp) at f. */
double geq_chain_response_db(const geq_chain *c, double f);

#ifdef __cplusplus
}
#endif

#endif
