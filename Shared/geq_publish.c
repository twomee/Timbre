#include "geq_publish.h"

#include "geq_chain.h"

#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <string.h>
#include <sys/file.h>
#include <time.h>
#include <unistd.h>

#define PEAK_POINTS     192
#define PEAK_FS         48000.0
#define DROP_BELOW_DB   0.05
#define LOCK_RETRY_NSEC (10L * 1000000L)

static double clampd(double v, double lo, double hi)
{
	/* fmax/fmin return the non-NaN operand, so NaN collapses to a bound. */
	return fmin(fmax(v, lo), hi);
}

static int is_droppable(const geq_filter *f)
{
	if (f->type != GEQ_FILTER_PEAK && f->type != GEQ_FILTER_LOW_SHELF &&
	    f->type != GEQ_FILTER_HIGH_SHELF)
		return 0;
	return fabs(f->gain_db) < DROP_BELOW_DB;
}

static int clamped_count(const geq_filter_set *s)
{
	if (!s || s->count < 0) return 0;
	return s->count > GEQ_MAX_FILTERS ? GEQ_MAX_FILTERS : s->count;
}

/* Appends the kept filters of `src`; returns 0, or -1 if `out` would overflow. */
static int append_kept(geq_filter_set *out, const geq_filter_set *src)
{
	const int n = clamped_count(src);
	for (int i = 0; i < n; i++) {
		if (is_droppable(&src->filters[i])) continue;
		if (out->count >= GEQ_MAX_FILTERS) return -1;
		out->filters[out->count++] = src->filters[i];
	}
	return 0;
}

geq_merge_status geq_merge_layers(const geq_filter_set *correction, const geq_filter_set *sound,
                                  geq_filter_set *out)
{
	memset(out, 0, sizeof(*out));
	append_kept(out, correction); /* a correction alone never exceeds the budget */

	const int correction_count = out->count;
	if (append_kept(out, sound) != 0) {
		memset(&out->filters[correction_count], 0,
		       sizeof(geq_filter) * (size_t)(GEQ_MAX_FILTERS - correction_count));
		out->count = correction_count;
		return GEQ_MERGE_OVER_BUDGET;
	}
	return GEQ_MERGE_OK;
}

double geq_peak_gain_db(const geq_filter_set *set)
{
	if (!set) return 0.0;

	geq_filter_set safe;
	memset(&safe, 0, sizeof(safe));
	const int n = clamped_count(set);
	for (int i = 0; i < n; i++) {
		geq_filter f = set->filters[i];
		if ((int)f.type < 0 || (int)f.type >= GEQ_FILTER_TYPE_COUNT) continue;
		f.freq_hz = clampd(f.freq_hz, 20.0, 20000.0);
		f.gain_db = clampd(f.gain_db, -24.0, 24.0);
		f.q = clampd(f.q, 0.1, 10.0);
		safe.filters[safe.count++] = f;
	}
	safe.preamp_db = 0.0;

	const double lo = log(20.0), hi = log(20000.0);
	double peak = -INFINITY;
	for (int i = 0; i < PEAK_POINTS; i++) {
		const double f = exp(lo + (hi - lo) * i / (PEAK_POINTS - 1));
		const double r = geq_filter_set_response_db(&safe, PEAK_FS, f);
		if (r > peak) peak = r;
	}
	return isfinite(peak) ? peak : 0.0;
}

#define LIMIT_PREAMP_FLOOR_DB (-25.5)
#define LIMIT_BISECT_STEPS    20
#define LIMIT_MARGIN_DB       0.5

static const double limit_rates[] = {8000.0,  11025.0, 16000.0, 22050.0, 24000.0,  32000.0,
                                     44100.0, 48000.0, 88200.0, 96000.0, 176400.0, 192000.0};
#define LIMIT_RATE_COUNT   ((int)(sizeof(limit_rates) / sizeof(limit_rates[0])))
#define LIMIT_GRID_POINTS  512
#define LIMIT_REFINE_STEPS 30
#define LIMIT_F_MIN        10.0
#define LIMIT_NYQUIST_FRAC 0.499

static int is_boostable(const geq_filter *f)
{
	return (f->type == GEQ_FILTER_PEAK || f->type == GEQ_FILTER_LOW_SHELF ||
	        f->type == GEQ_FILTER_HIGH_SHELF) &&
	       f->gain_db > 0.0;
}

