/*
 * Host-side unit tests for everything that does not need iOS: DSP accuracy,
 * the settings wire format, unit-selection policy and the stream registry.
 * Run: make -C tests run
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../Shared/geq_dsp.h"
#include "../Shared/geq_policy.h"
#include "../Shared/geq_settings.h"
#include "../Shared/geq_stream.h"

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond)                                                                                \
	do {                                                                                       \
		g_checks++;                                                                        \
		if (!(cond)) {                                                                     \
			g_failures++;                                                              \
			fprintf(stderr, "  FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
		}                                                                                  \
	} while (0)

#define CHECK_NEAR(a, b, tol)                                                                      \
	do {                                                                                       \
		g_checks++;                                                                        \
		const double _a = (a), _b = (b);                                                   \
		if (fabs(_a - _b) > (tol)) {                                                       \
			g_failures++;                                                              \
			fprintf(stderr, "  FAIL %s:%d: %s = %f, expected %f (+-%g)\n", __FILE__,   \
			        __LINE__, #a, _a, _b, (double)(tol));                              \
		}                                                                                  \
	} while (0)

#define RUN(fn)                                                                                    \
	do {                                                                                       \
		fprintf(stderr, "- %s\n", #fn);                                                    \
		fn();                                                                              \
	} while (0)

static geq_registry g_reg; /* large; keep off the stack */

static double to_db(double m)
{
	return 20.0 * log10(m);
}

static geq_params flat_params(void)
{
	geq_params p;
	memset(&p, 0, sizeof(p));
	p.enabled = 1;
	return p;
}

/* Measures the steady-state gain of a sine through channel 0 of `eq`. */
static double measure_gain_db(geq_eq *eq, double freq, double fs)
{
	enum { N = 48000 };
	static float buf[N];
	for (int i = 0; i < N; i++)
		buf[i] = (float)(0.25 * sin(2.0 * M_PI * freq * i / fs));
	geq_eq_reset(eq);
	geq_eq_process_f32(eq, buf, N, 1, 0);

	/* Skip the first half to let the filters settle. */
	double peak = 0.0;
	for (int i = N / 2; i < N; i++)
		if (fabs(buf[i]) > peak) peak = fabs(buf[i]);
	return to_db(peak / 0.25);
}

/* ---------------------------------------------------------------- DSP */

static void test_peaking_hits_gain_at_center(void)
{
	const double gains[] = {-12.0, -6.0, 3.0, 12.0};
	for (size_t i = 0; i < sizeof(gains) / sizeof(gains[0]); i++) {
		geq_biquad_coefs c;
		geq_design_peaking(&c, 48000.0, 1000.0, GEQ_BAND_Q, gains[i]);
		CHECK_NEAR(to_db(geq_biquad_magnitude(&c, 48000.0, 1000.0)), gains[i], 1e-9);
		/* Far away from the band the response returns to unity. */
		CHECK_NEAR(to_db(geq_biquad_magnitude(&c, 48000.0, 20.0)), 0.0, 0.1);
	}
}

static void test_flat_is_inactive_and_bit_exact(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.auto_preamp = 1;
	geq_eq_configure(&eq, &p, 48000.0);
	CHECK(eq.active == 0);

	float buf[64];
	for (int i = 0; i < 64; i++)
		buf[i] = (float)i / 64.0f;
	float copy[64];
	memcpy(copy, buf, sizeof(buf));
	geq_eq_process_f32(&eq, buf, 64, 1, 0);
	CHECK(memcmp(buf, copy, sizeof(buf)) == 0);
}

static void test_disabled_is_bypass(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.enabled = 0;
	p.gains_db[5] = 12;
	geq_eq_configure(&eq, &p, 48000.0);
	CHECK(eq.active == 0);
}

static void test_band_boost_measured_by_signal(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.gains_db[5] = 6; /* 1 kHz */
	geq_eq_configure(&eq, &p, 48000.0);
	CHECK(eq.active == 1);
	CHECK_NEAR(measure_gain_db(&eq, 1000.0, 48000.0), 6.0, 0.15);
	CHECK_NEAR(measure_gain_db(&eq, 100.0, 48000.0), 0.0, 0.3);
}

