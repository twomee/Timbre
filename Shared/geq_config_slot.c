#include "geq_config_slot.h"

#include <string.h>

void geq_config_slot_init(geq_config_slot *s)
{
	atomic_init(&s->seq, 0);
	atomic_init(&s->generation, 0);
	geq_config_default(&s->config);
}

void geq_config_slot_store(geq_config_slot *s, const geq_config *c)
{
	const uint32_t seq = atomic_load_explicit(&s->seq, memory_order_relaxed);
	atomic_store_explicit(&s->seq, seq + 1, memory_order_relaxed);
	atomic_thread_fence(memory_order_release);
	memcpy(&s->config, c, sizeof s->config);
	atomic_store_explicit(&s->seq, seq + 2, memory_order_release);
	atomic_fetch_add_explicit(&s->generation, 1, memory_order_release);
}

int geq_config_slot_load(const geq_config_slot *s, geq_config *out, uint32_t *generation)
{
	/* The atomics are only read; the cast drops const for C11 atomic loads,
	 * which older compilers declare on non-const pointers. */
	geq_config_slot *m = (geq_config_slot *)s;
	geq_config copy;

	for (int attempt = 0; attempt < GEQ_WIRE_MAX_RETRIES; attempt++) {
		const uint32_t gen = atomic_load_explicit(&m->generation, memory_order_acquire);
		const uint32_t s1 = atomic_load_explicit(&m->seq, memory_order_acquire);
		if (s1 & 1u) continue; /* a store is in progress */
		memcpy(&copy, &s->config, sizeof copy);
		atomic_thread_fence(memory_order_acquire);
		const uint32_t s2 = atomic_load_explicit(&m->seq, memory_order_relaxed);
		if (s1 != s2) continue; /* a store ran during the copy */

		*out = copy;
		*generation = gen;
		return 1;
	}
	return 0;
}
