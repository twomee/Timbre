/*
 * geq_config_slot - the daemon's current geq_config, handed from the settings
 * queue (single writer) to the render threads (many readers) without locks.
 *
 * A seqlock: the writer makes `seq` odd, copies, makes it even again, then
 * bumps `generation`. A reader copies between two reads of `seq` and accepts
 * the copy only if `seq` was even and unchanged. Readers never block and never
 * write, so a render thread cannot be stalled by the settings queue (priority
 * inversion); at worst it keeps its current filters for one more block.
 *
 * Memory ordering (the standard C11 seqlock, Boehm 2012):
 *   store: seq+1 (relaxed); fence(release); copy; seq+1 (release);
 *          generation+1 (release)
 *   load:  gen (acquire); s1 = seq (acquire), odd -> retry; copy;
 *          fence(acquire); s2 = seq (relaxed); s1 == s2 -> success
 * The plain copy of `config` races with a concurrent store by design: a torn
 * copy is detected by the seq check and thrown away, never used.
 *
 * `generation` is read BEFORE the copy: if the reader sees generation N, the
 * store that produced N has completed, so the copy is at least that new. The
 * reverse pairing (an old generation with a newer config) only costs one
 * redundant reload of identical settings on the next block.
 */
#ifndef GEQ_CONFIG_SLOT_H
#define GEQ_CONFIG_SLOT_H

#include <stdatomic.h>
#include <stdint.h>

#include "geq_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Single writer (the daemon's serial settings queue), many readers (render threads). */
typedef struct {
	_Atomic uint32_t seq;        /* odd while a store is in progress */
	_Atomic uint32_t generation; /* 0 = never stored */
	geq_config config;
} geq_config_slot;

/* generation 0, config = geq_config_default. Not concurrent with anything. */
void geq_config_slot_init(geq_config_slot *s);

/* Writer only (one thread at a time). generation++ after the copy is visible. */
void geq_config_slot_store(geq_config_slot *s, const geq_config *c);

/* Realtime safe. 1 and a copy on success; 0 if a store kept tearing the copy
 * (GEQ_WIRE_MAX_RETRIES attempts), with *out and *generation untouched.
 * The render thread keeps its current filters then. */
int geq_config_slot_load(const geq_config_slot *s, geq_config *out, uint32_t *generation);

/* Cheap per-block check for "anything new?". */
static inline uint32_t geq_config_slot_generation(const geq_config_slot *s)
{
	return atomic_load_explicit(&((geq_config_slot *)s)->generation, memory_order_acquire);
}

#ifdef __cplusplus
}
#endif

#endif /* GEQ_CONFIG_SLOT_H */
