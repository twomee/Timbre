/* Wire format v2: field precision, header layout, and the seqlock read/write protocol. */
#include <stdint.h>
#include <string.h>

#include "../Shared/geq_wire.h"
#include "check.h"

enum { HDR_IDX = GEQ_MAX_FILTERS };

typedef struct fake_io {
	uint64_t slots[GEQ_MAX_FILTERS + 1];
	int hdr_gets;
	int fail_get; /* get fails for this slot index (+1), 0 = never */
	int fail_set;
	int sets;
	int set_log[64];
	uint64_t set_words[64];
	/* Called before each header get; may mutate slots to simulate a concurrent writer. */
	void (*hook)(struct fake_io *f);
	/* Called before each filter get (filter_gets counts them, 1-based). */
	int filter_gets;
	void (*filter_hook)(struct fake_io *f);
} fake_io;

static int idx(int slot)
{
	return slot == GEQ_WIRE_SLOT_HDR ? HDR_IDX : slot;
}

static int fake_get(void *ctx, int slot, uint64_t *w)
{
	fake_io *f = ctx;
	if (slot == GEQ_WIRE_SLOT_HDR) {
		f->hdr_gets++;
		if (f->hook) f->hook(f);
	} else {
		f->filter_gets++;
		if (f->filter_hook) f->filter_hook(f);
	}
	if (f->fail_get == idx(slot) + 1) return 0;
	*w = f->slots[idx(slot)];
	return 1;
}

static int fake_set(void *ctx, int slot, uint64_t w)
{
	fake_io *f = ctx;
	if (f->fail_set == idx(slot) + 1) return 0;
	if (f->sets < 64) {
		f->set_log[f->sets] = slot;
		f->set_words[f->sets] = w;
	}
	f->sets++;
	f->slots[idx(slot)] = w;
	return 1;
}

static geq_wire_io io_of(fake_io *f)
{
	geq_wire_io io = {f, fake_get, fake_set};
	return io;
}

static geq_config sample_config(int count)
{
	geq_config c;
	geq_config_default(&c);
	c.eq.count = count;
	c.eq.preamp_db = -3.5;
	for (int i = 0; i < count; i++) {
		c.eq.filters[i].type = (geq_filter_type)(i % GEQ_FILTER_TYPE_COUNT);
		c.eq.filters[i].freq_hz = 100.0 + 50.0 * i;
		c.eq.filters[i].gain_db = -6.0 + 0.5 * i;
		c.eq.filters[i].q = 0.5 + 0.1 * i;
	}
	return c;
}

static void test_wire_filter_roundtrip_precision(void)
{
	for (int t = 0; t < GEQ_FILTER_TYPE_COUNT; t++) {
		geq_filter in = {(geq_filter_type)t, 1000.0, 1.0, 1.0}, out;
		CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&in), &out));
		CHECK(out.type == (geq_filter_type)t);
	}
	const double freqs[] = {20, 105, 1000, 19999};
	const double gains[] = {-24.0, -2.5, 0.1, 24.0};
	const double qs[] = {0.1, 0.7, 1.41, 10};
	for (int i = 0; i < 4; i++) {
		geq_filter in = {GEQ_FILTER_PEAK, freqs[i], gains[i], qs[i]}, out;
		CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&in), &out));
		CHECK(fabs(out.freq_hz - in.freq_hz) / in.freq_hz < 0.001);
		CHECK_NEAR(out.gain_db, in.gain_db, 0.05);
		CHECK(fabs(out.q - in.q) / in.q < 0.0025);
	}
}

