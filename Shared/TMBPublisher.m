#import "TMBPublisher.h"

#import <notify.h>
#import <os/log.h>

#include "geq_publish.h"
#include "geq_settings.h"

NSString *const TMBKeyEnabled = @"enabled";
NSString *const TMBKeyAutoPreamp = @"autoPreamp";
NSString *const TMBKeyPreamp = @"preamp";
NSString *const TMBKeyTarget = @"target";
NSString *const TMBKeyAudiomxd = @"audiomxd";
NSString *const TMBKeyMediaserverd = @"mediaserverd";
NSString *const TMBKeyVerbose = @"verbose";

/* The pane's band sliders span this range; values outside it (a hand-edited
 * plist) are clamped, as the v1 settings word did. */
#define TMB_BAND_MIN_DB (-12)
#define TMB_BAND_MAX_DB 12

NSString *TMBKeyForBand(int band)
{
	return [NSString stringWithFormat:@"band%d", band];
}

static os_log_t TMBLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "publisher");
	});
	return log;
}

static NSUserDefaults *TMBDefaults(void)
{
	return [[NSUserDefaults alloc] initWithSuiteName:@GEQ_PREFS_DOMAIN];
}

static BOOL TMBBool(NSUserDefaults *d, NSString *key, BOOL fallback)
{
	return [d objectForKey:key] ? [d boolForKey:key] : fallback;
}

static int TMBClampBand(long db)
{
	if (db < TMB_BAND_MIN_DB) return TMB_BAND_MIN_DB;
	if (db > TMB_BAND_MAX_DB) return TMB_BAND_MAX_DB;
	return (int)db;
}

#pragma mark - notifyd io

/* notifyd tokens of the v2 wire names: [0] header, [1 + i] filter slot i.
 * Touched only on TMBQueue(). */
#define TMB_TOKEN_COUNT (GEQ_MAX_FILTERS + 1)
static int gTokens[TMB_TOKEN_COUNT];
static BOOL gTokensReady;

/* Serialises publishes within this process and guards the token cache. */
static dispatch_queue_t TMBQueue(void)
{
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		queue = dispatch_queue_create("com.timbreeq.publisher", DISPATCH_QUEUE_SERIAL);
	});
	return queue;
}

/* TMBQueue() only. Registers the 25 names once; a failure is not cached, the
 * next publish tries again. */
static BOOL TMBEnsureTokens(void)
{
	if (gTokensReady) return YES;

	for (int i = 0; i < TMB_TOKEN_COUNT; i++) {
		char name[32];
		if (i == 0)
			strlcpy(name, GEQ_NOTIFY_V2_HDR, sizeof(name));
		else
			geq_wire_filter_name(i - 1, name);

		gTokens[i] = NOTIFY_TOKEN_INVALID;
		const uint32_t status = notify_register_check(name, &gTokens[i]);
		if (status != NOTIFY_STATUS_OK) {
			os_log_error(TMBLog(), "notify_register_check(%{public}s) failed: %u", name,
			             status);
			for (int j = 0; j < i; j++)
				notify_cancel(gTokens[j]);
			return NO;
		}
	}
	gTokensReady = YES;
	return YES;
}

static int TMBTokenForSlot(int slot)
{
	if (slot < GEQ_WIRE_SLOT_HDR || slot >= GEQ_MAX_FILTERS) return NOTIFY_TOKEN_INVALID;
	return gTokens[slot + 1];
}

static int TMBWireGet(void *ctx, int slot, uint64_t *word)
{
	(void)ctx;
	const int token = TMBTokenForSlot(slot);
	if (token == NOTIFY_TOKEN_INVALID) return 0;
	const uint32_t status = notify_get_state(token, word);
	if (status != NOTIFY_STATUS_OK) {
		os_log_error(TMBLog(), "notify_get_state(slot %d) failed: %u", slot, status);
		return 0;
	}
	return 1;
}

static int TMBWireSet(void *ctx, int slot, uint64_t word)
{
	(void)ctx;
	const int token = TMBTokenForSlot(slot);
	if (token == NOTIFY_TOKEN_INVALID) return 0;
	const uint32_t status = notify_set_state(token, word);
	if (status != NOTIFY_STATUS_OK) {
		os_log_error(TMBLog(), "notify_set_state(slot %d) failed: %u", slot, status);
		return 0;
	}
	return 1;
}

