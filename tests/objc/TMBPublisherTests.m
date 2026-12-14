/* Host tests for TMBOutput and TMBPublisher's profile resolution (macOS).
 * The publisher runs with its TMB_TESTING hooks: an injected store, output
 * provider and publish hook, so nothing touches notifyd, the real prefs
 * domain or the /var/mobile publish lock. */
#import <Foundation/Foundation.h>
#include <stdatomic.h>
#include <unistd.h>

#include "TMBOutput.h"
#include "TMBPublisher.h"
#include "TMBStore.h"
#include "check.h"

int g_failures, g_checks;

static NSString *gSuiteName;
static NSUserDefaults *gDefaults;
static TMBStore *gStore;
static int gSuiteCounter;

static void setUpSuite(void)
{
	gSuiteName = [NSString
	        stringWithFormat:@"com.timbreeq.tests.publisher.%d.%d", getpid(), ++gSuiteCounter];
	gDefaults = [[NSUserDefaults alloc] initWithSuiteName:gSuiteName];
	[gDefaults removePersistentDomainForName:gSuiteName];
	gStore = [[TMBStore alloc] initWithDefaults:gDefaults];
	[TMBPublisher setStoreForTesting:gStore];
}

static void tearDownSuite(void)
{
	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setOutputProviderForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
	[gDefaults removePersistentDomainForName:gSuiteName];
	gStore = nil;
	gDefaults = nil;
}

static NSDictionary *pk(double freq, double gain)
{
	return @{@"type" : @"PK", @"freq" : @(freq), @"gain" : @(gain), @"q" : @1.0};
}

/* Runs the main run loop (so main-queue completions are delivered) until
 * `done` returns YES or `seconds` pass. Returns done(). */
static BOOL runMainUntil(BOOL (^done)(void), double seconds)
{
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
	while (!done() && [deadline timeIntervalSinceNow] > 0)
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
	return done();
}

/* Publishes the current output with the async entry point and waits for its
 * completion on the main queue; the result, or NO if it never completed. */
static BOOL publishCurrentAndWait(void)
{
	__block BOOL done = NO;
	__block BOOL result = NO;
	[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
		result = ok;
		done = YES;
	}];
	return runMainUntil(
	               ^BOOL {
		               return done;
	               },
	               5.0) &&
	       result;
}

static dispatch_time_t timeoutIn(double seconds)
{
	return dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC));
}

#pragma mark - TMBOutput

static void testOutputFromPortStrings(void)
{
	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"u1"
	                                           name:@"Buds"];
	CHECK(a2dp != nil);
	CHECK([a2dp.deviceId isEqualToString:@"bt.u1"]);
	CHECK(a2dp.kind == GEQ_DEVICE_BLUETOOTH);
	CHECK(!a2dp.isCallRoute);
	CHECK([a2dp.displayName isEqualToString:@"Buds"]);

	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"u1" name:@"Buds"];
	CHECK(hfp.isCallRoute);
	CHECK(hfp.kind == GEQ_DEVICE_BLUETOOTH);
	CHECK([TMBOutput outputWithPortType:@"Receiver" uid:@"" name:@""].isCallRoute);

	TMBOutput *speaker = [TMBOutput outputWithPortType:@"Speaker" uid:@"x" name:@"Speaker"];
	CHECK([speaker.deviceId isEqualToString:@"speaker"]);
	CHECK(speaker.kind == GEQ_DEVICE_SPEAKER);
	CHECK(!speaker.isCallRoute);

	TMBOutput *wired = [TMBOutput outputWithPortType:@"Headphones" uid:@"w" name:@"EarPods"];
	CHECK([wired.deviceId isEqualToString:@"wired"]);
	CHECK(wired.kind == GEQ_DEVICE_WIRED);

	/* nil inputs are "" (the C side's NULL rule); only an empty type is nil. */
	CHECK([TMBOutput outputWithPortType:@"" uid:@"u" name:@"n"] == nil);
	NSString *nilString = nil;
	CHECK([TMBOutput outputWithPortType:nilString uid:@"u" name:@"n"] == nil);
	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:nilString name:nilString];
	CHECK([usb.deviceId isEqualToString:@"usb.unknown"]);
	CHECK(usb.kind == GEQ_DEVICE_USB);
	CHECK(usb.displayName != nil);
}