static void test_wire_pack_clamps_and_nan(void)
{
	geq_filter out;
	geq_filter hi = {GEQ_FILTER_PEAK, 5.0, 30.0, 0.0};
	CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&hi), &out));
	CHECK_NEAR(out.gain_db, 24.0, 1e-9);
	CHECK_NEAR(out.freq_hz, 20.0, 1e-9);
	CHECK_NEAR(out.q, 0.1, 1e-9);

	geq_filter nn = {GEQ_FILTER_PEAK, NAN, NAN, NAN};
	CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&nn), &out));
	CHECK_NEAR(out.gain_db, 0.0, 1e-9);
	CHECK(fabs(out.freq_hz - 1000.0) / 1000.0 < 0.001);
	CHECK(fabs(out.q - 0.7071) / 0.7071 < 0.0025);

	geq_config c = sample_config(0), r;
	uint16_t gen;
	c.eq.preamp_db = NAN;
	CHECK(geq_wire_unpack_header(geq_wire_pack_header(&c, 1), &r, &gen));
	CHECK_NEAR(r.eq.preamp_db, 0.0, 1e-9);
	c.eq.preamp_db = 99.0;
	CHECK(geq_wire_unpack_header(geq_wire_pack_header(&c, 1), &r, &gen));
	CHECK_NEAR(r.eq.preamp_db, 25.5, 1e-9);
	c.eq.preamp_db = -99.0;
	CHECK(geq_wire_unpack_header(geq_wire_pack_header(&c, 1), &r, &gen));
	CHECK_NEAR(r.eq.preamp_db, -25.5, 1e-9);
}

/* Out-of-int-range values must be clamped as doubles before the int cast
 * (casting 1e31 to int is UB; `make -C tests sanitize` traps it). */
static void test_wire_pack_huge_values_without_ub(void)
{
	const double huge[] = {INFINITY, -INFINITY, 1e30, -1e30};
	const double expect_gain[] = {24.0, -24.0, 24.0, -24.0};
	const double expect_preamp[] = {25.5, -25.5, 25.5, -25.5};
	for (size_t i = 0; i < sizeof huge / sizeof huge[0]; i++) {
		geq_filter f = {GEQ_FILTER_PEAK, 1000.0, huge[i], 1.0}, out;
		CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&f), &out));
		CHECK_NEAR(out.gain_db, expect_gain[i], 1e-9);

		f.freq_hz = huge[i];
		f.q = huge[i];
		CHECK(geq_wire_unpack_filter(geq_wire_pack_filter(&f), &out));

		geq_config c = sample_config(0), r;
		uint16_t gen;
		c.eq.preamp_db = huge[i];
		CHECK(geq_wire_unpack_header(geq_wire_pack_header(&c, 1), &r, &gen));
		CHECK_NEAR(r.eq.preamp_db, expect_preamp[i], 1e-9);
	}
}

static void test_wire_filter_invalid_words(void)
{
	geq_filter f;
	CHECK(!geq_wire_unpack_filter(0, &f));
	uint64_t valid = geq_wire_pack_filter(&(geq_filter){GEQ_FILTER_PEAK, 1000, 0, 1});
	CHECK(geq_wire_unpack_filter(valid, &f));
	for (uint64_t t = 5; t <= 7; t++) {
		uint64_t w = (valid & ~(7ULL << 60)) | (t << 60);
		CHECK(!geq_wire_unpack_filter(w, &f));
	}
	CHECK(!geq_wire_unpack_filter(valid & ~(1ULL << 63), &f));
}

static void test_wire_header_roundtrip(void)
{
	const int counts[] = {0, 24};
	const uint16_t gens[] = {0, 65535};
	const double preamps[] = {-25.5, 0.0, 25.5};
	for (int t = 0; t < 4; t++)
		for (int a = 0; a < 2; a++)
			for (int g = 0; g < 2; g++)
				for (int p = 0; p < 3; p++) {
					geq_config c, r;
					uint16_t gen = 7;
					geq_config_default(&c);
					c.target = (geq_target)t;
					c.eq.count = counts[a];
					c.eq.preamp_db = preamps[p];
					c.enabled = t & 1;
					c.verbose = (t >> 1) & 1;
					c.process_audiomxd = a;
					c.process_mediaserverd = !a;
					memset(&r, 0, sizeof r);
					CHECK(geq_wire_unpack_header(
					        geq_wire_pack_header(&c, gens[g]), &r, &gen));
					CHECK(gen == gens[g]);
					CHECK(r.target == c.target);
					CHECK(r.eq.count == c.eq.count);
					CHECK_NEAR(r.eq.preamp_db, c.eq.preamp_db, 1e-9);
					CHECK(r.enabled == c.enabled);
					CHECK(r.verbose == c.verbose);
					CHECK(r.process_audiomxd == c.process_audiomxd);
					CHECK(r.process_mediaserverd == c.process_mediaserverd);
				}
}

