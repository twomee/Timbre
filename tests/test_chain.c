#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "../Shared/geq_chain.h"
#include "check.h"

static geq_chain g_chain; /* large; keep off the stack */

static geq_filter_set make_set(int count)
{
	geq_filter_set s;
	memset(&s, 0, sizeof s);
	s.count = count;
	for (int i = 0; i < count; i++) {
		s.filters[i].type = GEQ_FILTER_PEAK;
		s.filters[i].freq_hz = 1000.0;
		s.filters[i].q = 1.0;
	}
	return s;
}

/* Steady-state gain of a sine through channel 0 of `c`. */
static double measure_chain_gain_db(geq_chain *c, double freq, double fs)
{
	enum { N = 48000 };
	for (uint32_t ch = 0; ch < GEQ_MAX_CHANNELS; ch++)
		memset(c->state[ch], 0, sizeof c->state[ch]);
	double peak = 0.0;
	for (int i = 0; i < N; i++) {
		const double y = geq_chain_tick(c, 0.25 * sin(2.0 * M_PI * freq * i / fs), 0);
		if (i >= N / 2 && fabs(y) > peak) peak = fabs(y);
	}
	return to_db(peak / 0.25);
}

static void test_chain_empty_set_is_inactive(void)
{
	geq_filter_set s = make_set(0);
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.active == 0);
	CHECK(geq_chain_tick(&g_chain, 0.123456789, 0) == 0.123456789);
}

static void test_chain_preamp_only_is_active(void)
{
	geq_filter_set s = make_set(0);
	s.preamp_db = -6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.active == 1);
	CHECK(g_chain.sections == 0);
	CHECK_NEAR(measure_chain_gain_db(&g_chain, 1000.0, 48000.0), -6.0, 0.01);
}

static void test_chain_measured_peak_gain(void)
{
	geq_filter_set s = make_set(1);
	s.filters[0].gain_db = 6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK_NEAR(measure_chain_gain_db(&g_chain, 1000.0, 48000.0), 6.0, 0.1);
}

static void test_chain_matches_set_response(void)
{
	geq_filter_set s = make_set(8);
	const geq_filter_type types[8] = {GEQ_FILTER_LOW_SHELF, GEQ_FILTER_PEAK,
	                                  GEQ_FILTER_PEAK,      GEQ_FILTER_HIGH_SHELF,
	                                  GEQ_FILTER_PEAK,      GEQ_FILTER_HIGH_PASS,
	                                  GEQ_FILTER_LOW_PASS,  GEQ_FILTER_PEAK};
	const double freqs[8] = {105, 250, 900, 8000, 3000, 30, 18000, 5500};
	const double gains[8] = {-2.5, 3, -4, 4, 2.5, 0, 0, -3};
	for (int i = 0; i < 8; i++) {
		s.filters[i].type = types[i];
		s.filters[i].freq_hz = freqs[i];
		s.filters[i].gain_db = gains[i];
		s.filters[i].q = 0.8 + 0.1 * i;
	}
	s.preamp_db = -1.5;
	geq_chain_configure(&g_chain, &s, 48000.0);
	const double probes[3] = {100.0, 1000.0, 5000.0};
	for (int i = 0; i < 3; i++) {
		const double want = geq_filter_set_response_db(&s, 48000.0, probes[i]);
		CHECK_NEAR(measure_chain_gain_db(&g_chain, probes[i], 48000.0), want, 0.15);
		CHECK_NEAR(geq_chain_response_db(&g_chain, probes[i]), want, 1e-9);
	}
}

static void test_chain_skips_filters_above_guard_at_16k(void)
{
	geq_filter_set s = make_set(1);
	s.filters[0].freq_hz = 10000.0;
	s.filters[0].gain_db = 12.0;
	geq_chain_configure(&g_chain, &s, 16000.0);
	CHECK(g_chain.sections == 0);
	CHECK(g_chain.active == 0);
}

static void test_chain_drops_zero_gain_peaks(void)
{
	geq_filter_set s = make_set(10);
	for (int i = 0; i < 10; i++) {
		s.filters[i].freq_hz = 100.0 * (i + 1);
		s.filters[i].gain_db = i < 4 ? 3.0 : (i == 4 ? 0.04 : 0.0);
	}
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.sections == 4);
}

static void test_chain_clamps_out_of_range_fields(void)
{
	geq_filter_set s = make_set(1);
	s.filters[0].gain_db = 40.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK_NEAR(geq_chain_response_db(&g_chain, 1000.0), 24.0, 0.1);

	s = make_set(1);
	s.filters[0].gain_db = 6.0;
	s.filters[0].q = 0.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(isfinite(geq_chain_response_db(&g_chain, 1000.0)));
	geq_filter ref = {GEQ_FILTER_PEAK, 1000.0, 6.0, 0.1};
	geq_biquad_coefs rc;
	geq_design_filter(&rc, 48000.0, &ref);
	CHECK(memcmp(&rc, &g_chain.coefs[0], sizeof rc) == 0);

	s = make_set(1);
	s.filters[0].freq_hz = 5.0;
	s.filters[0].gain_db = 6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK_NEAR(geq_chain_response_db(&g_chain, 20.0), 6.0, 0.1);

	/* Out-of-range type is skipped; NaN fields do not poison the chain. */
	s = make_set(2);
	s.filters[0].type = (geq_filter_type)99;
	s.filters[0].gain_db = 6.0;
	s.filters[1].gain_db = NAN;
	s.filters[1].freq_hz = NAN;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.sections == 0);
	s.count = 100; /* count is clamped to 24 */
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.sections <= GEQ_MAX_FILTERS);
	s.preamp_db = 99.0;
	s.count = 0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK_NEAR(to_db(g_chain.output_gain), 25.5, 1e-9);
}