/* A Bluetooth name long enough that geq_device_identify truncates the id
 * bytewise in the middle of a multibyte character. */
static void checkTruncatedName(NSString *name)
{
	TMBOutput *o = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput" uid:@"" name:name];
	CHECK(o != nil);
	CHECK(o.deviceId != nil);
	CHECK([o.deviceId hasPrefix:@"bt.name."]);
	const size_t bytes = strlen(o.deviceId.UTF8String);
	CHECK(bytes > 8 && bytes <= GEQ_DEVICE_ID_MAX - 1);
	/* Only whole characters were kept. */
	NSString *full = [@"bt.name." stringByAppendingString:name];
	CHECK([full hasPrefix:o.deviceId]);
	CHECK([o.displayName isEqualToString:name]);
}

static void testOutputTruncatesUtf8Safely(void)
{
	/* "bt.name." is 8 bytes, leaving 119: 4-byte emoji split after 3 bytes,
	 * 2-byte Hebrew letters split after 1. */
	NSMutableString *emoji = [NSMutableString string];
	for (int i = 0; i < 40; i++)
		[emoji appendString:@"\U0001F3A7"];
	checkTruncatedName(emoji);

	NSMutableString *hebrew = [NSMutableString string];
	for (int i = 0; i < 80; i++)
		[hebrew appendString:@"ש"];
	checkTruncatedName(hebrew);
}

#pragma mark - resolveConfig

static void testResolveSpeakerDefaultIsDisabled(void)
{
	setUpSuite();
	geq_config config;
	TMBOutput *speaker = [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@"Speaker"];
	CHECK([TMBPublisher resolveConfig:&config forOutput:speaker
	                            store:gStore] == GEQ_PROFILE_OK);
	CHECK(config.enabled == 0);

	/* No output at all: the speaker profile. */
	config.enabled = 1;
	CHECK([TMBPublisher resolveConfig:&config forOutput:nil store:gStore] == GEQ_PROFILE_OK);
	CHECK(config.enabled == 0);

	/* Turning the speaker profile on is honoured for a nil output too. */
	[gStore setProfileEnabled:YES forDeviceId:@"speaker" kind:GEQ_DEVICE_SPEAKER];
	[TMBPublisher resolveConfig:&config forOutput:nil store:gStore];
	CHECK(config.enabled == 1);

	/* The master switch still wins. */
	[gDefaults setBool:NO forKey:@"enabled"];
	[TMBPublisher resolveConfig:&config forOutput:speaker store:gStore];
	CHECK(config.enabled == 0);
	tearDownSuite();
}

static void testResolveBluetoothWithCorrectionAndSound(void)
{
	setUpSuite();
	[gDefaults setObject:@{
		@"soundPresetId" : @"builtin.bass-boost",
		@"correction" : @{
			@"preampDb" : @(-3),
			@"filters" : @[ pk(100, 2), pk(1000, -3), pk(5000, 4) ]
		},
	}
	              forKey:@"profile.bt.u1"];
	TMBOutput *bt = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                          uid:@"u1"
	                                         name:@"Buds"];
	geq_config config;
	CHECK([TMBPublisher resolveConfig:&config forOutput:bt store:gStore] == GEQ_PROFILE_OK);
	CHECK(config.enabled == 1);
	CHECK(config.eq.count == 7); /* 3 correction + 4 non-zero bass-boost bands */
	CHECK_NEAR(config.eq.filters[0].freq_hz, 100, 1e-9);
	CHECK_NEAR(config.eq.filters[2].freq_hz, 5000, 1e-9);
	/* Auto preamp: -max(0, peak) <= 0. */
	CHECK(config.eq.preamp_db <= 0.0);

	/* An unknown preset id means no sound layer: the correction alone. */
	[gStore setSoundPresetId:@"builtin.nope" forDeviceId:@"bt.u1" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK([TMBPublisher resolveConfig:&config forOutput:bt store:gStore] == GEQ_PROFILE_OK);
	CHECK(config.eq.count == 3);

	/* The device's own switch. */
	[gStore setProfileEnabled:NO forDeviceId:@"bt.u1" kind:GEQ_DEVICE_BLUETOOTH];
	[TMBPublisher resolveConfig:&config forOutput:bt store:gStore];
	CHECK(config.enabled == 0);

	/* Global fields come from the store. */
	[gDefaults setInteger:GEQ_TARGET_ALL forKey:@"target"];
	[gDefaults setBool:YES forKey:@"verbose"];
	[TMBPublisher resolveConfig:&config forOutput:bt store:gStore];
	CHECK(config.target == GEQ_TARGET_ALL);
	CHECK(config.verbose == 1);
	tearDownSuite();
}