static void test_wire_header_clamps(void)
{
	geq_config c, r;
	uint16_t gen;
	geq_config_default(&c);
	uint64_t h = geq_wire_pack_header(&c, 1);
	/* count code 31 -> 24 */
	uint64_t w = (h & ~(31ULL << 39)) | (31ULL << 39);
	CHECK(geq_wire_unpack_header(w, &r, &gen));
	CHECK(r.eq.count == 24);
	/* preamp code 511 -> +25.5 */
	w = (h & ~(511ULL << 30)) | (511ULL << 30);
	CHECK(geq_wire_unpack_header(w, &r, &gen));
	CHECK_NEAR(r.eq.preamp_db, 25.5, 1e-9);
	/* gain code 511 -> +24.0 */
	geq_filter f, out;
	f.type = GEQ_FILTER_PEAK, f.freq_hz = 1000, f.gain_db = 0, f.q = 1;
	uint64_t fw = geq_wire_pack_filter(&f);
	fw = (fw & ~(511ULL << 39)) | (511ULL << 39);
	CHECK(geq_wire_unpack_filter(fw, &out));
	CHECK_NEAR(out.gain_db, 24.0, 1e-9);
}

static void test_wire_header_rejects_other_version(void)
{
	geq_config c, r;
	uint16_t gen;
	geq_config_default(&c);
	uint64_t h = geq_wire_pack_header(&c, 3);
	CHECK(geq_wire_unpack_header(h, &r, &gen));
	for (uint64_t v = 1; v <= 3; v += 2) {
		uint64_t w = (h & ~(7ULL << 60)) | (v << 60);
		CHECK(!geq_wire_unpack_header(w, &r, &gen));
	}
	CHECK(!geq_wire_unpack_header(h & ~(1ULL << 63), &r, &gen));
}

/* Seqlock writer: header marked WRITING (new generation) first, then the
 * filters, then the clean header with the same generation. */
static void test_wire_write_order(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(24), r;
	CHECK(geq_wire_write(&io, &c, 9) == GEQ_WIRE_OK);
	CHECK(f.sets == 26);
	CHECK(f.set_log[0] == GEQ_WIRE_SLOT_HDR);
	CHECK((f.set_words[0] & GEQ_WIRE_HDR_WRITING) != 0);
	for (int i = 0; i < 24; i++)
		CHECK(f.set_log[1 + i] == i);
	CHECK(f.set_log[25] == GEQ_WIRE_SLOT_HDR);
	CHECK((f.set_words[25] & GEQ_WIRE_HDR_WRITING) == 0);
	/* Same header apart from the bit: generation and fields are final. */
	CHECK((f.set_words[0] & ~GEQ_WIRE_HDR_WRITING) == f.set_words[25]);

	/* Unpacking ignores the bit (publishers read the generation from it). */
	uint16_t gen = 0;
	CHECK(geq_wire_unpack_header(f.set_words[0], &r, &gen));
	CHECK(gen == 9);
}

static void test_wire_write_io_error_stops(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	f.fail_set = 3 + 1; /* slot 3 fails */
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(8);
	CHECK(geq_wire_write(&io, &c, 1) == GEQ_WIRE_IO_ERROR);
	CHECK(f.sets == 4); /* header (WRITING) + filters 0..2 */
	/* The header stays WRITING: readers keep their previous config. */
	CHECK((f.slots[HDR_IDX] & GEQ_WIRE_HDR_WRITING) != 0);

	/* The first header set fails: no filter is touched. */
	memset(&f, 0, sizeof f);
	f.fail_set = HDR_IDX + 1;
	CHECK(geq_wire_write(&io, &c, 1) == GEQ_WIRE_IO_ERROR);
	CHECK(f.sets == 0);
}

