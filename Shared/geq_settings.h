/*
 * geq_settings - the contract between the Settings UI and the audio daemons.
 *
 * Why a packed 64-bit word: audiomxd and mediaserverd are sandboxed and cannot
 * reliably read /var/mobile/Library/Preferences. notifyd, however, is reachable
 * from every sandbox, and notify_set_state()/notify_get_state() carry exactly
 * one uint64_t. So the whole configuration is encoded into that word.
 *
 * Layout (bit 0 = LSB):
 *   0..49   10 bands x 5 bits, value = dB + 16 (valid range -12..+12)
 *   50..54  manual preamp, 5 bits, value = dB + 16
 *   55..56  target policy (geq_target)
 *   57      process audiomxd
 *   58      process mediaserverd
 *   59      auto preamp
 *   60      verbose logging
 *   61      reserved (0)
 *   62      enabled
 *   63      valid marker: a zero word from a fresh notifyd means "no data yet"
 */
#ifndef GEQ_SETTINGS_H
#define GEQ_SETTINGS_H

#include <stdint.h>

#include "geq_dsp.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Darwin notification names. */
#define GEQ_NOTIFY_STATE   "com.timbreeq.state"         /* carries the word */
#define GEQ_NOTIFY_CHANGED "com.timbreeq.state-changed" /* "re-read the word" */
#define GEQ_PREFS_DOMAIN   "com.timbreeq.prefs"

typedef enum {
	GEQ_TARGET_AUTO = 0,   /* final output stage if seen, else mixers */
	GEQ_TARGET_MIXER = 1,  /* only mixer units */
	GEQ_TARGET_OUTPUT = 2, /* only output-type units (bus 0) */
	GEQ_TARGET_ALL = 3,    /* both (may double-process; diagnostics only) */
} geq_target;

typedef struct {
	geq_params eq;
	geq_target target;
	int process_audiomxd;
	int process_mediaserverd;
	int verbose;
} geq_settings;

/* Factory defaults: enabled, flat, auto preamp on, both daemons, auto target. */
void geq_settings_default(geq_settings *s);

uint64_t geq_settings_pack(const geq_settings *s);

/* Returns 0 (and leaves *s at defaults) if the word lacks the valid marker. */
int geq_settings_unpack(uint64_t word, geq_settings *s);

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
