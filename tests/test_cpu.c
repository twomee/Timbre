/* Tests for the CPU meter's word layout and share math. */
#include <stdint.h>

#include "../Shared/geq_cpu.h"
#include "check.h"

static void test_cpu_pack_layout(void)
{
	const geq_cpu_report r = {0x12345678u, 0x9ABCDEF0u};
	CHECK(geq_cpu_pack(&r) == 0x123456789ABCDEF0ULL);
}

static void test_cpu_roundtrip_extremes(void)
{
	const geq_cpu_report cases[] = {
	        {0, 0}, {UINT32_MAX, 0}, {0, UINT32_MAX}, {UINT32_MAX, UINT32_MAX}, {1, 2}};
	for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
		geq_cpu_report out = {0xAAAAAAAAu, 0xAAAAAAAAu};
		geq_cpu_unpack(geq_cpu_pack(&cases[i]), &out);
		CHECK(out.process_cpu_ms == cases[i].process_cpu_ms);
		CHECK(out.timbre_cpu_ms == cases[i].timbre_cpu_ms);
	}
}

static void test_cpu_ms_from_ns(void)
{
	CHECK(geq_cpu_ms_from_ns(0) == 0);
	CHECK(geq_cpu_ms_from_ns(999999ULL) == 0);
	CHECK(geq_cpu_ms_from_ns(1000000ULL) == 1);
	CHECK(geq_cpu_ms_from_ns(12345678901ULL) == 12345);
	CHECK(geq_cpu_ms_from_ns((uint64_t)UINT32_MAX * 1000000ULL) == UINT32_MAX);
	CHECK(geq_cpu_ms_from_ns((uint64_t)UINT32_MAX * 1000000ULL + 5000000ULL) == UINT32_MAX);
	CHECK(geq_cpu_ms_from_ns(UINT64_MAX) == UINT32_MAX);
}

static void test_cpu_share_math(void)
{
	const geq_cpu_report before = {1000, 10}, after = {7000, 70};
	double proc = 0.0;
	const double t = geq_cpu_share_percent(&before, &after, 60.0, &proc);
	CHECK_NEAR(t, 0.1, 1e-9);
	CHECK_NEAR(proc, 10.0, 1e-9);
	/* The process output is optional. */
	CHECK_NEAR(geq_cpu_share_percent(&before, &after, 60.0, NULL), 0.1, 1e-9);
}

static void test_cpu_share_restart_and_bad_interval(void)
{
	const geq_cpu_report before = {7000, 70}, after = {1000, 10};
	double proc = 5.0;
	CHECK(geq_cpu_share_percent(&before, &after, 60.0, &proc) == -1.0);
	CHECK(proc == -1.0);
	/* Either counter going backwards means a restart. */
	const geq_cpu_report only_timbre = {8000, 5};
	proc = 5.0;
	CHECK(geq_cpu_share_percent(&before, &only_timbre, 60.0, &proc) == -1.0);
	CHECK(proc == -1.0);
	const geq_cpu_report only_proc = {100, 80};
	proc = 5.0;
	CHECK(geq_cpu_share_percent(&before, &only_proc, 60.0, &proc) == -1.0);

	const geq_cpu_report later = {8000, 80};
	proc = 5.0;
	CHECK(geq_cpu_share_percent(&before, &later, 0.0, &proc) == -1.0);
	CHECK(proc == -1.0);
	CHECK(geq_cpu_share_percent(&before, &later, -3.0, NULL) == -1.0);
	/* Equal reports over a valid interval are a legitimate 0 %. */
	CHECK_NEAR(geq_cpu_share_percent(&before, &before, 10.0, &proc), 0.0, 1e-12);
	CHECK_NEAR(proc, 0.0, 1e-12);
}

void run_cpu_tests(void)
{
	RUN(test_cpu_pack_layout);
	RUN(test_cpu_roundtrip_extremes);
	RUN(test_cpu_ms_from_ns);
	RUN(test_cpu_share_math);
	RUN(test_cpu_share_restart_and_bad_interval);
}
