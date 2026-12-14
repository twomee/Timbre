#include "geq_stream.h"

#include <string.h>

#include "geq_settings.h"

void geq_registry_init(geq_registry *r)
{
	memset(r, 0, sizeof(*r));
}

static void claim_slot(geq_stream *s, uintptr_t unit, uint32_t bus, uint64_t now_ns)
{
	atomic_store_explicit(&s->unit, unit, memory_order_relaxed);
	s->bus = bus;
	s->role = GEQ_ROLE_SKIP;
	s->kind = GEQ_KIND_UNSUPPORTED;
	s->sample_rate = 0.0;
	s->applied_word = 0;
	memset(&s->eq, 0, sizeof(s->eq));
	atomic_store_explicit(&s->needs_describe, 1, memory_order_relaxed);
	atomic_store_explicit(&s->last_used_ns, now_ns, memory_order_relaxed);
	atomic_store_explicit(&s->slot_state, GEQ_SLOT_READY, memory_order_release);
}

geq_stream *geq_registry_acquire(geq_registry *r, uintptr_t unit, uint32_t bus, uint64_t now_ns)
{
	/* 1. Existing slot. */
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		if (atomic_load_explicit(&s->slot_state, memory_order_acquire) != GEQ_SLOT_READY)
			continue;
		if (atomic_load_explicit(&s->unit, memory_order_relaxed) == unit && s->bus == bus) {
			atomic_store_explicit(&s->last_used_ns, now_ns, memory_order_relaxed);
			return s;
		}
	}

	/* 2. Free slot. */
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		int expected = GEQ_SLOT_FREE;
		if (atomic_compare_exchange_strong_explicit(&s->slot_state, &expected,
		                                            GEQ_SLOT_CLAIMING, memory_order_acq_rel,
		                                            memory_order_relaxed)) {
			claim_slot(s, unit, bus, now_ns);
			return s;
		}
	}

	/* 3. Recycle the stalest slot, if it is really stale. Units disposed
	 * through a path we do not hook would otherwise leak slots forever. */
	geq_stream *oldest = NULL;
	uint64_t oldest_ns = UINT64_MAX;
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		const uint64_t t = atomic_load_explicit(&s->last_used_ns, memory_order_relaxed);
		if (t < oldest_ns) {
			oldest_ns = t;
			oldest = s;
		}
	}
	if (oldest && now_ns > oldest_ns && now_ns - oldest_ns > GEQ_STALE_NS) {
		int expected = GEQ_SLOT_READY;
		if (atomic_compare_exchange_strong_explicit(&oldest->slot_state, &expected,
		                                            GEQ_SLOT_CLAIMING, memory_order_acq_rel,
		                                            memory_order_relaxed)) {
			claim_slot(oldest, unit, bus, now_ns);
			return oldest;
		}
	}

	return NULL;
}

void geq_registry_invalidate(geq_registry *r, uintptr_t unit)
{
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		if (atomic_load_explicit(&s->slot_state, memory_order_acquire) == GEQ_SLOT_READY &&
		    atomic_load_explicit(&s->unit, memory_order_relaxed) == unit)
			atomic_store_explicit(&s->needs_describe, 1, memory_order_release);
	}
}

void geq_registry_forget(geq_registry *r, uintptr_t unit)
{
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		int expected = GEQ_SLOT_READY;
		if (atomic_load_explicit(&s->unit, memory_order_relaxed) != unit) continue;
		if (atomic_compare_exchange_strong_explicit(&s->slot_state, &expected,
		                                            GEQ_SLOT_CLAIMING, memory_order_acq_rel,
		                                            memory_order_relaxed)) {
			atomic_store_explicit(&s->unit, 0, memory_order_relaxed);
			atomic_store_explicit(&s->last_used_ns, 0, memory_order_relaxed);
			atomic_store_explicit(&s->slot_state, GEQ_SLOT_FREE, memory_order_release);
		}
	}
}

size_t geq_registry_count(geq_registry *r)
{
	size_t n = 0;
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++)
		if (atomic_load_explicit(&r->streams[i].slot_state, memory_order_acquire) ==
		    GEQ_SLOT_READY)
			n++;
	return n;
}

void geq_stream_describe(geq_stream *s, geq_role role, geq_sample_kind kind, double sample_rate)
{
	s->role = role;
	s->kind = kind;
	s->sample_rate = sample_rate;
	s->applied_word = 0; /* force geq_eq_configure on next render */
	s->nesting_reported = 0;
	geq_eq_reset(&s->eq);
	atomic_store_explicit(&s->needs_describe, 0, memory_order_release);
}

static size_t bytes_per_sample(geq_sample_kind kind)
{
	switch (kind) {
	case GEQ_KIND_F32:
		return sizeof(float);
	case GEQ_KIND_S16:
		return sizeof(int16_t);
	case GEQ_KIND_S32:
		return sizeof(int32_t);
	default:
		return 0;
	}
}

static void process_channel(geq_eq *eq, geq_sample_kind kind, void *base, uint32_t frames,
                            uint32_t stride, uint32_t offset, uint32_t channel)
{
	switch (kind) {
	case GEQ_KIND_F32:
		geq_eq_process_f32(eq, (float *)base + offset, frames, stride, channel);
		break;
	case GEQ_KIND_S16:
		geq_eq_process_s16(eq, (int16_t *)base + offset, frames, stride, channel);
		break;
	case GEQ_KIND_S32:
		geq_eq_process_s32(eq, (int32_t *)base + offset, frames, stride, channel);
		break;
	default:
		break;
	}
}

int geq_stream_render(geq_stream *s, uint64_t settings_word, geq_audio_buffer *buffers,
                      uint32_t buffer_count, uint32_t frames)
{
	const size_t bps = bytes_per_sample(s->kind);
	if (bps == 0 || !buffers || buffer_count == 0 || frames == 0) return 0;

	if (settings_word != s->applied_word) {
		geq_settings settings;
		geq_settings_unpack(settings_word, &settings);
		geq_eq_configure(&s->eq, &settings.eq, s->sample_rate);
		s->applied_word = settings_word;
	}
	if (!s->eq.active) return 0;

	/* Channels are numbered across buffers: planar stereo is two buffers of
	 * one channel each, interleaved stereo is one buffer of two. */
	uint32_t channel_base = 0;
	int touched = 0;

	for (uint32_t b = 0; b < buffer_count; b++) {
		geq_audio_buffer *buf = &buffers[b];
		const uint32_t nch = buf->channels ? buf->channels : 1;

		if (buf->data && buf->byte_size > 0) {
			uint32_t avail = (uint32_t)(buf->byte_size / (bps * nch));
			if (avail > frames) avail = frames;

			for (uint32_t c = 0; c < nch && avail > 0; c++) {
				const uint32_t channel = channel_base + c;
				if (channel >= GEQ_MAX_CHANNELS) break; /* surround beyond 7.1 */
				process_channel(&s->eq, s->kind, buf->data, avail, nch, c, channel);
				touched = 1;
			}
		}
		channel_base += nch;
	}

	return touched;
}
