/*
 * TMBPublisher - resolves the current output's profile (global settings +
 * that device's correction and sound layers, see TMBStore and geq_profile.h)
 * into a v2 config (geq_wire.h) and publishes it through notifyd. Used by:
 *   - the app, after every edit and on a Home Screen quick action (async)
 *   - SpringBoard, at launch (notifyd state is lost on reboot) and on every
 *     route change / media-services reset, via TMBRouteWatcher
 *
 * Not realtime code. Publishing takes the cross-process publish lock, so
 * concurrent publishers never interleave their 25 notifyd words.
 */
#import <Foundation/Foundation.h>

#import "TMBOutput.h"
#import "TMBStore.h"

#include "geq_profile.h"
#include "geq_wire.h"

NS_ASSUME_NONNULL_BEGIN

/* Preference keys (docs/STORE.md). */
extern NSString *const TMBKeyEnabled;
extern NSString *const TMBKeyAutoPreamp;
extern NSString *const TMBKeyPreamp;
extern NSString *const TMBKeyTarget;
extern NSString *const TMBKeyAudiomxd;
extern NSString *const TMBKeyMediaserverd;
extern NSString *const TMBKeyVerbose;

@interface TMBPublisher : NSObject

/* Resolves `output`'s profile from TMBStore.shared and publishes it with
 * +publishConfig:. A nil output publishes the speaker profile. NO + os_log
 * on any failure. Blocks (publish lock): never on the main thread, never on
 * the publisher's own queue. */
+ (BOOL)publishForOutput:(nullable TMBOutput *)output;

/* Non-blocking: publishes the current output's profile on the publisher's
 * serial queue. Coalesced: while a publish is queued and not yet started,
 * further calls are absorbed by it (it reads the current output and the
 * store when it runs, so the last route and the latest settings win) and
 * their completions are dropped. If the current output is a call route
 * (BluetoothHFP, Receiver) nothing is published (logged at debug) and the
 * result is YES: a call never switches the playback EQ. `completion`
 * (optional) runs on the main queue with the result of the publish this call
 * queued. */
+ (void)publishForCurrentOutputAsync:(nullable void (^)(BOOL ok))completion;

/* Blocking: publishes the current output's profile now, on the calling
 * thread, reading the route and the store as they are. A call route publishes
 * nothing and returns YES, as the async path. For a cold Home Screen quick
 * action, which must reach the daemons before any UI is built: the caller
 * runs it on a background queue and waits with its own bound. It never uses
 * the main queue, so the main thread may wait for it. Same rules as
 * publishForOutput: never on the main thread, never on the publisher's queue. */
+ (BOOL)publishForCurrentOutput;

/* publishForOutput: has no call-route skip: it publishes whatever output it
 * is given. */

/* The config publishForOutput: would send, without publishing. A nil output
 * resolves the speaker profile. An unknown sound preset id means no sound
 * layer (logged once per process, not once per id); SOUND_DROPPED (logged)
 * when correction + sound exceed the 24-filter budget and the correction is
 * sent alone. A NULL `out` is a programmer error: logged, nothing written,
 * and GEQ_PROFILE_OK returned (the enum has no error value). A nil store
 * resolves a disabled default config. Any thread. */
+ (geq_profile_status)resolveConfig:(geq_config *)out
                          forOutput:(nullable TMBOutput *)output
                              store:(TMBStore *)store;

/* Takes the publish lock (waits up to ~2 s; NO if it cannot be taken),
 * writes the config with geq_publish_write (generation + 1) and posts
 * GEQ_NOTIFY_V2_CHANGED. NO + os_log on any failure. Blocks: do not call on
 * the main thread, and never from the publisher's own serial queue (the async
 * publish runs there: calling a blocking method from it would wait on itself
 * and deadlock). */
+ (BOOL)publishConfig:(const geq_config *)config;

#ifdef TMB_TESTING
/* Host-test hooks; not compiled into the tweak. nil restores the default. */
/* Replaces the current-output lookup (default under TMB_TESTING: nil). */
+ (void)setOutputProviderForTesting:(TMBOutput *_Nullable (^_Nullable)(void))provider;
/* Replaces +publishConfig:'s notifyd write entirely (still runs on the
 * publisher queue), so tests never touch notifyd or the publish lock. */
+ (void)setPublishHookForTesting:(BOOL (^_Nullable)(const geq_config *config))hook;
/* Replaces TMBStore.shared (which would read the real prefs domain). */
+ (void)setStoreForTesting:(nullable TMBStore *)store;
/* Returns once every publish queued so far has finished. */
+ (void)waitForPendingPublishesForTesting;
#endif

@end

NS_ASSUME_NONNULL_END
