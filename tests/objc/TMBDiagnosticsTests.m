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

static TMBDaemonSample *sampleAt(NSString *name, uint64_t status, uint64_t cpu, NSTimeInterval t)
{
	return [[TMBDaemonSample alloc] initWithName:name statusWord:status cpuWord:cpu uptime:t];
}

static TMBDaemonSample *sample(NSString *name, uint64_t status, uint64_t cpu)
{
	return sampleAt(name, status, cpu, 0);
}

static void testMessageFirstCheck(void)
{
	NSArray *now = @[
		sample(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(12345, 400)),
		sample(@"mediaserverd", 0, 0),
	];
	NSString *m = [TMBDiagnostics messageForSamples:now previous:nil];
	CHECK([m containsString:@"audiomxd: loaded, EQ active yes, last audio <1 s ago"]);
	CHECK([m containsString:@"mediaserverd: not responding"]);
	CHECK([m containsString:@"CPU since daemon start: audiomxd 12.3 s, Timbre 0.4 s"]);
	CHECK(![m containsString:@"mediaserverd 0"]);
	CHECK(![m containsString:@"Since last check"]);
	CHECK([m containsString:@"Timbre's figure is an upper bound (wall time)"]);
	/* No CPU numbers, no footer. */
	NSString *none = [TMBDiagnostics messageForSamples:@[ sample(@"audiomxd", 0, 0) ]
	                                          previous:nil];
	CHECK(![none containsString:@"upper bound"]);
}

static void testMessageSinceLast(void)
{
	NSArray *before = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                      cpu_word(1000, 10), 100) ];
	NSArray *after = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                     cpu_word(7000, 70), 160) ];
	NSString *m = [TMBDiagnostics messageForSamples:after previous:before];
	CHECK([m containsString:@"Since last check: audiomxd 10.0 % of one core, Timbre 0.10 % "
	                        @"(over 1 min)"]);
	NSArray *s45 = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                   cpu_word(5500, 55), 145) ];
	CHECK([[TMBDiagnostics messageForSamples:s45
	                                previous:before] containsString:@"(over 45 s)"]);

	/* From a minute on the window is shown in minutes. */
	NSArray *later = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                     cpu_word(61000, 700), 700) ];
	CHECK([[TMBDiagnostics messageForSamples:later
	                                previous:before] containsString:@"(over 10 min)"]);

	/* A smaller counter means the daemon restarted. */
	NSString *r = [TMBDiagnostics
	        messageForSamples:before
	                 previous:@[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                              cpu_word(7000, 70), 40) ]];
	CHECK([r containsString:@"audiomxd daemon restarted"]);

	/* A daemon with no previous reading, or no reply now, is left out. */
	NSArray *silent = @[ sampleAt(@"audiomxd", 0, 0, 160) ];
	CHECK(![[TMBDiagnostics messageForSamples:silent
	                                 previous:before] containsString:@"Since last check"]);
	NSArray *silentBefore = @[ sampleAt(@"audiomxd", 0, 0, 100) ];
	CHECK(![[TMBDiagnostics messageForSamples:after previous:silentBefore]
	        containsString:@"Since last check"]);
}

static void testShortIntervalsAreSkipped(void)
{
	NSArray *before = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                      cpu_word(1000, 10), 100) ];
	NSArray *quick = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                     cpu_word(1050, 12), 101) ];
	CHECK(![[TMBDiagnostics messageForSamples:quick
	                                 previous:before] containsString:@"Since last check"]);
	NSArray *nine = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                    cpu_word(1050, 12), 109) ];
	CHECK(![[TMBDiagnostics messageForSamples:nine
	                                 previous:before] containsString:@"Since last check"]);
	NSArray *ten = @[ sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S),
		                   cpu_word(1500, 20), 110) ];
	CHECK([[TMBDiagnostics messageForSamples:ten
	                                previous:before] containsString:@"(over 10 s)"]);
}

static void testBaselineKeepsLastGoodSample(void)
{
	TMBDaemonSample *oldMx =
	        sampleAt(@"audiomxd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(1000, 10), 100);
	TMBDaemonSample *oldMs =
	        sampleAt(@"mediaserverd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(500, 5), 100);
	TMBDaemonSample *newMx = sampleAt(@"audiomxd", 0, 0, 200); /* missed reply */
	TMBDaemonSample *newMs =
	        sampleAt(@"mediaserverd", status_word(1, GEQ_AGE_UNDER_1S), cpu_word(900, 9), 200);
	NSArray *base = [TMBDiagnostics baselineAfterCheck:@[ newMx, newMs ]
	                                          previous:@[ oldMx, oldMs ]];
	CHECK(base.count == 2);
	CHECK(base[0] == oldMx); /* kept */
	CHECK(base[1] == newMs); /* replaced */
	/* No earlier good sample and no reply now: nothing to keep. */
	NSArray *none = [TMBDiagnostics baselineAfterCheck:@[ newMx ] previous:nil];
	CHECK(none.count == 0);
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
		RUN(testShortIntervalsAreSkipped);
		RUN(testBaselineKeepsLastGoodSample);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
