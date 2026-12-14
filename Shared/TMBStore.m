#import "TMBStore.h"

#import <os/log.h>

#include <math.h>
#include <string.h>

#include "geq_publish.h"
#include "geq_settings.h"

/* Key names. docs/STORE.md is the written contract. */
static NSString *const kEnabled = @"enabled";
static NSString *const kAutoPreamp = @"autoPreamp";
static NSString *const kPreamp = @"preamp";
static NSString *const kTarget = @"target";
static NSString *const kAudiomxd = @"audiomxd";
static NSString *const kMediaserverd = @"mediaserverd";
static NSString *const kVerbose = @"verbose";
static NSString *const kOfferCorrection = @"offerCorrectionForNewDevices";
static NSString *const kProfilePrefix = @"profile.";
static NSString *const kSeenPrefix = @"seen.";
static NSString *const kUserPresets = @"presets.user";
static NSString *const kHiddenDevices = @"hiddenDevices";
static NSString *const kSoundPresetId = @"soundPresetId";
static NSString *const kCorrection = @"correction";
static NSString *const kHeadphones = @"headphones";
static NSString *const kActiveHeadphones = @"activeHeadphones";
static NSString *const kHeadphonesPrefix = @"hp.";

static NSString *const kBuiltinPrefix = @"builtin.";
static NSString *const kUserPrefix = @"user.";
static NSString *const kCustomPrefix = @"user.custom.";
static NSString *const kDefaultPresetId = @"builtin.flat";

/* Value ranges of a decoded filter are the GEQ_* limits of geq_dsp.h, shared
 * with the wire format and the chain, so what the store accepts is exactly
 * what can be published. */
/* Manual preamp range (geq_profile.h). */
#define TMB_MANUAL_PREAMP_MIN (-24.0)
#define TMB_MANUAL_PREAMP_MAX 6.0

static os_log_t TMBStoreLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "store");
	});
	return log;
}

#pragma mark - typed reads (a wrong type is "absent")

