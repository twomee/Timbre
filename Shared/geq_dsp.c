#include "geq_dsp.h"

#include <math.h>
#include <string.h>

const double geq_band_freqs[GEQ_NUM_BANDS] = {
        32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
};

/* Grid used to find the peak of the combined response for auto preamp. */
#define GEQ_PEAK_SCAN_POINTS 192

static inline double db_to_linear(double db)
{
	return pow(10.0, db / 20.0);
}

void geq_design_peaking(geq_biquad_coefs *c, double fs, double f0, double q, double gain_db)
{
	const double a = pow(10.0, gain_db / 40.0);
	const double w0 = 2.0 * M_PI * f0 / fs;
	const double alpha = sin(w0) / (2.0 * q);
	const double cw = cos(w0);

	const double a0 = 1.0 + alpha / a;
	c->b0 = (1.0 + alpha * a) / a0;
	c->b1 = (-2.0 * cw) / a0;
	c->b2 = (1.0 - alpha * a) / a0;
	c->a1 = (-2.0 * cw) / a0;
	c->a2 = (1.0 - alpha / a) / a0;
}

static void set_normalized(geq_biquad_coefs *c, double b0, double b1, double b2, double a0,
                           double a1, double a2)
{
	c->b0 = b0 / a0;
	c->b1 = b1 / a0;
	c->b2 = b2 / a0;
	c->a1 = a1 / a0;
	c->a2 = a2 / a0;
}

void geq_design_filter(geq_biquad_coefs *c, double fs, const geq_filter *f)
{
	if (f->type == GEQ_FILTER_PEAK) {
		geq_design_peaking(c, fs, f->freq_hz, f->q, f->gain_db);
		return;
	}

	const double a = pow(10.0, f->gain_db / 40.0);
	const double w0 = 2.0 * M_PI * f->freq_hz / fs;
	const double alpha = sin(w0) / (2.0 * f->q);
	const double cw = cos(w0);
	const double t = 2.0 * sqrt(a) * alpha;

	switch (f->type) {
	case GEQ_FILTER_LOW_SHELF:
		set_normalized(c, a * ((a + 1.0) - (a - 1.0) * cw + t),
		               2.0 * a * ((a - 1.0) - (a + 1.0) * cw),
		               a * ((a + 1.0) - (a - 1.0) * cw - t), (a + 1.0) + (a - 1.0) * cw + t,
		               -2.0 * ((a - 1.0) + (a + 1.0) * cw), (a + 1.0) + (a - 1.0) * cw - t);
		break;
	case GEQ_FILTER_HIGH_SHELF:
		set_normalized(c, a * ((a + 1.0) + (a - 1.0) * cw + t),
		               -2.0 * a * ((a - 1.0) + (a + 1.0) * cw),
		               a * ((a + 1.0) + (a - 1.0) * cw - t), (a + 1.0) - (a - 1.0) * cw + t,
		               2.0 * ((a - 1.0) - (a + 1.0) * cw), (a + 1.0) - (a - 1.0) * cw - t);
		break;
	case GEQ_FILTER_LOW_PASS:
		set_normalized(c, (1.0 - cw) / 2.0, 1.0 - cw, (1.0 - cw) / 2.0, 1.0 + alpha,
		               -2.0 * cw, 1.0 - alpha);
		break;
	case GEQ_FILTER_HIGH_PASS:
		set_normalized(c, (1.0 + cw) / 2.0, -(1.0 + cw), (1.0 + cw) / 2.0, 1.0 + alpha,
		               -2.0 * cw, 1.0 - alpha);
		break;
	case GEQ_FILTER_PEAK:
	default:
		geq_design_peaking(c, fs, f->freq_hz, f->q, f->gain_db);
		break;
	}
}

double geq_filter_set_response_db(const geq_filter_set *set, double fs, double f)
{
	double db = set->preamp_db;
	const int n = set->count < GEQ_MAX_FILTERS ? set->count : GEQ_MAX_FILTERS;
	for (int i = 0; i < n; i++) {
		if (set->filters[i].freq_hz >= fs * GEQ_NYQUIST_GUARD) continue;
		geq_biquad_coefs c;
		geq_design_filter(&c, fs, &set->filters[i]);
		db += 20.0 * log10(geq_biquad_magnitude(&c, fs, f));
	}
	return db;
}

double geq_biquad_magnitude(const geq_biquad_coefs *c, double fs, double f)
{
	const double w = 2.0 * M_PI * f / fs;
	const double c1 = cos(w), s1 = sin(w);
	const double c2 = cos(2.0 * w), s2 = sin(2.0 * w);

	/* H(z) evaluated at z = e^{jw}: numerator and denominator as complex. */
	const double nr = c->b0 + c->b1 * c1 + c->b2 * c2;
	const double ni = -(c->b1 * s1 + c->b2 * s2);
	const double dr = 1.0 + c->a1 * c1 + c->a2 * c2;
	const double di = -(c->a1 * s1 + c->a2 * s2);

	return sqrt((nr * nr + ni * ni) / (dr * dr + di * di));
}

double geq_eq_magnitude(const geq_eq *eq, double f)
{
	double m = eq->output_gain;
	for (int b = 0; b < GEQ_NUM_BANDS; b++) {
		if (eq->band_active[b])
			m *= geq_biquad_magnitude(&eq->coefs[b], eq->sample_rate, f);
	}
	return m;
}

