#include "geq_wire.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

#define VALID_BIT (1ULL << 63)

#define FREQ_CODE_MAX   4095
#define GAIN_CODE_MAX   480
#define Q_CODE_MAX      1023
#define PREAMP_CODE_MAX 510

static uint64_t bits(uint64_t v, int shift, int width)
{
	return (v >> shift) & ((1ULL << width) - 1);
}

static int round_code(double x)
{
	return (int)floor(x + 0.5);
}

static int clamp_int(int v, int lo, int hi)
{
	return v < lo ? lo : (v > hi ? hi : v);
}

static int freq_to_code(double f)
{
	if (isnan(f)) f = 1000.0;
	if (f < GEQ_FREQ_MIN_HZ) f = GEQ_FREQ_MIN_HZ;
	if (f > GEQ_FREQ_MAX_HZ) f = GEQ_FREQ_MAX_HZ;
	return clamp_int(round_code(FREQ_CODE_MAX * log(f / GEQ_FREQ_MIN_HZ) /
	                            log(GEQ_FREQ_MAX_HZ / GEQ_FREQ_MIN_HZ)),
	                 0, FREQ_CODE_MAX);
}

/* Clamp in double BEFORE converting to int: casting an out-of-range double
 * (1e30, +-inf) to int is undefined behaviour. fmin/fmax return the non-NaN
 * operand, so NaN must be mapped to the neutral value first. */
static double clamp_double(double v, double lo, double hi)
{
	return fmin(fmax(v, lo), hi);
}

static int gain_to_code(double g)
{
	if (isnan(g)) g = 0.0;
	g = clamp_double(g, -GEQ_GAIN_LIMIT_DB, GEQ_GAIN_LIMIT_DB);
	return clamp_int(round_code(g * 10.0 + 240.0), 0, GAIN_CODE_MAX);
}

static int q_to_code(double q)
{
	if (isnan(q)) q = GEQ_NEUTRAL_Q;
	if (q < GEQ_Q_MIN) q = GEQ_Q_MIN;
	if (q > GEQ_Q_MAX) q = GEQ_Q_MAX;
	return clamp_int(round_code(Q_CODE_MAX * log(q / GEQ_Q_MIN) / log(GEQ_Q_MAX / GEQ_Q_MIN)),
	                 0, Q_CODE_MAX);
}

static int preamp_to_code(double p)
{
	if (isnan(p)) p = 0.0;
	p = clamp_double(p, -GEQ_PREAMP_LIMIT_DB, GEQ_PREAMP_LIMIT_DB);
	return clamp_int(round_code(p * 10.0 + 255.0), 0, PREAMP_CODE_MAX);
}

int geq_wire_filter_name(int slot, char out[32])
{
	if (slot < 0 || slot >= GEQ_MAX_FILTERS) return 0;
	snprintf(out, 32, "com.timbreeq.v2.f%02d", slot);
	return 1;
}

void geq_config_default(geq_config *c)
{
	memset(c, 0, sizeof *c);
	c->enabled = 1;
	c->target = GEQ_TARGET_AUTO;
	c->process_audiomxd = 1;
	c->process_mediaserverd = 1;
	c->verbose = 0;
}

uint64_t geq_wire_pack_filter(const geq_filter *f)
{
	int type = (int)f->type;
	if (type < 0 || type >= GEQ_FILTER_TYPE_COUNT) return 0;
	return VALID_BIT | ((uint64_t)type << 60) | ((uint64_t)freq_to_code(f->freq_hz) << 48) |
	       ((uint64_t)gain_to_code(f->gain_db) << 39) | ((uint64_t)q_to_code(f->q) << 29);
}

int geq_wire_unpack_filter(uint64_t word, geq_filter *f)
{
	if (!(word & VALID_BIT)) return 0;
	int type = (int)bits(word, 60, 3);
	if (type >= GEQ_FILTER_TYPE_COUNT) return 0;
	int fc = (int)bits(word, 48, 12);
	int gc = (int)bits(word, 39, 9);
	int qc = (int)bits(word, 29, 10);
	if (gc > GAIN_CODE_MAX) gc = GAIN_CODE_MAX;
	f->type = (geq_filter_type)type;
	f->freq_hz = GEQ_FREQ_MIN_HZ *
	             pow(GEQ_FREQ_MAX_HZ / GEQ_FREQ_MIN_HZ, (double)fc / FREQ_CODE_MAX);
	f->gain_db = (gc - 240) / 10.0;
	f->q = GEQ_Q_MIN * pow(GEQ_Q_MAX / GEQ_Q_MIN, (double)qc / Q_CODE_MAX);
	return 1;
}

