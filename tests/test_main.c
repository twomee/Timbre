/*
 * Host-side unit tests for everything that does not need iOS: the peaking
 * design, presets, unit-selection policy and the stream registry (the filter
 * chain, crossfade, wire format and publisher math have their own files).
 * Run: make -C tests run
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../Shared/geq_config_slot.h"
#include "../Shared/geq_dsp.h"
#include "../Shared/geq_policy.h"
#include "../Shared/geq_publish.h"
#include "../Shared/geq_settings.h"
#include "../Shared/geq_stream.h"
#include "../Shared/geq_wire.h"
#include "check.h"

int g_failures = 0;
int g_checks = 0;

static geq_registry g_reg; /* large; keep off the stack */
static geq_config_slot g_slot;

/* Publishes `c` as the daemon would: a fresh slot holding one generation. */
static const geq_config_slot *publish(const geq_config *c)
{
	geq_config_slot_init(&g_slot);
	geq_config_slot_store(&g_slot, c);
	return &g_slot;
}

/* A config whose whole effect is a preamp of `db` (no filters). */
static geq_config preamp_config(double db)
{
	geq_config c;
	geq_config_default(&c);
	c.eq.preamp_db = db;
	return c;
}

/* Runs the stream through the crossfade on silence so the next render sees
 * the settled filters. Zeros in, zeros out: filter history stays zero. */