static void testResolveOverBudgetDropsSound(void)
{
	setUpSuite();
	NSMutableArray *filters = [NSMutableArray array];
	for (int i = 0; i < GEQ_MAX_FILTERS; i++)
		[filters addObject:pk(100 + 10 * i, 1)];
	[gDefaults setObject:@{
		@"soundPresetId" : @"builtin.bass-boost",
		@"correction" : @{@"filters" : filters},
	}
	              forKey:@"profile.wired"];
	TMBOutput *wired = [TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@"EarPods"];
	geq_config config;
	CHECK([TMBPublisher resolveConfig:&config forOutput:wired
	                            store:gStore] == GEQ_PROFILE_SOUND_DROPPED);
	CHECK(config.eq.count == GEQ_MAX_FILTERS);
	CHECK(config.enabled == 1);
	tearDownSuite();
}

#pragma mark - publishing

static void testPublishForOutputUsesHook(void)
{
	setUpSuite();
	__block int calls = 0;
	__block geq_config seen;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		calls++;
		seen = *c;
		return YES;
	}];

	[gStore setSoundPresetId:@"builtin.bass-boost" forDeviceId:@"wired" kind:GEQ_DEVICE_WIRED];
	TMBOutput *wired = [TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@""];
	CHECK([TMBPublisher publishForOutput:wired]);
	CHECK(calls == 1);
	CHECK(seen.enabled == 1);
	CHECK(seen.eq.count == 4);

	/* The current output: none -> speaker. */
	CHECK(publishCurrentAndWait());
	CHECK(calls == 2);
	CHECK(seen.enabled == 0);

	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return wired;
	}];
	CHECK(publishCurrentAndWait());
	CHECK(seen.eq.count == 4);

	/* A failing publish is reported. */
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		return NO;
	}];
	CHECK(![TMBPublisher publishForOutput:wired]);

	/* The async entry point completes on the main queue. */
	__block int completions = 0;
	__block BOOL lastOk = YES;
	__block BOOL onMain = NO;
	[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
		completions++;
		lastOk = ok;
		onMain = [NSThread isMainThread];
	}];
	CHECK(runMainUntil(
	        ^BOOL {
		        return completions == 1;
	        },
	        5.0));
	CHECK(!lastOk);
	CHECK(onMain);
	tearDownSuite();
}