static void test_low_band_precision_at_44k1(void)
{
	/* 32 Hz is the numerically hardest band; double precision keeps it exact. */
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.gains_db[0] = -9;
	geq_eq_configure(&eq, &p, 44100.0);
	CHECK_NEAR(to_db(geq_eq_magnitude(&eq, 32.0)), -9.0, 0.05);
	CHECK_NEAR(measure_gain_db(&eq, 32.0, 44100.0), -9.0, 0.3);
}

static void test_auto_preamp_prevents_boost_above_0db(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.auto_preamp = 1;
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		p.gains_db[b] = 8;
	geq_eq_configure(&eq, &p, 48000.0);

	double peak = 0.0;
	for (double f = 20.0; f < 20000.0; f *= 1.02) {
		const double m = to_db(geq_eq_magnitude(&eq, f));
		if (m > peak) peak = m;
	}
	CHECK(peak <= 0.1);
	CHECK(peak > -1.0); /* and it does not over-attenuate */
}

static void test_manual_preamp_only(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.preamp_db = -6;
	geq_eq_configure(&eq, &p, 48000.0);
	CHECK(eq.active == 1);
	CHECK_NEAR(to_db(eq.output_gain), -6.0, 1e-9);
}

static void test_band_above_nyquist_guard_skipped(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.gains_db[9] = 6; /* 16 kHz at 22.05 kHz: 16k > 0.45 * 22050 */
	geq_eq_configure(&eq, &p, 22050.0);
	CHECK(eq.band_active[9] == 0);
	CHECK(eq.active == 0);
}

static void test_gain_clamped(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.gains_db[5] = 40;
	geq_eq_configure(&eq, &p, 48000.0);
	CHECK_NEAR(to_db(geq_eq_magnitude(&eq, 1000.0)), 12.0, 0.01);
}

static void test_s16_saturates_instead_of_wrapping(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.preamp_db = 12;
	geq_eq_configure(&eq, &p, 48000.0);

	int16_t buf[4] = {30000, -30000, 100, -100};
	geq_eq_process_s16(&eq, buf, 4, 1, 0);
	CHECK(buf[0] == INT16_MAX);
	CHECK(buf[1] == INT16_MIN);
	CHECK(buf[2] > 390 && buf[2] < 410); /* +12 dB ~= x3.98 */
	CHECK(buf[3] < -390 && buf[3] > -410);
}

static void test_s32_roundtrip_gain(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.preamp_db = -6;
	geq_eq_configure(&eq, &p, 48000.0);
	int32_t buf[2] = {1 << 24, -(1 << 24)};
	geq_eq_process_s32(&eq, buf, 2, 1, 0);
	CHECK_NEAR((double)buf[0] / (1 << 24), pow(10.0, -6.0 / 20.0), 1e-6);
	CHECK_NEAR((double)buf[1] / (1 << 24), -pow(10.0, -6.0 / 20.0), 1e-6);
}

static void test_interleaved_channels_independent(void)
{
	/* Left gets a 1 kHz tone, right is silent: right must stay silent. */
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.gains_db[5] = 6;
	geq_eq_configure(&eq, &p, 48000.0);

	enum { N = 512 };
	float buf[N * 2];
	for (int i = 0; i < N; i++) {
		buf[2 * i] = (float)sin(2.0 * M_PI * 1000.0 * i / 48000.0);
		buf[2 * i + 1] = 0.0f;
	}
	geq_eq_process_f32(&eq, buf, N, 2, 0);
	geq_eq_process_f32(&eq, buf + 1, N, 2, 1);

	int right_silent = 1;
	for (int i = 0; i < N; i++)
		if (buf[2 * i + 1] != 0.0f) right_silent = 0;
	CHECK(right_silent);
}

static void test_reconfigure_keeps_state_finite(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	enum { N = 256 };
	float buf[N];
	for (int round = 0; round < 50; round++) {
		for (int b = 0; b < GEQ_NUM_BANDS; b++)
			p.gains_db[b] = ((round + b) % 25) - 12;
		geq_eq_configure(&eq, &p, round % 2 ? 44100.0 : 48000.0);
		for (int i = 0; i < N; i++)
			buf[i] = (float)sin(i * 0.1);
		geq_eq_process_f32(&eq, buf, N, 1, 0);
	}
	int finite = 1;
	for (int i = 0; i < N; i++)
		if (!isfinite(buf[i])) finite = 0;
	CHECK(finite);
}