static NSNumber *TMBNumber(id value)
{
	return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

static NSString *TMBString(id value)
{
	return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSDictionary *TMBDict(id value)
{
	return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSArray *TMBArray(id value)
{
	return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static BOOL TMBBoolFrom(id value, BOOL fallback)
{
	NSNumber *n = TMBNumber(value);
	return n ? n.boolValue : fallback;
}

/* NaN and infinities are rejected (nil) rather than clamped. */
static NSNumber *TMBFiniteNumber(id value)
{
	NSNumber *n = TMBNumber(value);
	return (n && isfinite(n.doubleValue)) ? n : nil;
}

static double TMBClamp(double v, double lo, double hi)
{
	return v < lo ? lo : (v > hi ? hi : v);
}

#pragma mark - headphones (decoding)

/* The id of a well-formed headphones entry: a dict with an "hp.<x>" id and a
 * string name. nil for anything else. */
static NSString *TMBHeadphonesEntryId(id entry)
{
	NSDictionary *d = TMBDict(entry);
	NSString *hpId = TMBString(d[@"id"]);
	if (![hpId hasPrefix:kHeadphonesPrefix] || hpId.length <= kHeadphonesPrefix.length)
		return nil;
	return TMBString(d[@"name"]) ? hpId : nil;
}

/* Index of the first well-formed entry with this id in a raw stored list (a
 * later duplicate is malformed); NSNotFound when there is none. */
static NSUInteger TMBHeadphonesIndex(NSArray *list, NSString *hpId)
{
	if (hpId.length == 0) return NSNotFound;
	for (NSUInteger i = 0; i < list.count; i++)
		if ([TMBHeadphonesEntryId(list[i]) isEqualToString:hpId]) return i;
	return NSNotFound;
}

/* The well-formed entries of a stored profile, in stored order, the first of
 * each id only. Logs once per decode if anything was skipped. */
static NSArray<NSDictionary *> *TMBDecodeHeadphones(NSDictionary *profile, NSString *deviceId)
{
	id raw = profile[kHeadphones];
	if (!raw) return @[];
	NSArray *list = TMBArray(raw);
	if (!list) {
		os_log_error(TMBStoreLog(),
		             "profile.%{private}@: headphones is not an array; ignored", deviceId);
		return @[];
	}
	NSMutableArray *out = [NSMutableArray arrayWithCapacity:list.count];
	NSMutableSet *seen = [NSMutableSet set];
	NSUInteger bad = 0;
	for (id entry in list) {
		NSString *hpId = TMBHeadphonesEntryId(entry);
		if (!hpId || [seen containsObject:hpId]) {
			bad++;
			continue;
		}
		[seen addObject:hpId];
		[out addObject:entry];
	}
	if (bad)
		os_log_error(TMBStoreLog(),
		             "profile.%{private}@: skipped %lu malformed headphones entries",
		             deviceId, (unsigned long)bad);
	return out;
}

/* The entry `activeHeadphones` names; nil for Default (absent, wrong type, or
 * stale). Found with TMBHeadphonesIndex, as the setters find it, so the entry
 * the publisher plays is always the entry the setters write. */
static NSDictionary *TMBActiveHeadphonesEntry(NSDictionary *profile)
{
	NSArray *list = TMBArray(profile[kHeadphones]);
	const NSUInteger i = TMBHeadphonesIndex(list, TMBString(profile[kActiveHeadphones]));
	return i == NSNotFound ? nil : list[i];
}

/* What a log line names: the profile, or the headphones entry inside it. */
static NSString *TMBSourceLabel(NSString *deviceId, NSDictionary *entry)
{
	NSString *label = [kProfilePrefix stringByAppendingString:deviceId];
	return entry ? [label stringByAppendingFormat:@" headphones %@", entry[@"id"]] : label;
}

#pragma mark - filters

static NSArray<NSString *> *TMBTypeNames(void)
{
	/* Index = geq_filter_type. */
	return @[ @"PK", @"LSC", @"HSC", @"LP", @"HP" ];
}

/* One filter dict -> *out. NO if it is malformed. A disabled filter is not an
 * error: *disabled is set and NO returned. */
static BOOL TMBDecodeFilter(id entry, geq_filter *out, BOOL *disabled)
{
	*disabled = NO;
	NSDictionary *d = TMBDict(entry);
	if (!d) return NO;

	NSString *typeName = TMBString(d[@"type"]);
	NSNumber *freq = TMBFiniteNumber(d[@"freq"]);
	if (!typeName || !freq) return NO;
	const NSUInteger type = [TMBTypeNames() indexOfObject:typeName];
	if (type == NSNotFound) return NO;

	/* Present but not a (finite) number is malformed; absent takes the default. */
	id gainValue = d[@"gain"], qValue = d[@"q"];
	NSNumber *gain = TMBFiniteNumber(gainValue);
	NSNumber *q = TMBFiniteNumber(qValue);
	if ((gainValue && !gain) || (qValue && !q)) return NO;

	id enabledValue = d[@"enabled"];
	if (enabledValue && !TMBNumber(enabledValue)) return NO;
	if (!TMBBoolFrom(enabledValue, YES)) {
		*disabled = YES;
		return NO;
	}

	out->type = (geq_filter_type)type;
	out->freq_hz = TMBClamp(freq.doubleValue, GEQ_FREQ_MIN_HZ, GEQ_FREQ_MAX_HZ);
	out->gain_db =
	        gain ? TMBClamp(gain.doubleValue, -GEQ_GAIN_LIMIT_DB, GEQ_GAIN_LIMIT_DB) : 0.0;
	out->q = q ? TMBClamp(q.doubleValue, GEQ_Q_MIN, GEQ_Q_MAX) : GEQ_NEUTRAL_Q;
	return YES;
}

/* Decodes an array of filter dicts into `out` (preamp_db = 0). Bad entries are
 * skipped; the list is truncated to GEQ_MAX_FILTERS. Logs once if anything was
 * dropped. */
static void TMBDecodeFilters(NSArray *entries, geq_filter_set *out, NSString *what)
{
	memset(out, 0, sizeof *out);
	NSUInteger bad = 0, truncated = 0;
	for (id entry in entries) {
		geq_filter f;
		BOOL disabled;
		if (!TMBDecodeFilter(entry, &f, &disabled)) {
			if (!disabled) bad++;
			continue;
		}
		if (out->count >= GEQ_MAX_FILTERS) {
			truncated++;
			continue;
		}
		out->filters[out->count++] = f;
	}
	if (bad || truncated)
		os_log_error(TMBStoreLog(),
		             "%{private}@: skipped %lu malformed filter(s), dropped %lu over the "
		             "%d-filter limit",
		             what, (unsigned long)bad, (unsigned long)truncated, GEQ_MAX_FILTERS);
}

static NSDictionary *TMBEncodeFilter(const geq_filter *f)
{
	NSArray<NSString *> *names = TMBTypeNames();
	const NSUInteger t = (NSUInteger)f->type;
	return @{
		@"type" : t < names.count ? names[t] : names[0],
		@"freq" : @(f->freq_hz),
		@"gain" : @(f->gain_db),
		@"q" : @(f->q),
		@"enabled" : @YES,
	};
}

#pragma mark - presets

/* "Bass Boost" -> "builtin.bass-boost". */
static NSString *TMBBuiltinId(const char *name)
{
	NSString *slug = [[[NSString stringWithUTF8String:name] lowercaseString]
	        stringByReplacingOccurrencesOfString:@" "
	                                  withString:@"-"];
	return [kBuiltinPrefix stringByAppendingString:slug];
}

static BOOL TMBBuiltinFilters(NSString *presetId, geq_filter_set *out)
{
	for (int i = 0; i < geq_preset_count; i++) {
		if (![TMBBuiltinId(geq_presets[i].name) isEqualToString:presetId]) continue;
		geq_filters_from_bands(geq_presets[i].gains_db, out);
		return YES;
	}
	return NO;
}

@implementation TMBProfile {
	geq_filter_set _correction;
}

- (instancetype)initWithDeviceId:(NSString *)deviceId
                    headphonesId:(NSString *)headphonesId
                         enabled:(BOOL)enabled
                   soundPresetId:(NSString *)presetId
                   hasCorrection:(BOOL)hasCorrection
                      correction:(const geq_filter_set *)correction
{
	if ((self = [super init])) {
		_deviceId = [deviceId copy];
		_headphonesId = [headphonesId copy];
		_enabled = enabled;
		_soundPresetId = [presetId copy];
		_hasCorrection = hasCorrection;
		memset(&_correction, 0, sizeof _correction);
		if (hasCorrection) _correction = *correction;
	}
	return self;
}

- (geq_filter_set)correction
{
	return _correction;
}

@end

@implementation TMBStore {
	NSUserDefaults *_defaults;
}

+ (NSString *)builtinPresetIdForName:(const char *)name
{
	return TMBBuiltinId(name);
}

+ (NSString *)customPresetIdForDeviceId:(NSString *)deviceId headphonesId:(NSString *)hpId
{
	NSString *base = [kCustomPrefix stringByAppendingString:TMBString(deviceId) ?: @""];
	if (TMBString(hpId).length == 0) return base;
	return [NSString stringWithFormat:@"%@/%@", base, hpId];
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
	if ((self = [super init])) _defaults = defaults;
	return self;
}

+ (instancetype)shared
{
	static TMBStore *store;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@GEQ_PREFS_DOMAIN];
		/* No fallback to another domain: with no suite the store reads
		 * defaults and its writes are no-ops (messages to nil). */
		if (!d)
			os_log_error(TMBStoreLog(), "cannot open defaults suite %{public}s",
			             GEQ_PREFS_DOMAIN);
		store = [[TMBStore alloc] initWithDefaults:d];
	});
	return store;
}

#pragma mark - profiles

- (NSString *)defaultPresetId
{
	return kDefaultPresetId;
}

- (nullable NSDictionary *)storedProfileForDeviceId:(NSString *)deviceId
{
	id raw = [_defaults objectForKey:[kProfilePrefix stringByAppendingString:deviceId]];
	NSDictionary *d = TMBDict(raw);
	if (raw && !d)
		os_log_error(TMBStoreLog(),
		             "profile.%{private}@ is not a dictionary; using defaults", deviceId);
	return d;
}

- (TMBProfile *)profileForDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind
{
	const BOOL defaultEnabled = (kind != GEQ_DEVICE_SPEAKER);
	NSString *defaultPreset = [self defaultPresetId];
	if (deviceId.length == 0)
		return [[TMBProfile alloc] initWithDeviceId:@""
		                               headphonesId:nil
		                                    enabled:defaultEnabled
		                              soundPresetId:defaultPreset
		                              hasCorrection:NO
		                                 correction:NULL];

	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	/* `enabled` is the output's; the Sound and Correction are the active
	 * headphones', or the profile's own keys for Default. */
	const BOOL enabled = TMBBoolFrom(stored[kEnabled], defaultEnabled);
	NSDictionary *active = TMBActiveHeadphonesEntry(stored);
	NSDictionary *source = active ?: stored;
	NSString *label = TMBSourceLabel(deviceId, active);
	NSString *preset = TMBString(source[kSoundPresetId]);
	if (!preset.length) preset = defaultPreset;

	geq_filter_set correction;
	memset(&correction, 0, sizeof correction);
	BOOL hasCorrection = NO;
	NSDictionary *c = TMBDict(source[kCorrection]);
	NSArray *filters = TMBArray(c[@"filters"]);
	if (filters) {
		TMBDecodeFilters(filters, &correction, label);
		/* A correction that decodes to no filter is no correction (its
		 * preamp is ignored too). */
		if (correction.count > 0) {
			NSNumber *preamp = TMBFiniteNumber(c[@"preampDb"]);
			correction.preamp_db =
			        preamp ? TMBClamp(preamp.doubleValue, -GEQ_PREAMP_LIMIT_DB,
			                          GEQ_PREAMP_LIMIT_DB)
			               : 0.0;
			hasCorrection = YES;
		}
	} else if (source[kCorrection]) {
		os_log_error(TMBStoreLog(), "%{private}@: correction is malformed; ignored", label);
	}

	return [[TMBProfile alloc] initWithDeviceId:deviceId
	                               headphonesId:active[@"id"]
	                                    enabled:enabled
	                              soundPresetId:preset
	                              hasCorrection:hasCorrection
	                                 correction:&correction];
}

/* Read-modify-write of one profile dict; a corrupt value is replaced. */
- (void)updateProfileForDeviceId:(NSString *)deviceId
                            kind:(geq_device_kind)kind
                           block:(void (^)(NSMutableDictionary *))block
{
	if (deviceId.length == 0) {
		os_log_error(TMBStoreLog(), "refusing to write a profile for an empty device id");
		return;
	}
	NSMutableDictionary *profile = [[self storedProfileForDeviceId:deviceId] mutableCopy]
	                                       ?: [NSMutableDictionary dictionary];
	/* A new profile starts from the kind's default for `enabled`. */
	if (!profile[kEnabled]) profile[kEnabled] = @(kind != GEQ_DEVICE_SPEAKER);
	block(profile);
	[_defaults setObject:profile forKey:[kProfilePrefix stringByAppendingString:deviceId]];
}

/* Read-modify-write of what the Sound and Correction setters edit: the active
 * headphones entry, or the profile itself for Default. */
- (void)updateActiveHeadphonesForDeviceId:(NSString *)deviceId
                                     kind:(geq_device_kind)kind
                                    block:(void (^)(NSMutableDictionary *))block
{
	[self updateProfileForDeviceId:deviceId
	                          kind:kind
	                         block:^(NSMutableDictionary *p) {
		                         NSArray *list = TMBArray(p[kHeadphones]);
		                         const NSUInteger i = TMBHeadphonesIndex(
		                                 list, TMBString(p[kActiveHeadphones]));
		                         if (i == NSNotFound) {
			                         block(p);
			                         return;
		                         }
		                         NSMutableArray *edited = [list mutableCopy];
		                         NSMutableDictionary *entry = [list[i] mutableCopy];
		                         block(entry);
		                         edited[i] = entry;
		                         p[kHeadphones] = edited;
	                         }];
}

- (void)setProfileEnabled:(BOOL)enabled forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind
{
	[self updateProfileForDeviceId:deviceId
	                          kind:kind
	                         block:^(NSMutableDictionary *p) {
		                         p[kEnabled] = @(enabled);
	                         }];
}

- (void)setSoundPresetId:(NSString *)presetId
             forDeviceId:(NSString *)deviceId
                    kind:(geq_device_kind)kind
{
	if (presetId.length == 0) return;
	[self updateActiveHeadphonesForDeviceId:deviceId
	                                   kind:kind
	                                  block:^(NSMutableDictionary *p) {
		                                  p[kSoundPresetId] = presetId;
	                                  }];
}

#pragma mark - presets

/* Decodes the user preset with this id; NO if absent or malformed. */
- (BOOL)userFilters:(geq_filter_set *)out forPresetId:(NSString *)presetId
{
	if (![presetId hasPrefix:kUserPrefix]) return NO;
	id raw = [_defaults objectForKey:kUserPresets];
	NSArray *list = TMBArray(raw);
	if (raw && !list)
		os_log_error(TMBStoreLog(), "%{public}@ is not an array; ignored", kUserPresets);

	for (id entry in list) {
		NSDictionary *d = TMBDict(entry);
		NSString *entryId = TMBString(d[@"id"]);
		if (![entryId isEqualToString:presetId]) continue;
		NSArray *filters = TMBArray(d[@"filters"]);
		if (!filters) {
			os_log_error(TMBStoreLog(),
			             "user preset %{private}@ has no filters list; skipped",
			             presetId);
			return NO;
		}
		TMBDecodeFilters(filters, out, presetId);
		return YES;
	}
	return NO;
}

- (BOOL)soundFilters:(geq_filter_set *)out forPresetId:(NSString *)presetId
{
	if (presetId.length == 0 || !out) return NO;
	geq_filter_set set;
	memset(&set, 0, sizeof set);
	BOOL ok;
	if ([presetId hasPrefix:kBuiltinPrefix])
		ok = TMBBuiltinFilters(presetId, &set);
	else
		ok = [self userFilters:&set forPresetId:presetId];
	if (ok) {
		set.preamp_db = 0.0;
		*out = set;
	}
	return ok;
}

#pragma mark - user presets (app)

/* Validates `filters` exactly as a read would and returns the clamped dicts to
 * store; nil when none survive. */
static NSArray<NSDictionary *> *TMBNormalizedFilters(NSArray *filters, NSString *what)
{
	geq_filter_set set;
	TMBDecodeFilters(TMBArray(filters) ?: @[], &set, what);
	if (set.count == 0) return nil;
	NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)set.count];
	for (int i = 0; i < set.count; i++)
		[out addObject:TMBEncodeFilter(&set.filters[i])];
	return out;
}

