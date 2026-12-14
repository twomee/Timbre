#include "geq_xfade.h"

#include <math.h>
#include <string.h>

static uint32_t fade_len_for(double sample_rate)
{
	const long n = lround(GEQ_XFADE_MS * sample_rate / 1000.0);
	return n < 1 ? 1u : (uint32_t)n;
}

static int fading(const geq_xfade *x)
{
	return x->fade_pos < x->fade_len;
}

static int row_finite(const geq_biquad_state row[GEQ_MAX_FILTERS])
{
	for (int b = 0; b < GEQ_MAX_FILTERS; b++)
		if (!isfinite(row[b].z1) || !isfinite(row[b].z2)) return 0;
	return 1;
}

void geq_xfade_reset(geq_xfade *x, double sample_rate)
{
	geq_chain_reset(&x->chains[0]);
	geq_chain_reset(&x->chains[1]);
	x->current = 0;
	x->sample_rate = sample_rate;
	x->fade_len = fade_len_for(sample_rate);
	x->fade_pos = x->fade_len;
	x->pending = 0;
}

void geq_xfade_set(geq_xfade *x, const geq_filter_set *set)
{
	if (fading(x)) {
		x->pending_set = *set;
		x->pending = 1;
		return;
	}

	geq_chain *cur = &x->chains[x->current];
	geq_chain *target = &x->chains[1 - x->current];

	/* Warm start: the target inherits the current history, so unchanged
	 * sections continue seamlessly. configure keeps surviving indices and
	 * zeroes the rest. A bypassed current chain has no history to inherit. */
	if (cur->active) {
		/* Never inherit a non-finite history: it would recirculate in the
		 * new chain forever. Such a channel starts from silence instead. */
		for (uint32_t ch = 0; ch < GEQ_MAX_CHANNELS; ch++) {
			if (row_finite(cur->state[ch]))
				memcpy(target->state[ch], cur->state[ch], sizeof target->state[ch]);
			else
				memset(target->state[ch], 0, sizeof target->state[ch]);
		}
	} else {
		memset(target->state, 0, sizeof target->state);
	}
	geq_chain_configure(target, set, x->sample_rate);

	if (!cur->active && !target->active) {
		/* Identity to identity: nothing to fade. */
		x->current = 1 - x->current;
		return;
	}
	x->fade_pos = 0;
}

int geq_xfade_needs_processing(const geq_xfade *x)
{
	return fading(x) || x->chains[x->current].active;
}

/* One sample through the idle chain, or mixed old -> new while fading. */
static inline double xfade_tick(geq_xfade *x, double in, uint32_t ch, uint32_t i)
{
	geq_chain *cur = &x->chains[x->current];
	if (!fading(x)) return geq_chain_tick(cur, in, ch);

	uint32_t pos = x->fade_pos + i;
	if (pos > x->fade_len) pos = x->fade_len; /* block runs past the fade end */
	const double g = (double)pos / (double)x->fade_len;
	const double old_y = geq_chain_tick(cur, in, ch);
	const double new_y = geq_chain_tick(&x->chains[1 - x->current], in, ch);
	return (1.0 - g) * old_y + g * new_y;
}

void geq_xfade_process_f32(geq_xfade *x, float *data, uint32_t frames, uint32_t stride, uint32_t ch)
{
	if (!geq_xfade_needs_processing(x) || ch >= GEQ_MAX_CHANNELS) return;
	for (uint32_t i = 0; i < frames; i++)
		data[(size_t)i * stride] =
		        (float)xfade_tick(x, (double)data[(size_t)i * stride], ch, i);
}

void geq_xfade_process_s16(geq_xfade *x, int16_t *data, uint32_t frames, uint32_t stride,
                           uint32_t ch)
{
	if (!geq_xfade_needs_processing(x) || ch >= GEQ_MAX_CHANNELS) return;
	for (uint32_t i = 0; i < frames; i++) {
		const double in = (double)data[(size_t)i * stride] / 32768.0;
		data[(size_t)i * stride] = geq_sat_s16(xfade_tick(x, in, ch, i));
	}
}

void geq_xfade_process_s32(geq_xfade *x, int32_t *data, uint32_t frames, uint32_t stride,
                           uint32_t ch)
{
	if (!geq_xfade_needs_processing(x) || ch >= GEQ_MAX_CHANNELS) return;
	for (uint32_t i = 0; i < frames; i++) {
		const double in = (double)data[(size_t)i * stride] / 2147483648.0;
		data[(size_t)i * stride] = geq_sat_s32(xfade_tick(x, in, ch, i));
	}
}

int geq_xfade_channel_finite(const geq_xfade *x, uint32_t ch)
{
	if (!geq_chain_state_finite(&x->chains[x->current], ch)) return 0;
	return !fading(x) || geq_chain_state_finite(&x->chains[1 - x->current], ch);
}

void geq_xfade_advance(geq_xfade *x, uint32_t frames)
{
	if (!fading(x)) return;
	const uint64_t pos = (uint64_t)x->fade_pos + frames;
	if (pos < x->fade_len) {
		x->fade_pos = (uint32_t)pos;
		return;
	}
	x->fade_pos = x->fade_len;
	x->current = 1 - x->current;
	if (x->pending) {
		x->pending = 0;
		geq_xfade_set(x, &x->pending_set);
	}
}