static void test_out_of_range_channel_ignored(void)
{
	geq_eq eq;
	memset(&eq, 0, sizeof(eq));
	geq_params p = flat_params();
	p.preamp_db = -6;
	geq_eq_configure(&eq, &p, 48000.0);
	float v = 1.0f;
	geq_eq_process_f32(&eq, &v, 1, 1, GEQ_MAX_CHANNELS);
	CHECK(v == 1.0f);
}

/* ---------------------------------------------------------------- settings */

static void test_settings_roundtrip(void)
{
	geq_settings in, out;
	geq_settings_default(&in);
	in.eq.enabled = 1;
	in.eq.auto_preamp = 0;
	in.eq.preamp_db = -7;
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		in.eq.gains_db[b] = b * 2 - 9;
	in.target = GEQ_TARGET_MIXER;
	in.process_audiomxd = 1;
	in.process_mediaserverd = 0;
	in.verbose = 1;

	CHECK(geq_settings_unpack(geq_settings_pack(&in), &out) == 1);
	CHECK(memcmp(&in, &out, sizeof(in)) == 0);
}

static void test_settings_extremes_and_clamping(void)
{
	geq_settings in, out;
	geq_settings_default(&in);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		in.eq.gains_db[b] = b % 2 ? 99 : -99;
	in.eq.preamp_db = -12;
	geq_settings_unpack(geq_settings_pack(&in), &out);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		CHECK(out.eq.gains_db[b] == (b % 2 ? GEQ_GAIN_MAX_DB : GEQ_GAIN_MIN_DB));
	CHECK(out.eq.preamp_db == -12);
}

static void test_settings_zero_word_is_invalid(void)
{
	geq_settings s;
	CHECK(geq_settings_unpack(0, &s) == 0);
	CHECK(s.eq.enabled == 1); /* defaults */
	CHECK(s.eq.gains_db[0] == 0);
}

static void test_flat_default_packs_nonzero(void)
{
	/* A valid flat config must never encode to 0 (which means "no data"). */
	geq_settings s;
	geq_settings_default(&s);
	CHECK(geq_settings_pack(&s) != 0);
}

static void test_presets_are_in_range(void)
{
	CHECK(geq_preset_count > 0);
	CHECK(strcmp(geq_presets[0].name, "Flat") == 0);
	for (int i = 0; i < geq_preset_count; i++)
		for (int b = 0; b < GEQ_NUM_BANDS; b++) {
			CHECK(geq_presets[i].gains_db[b] >= GEQ_GAIN_MIN_DB);
			CHECK(geq_presets[i].gains_db[b] <= GEQ_GAIN_MAX_DB);
		}
}

/* ---------------------------------------------------------------- policy */

static void test_classify_units(void)
{
	const uint32_t genr = GEQ_FOURCC('g', 'e', 'n', 'r');
	CHECK(geq_classify_unit(GEQ_AU_TYPE_MIXER, GEQ_FOURCC('m', 'c', 'm', 'x'), 0) ==
	      GEQ_ROLE_MIXER);
	CHECK(geq_classify_unit(GEQ_AU_TYPE_MIXER, GEQ_FOURCC('m', 'c', 'm', 'x'), 1) ==
	      GEQ_ROLE_SKIP);
	CHECK(geq_classify_unit(GEQ_AU_TYPE_OUTPUT, genr, 0) == GEQ_ROLE_OUTPUT);
	CHECK(geq_classify_unit(GEQ_AU_TYPE_OUTPUT, GEQ_AU_SUBTYPE_REMOTEIO, 0) == GEQ_ROLE_OUTPUT);
	/* Microphone element must never be touched. */
	CHECK(geq_classify_unit(GEQ_AU_TYPE_OUTPUT, GEQ_AU_SUBTYPE_REMOTEIO, 1) == GEQ_ROLE_SKIP);
	CHECK(geq_classify_unit(GEQ_AU_TYPE_OUTPUT, GEQ_AU_SUBTYPE_VPIO, 1) == GEQ_ROLE_SKIP);
	CHECK(geq_classify_unit(GEQ_FOURCC('a', 'u', 'f', 'c'), GEQ_FOURCC('c', 'o', 'n', 'v'),
	                        0) == GEQ_ROLE_SKIP);
}