static BOOL TMBIsUserId(NSString *presetId)
{
	return [presetId hasPrefix:kUserPrefix] && presetId.length > kUserPrefix.length;
}

- (NSArray<NSDictionary *> *)builtinPresets
{
	NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)geq_preset_count];
	for (int i = 0; i < geq_preset_count; i++) {
		NSString *presetId = TMBBuiltinId(geq_presets[i].name);
		[out addObject:@{
			@"id" : presetId,
			@"name" : @(geq_presets[i].name),
			@"filters" : [self filterDictsForPresetId:presetId] ?: @[],
		}];
	}
	return out;
}

- (NSArray<NSDictionary *> *)userPresets
{
	NSMutableArray *out = [NSMutableArray array];
	for (id entry in TMBArray([_defaults objectForKey:kUserPresets])) {
		NSDictionary *d = TMBDict(entry);
		NSString *presetId = TMBString(d[@"id"]);
		NSArray *filters = TMBArray(d[@"filters"]);
		if (!TMBIsUserId(presetId) || !filters) continue;
		/* Decoded exactly as the engine reads them: bad entries dropped,
		 * values clamped, the list capped. */
		[out addObject:@{
			@"id" : presetId,
			@"name" : TMBString(d[@"name"]) ?: @"",
			@"filters" : TMBNormalizedFilters(filters, presetId) ?: @[],
		}];
	}
	return out;
}