/* A header left WRITING (a stalled or failed writer) never reads as OK. */
static void test_wire_read_writing_header_is_torn(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(4), r;
	CHECK(geq_wire_write(&io, &c, 7) == GEQ_WIRE_OK);
	f.slots[HDR_IDX] |= GEQ_WIRE_HDR_WRITING;
	f.hdr_gets = 0;

	memset(&r, 0x5a, sizeof r);
	const geq_config before = r;
	uint16_t gen = 4242;
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_TORN);
	CHECK(memcmp(&r, &before, sizeof r) == 0);
	CHECK(gen == 4242);
	CHECK(f.hdr_gets == GEQ_WIRE_MAX_RETRIES);
}

/* Checks that a successful read returned exactly the set behind `slots`
 * (header + filter words as a writer left them), not a mix. */
static int read_matches(const geq_config *r, uint16_t gen, const uint64_t *slots)
{
	geq_config want;
	uint16_t want_gen = 0;
	memset(&want, 0, sizeof want);
	if (!geq_wire_unpack_header(slots[HDR_IDX], &want, &want_gen)) return 0;
	if (gen != want_gen || r->eq.count != want.eq.count) return 0;
	for (int i = 0; i < want.eq.count; i++) {
		geq_filter w;
		if (!geq_wire_unpack_filter(slots[i], &w)) return 0;
		const geq_filter *g = &r->eq.filters[i];
		if (g->type != w.type || g->freq_hz != w.freq_hz || g->gain_db != w.gain_db ||
		    g->q != w.q)
			return 0;
	}
	return 1;
}

/* Replays a recorded writer against the reader: before every reader get,
 * `per_get` more writer sets land (0 = the writer is stalled). */
typedef struct {
	uint64_t slots[GEQ_MAX_FILTERS + 1];
	int op_slot[64];
	uint64_t op_word[64];
	int ops, applied, per_get;
} script_io;

static int script_get(void *ctx, int slot, uint64_t *w)
{
	script_io *s = ctx;
	for (int k = 0; k < s->per_get && s->applied < s->ops; k++, s->applied++)
		s->slots[idx(s->op_slot[s->applied])] = s->op_word[s->applied];
	*w = s->slots[idx(slot)];
	return 1;
}

/* For every point a writer can be at (stalled, or still advancing while the
 * reader runs), a read is OK only with the complete old or the complete new
 * set; otherwise it is TORN. */
static void test_wire_read_never_returns_a_mixed_set(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io wio = io_of(&f);
	geq_config old_cfg = sample_config(6), new_cfg = sample_config(6);
	for (int i = 0; i < 6; i++)
		new_cfg.eq.filters[i].gain_db += 3.0; /* every word differs */
	CHECK(geq_wire_write(&wio, &old_cfg, 1) == GEQ_WIRE_OK);
	uint64_t old_slots[GEQ_MAX_FILTERS + 1];
	memcpy(old_slots, f.slots, sizeof old_slots);
	f.sets = 0;
	CHECK(geq_wire_write(&wio, &new_cfg, 2) == GEQ_WIRE_OK);
	uint64_t new_slots[GEQ_MAX_FILTERS + 1];
	memcpy(new_slots, f.slots, sizeof new_slots);
	const int ops = f.sets;

	int mixed = 0, ok_old = 0, ok_new = 0;
	for (int per_get = 0; per_get <= 3; per_get++) {
		for (int prefix = 0; prefix <= ops; prefix++) {
			static script_io s;
			memset(&s, 0, sizeof s);
			memcpy(s.slots, old_slots, sizeof s.slots);
			memcpy(s.op_slot, f.set_log, sizeof s.op_slot);
			memcpy(s.op_word, f.set_words, sizeof s.op_word);
			s.ops = ops;
			for (; s.applied < prefix; s.applied++)
				s.slots[idx(s.op_slot[s.applied])] = s.op_word[s.applied];
			s.per_get = per_get;

			geq_wire_io io = {&s, script_get, fake_set};
			geq_config r;
			uint16_t gen = 0;
			const geq_wire_status st = geq_wire_read(&io, &r, &gen);
			CHECK(st == GEQ_WIRE_OK || st == GEQ_WIRE_TORN);
			if (st != GEQ_WIRE_OK) continue;
			if (read_matches(&r, gen, old_slots))
				ok_old++;
			else if (read_matches(&r, gen, new_slots))
				ok_new++;
			else
				mixed++;
		}
	}
	CHECK(mixed == 0);
	CHECK(ok_old > 0 && ok_new > 0); /* the scenarios do reach both ends */
}

