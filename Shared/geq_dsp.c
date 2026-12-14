#include "geq_dsp.h"

#include <math.h>
#include <string.h>

const double geq_band_freqs[GEQ_NUM_BANDS] = {
        32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
};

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
