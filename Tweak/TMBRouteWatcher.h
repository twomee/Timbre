/*
 * TMBRouteWatcher - SpringBoard only. Republishes the EQ when the audio
 * output changes (AirPods connect, headphones unplug) or the audio server
 * restarts. The daemons cannot read prefs or the route themselves, so this is
 * what makes the EQ follow the output.
 *
 * The watcher's work runs on its private serial queue; the publish completions
 * (logging only) arrive on the main queue. No polling, no timers.
 */
#import <Foundation/Foundation.h>

#import "../Shared/TMBOutput.h"
#import "../Shared/TMBStore.h"
#import "TMBNewDeviceNotifier.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBRouteWatcher : NSObject

/* Idempotent (dispatch_once). Observes the route-change and media-services-
 * reset notifications on a private serial queue, records the current output
 * as seen (unless it is a call route) and publishes once unconditionally for the current output (a
 * nil route publishes the speaker profile; call routes are skipped by the publisher) so the daemons
 * have a config after a reboot even if the route is still empty. */
+ (void)start;

/* Records the output in `store` (logs "new device" when it is new) and
 * returns YES when it was new. nil output or a call route: nothing happens
 * (NO). Used by the event handler and by the boot path, which then publishes
 * unconditionally. The boot path never offers a correction: it runs at every
 * respring, so only a route change can be a device's first connection.
 * Exposed for host tests. */
+ (BOOL)recordSeenOutput:(nullable TMBOutput *)output store:(TMBStore *)store;

/* The event handler's body. nil output or a call route: nothing happens.
 * Otherwise records the device in `store`; when it is new (the seen.* write
 * confirmed), offers a correction (TMBNewDeviceNotifier decides). The
 * notifier calls `posterProvider` only when the offer passes every check;
 * nil means the live poster, created only then. The AUTOEQ_SEARCH=0 build
 * never offers and never calls the provider. Then publishes for the current
 * output. Exposed for host tests. */
+ (void)handleOutput:(nullable TMBOutput *)output
                 store:(TMBStore *)store
        posterProvider:(nullable TMBPosterProvider)posterProvider;

@end

NS_ASSUME_NONNULL_END
