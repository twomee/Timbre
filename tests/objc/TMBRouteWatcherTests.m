/* Host tests for TMBRouteWatcher's event handler (macOS). The notification
 * wiring needs AVAudioSession and is not built here (TMB_TESTING); the
 * publisher runs with its hooks, so nothing touches notifyd or real prefs. */
#import <Foundation/Foundation.h>
#include <unistd.h>

#include "TMBOutput.h"
#include "TMBPublisher.h"
#include "TMBRouteWatcher.h"
#include "TMBStore.h"
#include "check.h"

int g_failures, g_checks;

static void testHandler(void)
{
	NSString *suite = [NSString stringWithFormat:@"com.timbreeq.tests.watcher.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	[TMBPublisher setStoreForTesting:store];

	__block int publishes = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		publishes++;
		return YES;
	}];
	__block TMBOutput *current = nil;
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return current;
	}];

	/* nil route: no record, no publish. */
	[TMBRouteWatcher handleOutput:nil store:store];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK(![defaults objectForKey:@"seen.speaker"]);

	/* A call route is ignored (and never recorded). */
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"u1" name:@"Buds"];
	current = hfp;
	[TMBRouteWatcher handleOutput:hfp store:store];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK(![defaults objectForKey:@"seen.bt.u1"]);

	/* A2DP: recorded as new, one publish. */
	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"u1"
	                                           name:@"Buds"];
	current = a2dp;
	[TMBRouteWatcher handleOutput:a2dp store:store];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 1);
	CHECK([defaults objectForKey:@"seen.bt.u1"] != nil);

	/* The same device again: already seen, still republishes. */
	CHECK(![store recordSeenDeviceId:a2dp.deviceId kind:a2dp.kind name:a2dp.displayName]);
	[TMBRouteWatcher handleOutput:a2dp store:store];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 2);

	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setOutputProviderForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
	[defaults removePersistentDomainForName:suite];
}

/* The boot path records the current output (but never publishes by itself)
 * and skips nil and call routes. */
static void testRecordSeenOutput(void)
{
	NSString *suite =
	        [NSString stringWithFormat:@"com.timbreeq.tests.watcher.boot.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	[TMBPublisher setStoreForTesting:store];
	__block int publishes = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		publishes++;
		return YES;
	}];

	[TMBRouteWatcher recordSeenOutput:nil store:store];
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP"
	                                           uid:@"AA:BB-tsco"
	                                          name:@"Buds"];
	[TMBRouteWatcher recordSeenOutput:hfp store:store];
	CHECK(![defaults objectForKey:@"seen.bt.AA:BB"]);

	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"AA:BB-tacl"
	                                           name:@"Buds"];
	[TMBRouteWatcher recordSeenOutput:a2dp store:store];
	CHECK([defaults objectForKey:@"seen.bt.AA:BB"] != nil);
	CHECK(![store recordSeenDeviceId:a2dp.deviceId kind:a2dp.kind name:@"Buds"]);
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK([a2dp.portType isEqualToString:@"BluetoothA2DPOutput"]);
	CHECK([a2dp.rawUid isEqualToString:@"AA:BB-tacl"]);

	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
	[defaults removePersistentDomainForName:suite];
}

int main(void)
{
	@autoreleasepool {
		RUN(testHandler);
		RUN(testRecordSeenOutput);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
