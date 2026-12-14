#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "../Shared/geq_xfade.h"
#include "check.h"

enum { FS = 48000, BLOCK = 256, MAXN = 40000 };
#define AMP 0.5

static geq_xfade g_x; /* large; keep off the stack */
static float g_out[MAXN];
static int g_pos; /* running sample index of the test signal */

static geq_filter_set make_set(int count, double gain_db)
{
	geq_filter_set s;
	memset(&s, 0, sizeof s);
	s.count = count;
	for (int i = 0; i < count; i++) {
		s.filters[i].type = GEQ_FILTER_PEAK;
		s.filters[i].freq_hz = 1000.0 / (1 + i);
		s.filters[i].gain_db = gain_db;
		s.filters[i].q = 1.0;
	}
	return s;
}

/* Runs `frames` of the 1 kHz sine through channel 0 in BLOCK-sized blocks
 * (process, then advance), appending to g_out starting at `at`. */
static void run(geq_xfade *x, int at, int frames)
{
	for (int done = 0; done < frames; done += BLOCK) {
		const int n = (frames - done < BLOCK) ? frames - done : BLOCK;
		float *p = g_out + at + done;
		for (int i = 0; i < n; i++)
			p[i] = (float)(AMP * sin(2.0 * M_PI * 1000.0 * g_pos++ / FS));
		geq_xfade_process_f32(x, p, (uint32_t)n, 1, 0);
		geq_xfade_advance(x, (uint32_t)n);
	}
}

static double max_step(int from, int to)
{
	double m = 0.0;
	for (int i = from + 1; i < to; i++) {
		const double d = fabs((double)g_out[i] - (double)g_out[i - 1]);
		if (d > m) m = d;
	}
	return m;
}

static double peak_gain_db(int from, int to)
{
	double p = 0.0;
	for (int i = from; i < to; i++)
		if (fabs(g_out[i]) > p) p = fabs(g_out[i]);
	return to_db(p / AMP);
}

static void start(double fs)
{
	g_pos = 0;
	geq_xfade_reset(&g_x, fs);
}

static void test_xfade_idle_identity_is_bit_exact(void)
{
	start(FS);
	CHECK(geq_xfade_needs_processing(&g_x) == 0);
	float in[BLOCK], buf[BLOCK];
	for (int i = 0; i < BLOCK; i++)
		in[i] = buf[i] = (float)sin(i * 0.1);
	geq_xfade_process_f32(&g_x, buf, BLOCK, 1, 0);
	CHECK(memcmp(in, buf, sizeof in) == 0);
	CHECK(g_x.fade_len == (uint32_t)lround(GEQ_XFADE_MS * FS / 1000.0));
}

static void test_xfade_switch_is_continuous(void)
{
	const geq_filter_set flat = make_set(0, 0.0);
	const geq_filter_set bass = make_set(2, 9.0);
	start(FS);
	run(&g_x, 0, 9600);
	const double steady_flat = max_step(4800, 9600);

	geq_xfade_set(&g_x, &bass);
	run(&g_x, 9600, 1536);
	const double fade_up = max_step(9600, 9600 + 1536);
	run(&g_x, 9600 + 1536, 9600);
	const double steady_bass = max_step(11136 + 4800, 11136 + 9600);

	geq_xfade_set(&g_x, &flat);
	run(&g_x, 20736, 1536);
	const double fade_down = max_step(20736, 20736 + 1536);
	run(&g_x, 22272, 9600);
	const double steady_flat2 = max_step(22272 + 4800, 22272 + 9600);

	const double lim_up = 1.25 * fmax(steady_flat, steady_bass);
	const double lim_down = 1.25 * fmax(steady_bass, steady_flat2);
	CHECK(fade_up <= lim_up);
	CHECK(fade_down <= lim_down);
	CHECK(g_x.chains[g_x.current].active == 0);
}

static void test_xfade_reaches_new_response(void)
{
	const geq_filter_set s = make_set(3, 7.0);
	start(FS);
	geq_xfade_set(&g_x, &s);
	run(&g_x, 0, 960 + 4800 + 384); /* fade_len + 4800, rounded to blocks */
	const int n = 960 + 4800 + 384;
	CHECK_NEAR(peak_gain_db(n - 4800, n), geq_filter_set_response_db(&s, FS, 1000.0), 0.1);
}