static NSString *TMBTrimmed(NSString *s)
{
	return [TMBString(s)
	        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/* Trimmed, then cut to at most `max` UTF-16 units without splitting a
 * character (an emoji or a combining sequence is left out whole). */
static NSString *TMBCapped(NSString *s, NSUInteger max)
{
	NSString *trimmed = TMBTrimmed(s);
	if (trimmed.length <= max) return trimmed;
	NSUInteger end = [trimmed rangeOfComposedCharacterSequenceAtIndex:max].location;
	return TMBTrimmed([trimmed substringToIndex:end]);
}

+ (NSString *)soundNameForPresetId:(NSString *)presetId storedName:(NSString *)name
{
	if (name) return TMBTrimmed(name).length ? name : @"Untitled";
	if ([presetId hasPrefix:kCustomPrefix]) return @"Custom";
	return @"Missing preset";
}

- (NSString *)addUserPresetNamed:(NSString *)name filters:(NSArray<NSDictionary *> *)filters
{
	NSString *trimmed = TMBCapped(name, TMBMaxPresetNameLength);
	if (trimmed.length == 0) {
		os_log_error(TMBStoreLog(), "refusing a user preset with an empty name");
		return nil;
	}
	NSArray *stored = TMBNormalizedFilters(filters, @"new user preset");
	if (!stored) {
		os_log_error(TMBStoreLog(),
		             "refusing a user preset whose filters decode to nothing");
		return nil;
	}
	NSString *presetId = [kUserPrefix stringByAppendingString:[NSUUID UUID].UUIDString];
	/* Entries we do not understand are kept as stored: not ours to delete. */
	NSMutableArray *list = [TMBArray([_defaults objectForKey:kUserPresets]) mutableCopy]
	                               ?: [NSMutableArray array];
	[list addObject:@{@"id" : presetId, @"name" : trimmed, @"filters" : stored}];
	[_defaults setObject:list forKey:kUserPresets];
	return presetId;
}

/* Every index of a stored entry with this id (duplicates from a hand edit
 * included); empty when `list` is nil or has none. */
static NSIndexSet *TMBIndexesOfUserPreset(NSString *presetId, NSArray *list)
{
	if (!TMBIsUserId(presetId) || !list) return [NSIndexSet indexSet];
	return [list indexesOfObjectsPassingTest:^BOOL(id e, NSUInteger idx, BOOL *stop) {
		(void)idx;
		(void)stop;
		return [TMBString(TMBDict(e)[@"id"]) isEqualToString:presetId];
	}];
}

- (BOOL)renameUserPreset:(NSString *)presetId to:(NSString *)name
{
	NSString *trimmed = TMBCapped(name, TMBMaxPresetNameLength);
	NSMutableArray *list = [TMBArray([_defaults objectForKey:kUserPresets]) mutableCopy];
	NSIndexSet *found = TMBIndexesOfUserPreset(presetId, list);
	if (trimmed.length == 0 || found.count == 0) return NO;
	[found enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
		(void)stop;
		NSMutableDictionary *entry = [list[i] mutableCopy];
		entry[@"name"] = trimmed;
		list[i] = entry;
	}];
	[_defaults setObject:list forKey:kUserPresets];
	return YES;
}

- (BOOL)setUserPresetFilters:(NSArray<NSDictionary *> *)filters
                 forPresetId:(NSString *)presetId
                   nameIfNew:(NSString *)name
{
	if (!TMBIsUserId(presetId)) return NO;
	NSArray *input = TMBArray(filters) ?: @[];
	NSArray *stored = input.count ? TMBNormalizedFilters(input, presetId) : @[];
	if (!stored) {
		os_log_error(TMBStoreLog(), "refusing preset filters that decode to nothing");
		return NO;
	}
	id raw = [_defaults objectForKey:kUserPresets];
	NSMutableArray *list = [TMBArray(raw) mutableCopy];
	if (raw && !list) {
		os_log_error(TMBStoreLog(), "%{public}@ is not an array; not overwritten",
		             kUserPresets);
		return NO;
	}
	if (!list) list = [NSMutableArray array];
	NSIndexSet *found = TMBIndexesOfUserPreset(presetId, list);
	if (found.count == 0) {
		NSString *trimmed = TMBCapped(name, TMBMaxPresetNameLength);
		if (trimmed.length == 0) return NO;
		[list addObject:@{@"id" : presetId, @"name" : trimmed, @"filters" : stored}];
	} else {
		[found enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
			(void)stop;
			NSMutableDictionary *entry = [list[i] mutableCopy];
			entry[@"filters"] = stored;
			list[i] = entry;
		}];
	}
	[_defaults setObject:list forKey:kUserPresets];
	return YES;
}

