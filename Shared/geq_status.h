/*
 * geq_status - the daemon's answer to "Check my setup".
 *
 * The app posts GEQ_NOTIFY_STATUS_REQUEST. Each audio daemon replies by
 * setting a 64-bit state on GEQ_NOTIFY_STATUS_PREFIX + its process name and
 * posting that name; the app reads the state. One word, so the read is atomic.
 *
 * Word layout (bit 63 = most significant):
 *   63      loaded        always 1 in a reply; a zero word means "no reply"
 *   34      listening     the settings-changed listener is registered
 *   33      tokens_ok     the 25 wire names are registered (settings readable)
 *   32      active        daemon is selected and has applied a config
 *   31      nesting_seen  a render ran inside another processing render
 *   28..30  last_render   geq_age bucket (0..4)
 *   22..27  output_streams, saturating at 63
 *   16..21  mixer_streams,  saturating at 63
 *   0..15   generation    wire generation of the applied config
 * All other bits are zero.
 */
#ifndef GEQ_STATUS_H
#define GEQ_STATUS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_NOTIFY_STATUS_REQUEST "com.timbreeq.v2.status-request"
#define GEQ_NOTIFY_STATUS_PREFIX  "com.timbreeq.v2.status." /* + process name */

typedef enum {
	GEQ_AGE_NEVER = 0,
	GEQ_AGE_UNDER_1S,
	GEQ_AGE_UNDER_10S,
	GEQ_AGE_UNDER_60S,
	GEQ_AGE_OLDER
} geq_age;

typedef struct {
	int loaded;         /* always 1 in a reply; a zero word means "no reply" */
	int active;         /* this daemon is selected and has a config */
	int mixer_streams;  /* 0..63, saturating */
	int output_streams; /* 0..63, saturating */
	int nesting_seen;
	geq_age last_render;
	uint16_t generation; /* wire generation of the applied config */
	int listening;       /* GEQ_NOTIFY_V2_CHANGED handler registered */
	int tokens_ok;       /* wire names registered; 0 = settings unreadable */
} geq_status;

/* Always sets the loaded bit (the `loaded` field is ignored). Counts are
 * clamped to 0..63. */
uint64_t geq_status_pack(const geq_status *s);

/* Returns 0 (leaving *s untouched) if the loaded bit is clear. */
int geq_status_unpack(uint64_t word, geq_status *s);

/* Bucket of the time since last_ns. last_ns 0 = NEVER; now < last (clock
 * oddity) counts as recent. Boundaries: <1 s, <10 s, <60 s, else OLDER. */
geq_age geq_age_bucket(uint64_t now_ns, uint64_t last_ns);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_STATUS_H */
