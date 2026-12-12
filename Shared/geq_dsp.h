/*
 * geq_dsp - realtime-safe graphic equalizer core (pure C, no OS dependencies).
 *
 * Design rules (enforced by review, see docs/ARCHITECTURE.md):
 *   - No allocation, no locks, no syscalls in any function called from the
 *     render thread. Everything is fixed-size and lives inside geq_eq.
 *   - Coefficients and state are in double precision. A 32 Hz biquad at 48 kHz
 *     has poles very close to the unit circle; float coefficients there cause
 *     audible noise and a wrong response.
 *   - Each audio stream owns its own geq_eq so filter history never leaks from
 *     one stream into another.
 */
#ifndef GEQ_DSP_H
#define GEQ_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_NUM_BANDS    10
#define GEQ_MAX_CHANNELS 8
#define GEQ_GAIN_MIN_DB  (-12)
#define GEQ_GAIN_MAX_DB  12

/* Center frequencies of the ISO octave bands we expose. */
extern const double geq_band_freqs[GEQ_NUM_BANDS];

typedef struct {
	double b0, b1, b2, a1, a2; /* normalised: a0 == 1 */
} geq_biquad_coefs;

typedef struct {
	double z1, z2; /* transposed direct form II state */
} geq_biquad_state;

/* User-facing parameters, already decoded from the settings word. */
typedef struct {
	int enabled;
	int auto_preamp; /* lower the level so the peak boost cannot clip */
	int preamp_db;   /* manual preamp, applied on top of auto preamp */
	int gains_db[GEQ_NUM_BANDS];
} geq_params;

typedef struct {
	geq_biquad_coefs coefs[GEQ_NUM_BANDS];
	uint8_t band_active[GEQ_NUM_BANDS]; /* 0 dB bands are skipped entirely */
	geq_biquad_state state[GEQ_MAX_CHANNELS][GEQ_NUM_BANDS];
	double output_gain; /* linear, preamp included */
	double sample_rate;
	int active; /* 0 -> process() is a no-op */
} geq_eq;

/* Q of every band: one-octave bandwidth, the usual graphic-EQ choice. */
#define GEQ_BAND_Q 1.41

/* Bands closer than this to Nyquist are skipped: the bilinear transform
 * squashes them into a useless (and potentially unstable) shape. */
#define GEQ_NYQUIST_GUARD 0.45

#define GEQ_MAX_FILTERS 24
typedef enum {
	GEQ_FILTER_PEAK = 0,
	GEQ_FILTER_LOW_SHELF = 1,
	GEQ_FILTER_HIGH_SHELF = 2,
	GEQ_FILTER_LOW_PASS = 3,
	GEQ_FILTER_HIGH_PASS = 4,
} geq_filter_type;
#define GEQ_FILTER_TYPE_COUNT 5

typedef struct {
	geq_filter_type type;
	double freq_hz;
	double gain_db; /* ignored by LOW_PASS / HIGH_PASS */
	double q;
} geq_filter;

typedef struct {
	int count; /* 0..GEQ_MAX_FILTERS */
	geq_filter filters[GEQ_MAX_FILTERS];
	double preamp_db; /* applied as one linear gain */
} geq_filter_set;

/* RBJ cookbook designs (Q form for the shelves, as AutoEq uses). */
void geq_design_filter(geq_biquad_coefs *c, double fs, const geq_filter *f);

/* dB response of the whole set (filters + preamp) at f, for sample rate fs.
 * Filters at or above GEQ_NYQUIST_GUARD * fs are skipped, as in the chain. */
double geq_filter_set_response_db(const geq_filter_set *set, double fs, double f);

/* RBJ cookbook peaking design. Exposed for unit tests. */
void geq_design_peaking(geq_biquad_coefs *c, double fs, double f0, double q, double gain_db);

/* |H(e^jw)| of a single section at frequency f. */
double geq_biquad_magnitude(const geq_biquad_coefs *c, double fs, double f);

/* Combined magnitude of the whole EQ (bands + output gain) at frequency f. */
double geq_eq_magnitude(const geq_eq *eq, double f);

/* Clears filter history. Call when a stream (re)starts. */
void geq_eq_reset(geq_eq *eq);

/*
 * Recomputes coefficients for new parameters or a new sample rate. Keeps the
 * filter history so a slider move does not produce a click. Realtime safe:
 * bounded math only (about 2k trig calls when auto preamp is on).
 */
void geq_eq_configure(geq_eq *eq, const geq_params *params, double sample_rate);

/*
 * Processes one channel in place. `stride` is the distance in samples between
 * consecutive frames (1 for planar, N for N-channel interleaved).
 */
void geq_eq_process_f32(geq_eq *eq, float *data, uint32_t frames, uint32_t stride,
                        uint32_t channel);
void geq_eq_process_s16(geq_eq *eq, int16_t *data, uint32_t frames, uint32_t stride,
                        uint32_t channel);
void geq_eq_process_s32(geq_eq *eq, int32_t *data, uint32_t frames, uint32_t stride,
                        uint32_t channel);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_DSP_H */
