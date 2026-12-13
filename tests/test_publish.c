/* Publisher math: layer merge, preamp, preset -> filters, publish lock,
 * generation handling of a publish. */
#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

#include "../Shared/geq_chain.h"
#include "../Shared/geq_dsp.h"
#include "../Shared/geq_publish.h"
#include "../Shared/geq_settings.h"
#include "../Shared/geq_wire.h"
#include "check.h"

static geq_filter mk(geq_filter_type t, double f, double g, double q)
{
	geq_filter x = {t, f, g, q};
	return x;
}

static void push(geq_filter_set *s, geq_filter f)
{
	s->filters[s->count++] = f;
}

static void test_merge_concatenates_correction_then_sound(void)
{
	geq_filter_set c, s, out;
	memset(&c, 0, sizeof(c));
	memset(&s, 0, sizeof(s));
	c.preamp_db = -3;
	s.preamp_db = -2;
	push(&c, mk(GEQ_FILTER_PEAK, 100, 3, 1));
	push(&c, mk(GEQ_FILTER_LOW_SHELF, 60, -2, 0.7));
	push(&s, mk(GEQ_FILTER_HIGH_SHELF, 8000, 4, 0.7));
	CHECK(geq_merge_layers(&c, &s, &out) == GEQ_MERGE_OK);
	CHECK(out.count == 3);
	CHECK(out.filters[0].freq_hz == 100);
	CHECK(out.filters[1].freq_hz == 60);
	CHECK(out.filters[2].freq_hz == 8000);
	CHECK(out.preamp_db == 0.0);
}

static void test_merge_drops_zero_gain_peaks(void)
{
	int bass[GEQ_NUM_BANDS] = {0};
	int found = 0;
	for (int i = 0; i < geq_preset_count; i++) {
		if (strcmp(geq_presets[i].name, "Bass Boost") == 0) {
			memcpy(bass, geq_presets[i].gains_db, sizeof(bass));
			found = 1;
		}
	}
	CHECK(found);
	geq_filter_set sound, out;
	geq_filters_from_bands(bass, &sound);
	CHECK(sound.count == GEQ_NUM_BANDS);
	CHECK(geq_merge_layers(NULL, &sound, &out) == GEQ_MERGE_OK);
	CHECK(out.count == 4);
	for (int i = 0; i < out.count; i++)
		CHECK(fabs(out.filters[i].gain_db) >= 0.05);

	/* The threshold itself: 0.04 dropped, 0.05 kept, for shelves too. */
	geq_filter_set c;
	memset(&c, 0, sizeof(c));
	push(&c, mk(GEQ_FILTER_PEAK, 1000, 0.04, 1));
	push(&c, mk(GEQ_FILTER_LOW_SHELF, 100, -0.04, 1));
	push(&c, mk(GEQ_FILTER_HIGH_SHELF, 9000, 0.05, 1));
	CHECK(geq_merge_layers(&c, NULL, &out) == GEQ_MERGE_OK);
	CHECK(out.count == 1);
	CHECK(out.filters[0].type == GEQ_FILTER_HIGH_SHELF);
}

static void test_merge_over_budget_keeps_correction(void)
{
	geq_filter_set c, s, out;
	memset(&c, 0, sizeof(c));
	for (int i = 0; i < 20; i++)
		push(&c, mk(GEQ_FILTER_PEAK, 100.0 + 50.0 * i, 1.0 + 0.1 * i, 1));
	int gains[GEQ_NUM_BANDS];
	for (int i = 0; i < GEQ_NUM_BANDS; i++)
		gains[i] = 3;
	geq_filters_from_bands(gains, &s);
	CHECK(geq_merge_layers(&c, &s, &out) == GEQ_MERGE_OVER_BUDGET);
	CHECK(out.count == 20);
	CHECK(memcmp(out.filters, c.filters, sizeof(geq_filter) * 20) == 0);
	CHECK(out.preamp_db == 0.0);
}

static void test_merge_keeps_pass_filters_regardless_of_gain(void)
{
	geq_filter_set c, out;
	memset(&c, 0, sizeof(c));
	push(&c, mk(GEQ_FILTER_LOW_PASS, 16000, 0, 0.7));
	push(&c, mk(GEQ_FILTER_HIGH_PASS, 30, 0, 0.7));
	CHECK(geq_merge_layers(&c, NULL, &out) == GEQ_MERGE_OK);
	CHECK(out.count == 2);
}

