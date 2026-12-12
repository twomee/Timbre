/* Publisher math: layer merge, preamp, preset -> filters, publish lock. */
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

#include "../Shared/geq_dsp.h"
#include "../Shared/geq_publish.h"
#include "../Shared/geq_settings.h"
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

static void test_filters_from_bands_matches_legacy_eq(void)
{
	for (int p = 0; p < geq_preset_count; p++) {
		geq_params prm;
		memset(&prm, 0, sizeof(prm));
		prm.enabled = 1;
		prm.auto_preamp = 0;
		prm.preamp_db = 0;
		memcpy(prm.gains_db, geq_presets[p].gains_db, sizeof(prm.gains_db));

		static geq_eq eq; /* large */
		memset(&eq, 0, sizeof(eq));
		geq_eq_configure(&eq, &prm, 48000.0);

		geq_filter_set fs;
		geq_filters_from_bands(prm.gains_db, &fs);
		CHECK(fs.count == GEQ_NUM_BANDS);
		fs.preamp_db = 0;
		for (int b = 0; b < GEQ_NUM_BANDS; b++) {
			double f = geq_band_freqs[b];
			CHECK_NEAR(geq_filter_set_response_db(&fs, 48000.0, f),
			           to_db(geq_eq_magnitude(&eq, f)), 0.01);
		}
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

	/* Contended: lock gives up (~200 ms) and returns -1 instead of hanging. */
	int holder = open(path, O_RDWR | O_CLOEXEC);
	CHECK(holder >= 0);
	CHECK(flock(holder, LOCK_EX | LOCK_NB) == 0);
	CHECK(geq_publish_lock(path) == -1);
	close(holder);

	geq_publish_unlock(-1); /* harmless */
	CHECK(geq_publish_lock("/nonexistent-dir/x.lock") == -1);
	unlink(path);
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
	RUN(test_publish_lock_is_exclusive);
}