- (BOOL)deleteUserPreset:(NSString *)presetId
{
	NSMutableArray *list = [TMBArray([_defaults objectForKey:kUserPresets]) mutableCopy];
	NSIndexSet *found = TMBIndexesOfUserPreset(presetId, list);
	if (found.count == 0) return NO;
	[list removeObjectsAtIndexes:found];
	[_defaults setObject:list forKey:kUserPresets];

	/* Anything that pointed at it falls back to Flat: a profile's own Sound
	 * (Default) and every headphones entry's. */
	for (NSString *key in [[_defaults dictionaryRepresentation] allKeys]) {
		if (![key hasPrefix:kProfilePrefix]) continue;
		NSDictionary *profile = TMBDict([_defaults objectForKey:key]);
		if (!profile) continue;
		NSMutableDictionary *reset = nil;
		if ([TMBString(profile[kSoundPresetId]) isEqualToString:presetId]) {
			reset = [profile mutableCopy];
			[reset removeObjectForKey:kSoundPresetId];
		}
		NSArray *list = TMBArray(profile[kHeadphones]);
		NSMutableArray *edited = nil;
		for (NSUInteger i = 0; i < list.count; i++) {
			NSDictionary *entry = TMBDict(list[i]);
			if (![TMBString(entry[kSoundPresetId]) isEqualToString:presetId]) continue;
			if (!edited) edited = [list mutableCopy];
			NSMutableDictionary *cleared = [entry mutableCopy];
			[cleared removeObjectForKey:kSoundPresetId];
			edited[i] = cleared;
		}
		if (edited) {
			if (!reset) reset = [profile mutableCopy];
			reset[kHeadphones] = edited;
		}
		if (reset) [_defaults setObject:reset forKey:key];
	}
	return YES;
}