static void test_merge_null_inputs(void)
{
	geq_filter_set out;
	memset(&out, 0xAB, sizeof(out));
	CHECK(geq_merge_layers(NULL, NULL, &out) == GEQ_MERGE_OK);
	CHECK(out.count == 0);
	CHECK(out.preamp_db == 0.0);
}

static void test_peak_gain_of_single_boost(void)
{
	geq_filter_set s;
	memset(&s, 0, sizeof(s));
	push(&s, mk(GEQ_FILTER_PEAK, 1000, 6, 1));
	s.preamp_db = -10; /* ignored */
	CHECK_NEAR(geq_peak_gain_db(&s), 6.0, 0.1);
}

static void test_peak_gain_tolerates_bad_input(void)
{
	geq_filter_set s;
	memset(&s, 0, sizeof(s));
	push(&s, mk(GEQ_FILTER_PEAK, 1000, 6, 0)); /* q = 0 */
	push(&s, mk(GEQ_FILTER_PEAK, NAN, 2, NAN));
	push(&s, mk((geq_filter_type)99, 500, 9, 1)); /* unknown type: skipped */
	double p = geq_peak_gain_db(&s);
	CHECK(!isnan(p));
	CHECK(p < 30.0);
	s.count = 1000; /* out-of-range count must not overrun */
	CHECK(!isnan(geq_peak_gain_db(&s)));
	CHECK(geq_peak_gain_db(NULL) == 0.0);
}

static void test_auto_preamp_never_boosts(void)
{
	geq_filter_set s;
	memset(&s, 0, sizeof(s));
	push(&s, mk(GEQ_FILTER_PEAK, 1000, -6, 1));
	push(&s, mk(GEQ_FILTER_LOW_SHELF, 100, -3, 0.7));
	CHECK_NEAR(geq_compute_preamp_db(&s, 1, 0, 0), 0.0, 1e-9);
}

static void test_auto_preamp_ignores_correction_preamp(void)
{
	geq_filter_set s;
	memset(&s, 0, sizeof(s));
	push(&s, mk(GEQ_FILTER_PEAK, 1000, 3, 1));
	double peak = geq_peak_gain_db(&s);
	CHECK(peak > 2.5);
	CHECK_NEAR(geq_compute_preamp_db(&s, 1, 5, -3.5), -peak, 1e-9);
}

static void test_manual_preamp_clamped_and_added(void)
{
	geq_filter_set s;
	memset(&s, 0, sizeof(s));
	CHECK_NEAR(geq_compute_preamp_db(&s, 0, 10, -2), 4.0, 1e-9);
	CHECK_NEAR(geq_compute_preamp_db(&s, 0, -30, 0), -24.0, 1e-9);
	/* Final clamp to +-25.5. */
	CHECK_NEAR(geq_compute_preamp_db(&s, 0, 6, 100), 25.5, 1e-9);
	CHECK_NEAR(geq_compute_preamp_db(&s, 0, -24, -100), -25.5, 1e-9);
}

/*
 * Response (dB) of the retired v1 graphic EQ (removed with the v1 settings
 * word) at each band centre, per preset, at 48 kHz. Captured once from a run of
 * the old code before it was deleted: configured with enabled=1, auto preamp
 * off, preamp 0 dB and the preset's gains, then 20*log10(magnitude(f)) for f in
 * geq_band_freqs, printed with %.6f. Rows follow geq_presets[].
 */