static void test_sample_kinds(void)
{
	const uint32_t f = GEQ_FMT_FLAG_FLOAT, si = GEQ_FMT_FLAG_SIGNED_INT;
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, f, 32) == GEQ_KIND_F32);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, f, 64) == GEQ_KIND_UNSUPPORTED);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, si, 16) == GEQ_KIND_S16);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, si, 32) == GEQ_KIND_S32);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, si, 24) == GEQ_KIND_UNSUPPORTED);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, 0, 16) == GEQ_KIND_UNSUPPORTED);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, si | GEQ_FMT_FLAG_BIG_ENDIAN, 16) ==
	      GEQ_KIND_UNSUPPORTED);
	CHECK(geq_sample_kind_for_format(GEQ_FOURCC('a', 'a', 'c', ' '), f, 32) ==
	      GEQ_KIND_UNSUPPORTED);
}

static void test_should_process_matrix(void)
{
	/* AUTO without an active output stage: mixers only. */
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, 0) == 1);
	CHECK(geq_should_process(GEQ_ROLE_OUTPUT, GEQ_TARGET_AUTO, 0) == 0);
	/* AUTO with an active output stage: never both (no double EQ). */
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, 1) == 0);
	CHECK(geq_should_process(GEQ_ROLE_OUTPUT, GEQ_TARGET_AUTO, 1) == 1);

	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_MIXER, 1) == 1);
	CHECK(geq_should_process(GEQ_ROLE_OUTPUT, GEQ_TARGET_MIXER, 1) == 0);
	CHECK(geq_should_process(GEQ_ROLE_OUTPUT, GEQ_TARGET_OUTPUT, 0) == 1);
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_ALL, 1) == 1);
	CHECK(geq_should_process(GEQ_ROLE_SKIP, GEQ_TARGET_ALL, 1) == 0);
}

/* ------------------------------------------- observed on device (17.1.1) */
/*
 * Captured on iPhone 15 Pro, iOS 17.1.1, Dopamine, with Verbose Logging on
 * (2026-12-12). These pin the code to what real hardware produced, so a change
 * to the wire format or the unit policy that breaks the device fails here.
 */

static const geq_preset *find_preset(const char *name)
{
	for (int i = 0; i < geq_preset_count; i++)
		if (strcmp(geq_presets[i].name, name) == 0) return &geq_presets[i];
	return NULL;
}

static void check_word_is_preset(uint64_t word, const char *preset_name)
{
	const geq_preset *p = find_preset(preset_name);
	CHECK(p != NULL);
	if (!p) return;

	geq_settings s;
	CHECK(geq_settings_unpack(word, &s) == 1);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		CHECK(s.eq.gains_db[b] == p->gains_db[b]);
	/* Flags as logged: "enabled=1 target=0", both daemons, verbose, auto preamp. */
	CHECK(s.eq.enabled == 1);
	CHECK(s.target == GEQ_TARGET_AUTO);
	CHECK(s.process_audiomxd == 1);
	CHECK(s.process_mediaserverd == 1);
	CHECK(s.verbose == 1);
	CHECK(s.eq.auto_preamp == 1);
}

static void test_device_settings_words_decode(void)
{
	check_word_is_preset(0xde261084210952b6ULL, "Bass Boost");
	check_word_is_preset(0xde2693945ef8ce95ULL, "Rock");

	/* Clearing bit 57 / 58 turned off exactly one daemon in the log. */
	geq_settings s;
	CHECK(geq_settings_unpack(0xdc2693945ef8ce95ULL, &s) == 1);
	CHECK(geq_process_enabled("audiomxd", &s) == 0);
	CHECK(geq_process_enabled("mediaserverd", &s) == 1);
	CHECK(geq_settings_unpack(0xda2693945ef8ce95ULL, &s) == 1);
	CHECK(geq_process_enabled("audiomxd", &s) == 1);
	CHECK(geq_process_enabled("mediaserverd", &s) == 0);
}

/* RMS gain in dB of a sine through one planar channel, after settling. */
static double planar_gain_db(geq_stream *s, uint64_t word, double freq, double fs)
{
	enum { N = 8192, SETTLE = 4096 };
	static float left[N], right[N];
	for (int i = 0; i < N; i++) {
		left[i] = (float)(0.25 * sin(2.0 * M_PI * freq * i / fs));
		right[i] = 0.0f;
	}
	geq_audio_buffer planar[2] = {{1, sizeof(left), left}, {1, sizeof(right), right}};
	geq_stream_render(s, word, planar, 2, N);

	double in = 0, out = 0;
	for (int i = SETTLE; i < N; i++) {
		const double x = 0.25 * sin(2.0 * M_PI * freq * i / fs);
		in += x * x;
		out += (double)left[i] * left[i];
	}
	return 10.0 * log10(out / in);
}

