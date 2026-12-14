/*
 * TMBStore - the settings store: global prefs, per-device profiles, the
 * custom/user presets and the "seen devices" list, all in the com.timbreeq.prefs
 * domain. The schema is written down in docs/STORE.md (the contract the app
 * follows too); this class is the Objective-C implementation of it.
 *
 * Not realtime code. Decoding is defensive: the domain is plain plist data
 * that an older version, the app, or a human with a text editor may have written, so
 * a wrong type means the key's default and a bad entry is skipped and logged,
 * never fatal. Every write goes through the injected NSUserDefaults.
 */
#import <Foundation/Foundation.h>

#include "geq_device.h"
#include "geq_dsp.h"
#include "geq_profile.h"

NS_ASSUME_NONNULL_BEGIN

/* A device profile resolved from the store, defaults applied. `enabled` is
 * the output's own; soundPresetId and correction are the active headphones'
 * (see headphonesForDeviceId:), or the profile's own keys for Default. */
@interface TMBProfile : NSObject
@property(nonatomic, readonly, copy) NSString *deviceId;
/* The active headphones entry the Sound and Correction came from; nil for
 * Default (no active id, or one that names no well-formed entry). */
@property(nonatomic, readonly, copy, nullable) NSString *headphonesId;
@property(nonatomic, readonly) BOOL enabled;
@property(nonatomic, readonly, copy, nullable) NSString *soundPresetId;
@property(nonatomic, readonly) BOOL hasCorrection;
/* Valid when hasCorrection; preamp_db is the correction's preamp. */
@property(nonatomic, readonly) geq_filter_set correction;
@end

/* Caps on free text, in UTF-16 units (NSString length): a preset's name, and a
 * correction's source, model and rig. Setters trim, then cut at a character
 * boundary; the app's text fields use the same numbers. */
enum {
	TMBMaxPresetNameLength = 64,
	TMBMaxCorrectionTextLength = 128,
};

@interface TMBStore : NSObject

/* Thread safety: none. Updates are unlocked read-modify-writes, so the single
 * writer must call the store from one queue (the app: one actor or the main
 * queue). Writers decode like readers, so out-of-range or malformed filters
 * are clamped or dropped without telling the caller; read the stored dicts
 * back (userPresets, correctionDictForDeviceId:) to see what was kept. */

/* The id of a built-in preset from its geq_presets name ("Bass Boost" ->
 * "builtin.bass-boost"). The single place the slug rule lives. */
+ (NSString *)builtinPresetIdForName:(const char *)name;

/* The id of a device's own Custom preset: "user.custom.<deviceId>" for
 * Default (a nil or empty hpId), "user.custom.<deviceId>/<hpId>" for a
 * headphones entry. The single place the shape is built. Never parse or
 * prefix-match a Custom id (a device id may contain "/"): enumerate the
 * entries and build each id with this method. */
+ (NSString *)customPresetIdForDeviceId:(NSString *)deviceId headphonesId:(nullable NSString *)hpId;

/* The name shown for a Sound: the one rule TimbreKit's SoundNaming mirrors. `name`
 * is the stored name of the preset with this id, or nil when there is none.
 * A blank stored name reads "Untitled"; a missing Custom preset (any
 * "user.custom." id, a headphones entry's included) reads "Custom" (the next
 * edit re-creates it); any other missing id (nil included) plays flat and
 * reads "Missing preset". */
+ (NSString *)soundNameForPresetId:(nullable NSString *)presetId
                        storedName:(nullable NSString *)name;

/* Tests inject a private suite. */
/* A nil `defaults` gives a store that reads defaults and ignores writes.
 * Caveat for such a nil-suite store (the domain failed to open): nothing is
 * persisted, so recordSeenDeviceId: returns NO on every call (nothing is
 * remembered, so nothing may count as a first sighting) and
 * addUserPresetNamed:filters: still returns an id
 * although nothing was stored under it. */