/* The publisher follows the active headphones through profileForDeviceId:. */
static void testPublishUsesActiveHeadphones(void)
{
	setUpSuite();
	__block int calls = 0;
	__block geq_config seen;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		calls++;
		seen = *c;
		return YES;
	}];
	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"adapter" name:@"USB-C"];
	[gStore setSoundPresetId:@"builtin.bass-boost" forDeviceId:usb.deviceId kind:usb.kind];
	CHECK([TMBPublisher publishForOutput:usb]);
	CHECK(seen.eq.count == 4); /* bass-boost's non-zero bands */

	NSString *hp = [gStore addHeadphonesNamed:@"KZ ZSN" forDeviceId:usb.deviceId kind:usb.kind];
	CHECK(hp != nil);
	CHECK([TMBPublisher publishForOutput:usb]);
	CHECK(seen.eq.count == 0); /* new headphones play Flat */

	[gStore setCorrection:@{
		@"filters" : @[ pk(100, 2), pk(1000, -3) ]
	}
	          forDeviceId:usb.deviceId
	                 kind:usb.kind];
	CHECK([TMBPublisher publishForOutput:usb]);
	CHECK(seen.eq.count == 2);
	CHECK_NEAR(seen.eq.filters[0].freq_hz, 100, 1e-9);

	/* Back on Default: its own Sound, no correction. */
	CHECK([gStore setActiveHeadphones:nil forDeviceId:usb.deviceId kind:usb.kind]);
	CHECK([TMBPublisher publishForOutput:usb]);
	CHECK(seen.eq.count == 4);
	CHECK(calls == 4);

	/* A stale active id publishes Default. */
	NSMutableDictionary *p = [[gDefaults
	        dictionaryForKey:[@"profile." stringByAppendingString:usb.deviceId]] mutableCopy];
	p[@"activeHeadphones"] = @"hp.gone";
	[gDefaults setObject:p forKey:[@"profile." stringByAppendingString:usb.deviceId]];
	CHECK([TMBPublisher publishForOutput:usb]);
	CHECK(seen.eq.count == 4);
	tearDownSuite();
}

/* Ruling R10/R11: publishing for the CURRENT output skips call routes. */
static void checkCurrentCallRouteSkipped(TMBOutput *call)
{
	__block int calls = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		calls++;
		return NO; /* would fail if it ran */
	}];
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return call;
	}];

	/* Async: no publish, completion YES on main. */
	__block int completions = 0;
	__block BOOL result = NO;
	__block BOOL onMain = NO;
	[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
		completions++;
		result = ok;
		onMain = [NSThread isMainThread];
	}];
	CHECK(runMainUntil(
	        ^BOOL {
		        return completions == 1;
	        },
	        5.0));
	CHECK(result);
	CHECK(onMain);
	CHECK(calls == 0);

	/* An explicit publishForOutput: is unconditional. */
	CHECK(![TMBPublisher publishForOutput:call]);
	CHECK(calls == 1);
}

static void testCurrentCallRoutesAreSkipped(void)
{
	setUpSuite();
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"u1" name:@"Buds"];
	TMBOutput *receiver = [TMBOutput outputWithPortType:@"Receiver" uid:@"" name:@"Receiver"];
	CHECK(hfp.isCallRoute && receiver.isCallRoute);
	checkCurrentCallRouteSkipped(hfp);
	checkCurrentCallRouteSkipped(receiver);

	/* A playback route on the same device still publishes. */
	__block int calls = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		calls++;
		return YES;
	}];
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return [TMBOutput outputWithPortType:@"BluetoothA2DPOutput" uid:@"u1" name:@"Buds"];
	}];
	CHECK(publishCurrentAndWait());
	CHECK(calls == 1);
	tearDownSuite();
}

/* The blocking current-output publish (a cold quick action, before any UI):
 * it reads the store as it is now, skips call routes like the async path,
 * never touches the main queue, and reports the publish's result. */
static void testPublishForCurrentOutputBlocking(void)
{
	setUpSuite();
	__block int calls = 0;
	__block geq_config seen;
	__block BOOL hookOnMain = YES;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		calls++;
		seen = *c;
		hookOnMain = [NSThread isMainThread];
		return YES;
	}];
	TMBOutput *wired = [TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@""];
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return wired;
	}];

	/* Off a background queue while main waits on a semaphore, as the app's
	 * cold path does: it must finish without the main queue. */
	[gStore setMasterEnabled:NO];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	__block BOOL ok = NO;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		ok = [TMBPublisher publishForCurrentOutput];
		dispatch_semaphore_signal(done);
	});
	CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) ==
	      0);
	CHECK(ok);
	CHECK(calls == 1);
	CHECK(seen.enabled == 0); /* the master switch written just before */
	CHECK(!hookOnMain);

	/* A failing publish is reported. */
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		calls++;
		return NO;
	}];
	CHECK(![TMBPublisher publishForCurrentOutput]);

	/* A call route: nothing published, YES (as the async path). */
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"u1" name:@"Buds"];
	}];
	const int before = calls;
	CHECK([TMBPublisher publishForCurrentOutput]);
	CHECK(calls == before);
	tearDownSuite();
}