/* f is clamped into the band, never rejected. */
static void limit_probe(const geq_chain *ch, double f, double *peak)
{
	const double top = ch->sample_rate * LIMIT_NYQUIST_FRAC;
	if (f < LIMIT_F_MIN) f = LIMIT_F_MIN;
	if (f > top) f = top;
	const double r = geq_chain_response_db(ch, f);
	if (r > *peak) *peak = r;
}

static double limit_grid_freq(double top, int i)
{
	if (i == 0) return LIMIT_F_MIN;
	if (i == LIMIT_GRID_POINTS - 1) return top;
	return LIMIT_F_MIN * pow(top / LIMIT_F_MIN, (double)i / (LIMIT_GRID_POINTS - 1));
}

/* Golden-section search for the maximum of the response on [f_lo, f_hi],
 * searching in log f; the bracket is the two neighbours of a sampled local
 * maximum, where the response is unimodal for any realistic chain. */
static void limit_refine(const geq_chain *ch, double f_lo, double f_hi, double *peak)
{
	static const double inv_phi = 0.6180339887498949;
	double a = log(f_lo), b = log(f_hi);
	double x1 = b - inv_phi * (b - a), x2 = a + inv_phi * (b - a);
	double y1 = geq_chain_response_db(ch, exp(x1)), y2 = geq_chain_response_db(ch, exp(x2));
	for (int i = 0; i < LIMIT_REFINE_STEPS; i++) {
		if (y1 < y2) {
			a = x1;
			x1 = x2;
			y1 = y2;
			x2 = a + inv_phi * (b - a);
			y2 = geq_chain_response_db(ch, exp(x2));
		} else {
			b = x2;
			x2 = x1;
			y2 = y1;
			x1 = b - inv_phi * (b - a);
			y1 = geq_chain_response_db(ch, exp(x1));
		}
		if (y1 > *peak) *peak = y1;
		if (y2 > *peak) *peak = y2;
	}
}

/* Filters-only peak as the daemon's chain would render it, at every standard
 * device rate (the chain's own Nyquist guard and minimum-gain drops differ per
 * rate). Per rate: a log grid 10 Hz..0.499 fs with both endpoints exact; every
 * sampled local maximum is then refined by golden-section search between its
 * neighbours, and each filter's f0 and f0*(1 +- 0.5/Q) are probed, so a narrow
 * peak between grid points is found. A numerical bound checked by dense scans
 * in the tests, not an analytic guarantee. Stack only. */
static double limiter_peak_db(const geq_filter_set *set)
{
	geq_filter_set flat = *set;
	flat.preamp_db = 0.0;
	const int n = clamped_count(&flat);
	flat.count = n;

	double peak = -INFINITY;
	double resp[LIMIT_GRID_POINTS];
	geq_chain ch;
	geq_chain_reset(&ch);
	for (int r = 0; r < LIMIT_RATE_COUNT; r++) {
		geq_chain_configure(&ch, &flat, limit_rates[r]);
		const double top = limit_rates[r] * LIMIT_NYQUIST_FRAC;
		for (int i = 0; i < LIMIT_GRID_POINTS; i++) {
			resp[i] = geq_chain_response_db(&ch, limit_grid_freq(top, i));
			if (resp[i] > peak) peak = resp[i];
		}
		for (int i = 1; i < LIMIT_GRID_POINTS - 1; i++)
			if (resp[i] >= resp[i - 1] && resp[i] >= resp[i + 1])
				limit_refine(&ch, limit_grid_freq(top, i - 1),
				             limit_grid_freq(top, i + 1), &peak);
		for (int i = 0; i < n; i++) {
			const double f0 = clampd(flat.filters[i].freq_hz, 20.0, 20000.0);
			const double q = clampd(flat.filters[i].q, 0.1, 10.0);
			limit_probe(&ch, f0, &peak);
			limit_probe(&ch, f0 * (1.0 - 0.5 / q), &peak);
			limit_probe(&ch, f0 * (1.0 + 0.5 / q), &peak);
		}
	}
	return isfinite(peak) ? peak : 0.0;
}