- (instancetype)initWithDefaults:(nullable NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/* The com.timbreeq.prefs suite. If the suite cannot be opened (logged), the
 * store reads defaults and ignores writes; it never touches another domain. */
+ (instancetype)shared;

/* Resolved profile: the one place the active headphones are resolved, so the
 * publisher, SpringBoard and the app all follow them. An absent or corrupt
 * key takes its default: enabled = (kind != GEQ_DEVICE_SPEAKER),
 * soundPresetId = builtin.flat. A stale activeHeadphones resolves Default. An
 * empty deviceId yields the default profile (opaque id "") and nothing is read
 * or written for it. */
- (TMBProfile *)profileForDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;

/* Filters of a built-in or user preset (preamp_db = 0). NO for a nil or
 * unknown id; *out is then left untouched. */
- (BOOL)soundFilters:(geq_filter_set *)out forPresetId:(nullable NSString *)presetId;

/* Writers for the app. An empty deviceId is a no-op.
 * `kind` only decides the defaults of keys the profile does not have yet.
 * `enabled` is the output's; the Sound goes to the active headphones. */
- (void)setProfileEnabled:(BOOL)enabled forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;
- (void)setSoundPresetId:(NSString *)presetId
             forDeviceId:(NSString *)deviceId
                    kind:(geq_device_kind)kind;

#pragma mark - User presets (app)

/* The built-in presets, in geq_presets order: {id, name, filters} like
 * userPresets (Swift cannot read the geq_presets C array itself). */
- (NSArray<NSDictionary *> *)builtinPresets;

/* The decoded entries of presets.user, in stored order: {id, name, filters}.
 * Entries with a malformed id or without a filters array are left out.
 * `filters` are normalized from the decoded filters (what the engine applies):
 * bad ones dropped, values clamped, at most 24. */
- (NSArray<NSDictionary *> *)userPresets;

/* Adds a preset and returns its new id ("user.<uuid>"). nil, and nothing
 * written, when the name is empty after trimming or the filters decode to no
 * filter. The stored filters are the decoded (clamped, validated) ones. Names
 * here and in the two setters below are trimmed and capped at
 * TMBMaxPresetNameLength. */
- (nullable NSString *)addUserPresetNamed:(NSString *)name
                                  filters:(NSArray<NSDictionary *> *)filters;
/* NO when the id is not a stored user preset or the name is blank. */
- (BOOL)renameUserPreset:(NSString *)presetId to:(NSString *)name;
/* Replaces the filters of the user preset `presetId`, or adds it (named
 * `name`, trimmed) when there is none: how the app saves an edited Sound,
 * e.g. the device's "user.custom.<deviceId>" preset. An existing entry keeps
 * its name. An empty `filters` array stores a flat preset. NO, and nothing
 * written, for a built-in or malformed id, a blank name for a new entry,
 * non-empty filters that decode to nothing, or a presets.user value that is
 * not an array. */
- (BOOL)setUserPresetFilters:(NSArray<NSDictionary *> *)filters
                 forPresetId:(NSString *)presetId
                   nameIfNew:(NSString *)name;
/* Removes the preset. Every profile and headphones entry that used it loses
 * that key and so falls back to Flat. NO when the id is not a stored user
 * preset. */
- (BOOL)deleteUserPreset:(NSString *)presetId;

/* The filter dicts of a built-in (ten PK dicts at the ISO bands) or a user
 * preset (its decoded filters, normalized as above). nil for a nil or unknown id. */
- (nullable NSArray<NSDictionary *> *)filterDictsForPresetId:(nullable NSString *)presetId;

#pragma mark - Corrections (app)

/* Stores `correction` (source, model, rig, fetchedAt, preampDb, filters) as the
 * correction of the device's active headphones; nil clears it. Source, model and rig are trimmed
 * and capped at TMBMaxCorrectionTextLength. A correction whose filters decode to nothing is refused
 * (logged) and the stored one is kept. An empty deviceId is a no-op. */
- (void)setCorrection:(nullable NSDictionary *)correction
          forDeviceId:(NSString *)deviceId
                 kind:(geq_device_kind)kind;
/* The active headphones' correction as the engine reads it (typed fields,
 * normalized filters, clamped preampDb), or nil when there is no usable one. */
- (nullable NSDictionary *)correctionDictForDeviceId:(NSString *)deviceId;

#pragma mark - Headphones (app)

/* Several named headphones on one output (an analog plug reports no identity,
 * so the user picks which is plugged in). "Default" is the profile's own keys
 * and is not an entry. Names are trimmed and capped at TMBMaxPresetNameLength.
 * Malformed entries are skipped by readers and kept as stored by writers. */

/* The well-formed entries, in stored order, as {id, name}; without Default. */
- (NSArray<NSDictionary *> *)headphonesForDeviceId:(NSString *)deviceId;
/* The active entry's id; nil for Default or a stale id. */
- (nullable NSString *)activeHeadphonesIdForDeviceId:(NSString *)deviceId;
/* Adds an entry ("hp.<uuid>", Flat, no correction) and makes it active. nil,
 * and nothing written, for a blank name or an empty deviceId. */
- (nullable NSString *)addHeadphonesNamed:(NSString *)name
                              forDeviceId:(NSString *)deviceId
                                     kind:(geq_device_kind)kind;
/* NO for a blank name, an empty deviceId or an unknown id. */
- (BOOL)renameHeadphones:(NSString *)hpId to:(NSString *)name forDeviceId:(NSString *)deviceId;
/* Removes the entry and its Custom preset. If it was active, Default becomes
 * active. NO for an empty deviceId or an unknown id. */
- (BOOL)deleteHeadphones:(NSString *)hpId forDeviceId:(NSString *)deviceId;
/* nil selects Default (never creates a profile). NO for an empty deviceId or
 * an id that names no well-formed entry; nothing is written then. */
- (BOOL)setActiveHeadphones:(nullable NSString *)hpId
                forDeviceId:(NSString *)deviceId
                       kind:(geq_device_kind)kind;

#pragma mark - Remembered outputs (app)

/* Devices SpringBoard has seen, as {deviceId, kind, displayName, lastSeen},
 * newest first. A device the user forgot stays out until it is seen again
 * after it was hidden. */
- (NSArray<NSDictionary *> *)seenDevices;
/* Removes profile.<id> (its headphones included), deletes the headphones'
 * Custom presets (Default's stays for when it returns) and hides the device
 * (hiddenDevices[<id>] = now).
 * The app cannot delete seen.*, which belongs to SpringBoard. */
- (void)forgetDeviceId:(NSString *)deviceId;

#pragma mark - Globals (app)

/* Each setter stores its value clamped to the range in docs/STORE.md. A
 * non-finite preamp is refused. The app is the single writer of every global,
 * the master `enabled` included (its switch and its Home Screen quick actions). */
- (void)setMasterEnabled:(BOOL)enabled;
- (void)setAutoPreamp:(BOOL)autoPreamp;
- (void)setPreamp:(double)preampDb;
- (void)setTarget:(NSInteger)target;
- (void)setAudiomxd:(BOOL)on;
- (void)setMediaserverd:(BOOL)on;
- (void)setVerbose:(BOOL)on;

/* offerCorrectionForNewDevices (YES when absent or not a bool): whether
 * SpringBoard offers a correction (a local notification) the first time it
 * sees an output. SpringBoard only reads it; the app is its only writer. */
- (BOOL)offerCorrectionForNewDevices;
- (void)setOfferCorrectionForNewDevices:(BOOL)on;

/* Records that a device was seen. Writes only seen.<deviceId> (SpringBoard
 * must never touch anything else). YES if the device was new and the record
 * reads back (so a failed write never counts as a first sighting). An empty
 * deviceId is a no-op returning NO. */
- (BOOL)recordSeenDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind name:(NSString *)name;

/* Global fields of a geq_profile_input, defaults applied and clamped.
 * profile_enabled = 1 (the caller ANDs in the device's own switch);
 * correction and sound are NULL (the caller points them at its layers). */
- (geq_profile_input)globalInput;

@end

NS_ASSUME_NONNULL_END
