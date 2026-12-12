/*
 * geq_publish - publisher-side math (pure C, host-testable): merges the user's
 * layers (an AutoEq correction + a "sound" preset) into the single filter list
 * and preamp sent to the audio daemons, and serialises concurrent publishers.
 *
 * Not realtime code: publishers run in the Settings pane / SpringBoard / app.
 */
#ifndef GEQ_PUBLISH_H
#define GEQ_PUBLISH_H

#include "geq_dsp.h"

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

/* auto: -max(0, peak(merged)). This already covers the correction's own boosts,
 * so the correction's preamp is NOT added again.
 * manual: correction_preamp_db + clamp(manual_db, -24, +6).
 * Result clamped to -25.5..+25.5. */
double geq_compute_preamp_db(const geq_filter_set *merged, int auto_preamp, double manual_db,
                             double correction_preamp_db);

/* 10 ISO peaks at GEQ_BAND_Q with the given gains (zeros kept; merge drops them). */
void geq_filters_from_bands(const int gains_db[GEQ_NUM_BANDS], geq_filter_set *out);

/* Cross-process publish lock (flock on `path`, O_CREAT, mode 0644). Returns an
 * fd >= 0 when held, -1 if it could not be taken within ~200 ms (callers log and
 * publish anyway: a rare torn mix beats a missed route change). */
int geq_publish_lock(const char *path);
void geq_publish_unlock(int fd);
#define GEQ_PUBLISH_LOCK_PATH "/var/mobile/Library/Caches/com.timbreeq.publish.lock"

#ifdef __cplusplus
}
#endif

#endif /* GEQ_PUBLISH_H */