static void test_ios17_1_1_audiomxd_layout(void)
{
	/*
	 * audiomxd log lines (both units, every time playback (re)started):
	 *   unit … bus 0 type aumx/mcmx role 1 kind 1 rate 44100 ch 2 flags 0x29 bits 32
	 * 0x29 = float | packed | non-interleaved: planar stereo, one buffer per
	 * channel. No output-type (auou) unit ever rendered through the hook, and
	 * mediaserverd logged no units at all during playback.
	 */
	const uint32_t mcmx = GEQ_FOURCC('m', 'c', 'm', 'x');
	const uint32_t flags_0x29 = 0x29;
	CHECK(geq_classify_unit(GEQ_AU_TYPE_MIXER, mcmx, 0) == GEQ_ROLE_MIXER);
	CHECK(geq_sample_kind_for_format(GEQ_FORMAT_LPCM, flags_0x29, 32) == GEQ_KIND_F32);

	/* No output stage on this firmware: Auto must fall back to the mixers,
	 * and Output alone does nothing (matches "Mixer and All sound the same"). */
	const int output_stage_active = 0;
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, output_stage_active) == 1);
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_OUTPUT, output_stage_active) == 0);
	CHECK(geq_should_process(GEQ_ROLE_MIXER, GEQ_TARGET_ALL, output_stage_active) == 1);

	/* Both mixers get their own stream and filter state. Treble Boost, the
	 * preset confirmed audibly on the device, must lift 10 kHz and leave
	 * 100 Hz alone, at 44.1 kHz on planar buffers. */
	geq_registry_init(&g_reg);
	geq_settings settings;
	geq_settings_default(&settings);
	const geq_preset *treble = find_preset("Treble Boost");
	CHECK(treble != NULL);
	if (!treble) return;
	memcpy(settings.eq.gains_db, treble->gains_db, sizeof(settings.eq.gains_db));
	settings.eq.auto_preamp = 0;
	settings.eq.preamp_db = 0;
	const uint64_t word = geq_settings_pack(&settings);

	const uintptr_t units[2] = {0xd92616a80, 0xd930dcf00};
	for (int u = 0; u < 2; u++) {
		geq_stream *s = geq_registry_acquire(&g_reg, units[u], 0, 1);
		CHECK(s != NULL);
		if (!s) return;
		geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0);
		CHECK(planar_gain_db(s, word, 10000.0, 44100.0) > 3.0);
		geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0); /* reset history */
		CHECK(fabs(planar_gain_db(s, word, 100.0, 44100.0)) < 1.0);
	}
	CHECK(geq_registry_count(&g_reg) == 2);
}

/* ----------------------------------------------------------- nested renders */
/*
 * A frame is one hooked AudioUnitRender in progress on a thread; `parent` is
 * the render it was called from. If mixer B is pulled from inside mixer A's
 * render, A's output already contains B's audio: equalizing both applies the
 * EQ twice. Auto equalizes only the outermost processing render.
 */

static void test_nesting_top_level_matches_plain_policy(void)
{
	const geq_role roles[] = {GEQ_ROLE_SKIP, GEQ_ROLE_MIXER, GEQ_ROLE_OUTPUT};
	const geq_target targets[] = {GEQ_TARGET_AUTO, GEQ_TARGET_MIXER, GEQ_TARGET_OUTPUT,
	                              GEQ_TARGET_ALL};
	for (int r = 0; r < 3; r++)
		for (int t = 0; t < 4; t++)
			for (int active = 0; active <= 1; active++)
				CHECK(geq_should_process_in_frame(roles[r], targets[t], active,
				                                  NULL) ==
				      geq_should_process(roles[r], targets[t], active));
	CHECK(geq_frame_processing_ancestor(NULL) == NULL);
}

static void test_nesting_auto_skips_inside_processing_render(void)
{
	const geq_render_frame outer = {NULL, 0xA, 1};
	CHECK(geq_frame_processing_ancestor(&outer) == &outer);
	CHECK(geq_should_process_in_frame(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, 0, &outer) == 0);
}