static const double k_legacy_eq_db[][GEQ_NUM_BANDS] = {
        /* Flat           */ {0.000000, 0.000000, 0.000000, 0.000000, 0.000000, 0.000000, 0.000000,
                              0.000000, 0.000000, 0.000000},
        /* Bass Boost     */
        {7.106509, 7.007172, 5.601857, 2.989571, 0.567204, 0.116868, 0.027655, 0.006600, 0.001418,
         0.000157},
        /* Bass Reducer   */
        {-7.106509, -7.007172, -5.601857, -2.989571, -0.567204, -0.116868, -0.027655, -0.006600,
         -0.001418, -0.000157},
        /* Treble Boost   */
        {0.000424, 0.001697, 0.006494, 0.026285, 0.110330, 0.538315, 2.877758, 5.203511, 6.090218,
         6.402689},
        /* Treble Reducer */
        {-0.000424, -0.001697, -0.006494, -0.026285, -0.110330, -0.538315, -2.877758, -5.203511,
         -6.090218, -6.402689},
        /* Vocal          */
        {-2.397325, -2.537100, -1.363922, 0.226822, 2.615901, 3.965781, 3.960108, 2.631061,
         0.344411, -0.963311},
        /* Loudness       */
        {6.739767, 5.122927, 0.955202, -0.172047, -1.994224, -0.572475, -1.293279, -1.552923,
         3.800732, 2.243382},
        /* V-Shape        */
        {5.812308, 5.310141, 2.899873, 0.131139, -2.227418, -2.241004, 0.057515, 2.596639, 4.629762,
         5.295221},
        /* Acoustic       */
        {4.869363, 5.394336, 4.219762, 2.206361, 2.830742, 3.105336, 4.068813, 4.093549, 3.691174,
         2.250416},
        /* Electronic     */
        {4.777602, 4.927185, 1.892909, 0.082306, -1.506318, 1.897666, 1.605349, 1.903341, 4.533626,
         5.288395},
        /* Hip-Hop        */
        {5.803901, 5.235501, 2.496954, 3.167265, -0.518260, -0.894582, 0.705619, -0.520297,
         2.073102, 3.122763},
        /* Rock           */
        {5.861261, 5.556684, 4.127724, 1.544197, -0.792949, -0.841693, 1.250415, 2.643638, 3.593652,
         4.228678},
        /* Spoken Word    */
        {-4.536184, -3.670784, -0.409624, 1.588433, 4.055817, 5.418744, 5.393342, 3.982629,
         1.402309, -2.879954},
};

static void test_filters_from_bands_matches_legacy_eq(void)
{
	CHECK((int)(sizeof(k_legacy_eq_db) / sizeof(k_legacy_eq_db[0])) == geq_preset_count);
	for (int p = 0; p < geq_preset_count; p++) {
		geq_filter_set fs;
		geq_filters_from_bands(geq_presets[p].gains_db, &fs);
		CHECK(fs.count == GEQ_NUM_BANDS);
		fs.preamp_db = 0;
		for (int b = 0; b < GEQ_NUM_BANDS; b++)
			CHECK_NEAR(geq_filter_set_response_db(&fs, 48000.0, geq_band_freqs[b]),
			           k_legacy_eq_db[p][b], 0.01);
	}
}

static int try_lock_nb(const char *path)
{
	int fd = open(path, O_RDWR | O_CLOEXEC);
	if (fd < 0) return -2;
	int r = flock(fd, LOCK_EX | LOCK_NB);
	close(fd); /* closing releases it if we got it */
	return r;
}

static void fill_extreme(geq_config *c)
{
	geq_config_default(c);
	for (int i = 0; i < 24; i++)
		push(&c->eq, mk(GEQ_FILTER_PEAK, 1000, 24, 1));
	c->eq.preamp_db = 25.5;
}

static void test_limit_gain_leaves_safe_config(void)
{
	geq_config c;
	geq_config_default(&c);
	push(&c.eq, mk(GEQ_FILTER_PEAK, 1000, 6, 1));
	c.eq.preamp_db = -6;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 0);
	CHECK(c.eq.preamp_db == -6.0);
	CHECK(c.enabled == 1);
}

static void test_limit_gain_lowers_preamp_only_when_enough(void)
{
	geq_config c;
	geq_config_default(&c);
	push(&c.eq, mk(GEQ_FILTER_PEAK, 1000, 20, 1));
	c.eq.preamp_db = 10; /* 30 dB total */
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.eq.preamp_db >= -25.5);
	CHECK(c.eq.filters[0].gain_db == 20.0); /* gains untouched */
	CHECK(geq_peak_gain_db(&c.eq) + c.eq.preamp_db <= GEQ_MAX_PEAK_GAIN_DB + 0.01);
}

static void test_limit_gain_caps_forged_config(void)
{
	geq_config c;
	fill_extreme(&c);
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.enabled == 1);
	CHECK(geq_filter_set_response_db(&c.eq, 48000.0, 1000.0) <= GEQ_MAX_PEAK_GAIN_DB + 0.1);
	CHECK(geq_peak_gain_db(&c.eq) + c.eq.preamp_db <= GEQ_MAX_PEAK_GAIN_DB + 0.01);
}

