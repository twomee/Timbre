/*
 * geq_cpu - the CPU meter's word and arithmetic.
 *
 * On a status request ("Check my setup") each audio daemon also sets a 64-bit
 * state on GEQ_NOTIFY_CPU_PREFIX + its process name: how much CPU time the
 * whole daemon has used since it started, and how much of that was Timbre's
 * own code. The app keeps two readings and turns the difference into a share
 * of one core.
 *
 * Word layout: bits 32..63 process_cpu_ms, bits 0..31 timbre_cpu_ms.
 * Both are cumulative since the daemon started, so a value that goes
 * backwards between two readings means the daemon restarted.
 */
#ifndef GEQ_CPU_H
#define GEQ_CPU_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_NOTIFY_CPU_PREFIX "com.timbreeq.v2.cpu." /* + process name */

typedef struct {
	uint32_t process_cpu_ms; /* user + system CPU of the whole daemon */
	uint32_t timbre_cpu_ms;  /* wall time spent in Timbre's code */
} geq_cpu_report;

uint64_t geq_cpu_pack(const geq_cpu_report *r);
void geq_cpu_unpack(uint64_t word, geq_cpu_report *r);

/* Nanoseconds to whole milliseconds, saturating at UINT32_MAX (~49 days). */
uint32_t geq_cpu_ms_from_ns(uint64_t ns);

/*
 * Timbre's CPU over the interval as a percent of ONE core
 * (timbre delta ms / (elapsed_s * 1000) * 100); the daemon's total on the same
 * scale goes to *process_percent_out (may be NULL).
 * Returns -1 (and writes -1) when either counter went backwards (the daemon
 * restarted) or elapsed_s <= 0.
 */
double geq_cpu_share_percent(const geq_cpu_report *before, const geq_cpu_report *after,
                             double elapsed_s, double *process_percent_out);

#ifdef __cplusplus
}
#endif

#endif
