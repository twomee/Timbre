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

+ (void)handleOutput:(TMBOutput *)output store:(TMBStore *)store
{
	if (!output || output.isCallRoute) return;

	if ([store recordSeenDeviceId:output.deviceId kind:output.kind name:output.displayName])
		os_log(TMBWatcherLog(), "new device %{private}@ (kind %d)", output.displayName,
		       (int)output.kind);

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
			[self handleOutput:[TMBOutputs currentOutput] store:TMBStore.shared];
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
			(void)[TMBOutputs currentOutput];
			[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
				if (!ok) os_log_error(TMBWatcherLog(), "boot publish failed");
			}];
		});
	});
}
#endif

@end