static void test_limit_gain_never_raises(void)
{
	geq_config c;
	geq_config_default(&c);
	push(&c.eq, mk(GEQ_FILTER_PEAK, 1000, -6, 1));
	push(&c.eq, mk(GEQ_FILTER_LOW_SHELF, 80, -3, 0.7));
	c.eq.preamp_db = -20;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 0);
	CHECK(c.eq.preamp_db == -20.0);
}

static void test_limit_gain_result_within_wire_range(void)
{
	geq_config c;
	fill_extreme(&c);
	geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB);
	CHECK(c.eq.preamp_db >= -25.5);
	CHECK(geq_peak_gain_db(&c.eq) + c.eq.preamp_db <= GEQ_MAX_PEAK_GAIN_DB + 0.01);
}

static void test_limit_gain_scales_shelves_and_keeps_cuts(void)
{
	geq_config c;
	fill_extreme(&c);
	c.eq.count = 23; /* replace one boost with a cut */
	c.eq.filters[22] = mk(GEQ_FILTER_PEAK, 200, -6, 1);
	c.eq.filters[0] = mk(GEQ_FILTER_HIGH_SHELF, 8000, 24, 0.7);
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.eq.filters[22].gain_db == -6.0);
	CHECK(c.eq.filters[0].gain_db < 24.0);
	CHECK(c.eq.filters[0].gain_db >= 0.0);
}

static void test_limit_gain_disables_when_unfixable(void)
{
	geq_config c;
	geq_config_default(&c);
	for (int i = 0; i < 24; i++)
		push(&c.eq, mk(GEQ_FILTER_LOW_PASS, 1000, 0, 10));
	c.eq.preamp_db = 0;
	CHECK(geq_peak_gain_db(&c.eq) - 25.5 > GEQ_MAX_PEAK_GAIN_DB);
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.enabled == 0);
	CHECK(c.eq.preamp_db >= -25.5);
}

static const double test_rates[] = {8000.0,  11025.0, 16000.0, 22050.0, 24000.0,  32000.0,
                                    44100.0, 48000.0, 88200.0, 96000.0, 176400.0, 192000.0};
#define TEST_RATES ((int)(sizeof(test_rates) / sizeof(test_rates[0])))

/* Independent of the limiter: dense scan 10 Hz..0.499 fs through a chain
 * configured at `fs`; the worst response incl. preamp. */
static double dense_peak_db(const geq_config *c, double fs, int points)
{
	geq_chain ch;
	geq_chain_reset(&ch);
	geq_chain_configure(&ch, &c->eq, fs);
	const double hi_f = 0.499 * fs;
	double worst = -1e9;
	for (int i = 0; i < points; i++) {
		const double f = 10.0 * pow(hi_f / 10.0, (double)i / (points - 1));
		const double r = geq_chain_response_db(&ch, f);
		if (r > worst) worst = r;
	}
	return worst;
}

static int dense_cap_holds(const geq_config *c, int points)
{
	for (int r = 0; r < TEST_RATES; r++)
		if (dense_peak_db(c, test_rates[r], points) > GEQ_MAX_PEAK_GAIN_DB + 0.01) return 0;
	return 1;
}

static void check_dense_cap(const geq_config *c)
{
	CHECK(dense_cap_holds(c, 6000));
}

static void test_limit_gain_caps_high_q_off_grid(void)
{
	const double freqs[] = {11840.0, 5000.0};
	for (int k = 0; k < 2; k++) {
		geq_config c;
		geq_config_default(&c);
		for (int i = 0; i < 24; i++)
			push(&c.eq, mk(GEQ_FILTER_PEAK, freqs[k], 24, 10));
		c.eq.preamp_db = 25.5;
		CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
		check_dense_cap(&c);
	}
}

static void test_limit_gain_caps_at_all_rates(void)
{
	/* The 20.5 kHz cut is kept at 48k/96k but dropped at 44.1k (guard), so
	 * the 44.1k response is the higher one. */
	geq_config c;
	geq_config_default(&c);
	push(&c.eq, mk(GEQ_FILTER_PEAK, 20500, -24, 0.5));
	push(&c.eq, mk(GEQ_FILTER_PEAK, 16000, 24, 0.3));
	for (int i = 0; i < 12; i++)
		push(&c.eq, mk(GEQ_FILTER_PEAK, 15000, 24, 0.5));
	c.eq.preamp_db = 25.5;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	check_dense_cap(&c);
}