- (NSArray<NSDictionary *> *)filterDictsForPresetId:(NSString *)presetId
{
	if (presetId.length == 0) return nil;
	if ([presetId hasPrefix:kBuiltinPrefix]) {
		geq_filter_set set;
		if (!TMBBuiltinFilters(presetId, &set)) return nil;
		NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)set.count];
		for (int i = 0; i < set.count; i++)
			[out addObject:TMBEncodeFilter(&set.filters[i])];
		return out;
	}
	for (NSDictionary *preset in [self userPresets])
		if ([preset[@"id"] isEqualToString:presetId]) return preset[@"filters"];
	return nil;
}

#pragma mark - corrections (app)

- (void)setCorrection:(NSDictionary *)correction
          forDeviceId:(NSString *)deviceId
                 kind:(geq_device_kind)kind
{
	if (!correction) {
		/* Clearing never creates a profile. */
		if (deviceId.length == 0 || ![self storedProfileForDeviceId:deviceId]) return;
		[self updateActiveHeadphonesForDeviceId:deviceId
		                                   kind:kind
		                                  block:^(NSMutableDictionary *p) {
			                                  [p removeObjectForKey:kCorrection];
		                                  }];
		return;
	}
	NSArray *filters = TMBNormalizedFilters(correction[@"filters"], @"correction");
	if (!filters) {
		os_log_error(TMBStoreLog(),
		             "refusing a correction whose filters decode to nothing");
		return;
	}
	NSMutableDictionary *stored = [NSMutableDictionary dictionary];
	for (NSString *key in @[ @"source", @"model", @"rig" ])
		if (TMBString(correction[key]))
			stored[key] = TMBCapped(correction[key], TMBMaxCorrectionTextLength);
	if ([correction[@"fetchedAt"] isKindOfClass:[NSDate class]])
		stored[@"fetchedAt"] = correction[@"fetchedAt"];
	NSNumber *preamp = TMBFiniteNumber(correction[@"preampDb"]);
	if (preamp)
		stored[@"preampDb"] =
		        @(TMBClamp(preamp.doubleValue, -GEQ_PREAMP_LIMIT_DB, GEQ_PREAMP_LIMIT_DB));
	stored[@"filters"] = filters;
	[self updateActiveHeadphonesForDeviceId:deviceId
	                                   kind:kind
	                                  block:^(NSMutableDictionary *p) {
		                                  p[kCorrection] = stored;
	                                  }];
}

- (NSDictionary *)correctionDictForDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0) return nil;
	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	NSDictionary *active = TMBActiveHeadphonesEntry(stored);
	NSDictionary *source = active ?: stored;
	NSDictionary *c = TMBDict(source[kCorrection]);
	NSArray *filters =
	        TMBNormalizedFilters(TMBArray(c[@"filters"]), TMBSourceLabel(deviceId, active));
	if (!filters) return nil;
	/* Only what the engine would apply, with typed values. */
	NSMutableDictionary *out = [NSMutableDictionary dictionary];
	for (NSString *key in @[ @"source", @"model", @"rig" ])
		if (TMBString(c[key])) out[key] = c[key];
	if ([c[@"fetchedAt"] isKindOfClass:[NSDate class]]) out[@"fetchedAt"] = c[@"fetchedAt"];
	NSNumber *preamp = TMBFiniteNumber(c[@"preampDb"]);
	if (preamp)
		out[@"preampDb"] =
		        @(TMBClamp(preamp.doubleValue, -GEQ_PREAMP_LIMIT_DB, GEQ_PREAMP_LIMIT_DB));
	out[@"filters"] = filters;
	return out;
}

#pragma mark - headphones (app)

- (NSArray<NSDictionary *> *)headphonesForDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0) return @[];
	NSArray *entries = TMBDecodeHeadphones([self storedProfileForDeviceId:deviceId], deviceId);
	NSMutableArray *out = [NSMutableArray arrayWithCapacity:entries.count];
	for (NSDictionary *entry in entries)
		[out addObject:@{@"id" : entry[@"id"], @"name" : entry[@"name"]}];
	return out;
}

- (NSString *)activeHeadphonesIdForDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0) return nil;
	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	return TMBActiveHeadphonesEntry(stored)[@"id"];
}

