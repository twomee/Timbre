/*
 * geq_config_slot (the daemon's seqlock-protected copy of the published config)
 * and geq_stream_render on top of it: the render thread picks up a new
 * generation, crossfades to it, and stays bit-exact until anything is published.
 */
#include <math.h>
#include <stdint.h>
#include <string.h>

#include "../Shared/geq_config_slot.h"
#include "../Shared/geq_stream.h"
#include "check.h"

enum { FS = 48000, BLOCK = 512 };

static geq_registry g_reg; /* large; keep off the stack */
static geq_config_slot g_slot;

static geq_config peak_1k_config(double gain_db)
{
	geq_config c;
	geq_config_default(&c);
	c.eq.count = 1;
	c.eq.filters[0].type = GEQ_FILTER_PEAK;
	c.eq.filters[0].freq_hz = 1000.0;
	c.eq.filters[0].gain_db = gain_db;
	c.eq.filters[0].q = 1.0;
	return c;
}

static geq_stream *fresh_stream(uintptr_t unit, double fs)
{
	geq_registry_init(&g_reg);
	geq_stream *s = geq_registry_acquire(&g_reg, unit, 0, 1);
	if (s) geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, fs);
	return s;
}

/* Renders `n` frames of a 1 kHz sine (planar mono) in BLOCK-sized blocks into
 * buf, starting at sample index `at` of the signal. */
static void render_sine(geq_stream *s, float *buf, int at, int n, double fs)
{
	for (int i = 0; i < n; i++)
		buf[i] = (float)(0.25 * sin(2.0 * M_PI * 1000.0 * (at + i) / fs));
	for (int done = 0; done < n; done += BLOCK) {
		const int len = (n - done < BLOCK) ? n - done : BLOCK;
		geq_audio_buffer ab = {1, (uint32_t)(len * sizeof(float)), buf + done};
		geq_stream_render(s, &g_slot, &ab, 1, (uint32_t)len);
	}
}

static double rms_gain_db(const float *buf, int at, int from, int to, double fs)
{
	double in = 0, out = 0;
	for (int i = from; i < to; i++) {
		const double x = 0.25 * sin(2.0 * M_PI * 1000.0 * (at + i) / fs);
		in += x * x;
		out += (double)buf[i] * buf[i];
	}
	return 10.0 * log10(out / in);
}

/* ------------------------------------------------------------------ slot */

static void test_config_slot_starts_empty(void)
{
	geq_config_slot_init(&g_slot);
	CHECK(geq_config_slot_generation(&g_slot) == 0);

	geq_config out, def;
	memset(&out, 0x5a, sizeof out);
	geq_config_default(&def);
	uint32_t gen = 99;
	CHECK(geq_config_slot_load(&g_slot, &out, &gen) == 1);
	CHECK(gen == 0);
	CHECK(memcmp(&out, &def, sizeof def) == 0);
}

static void test_config_slot_store_then_load(void)
{
	geq_config_slot_init(&g_slot);
	geq_config in = peak_1k_config(6.0), out;
	in.target = GEQ_TARGET_MIXER;
	in.verbose = 1;
	uint32_t gen = 0;

	geq_config_slot_store(&g_slot, &in);
	CHECK(geq_config_slot_generation(&g_slot) == 1);
	CHECK(geq_config_slot_load(&g_slot, &out, &gen) == 1);
	CHECK(gen == 1);
	CHECK(memcmp(&out, &in, sizeof in) == 0);

	in.eq.filters[0].gain_db = -3.0;
	geq_config_slot_store(&g_slot, &in);
	CHECK(geq_config_slot_load(&g_slot, &out, &gen) == 1);
	CHECK(gen == 2);
	CHECK(out.eq.filters[0].gain_db == -3.0);
	CHECK(atomic_load(&g_slot.seq) % 2 == 0);
}

static void test_config_slot_load_fails_while_writer_stuck(void)
{
	geq_config_slot_init(&g_slot);
	const geq_config in = peak_1k_config(6.0);
	geq_config_slot_store(&g_slot, &in);

	/* A writer that never finishes: seq stays odd. */
	atomic_fetch_add(&g_slot.seq, 1);
	geq_config out, before;
	memset(&out, 0x5a, sizeof out);
	before = out;
	uint32_t gen = 77;
	CHECK(geq_config_slot_load(&g_slot, &out, &gen) == 0);
	CHECK(gen == 77);
	CHECK(memcmp(&out, &before, sizeof out) == 0);
}

/* ---------------------------------------------------------------- render */

static void test_render_without_published_config_is_bit_exact(void)
{
	/* Review Focus 4: nothing published -> the daemon must be transparent. */
	geq_config_slot_init(&g_slot);
	geq_stream *s = fresh_stream(0x100, FS);
	CHECK(s != NULL);
	if (!s) return;

	float left[256], right[256], ref_l[256], ref_r[256];
	for (int i = 0; i < 256; i++) {
		left[i] = ref_l[i] = (float)sin(0.1 * i);
		right[i] = ref_r[i] = (float)cos(0.07 * i);
	}
	geq_audio_buffer planar[2] = {{1, sizeof left, left}, {1, sizeof right, right}};
	CHECK(geq_stream_render(s, &g_slot, planar, 2, 256) == 0);
	CHECK(memcmp(left, ref_l, sizeof left) == 0);
	CHECK(memcmp(right, ref_r, sizeof right) == 0);
	CHECK(s->applied_generation == 0);
}

