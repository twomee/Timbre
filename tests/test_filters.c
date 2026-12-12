#include <string.h>

#include "../Shared/geq_dsp.h"
#include "check.h"

static double mag_db(geq_filter_type t, double f0, double gain, double q, double f)
{
	geq_biquad_coefs c;
	const geq_filter flt = {t, f0, gain, q};
	geq_design_filter(&c, 48000.0, &flt);
	return to_db(geq_biquad_magnitude(&c, 48000.0, f));
}

static void test_filter_peak_matches_legacy_design(void)
{ /* PEAK must be bit-identical to geq_design_peaking (presets sound as before) */
	geq_biquad_coefs a, b;
	const geq_filter f = {GEQ_FILTER_PEAK, 1000.0, 6.0, 1.41};
	geq_design_filter(&a, 48000.0, &f);
	geq_design_peaking(&b, 48000.0, 1000.0, 1.41, 6.0);
	CHECK(memcmp(&a, &b, sizeof a) == 0);
}

static void test_filter_low_shelf_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 10), -2.5, 0.1);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 105), -1.25, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 10000), 0.0, 0.05);
}

static void test_filter_high_shelf_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 20), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 8000), 2.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 20000), 4.0, 0.3);
}

static void test_filter_low_pass_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 20), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 1000), -3.01, 0.05);
	CHECK(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 10000) < -38.0);
}

static void test_filter_high_pass_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 20000), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 100), -3.01, 0.05);
	CHECK(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 10) < -38.0);
}

static void test_filter_pass_ignores_gain(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 12.0, 0.7071, 100),
	           mag_db(GEQ_FILTER_LOW_PASS, 1000, 0.0, 0.7071, 100), 1e-12);
}

static void test_set_response_sums_filters_and_preamp(void)
{
	geq_filter_set s = {0};
	s.count = 2;
	s.filters[0] = (geq_filter){GEQ_FILTER_PEAK, 1000, 6.0, 1.0};
	s.filters[1] = (geq_filter){GEQ_FILTER_PEAK, 1000, 3.0, 1.0};
	s.preamp_db = -4.0;
	CHECK_NEAR(geq_filter_set_response_db(&s, 48000, 1000), 5.0, 0.01);
}

static void test_set_response_skips_filters_above_guard(void)
{
	geq_filter_set s = {0};
	s.count = 1;
	s.filters[0] = (geq_filter){GEQ_FILTER_PEAK, 20000, 12.0, 1.0};
	CHECK_NEAR(geq_filter_set_response_db(&s, 32000, 1000), 0.0, 1e-9); /* 20k > 0.45*32k */
}

void run_filter_tests(void)
{
	RUN(test_filter_peak_matches_legacy_design);
	RUN(test_filter_low_shelf_shape);
	RUN(test_filter_high_shelf_shape);
	RUN(test_filter_low_pass_shape);
	RUN(test_filter_high_pass_shape);
	RUN(test_filter_pass_ignores_gain);
	RUN(test_set_response_sums_filters_and_preamp);
	RUN(test_set_response_skips_filters_above_guard);
}
