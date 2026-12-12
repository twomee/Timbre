/* Tests for the status word and the registry role counts. */
#include <string.h>

#include "../Shared/geq_status.h"
#include "../Shared/geq_stream.h"
#include "check.h"

static geq_registry g_status_reg; /* large; keep off the stack */

static void test_status_roundtrip(void)
{
	const geq_status lo = {1, 0, 0, 0, 0, GEQ_AGE_NEVER, 0, 0, 0};
	const geq_status hi = {1, 1, 63, 63, 1, GEQ_AGE_OLDER, 0xFFFF, 0, 0};
	const geq_status cases[2] = {lo, hi};
	for (int i = 0; i < 2; i++) {
		geq_status out;
		memset(&out, 0xAA, sizeof out);
		CHECK(geq_status_unpack(geq_status_pack(&cases[i]), &out) == 1);
		CHECK(out.loaded == 1);
		CHECK(out.active == cases[i].active);
		CHECK(out.mixer_streams == cases[i].mixer_streams);
		CHECK(out.output_streams == cases[i].output_streams);
		CHECK(out.nesting_seen == cases[i].nesting_seen);
		CHECK(out.last_render == cases[i].last_render);
		CHECK(out.generation == cases[i].generation);
	}
	/* Fields do not bleed into each other. */
	const geq_status m = {1, 0, 63, 0, 0, GEQ_AGE_NEVER, 0, 0, 0};
	geq_status out;
	CHECK(geq_status_unpack(geq_status_pack(&m), &out) == 1);
	CHECK(out.output_streams == 0 && out.generation == 0 && out.active == 0);
}

/* The daemon's own plumbing: wire tokens registered, CHANGED listener live.
 * Each is its own bit, independent of every other field. */
static void test_status_plumbing_bits(void)
{
	geq_status st = {1, 0, 0, 0, 0, GEQ_AGE_NEVER, 0, 0, 0};
	st.tokens_ok = 1;
	CHECK(geq_status_pack(&st) == ((1ULL << 63) | (1ULL << 33)));
	st.tokens_ok = 0;
	st.listening = 1;
	CHECK(geq_status_pack(&st) == ((1ULL << 63) | (1ULL << 34)));

	const geq_status all = {1, 1, 63, 63, 1, GEQ_AGE_OLDER, 0xFFFF, 1, 1};
	geq_status out;
	memset(&out, 0xAA, sizeof out);
	CHECK(geq_status_unpack(geq_status_pack(&all), &out) == 1);
	CHECK(out.listening == 1 && out.tokens_ok == 1);
	CHECK(out.active == 1 && out.generation == 0xFFFF && out.mixer_streams == 63);

	const geq_status none = {1, 1, 63, 63, 1, GEQ_AGE_OLDER, 0xFFFF, 0, 0};
	memset(&out, 0xAA, sizeof out);
	CHECK(geq_status_unpack(geq_status_pack(&none), &out) == 1);
	CHECK(out.listening == 0 && out.tokens_ok == 0);
}

static void test_status_counts_saturate(void)
{
	const geq_status s = {1, 1, 100, 200, 0, GEQ_AGE_NEVER, 7, 0, 0};
	geq_status out;
	CHECK(geq_status_unpack(geq_status_pack(&s), &out) == 1);
	CHECK(out.mixer_streams == 63);
	CHECK(out.output_streams == 63);
	const geq_status neg = {1, 1, -5, -1, 0, GEQ_AGE_NEVER, 7, 0, 0};
	CHECK(geq_status_unpack(geq_status_pack(&neg), &out) == 1);
	CHECK(out.mixer_streams == 0 && out.output_streams == 0);
}

static void test_status_zero_word_is_no_reply(void)
{
	geq_status out;
	CHECK(geq_status_unpack(0, &out) == 0);
	/* Any word without the loaded bit is not a reply. */
	CHECK(geq_status_unpack(0x7FFFFFFFFFFFFFFFULL, &out) == 0);
	/* A packed status is never zero, even when everything else is. */
	const geq_status z = {1, 0, 0, 0, 0, GEQ_AGE_NEVER, 0, 0, 0};
	CHECK(geq_status_pack(&z) != 0);
}

static void test_age_buckets(void)
{
	const uint64_t S = 1000000000ULL, now = 1000 * S;
	CHECK(geq_age_bucket(now, 0) == GEQ_AGE_NEVER);
	CHECK(geq_age_bucket(now, now - S / 2) == GEQ_AGE_UNDER_1S);
	CHECK(geq_age_bucket(now, now - 5 * S) == GEQ_AGE_UNDER_10S);
	CHECK(geq_age_bucket(now, now - 30 * S) == GEQ_AGE_UNDER_60S);
	CHECK(geq_age_bucket(now, now - 120 * S) == GEQ_AGE_OLDER);
	/* Boundaries are exact: the upper bound belongs to the next bucket. */
	CHECK(geq_age_bucket(now, now - (S - 1)) == GEQ_AGE_UNDER_1S);
	CHECK(geq_age_bucket(now, now - S) == GEQ_AGE_UNDER_10S);
	CHECK(geq_age_bucket(now, now - (10 * S - 1)) == GEQ_AGE_UNDER_10S);
	CHECK(geq_age_bucket(now, now - 10 * S) == GEQ_AGE_UNDER_60S);
	CHECK(geq_age_bucket(now, now - (60 * S - 1)) == GEQ_AGE_UNDER_60S);
	CHECK(geq_age_bucket(now, now - 60 * S) == GEQ_AGE_OLDER);
	/* Clock oddity: last in the future counts as recent. */
	CHECK(geq_age_bucket(now, now + 5) == GEQ_AGE_UNDER_1S);
	CHECK(geq_age_bucket(now, now) == GEQ_AGE_UNDER_1S);
}

static void test_registry_role_counts(void)
{
	geq_registry_init(&g_status_reg);
	geq_stream *a = geq_registry_acquire(&g_status_reg, 0x1, 0, 1);
	geq_stream *b = geq_registry_acquire(&g_status_reg, 0x2, 0, 1);
	geq_stream *c = geq_registry_acquire(&g_status_reg, 0x3, 0, 1);
	geq_stream *d = geq_registry_acquire(&g_status_reg, 0x4, 1, 1);
	geq_stream_describe(a, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	geq_stream_describe(b, GEQ_ROLE_MIXER, GEQ_KIND_F32, 48000.0);
	geq_stream_describe(c, GEQ_ROLE_OUTPUT, GEQ_KIND_F32, 48000.0);
	geq_stream_describe(d, GEQ_ROLE_SKIP, GEQ_KIND_F32, 48000.0);
	int mixers = -1, outputs = -1;
	geq_registry_role_counts(&g_status_reg, &mixers, &outputs);
	CHECK(mixers == 2);
	CHECK(outputs == 1);

	/* Freed slots are not counted. */
	geq_registry_forget(&g_status_reg, 0x1);
	geq_registry_role_counts(&g_status_reg, &mixers, &outputs);
	CHECK(mixers == 1 && outputs == 1);
}

void run_status_tests(void)
{
	RUN(test_status_roundtrip);
	RUN(test_status_plumbing_bits);
	RUN(test_status_counts_saturate);
	RUN(test_status_zero_word_is_no_reply);
	RUN(test_age_buckets);
	RUN(test_registry_role_counts);
}
