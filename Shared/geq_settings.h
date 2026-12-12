/*
 * geq_settings - names shared by the Settings UI and the daemons that are not
 * part of the wire format (geq_wire.h): the preference domain, the target
 * policy enum and the Settings pane's presets.
 */
#ifndef GEQ_SETTINGS_H
#define GEQ_SETTINGS_H

#include "geq_dsp.h"

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_PREFS_DOMAIN "com.timbreeq.prefs"

typedef enum {
	GEQ_TARGET_AUTO = 0,   /* final output stage if seen, else mixers */
	GEQ_TARGET_MIXER = 1,  /* only mixer units */
	GEQ_TARGET_OUTPUT = 2, /* only output-type units (bus 0) */
	GEQ_TARGET_ALL = 3,    /* both (may double-process; diagnostics only) */
} geq_target;

/* Presets shown in the Settings UI. */
typedef struct {
	const char *name;
	int gains_db[GEQ_NUM_BANDS];
} geq_preset;

extern const geq_preset geq_presets[];
extern const int geq_preset_count;

#ifdef __cplusplus
}
#endif

#endif /* GEQ_SETTINGS_H */
