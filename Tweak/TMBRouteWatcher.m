#import "TMBRouteWatcher.h"

#import <os/log.h>

#import "../Shared/TMBPublisher.h"
#ifndef TMB_TESTING
#import "../Shared/TMBOutputs.h"
#endif

static os_log_t TMBWatcherLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "routewatcher");
	});
	return log;
}

@implementation TMBRouteWatcher

+ (BOOL)recordSeenOutput:(TMBOutput *)output store:(TMBStore *)store
{
	if (!output) return NO;
	/* Raw and normalised ids side by side: lets a device test confirm that a
	 * headset's A2DP, HFP and LE UIDs map to one profile id. */
	os_log_debug(TMBWatcherLog(), "output port=%{public}@ uid=%{private}@ id=%{private}@",
	             output.portType, output.rawUid, output.deviceId);
	if (output.isCallRoute) return NO;

	if (![store recordSeenDeviceId:output.deviceId kind:output.kind name:output.displayName])
		return NO;
	os_log(TMBWatcherLog(), "new device %{private}@ (kind %d)", output.displayName,
	       (int)output.kind);
	return YES;
}

+ (void)handleOutput:(TMBOutput *)output
                 store:(TMBStore *)store
        posterProvider:(TMBPosterProvider)posterProvider
{
	const BOOL isNew = [self recordSeenOutput:output store:store];
	if (!output || output.isCallRoute) return;

#ifdef TIMBRE_NO_AUTOEQ_SEARCH
	/* AUTOEQ_SEARCH=0: nothing is offered and no poster exists. */
	(void)isNew, (void)posterProvider;
#else
	/* Once per device id ever: recordSeenDeviceId: said YES only now, after
	 * its write stuck. The notifier calls the provider only once its own
	 * checks pass, so the live poster (the private API) starts only for an
	 * offer that will be made. */
	if (isNew)
		[TMBNewDeviceNotifier
		        offerCorrectionForOutput:output
		                           store:store
		                  posterProvider:posterProvider ?: ^id<TMBNotificationPosting> {
			                  return [TMBLiveNotificationPoster shared];
		                  }];
#endif

	[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
		if (!ok)
			os_log_error(TMBWatcherLog(),
			             "publish after route change failed for %{private}@",
			             output.deviceId);
	}];
}

#ifdef TMB_TESTING
/* Host tests build without TMBOutputs (AVAudioSession): no wiring. */
+ (void)start
{
}
#else
+ (void)start
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		dispatch_queue_t queue =
		        dispatch_queue_create("com.timbreeq.routewatcher", DISPATCH_QUEUE_SERIAL);
		NSOperationQueue *opQueue = [[NSOperationQueue alloc] init];
		opQueue.name = @"com.timbreeq.routewatcher";
		opQueue.maxConcurrentOperationCount = 1;
		opQueue.underlyingQueue = queue;

		void (^handler)(NSNotification *) = ^(NSNotification *note) {
			(void)note;
			[self handleOutput:[TMBOutputs currentOutput]
			                 store:TMBStore.shared
			        posterProvider:nil];
		};
		NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
		[center addObserverForName:@"AVAudioSessionRouteChangeNotification"
		                    object:nil
		                     queue:opQueue
		                usingBlock:handler];
		[center addObserverForName:@"AVAudioSessionMediaServicesWereResetNotification"
		                    object:nil
		                     queue:opQueue
		                usingBlock:handler];

		dispatch_async(queue, ^{
			/* Creates AVAudioSession's sharedInstance so notifications are
			 * delivered at all; the boot publish is unconditional. */
			TMBOutput *current = [TMBOutputs currentOutput];
			[self recordSeenOutput:current store:TMBStore.shared];
			[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
				if (!ok) os_log_error(TMBWatcherLog(), "boot publish failed");
			}];
		});
	});
}
#endif

@end
