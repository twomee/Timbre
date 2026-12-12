/*
 * TMBPublisher - turns the user's saved preferences into a v2 config
 * (geq_wire.h) and publishes it through notifyd. Used by:
 *   - the Settings pane, after every change and when it opens (async)
 *   - SpringBoard, once at launch from a background queue (notifyd state is
 *     lost on reboot)
 *
 * Not realtime code. Publishing takes the cross-process publish lock, so
 * concurrent publishers never interleave their 25 notifyd words.
 */
#import <Foundation/Foundation.h>

#include "geq_wire.h"

NS_ASSUME_NONNULL_BEGIN

/* Preference keys. Single source of truth shared with Root.plist
 * (scripts/gen_root_plist.py). */
extern NSString *const TMBKeyEnabled;
extern NSString *const TMBKeyAutoPreamp;
extern NSString *const TMBKeyPreamp;
extern NSString *const TMBKeyTarget;
extern NSString *const TMBKeyAudiomxd;
extern NSString *const TMBKeyMediaserverd;
extern NSString *const TMBKeyVerbose;
NSString *TMBKeyForBand(int band);

@interface TMBPublisher : NSObject

/* Reads the prefs domain (the 10 band gains, autoPreamp, preamp, enabled,
 * target, daemons, verbose), builds the config and publishes it with
 * +publishConfig:. NO + os_log on any failure. Blocks (publish lock): do not
 * call on the main thread. */
+ (BOOL)publishFromPreferences;

/* Non-blocking, for UI: publishes the prefs on the publisher's serial queue.
 * Coalesced: while a publish is queued and not yet started, further calls
 * are absorbed by it (it reads the prefs when it runs, so it publishes the
 * latest state) and their completions are dropped. `completion` (optional)
 * runs on the main queue with the result of the publish this call queued. */
+ (void)publishFromPreferencesAsync:(nullable void (^)(BOOL ok))completion;

/* Takes the publish lock (waits up to ~2 s; NO if it cannot be taken),
 * writes the config with geq_publish_write (generation + 1) and posts
 * GEQ_NOTIFY_V2_CHANGED. NO + os_log on any failure. Blocks: do not call on
 * the main thread, and never from the publisher's own serial queue (the async
 * publish runs there: calling a blocking method from it would wait on itself
 * and deadlock). Exposed for plan 2, which publishes from device profiles. */
+ (BOOL)publishConfig:(const geq_config *)config;

/* Writes the gains of a preset (GEQ_NUM_BANDS values) into the prefs domain.
 * Does not publish. */
+ (void)writeBandGains:(const int *)gains;

@end

NS_ASSUME_NONNULL_END
