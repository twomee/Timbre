#import "TMBPublisher.h"

#import <notify.h>
#import <os/log.h>
#import <stdatomic.h>

#include "geq_publish.h"
#include "geq_settings.h"

#ifndef TMB_TESTING
/* AVAudioSession, looked up at runtime. Not built into the host tests. */
#import "TMBOutputs.h"
#endif

NSString *const TMBKeyEnabled = @"enabled";
NSString *const TMBKeyAutoPreamp = @"autoPreamp";
NSString *const TMBKeyPreamp = @"preamp";
NSString *const TMBKeyTarget = @"target";
NSString *const TMBKeyAudiomxd = @"audiomxd";
NSString *const TMBKeyMediaserverd = @"mediaserverd";
NSString *const TMBKeyVerbose = @"verbose";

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

	uint16_t written = 0;
	const geq_wire_status status = geq_publish_write(&io, config, &written);
	if (status != GEQ_WIRE_OK) {
		os_log_error(TMBLog(), "writing the config failed (status %d)", (int)status);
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

/* TMBQueue() only. Lock, write, post, unlock. */
static BOOL TMBPublishOnQueue(const geq_config *config)
{
	if (!TMBEnsureTokens()) return NO;

	/* Writing without the lock could interleave with another publisher's
	 * words, which the wire seqlock cannot detect. */
	const int lock = geq_publish_lock(GEQ_PUBLISH_LOCK_PATH);
	if (lock < 0) {
		os_log_error(TMBLog(), "publish lock %{public}s not taken in time; not publishing",
		             GEQ_PUBLISH_LOCK_PATH);
		return NO;
	}

	const BOOL ok = TMBWriteAndPost(config);
	geq_publish_unlock(lock);
	return ok;
}

#pragma mark - test hooks

#ifdef TMB_TESTING
typedef TMBOutput *_Nullable (^TMBOutputProvider)(void);
typedef BOOL (^TMBPublishHook)(const geq_config *config);

/* Set by tests on the main thread, read on TMBQueue(): guarded by TMBHookLock(). */
static NSLock *TMBHookLock(void)
{
	static NSLock *lock;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		lock = [NSLock new];
	});
	return lock;
}

static TMBOutputProvider gOutputProvider;
static TMBPublishHook gPublishHook;
static TMBStore *gStoreOverride;
#endif

/* The output playing now. nil = none (published as the speaker). */
static TMBOutput *_Nullable TMBCurrentOutput(void)
{
#ifdef TMB_TESTING
	[TMBHookLock() lock];
	TMBOutputProvider provider = gOutputProvider;
	[TMBHookLock() unlock];
	return provider ? provider() : nil;
#else
	return [TMBOutputs currentOutput];
#endif
}

static TMBStore *TMBCurrentStore(void)
{
#ifdef TMB_TESTING
	[TMBHookLock() lock];
	TMBStore *store = gStoreOverride;
	[TMBHookLock() unlock];
	if (store) return store;
#endif
	return [TMBStore shared];
}

/* TMBQueue() only. The notifyd publish, or the test hook that replaces it. */
static BOOL TMBPublishResolvedOnQueue(const geq_config *config)
{
#ifdef TMB_TESTING
	[TMBHookLock() lock];
	TMBPublishHook hook = gPublishHook;
	[TMBHookLock() unlock];
	if (hook) return hook(config);
#endif
	return TMBPublishOnQueue(config);
}

/* An asynchronous publish is queued on TMBQueue() and has not started yet. */
static atomic_bool gAsyncQueued;

/* An unknown sound preset id is logged once per process: it is re-read on
 * every publish and would otherwise flood the log. */
static atomic_bool gUnknownPresetLogged;

@implementation TMBPublisher

/* The one place the current output is turned into a config, for both the
 * sync (SpringBoard boot) and async (pane) paths. NO when the current output
 * is a call route (BluetoothHFP, Receiver): nothing is published, so a call
 * never switches the playback EQ; the daemons keep the previous config and
 * the route watcher republishes when the call ends. Any thread. */
+ (BOOL)resolveCurrentOutputConfig:(geq_config *)config
{
	TMBOutput *output = TMBCurrentOutput();
	if (output.isCallRoute) {
		os_log_debug(TMBLog(), "current output is a call route (kind %d); not publishing",
		             (int)output.kind);
		return NO;
	}
	[self resolveConfig:config forOutput:output store:TMBCurrentStore()];
	return YES;
}