- (NSString *)addHeadphonesNamed:(NSString *)name
                     forDeviceId:(NSString *)deviceId
                            kind:(geq_device_kind)kind
{
	NSString *trimmed = TMBCapped(name, TMBMaxPresetNameLength);
	if (deviceId.length == 0 || trimmed.length == 0) {
		os_log_error(TMBStoreLog(), "refusing headphones with an empty name or device id");
		return nil;
	}
	NSString *hpId = [kHeadphonesPrefix stringByAppendingString:[NSUUID UUID].UUIDString];
	[self updateProfileForDeviceId:deviceId
	                          kind:kind
	                         block:^(NSMutableDictionary *p) {
		                         /* A list that is not an array is replaced; entries
		                          * we do not understand are kept as stored. */
		                         NSMutableArray *list =
		                                 [TMBArray(p[kHeadphones]) mutableCopy]
		                                         ?: [NSMutableArray array];
		                         /* New headphones start Flat, with no correction. */
		                         [list addObject:@{@"id" : hpId, @"name" : trimmed}];
		                         p[kHeadphones] = list;
		                         p[kActiveHeadphones] = hpId;
	                         }];
	return hpId;
}

- (BOOL)renameHeadphones:(NSString *)hpId to:(NSString *)name forDeviceId:(NSString *)deviceId
{
	NSString *trimmed = TMBCapped(name, TMBMaxPresetNameLength);
	if (deviceId.length == 0 || trimmed.length == 0) return NO;
	NSMutableDictionary *profile = [[self storedProfileForDeviceId:deviceId] mutableCopy];
	NSArray *list = TMBArray(profile[kHeadphones]);
	const NSUInteger i = TMBHeadphonesIndex(list, TMBString(hpId));
	if (i == NSNotFound) return NO;
	NSMutableArray *edited = [list mutableCopy];
	NSMutableDictionary *entry = [list[i] mutableCopy];
	entry[@"name"] = trimmed;
	edited[i] = entry;
	profile[kHeadphones] = edited;
	[_defaults setObject:profile forKey:[kProfilePrefix stringByAppendingString:deviceId]];
	return YES;
}

- (BOOL)deleteHeadphones:(NSString *)hpId forDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0 || TMBString(hpId).length == 0) return NO;
	NSMutableDictionary *profile = [[self storedProfileForDeviceId:deviceId] mutableCopy];
	NSArray *list = TMBArray(profile[kHeadphones]);
	/* Every well-formed entry with this id, so a duplicate cannot resurface. */
	NSIndexSet *found =
	        [list indexesOfObjectsPassingTest:^BOOL(id e, NSUInteger idx, BOOL *stop) {
		        (void)idx;
		        (void)stop;
		        return [TMBHeadphonesEntryId(e) isEqualToString:hpId];
	        }];
	if (found.count == 0) return NO;
	NSMutableArray *edited = [list mutableCopy];
	[edited removeObjectsAtIndexes:found];
	profile[kHeadphones] = edited;
	if ([TMBString(profile[kActiveHeadphones]) isEqualToString:hpId])
		[profile removeObjectForKey:kActiveHeadphones]; /* Default */
	[_defaults setObject:profile forKey:[kProfilePrefix stringByAppendingString:deviceId]];
	/* Its Custom preset goes with it (NO when it was never created). */
	[self deleteUserPreset:[TMBStore customPresetIdForDeviceId:deviceId headphonesId:hpId]];
	return YES;
}

- (BOOL)setActiveHeadphones:(NSString *)hpId
                forDeviceId:(NSString *)deviceId
                       kind:(geq_device_kind)kind
{
	if (deviceId.length == 0) return NO;
	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	if (!hpId) {
		/* Default never creates a profile. */
		if (!stored[kActiveHeadphones]) return YES;
		[self updateProfileForDeviceId:deviceId
		                          kind:kind
		                         block:^(NSMutableDictionary *p) {
			                         [p removeObjectForKey:kActiveHeadphones];
		                         }];
		return YES;
	}
	if (TMBHeadphonesIndex(TMBArray(stored[kHeadphones]), TMBString(hpId)) == NSNotFound)
		return NO;
	[self updateProfileForDeviceId:deviceId
	                          kind:kind
	                         block:^(NSMutableDictionary *p) {
		                         p[kActiveHeadphones] = hpId;
	                         }];
	return YES;
}

#pragma mark - remembered outputs (app)

- (NSArray<NSDictionary *> *)seenDevices
{
	NSDictionary *hidden = TMBDict([_defaults objectForKey:kHiddenDevices]);
	NSMutableArray *out = [NSMutableArray array];
	NSDictionary *all = [_defaults dictionaryRepresentation];
	for (NSString *key in all) {
		if (![key hasPrefix:kSeenPrefix] || key.length == kSeenPrefix.length) continue;
		NSDictionary *d = TMBDict(all[key]);
		NSDate *lastSeen =
		        [d[@"lastSeen"] isKindOfClass:[NSDate class]] ? d[@"lastSeen"] : nil;
		NSNumber *rawKind = TMBNumber(d[@"kind"]);
		if (!lastSeen || !rawKind) continue;
		const NSInteger k = rawKind.integerValue;
		NSNumber *kind = (k >= GEQ_DEVICE_SPEAKER && k <= GEQ_DEVICE_OTHER)
		                         ? @(k)
		                         : @(GEQ_DEVICE_OTHER);
		NSString *deviceId = [key substringFromIndex:kSeenPrefix.length];
		NSDate *hiddenAt =
		        [hidden[deviceId] isKindOfClass:[NSDate class]] ? hidden[deviceId] : nil;
		if (hiddenAt && [lastSeen compare:hiddenAt] != NSOrderedDescending) continue;
		[out addObject:@{
			@"deviceId" : deviceId,
			@"kind" : kind,
			@"displayName" : TMBString(d[@"displayName"]) ?: @"",
			@"lastSeen" : lastSeen,
		}];
	}
	[out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		return [b[@"lastSeen"] compare:a[@"lastSeen"]];
	}];
	return out;
}