static void extreme_run(double fs)
{
	geq_filter_set s = make_set(GEQ_MAX_FILTERS);
	for (int i = 0; i < GEQ_MAX_FILTERS; i++) {
		s.filters[i].freq_hz = 20.0;
		s.filters[i].gain_db = 24.0;
		s.filters[i].q = 10.0;
	}
	geq_chain_configure(&g_chain, &s, fs);
	CHECK(g_chain.sections == GEQ_MAX_FILTERS);

	uint32_t seed = 12345u;
	int finite = 1, s16_ok = 1, saw_limit = 0;
	for (int i = 0; i < (int)fs; i++) {
		seed = seed * 1664525u + 1013904223u;
		const double x = (double)(seed >> 8) / 8388608.0 - 1.0; /* [-1, 1) */
		const double y = geq_chain_tick(&g_chain, x, 0);
		if (!isfinite(y)) finite = 0;
		const int16_t q = geq_sat_s16(y);
		if (y >= 1.0) {
			s16_ok &= q == INT16_MAX;
			saw_limit = 1;
		}
		if (y <= -1.0) {
			s16_ok &= q == INT16_MIN;
			saw_limit = 1;
		}
	}
	CHECK(finite);
	CHECK(s16_ok);
	CHECK(saw_limit);
}

static void test_chain_extreme_set_stays_finite(void)
{
	extreme_run(8000.0);
	extreme_run(44100.0);
	CHECK(geq_sat_s32(2.0) == INT32_MAX);
	CHECK(geq_sat_s32(-2.0) == INT32_MIN);
	CHECK(geq_sat_s16(0.5) == 16384);
}

static void test_chain_reconfigure_keeps_history(void)
{
	geq_filter_set s = make_set(1);
	s.filters[0].gain_db = 6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	const double w = 2.0 * M_PI * 1000.0 / 48000.0;
	double prev = 0.0;
	for (int i = 0; i < 1000; i++)
		prev = geq_chain_tick(&g_chain, 0.5 * sin(w * i), 0);
	s.filters[0].gain_db = 6.1;
	geq_chain_configure(&g_chain, &s, 48000.0);
	double worst = 0.0;
	for (int i = 1000; i < 1200; i++) {
		const double y = geq_chain_tick(&g_chain, 0.5 * sin(w * i), 0);
		worst = fmax(worst, fabs(y - prev)); /* per-sample step */
		prev = y;
	}
	/* A 1 kHz sine at ~1.0 amplitude steps by at most ~0.13; a history reset
	 * would add a transient well beyond that. */
	CHECK(worst < 0.2);

	/* Shrinking zeroes the dropped sections' history. */
	s = make_set(2);
	s.filters[0].gain_db = 6.0;
	s.filters[1].gain_db = 6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	for (int i = 0; i < 100; i++)
		geq_chain_tick(&g_chain, 0.5, 0);
	CHECK(g_chain.state[0][1].z1 != 0.0);
	s.count = 1;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(g_chain.state[0][1].z1 == 0.0 && g_chain.state[0][1].z2 == 0.0);
}

static void test_chain_channel_out_of_range_is_identity(void)
{
	geq_filter_set s = make_set(0);
	s.preamp_db = -6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	CHECK(geq_chain_tick(&g_chain, 1.0, GEQ_MAX_CHANNELS) == 1.0);
	CHECK(geq_chain_tick(&g_chain, 1.0, 0) < 1.0);
}

static void test_chain_reset_clears_state(void)
{
	geq_filter_set s = make_set(1);
	s.filters[0].gain_db = 6.0;
	geq_chain_configure(&g_chain, &s, 48000.0);
	geq_chain_tick(&g_chain, 1.0, 0);
	geq_chain_reset(&g_chain);
	CHECK(g_chain.active == 0);
	CHECK(g_chain.state[0][0].z1 == 0.0);
	CHECK(g_chain.output_gain == 1.0);
}

void run_chain_tests(void)
{
	RUN(test_chain_empty_set_is_inactive);
	RUN(test_chain_preamp_only_is_active);
	RUN(test_chain_measured_peak_gain);
	RUN(test_chain_matches_set_response);
	RUN(test_chain_skips_filters_above_guard_at_16k);
	RUN(test_chain_drops_zero_gain_peaks);
	RUN(test_chain_clamps_out_of_range_fields);
	RUN(test_chain_extreme_set_stays_finite);
	RUN(test_chain_reconfigure_keeps_history);
	RUN(test_chain_channel_out_of_range_is_identity);
	RUN(test_chain_reset_clears_state);
}