/* Limiter peak with every boostable gain of `orig` multiplied by `k`. */
static double peak_scaled(const geq_filter_set *orig, double k, geq_filter_set *work)
{
	*work = *orig;
	for (int i = 0; i < clamped_count(work); i++)
		if (is_boostable(&work->filters[i])) work->filters[i].gain_db *= k;
	return limiter_peak_db(work);
}

int geq_config_limit_gain(geq_config *c, double max_peak_db)
{
	if (!c) return 0;
	if (!isfinite(c->eq.preamp_db)) { /* cannot be reasoned about: do not apply */
		c->enabled = 0;
		return 1;
	}
	const double ceiling = max_peak_db - LIMIT_MARGIN_DB;
	const double peak = limiter_peak_db(&c->eq);
	if (c->eq.preamp_db + peak <= ceiling) return 0;

	const double needed = ceiling - peak;
	if (needed >= LIMIT_PREAMP_FLOOR_DB) {
		c->eq.preamp_db = needed;
		return 1;
	}

	c->eq.preamp_db = LIMIT_PREAMP_FLOOR_DB;
	const double budget = ceiling - LIMIT_PREAMP_FLOOR_DB;
	geq_filter_set work;
	if (peak_scaled(&c->eq, 0.0, &work) > budget) {
		c->enabled = 0; /* even with no boosts the filters exceed the cap */
		return 1;
	}
	double lo = 0.0, hi = 1.0; /* lo always satisfies the cap */
	for (int i = 0; i < LIMIT_BISECT_STEPS; i++) {
		const double mid = 0.5 * (lo + hi);
		if (peak_scaled(&c->eq, mid, &work) <= budget)
			lo = mid;
		else
			hi = mid;
	}
	for (int i = 0; i < clamped_count(&c->eq); i++)
		if (is_boostable(&c->eq.filters[i])) c->eq.filters[i].gain_db *= lo;
	return 1;
}

double geq_compute_preamp_db(const geq_filter_set *merged, int auto_preamp, double manual_db,
                             double correction_preamp_db)
{
	double preamp;
	if (auto_preamp)
		preamp = -fmax(0.0, geq_peak_gain_db(merged));
	else
		preamp = correction_preamp_db + clampd(manual_db, -24.0, 6.0);
	return clampd(preamp, -25.5, 25.5);
}

void geq_filters_from_bands(const int gains_db[GEQ_NUM_BANDS], geq_filter_set *out)
{
	memset(out, 0, sizeof(*out));
	for (int i = 0; i < GEQ_NUM_BANDS; i++) {
		geq_filter f = {GEQ_FILTER_PEAK, geq_band_freqs[i], (double)gains_db[i],
		                GEQ_BAND_Q};
		out->filters[out->count++] = f;
	}
}

geq_wire_status geq_publish_write(const geq_wire_io *io, const geq_config *cfg,
                                  uint16_t *written_generation)
{
	uint64_t header = 0;
	if (!io->get(io->ctx, GEQ_WIRE_SLOT_HDR, &header)) return GEQ_WIRE_IO_ERROR;

	/* Daemons only look for a generation different from the one they
	 * applied, so a missing or invalid header simply starts from 0. */
	geq_config current;
	uint16_t generation = 0;
	if (!geq_wire_unpack_header(header, &current, &generation)) generation = 0;

	const uint16_t next = (uint16_t)(generation + 1); /* wraps by design */
	const geq_wire_status status = geq_wire_write(io, cfg, next);
	if (status == GEQ_WIRE_OK && written_generation) *written_generation = next;
	return status;
}

int geq_publish_lock_timeout(const char *path, int max_tries)
{
	if (max_tries < 1) max_tries = 1;
	const int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
	if (fd < 0) return -1;
	for (int attempt = 0; attempt < max_tries; attempt++) {
		if (flock(fd, LOCK_EX | LOCK_NB) == 0) return fd;
		if (errno != EWOULDBLOCK && errno != EINTR) break;
		if (attempt + 1 == max_tries) break; /* no pointless last sleep */
		const struct timespec ts = {0, LOCK_RETRY_NSEC};
		nanosleep(&ts, NULL);
	}
	close(fd);
	return -1;
}

int geq_publish_lock(const char *path)
{
	return geq_publish_lock_timeout(path, GEQ_PUBLISH_LOCK_TRIES);
}

void geq_publish_unlock(int fd)
{
	if (fd < 0) return;
	flock(fd, LOCK_UN);
	close(fd);
}
