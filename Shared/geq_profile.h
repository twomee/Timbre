/*
 * geq_profile - resolves global settings plus one device's correction and
 * sound layers into the geq_config the publisher sends. Pure C, host-testable.
 * Not realtime code.
 */
#ifndef GEQ_PROFILE_H
#define GEQ_PROFILE_H

#include "geq_dsp.h"
#include "geq_settings.h"
#include "geq_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
	/* global */
	int enabled; /* master switch */
	int auto_preamp;
	double manual_preamp_db; /* -24..+6, used when !auto_preamp */
	geq_target target;
	int process_audiomxd, process_mediaserverd, verbose;
	/* device profile (already resolved by the caller, defaults applied) */
	int profile_enabled;
	const geq_filter_set
	        *correction;         /* NULL = none; its preamp_db is the correction's preamp */
	const geq_filter_set *sound; /* NULL = none; its preamp_db is ignored */
} geq_profile_input;

typedef enum { GEQ_PROFILE_OK = 0, GEQ_PROFILE_SOUND_DROPPED = 1 } geq_profile_status;

/* Builds the config to publish. *out is fully initialised. enabled =
 * enabled && profile_enabled (0/1). Filters are the correction's then the
 * sound's (see geq_merge_layers). If they exceed the 24-filter budget the
 * sound layer is dropped (correction kept) and SOUND_DROPPED returned; the
 * preamp is then computed for what is actually sent. Preamp: auto =
 * -max(0, peak) (the correction's preamp is not added); manual = correction
 * preamp + clamp(manual, -24, +6). The result is in out->eq.preamp_db.
 * A NULL `out` is a programmer error: nothing is touched and OK is returned.
 * A NULL `in` leaves *out as geq_config_default with enabled = 0. */
geq_profile_status geq_profile_resolve(const geq_profile_input *in, geq_config *out);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_PROFILE_H */