static void test_limit_gain_caps_low_edge(void)
{
	geq_config c;
	geq_config_default(&c);
	for (int i = 0; i < 12; i++)
		push(&c.eq, mk(GEQ_FILTER_LOW_SHELF, 20, 24, 0.1));
	for (int i = 0; i < 12; i++)
		push(&c.eq, mk(GEQ_FILTER_PEAK, 20, 24, 0.5));
	c.eq.preamp_db = 25.5;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.enabled == 1);
	check_dense_cap(&c);
}

static void test_limit_gain_caps_low_rate(void)
{
	/* At 16 kHz the 8 kHz cut is above the guard (0.45 * 16000 = 7200) and is
	 * dropped, so the 6 kHz boost is no longer offset. */
	geq_config c;
	geq_config_default(&c);
	for (int i = 0; i < 6; i++)
		push(&c.eq, mk(GEQ_FILTER_PEAK, 6000, 24, 0.5));
	for (int i = 0; i < 6; i++)
		push(&c.eq, mk(GEQ_FILTER_PEAK, 8000, -24, 0.5));
	c.eq.preamp_db = 25.5;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(dense_peak_db(&c, 16000.0, 6000) <= GEQ_MAX_PEAK_GAIN_DB + 0.01);
	check_dense_cap(&c);
}

static void test_limit_gain_caps_ultrasonic(void)
{
	geq_config c;
	geq_config_default(&c);
	for (int i = 0; i < 12; i++)
		push(&c.eq, mk(GEQ_FILTER_PEAK, 21000, 24, 0.5));
	for (int i = 0; i < 12; i++)
		push(&c.eq, mk(GEQ_FILTER_HIGH_SHELF, 20000, 24, 0.7));
	c.eq.preamp_db = 25.5;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	check_dense_cap(&c);
}

static uint32_t lcg_state = 12345u;
static double lcg_unit(void)
{
	lcg_state = lcg_state * 1664525u + 1013904223u;
	return (double)(lcg_state >> 8) / 16777216.0;
}

static void test_limit_gain_clustered_random_configs(void)
{
	lcg_state = 987654u;
	int scaled = 0, disabled = 0;
	for (int n = 0; n < 60; n++) {
		geq_config c;
		geq_config_default(&c);
		const int centres = 1 + (int)(lcg_unit() * 3.0);
		double centre[3];
		for (int k = 0; k < centres; k++)
			centre[k] = 100.0 * pow(150.0, lcg_unit());
		const int count = 4 + (int)(lcg_unit() * 21.0);
		for (int i = 0; i < count && c.eq.count < 24; i++) {
			const double f =
			        centre[i % centres] * pow(2.0, (lcg_unit() - 0.5) * (2.0 / 3.0));
			geq_filter_type t = GEQ_FILTER_PEAK;
			if (lcg_unit() < 0.1) t = (geq_filter_type)(3 + (int)(lcg_unit() * 2.0));
			push(&c.eq, mk(t, f, 6.0 + 18.0 * lcg_unit(), 4.0 + 6.0 * lcg_unit()));
		}
		c.eq.preamp_db = 25.5;
		geq_config before = c;
		geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB);
		if (!c.enabled) {
			disabled++;
			continue;
		}
		for (int i = 0; i < c.eq.count; i++)
			if (c.eq.filters[i].gain_db < before.eq.filters[i].gain_db) {
				scaled++;
				break;
			}
		CHECK(dense_cap_holds(&c, 20000));
	}
	CHECK(scaled > 0);
	CHECK(disabled > 0);
}

