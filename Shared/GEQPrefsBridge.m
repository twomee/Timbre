#import "GEQPrefsBridge.h"

#import <notify.h>
#import <os/log.h>

NSString *const GEQKeyEnabled = @"enabled";
NSString *const GEQKeyAutoPreamp = @"autoPreamp";
NSString *const GEQKeyPreamp = @"preamp";
NSString *const GEQKeyTarget = @"target";
NSString *const GEQKeyAudiomxd = @"audiomxd";
NSString *const GEQKeyMediaserverd = @"mediaserverd";
NSString *const GEQKeyVerbose = @"verbose";

NSString *GEQKeyForBand(int band)
{
	return [NSString stringWithFormat:@"band%d", band];
}

static os_log_t GEQBridgeLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "prefs");
	});
	return log;
}

static NSUserDefaults *GEQDefaults(void)
{
	return [[NSUserDefaults alloc] initWithSuiteName:@GEQ_PREFS_DOMAIN];
}

static BOOL GEQBool(NSUserDefaults *d, NSString *key, BOOL fallback)
{
	return [d objectForKey:key] ? [d boolForKey:key] : fallback;
}

@implementation GEQPrefsBridge

+ (geq_settings)readSettings
{
	geq_settings s;
	geq_settings_default(&s);

	NSUserDefaults *d = GEQDefaults();
	if (!d) {
		os_log_error(GEQBridgeLog(), "cannot open defaults suite %{public}s",
		             GEQ_PREFS_DOMAIN);
		return s;
	}

	s.eq.enabled = GEQBool(d, GEQKeyEnabled, s.eq.enabled);
	s.eq.auto_preamp = GEQBool(d, GEQKeyAutoPreamp, s.eq.auto_preamp);
	s.eq.preamp_db = (int)lround([d doubleForKey:GEQKeyPreamp]);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		s.eq.gains_db[b] = (int)lround([d doubleForKey:GEQKeyForBand(b)]);

	if ([d objectForKey:GEQKeyTarget]) {
		const NSInteger t = [d integerForKey:GEQKeyTarget];
		if (t >= GEQ_TARGET_AUTO && t <= GEQ_TARGET_ALL) s.target = (geq_target)t;
	}
	s.process_audiomxd = GEQBool(d, GEQKeyAudiomxd, s.process_audiomxd);
	s.process_mediaserverd = GEQBool(d, GEQKeyMediaserverd, s.process_mediaserverd);
	s.verbose = GEQBool(d, GEQKeyVerbose, NO);
	return s;
}

+ (void)writeBandGains:(const int *)gains
{
	NSUserDefaults *d = GEQDefaults();
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		[d setDouble:(double)gains[b] forKey:GEQKeyForBand(b)];
}

+ (BOOL)publishSettings:(geq_settings)settings
{
	const uint64_t word = geq_settings_pack(&settings);

	int token = NOTIFY_TOKEN_INVALID;
	uint32_t status = notify_register_check(GEQ_NOTIFY_STATE, &token);
	if (status != NOTIFY_STATUS_OK) {
		os_log_error(GEQBridgeLog(), "notify_register_check failed: %u", status);
		return NO;
	}

	status = notify_set_state(token, word);
	notify_cancel(token);
	if (status != NOTIFY_STATUS_OK) {
		os_log_error(GEQBridgeLog(), "notify_set_state failed: %u", status);
		return NO;
	}

	notify_post(GEQ_NOTIFY_CHANGED);
	return YES;
}

+ (BOOL)publishFromPreferences
{
	return [self publishSettings:[self readSettings]];
}

@end
