#include "geq_cpu.h"

#define NS_PER_MS 1000000ULL

uint64_t geq_cpu_pack(const geq_cpu_report *r)
{
	return ((uint64_t)r->process_cpu_ms << 32) | r->timbre_cpu_ms;
}

void geq_cpu_unpack(uint64_t word, geq_cpu_report *r)
{
	r->process_cpu_ms = (uint32_t)(word >> 32);
	r->timbre_cpu_ms = (uint32_t)(word & 0xFFFFFFFFu);
}

uint32_t geq_cpu_ms_from_ns(uint64_t ns)
{
	const uint64_t ms = ns / NS_PER_MS;
	return ms > UINT32_MAX ? UINT32_MAX : (uint32_t)ms;
}

double geq_cpu_share_percent(const geq_cpu_report *before, const geq_cpu_report *after,
                             double elapsed_s, double *process_percent_out)
{
	if (process_percent_out) *process_percent_out = -1.0;
	if (!(elapsed_s > 0.0)) return -1.0;
	if (after->process_cpu_ms < before->process_cpu_ms ||
	    after->timbre_cpu_ms < before->timbre_cpu_ms)
		return -1.0;

	const double window_ms = elapsed_s * 1000.0;
	if (process_percent_out)
		*process_percent_out = (double)(after->process_cpu_ms - before->process_cpu_ms) /
		                       window_ms * 100.0;
	return (double)(after->timbre_cpu_ms - before->timbre_cpu_ms) / window_ms * 100.0;
}