static void test_nesting_diagnostic_targets_stay_raw(void)
{
	/* Mixer / All are for diagnosis: they keep processing every candidate, so
	 * comparing Auto with Mixer on the device reveals a chain by ear. */
	const geq_render_frame outer = {NULL, 0xA, 1};
	CHECK(geq_should_process_in_frame(GEQ_ROLE_MIXER, GEQ_TARGET_MIXER, 0, &outer) == 1);
	CHECK(geq_should_process_in_frame(GEQ_ROLE_MIXER, GEQ_TARGET_ALL, 0, &outer) == 1);
}

static void test_nesting_non_processing_parent_does_not_suppress(void)
{
	/* e.g. a mixer pulled by a per-client converter that we skip. */
	const geq_render_frame converter = {NULL, 0xC, 0};
	CHECK(geq_frame_processing_ancestor(&converter) == NULL);
	CHECK(geq_should_process_in_frame(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, 0, &converter) == 1);
}

static void test_nesting_finds_processing_grandparent(void)
{
	/* mixer A -> converter C -> mixer B: A's output still contains B. */
	const geq_render_frame a = {NULL, 0xA, 1};
	const geq_render_frame c = {&a, 0xC, 0};
	CHECK(geq_frame_processing_ancestor(&c) == &a);
	CHECK(geq_should_process_in_frame(GEQ_ROLE_MIXER, GEQ_TARGET_AUTO, 0, &c) == 0);
}

static void test_nesting_walk_is_bounded(void)
{
	/* A corrupted (cyclic) chain must not hang the render thread. */
	geq_render_frame x = {NULL, 0x1, 0}, y = {&x, 0x2, 0};
	x.parent = &y;
	CHECK(geq_frame_processing_ancestor(&y) == NULL);
}

/* Gain at 1 kHz after the inner render, then the outer render, run on the same
 * buffer (the outer mix contains the inner one), each only if the policy says. */
static double chained_gain_db(geq_target target)
{
	enum { N = 8192, SETTLE = 4096 };
	static float buf[N];
	const double fs = 48000.0, f = 1000.0;
	for (int i = 0; i < N; i++)
		buf[i] = (float)(0.1 * sin(2.0 * M_PI * f * i / fs));

	geq_settings settings;
	geq_settings_default(&settings);
	settings.eq.gains_db[5] = 6; /* 1 kHz band */
	settings.eq.auto_preamp = 0;
	settings.eq.preamp_db = 0;
	settings.target = target;
	const uint64_t word = geq_settings_pack(&settings);

	geq_registry_init(&g_reg);
	geq_stream *outer_s = geq_registry_acquire(&g_reg, 0xA, 0, 1);
	geq_stream *inner_s = geq_registry_acquire(&g_reg, 0xB, 0, 1);
	geq_stream_describe(outer_s, GEQ_ROLE_MIXER, GEQ_KIND_F32, fs);
	geq_stream_describe(inner_s, GEQ_ROLE_MIXER, GEQ_KIND_F32, fs);
	geq_audio_buffer ab = {1, sizeof(buf), buf};

	/* The hook decides the outer render before calling %orig, inside which
	 * the inner render runs; the inner one is post-processed first. */
	const geq_render_frame outer = {
	        NULL, 0xA, geq_should_process_in_frame(GEQ_ROLE_MIXER, target, 0, NULL)};
	if (geq_should_process_in_frame(GEQ_ROLE_MIXER, target, 0, &outer))
		geq_stream_render(inner_s, word, &ab, 1, N);
	if (outer.processes) geq_stream_render(outer_s, word, &ab, 1, N);

	double in = 0, out = 0;
	for (int i = SETTLE; i < N; i++) {
		const double x = 0.1 * sin(2.0 * M_PI * f * i / fs);
		in += x * x;
		out += (double)buf[i] * buf[i];
	}
	return 10.0 * log10(out / in);
}

static void test_describe_rearms_nesting_report(void)
{
	/* The verbose "renders inside" line is logged once per description, like
	 * the unit line, so a format change re-reports the layout. */
	geq_registry_init(&g_reg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0xB, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0);
	CHECK(s->nesting_reported == 0);
	s->nesting_reported = 1;
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	CHECK(s->nesting_reported == 0);
}

static void test_chained_mixers_equalized_once_in_auto(void)
{
	CHECK_NEAR(chained_gain_db(GEQ_TARGET_AUTO), 6.0, 0.5);
	/* Control: the raw Mixer target shows the double EQ this prevents. */
	CHECK_NEAR(chained_gain_db(GEQ_TARGET_MIXER), 12.0, 0.5);
}

