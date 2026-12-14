/* Tests for profile resolution (global settings + correction + sound -> config). */
#include <string.h>

#include "../Shared/geq_profile.h"
#include "check.h"

static geq_profile_input base_input(void)
{
	geq_profile_input in;
	memset(&in, 0, sizeof in);
	in.enabled = 1;
	in.auto_preamp = 1;
	in.target = GEQ_TARGET_AUTO;
	in.process_audiomxd = 1;
	in.process_mediaserverd = 1;
	in.profile_enabled = 1;
	return in;
}

static void add_peak(geq_filter_set *s, double f, double gain)
{
	geq_filter *p = &s->filters[s->count++];
	p->type = GEQ_FILTER_PEAK;
	p->freq_hz = f;
	p->gain_db = gain;
	p->q = 1.0;
}

static void test_profile_disabled_device_is_disabled(void)
{
	geq_filter_set corr;
	memset(&corr, 0, sizeof corr);
	add_peak(&corr, 1000, 3);
	geq_profile_input in = base_input();
	in.profile_enabled = 0;
	in.correction = &corr;
	geq_config out;
	CHECK(geq_profile_resolve(&in, &out) == GEQ_PROFILE_OK);
	CHECK(out.enabled == 0);
	CHECK(out.eq.count == 1);
}

static void test_profile_master_off_wins(void)
{
	geq_profile_input in = base_input();
	in.enabled = 0;
	geq_config out;
	geq_profile_resolve(&in, &out);
	CHECK(out.enabled == 0);
	in.enabled = 5; /* normalised to 0/1 */
	geq_profile_resolve(&in, &out);
	CHECK(out.enabled == 1);
}

static void test_profile_stacks_correction_then_sound(void)
{
	geq_filter_set corr, snd;
	memset(&corr, 0, sizeof corr);
	memset(&snd, 0, sizeof snd);
	add_peak(&corr, 100, -2);
	add_peak(&corr, 200, -3);
	for (int i = 0; i < 4; i++)
		add_peak(&snd, 1000.0 * (i + 1), 2);
	geq_profile_input in = base_input();
	in.correction = &corr;
	in.sound = &snd;
	geq_config out;
	CHECK(geq_profile_resolve(&in, &out) == GEQ_PROFILE_OK);
	CHECK(out.eq.count == 6);
	CHECK_NEAR(out.eq.filters[0].freq_hz, 100, 1e-9);
	CHECK_NEAR(out.eq.filters[1].freq_hz, 200, 1e-9);
	CHECK_NEAR(out.eq.filters[2].freq_hz, 1000, 1e-9);
	CHECK(out.enabled == 1);
}

static void test_profile_over_budget_drops_sound(void)
{
	geq_filter_set corr, snd;
	memset(&corr, 0, sizeof corr);
	memset(&snd, 0, sizeof snd);
	for (int i = 0; i < 22; i++)
		add_peak(&corr, 100.0 + 50.0 * i, -1);
	for (int i = 0; i < 4; i++)
		add_peak(&snd, 5000.0 + 500.0 * i, 6);
	geq_profile_input in = base_input();
	in.correction = &corr;
	in.sound = &snd;
	geq_config out;
	CHECK(geq_profile_resolve(&in, &out) == GEQ_PROFILE_SOUND_DROPPED);
	CHECK(out.eq.count == 22);
	/* preamp reflects what is sent (correction alone, all cuts -> 0) */
	CHECK_NEAR(out.eq.preamp_db, 0, 1e-9);
}

static void test_profile_auto_preamp_ignores_correction_preamp(void)
{
	geq_filter_set corr;
	memset(&corr, 0, sizeof corr);
	corr.preamp_db = -6.5;
	add_peak(&corr, 1000, 4);
	geq_profile_input in = base_input();
	in.correction = &corr;
	geq_config out;
	geq_profile_resolve(&in, &out);
	CHECK(out.eq.preamp_db < -3.0 && out.eq.preamp_db > -4.5); /* ~ -peak, not -6.5 - peak */
}

static void test_profile_manual_preamp_adds_correction_preamp(void)
{
	geq_filter_set corr;
	memset(&corr, 0, sizeof corr);
	corr.preamp_db = -6.5;
	geq_profile_input in = base_input();
	in.auto_preamp = 0;
	in.manual_preamp_db = -2;
	in.correction = &corr;
	geq_config out;
	geq_profile_resolve(&in, &out);
	CHECK_NEAR(out.eq.preamp_db, -8.5, 1e-9);
	in.manual_preamp_db = 40; /* clamped to +6 */
	geq_profile_resolve(&in, &out);
	CHECK_NEAR(out.eq.preamp_db, -0.5, 1e-9);
	in.correction = NULL;
	in.manual_preamp_db = -3;
	geq_profile_resolve(&in, &out);
	CHECK_NEAR(out.eq.preamp_db, -3, 1e-9);
}

static void test_profile_sound_preamp_ignored(void)
{
	geq_filter_set snd;
	memset(&snd, 0, sizeof snd);
	snd.preamp_db = -9;
	geq_profile_input in = base_input();
	in.auto_preamp = 0;
	in.manual_preamp_db = 0;
	in.sound = &snd;
	geq_config out;
	geq_profile_resolve(&in, &out);
	CHECK_NEAR(out.eq.preamp_db, 0, 1e-9);
}

static void test_profile_copies_global_flags(void)
{
	geq_profile_input in = base_input();
	in.target = GEQ_TARGET_OUTPUT;
	in.process_audiomxd = 0;
	in.process_mediaserverd = 1;
	in.verbose = 1;
	geq_config out;
	geq_profile_resolve(&in, &out);
	CHECK(out.target == in.target);
	CHECK(out.process_audiomxd == 0);
	CHECK(out.process_mediaserverd == 1);
	CHECK(out.verbose == 1);
}

static void test_profile_no_layers_is_flat(void)
{
	geq_profile_input in = base_input();
	geq_config out;
	memset(&out, 0xAB, sizeof out); /* must be fully initialised */
	CHECK(geq_profile_resolve(&in, &out) == GEQ_PROFILE_OK);
	CHECK(out.eq.count == 0);
	CHECK_NEAR(out.eq.preamp_db, 0, 1e-9);
	CHECK(out.enabled == 1);
}

static void test_profile_null_arguments(void)
{
	geq_profile_input in = base_input();
	CHECK(geq_profile_resolve(&in, NULL) == GEQ_PROFILE_OK);
	geq_config out;
	memset(&out, 0xAB, sizeof out);
	CHECK(geq_profile_resolve(NULL, &out) == GEQ_PROFILE_OK);
	CHECK(out.enabled == 0 && out.eq.count == 0);
}

void run_profile_tests(void)
{
	RUN(test_profile_disabled_device_is_disabled);
	RUN(test_profile_master_off_wins);
	RUN(test_profile_stacks_correction_then_sound);
	RUN(test_profile_over_budget_drops_sound);
	RUN(test_profile_auto_preamp_ignores_correction_preamp);
	RUN(test_profile_manual_preamp_adds_correction_preamp);
	RUN(test_profile_sound_preamp_ignored);
	RUN(test_profile_copies_global_flags);
	RUN(test_profile_no_layers_is_flat);
	RUN(test_profile_null_arguments);
}
