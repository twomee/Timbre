#include "geq_settings.h"

#include <string.h>

#define GEQ_BITS_PER_GAIN 5
#define GEQ_GAIN_BIAS     16
#define GEQ_GAIN_MASK     0x1FULL

#define GEQ_SHIFT_PREAMP     50
#define GEQ_SHIFT_TARGET     55
#define GEQ_BIT_AUDIOMXD     (1ULL << 57)
#define GEQ_BIT_MEDIASERVERD (1ULL << 58)
#define GEQ_BIT_AUTO_PREAMP  (1ULL << 59)
#define GEQ_BIT_VERBOSE      (1ULL << 60)
#define GEQ_BIT_ENABLED      (1ULL << 62)
#define GEQ_BIT_VALID        (1ULL << 63)

const geq_preset geq_presets[] = {
        /*                 32  64 125 250 500  1k  2k  4k  8k 16k */
        {"Flat", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}},
        {"Bass Boost", {6, 5, 4, 2, 0, 0, 0, 0, 0, 0}},
        {"Bass Reducer", {-6, -5, -4, -2, 0, 0, 0, 0, 0, 0}},
        {"Treble Boost", {0, 0, 0, 0, 0, 0, 2, 4, 5, 6}},
        {"Treble Reducer", {0, 0, 0, 0, 0, 0, -2, -4, -5, -6}},
        {"Vocal", {-2, -2, -1, 0, 2, 3, 3, 2, 0, -1}},
        {"Loudness", {6, 4, 0, 0, -2, 0, -1, -2, 4, 2}},
        {"V-Shape", {5, 4, 2, 0, -2, -2, 0, 2, 4, 5}},
        {"Acoustic", {4, 4, 3, 1, 2, 2, 3, 3, 3, 2}},
        {"Electronic", {4, 4, 1, 0, -2, 2, 1, 1, 4, 5}},
        {"Hip-Hop", {5, 4, 1, 3, -1, -1, 1, -1, 2, 3}},
        {"Rock", {5, 4, 3, 1, -1, -1, 1, 2, 3, 4}},
        {"Spoken Word", {-4, -3, 0, 1, 3, 4, 4, 3, 1, -3}},
};

const int geq_preset_count = (int)(sizeof(geq_presets) / sizeof(geq_presets[0]));

static uint64_t encode_gain(int db)
{
	if (db < GEQ_GAIN_MIN_DB) db = GEQ_GAIN_MIN_DB;
	if (db > GEQ_GAIN_MAX_DB) db = GEQ_GAIN_MAX_DB;
	return (uint64_t)(db + GEQ_GAIN_BIAS) & GEQ_GAIN_MASK;
}

static int decode_gain(uint64_t raw)
{
	int db = (int)(raw & GEQ_GAIN_MASK) - GEQ_GAIN_BIAS;
	if (db < GEQ_GAIN_MIN_DB) db = GEQ_GAIN_MIN_DB;
	if (db > GEQ_GAIN_MAX_DB) db = GEQ_GAIN_MAX_DB;
	return db;
}

void geq_settings_default(geq_settings *s)
{
	memset(s, 0, sizeof(*s));
	s->eq.enabled = 1;
	s->eq.auto_preamp = 1;
	s->target = GEQ_TARGET_AUTO;
	s->process_audiomxd = 1;
	s->process_mediaserverd = 1;
}

uint64_t geq_settings_pack(const geq_settings *s)
{
	uint64_t w = GEQ_BIT_VALID;

	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		w |= encode_gain(s->eq.gains_db[b]) << (b * GEQ_BITS_PER_GAIN);

	w |= encode_gain(s->eq.preamp_db) << GEQ_SHIFT_PREAMP;
	w |= ((uint64_t)s->target & 0x3ULL) << GEQ_SHIFT_TARGET;

	if (s->process_audiomxd) w |= GEQ_BIT_AUDIOMXD;
	if (s->process_mediaserverd) w |= GEQ_BIT_MEDIASERVERD;
	if (s->eq.auto_preamp) w |= GEQ_BIT_AUTO_PREAMP;
	if (s->verbose) w |= GEQ_BIT_VERBOSE;
	if (s->eq.enabled) w |= GEQ_BIT_ENABLED;

	return w;
}

int geq_settings_unpack(uint64_t w, geq_settings *s)
{
	geq_settings_default(s);
	if (!(w & GEQ_BIT_VALID)) return 0;

	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		s->eq.gains_db[b] = decode_gain(w >> (b * GEQ_BITS_PER_GAIN));

	s->eq.preamp_db = decode_gain(w >> GEQ_SHIFT_PREAMP);
	s->target = (geq_target)((w >> GEQ_SHIFT_TARGET) & 0x3ULL);
	s->process_audiomxd = (w & GEQ_BIT_AUDIOMXD) != 0;
	s->process_mediaserverd = (w & GEQ_BIT_MEDIASERVERD) != 0;
	s->eq.auto_preamp = (w & GEQ_BIT_AUTO_PREAMP) != 0;
	s->verbose = (w & GEQ_BIT_VERBOSE) != 0;
	s->eq.enabled = (w & GEQ_BIT_ENABLED) != 0;
	return 1;
}
