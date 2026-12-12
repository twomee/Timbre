/*
 * geq_stream - per (AudioUnit, bus) state and the realtime render step.
 *
 * The registry is a fixed array scanned linearly. With at most a few dozen
 * live units a linear scan of pointer compares is cheaper than hashing and,
 * more importantly, needs no locks: slots are claimed with a CAS, so the render
 * thread can never block on a thread that holds a lock (priority inversion is
 * the classic cause of audio glitches).
 */
#ifndef GEQ_STREAM_H
#define GEQ_STREAM_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#include "geq_config_slot.h"
#include "geq_dsp.h"
#include "geq_policy.h"
#include "geq_xfade.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Each stream holds a geq_xfade (~9 KB), so the registry is ~600 KB of static
 * (zero-fill) memory per daemon; pages become resident only as slots are
 * claimed. */
#define GEQ_MAX_STREAMS 64
/* A slot untouched for this long may be recycled when the table is full. */
#define GEQ_STALE_NS (10ULL * 1000ULL * 1000ULL * 1000ULL)

enum { GEQ_SLOT_FREE = 0, GEQ_SLOT_CLAIMING = 1, GEQ_SLOT_READY = 2 };

typedef struct {
	_Atomic int slot_state;
	_Atomic uintptr_t unit;
	uint32_t bus;
	_Atomic int needs_describe; /* role/format must be (re)read */
	_Atomic uint64_t last_used_ns;

	/* Owned by the render thread of this unit. */
	geq_role role;
	geq_sample_kind kind;
	double sample_rate;
	uint32_t applied_generation; /* config slot generation in xf; 0 = none */
	int nesting_reported;        /* verbose "renders inside" line already logged */
	geq_xfade xf;
} geq_stream;

typedef struct {
	geq_stream streams[GEQ_MAX_STREAMS];
} geq_registry;

/* Same memory layout as CoreAudio's AudioBuffer (checked in Tweak.x). */
typedef struct {
	uint32_t channels;
	uint32_t byte_size;
	void *data;
} geq_audio_buffer;

/* Empties the registry (memset). Static storage is already an empty registry,
 * so the daemon skips this; tests use it to reuse one registry. */
void geq_registry_init(geq_registry *r);

/* Finds or claims the slot for (unit, bus). NULL if the table is full. */
geq_stream *geq_registry_acquire(geq_registry *r, uintptr_t unit, uint32_t bus, uint64_t now_ns);

/* Marks every slot of `unit` for re-description (format or init changed). */
void geq_registry_invalidate(geq_registry *r, uintptr_t unit);

/* Frees every slot of `unit` (instance disposed). */
void geq_registry_forget(geq_registry *r, uintptr_t unit);

/* Number of READY slots. For diagnostics and tests. */
size_t geq_registry_count(geq_registry *r);

/* Counts READY slots by role (SKIP is not counted). Diagnostic only: `role`
 * is owned by each stream's render thread and is read here without
 * synchronization, so a count may be momentarily stale or mid-update. Never
 * use it for a decision on the render path. */
void geq_registry_role_counts(geq_registry *r, int *mixers, int *outputs);

/* Stores what the stream is. Resets the crossfade (identity, new sample rate)
 * and sets applied_generation = 0, so the next render reloads the config. */
void geq_stream_describe(geq_stream *s, geq_role role, geq_sample_kind kind, double sample_rate);

/*
 * Equalizes one rendered block in place. If the slot's generation differs from
 * applied_generation, loads it and calls geq_xfade_set with the config's eq (or
 * an empty set when !enabled, which fades to bit-exact bypass); a load that
 * keeps tearing leaves the current filters for this block. Generation 0 (never
 * published) is never loaded, so the stream stays bit-exact. Processes through
 * the xfade, then advances it once. If a processed channel's filter history
 * is no longer finite (a NaN/Inf got in), the whole block is muted, the xfade
 * is reset to identity and applied_generation set to 0, so the config fades
 * back in from the next block. Returns 1 if audio was modified.
 */
int geq_stream_render(geq_stream *s, const geq_config_slot *slot, geq_audio_buffer *buffers,
                      uint32_t buffer_count, uint32_t frames);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_STREAM_H */