static void test_limit_gain_caps_clustered_narrow_peaks(void)
{
	/* 10-15 high-Q peaks (Q 6-10) within +-5% of 17.6 kHz, some cuts. Seeds
	 * 87, 262 and 386 exceeded the cap (by up to 0.1 dB over 12) when the
	 * limiter only sampled a grid and the filter centres, because the summed
	 * peak sits between every sample. */
	const unsigned seeds[] = {87u, 262u, 386u};
	for (int k = 0; k < 3; k++) {
		lcg_state = seeds[k];
		geq_config c;
		geq_config_default(&c);
		const int count = 10 + (int)(lcg_unit() * 6.0);
		for (int i = 0; i < count; i++) {
			const double fr = lcg_unit(), sg = lcg_unit(), ga = lcg_unit(),
			             q = lcg_unit();
			push(&c.eq, mk(GEQ_FILTER_PEAK, 17600.0 * (1.0 + 0.1 * (fr - 0.5)),
			               (sg < 0.2 ? -1.0 : 1.0) * (4.0 + 20.0 * ga), 6.0 + 4.0 * q));
		}
		c.eq.preamp_db = 25.5;
		CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
		CHECK(c.enabled == 1);
		CHECK(dense_cap_holds(&c, 20000));
	}
}

static void test_limit_gain_nan_preamp_disables(void)
{
	geq_config c;
	geq_config_default(&c);
	push(&c.eq, mk(GEQ_FILTER_PEAK, 1000, 3, 1));
	c.eq.preamp_db = NAN;
	CHECK(geq_config_limit_gain(&c, GEQ_MAX_PEAK_GAIN_DB) == 1);
	CHECK(c.enabled == 0);
}

static void test_publish_lock_is_exclusive(void)
{
	const char *dir = getenv("TMPDIR");
	char path[512];
	snprintf(path, sizeof(path), "%s/geq_lock_XXXXXX", dir && *dir ? dir : "/tmp");
	int tmp = mkstemp(path);
	CHECK(tmp >= 0);
	if (tmp < 0) return;
	close(tmp);

	int fd = geq_publish_lock(path);
	CHECK(fd >= 0);
	CHECK(try_lock_nb(path) == -1); /* held: a second taker is refused */
	geq_publish_unlock(fd);
	CHECK(try_lock_nb(path) == 0); /* free again */

	/* Contended: gives up after max_tries (10 ms apart) and returns -1
	 * instead of hanging. geq_publish_lock itself waits ~2 s; the short
	 * variant keeps the test fast. */
	int holder = open(path, O_RDWR | O_CLOEXEC);
	CHECK(holder >= 0);
	CHECK(flock(holder, LOCK_EX | LOCK_NB) == 0);
	CHECK(geq_publish_lock_timeout(path, 3) == -1);
	CHECK(geq_publish_lock_timeout(path, 0) == -1); /* < 1 means one try */
	close(holder);
	const int again = geq_publish_lock_timeout(path, 1);
	CHECK(again >= 0); /* released by the holder: taken on the first try */
	geq_publish_unlock(again);

	geq_publish_unlock(-1); /* harmless */
	CHECK(geq_publish_lock("/nonexistent-dir/x.lock") == -1);
	unlink(path);
}

/* ---------------------------------------------------------------- publish write */

enum { HDR = GEQ_MAX_FILTERS };

typedef struct {
	uint64_t slots[GEQ_MAX_FILTERS + 1];
	int fail_get, fail_set; /* 1: every get / set fails */
	int sets;
	int set_log[64];
} pub_io;

static int pub_get(void *ctx, int slot, uint64_t *w)
{
	pub_io *p = ctx;
	if (p->fail_get) return 0;
	*w = p->slots[slot == GEQ_WIRE_SLOT_HDR ? HDR : slot];
	return 1;
}

static int pub_set(void *ctx, int slot, uint64_t w)
{
	pub_io *p = ctx;
	if (p->fail_set) return 0;
	if (p->sets < 64) p->set_log[p->sets] = slot;
	p->sets++;
	p->slots[slot == GEQ_WIRE_SLOT_HDR ? HDR : slot] = w;
	return 1;
}

static uint16_t header_generation(const pub_io *p)
{
	geq_config c;
	uint16_t gen = 0xBEEF;
	CHECK(geq_wire_unpack_header(p->slots[HDR], &c, &gen));
	return gen;
}

static geq_config two_filter_config(void)
{
	geq_config c;
	geq_config_default(&c);
	c.eq.count = 2;
	c.eq.filters[0] = mk(GEQ_FILTER_PEAK, 100.0, 3.0, 1.0);
	c.eq.filters[1] = mk(GEQ_FILTER_PEAK, 2000.0, -3.0, 1.0);
	return c;
}