static void finish_fade(geq_stream *s, const geq_config_slot *slot)
{
	static int32_t scratch[4096]; /* enough bytes for 2048 frames of any kind */
	memset(scratch, 0, sizeof scratch);
	geq_audio_buffer ab = {1, sizeof scratch, scratch};
	geq_stream_render(s, slot, &ab, 1, 2048);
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

static void test_presets_are_in_range(void)
{
	CHECK(geq_preset_count > 0);
	CHECK(strcmp(geq_presets[0].name, "Flat") == 0);
	for (int i = 0; i < geq_preset_count; i++)
		for (int b = 0; b < GEQ_NUM_BANDS; b++) {
			/* The Settings pane's band sliders span -12..+12 dB. */
			CHECK(geq_presets[i].gains_db[b] >= -12);
			CHECK(geq_presets[i].gains_db[b] <= 12);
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

/* RMS gain in dB of a sine through one planar channel, after settling. */
static double planar_gain_db(geq_stream *s, const geq_config_slot *slot, double freq, double fs)
{
	enum { N = 8192, SETTLE = 4096 };
	static float left[N], right[N];
	for (int i = 0; i < N; i++) {
		left[i] = (float)(0.25 * sin(2.0 * M_PI * freq * i / fs));
		right[i] = 0.0f;
	}
	geq_audio_buffer planar[2] = {{1, sizeof(left), left}, {1, sizeof(right), right}};
	geq_stream_render(s, slot, planar, 2, N);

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
	geq_config cfg;
	geq_config_default(&cfg);
	const geq_preset *treble = find_preset("Treble Boost");
	CHECK(treble != NULL);
	if (!treble) return;
	geq_filters_from_bands(treble->gains_db, &cfg.eq); /* preamp 0 dB */
	const geq_config_slot *slot = publish(&cfg);

	const uintptr_t units[2] = {0xd92616a80, 0xd930dcf00};
	for (int u = 0; u < 2; u++) {
		geq_stream *s = geq_registry_acquire(&g_reg, units[u], 0, 1);
		CHECK(s != NULL);
		if (!s) return;
		geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0);
		CHECK(planar_gain_db(s, slot, 10000.0, 44100.0) > 3.0);
		geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 44100.0); /* reset history */
		CHECK(fabs(planar_gain_db(s, slot, 100.0, 44100.0)) < 1.0);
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

	int gains[GEQ_NUM_BANDS] = {0};
	gains[5] = 6; /* 1 kHz band */
	geq_config cfg;
	geq_config_default(&cfg);
	geq_filters_from_bands(gains, &cfg.eq); /* preamp 0 dB */
	cfg.target = target;
	const geq_config_slot *slot = publish(&cfg);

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
		geq_stream_render(inner_s, slot, &ab, 1, N);
	if (outer.processes) geq_stream_render(outer_s, slot, &ab, 1, N);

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
	geq_config s;
	geq_config_default(&s);
	s.process_mediaserverd = 0;
	CHECK(geq_process_enabled("audiomxd", &s) == 1);
	CHECK(geq_process_enabled("mediaserverd", &s) == 0);
	CHECK(geq_process_enabled("SpringBoard", &s) == 0);
	CHECK(geq_process_enabled(NULL, &s) == 0);
}

static void test_config_for_process_folds_selection(void)
{
	geq_config c;
	geq_config_default(&c);
	c.process_mediaserverd = 0;

	geq_config a = c, m = c, sb = c, nul = c;
	geq_config_for_process("audiomxd", &a);
	geq_config_for_process("mediaserverd", &m);
	geq_config_for_process("SpringBoard", &sb);
	geq_config_for_process(NULL, &nul);
	CHECK(a.enabled == 1);
	CHECK(m.enabled == 0);
	CHECK(sb.enabled == 0);
	CHECK(nul.enabled == 0);
	/* Only `enabled` changes: filters, flags and target are kept. */
	CHECK(m.process_audiomxd == 1 && m.process_mediaserverd == 0);
	CHECK(m.target == c.target && m.eq.count == c.eq.count);

	c.enabled = 0; /* master off wins over a selected daemon */
	geq_config_for_process("audiomxd", &c);
	CHECK(c.enabled == 0);
}

/* ---------------------------------------------------------------- registry */

/* The daemon relies on this: a zero-initialized static registry is a valid
 * empty registry, so it never calls geq_registry_init (whose memset would
 * make all ~600 KB resident at load). */
static void test_registry_static_zero_needs_no_init(void)
{
	static geq_registry fresh; /* never initialized */
	CHECK(geq_registry_count(&fresh) == 0);
	geq_stream *s = geq_registry_acquire(&fresh, 0xb000, 0, 1);
	CHECK(s == &fresh.streams[0]);
	CHECK(geq_registry_count(&fresh) == 1);
	CHECK(atomic_load(&s->needs_describe) == 1);
	CHECK(s->applied_generation == 0);
	CHECK(geq_xfade_needs_processing(&s->xf) == 0);
}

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
	const geq_config cfg = preamp_config(-6.0);
	const geq_config_slot *slot = publish(&cfg);
	const double g = pow(10.0, -6.0 / 20.0);

	/* Planar stereo: two buffers, one channel each. */
	geq_stream *s = geq_registry_acquire(&g_reg, 0x3000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	finish_fade(s, slot);
	float left[4] = {1, 1, 1, 1}, right[4] = {0.5f, 0.5f, 0.5f, 0.5f};
	geq_audio_buffer planar[2] = {{1, sizeof(left), left}, {1, sizeof(right), right}};
	CHECK(geq_stream_render(s, slot, planar, 2, 4) == 1);
	CHECK_NEAR(left[3], g, 1e-6);
	CHECK_NEAR(right[3], 0.5 * g, 1e-6);

	/* Interleaved stereo int16 in a second stream. */
	geq_stream *t = geq_registry_acquire(&g_reg, 0x4000, 0, 1);
	geq_stream_describe(t, GEQ_ROLE_OUTPUT, GEQ_KIND_S16, 48000.0);
	finish_fade(t, slot);
	int16_t inter[8] = {10000, -10000, 10000, -10000, 10000, -10000, 10000, -10000};
	geq_audio_buffer one = {2, sizeof(inter), inter};
	CHECK(geq_stream_render(t, slot, &one, 1, 4) == 1);
	CHECK(abs(inter[6] - (int)lrint(10000 * g)) <= 1);
	CHECK(abs(inter[7] + (int)lrint(10000 * g)) <= 1);
}

static void test_render_respects_byte_size(void)
{
	/* inNumberFrames larger than the buffer must not overrun it. */
	geq_registry_init(&g_reg);
	const geq_config cfg = preamp_config(-6.0);
	const geq_config_slot *slot = publish(&cfg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0x5000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);

	float data[6] = {1, 1, 1, 1, 7, 7}; /* only first 4 belong to the buffer */
	geq_audio_buffer buf = {1, 4 * sizeof(float), data};
	geq_stream_render(s, slot, &buf, 1, 1024);
	CHECK(data[4] == 7.0f && data[5] == 7.0f);
}

static void test_render_noop_cases(void)
{
	geq_registry_init(&g_reg);
	geq_config cfg;
	geq_config_default(&cfg); /* flat */
	const geq_config_slot *slot = publish(&cfg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0x6000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	float data[4] = {1, 2, 3, 4};
	geq_audio_buffer buf = {1, sizeof(data), data};

	CHECK(geq_stream_render(s, slot, &buf, 1, 4) == 0);
	CHECK(data[3] == 4.0f);
	CHECK(geq_stream_render(s, slot, NULL, 0, 4) == 0);

	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_UNSUPPORTED, 48000.0);
	cfg.eq.preamp_db = -6;
	geq_config_slot_store(&g_slot, &cfg);
	CHECK(geq_stream_render(s, slot, &buf, 1, 4) == 0);
}

static void test_render_too_many_channels(void)
{
	geq_registry_init(&g_reg);
	const geq_config cfg = preamp_config(-6.0);
	const geq_config_slot *slot = publish(&cfg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0x7000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	finish_fade(s, slot);

	enum { CH = GEQ_MAX_CHANNELS + 2 };
	float data[CH];
	for (int i = 0; i < CH; i++)
		data[i] = 1.0f;
	geq_audio_buffer buf = {CH, sizeof(data), data};
	CHECK(geq_stream_render(s, slot, &buf, 1, 1) == 1);
	CHECK(data[0] < 1.0f);
	CHECK(data[CH - 1] == 1.0f); /* beyond 7.1 passes through */
}

/* ---------------------------------------------------------------- NaN recovery */

static geq_config peak_config(double gain_db)
{
	geq_config c;
	geq_config_default(&c);
	c.eq.count = 1;
	c.eq.filters[0] = (geq_filter){GEQ_FILTER_PEAK, 1000.0, gain_db, 1.0};
	return c;
}

/* Renders `frames` of a quiet 440 Hz tone through a planar stereo stream,
 * in 512-frame blocks. Returns 1 if every output sample was finite. */
static int render_tone(geq_stream *s, const geq_config_slot *slot, int frames)
{
	enum { BLK = 512 };
	static float l[BLK], r[BLK];
	static int pos;
	int finite = 1;
	for (int done = 0; done < frames; done += BLK) {
		for (int i = 0; i < BLK; i++, pos++)
			l[i] = r[i] = (float)(0.1 * sin(2.0 * M_PI * 440.0 * pos / 48000.0));
		geq_audio_buffer planar[2] = {{1, sizeof l, l}, {1, sizeof r, r}};
		geq_stream_render(s, slot, planar, 2, BLK);
		for (int i = 0; i < BLK; i++)
			if (!isfinite(l[i]) || !isfinite(r[i])) finite = 0;
	}
	return finite;
}

/* One block with a NaN sample on the left channel. Returns 1 if the whole
 * block came out finite. */
static int render_nan_block(geq_stream *s, const geq_config_slot *slot)
{
	float l[256], r[256];
	for (int i = 0; i < 256; i++)
		l[i] = r[i] = 0.1f;
	l[17] = NAN;
	geq_audio_buffer planar[2] = {{1, sizeof l, l}, {1, sizeof r, r}};
	CHECK(geq_stream_render(s, slot, planar, 2, 256) == 1);
	for (int i = 0; i < 256; i++)
		if (!isfinite(l[i]) || !isfinite(r[i])) return 0;
	return 1;
}

static void test_render_recovers_from_nan(void)
{
	geq_registry_init(&g_reg);
	const geq_config cfg = peak_config(6.0);
	const geq_config_slot *slot = publish(&cfg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0x8000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	finish_fade(s, slot);
	CHECK_NEAR(planar_gain_db(s, slot, 1000.0, 48000.0), 6.0, 0.1);

	/* The poisoned block is muted, and the very next block is finite. */
	CHECK(render_nan_block(s, slot));
	CHECK(render_tone(s, slot, 512));

	/* The EQ fades back in from identity: full gain once settled. */
	CHECK(render_tone(s, slot, 48000));
	CHECK_NEAR(planar_gain_db(s, slot, 1000.0, 48000.0), 6.0, 0.1);
}

static void test_render_nan_then_reconfigure_is_finite(void)
{
	geq_registry_init(&g_reg);
	geq_config cfg = peak_config(6.0);
	const geq_config_slot *slot = publish(&cfg);
	geq_stream *s = geq_registry_acquire(&g_reg, 0x9000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	finish_fade(s, slot);

	render_nan_block(s, slot);
	cfg = peak_config(-4.0);
	geq_config_slot_store(&g_slot, &cfg);
	CHECK(render_tone(s, slot, 48000));
	CHECK_NEAR(planar_gain_db(s, slot, 1000.0, 48000.0), -4.0, 0.1);
}

/* ---------------------------------------------------------------- daemon selection */

enum { SEL_N = 48000, SEL_BLK = 256 };
static float g_sel[SEL_N];
static int g_sel_pos;

/* Renders frames [at, at + n) of a 1 kHz tone through a mono stream. */
static void sel_run(geq_stream *s, const geq_config_slot *slot, int at, int n)
{
	for (int done = 0; done < n; done += SEL_BLK) {
		float *p = g_sel + at + done;
		for (int i = 0; i < SEL_BLK; i++, g_sel_pos++)
			p[i] = (float)(0.5 * sin(2.0 * M_PI * 1000.0 * g_sel_pos / 48000.0));
		geq_audio_buffer ab = {1, SEL_BLK * sizeof(float), p};
		geq_stream_render(s, slot, &ab, 1, SEL_BLK);
	}
}

static double sel_max_step(int from, int to)
{
	double m = 0.0;
	for (int i = from + 1; i < to; i++) {
		const double d = fabs((double)g_sel[i] - (double)g_sel[i - 1]);
		if (d > m) m = d;
	}
	return m;
}

/* Deselecting this daemon in settings fades the EQ out (to bit-exact bypass)
 * instead of cutting it, and reselecting fades it back in, as the daemon now
 * stores the selection folded into `enabled` (geq_config_for_process). */
static void test_render_daemon_selection_fades(void)
{
	geq_registry_init(&g_reg);
	g_sel_pos = 0;
	geq_config on = peak_config(9.0);
	geq_config_for_process("audiomxd", &on);
	const geq_config_slot *slot = publish(&on);
	geq_stream *s = geq_registry_acquire(&g_reg, 0xa000, 0, 1);
	geq_stream_describe(s, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);

	sel_run(s, slot, 0, 9984); /* fade in + settle */
	const double steady_eq = sel_max_step(4992, 9984);

	geq_config off = peak_config(9.0);
	off.process_audiomxd = 0;
	geq_config_for_process("audiomxd", &off);
	CHECK(off.enabled == 0);
	geq_config_slot_store(&g_slot, &off);
	sel_run(s, slot, 9984, 1536); /* the fade out (960 frames) */
	const double fade_out = sel_max_step(9984 - 1, 9984 + 1536);

	/* After the fade the stream is bit-exact: no processing at all. */
	float in[SEL_BLK], buf[SEL_BLK];
	for (int i = 0; i < SEL_BLK; i++)
		in[i] = buf[i] = (float)(0.5 * sin(0.37 * i));
	geq_audio_buffer ab = {1, sizeof buf, buf};
	CHECK(geq_stream_render(s, slot, &ab, 1, SEL_BLK) == 0);
	CHECK(memcmp(in, buf, sizeof in) == 0);

	sel_run(s, slot, 11520, 9984);
	const double steady_flat = sel_max_step(11520 + 4992, 11520 + 9984);

	geq_config_slot_store(&g_slot, &on); /* reselected */
	sel_run(s, slot, 21504, 1536);
	const double fade_in = sel_max_step(21504 - 1, 21504 + 1536);
	sel_run(s, slot, 23040, 9984);

	const double lim = 1.25 * fmax(steady_eq, steady_flat); /* as test_xfade */
	CHECK(fade_out <= lim);
	CHECK(fade_in <= lim);
	CHECK(geq_xfade_needs_processing(&s->xf) == 1);
}

int main(void)
{
	RUN(test_peaking_hits_gain_at_center);
	RUN(test_presets_are_in_range);
	RUN(test_classify_units);
	RUN(test_sample_kinds);
	RUN(test_should_process_matrix);
	RUN(test_process_selection);
	RUN(test_config_for_process_folds_selection);
	RUN(test_nesting_top_level_matches_plain_policy);
	RUN(test_nesting_auto_skips_inside_processing_render);
	RUN(test_nesting_diagnostic_targets_stay_raw);
	RUN(test_nesting_non_processing_parent_does_not_suppress);
	RUN(test_nesting_finds_processing_grandparent);
	RUN(test_nesting_walk_is_bounded);
	RUN(test_chained_mixers_equalized_once_in_auto);
	RUN(test_describe_rearms_nesting_report);
	RUN(test_ios17_1_1_audiomxd_layout);
	RUN(test_registry_static_zero_needs_no_init);
	RUN(test_registry_acquire_and_reuse);
	RUN(test_registry_invalidate_and_forget);
	RUN(test_registry_full_then_recycles_stale);
	RUN(test_render_planar_and_interleaved);
	RUN(test_render_respects_byte_size);
	RUN(test_render_noop_cases);
	RUN(test_render_too_many_channels);
	RUN(test_render_recovers_from_nan);
	RUN(test_render_nan_then_reconfigure_is_finite);
	RUN(test_render_daemon_selection_fades);

	RUN(run_filter_tests);
	RUN(run_chain_tests);
	RUN(run_xfade_tests);
	RUN(run_wire_tests);
	RUN(run_publish_tests);
	RUN(run_config_slot_tests);
	RUN(run_status_tests);
	RUN(run_device_tests);
	RUN(run_profile_tests);
	RUN(run_cpu_tests);

	fprintf(stderr, "\n%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? EXIT_FAILURE : EXIT_SUCCESS;
}
