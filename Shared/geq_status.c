#include "geq_status.h"

#define LOADED_BIT  (1ULL << 63)
#define LISTEN_BIT  (1ULL << 34)
#define TOKENS_BIT  (1ULL << 33)
#define ACTIVE_BIT  (1ULL << 32)
#define NESTING_BIT (1ULL << 31)
#define AGE_SHIFT   28
#define OUT_SHIFT   22
#define MIX_SHIFT   16
#define COUNT_MAX   63
#define NS_PER_S    1000000000ULL

static uint64_t clamp_count(int n)
{
	return n < 0 ? 0 : n > COUNT_MAX ? COUNT_MAX : (uint64_t)n;
}

uint64_t geq_status_pack(const geq_status *s)
{
	uint64_t w = LOADED_BIT;
	if (s->listening) w |= LISTEN_BIT;
	if (s->tokens_ok) w |= TOKENS_BIT;
	if (s->active) w |= ACTIVE_BIT;
	if (s->nesting_seen) w |= NESTING_BIT;
	w |= ((uint64_t)s->last_render & 7) << AGE_SHIFT;
	w |= clamp_count(s->output_streams) << OUT_SHIFT;
	w |= clamp_count(s->mixer_streams) << MIX_SHIFT;
	w |= s->generation;
	return w;
}

int geq_status_unpack(uint64_t word, geq_status *s)
{
	if (!(word & LOADED_BIT)) return 0;
	s->loaded = 1;
	s->listening = (word & LISTEN_BIT) != 0;
	s->tokens_ok = (word & TOKENS_BIT) != 0;
	s->active = (word & ACTIVE_BIT) != 0;
	s->nesting_seen = (word & NESTING_BIT) != 0;
	s->last_render = (geq_age)((word >> AGE_SHIFT) & 7);
	s->output_streams = (int)((word >> OUT_SHIFT) & COUNT_MAX);
	s->mixer_streams = (int)((word >> MIX_SHIFT) & COUNT_MAX);
	s->generation = (uint16_t)(word & 0xFFFF);
	return 1;
}

geq_age geq_age_bucket(uint64_t now_ns, uint64_t last_ns)
{
	if (last_ns == 0) return GEQ_AGE_NEVER;
	if (now_ns < last_ns) return GEQ_AGE_UNDER_1S;
	const uint64_t age = now_ns - last_ns;
	if (age < NS_PER_S) return GEQ_AGE_UNDER_1S;
	if (age < 10 * NS_PER_S) return GEQ_AGE_UNDER_10S;
	if (age < 60 * NS_PER_S) return GEQ_AGE_UNDER_60S;
	return GEQ_AGE_OLDER;
}
