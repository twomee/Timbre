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

#include "geq_dsp.h"
#include "geq_policy.h"

#ifdef __cplusplus
extern "C" {
#endif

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
	uint64_t applied_word; /* settings word the EQ was configured with */
	int nesting_reported;  /* verbose "renders inside" line already logged */
	geq_eq eq;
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

void geq_registry_init(geq_registry *r);

/* Finds or claims the slot for (unit, bus). NULL if the table is full. */
geq_stream *geq_registry_acquire(geq_registry *r, uintptr_t unit, uint32_t bus, uint64_t now_ns);

/* Marks every slot of `unit` for re-description (format or init changed). */
void geq_registry_invalidate(geq_registry *r, uintptr_t unit);

/* Frees every slot of `unit` (instance disposed). */
void geq_registry_forget(geq_registry *r, uintptr_t unit);

/* Number of READY slots. For diagnostics and tests. */
size_t geq_registry_count(geq_registry *r);

/* Stores what the stream is. Resets filter history and forces reconfigure. */
void geq_stream_describe(geq_stream *s, geq_role role, geq_sample_kind kind, double sample_rate);

/*
 * Equalizes one rendered block in place. `settings_word` is the latest packed
 * settings; the EQ is reconfigured only when it (or the format) changed.
 * Returns 1 if audio was modified.
 */
int geq_stream_render(geq_stream *s, uint64_t settings_word, geq_audio_buffer *buffers,
                      uint32_t buffer_count, uint32_t frames);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_STREAM_H */
