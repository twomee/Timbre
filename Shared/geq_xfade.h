/*
 * geq_xfade - click-free switching between two geq_chain instances.
 *
 * A new filter set is designed into the chain that is NOT current, seeded with
 * the current chain's history (warm start; a channel whose history is not
 * finite starts from zero instead), and the output is mixed from old to
 * new with a linear gain over GEQ_XFADE_MS. A set that arrives mid-fade is
 * queued (latest wins) and starts at the block boundary where the fade ends.
 *
 * Realtime-safe: fixed size, no allocation, no locks, no logging.
 *
 * Per render block: geq_xfade_process_<kind> for each channel (same fade
 * position for all of them), then geq_xfade_advance once.
 */
#ifndef GEQ_XFADE_H
#define GEQ_XFADE_H

#include <stdint.h>

#include "geq_chain.h"

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_XFADE_MS 20.0

typedef struct {
	geq_chain chains[2];
	int current;       /* index of the chain being faded FROM (or the only one) */
	uint32_t fade_pos; /* frames into the fade; == fade_len when idle */
	uint32_t fade_len;
	int pending; /* a set arrived during a fade */
	geq_filter_set pending_set;
	double sample_rate;
} geq_xfade;

/* Identity, no fade, no pending; records sample_rate and the fade length. */
void geq_xfade_reset(geq_xfade *x, double sample_rate);

/* Starts a fade to `set`, or queues it if a fade is running (latest wins). */
void geq_xfade_set(geq_xfade *x, const geq_filter_set *set);

/* 0: processing would be an identity; callers may skip it (bit-exact bypass). */
int geq_xfade_needs_processing(const geq_xfade *x);

/* Process one channel of a block starting at fade_pos; does NOT advance. */
void geq_xfade_process_f32(geq_xfade *x, float *data, uint32_t frames, uint32_t stride,
                           uint32_t ch);
void geq_xfade_process_s16(geq_xfade *x, int16_t *data, uint32_t frames, uint32_t stride,
                           uint32_t ch);
void geq_xfade_process_s32(geq_xfade *x, int32_t *data, uint32_t frames, uint32_t stride,
                           uint32_t ch);

/* 1 if the history of channel `ch` is finite in every chain that is running
 * (both while fading). Realtime safe. */
int geq_xfade_channel_finite(const geq_xfade *x, uint32_t ch);

/* Once per block after all channels: moves fade_pos, finishes the fade
 * (current flips), then starts the pending set if any. */
void geq_xfade_advance(geq_xfade *x, uint32_t frames);

#ifdef __cplusplus
}
#endif

#endif
