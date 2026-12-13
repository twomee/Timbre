/* Host tests for TMBDiagnostics (macOS): the "Check my setup" wording. */
#import <Foundation/Foundation.h>

#include "TMBDiagnostics.h"
#include "check.h"

int g_failures, g_checks;

static uint64_t status_word(int active, geq_age age)
{
	geq_status s = {0};
	s.loaded = 1;
	s.active = active;
	s.last_render = age;
	return geq_status_pack(&s);
}

static uint64_t cpu_word(uint32_t process_ms, uint32_t timbre_ms)
{
	const geq_cpu_report r = {process_ms, timbre_ms};
	return geq_cpu_pack(&r);
}

static void testAgeText(void)
{
	CHECK([[TMBDiagnostics ageTextForBucket:GEQ_AGE_NEVER] isEqualToString:@"never"]);
	CHECK([[TMBDiagnostics ageTextForBucket:GEQ_AGE_UNDER_1S] isEqualToString:@"<1 s ago"]);
	CHECK([[TMBDiagnostics ageTextForBucket:GEQ_AGE_UNDER_10S] isEqualToString:@"<10 s ago"]);
	CHECK([[TMBDiagnostics ageTextForBucket:GEQ_AGE_UNDER_60S] isEqualToString:@"<1 min ago"]);
	CHECK([[TMBDiagnostics ageTextForBucket:GEQ_AGE_OLDER] isEqualToString:@">1 min ago"]);
}

static void testSecondsText(void)
{
	CHECK([[TMBDiagnostics secondsTextForMs:0] isEqualToString:@"0.0 s"]);
	CHECK([[TMBDiagnostics secondsTextForMs:400] isEqualToString:@"0.4 s"]);
	CHECK([[TMBDiagnostics secondsTextForMs:12345] isEqualToString:@"12.3 s"]);
}

static void testPercentText(void)
{
	CHECK([[TMBDiagnostics percentText:0.1] isEqualToString:@"0.10 %"]);
	CHECK([[TMBDiagnostics percentText:0.0] isEqualToString:@"0.00 %"]);
	CHECK([[TMBDiagnostics percentText:10.0] isEqualToString:@"10.0 %"]);
	CHECK([[TMBDiagnostics percentText:12.34] isEqualToString:@"12.3 %"]);
}

static void testDaemonLine(void)
{
	CHECK([[TMBDiagnostics daemonLineForName:@"audiomxd"
	                              statusWord:0] isEqualToString:@"audiomxd: not responding"]);
	CHECK([[TMBDiagnostics daemonLineForName:@"audiomxd"
	                              statusWord:status_word(1, GEQ_AGE_UNDER_1S)]
	        isEqualToString:@"audiomxd: loaded, EQ active yes, last audio <1 s ago"]);
	CHECK([[TMBDiagnostics daemonLineForName:@"mediaserverd"
	                              statusWord:status_word(0, GEQ_AGE_NEVER)]
	        isEqualToString:@"mediaserverd: loaded, EQ active no, last audio never"]);
}

static TMBDaemonSample *sample(NSString *name, uint64_t status, uint64_t cpu)
{
	return [[TMBDaemonSample alloc] initWithName:name statusWord:status cpuWord:cpu];
}

static void testMessageFirstCheck(void)
{
	NSArray *now = @[
		sample(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(12345, 400)),
		sample(@"mediaserverd", 0, 0),
	];
	NSString *m = [TMBDiagnostics messageForSamples:now previous:nil elapsedSeconds:0];
	CHECK([m containsString:@"audiomxd: loaded, EQ active yes, last audio <1 s ago"]);
	CHECK([m containsString:@"mediaserverd: not responding"]);
	CHECK([m containsString:@"CPU since daemon start: audiomxd 12.3 s, Timbre 0.4 s"]);
	CHECK(![m containsString:@"mediaserverd 0"]);
	CHECK(![m containsString:@"Since last check"]);
}

static void testMessageSinceLast(void)
{
	NSArray *before =
	        @[ sample(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(1000, 10)) ];
	NSArray *after =
	        @[ sample(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(7000, 70)) ];
	NSString *m = [TMBDiagnostics messageForSamples:after previous:before elapsedSeconds:60];
	CHECK([m containsString:
	                 @"Since last check (1 min): audiomxd 10.0 % of one core, Timbre 0.10 %"]);

	/* A smaller counter means the daemon restarted. */
	NSString *r = [TMBDiagnostics messageForSamples:before previous:after elapsedSeconds:60];
	CHECK([r containsString:@"audiomxd daemon restarted"]);

	/* A daemon with no previous reading, or no reply now, is left out. */
	NSArray *silent = @[ sample(@"audiomxd", 0, 0) ];
	CHECK(![[TMBDiagnostics messageForSamples:silent previous:before
	                           elapsedSeconds:60] containsString:@"Since last check"]);
	CHECK(![[TMBDiagnostics messageForSamples:after previous:silent
	                           elapsedSeconds:60] containsString:@"Since last check"]);
}

int main(void)
{
	@autoreleasepool {
		RUN(testAgeText);
		RUN(testSecondsText);
		RUN(testPercentText);
		RUN(testDaemonLine);
		RUN(testMessageFirstCheck);
		RUN(testMessageSinceLast);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