/* A writer that runs a whole publish between two of the reader's filter
 * reads: the reader retries and returns the new set (or TORN), never a mix. */
static geq_config g_mid_cfg;
static void write_mid_filters(fake_io *f)
{
	if (f->filter_gets != 2) return;
	geq_wire_io io = io_of(f);
	geq_wire_write(&io, &g_mid_cfg, 2);
}

static void test_wire_read_writer_between_filter_reads(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config old_cfg = sample_config(5), r;
	g_mid_cfg = sample_config(5);
	for (int i = 0; i < 5; i++)
		g_mid_cfg.eq.filters[i].gain_db += 3.0;
	CHECK(geq_wire_write(&io, &old_cfg, 1) == GEQ_WIRE_OK);
	f.filter_hook = write_mid_filters;

	uint16_t gen = 0;
	const geq_wire_status st = geq_wire_read(&io, &r, &gen);
	CHECK(st == GEQ_WIRE_OK || st == GEQ_WIRE_TORN);
	if (st == GEQ_WIRE_OK) CHECK(read_matches(&r, gen, f.slots) && gen == 2);
}

static void test_wire_read_roundtrip(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(10), r;
	uint16_t gen = 0;
	CHECK(geq_wire_write(&io, &c, 1234) == GEQ_WIRE_OK);
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_OK);
	CHECK(gen == 1234);
	CHECK(r.eq.count == 10);
	CHECK_NEAR(r.eq.preamp_db, -3.5, 1e-9);
	CHECK(r.enabled == c.enabled && r.target == c.target);
	for (int i = 0; i < 10; i++) {
		CHECK(r.eq.filters[i].type == c.eq.filters[i].type);
		CHECK_NEAR(r.eq.filters[i].gain_db, c.eq.filters[i].gain_db, 0.05);
		CHECK(fabs(r.eq.filters[i].freq_hz - c.eq.filters[i].freq_hz) /
		              c.eq.filters[i].freq_hz <
		      0.001);
	}
	CHECK(f.hdr_gets == 2);
}

static geq_config g_hook_cfg;
static void bump_once(fake_io *f)
{
	if (f->hdr_gets == 2) {
		/* writer publishes a newer config between the reader's two header reads */
		geq_wire_io io = io_of(f);
		geq_wire_write(&io, &g_hook_cfg, 2);
	}
}
static void bump_always(fake_io *f)
{
	if (f->hdr_gets % 2 == 0) f->slots[HDR_IDX] += 1ULL << 44;
}

static void test_wire_read_retries_torn_once(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config old = sample_config(4), r;
	g_hook_cfg = sample_config(6);
	uint16_t gen = 0;
	geq_wire_write(&io, &old, 1);
	f.hook = bump_once;
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_OK);
	CHECK(gen == 2);
	CHECK(r.eq.count == 6);
	CHECK(f.hdr_gets == 4);
}

static void test_wire_read_gives_up_after_retries(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(4), r;
	geq_wire_write(&io, &c, 1);
	f.hook = bump_always;
	memset(&r, 0x5a, sizeof r);
	geq_config before = r;
	uint16_t gen = 4242;
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_TORN);
	CHECK(memcmp(&r, &before, sizeof r) == 0);
	CHECK(gen == 4242);
	CHECK(f.hdr_gets == 2 * GEQ_WIRE_MAX_RETRIES);
}

