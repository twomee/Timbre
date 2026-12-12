#include "geq_stream.h"

#include <string.h>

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
	s->applied_generation = 0;
	s->nesting_reported = 0;
	geq_xfade_reset(&s->xf, 0.0);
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

void geq_registry_role_counts(geq_registry *r, int *mixers, int *outputs)
{
	int m = 0, o = 0;
	for (size_t i = 0; i < GEQ_MAX_STREAMS; i++) {
		geq_stream *s = &r->streams[i];
		if (atomic_load_explicit(&s->slot_state, memory_order_acquire) != GEQ_SLOT_READY)
			continue;
		const geq_role role = s->role; /* unsynchronized by design: diagnostic */
		if (role == GEQ_ROLE_MIXER)
			m++;
		else if (role == GEQ_ROLE_OUTPUT)
			o++;
	}
	*mixers = m;
	*outputs = o;
}

void geq_stream_describe(geq_stream *s, geq_role role, geq_sample_kind kind, double sample_rate)
{
	s->role = role;
	s->kind = kind;
	s->sample_rate = sample_rate;
	s->applied_generation = 0; /* reload the config on the next render */
	s->nesting_reported = 0;
	geq_xfade_reset(&s->xf, sample_rate);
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

static void process_channel(geq_xfade *xf, geq_sample_kind kind, void *base, uint32_t frames,
                            uint32_t stride, uint32_t offset, uint32_t channel)
{
	switch (kind) {
	case GEQ_KIND_F32:
		geq_xfade_process_f32(xf, (float *)base + offset, frames, stride, channel);
		break;
	case GEQ_KIND_S16:
		geq_xfade_process_s16(xf, (int16_t *)base + offset, frames, stride, channel);
		break;
	case GEQ_KIND_S32:
		geq_xfade_process_s32(xf, (int32_t *)base + offset, frames, stride, channel);
		break;
	default:
		break;
	}
}

/* Picks up a newly published config. On a torn load the current filters stay
 * and applied_generation is unchanged, so the next block retries. */
static void sync_config(geq_stream *s, const geq_config_slot *slot)
{
	if (geq_config_slot_generation(slot) == s->applied_generation) return;

	geq_config cfg;
	uint32_t gen = 0;
	if (!geq_config_slot_load(slot, &cfg, &gen)) return;

	if (cfg.enabled) {
		geq_xfade_set(&s->xf, &cfg.eq);
	} else {
		static const geq_filter_set bypass; /* no filters, preamp 0 dB */
		geq_xfade_set(&s->xf, &bypass);
	}
	s->applied_generation = gen;
}

/* Mutes the first `frames` frames of every buffer (all channels). */
static void zero_block(geq_audio_buffer *buffers, uint32_t buffer_count, uint32_t frames,
                       size_t bps)
{
	for (uint32_t b = 0; b < buffer_count; b++) {
		geq_audio_buffer *buf = &buffers[b];
		const uint32_t nch = buf->channels ? buf->channels : 1;
		if (!buf->data || buf->byte_size == 0) continue;
		size_t bytes = (size_t)frames * nch * bps;
		if (bytes > buf->byte_size) bytes = buf->byte_size;
		memset(buf->data, 0, bytes);
	}
}

int geq_stream_render(geq_stream *s, const geq_config_slot *slot, geq_audio_buffer *buffers,
                      uint32_t buffer_count, uint32_t frames)
{
	const size_t bps = bytes_per_sample(s->kind);
	if (bps == 0 || !slot || !buffers || buffer_count == 0 || frames == 0) return 0;

	sync_config(s, slot);
	if (!geq_xfade_needs_processing(&s->xf)) return 0;

	/* Channels are numbered across buffers: planar stereo is two buffers of
	 * one channel each, interleaved stereo is one buffer of two. */
	uint32_t channel_base = 0;
	uint32_t processed = 0; /* channels 0..processed-1 went through the xfade */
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
				process_channel(&s->xf, s->kind, buf->data, avail, nch, c, channel);
				if (channel + 1 > processed) processed = channel + 1;
				touched = 1;
			}
		}
		channel_base += nch;
	}

	/* A NaN/Inf (from the source or an overflow) that reached a filter's
	 * history would recirculate forever and silence or blast this stream
	 * for good. Mute this block and restart from identity; the current
	 * config fades back in from the next block (applied_generation 0
	 * forces the reload). */
	for (uint32_t ch = 0; ch < processed; ch++) {
		if (geq_xfade_channel_finite(&s->xf, ch)) continue;
		zero_block(buffers, buffer_count, frames, bps);
		geq_xfade_reset(&s->xf, s->sample_rate);
		s->applied_generation = 0;
		return 1;
	}

	/* Once per block, after every channel saw the same fade position. */
	geq_xfade_advance(&s->xf, frames);
	return touched;
}