uint64_t geq_wire_pack_header(const geq_config *c, uint16_t generation)
{
	int count = clamp_int(c->eq.count, 0, GEQ_MAX_FILTERS);
	int target = clamp_int((int)c->target, 0, 3);
	return VALID_BIT | ((uint64_t)GEQ_WIRE_VERSION << 60) | ((uint64_t)generation << 44) |
	       ((uint64_t)count << 39) | ((uint64_t)preamp_to_code(c->eq.preamp_db) << 30) |
	       ((uint64_t)(c->enabled != 0) << 29) | ((uint64_t)(c->verbose != 0) << 28) |
	       ((uint64_t)(c->process_audiomxd != 0) << 27) |
	       ((uint64_t)(c->process_mediaserverd != 0) << 26) | ((uint64_t)target << 24);
}

int geq_wire_unpack_header(uint64_t word, geq_config *c, uint16_t *generation)
{
	if (!(word & VALID_BIT)) return 0;
	if (bits(word, 60, 3) != GEQ_WIRE_VERSION) return 0;
	int count = (int)bits(word, 39, 5);
	int pc = (int)bits(word, 30, 9);
	if (count > GEQ_MAX_FILTERS) count = GEQ_MAX_FILTERS;
	if (pc > PREAMP_CODE_MAX) pc = PREAMP_CODE_MAX;
	*generation = (uint16_t)bits(word, 44, 16);
	c->eq.count = count;
	c->eq.preamp_db = (pc - 255) / 10.0;
	c->enabled = (int)bits(word, 29, 1);
	c->verbose = (int)bits(word, 28, 1);
	c->process_audiomxd = (int)bits(word, 27, 1);
	c->process_mediaserverd = (int)bits(word, 26, 1);
	c->target = (geq_target)bits(word, 24, 2);
	return 1;
}

geq_wire_status geq_wire_read(const geq_wire_io *io, geq_config *out, uint16_t *generation)
{
	for (int attempt = 0; attempt < GEQ_WIRE_MAX_RETRIES; attempt++) {
		uint64_t hdr1, hdr2;
		geq_config cfg;
		uint16_t gen;

		if (!io->get(io->ctx, GEQ_WIRE_SLOT_HDR, &hdr1)) return GEQ_WIRE_IO_ERROR;
		memset(&cfg, 0, sizeof cfg);
		if (!geq_wire_unpack_header(hdr1, &cfg, &gen)) return GEQ_WIRE_EMPTY;
		/* A writer is between its first and last header write: the filter
		 * words may be a mix of two configs. */
		if (hdr1 & GEQ_WIRE_HDR_WRITING) continue;

		int declared = cfg.eq.count, kept = 0;
		for (int i = 0; i < declared; i++) {
			uint64_t w;
			if (!io->get(io->ctx, i, &w)) return GEQ_WIRE_IO_ERROR;
			if (geq_wire_unpack_filter(w, &cfg.eq.filters[kept])) kept++;
		}
		cfg.eq.count = kept;

		if (!io->get(io->ctx, GEQ_WIRE_SLOT_HDR, &hdr2)) return GEQ_WIRE_IO_ERROR;
		if (hdr2 != hdr1) continue;

		*out = cfg;
		*generation = gen;
		return GEQ_WIRE_OK;
	}
	return GEQ_WIRE_TORN;
}

geq_wire_status geq_wire_write(const geq_wire_io *io, const geq_config *c, uint16_t generation)
{
	const uint64_t header = geq_wire_pack_header(c, generation);

	/* 1. Announce the write: any reader that sees this header, or that read
	 *    the previous clean header and re-reads after this point, retries. */
	if (!io->set(io->ctx, GEQ_WIRE_SLOT_HDR, header | GEQ_WIRE_HDR_WRITING))
		return GEQ_WIRE_IO_ERROR;

	/* 2. Filters. A failure leaves the header WRITING, so readers keep the
	 *    config they have until the next successful publish. */
	int count = clamp_int(c->eq.count, 0, GEQ_MAX_FILTERS);
	for (int i = 0; i < count; i++)
		if (!io->set(io->ctx, i, geq_wire_pack_filter(&c->eq.filters[i])))
			return GEQ_WIRE_IO_ERROR;

	/* 3. Publish: same generation, WRITING clear. */
	if (!io->set(io->ctx, GEQ_WIRE_SLOT_HDR, header)) return GEQ_WIRE_IO_ERROR;
	return GEQ_WIRE_OK;
}
