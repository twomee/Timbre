/*
 * TMBRouteWatcher - SpringBoard only. Republishes the EQ when the audio
 * output changes (AirPods connect, headphones unplug) or the audio server
 * restarts. The daemons cannot read prefs or the route themselves, so this is
 * what makes the EQ follow the output.
 *
 * Never runs on the main queue; no polling, no timers.
 */
#import <Foundation/Foundation.h>

#import "../Shared/TMBOutput.h"
#import "../Shared/TMBStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBRouteWatcher : NSObject

/* Idempotent (dispatch_once). Observes the route-change and media-services-
 * reset notifications on a private serial queue, and publishes once
 * unconditionally for the current output (a nil route publishes the speaker
 * profile; call routes are skipped by the publisher) so the daemons have a
 * config after a reboot even if the route is still empty. */
+ (void)start;

/* The event handler's body. nil output or a call route: nothing happens.
 * Otherwise records the device in `store` (logs "new device" when it is new)
 * and publishes for the current output. Exposed for host tests. */
+ (void)handleOutput:(nullable TMBOutput *)output store:(TMBStore *)store;

@end

NS_ASSUME_NONNULL_END
