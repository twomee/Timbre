/*
 * GEQPrefsBridge - turns the user's saved preferences into the packed settings
 * word and publishes it through notifyd. Used by:
 *   - the Settings pane, after every change
 *   - SpringBoard, once at launch (notifyd state is lost on reboot)
 *   - the daemons, as a best-effort fallback (usually sandbox-denied)
 */
#import <Foundation/Foundation.h>

#include "geq_settings.h"

NS_ASSUME_NONNULL_BEGIN

/* Preference keys. Single source of truth shared with Root.plist. */
extern NSString *const GEQKeyEnabled;
extern NSString *const GEQKeyAutoPreamp;
extern NSString *const GEQKeyPreamp;
extern NSString *const GEQKeyTarget;
extern NSString *const GEQKeyAudiomxd;
extern NSString *const GEQKeyMediaserverd;
extern NSString *const GEQKeyVerbose;
NSString *GEQKeyForBand(int band);

@interface GEQPrefsBridge : NSObject

/* Reads the preference domain. Missing keys take factory defaults. */
+ (geq_settings)readSettings;

/* Writes the gains of a preset (or all zeros) into the preference domain. */
+ (void)writeBandGains:(const int *)gains;

/* Packs and publishes. Returns NO (and logs) if notifyd refused. */
+ (BOOL)publishSettings:(geq_settings)settings;

/* readSettings + publishSettings. */
+ (BOOL)publishFromPreferences;

@end

NS_ASSUME_NONNULL_END