static void test_publish_write_increments_generation(void)
{
	pub_io p;
	memset(&p, 0, sizeof p);
	geq_wire_io io = {&p, pub_get, pub_set};
	const geq_config c = two_filter_config();
	uint16_t written = 0;

	/* Nothing published yet (fresh notifyd): starts at 1. */
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	CHECK(written == 1);
	CHECK(header_generation(&p) == 1);

	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	CHECK(written == 2);

	/* Wraps by design. */
	p.slots[HDR] = geq_wire_pack_header(&c, 65535);
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	CHECK(written == 0);
	CHECK(header_generation(&p) == 0);

	/* A header left WRITING by a failed publish still provides the base. */
	p.slots[HDR] = geq_wire_pack_header(&c, 41) | GEQ_WIRE_HDR_WRITING;
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	CHECK(written == 42);
	CHECK((p.slots[HDR] & GEQ_WIRE_HDR_WRITING) == 0);

	/* An invalid header (garbage, other version) counts as generation 0. */
	p.slots[HDR] = 0x1234;
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	CHECK(written == 1);

	CHECK(geq_publish_write(&io, &c, NULL) == GEQ_WIRE_OK); /* out is optional */
}

static void test_publish_write_delegates_ordering(void)
{
	pub_io p;
	memset(&p, 0, sizeof p);
	geq_wire_io io = {&p, pub_get, pub_set};
	const geq_config c = two_filter_config();
	uint16_t written = 0;
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_OK);
	/* geq_wire_write's protocol: header (WRITING), filters, header. */
	CHECK(p.sets == 4);
	CHECK(p.set_log[0] == GEQ_WIRE_SLOT_HDR);
	CHECK(p.set_log[1] == 0 && p.set_log[2] == 1);
	CHECK(p.set_log[3] == GEQ_WIRE_SLOT_HDR);
}

static void test_publish_write_failures(void)
{
	pub_io p;
	memset(&p, 0, sizeof p);
	geq_wire_io io = {&p, pub_get, pub_set};
	const geq_config c = two_filter_config();
	uint16_t written = 777;

	/* Header unreadable: no generation to build on, so nothing is written. */
	p.fail_get = 1;
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_IO_ERROR);
	CHECK(p.sets == 0);
	CHECK(written == 777);

	/* A failing set is reported; written is left alone. */
	p.fail_get = 0;
	p.fail_set = 1;
	CHECK(geq_publish_write(&io, &c, &written) == GEQ_WIRE_IO_ERROR);
	CHECK(written == 777);
}

void run_publish_tests(void)
{
	RUN(test_merge_concatenates_correction_then_sound);
	RUN(test_merge_drops_zero_gain_peaks);
	RUN(test_merge_over_budget_keeps_correction);
	RUN(test_merge_keeps_pass_filters_regardless_of_gain);
	RUN(test_merge_null_inputs);
	RUN(test_peak_gain_of_single_boost);
	RUN(test_peak_gain_tolerates_bad_input);
	RUN(test_auto_preamp_never_boosts);
	RUN(test_auto_preamp_ignores_correction_preamp);
	RUN(test_manual_preamp_clamped_and_added);
	RUN(test_filters_from_bands_matches_legacy_eq);
	RUN(test_limit_gain_leaves_safe_config);
	RUN(test_limit_gain_lowers_preamp_only_when_enough);
	RUN(test_limit_gain_caps_forged_config);
	RUN(test_limit_gain_never_raises);
	RUN(test_limit_gain_result_within_wire_range);
	RUN(test_limit_gain_scales_shelves_and_keeps_cuts);
	RUN(test_limit_gain_disables_when_unfixable);
	RUN(test_limit_gain_caps_high_q_off_grid);
	RUN(test_limit_gain_caps_at_all_rates);
	RUN(test_limit_gain_caps_low_edge);
	RUN(test_limit_gain_caps_low_rate);
	RUN(test_limit_gain_caps_ultrasonic);
	RUN(test_limit_gain_clustered_random_configs);
	RUN(test_limit_gain_caps_clustered_narrow_peaks);
	RUN(test_limit_gain_nan_preamp_disables);
	RUN(test_publish_lock_is_exclusive);
	RUN(test_publish_write_increments_generation);
	RUN(test_publish_write_delegates_ordering);
	RUN(test_publish_write_failures);
}