static void test_process_selection(void)
{
	geq_settings s;
	geq_settings_default(&s);
	s.process_mediaserverd = 0;
	CHECK(geq_process_enabled("audiomxd", &s) == 1);
	CHECK(geq_process_enabled("mediaserverd", &s) == 0);
	CHECK(geq_process_enabled("SpringBoard", &s) == 0);
	CHECK(geq_process_enabled(NULL, &s) == 0);
}

/* ---------------------------------------------------------------- registry */

static void test_registry_acquire_and_reuse(void)
{
	geq_registry_init(&g_reg);
	geq_stream *a = geq_registry_acquire(&g_reg, 0x1000, 0, 1);
	geq_stream *b = geq_registry_acquire(&g_reg, 0x1000, 0, 2);
	geq_stream *c = geq_registry_acquire(&g_reg, 0x1000, 1, 3);
	CHECK(a != NULL);
	CHECK(a == b);
	CHECK(c != NULL && c != a);
	CHECK(geq_registry_count(&g_reg) == 2);
	CHECK(atomic_load(&a->needs_describe) == 1);
}

static void test_registry_invalidate_and_forget(void)
{
	geq_registry_init(&g_reg);
	geq_stream *a = geq_registry_acquire(&g_reg, 0x2000, 0, 1);
	geq_stream_describe(a, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	CHECK(atomic_load(&a->needs_describe) == 0);

	geq_registry_invalidate(&g_reg, 0x2000);
	CHECK(atomic_load(&a->needs_describe) == 1);

	geq_registry_forget(&g_reg, 0x2000);
	CHECK(geq_registry_count(&g_reg) == 0);
}

static void test_registry_full_then_recycles_stale(void)
{
	geq_registry_init(&g_reg);
	for (uintptr_t i = 0; i < GEQ_MAX_STREAMS; i++)
		CHECK(geq_registry_acquire(&g_reg, 0x10000 + i * 16, 0, 1000) != NULL);

	/* Full and nothing stale yet. */
	CHECK(geq_registry_acquire(&g_reg, 0xdead0, 0, 2000) == NULL);

	/* Much later: the stalest slot is recycled. */
	geq_stream *s = geq_registry_acquire(&g_reg, 0xdead0, 0, 1000 + GEQ_STALE_NS + 1);
	CHECK(s != NULL);
	CHECK(atomic_load(&s->unit) == 0xdead0);
	CHECK(geq_registry_count(&g_reg) == GEQ_MAX_STREAMS);
}

/* ---------------------------------------------------------------- render */

static void test_render_planar_and_interleaved(void)
{
	geq_registry_init(&g_reg);
	geq_settings settings;
	geq_settings_default(&settings);
	settings.eq.auto_preamp = 0;
	settings.eq.preamp_db = -6;
	const uint64_t word = geq_settings_pack(&settings);
	const double g = pow(10.0, -6.0 / 20.0);

	/* Planar stereo: two buffers, one channel each. */
	geq_stream *s = geq_registry_acquire(&g_reg, 0x3000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	float left[4] = {1, 1, 1, 1}, right[4] = {0.5f, 0.5f, 0.5f, 0.5f};
	geq_audio_buffer planar[2] = {{1, sizeof(left), left}, {1, sizeof(right), right}};
	CHECK(geq_stream_render(s, word, planar, 2, 4) == 1);
	CHECK_NEAR(left[3], g, 1e-6);
	CHECK_NEAR(right[3], 0.5 * g, 1e-6);

	/* Interleaved stereo int16 in a second stream. */
	geq_stream *t = geq_registry_acquire(&g_reg, 0x4000, 0, 1);
	geq_stream_describe(t, GEQ_ROLE_OUTPUT, GEQ_KIND_S16, 48000.0);
	int16_t inter[8] = {10000, -10000, 10000, -10000, 10000, -10000, 10000, -10000};
	geq_audio_buffer one = {2, sizeof(inter), inter};
	CHECK(geq_stream_render(t, word, &one, 1, 4) == 1);
	CHECK(abs(inter[6] - (int)lrint(10000 * g)) <= 1);
	CHECK(abs(inter[7] + (int)lrint(10000 * g)) <= 1);
}

static void test_render_respects_byte_size(void)
{
	/* inNumberFrames larger than the buffer must not overrun it. */
	geq_registry_init(&g_reg);
	geq_settings settings;
	geq_settings_default(&settings);
	settings.eq.auto_preamp = 0;
	settings.eq.preamp_db = -6;
	geq_stream *s = geq_registry_acquire(&g_reg, 0x5000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);

	float data[6] = {1, 1, 1, 1, 7, 7}; /* only first 4 belong to the buffer */
	geq_audio_buffer buf = {1, 4 * sizeof(float), data};
	geq_stream_render(s, geq_settings_pack(&settings), &buf, 1, 1024);
	CHECK(data[4] == 7.0f && data[5] == 7.0f);
}

static void test_render_noop_cases(void)
{
	geq_registry_init(&g_reg);
	geq_settings settings;
	geq_settings_default(&settings); /* flat */
	geq_stream *s = geq_registry_acquire(&g_reg, 0x6000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	float data[4] = {1, 2, 3, 4};
	geq_audio_buffer buf = {1, sizeof(data), data};

	CHECK(geq_stream_render(s, geq_settings_pack(&settings), &buf, 1, 4) == 0);
	CHECK(data[3] == 4.0f);
	CHECK(geq_stream_render(s, geq_settings_pack(&settings), NULL, 0, 4) == 0);

	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_UNSUPPORTED, 48000.0);
	settings.eq.preamp_db = -6;
	CHECK(geq_stream_render(s, geq_settings_pack(&settings), &buf, 1, 4) == 0);
}

static void test_render_too_many_channels(void)
{
	geq_registry_init(&g_reg);
	geq_settings settings;
	geq_settings_default(&settings);
	settings.eq.auto_preamp = 0;
	settings.eq.preamp_db = -6;
	geq_stream *s = geq_registry_acquire(&g_reg, 0x7000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);

	enum { CH = GEQ_MAX_CHANNELS + 2 };
	float data[CH];
	for (int i = 0; i < CH; i++)
		data[i] = 1.0f;
	geq_audio_buffer buf = {CH, sizeof(data), data};
	CHECK(geq_stream_render(s, geq_settings_pack(&settings), &buf, 1, 1) == 1);
	CHECK(data[0] < 1.0f);
	CHECK(data[CH - 1] == 1.0f); /* beyond 7.1 passes through */
}

int main(void)
{
	RUN(test_peaking_hits_gain_at_center);
	RUN(test_flat_is_inactive_and_bit_exact);
	RUN(test_disabled_is_bypass);
	RUN(test_band_boost_measured_by_signal);
	RUN(test_low_band_precision_at_44k1);
	RUN(test_auto_preamp_prevents_boost_above_0db);
	RUN(test_manual_preamp_only);
	RUN(test_band_above_nyquist_guard_skipped);
	RUN(test_gain_clamped);
	RUN(test_s16_saturates_instead_of_wrapping);
	RUN(test_s32_roundtrip_gain);
	RUN(test_interleaved_channels_independent);
	RUN(test_reconfigure_keeps_state_finite);
	RUN(test_out_of_range_channel_ignored);
	RUN(test_settings_roundtrip);
	RUN(test_settings_extremes_and_clamping);
	RUN(test_settings_zero_word_is_invalid);
	RUN(test_flat_default_packs_nonzero);
	RUN(test_presets_are_in_range);
	RUN(test_classify_units);
	RUN(test_sample_kinds);
	RUN(test_should_process_matrix);
	RUN(test_process_selection);
	RUN(test_nesting_top_level_matches_plain_policy);
	RUN(test_nesting_auto_skips_inside_processing_render);
	RUN(test_nesting_diagnostic_targets_stay_raw);
	RUN(test_nesting_non_processing_parent_does_not_suppress);
	RUN(test_nesting_finds_processing_grandparent);
	RUN(test_nesting_walk_is_bounded);
	RUN(test_chained_mixers_equalized_once_in_auto);
	RUN(test_describe_rearms_nesting_report);
	RUN(test_device_settings_words_decode);
	RUN(test_ios17_1_1_audiomxd_layout);
	RUN(test_registry_acquire_and_reuse);
	RUN(test_registry_invalidate_and_forget);
	RUN(test_registry_full_then_recycles_stale);
	RUN(test_render_planar_and_interleaved);
	RUN(test_render_respects_byte_size);
	RUN(test_render_noop_cases);
	RUN(test_render_too_many_channels);

	fprintf(stderr, "\n%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? EXIT_FAILURE : EXIT_SUCCESS;
}