void geq_eq_reset(geq_eq *eq)
{
	memset(eq->state, 0, sizeof(eq->state));
}

static double clamp_gain(int db)
{
	if (db < GEQ_GAIN_MIN_DB) return GEQ_GAIN_MIN_DB;
	if (db > GEQ_GAIN_MAX_DB) return GEQ_GAIN_MAX_DB;
	return db;
}

/* Highest point of the band response (without output gain), in dB. */
static double peak_band_response_db(geq_eq *eq)
{
	const double saved = eq->output_gain;
	eq->output_gain = 1.0;

	const double f_lo = 20.0;
	const double f_hi = fmin(20000.0, eq->sample_rate * 0.5 * 0.98);
	const double ratio = f_hi / f_lo;

	double peak = 1.0;
	for (int i = 0; i < GEQ_PEAK_SCAN_POINTS; i++) {
		const double f = f_lo * pow(ratio, (double)i / (GEQ_PEAK_SCAN_POINTS - 1));
		const double m = geq_eq_magnitude(eq, f);
		if (m > peak) peak = m;
	}

	eq->output_gain = saved;
	return 20.0 * log10(peak);
}

void geq_eq_configure(geq_eq *eq, const geq_params *params, double sample_rate)
{
	if (!(sample_rate > 0.0)) sample_rate = 48000.0;
	eq->sample_rate = sample_rate;

	int any_band = 0;
	for (int b = 0; b < GEQ_NUM_BANDS; b++) {
		const double gain = clamp_gain(params->gains_db[b]);
		const double f0 = geq_band_freqs[b];
		const int usable = gain != 0.0 && f0 < sample_rate * GEQ_NYQUIST_GUARD;

		if (usable && !eq->band_active[b]) {
			/* Band is waking up: its old history is stale. */
			for (int ch = 0; ch < GEQ_MAX_CHANNELS; ch++)
				eq->state[ch][b] = (geq_biquad_state){0.0, 0.0};
		}

		eq->band_active[b] = (uint8_t)usable;
		if (usable) {
			geq_design_peaking(&eq->coefs[b], sample_rate, f0, GEQ_BAND_Q, gain);
			any_band = 1;
		}
	}

	double preamp_db = clamp_gain(params->preamp_db);
	if (params->auto_preamp && any_band) {
		const double peak_db = peak_band_response_db(eq);
		if (peak_db > 0.0) preamp_db -= peak_db;
	}
	eq->output_gain = db_to_linear(preamp_db);

	eq->active = params->enabled && (any_band || preamp_db != 0.0);
}

/*
 * The per-sample kernel. `T` is converted to double, filtered through every
 * active band, scaled, and converted back. Kept as a macro so the three sample
 * formats share one implementation without a function pointer per sample.
 */
#define GEQ_PROCESS_BODY(LOAD, STORE)                                                              \
	do {                                                                                       \
		if (!eq->active || channel >= GEQ_MAX_CHANNELS || stride == 0) return;             \
		geq_biquad_state *st = eq->state[channel];                                         \
		const double g = eq->output_gain;                                                  \
		for (uint32_t i = 0; i < frames; i++) {                                            \
			double x = LOAD(data[(size_t)i * stride]);                                 \
			for (int b = 0; b < GEQ_NUM_BANDS; b++) {                                  \
				if (!eq->band_active[b]) continue;                                 \
				const geq_biquad_coefs *c = &eq->coefs[b];                         \
				const double y = c->b0 * x + st[b].z1;                             \
				st[b].z1 = c->b1 * x - c->a1 * y + st[b].z2;                       \
				st[b].z2 = c->b2 * x - c->a2 * y;                                  \
				x = y;                                                             \
			}                                                                          \
			STORE(data[(size_t)i * stride], x *g);                                     \
		}                                                                                  \
	} while (0)

#define LOAD_F32(v)       ((double)(v))
#define STORE_F32(dst, v) ((dst) = (float)(v))

#define LOAD_S16(v)       ((double)(v) * (1.0 / 32768.0))
#define STORE_S16(dst, v) ((dst) = sat_s16(v))

#define LOAD_S32(v)       ((double)(v) * (1.0 / 2147483648.0))
#define STORE_S32(dst, v) ((dst) = sat_s32(v))

static inline int16_t sat_s16(double v)
{
	const double s = v * 32768.0;
	if (s >= 32767.0) return INT16_MAX;
	if (s <= -32768.0) return INT16_MIN;
	return (int16_t)lrint(s);
}

static inline int32_t sat_s32(double v)
{
	const double s = v * 2147483648.0;
	if (s >= 2147483647.0) return INT32_MAX;
	if (s <= -2147483648.0) return INT32_MIN;
	return (int32_t)llrint(s);
}

void geq_eq_process_f32(geq_eq *eq, float *data, uint32_t frames, uint32_t stride, uint32_t channel)
{
	GEQ_PROCESS_BODY(LOAD_F32, STORE_F32);
}

void geq_eq_process_s16(geq_eq *eq, int16_t *data, uint32_t frames, uint32_t stride,
                        uint32_t channel)
{
	GEQ_PROCESS_BODY(LOAD_S16, STORE_S16);
}

void geq_eq_process_s32(geq_eq *eq, int32_t *data, uint32_t frames, uint32_t stride,
                        uint32_t channel)
{
	GEQ_PROCESS_BODY(LOAD_S32, STORE_S32);
}
