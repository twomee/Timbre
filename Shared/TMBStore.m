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
static NSString *const kNewDevicePreset = @"newDeviceDefaultPresetId";
static NSString *const kProfilePrefix = @"profile.";
static NSString *const kSeenPrefix = @"seen.";
static NSString *const kUserPresets = @"presets.user";

static NSString *const kBuiltinPrefix = @"builtin.";
static NSString *const kUserPrefix = @"user.";
static NSString *const kCustomPrefix = @"user.custom.";
static NSString *const kDefaultPresetId = @"builtin.flat";

/* Value ranges of a decoded filter are the GEQ_* limits of geq_dsp.h, shared
 * with the wire format and the chain, so what the store accepts is exactly
 * what can be published. */
/* Manual preamp range (geq_profile.h) and the pane's band slider range. */
#define TMB_MANUAL_PREAMP_MIN (-24.0)
#define TMB_MANUAL_PREAMP_MAX 6.0
#define TMB_BAND_MIN_DB       (-12)
#define TMB_BAND_MAX_DB       12
/* tenBandGains: how close a preset must be to the ISO bands. */
#define TMB_BAND_FREQ_TOLERANCE_HZ 0.5
#define TMB_BAND_Q_TOLERANCE       0.01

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
                         enabled:(BOOL)enabled
                   soundPresetId:(NSString *)presetId
                   hasCorrection:(BOOL)hasCorrection
                      correction:(const geq_filter_set *)correction
{
	if ((self = [super init])) {
		_deviceId = [deviceId copy];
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
	NSString *p = TMBString([_defaults objectForKey:kNewDevicePreset]);
	return p.length ? p : kDefaultPresetId;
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
		                                    enabled:defaultEnabled
		                              soundPresetId:defaultPreset
		                              hasCorrection:NO
		                                 correction:NULL];

	NSDictionary *stored = [self storedProfileForDeviceId:deviceId];
	const BOOL enabled = TMBBoolFrom(stored[@"enabled"], defaultEnabled);
	NSString *preset = TMBString(stored[@"soundPresetId"]);
	if (!preset.length) preset = defaultPreset;

	geq_filter_set correction;
	memset(&correction, 0, sizeof correction);
	BOOL hasCorrection = NO;
	NSDictionary *c = TMBDict(stored[@"correction"]);
	NSArray *filters = TMBArray(c[@"filters"]);
	if (filters) {
		TMBDecodeFilters(filters, &correction,
		                 [kProfilePrefix stringByAppendingString:deviceId]);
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
	} else if (stored[@"correction"]) {
		os_log_error(TMBStoreLog(), "profile.%{private}@: correction is malformed; ignored",
		             deviceId);
	}

	return [[TMBProfile alloc] initWithDeviceId:deviceId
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
	[self updateProfileForDeviceId:deviceId
	                          kind:kind
	                         block:^(NSMutableDictionary *p) {
		                         p[@"soundPresetId"] = presetId;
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

- (NSString *)saveCustomBands:(const int *)gains forDeviceId:(NSString *)deviceId
{
	if (deviceId.length == 0 || !gains) {
		os_log_error(TMBStoreLog(),
		             "refusing to save a custom preset: empty device id or NULL gains");
		return nil;
	}
	int clamped[GEQ_NUM_BANDS];
	for (int b = 0; b < GEQ_NUM_BANDS; b++) {
		const int g = gains[b];
		clamped[b] = g < TMB_BAND_MIN_DB ? TMB_BAND_MIN_DB
		                                 : (g > TMB_BAND_MAX_DB ? TMB_BAND_MAX_DB : g);
	}
	geq_filter_set set;
	geq_filters_from_bands(clamped, &set);
	NSMutableArray *filters = [NSMutableArray arrayWithCapacity:(NSUInteger)set.count];
	for (int i = 0; i < set.count; i++)
		[filters addObject:TMBEncodeFilter(&set.filters[i])];

	NSString *presetId = [kCustomPrefix stringByAppendingString:deviceId];
	NSDictionary *entry = @{@"id" : presetId, @"name" : @"Custom", @"filters" : filters};

	/* Upsert; entries of other presets are kept as they are (even malformed
	 * ones, which are not ours to delete). */
	NSMutableArray *list = [NSMutableArray array];
	for (id e in TMBArray([_defaults objectForKey:kUserPresets])) {
		if ([TMBString(TMBDict(e)[@"id"]) isEqualToString:presetId]) continue;
		[list addObject:e];
	}
	[list addObject:entry];
	[_defaults setObject:list forKey:kUserPresets];
	return presetId;
}

- (BOOL)tenBandGains:(int *)gains forPresetId:(NSString *)presetId
{
	geq_filter_set set;
	if (!gains || ![self soundFilters:&set forPresetId:presetId]) return NO;
	if (set.count != GEQ_NUM_BANDS) return NO;
	int out[GEQ_NUM_BANDS];
	for (int b = 0; b < GEQ_NUM_BANDS; b++) {
		const geq_filter *f = &set.filters[b];
		if (f->type != GEQ_FILTER_PEAK) return NO;
		if (fabs(f->freq_hz - geq_band_freqs[b]) > TMB_BAND_FREQ_TOLERANCE_HZ) return NO;
		if (fabs(f->q - GEQ_BAND_Q) > TMB_BAND_Q_TOLERANCE) return NO;
		out[b] = (int)lround(f->gain_db);
	}
	memcpy(gains, out, sizeof out);
	return YES;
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
	return isNew;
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

@end