/* TMBQueue() only. Tokens must be registered. Caller holds the publish lock. */
static BOOL TMBWriteAndPost(const geq_config *config)
{
	const geq_wire_io io = {NULL, TMBWireGet, TMBWireSet};

	/* The daemons only look for a generation different from the last one
	 * they applied, so a missing or invalid header simply starts from 0. */
	uint64_t header = 0;
	if (!io.get(io.ctx, GEQ_WIRE_SLOT_HDR, &header)) return NO;
	geq_config current;
	uint16_t generation = 0;
	if (!geq_wire_unpack_header(header, &current, &generation)) generation = 0;

	const uint16_t next = (uint16_t)(generation + 1); /* wraps by design */
	const geq_wire_status status = geq_wire_write(&io, config, next);
	if (status != GEQ_WIRE_OK) {
		os_log_error(TMBLog(), "writing generation %u failed (status %d)", (unsigned)next,
		             (int)status);
		return NO;
	}

	const uint32_t posted = notify_post(GEQ_NOTIFY_V2_CHANGED);
	if (posted != NOTIFY_STATUS_OK) {
		os_log_error(TMBLog(), "notify_post(%{public}s) failed: %u", GEQ_NOTIFY_V2_CHANGED,
		             posted);
		return NO;
	}
	return YES;
}

@implementation TMBPublisher

+ (BOOL)publishConfig:(const geq_config *)config
{
	if (!config) {
		os_log_error(TMBLog(), "publishConfig: called with NULL");
		return NO;
	}

	__block BOOL ok = NO;
	dispatch_sync(TMBQueue(), ^{
		if (!TMBEnsureTokens()) return;

		const int lock = geq_publish_lock(GEQ_PUBLISH_LOCK_PATH);
		if (lock < 0)
			os_log_error(TMBLog(),
			             "publish lock %{public}s not taken; publishing without it",
			             GEQ_PUBLISH_LOCK_PATH);

		ok = TMBWriteAndPost(config);
		geq_publish_unlock(lock);
	});
	return ok;
}

+ (BOOL)publishFromPreferences
{
	NSUserDefaults *d = TMBDefaults();
	if (!d) {
		os_log_error(TMBLog(), "cannot open defaults suite %{public}s", GEQ_PREFS_DOMAIN);
		return NO;
	}

	geq_config config;
	geq_config_default(&config);

	int gains[GEQ_NUM_BANDS];
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		gains[b] = TMBClampBand(lround([d doubleForKey:TMBKeyForBand(b)]));

	geq_filter_set sound;
	geq_filters_from_bands(gains, &sound);

	/* No correction layer yet (plan 2 adds device profiles). Ten bands always
	 * fit the 24-filter budget, so OVER_BUDGET cannot happen here. */
	geq_filter_set merged;
	if (geq_merge_layers(NULL, &sound, &merged) != GEQ_MERGE_OK) {
		os_log_error(TMBLog(), "merging %d bands exceeded the filter budget", sound.count);
		return NO;
	}

	const BOOL autoPreamp = TMBBool(d, TMBKeyAutoPreamp, YES);
	/* Whole dB, as the pane rounds slider values. */
	const double manualDb = (double)lround([d doubleForKey:TMBKeyPreamp]);
	merged.preamp_db = geq_compute_preamp_db(&merged, autoPreamp, manualDb, 0.0);
	config.eq = merged;

	config.enabled = TMBBool(d, TMBKeyEnabled, config.enabled);
	if ([d objectForKey:TMBKeyTarget]) {
		const NSInteger t = [d integerForKey:TMBKeyTarget];
		if (t >= GEQ_TARGET_AUTO && t <= GEQ_TARGET_ALL) config.target = (geq_target)t;
	}
	config.process_audiomxd = TMBBool(d, TMBKeyAudiomxd, config.process_audiomxd);
	config.process_mediaserverd = TMBBool(d, TMBKeyMediaserverd, config.process_mediaserverd);
	config.verbose = TMBBool(d, TMBKeyVerbose, NO);

	return [self publishConfig:&config];
}

+ (void)writeBandGains:(const int *)gains
{
	NSUserDefaults *d = TMBDefaults();
	if (!d) {
		os_log_error(TMBLog(), "cannot open defaults suite %{public}s", GEQ_PREFS_DOMAIN);
		return;
	}
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		[d setDouble:(double)gains[b] forKey:TMBKeyForBand(b)];
}

@end
