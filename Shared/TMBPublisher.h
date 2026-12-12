/*
 * TMBPublisher - turns the user's saved preferences into a v2 config
 * (geq_wire.h) and publishes it through notifyd. Used by:
 *   - the Settings pane, after every change and when it opens
 *   - SpringBoard, once at launch (notifyd state is lost on reboot)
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
 * +publishConfig:. NO + os_log on any failure. */
+ (BOOL)publishFromPreferences;

/* Takes the publish lock (publishes without it, logged, if it cannot be
 * taken), reads the current header generation (0 if none), writes the config
 * with generation + 1 and posts GEQ_NOTIFY_V2_CHANGED. NO + os_log on any
 * failure. Exposed for plan 2, which publishes from device profiles. */
+ (BOOL)publishConfig:(const geq_config *)config;

/* Writes the gains of a preset (GEQ_NUM_BANDS values) into the prefs domain.
 * Does not publish. */
+ (void)writeBandGains:(const int *)gains;

@end

NS_ASSUME_NONNULL_END