static void test_xfade_set_during_fade_is_queued(void)
{
	const geq_filter_set a = make_set(1, 6.0);
	const geq_filter_set b = make_set(2, 6.0);
	const geq_filter_set c = make_set(3, 6.0);
	start(FS);
	geq_xfade_set(&g_x, &a);
	run(&g_x, 0, 100);
	geq_xfade_set(&g_x, &b);
	geq_xfade_set(&g_x, &c);
	CHECK(g_x.pending == 1);

	int b_became_current = 0;
	int at = 100;
	for (int done = 0; done < 2 * 960 + 4800 + 768; done += BLOCK) {
		run(&g_x, at, BLOCK);
		at += BLOCK;
		if (g_x.chains[g_x.current].sections == 2) b_became_current = 1;
	}
	CHECK(b_became_current == 0);
	CHECK(g_x.pending == 0);
	CHECK(g_x.chains[g_x.current].sections == 3);
	CHECK_NEAR(peak_gain_db(at - 4800, at), geq_filter_set_response_db(&c, FS, 1000.0), 0.1);
}

static void test_xfade_disable_fades_to_identity(void)
{
	const geq_filter_set on = make_set(2, 9.0);
	const geq_filter_set off = make_set(0, 0.0);
	start(FS);
	geq_xfade_set(&g_x, &on);
	run(&g_x, 0, 3072);
	CHECK(geq_xfade_needs_processing(&g_x) == 1);
	geq_xfade_set(&g_x, &off);
	run(&g_x, 3072, 1536);
	CHECK(geq_xfade_needs_processing(&g_x) == 0);

	float in[BLOCK], buf[BLOCK];
	for (int i = 0; i < BLOCK; i++)
		in[i] = buf[i] = (float)sin(i * 0.37);
	geq_xfade_process_f32(&g_x, buf, BLOCK, 1, 0);
	CHECK(memcmp(in, buf, sizeof in) == 0);
}

static void test_xfade_reset_mid_fade_is_clean(void)
{
	const geq_filter_set a = make_set(2, 6.0);
	const geq_filter_set b = make_set(1, 6.0);
	start(FS);
	geq_xfade_set(&g_x, &a);
	run(&g_x, 0, 100);
	geq_xfade_set(&g_x, &b);
	CHECK(g_x.pending == 1);

	geq_xfade_reset(&g_x, 44100.0);
	CHECK(g_x.pending == 0);
	CHECK(g_x.fade_pos == g_x.fade_len);
	CHECK(geq_xfade_needs_processing(&g_x) == 0);

	geq_xfade_set(&g_x, &a);
	CHECK(g_x.fade_len == (uint32_t)lround(0.02 * 44100.0));
	CHECK(g_x.fade_pos == 0);
	run(&g_x, 0, BLOCK);
	int finite = 1;
	for (int i = 0; i < BLOCK; i++)
		if (!isfinite(g_out[i])) finite = 0;
	CHECK(finite);
}

static void test_xfade_channels_share_fade_position(void)
{
	const geq_filter_set s = make_set(2, 8.0);
	static float l[BLOCK], r[BLOCK];
	start(FS);
	geq_xfade_set(&g_x, &s);
	int same = 1;
	for (int blk = 0; blk < 8; blk++) {
		for (int i = 0; i < BLOCK; i++)
			l[i] = r[i] =
			        (float)(AMP * sin(2.0 * M_PI * 1000.0 * (blk * BLOCK + i) / FS));
		geq_xfade_process_f32(&g_x, l, BLOCK, 1, 0);
		geq_xfade_process_f32(&g_x, r, BLOCK, 1, 1);
		geq_xfade_advance(&g_x, BLOCK);
		if (memcmp(l, r, sizeof l) != 0) same = 0;
	}
	CHECK(same);
}

