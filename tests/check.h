/* Shared test macros; each test file includes this. Counters live in test_main.c. */
#ifndef GEQ_TEST_CHECK_H
#define GEQ_TEST_CHECK_H

#include <math.h>
#include <stdio.h>

extern int g_failures, g_checks;

#define CHECK(cond)                                                                                \
	do {                                                                                       \
		g_checks++;                                                                        \
		if (!(cond)) {                                                                     \
			g_failures++;                                                              \
			fprintf(stderr, "  FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
		}                                                                                  \
	} while (0)

#define CHECK_NEAR(a, b, tol)                                                                      \
	do {                                                                                       \
		g_checks++;                                                                        \
		const double _a = (a), _b = (b);                                                   \
		if (!(fabs(_a - _b) <= (tol))) { /* NaN fails too */                               \
			g_failures++;                                                              \
			fprintf(stderr, "  FAIL %s:%d: %s = %f, expected %f (+-%g)\n", __FILE__,   \
			        __LINE__, #a, _a, _b, (double)(tol));                              \
		}                                                                                  \
	} while (0)

#define RUN(fn)                                                                                    \
	do {                                                                                       \
		fprintf(stderr, "- %s\n", #fn);                                                    \
		fn();                                                                              \
	} while (0)

static inline double to_db(double m)
{
	return 20.0 * log10(m);
}

void run_filter_tests(void);
void run_chain_tests(void);
void run_xfade_tests(void);
void run_wire_tests(void);
void run_publish_tests(void);
void run_config_slot_tests(void);
void run_status_tests(void);
void run_device_tests(void);
void run_profile_tests(void);
void run_cpu_tests(void);

#endif
