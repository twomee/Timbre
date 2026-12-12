#include "geq_chain.h"

#include <string.h>

#define CHAIN_FREQ_MIN 20.0
#define CHAIN_FREQ_MAX 20000.0
#define CHAIN_GAIN_MAX 24.0
#define CHAIN_Q_MIN    0.1
#define CHAIN_Q_MAX    10.0
#define CHAIN_PREAMP   25.5
#define CHAIN_MIN_GAIN 0.05 /* peaks/shelves below this are not worth a section */

/* NaN maps to `fallback` so a corrupt field cannot poison the coefficients. */
static double clampd(double v, double lo, double hi, double fallback)
{
	if (v != v) return fallback;
	return v < lo ? lo : (v > hi ? hi : v);
}

void geq_chain_reset(geq_chain *c)
{
	memset(c, 0, sizeof(*c));
	c->output_gain = 1.0;
}

void geq_chain_configure(geq_chain *c, const geq_filter_set *set, double sample_rate)
{
	int n = 0;
	if (sample_rate > 0.0) {
		const int count = set->count < 0                 ? 0
		                  : set->count > GEQ_MAX_FILTERS ? GEQ_MAX_FILTERS
		                                                 : set->count;
		for (int i = 0; i < count; i++) {
			const geq_filter *in = &set->filters[i];
			if ((int)in->type < 0 || (int)in->type >= GEQ_FILTER_TYPE_COUNT) continue;

			geq_filter f;
			f.type = in->type;
			f.freq_hz = clampd(in->freq_hz, CHAIN_FREQ_MIN, CHAIN_FREQ_MAX, 1000.0);
			f.gain_db = clampd(in->gain_db, -CHAIN_GAIN_MAX, CHAIN_GAIN_MAX, 0.0);
			f.q = clampd(in->q, CHAIN_Q_MIN, CHAIN_Q_MAX, 0.7071);

			if (f.freq_hz >= sample_rate * GEQ_NYQUIST_GUARD) continue;
			const int has_gain =
			        f.type != GEQ_FILTER_LOW_PASS && f.type != GEQ_FILTER_HIGH_PASS;
			if (has_gain && fabs(f.gain_db) < CHAIN_MIN_GAIN) continue;

			geq_design_filter(&c->coefs[n], sample_rate, &f);
			n++;
		}
	}

	/* Sections that no longer exist must not resume from stale history. */
	for (uint32_t ch = 0; ch < GEQ_MAX_CHANNELS; ch++)
		for (int b = n; b < GEQ_MAX_FILTERS; b++)
			memset(&c->state[ch][b], 0, sizeof(c->state[ch][b]));
	for (int b = n; b < GEQ_MAX_FILTERS; b++)
		memset(&c->coefs[b], 0, sizeof(c->coefs[b]));

	const double preamp = clampd(set->preamp_db, -CHAIN_PREAMP, CHAIN_PREAMP, 0.0);
	c->sections = n;
	c->sample_rate = sample_rate;
	c->output_gain = pow(10.0, preamp / 20.0);
	c->active = n > 0 || c->output_gain != 1.0;
}

double geq_chain_response_db(const geq_chain *c, double f)
{
	double db = 20.0 * log10(c->output_gain);
	for (int b = 0; b < c->sections; b++)
		db += 20.0 * log10(geq_biquad_magnitude(&c->coefs[b], c->sample_rate, f));
	return db;
}

int geq_chain_state_finite(const geq_chain *c, uint32_t ch)
{
	if (!c->active || ch >= GEQ_MAX_CHANNELS) return 1;
	for (int b = 0; b < c->sections; b++)
		if (!isfinite(c->state[ch][b].z1) || !isfinite(c->state[ch][b].z2)) return 0;
	return 1;
}
