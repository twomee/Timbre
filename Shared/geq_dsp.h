/*
 * geq_dsp - filter types and biquad designs (pure C, no OS dependencies).
 *
 * Design rules (enforced by review, see docs/ARCHITECTURE.md):
 *   - No allocation, no locks, no syscalls in any function called from the
 *     render thread. The realtime filter state lives in geq_chain.
 *   - Coefficients and state are in double precision. A 32 Hz biquad at 48 kHz
 *     has poles very close to the unit circle; float coefficients there cause
 *     audible noise and a wrong response.
 */
#ifndef GEQ_DSP_H
#define GEQ_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_NUM_BANDS    10
#define GEQ_MAX_CHANNELS 8

/* Center frequencies of the ISO octave bands we expose. */
extern const double geq_band_freqs[GEQ_NUM_BANDS];

typedef struct {
	double b0, b1, b2, a1, a2; /* normalised: a0 == 1 */
} geq_biquad_coefs;

typedef struct {
	double z1, z2; /* transposed direct form II state */
} geq_biquad_state;

/* Q of every band: one-octave bandwidth, the usual graphic-EQ choice. */
#define GEQ_BAND_Q 1.41

/* Bands closer than this to Nyquist are skipped: the bilinear transform
 * squashes them into a useless (and potentially unstable) shape. */
#define GEQ_NYQUIST_GUARD 0.45

#define GEQ_MAX_FILTERS 24

/* Value ranges of a filter, the single source for the wire format, the chain
 * and the settings store (docs/STORE.md). Out-of-range values are clamped. */
#define GEQ_FREQ_MIN_HZ     20.0
#define GEQ_FREQ_MAX_HZ     20000.0
#define GEQ_GAIN_LIMIT_DB   24.0 /* filter gain: -24..+24 */
#define GEQ_Q_MIN           0.1
#define GEQ_Q_MAX           10.0
#define GEQ_PREAMP_LIMIT_DB 25.5   /* preamp: -25.5..+25.5 */
#define GEQ_NEUTRAL_Q       0.7071 /* Q used when a field is missing or NaN */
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

#ifdef __cplusplus
}
#endif

#endif /* GEQ_DSP_H */