static void test_wire_read_empty(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config r;
	memset(&r, 0x5a, sizeof r);
	geq_config before = r;
	uint16_t gen = 77;
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_EMPTY);
	CHECK(memcmp(&r, &before, sizeof r) == 0);
	CHECK(gen == 77);
}

static void test_wire_ignores_slots_beyond_count(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config big = sample_config(24), small = sample_config(5), r;
	for (int i = 0; i < 5; i++)
		small.eq.filters[i].gain_db = 3.0 + i;
	uint16_t gen;
	geq_wire_write(&io, &big, 1);
	geq_wire_write(&io, &small, 2);
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_OK);
	CHECK(r.eq.count == 5);
	for (int i = 0; i < 5; i++)
		CHECK_NEAR(r.eq.filters[i].gain_db, 3.0 + i, 0.05);
}

static void test_wire_read_drops_invalid_filters(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(4), r;
	uint16_t gen;
	geq_wire_write(&io, &c, 1);
	f.slots[1] = 0; /* hole inside count */
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_OK);
	CHECK(r.eq.count == 3);
	CHECK_NEAR(r.eq.filters[1].gain_db, c.eq.filters[2].gain_db, 0.05);
	CHECK_NEAR(r.eq.filters[2].gain_db, c.eq.filters[3].gain_db, 0.05);
}

static void test_wire_io_error(void)
{
	fake_io f;
	memset(&f, 0, sizeof f);
	geq_wire_io io = io_of(&f);
	geq_config c = sample_config(4), r;
	geq_wire_write(&io, &c, 1);
	memset(&r, 0x5a, sizeof r);
	geq_config before = r;
	uint16_t gen = 55;

	f.fail_get = HDR_IDX + 1;
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_IO_ERROR);
	f.fail_get = 2 + 1; /* a filter slot */
	CHECK(geq_wire_read(&io, &r, &gen) == GEQ_WIRE_IO_ERROR);
	CHECK(memcmp(&r, &before, sizeof r) == 0);
	CHECK(gen == 55);
}

static void test_wire_filter_names(void)
{
	char n[32];
	CHECK(geq_wire_filter_name(0, n) && strcmp(n, "com.timbreeq.v2.f00") == 0);
	CHECK(geq_wire_filter_name(23, n) && strcmp(n, "com.timbreeq.v2.f23") == 0);
	CHECK(!geq_wire_filter_name(24, n));
	CHECK(!geq_wire_filter_name(-1, n));
}

static void test_wire_config_default(void)
{
	geq_config c;
	geq_config_default(&c);
	CHECK(c.enabled == 1 && c.eq.count == 0 && c.eq.preamp_db == 0.0);
	CHECK(c.target == GEQ_TARGET_AUTO);
	CHECK(c.process_audiomxd == 1 && c.process_mediaserverd == 1 && c.verbose == 0);
}

void run_wire_tests(void)
{
	RUN(test_wire_filter_roundtrip_precision);
	RUN(test_wire_pack_clamps_and_nan);
	RUN(test_wire_pack_huge_values_without_ub);
	RUN(test_wire_filter_invalid_words);
	RUN(test_wire_header_roundtrip);
	RUN(test_wire_header_clamps);
	RUN(test_wire_header_rejects_other_version);
	RUN(test_wire_write_order);
	RUN(test_wire_write_io_error_stops);
	RUN(test_wire_read_writing_header_is_torn);
	RUN(test_wire_read_never_returns_a_mixed_set);
	RUN(test_wire_read_writer_between_filter_reads);
	RUN(test_wire_read_roundtrip);
	RUN(test_wire_read_retries_torn_once);
	RUN(test_wire_read_gives_up_after_retries);
	RUN(test_wire_read_empty);
	RUN(test_wire_ignores_slots_beyond_count);
	RUN(test_wire_read_drops_invalid_filters);
	RUN(test_wire_io_error);
	RUN(test_wire_filter_names);
	RUN(test_wire_config_default);
}