+ (geq_profile_status)resolveConfig:(geq_config *)out
                          forOutput:(nullable TMBOutput *)output
                              store:(TMBStore *)store
{
	if (!out) {
		os_log_error(TMBLog(), "resolveConfig: called with NULL");
		return GEQ_PROFILE_OK;
	}
	if (!store) {
		os_log_error(TMBLog(), "resolveConfig: called without a store; sending disabled");
		return geq_profile_resolve(NULL, out);
	}

	/* No route at all: the speaker, identified the same way a real
	 * speaker route is. */
	TMBOutput *device = output ?: [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@""];
	TMBProfile *profile = [store profileForDeviceId:device.deviceId kind:device.kind];

	geq_profile_input in = [store globalInput];
	in.profile_enabled = profile.enabled ? 1 : 0;

	geq_filter_set correction;
	if (profile.hasCorrection) {
		correction = profile.correction;
		in.correction = &correction;
	}

	geq_filter_set sound;
	if ([store soundFilters:&sound forPresetId:profile.soundPresetId]) {
		in.sound = &sound;
	} else if (!atomic_exchange(&gUnknownPresetLogged, true)) {
		/* Ids are private: they embed Bluetooth UIDs and device names. */
		os_log_error(TMBLog(),
		             "profile %{private}@ (kind %d): unknown sound preset %{private}@; "
		             "no sound layer",
		             device.deviceId, (int)device.kind, profile.soundPresetId ?: @"(none)");
	}

	const geq_profile_status status = geq_profile_resolve(&in, out);
	if (status == GEQ_PROFILE_SOUND_DROPPED)
		os_log_error(TMBLog(),
		             "profile %{private}@ (kind %d): correction + sound exceed %d filters; "
		             "sending the correction alone",
		             device.deviceId, (int)device.kind, GEQ_MAX_FILTERS);
	return status;
}

+ (BOOL)publishConfig:(const geq_config *)config
{
	if (!config) {
		os_log_error(TMBLog(), "publishConfig: called with NULL");
		return NO;
	}

	__block BOOL ok = NO;
	dispatch_sync(TMBQueue(), ^{
		ok = TMBPublishResolvedOnQueue(config);
	});
	return ok;
}

+ (BOOL)publishForOutput:(nullable TMBOutput *)output
{
	geq_config config;
	[self resolveConfig:&config forOutput:output store:TMBCurrentStore()];
	return [self publishConfig:&config];
}

+ (void)publishForCurrentOutputAsync:(nullable void (^)(BOOL ok))completion
{
	/* Coalesce: while one publish is queued, later calls ride on it. It
	 * reads the route and the store only when it runs, so it carries every
	 * change made before. */
	if (atomic_exchange(&gAsyncQueued, true)) return;

	dispatch_async(TMBQueue(), ^{
		/* Clear BEFORE reading the route and the store: a change after
		 * this point queues a new publish instead of being missed. */
		atomic_store(&gAsyncQueued, false);

		geq_config config;
		/* A skipped call route is a success: nothing needed publishing. */
		const BOOL ok = [self resolveCurrentOutputConfig:&config]
		                        ? TMBPublishResolvedOnQueue(&config)
		                        : YES;
		if (completion)
			dispatch_async(dispatch_get_main_queue(), ^{
				completion(ok);
			});
	});
}

+ (BOOL)publishFromPreferences
{
	geq_config config;
	if (![self resolveCurrentOutputConfig:&config]) return YES; /* call route: skipped */
	return [self publishConfig:&config];
}

+ (void)publishFromPreferencesAsync:(nullable void (^)(BOOL ok))completion
{
	[self publishForCurrentOutputAsync:completion];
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

#ifdef TMB_TESTING
+ (void)setOutputProviderForTesting:(TMBOutput *_Nullable (^_Nullable)(void))provider
{
	[TMBHookLock() lock];
	gOutputProvider = [provider copy];
	[TMBHookLock() unlock];
}

+ (void)setPublishHookForTesting:(BOOL (^_Nullable)(const geq_config *config))hook
{
	[TMBHookLock() lock];
	gPublishHook = [hook copy];
	[TMBHookLock() unlock];
}

+ (void)setStoreForTesting:(nullable TMBStore *)store
{
	[TMBHookLock() lock];
	gStoreOverride = store;
	[TMBHookLock() unlock];
}

+ (void)waitForPendingPublishesForTesting
{
	dispatch_sync(TMBQueue(), ^{
	              });
}
#endif

@end
