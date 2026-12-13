/*
 * TMBStore - the settings store: global prefs, per-device profiles, the
 * custom/user presets and the "seen devices" list, all in the com.timbreeq.prefs
 * domain. The schema is written down in docs/STORE.md (the contract the app
 * follows too); this class is the Objective-C implementation of it.
 *
 * Not realtime code. Decoding is defensive: the domain is plain plist data
 * that the pane, the app, or a human with a text editor may have written, so
 * a wrong type means the key's default and a bad entry is skipped and logged,
 * never fatal. Every write goes through the injected NSUserDefaults.
 */
#import <Foundation/Foundation.h>

#include "geq_device.h"
#include "geq_dsp.h"
#include "geq_profile.h"

NS_ASSUME_NONNULL_BEGIN

/* A device profile resolved from the store, defaults applied. */
@interface TMBProfile : NSObject
@property(nonatomic, readonly, copy) NSString *deviceId;
@property(nonatomic, readonly) BOOL enabled;
@property(nonatomic, readonly, copy, nullable) NSString *soundPresetId;
@property(nonatomic, readonly) BOOL hasCorrection;
/* Valid when hasCorrection; preamp_db is the correction's preamp. */
@property(nonatomic, readonly) geq_filter_set correction;
@end

@interface TMBStore : NSObject

/* The id of a built-in preset from its geq_presets name ("Bass Boost" ->
 * "builtin.bass-boost"). The single place the slug rule lives. */
+ (NSString *)builtinPresetIdForName:(const char *)name;

/* Tests inject a private suite. */
/* A nil `defaults` gives a store that reads defaults and ignores writes.
 * Caveat for such a nil-suite store (the domain failed to open): nothing is
 * persisted, so recordSeenDeviceId: returns YES on every call (the device is
 * never remembered) and saveCustomBands:forDeviceId: still returns the preset
 * id although nothing was stored under it. */
- (instancetype)initWithDefaults:(nullable NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/* The com.timbreeq.prefs suite. If the suite cannot be opened (logged), the
 * store reads defaults and ignores writes; it never touches another domain. */
+ (instancetype)shared;

/* Resolved profile. An absent or corrupt key takes its default: enabled =
 * (kind != GEQ_DEVICE_SPEAKER), soundPresetId = newDeviceDefaultPresetId. An
 * empty deviceId yields the default profile (opaque id "") and nothing is read
 * or written for it. */
- (TMBProfile *)profileForDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;

/* Filters of a built-in or user preset (preamp_db = 0). NO for a nil or
 * unknown id; *out is then left untouched. */
- (BOOL)soundFilters:(geq_filter_set *)out forPresetId:(nullable NSString *)presetId;

/* Writers for the pane and the app. An empty deviceId is a no-op. `kind` only
 * decides the defaults of keys the profile does not have yet. */
- (void)setProfileEnabled:(BOOL)enabled forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;
- (void)setSoundPresetId:(NSString *)presetId
             forDeviceId:(NSString *)deviceId
                    kind:(geq_device_kind)kind;

/* Upserts the user preset "user.custom.<deviceId>" named "Custom" holding the
 * GEQ_NUM_BANDS gains (clamped to -12..+12) as 10 PK filters, and returns its
 * id. Returns nil for an empty deviceId or NULL gains. */
- (nullable NSString *)saveCustomBands:(nullable const int *)gains forDeviceId:(NSString *)deviceId;

/* YES only when the preset is exactly the 10 ISO peaks (frequencies within
 * 0.5 Hz, GEQ_BAND_Q): the built-ins and saveCustomBands presets. Gains are
 * rounded to whole dB. */
- (BOOL)tenBandGains:(int *)gains forPresetId:(nullable NSString *)presetId;

/* Records that a device was seen. Writes only seen.<deviceId> (SpringBoard
 * must never touch anything else). YES if the device was new. An empty
 * deviceId is a no-op returning NO. */
- (BOOL)recordSeenDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind name:(NSString *)name;

/* Global fields of a geq_profile_input, defaults applied and clamped.
 * profile_enabled = 1 (the caller ANDs in the device's own switch);
 * correction and sound are NULL (the caller points them at its layers). */
- (geq_profile_input)globalInput;

@end

NS_ASSUME_NONNULL_END