static void test_render_applies_new_generation_with_fade(void)
{
	enum { N = 48000 };
	static float buf[N];
	geq_config_slot_init(&g_slot);
	geq_stream *s = fresh_stream(0x200, FS);
	CHECK(s != NULL);
	if (!s) return;

	const geq_config c = peak_1k_config(6.0);
	geq_config_slot_store(&g_slot, &c);
	render_sine(s, buf, 0, N, FS);
	CHECK(s->applied_generation == 1);
	CHECK_NEAR(rms_gain_db(buf, 0, N / 2, N, FS), 6.0, 0.1);

	/* The first block faded in rather than jumping: early samples are closer
	 * to the input than the settled +6 dB output. */
	const double early = fabs((double)buf[12]) / (0.25 * fabs(sin(2.0 * M_PI * 12 / 48.0)));
	CHECK(early < 1.5);
}

static void test_render_disabled_fades_to_bypass(void)
{
	enum { N = 8192 };
	static float buf[N], ref[N];
	geq_config_slot_init(&g_slot);
	geq_stream *s = fresh_stream(0x300, FS);
	CHECK(s != NULL);
	if (!s) return;

	geq_config c = peak_1k_config(6.0);
	geq_config_slot_store(&g_slot, &c);
	render_sine(s, buf, 0, N, FS);

	c.enabled = 0;
	geq_config_slot_store(&g_slot, &c);
	render_sine(s, buf, N, N, FS); /* the fade to bypass runs here */
	CHECK(s->applied_generation == 2);

	for (int i = 0; i < N; i++)
		buf[i] = ref[i] = (float)(0.25 * sin(2.0 * M_PI * 1000.0 * (2 * N + i) / FS));
	geq_audio_buffer ab = {1, sizeof buf, buf};
	CHECK(geq_stream_render(s, &g_slot, &ab, 1, N) == 0);
	CHECK(memcmp(buf, ref, sizeof buf) == 0);
}

static void test_render_redescribe_resets_fade(void)
{
	enum { N = 4096 };
	static float buf[N];
	geq_config_slot_init(&g_slot);
	geq_stream *s = fresh_stream(0x400, FS);
	CHECK(s != NULL);
	if (!s) return;

	const geq_config c = peak_1k_config(12.0);
	geq_config_slot_store(&g_slot, &c);
	render_sine(s, buf, 0, 256, FS); /* mid-fade: 20 ms is 960 frames */
	CHECK(s->applied_generation == 1);

	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0);
	CHECK(s->applied_generation == 0);
	CHECK(s->xf.sample_rate == 44100.0);

	render_sine(s, buf, 0, N, 44100.0);
	int finite = 1;
	for (int i = 0; i < N; i++)
		if (!isfinite(buf[i])) finite = 0;
	CHECK(finite);
	CHECK(s->applied_generation == 1);
}

static void test_render_keeps_filters_while_writer_stuck(void)
{
	enum { N = 4096 };
	static float buf[N];
	geq_config_slot_init(&g_slot);
	geq_stream *s = fresh_stream(0x500, FS);
	CHECK(s != NULL);
	if (!s) return;

	geq_config c = peak_1k_config(6.0);
	geq_config_slot_store(&g_slot, &c);
	render_sine(s, buf, 0, N, FS);
	CHECK(s->applied_generation == 1);

	/* A new generation whose store never finishes: the load keeps tearing,
	 * so the stream stays on +6 dB and retries on the next block. */
	c.eq.filters[0].gain_db = -6.0;
	geq_config_slot_store(&g_slot, &c);
	atomic_fetch_add(&g_slot.seq, 1);
	render_sine(s, buf, N, N, FS);
	CHECK(s->applied_generation == 1);
	CHECK_NEAR(rms_gain_db(buf, N, N / 2, N, FS), 6.0, 0.1);

	atomic_fetch_add(&g_slot.seq, 1); /* the writer finishes */
	render_sine(s, buf, 2 * N, N, FS);
	CHECK(s->applied_generation == 2);
	CHECK_NEAR(rms_gain_db(buf, 2 * N, N / 2, N, FS), -6.0, 0.1);
}

void run_config_slot_tests(void)
{
	RUN(test_config_slot_starts_empty);
	RUN(test_config_slot_store_then_load);
	RUN(test_config_slot_load_fails_while_writer_stuck);
	RUN(test_render_without_published_config_is_bit_exact);
	RUN(test_render_applies_new_generation_with_fade);
	RUN(test_render_disabled_fades_to_bypass);
	RUN(test_render_redescribe_resets_fade);
	RUN(test_render_keeps_filters_while_writer_stuck);
}