static void test_xfade_integer_paths_match_float(void)
{
	const geq_filter_set s = make_set(2, 6.0);
	static float f[2048];
	static int16_t s16[2048];
	static int32_t s32[2048];
	geq_xfade a, b, c;
	geq_xfade_reset(&a, FS);
	geq_xfade_reset(&b, FS);
	geq_xfade_reset(&c, FS);
	geq_xfade_set(&a, &s);
	geq_xfade_set(&b, &s);
	geq_xfade_set(&c, &s);
	for (int i = 0; i < 2048; i++) {
		const double v = 0.1 * sin(2.0 * M_PI * 1000.0 * i / FS);
		f[i] = (float)v;
		s16[i] = (int16_t)lrint(v * 32768.0);
		s32[i] = (int32_t)llrint(v * 2147483648.0);
	}
	for (int off = 0; off < 2048; off += BLOCK) {
		geq_xfade_process_f32(&a, f + off, BLOCK, 1, 0);
		geq_xfade_process_s16(&b, s16 + off, BLOCK, 1, 0);
		geq_xfade_process_s32(&c, s32 + off, BLOCK, 1, 0);
		geq_xfade_advance(&a, BLOCK);
		geq_xfade_advance(&b, BLOCK);
		geq_xfade_advance(&c, BLOCK);
	}
	double e16 = 0.0, e32 = 0.0;
	for (int i = 0; i < 2048; i++) {
		e16 = fmax(e16, fabs(s16[i] / 32768.0 - f[i]));
		e32 = fmax(e32, fabs(s32[i] / 2147483648.0 - f[i]));
	}
	CHECK(e16 < 1e-3);
	CHECK(e32 < 1e-5);
	/* out-of-range channel is left untouched */
	float one = 0.25f;
	geq_xfade_process_f32(&a, &one, 1, 1, GEQ_MAX_CHANNELS);
	CHECK(one == 0.25f);
}

static int all_finite(int from, int to)
{
	for (int i = from; i < to; i++)
		if (!isfinite(g_out[i])) return 0;
	return 1;
}

/* A NaN poisons the running chain's history. Its warm start must not carry
 * the poison into the next chain: once the fade to a new set is over the
 * output is finite again and the new set responds as designed. */
static void test_xfade_nan_history_is_not_inherited(void)
{
	const geq_filter_set bass = make_set(2, 9.0), other = make_set(3, 4.0);
	start(FS);
	geq_xfade_set(&g_x, &bass);
	run(&g_x, 0, 4096);
	CHECK(geq_xfade_channel_finite(&g_x, 0));

	float poison[BLOCK];
	for (int i = 0; i < BLOCK; i++)
		poison[i] = i == 10 ? NAN : 0.1f;
	geq_xfade_process_f32(&g_x, poison, BLOCK, 1, 0);
	geq_xfade_advance(&g_x, BLOCK);
	CHECK(!geq_xfade_channel_finite(&g_x, 0));
	CHECK(geq_xfade_channel_finite(&g_x, 1)); /* other channels unaffected */

	geq_xfade_set(&g_x, &other);
	run(&g_x, 0, 1024);          /* the fade (old chain still NaN) */
	run(&g_x, 1024, 4800 + 256); /* settled on the new set */
	CHECK(all_finite(1024, 1024 + 4800 + 256));
	CHECK(geq_xfade_channel_finite(&g_x, 0));
	CHECK_NEAR(peak_gain_db(1024 + 256, 1024 + 4800 + 256),
	           geq_filter_set_response_db(&other, FS, 1000.0), 0.1);

	geq_xfade_reset(&g_x, FS);
	CHECK(geq_xfade_channel_finite(&g_x, 0));
	CHECK(geq_xfade_channel_finite(&g_x,
	                               GEQ_MAX_CHANNELS)); /* out of range: nothing to check */
}

void run_xfade_tests(void)
{
	RUN(test_xfade_idle_identity_is_bit_exact);
	RUN(test_xfade_switch_is_continuous);
	RUN(test_xfade_reaches_new_response);
	RUN(test_xfade_set_during_fade_is_queued);
	RUN(test_xfade_disable_fades_to_identity);
	RUN(test_xfade_reset_mid_fade_is_clean);
	RUN(test_xfade_channels_share_fade_position);
	RUN(test_xfade_integer_paths_match_float);
	RUN(test_xfade_nan_history_is_not_inherited);
}