static void testPublishForCurrentOutputCoalesces(void)
{
	setUpSuite();
	[gStore setSoundPresetId:@"builtin.bass-boost"
	             forDeviceId:@"bt.latest"
	                    kind:GEQ_DEVICE_BLUETOOTH];

	TMBOutput *speaker = [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@""];
	TMBOutput *latest = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                              uid:@"latest"
	                                             name:@"Latest"];
	TMBOutput *middle = [TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@""];

	/* The provider is read on the publisher queue; the test changes it on
	 * the main thread. */
	NSLock *lock = [NSLock new];
	__block TMBOutput *current = speaker;
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		[lock lock];
		TMBOutput *o = current;
		[lock unlock];
		return o;
	}];

	dispatch_semaphore_t entered = dispatch_semaphore_create(0);
	dispatch_semaphore_t release = dispatch_semaphore_create(0);
	dispatch_semaphore_t published = dispatch_semaphore_create(0);
	__block atomic_int publishes = 0;
	__block geq_config last;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		const int n = atomic_fetch_add(&publishes, 1) + 1;
		last = *c;
		if (n == 1) {
			/* Hold the publisher queue so later calls pile up. */
			dispatch_semaphore_signal(entered);
			dispatch_semaphore_wait(release, timeoutIn(10));
		}
		dispatch_semaphore_signal(published);
		return YES;
	}];

	__block int completions = 0;
	void (^completion)(BOOL) = ^(BOOL ok) {
		(void)ok;
		completions++;
	};

	/* Call 1 starts and blocks inside the hook. */
	[TMBPublisher publishForCurrentOutputAsync:completion];
	CHECK(dispatch_semaphore_wait(entered, timeoutIn(5)) == 0);

	/* Calls 2..20 arrive while it runs, the route changing in between. */
	for (int i = 2; i <= 20; i++) {
		[lock lock];
		current = (i == 20) ? latest : middle;
		[lock unlock];
		[TMBPublisher publishForCurrentOutputAsync:completion];
	}

	dispatch_semaphore_signal(release);
	CHECK(dispatch_semaphore_wait(published, timeoutIn(5)) == 0);
	CHECK(dispatch_semaphore_wait(published, timeoutIn(5)) == 0);
	[TMBPublisher waitForPendingPublishesForTesting];

	CHECK(atomic_load(&publishes) == 2);
	/* The second publish read the route when it ran: the latest one. */
	CHECK(last.enabled == 1);
	CHECK(last.eq.count == 4);

	/* Absorbed calls' completions are dropped: one per publish. */
	CHECK(runMainUntil(
	        ^BOOL {
		        return completions == 2;
	        },
	        5.0));
	/* Every completion was queued on main before the barrier above returned;
	 * a marker queued now runs after all of them (the main queue is FIFO). */
	__block BOOL drained = NO;
	dispatch_async(dispatch_get_main_queue(), ^{
		drained = YES;
	});
	CHECK(runMainUntil(
	        ^BOOL {
		        return drained;
	        },
	        5.0));
	CHECK(completions == 2);
	tearDownSuite();
}

int main(void)
{
	@autoreleasepool {
		RUN(testOutputFromPortStrings);
		RUN(testOutputTruncatesUtf8Safely);
		RUN(testResolveSpeakerDefaultIsDisabled);
		RUN(testResolveBluetoothWithCorrectionAndSound);
		RUN(testResolveOverBudgetDropsSound);
		RUN(testPublishForOutputUsesHook);
		RUN(testPublishUsesActiveHeadphones);
		RUN(testCurrentCallRoutesAreSkipped);
		RUN(testPublishForCurrentOutputCoalesces);
		RUN(testPublishForCurrentOutputBlocking);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
