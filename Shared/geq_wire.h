/*
 * geq_wire - wire format v2: the settings contract between publishers (Settings
 * pane, SpringBoard, apps) and the sandboxed audio daemons, carried over notifyd.
 *
 * notify_set_state()/notify_get_state() carry one uint64_t per notify name. v2
 * uses one name for the header and one per filter slot (24 slots), so a config
 * is 25 words. Readers use a seqlock: header -> filters -> header, and retry if
 * the header (which holds a generation counter) changed in between. The writer
 * sets filters first and the header last.
 *
 * Header word (bit 0 = LSB):
 *   63      valid marker (a zero word from a fresh notifyd means "no data yet")
 *   60..62  version (3 bits, must be 2)
 *   44..59  generation (16 bits, wraps)
 *   39..43  filter count (5 bits, 0..24; larger values clamp to 24)
 *   30..38  preamp, 9 bits, code = (dB + 25.5) * 10, range 0..510 (-25.5..+25.5)
 *   29      enabled
 *   28      verbose
 *   27      process audiomxd
 *   26      process mediaserverd
 *   24..25  target policy (geq_target)
 *   0..23   spare (0)
 *
 * Filter word:
 *   63      valid marker
 *   60..62  type (geq_filter_type, 0..4; 5..7 are invalid)
 *   48..59  freq, 12 bits, code 0..4095, freq = 20 * 1000^(code/4095) Hz
 *   39..47  gain, 9 bits, gain_db = (code - 240) / 10, range 0..480 (-24..+24)
 *   29..38  q, 10 bits, q = 0.1 * 100^(code/1023)
 *   0..28   spare (0)
 *
 * Packing clamps to range and rounds to nearest code; NaN packs as the field's
 * neutral value (gain 0, freq 1000, q 0.7071, preamp 0).
 */
#ifndef GEQ_WIRE_H
#define GEQ_WIRE_H

#include <stdint.h>

#include "geq_dsp.h"
#include "geq_settings.h"

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_WIRE_VERSION      2
#define GEQ_WIRE_MAX_RETRIES  3
#define GEQ_WIRE_SLOT_HDR     (-1) /* filter slots are 0..23 */
#define GEQ_NOTIFY_V2_HDR     "com.timbreeq.v2.hdr"
#define GEQ_NOTIFY_V2_CHANGED "com.timbreeq.v2.changed"

/* "com.timbreeq.v2.f%02d"; out must hold 32 bytes. Returns 0 for slot outside 0..23. */
int geq_wire_filter_name(int slot, char out[32]);

typedef struct {
	geq_filter_set eq; /* preamp_db is the final preamp */
	int enabled;
	geq_target target;
	int process_audiomxd;
	int process_mediaserverd;
	int verbose;
} geq_config;

/* enabled, 0 filters, 0 dB, AUTO, both daemons, verbose 0 */
void geq_config_default(geq_config *c);

uint64_t geq_wire_pack_filter(const geq_filter *f); /* bit 63 = valid */
/* 0: invalid word or type >= 5 */
int geq_wire_unpack_filter(uint64_t word, geq_filter *f);
uint64_t geq_wire_pack_header(const geq_config *c, uint16_t generation);
/* Fills everything except eq.filters; returns 0 without valid bit or version != 2. */
int geq_wire_unpack_header(uint64_t word, geq_config *c, uint16_t *generation);

typedef struct {
	void *ctx;
	int (*get)(void *ctx, int slot, uint64_t *word); /* 0 on failure; slot -1 = header */
	int (*set)(void *ctx, int slot, uint64_t word);  /* 0 on failure */
} geq_wire_io;

typedef enum { GEQ_WIRE_OK = 0, GEQ_WIRE_EMPTY, GEQ_WIRE_TORN, GEQ_WIRE_IO_ERROR } geq_wire_status;

/* hdr -> filters[0..count) -> hdr; retries while the header moved (at most
 * GEQ_WIRE_MAX_RETRIES attempts). On anything but OK, *out and *generation are
 * untouched. */
geq_wire_status geq_wire_read(const geq_wire_io *io, geq_config *out, uint16_t *generation);
/* filters[0..count) first, header last. */
geq_wire_status geq_wire_write(const geq_wire_io *io, const geq_config *c, uint16_t generation);

#ifdef __cplusplus
}
#endif

#endif
