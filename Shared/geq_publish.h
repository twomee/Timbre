/*
 * geq_publish - publisher-side math (pure C, host-testable): merges the user's
 * layers (an AutoEq correction + a "sound" preset) into the single filter list
 * and preamp sent to the audio daemons, and serialises concurrent publishers.
 *
 * Not realtime code: publishers run in the Settings pane / SpringBoard / app.
 */
#ifndef GEQ_PUBLISH_H
#define GEQ_PUBLISH_H

#include <stdint.h>

#include "geq_dsp.h"
#include "geq_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum { GEQ_MERGE_OK = 0, GEQ_MERGE_OVER_BUDGET = 1 } geq_merge_status;

/* correction's filters, then sound's; peaks/shelves with |gain| < 0.05 dropped
 * (pass filters are always kept); out->preamp_db = 0. Either input may be NULL.
 * On OVER_BUDGET, out holds the correction alone (the correction is never cut). */
geq_merge_status geq_merge_layers(const geq_filter_set *correction, const geq_filter_set *sound,
                                  geq_filter_set *out);

/* Max of the response (filters only, preamp ignored) on 192 log points
 * 20 Hz-20 kHz at 48 kHz. Tolerates unvalidated input: fields are clamped to
 * the wire ranges and unknown filter types are skipped, so it never yields NaN. */
double geq_peak_gain_db(const geq_filter_set *set);

/* The daemons never let the merged peak plus preamp exceed this, whatever a
 * publisher (or a forged message on the open channel) sent. */
#define GEQ_MAX_PEAK_GAIN_DB 12.0
/* Enforces limiter_peak + c->eq.preamp_db + 0.5 dB <= max_peak_db, where
 * limiter_peak is the worst filters-only response of the chain the daemon
 * would build (geq_chain_configure: same Nyquist guard and minimum-gain drops)
 * at every standard rate 8, 11.025, 16, 22.05, 24, 32, 44.1, 48, 88.2, 96,
 * 176.4 and 192 kHz, sampled on a log grid 10 Hz..0.499*fs (endpoints exact),
 * with every sampled local maximum refined by golden-section search and each
 * filter's f0 and f0*(1 +- 0.5/Q) probed (clamped into that band). This is a
 * numerical bound, verified by dense scans in the tests, not an analytic
 * guarantee; the 0.5 dB margin absorbs residual sampling error. Never raises
 * anything:
 *  1. lowers preamp_db (down to the wire floor -25.5);
 *  2. if that is not enough, sets the preamp to -25.5 and scales every
 *     positive peak/shelf gain by one common factor (bisection, <= 20 steps);
 *  3. if still over (e.g. resonant pass filters), or the preamp is not finite,
 *     sets c->enabled = 0.
 * Returns 1 if anything changed. Not realtime (thousands of biquad magnitude
 * evaluations per probe): call on the settings queue, never on a render thread. */
int geq_config_limit_gain(geq_config *c, double max_peak_db);

/* auto: -max(0, peak(merged)). This already covers the correction's own boosts,
 * so the correction's preamp is NOT added again.
 * manual: correction_preamp_db + clamp(manual_db, -24, +6).
 * Result clamped to -25.5..+25.5. */
double geq_compute_preamp_db(const geq_filter_set *merged, int auto_preamp, double manual_db,
                             double correction_preamp_db);

/* 10 ISO peaks at GEQ_BAND_Q with the given gains (zeros kept; merge drops them). */
void geq_filters_from_bands(const int gains_db[GEQ_NUM_BANDS], geq_filter_set *out);

/* One publish on the wire: reads the header, takes its generation (0 if the
 * header is missing or invalid; a WRITING header still counts), writes `cfg`
 * with generation + 1 (wrapping 65535 -> 0) through geq_wire_write, and on OK
 * stores that generation in *written_generation (may be NULL). IO_ERROR
 * without writing anything if the header cannot be read. Caller holds the
 * publish lock and posts GEQ_NOTIFY_V2_CHANGED after OK. */
geq_wire_status geq_publish_write(const geq_wire_io *io, const geq_config *cfg,
                                  uint16_t *written_generation);

/* Cross-process publish lock (flock on `path`, O_CREAT, mode 0644). Returns an
 * fd >= 0 when held, -1 if it could not be taken within GEQ_PUBLISH_LOCK_TRIES
 * tries 10 ms apart (~2 s). Callers must then FAIL the publish: writing without
 * the lock could interleave with another publisher and corrupt the seqlock.
 * Blocks: never call it on a main thread. */
#define GEQ_PUBLISH_LOCK_TRIES 200
int geq_publish_lock(const char *path);
/* Same, giving up after `max_tries` attempts (< 1 means 1). For tests. */
int geq_publish_lock_timeout(const char *path, int max_tries);
void geq_publish_unlock(int fd);
#define GEQ_PUBLISH_LOCK_PATH "/var/mobile/Library/Caches/com.timbreeq.publish.lock"

#ifdef __cplusplus
}
#endif

#endif /* GEQ_PUBLISH_H */