- (void)forgetDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0) return;
	/* Its headphones' Custom presets go too: their ids are new UUIDs, so nothing
	 * could reach them again. Each id is built, never prefix-matched (a device
	 * id may contain "/"). Default's Custom stays for when the device returns. */
	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	for (NSDictionary *entry in TMBDecodeHeadphones(stored, deviceId))
		[self deleteUserPreset:[TMBStore customPresetIdForDeviceId:deviceId
		                                              headphonesId:entry[@"id"]]];
	[_defaults removeObjectForKey:[kProfilePrefix stringByAppendingString:deviceId]];
	NSMutableDictionary *hidden = [TMBDict([_defaults objectForKey:kHiddenDevices]) mutableCopy]
	                                      ?: [NSMutableDictionary dictionary];
	hidden[deviceId] = [NSDate date];
	[_defaults setObject:hidden forKey:kHiddenDevices];
}

#pragma mark - seen devices

- (BOOL)recordSeenDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind name:(NSString *)name
{
	if (deviceId.length == 0) return NO;
	NSString *key = [kSeenPrefix stringByAppendingString:deviceId];
	const BOOL isNew = TMBDict([_defaults objectForKey:key]) == nil;
	[_defaults setObject:@{
		@"kind" : @((int)kind),
		@"displayName" : TMBString(name) ?: @"",
		@"lastSeen" : [NSDate date],
	}
	              forKey:key];
	/* New only if the write stuck: a store that cannot persist (no suite)
	 * must not report every sighting as a first one. */
	return isNew && TMBDict([_defaults objectForKey:key]) != nil;
}

#pragma mark - global

- (geq_profile_input)globalInput
{
	geq_profile_input in;
	memset(&in, 0, sizeof in);
	in.enabled = TMBBoolFrom([_defaults objectForKey:kEnabled], YES);
	in.auto_preamp = TMBBoolFrom([_defaults objectForKey:kAutoPreamp], YES);
	NSNumber *preamp = TMBFiniteNumber([_defaults objectForKey:kPreamp]);
	in.manual_preamp_db =
	        preamp ? TMBClamp(preamp.doubleValue, TMB_MANUAL_PREAMP_MIN, TMB_MANUAL_PREAMP_MAX)
	               : 0.0;
	in.target = GEQ_TARGET_AUTO;
	NSNumber *target = TMBNumber([_defaults objectForKey:kTarget]);
	if (target && target.integerValue >= GEQ_TARGET_AUTO &&
	    target.integerValue <= GEQ_TARGET_ALL)
		in.target = (geq_target)target.integerValue;
	in.process_audiomxd = TMBBoolFrom([_defaults objectForKey:kAudiomxd], YES);
	in.process_mediaserverd = TMBBoolFrom([_defaults objectForKey:kMediaserverd], YES);
	in.verbose = TMBBoolFrom([_defaults objectForKey:kVerbose], NO);
	/* The caller ANDs in the device profile's own switch and sets the layers. */
	in.profile_enabled = 1;
	in.correction = NULL;
	in.sound = NULL;
	return in;
}

#pragma mark - global setters (app)

- (void)setMasterEnabled:(BOOL)enabled
{
	[_defaults setBool:enabled forKey:kEnabled];
}

- (void)setAutoPreamp:(BOOL)autoPreamp
{
	[_defaults setBool:autoPreamp forKey:kAutoPreamp];
}

- (void)setPreamp:(double)preampDb
{
	if (!isfinite(preampDb)) return;
	[_defaults setDouble:TMBClamp(preampDb, TMB_MANUAL_PREAMP_MIN, TMB_MANUAL_PREAMP_MAX)
	              forKey:kPreamp];
}

- (void)setTarget:(NSInteger)target
{
	/* Out of range means Auto, as on read. */
	[_defaults
	        setInteger:(target >= GEQ_TARGET_AUTO && target <= GEQ_TARGET_ALL) ? target
	                                                                           : GEQ_TARGET_AUTO
	            forKey:kTarget];
}

- (void)setAudiomxd:(BOOL)on
{
	[_defaults setBool:on forKey:kAudiomxd];
}

- (void)setMediaserverd:(BOOL)on
{
	[_defaults setBool:on forKey:kMediaserverd];
}

- (void)setVerbose:(BOOL)on
{
	[_defaults setBool:on forKey:kVerbose];
}

#pragma mark - new-device offer (read by SpringBoard, written by the app)

- (BOOL)offerCorrectionForNewDevices
{
	return TMBBoolFrom([_defaults objectForKey:kOfferCorrection], YES);
}

- (void)setOfferCorrectionForNewDevices:(BOOL)on
{
	[_defaults setBool:on forKey:kOfferCorrection];
}

@end
