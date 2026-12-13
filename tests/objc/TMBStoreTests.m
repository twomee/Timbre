/* Host tests for TMBStore (macOS). Each test runs against a private suite that
 * is removed afterwards. */
#import <Foundation/Foundation.h>
#include <unistd.h>

#include "TMBStore.h"
#include "check.h"
#include "geq_publish.h"
#include "geq_settings.h"

int g_failures, g_checks;

static NSString *gSuiteName;
static NSUserDefaults *gDefaults;
static TMBStore *gStore;
static int gSuiteCounter;

static void setUpSuite(void)
{
	gSuiteName =
	        [NSString stringWithFormat:@"com.timbreeq.tests.%d.%d", getpid(), ++gSuiteCounter];
	gDefaults = [[NSUserDefaults alloc] initWithSuiteName:gSuiteName];
	[gDefaults removePersistentDomainForName:gSuiteName];
	gStore = [[TMBStore alloc] initWithDefaults:gDefaults];
}

static void tearDownSuite(void)
{
	[gDefaults removePersistentDomainForName:gSuiteName];
	gStore = nil;
	gDefaults = nil;
}

static NSDictionary *pk(double freq, double gain)
{
	return @{
		@"type" : @"PK",
		@"freq" : @(freq),
		@"gain" : @(gain),
		@"q" : @1.0,
		@"enabled" : @YES
	};
}

static void testSpeakerDefaultsDisabled(void)
{
	setUpSuite();
	TMBProfile *speaker = [gStore profileForDeviceId:@"speaker" kind:GEQ_DEVICE_SPEAKER];
	CHECK(!speaker.enabled);
	CHECK([speaker.deviceId isEqualToString:@"speaker"]);
	CHECK([speaker.soundPresetId isEqualToString:@"builtin.flat"]);
	CHECK(!speaker.hasCorrection);

	TMBProfile *bt = [gStore profileForDeviceId:@"AA:BB" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK(bt.enabled);
	CHECK([bt.soundPresetId isEqualToString:@"builtin.flat"]);

	/* newDeviceDefaultPresetId is honoured. */
	[gDefaults setObject:@"builtin.rock" forKey:@"newDeviceDefaultPresetId"];
	CHECK([[gStore profileForDeviceId:@"new" kind:GEQ_DEVICE_WIRED].soundPresetId
	        isEqualToString:@"builtin.rock"]);

	/* Empty id: default profile, no writes. */
	TMBProfile *empty = [gStore profileForDeviceId:@"" kind:GEQ_DEVICE_USB];
	CHECK(empty.enabled);
	[gStore setProfileEnabled:NO forDeviceId:@"" kind:GEQ_DEVICE_USB];
	CHECK([gStore saveCustomBands:(int[GEQ_NUM_BANDS]){0} forDeviceId:@""] == nil);
	CHECK(![gStore recordSeenDeviceId:@"" kind:GEQ_DEVICE_USB name:@"x"]);
	CHECK([gDefaults persistentDomainForName:gSuiteName].count ==
	      1); /* only the key set above */

	/* Setters write through. */
	[gStore setProfileEnabled:YES forDeviceId:@"speaker" kind:GEQ_DEVICE_SPEAKER];
	[gStore setSoundPresetId:@"builtin.vocal" forDeviceId:@"speaker" kind:GEQ_DEVICE_SPEAKER];
	TMBProfile *p = [gStore profileForDeviceId:@"speaker" kind:GEQ_DEVICE_SPEAKER];
	CHECK(p.enabled);
	CHECK([p.soundPresetId isEqualToString:@"builtin.vocal"]);
	tearDownSuite();
}

static void testBuiltinPresetIdsResolve(void)
{
	setUpSuite();
	int gains[GEQ_NUM_BANDS];
	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.bass-boost"]);
	CHECK(set.count == GEQ_NUM_BANDS);
	CHECK([gStore tenBandGains:gains forPresetId:@"builtin.bass-boost"]);
	int found = 0;
	for (int i = 0; i < geq_preset_count; i++) {
		if (strcmp(geq_presets[i].name, "Bass Boost") != 0) continue;
		found = 1;
		for (int b = 0; b < GEQ_NUM_BANDS; b++)
			CHECK(gains[b] == geq_presets[i].gains_db[b]);
	}
	CHECK(found);

	/* Every built-in resolves under its slug, with hyphenated names too. */
	CHECK([gStore tenBandGains:gains forPresetId:@"builtin.hip-hop"]);
	CHECK([gStore tenBandGains:gains forPresetId:@"builtin.v-shape"]);
	CHECK([gStore tenBandGains:gains forPresetId:@"builtin.spoken-word"]);
	CHECK([gStore tenBandGains:gains forPresetId:@"builtin.flat"]);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		CHECK(gains[b] == 0);
	tearDownSuite();
}

static void testUnknownPresetIdIsNo(void)
{
	setUpSuite();
	geq_filter_set set;
	set.count = 77;
	int gains[GEQ_NUM_BANDS];
	CHECK(![gStore soundFilters:&set forPresetId:@"builtin.nope"]);
	CHECK(![gStore soundFilters:&set forPresetId:nil]);
	CHECK(![gStore soundFilters:&set forPresetId:@"user.missing"]);
	CHECK(set.count == 77);
	CHECK(![gStore tenBandGains:gains forPresetId:@"builtin.nope"]);
	CHECK(![gStore tenBandGains:gains forPresetId:nil]);
	tearDownSuite();
}

static void testCustomBandsRoundTrip(void)
{
	setUpSuite();
	const int in[GEQ_NUM_BANDS] = {1, -2, 3, -4, 5, -6, 7, -8, 9, -10};
	NSString *pid = [gStore saveCustomBands:in forDeviceId:@"dev1"];
	CHECK([pid isEqualToString:@"user.custom.dev1"]);

	int out[GEQ_NUM_BANDS];
	CHECK([gStore tenBandGains:out forPresetId:pid]);
	for (int b = 0; b < GEQ_NUM_BANDS; b++)
		CHECK(out[b] == in[b]);

	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:pid]);
	CHECK(set.count == GEQ_NUM_BANDS);
	CHECK(set.filters[0].type == GEQ_FILTER_PEAK);
	CHECK_NEAR(set.filters[0].q, GEQ_BAND_Q, 1e-9);

	/* Upsert: still one entry, new gains. */
	const int again[GEQ_NUM_BANDS] = {12, 12, 12, 12, 12, 12, 12, 12, 12, 12};
	CHECK([[gStore saveCustomBands:again forDeviceId:@"dev1"] isEqualToString:pid]);
	[gStore saveCustomBands:in forDeviceId:@"dev2"];
	NSArray *user = [gDefaults arrayForKey:@"presets.user"];
	CHECK(user.count == 2);
	CHECK([gStore tenBandGains:out forPresetId:pid]);
	CHECK(out[0] == 12);
	NSDictionary *first = user[0];
	CHECK([first[@"name"] isEqualToString:@"Custom"]);

	/* Usable as the sound preset. */
	[gStore setSoundPresetId:pid forDeviceId:@"dev1" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK([[gStore profileForDeviceId:@"dev1"
	                             kind:GEQ_DEVICE_BLUETOOTH].soundPresetId isEqualToString:pid]);

	/* A user preset that is not 10 ISO peaks is not a graphic EQ. */
	[gDefaults setObject:@[
		@{@"id" : @"user.abc",
		  @"name" : @"Odd",
		  @"filters" : @[ pk(100, 3) ]}
	]
	              forKey:@"presets.user"];
	CHECK(![gStore tenBandGains:out forPresetId:@"user.abc"]);
	geq_filter_set odd;
	CHECK([gStore soundFilters:&odd forPresetId:@"user.abc"]);
	CHECK(odd.count == 1);
	tearDownSuite();
}

static void testCorrectionDecodes(void)
{
	setUpSuite();
	NSDictionary *profile = @{
		@"enabled" : @YES,
		@"correction" : @{
			@"source" : @"oratory1990",
			@"model" : @"HD 600",
			@"rig" : @"GRAS 43AG",
			@"fetchedAt" : [NSDate date],
			@"preampDb" : @(-6.5),
			@"filters" : @[
				pk(100, 2),
				@{@"type" : @"LSC",
				  @"freq" : @105,
				  @"gain" : @(-3),
				  @"q" : @0.7},
				@{@"type" : @"HSC",
				  @"freq" : @8000,
				  @"gain" : @4,
				  @"q" : @0.7}
			],
		},
	};
	[gDefaults setObject:profile forKey:@"profile.hd600"];
	TMBProfile *p = [gStore profileForDeviceId:@"hd600" kind:GEQ_DEVICE_WIRED];
	CHECK(p.hasCorrection);
	CHECK(p.correction.count == 3);
	CHECK_NEAR(p.correction.preamp_db, -6.5, 1e-9);
	CHECK(p.correction.filters[1].type == GEQ_FILTER_LOW_SHELF);
	CHECK(p.correction.filters[2].type == GEQ_FILTER_HIGH_SHELF);
	CHECK_NEAR(p.correction.filters[1].gain_db, -3, 1e-9);
	CHECK(p.soundPresetId != nil);

	/* Out-of-range values are clamped to the wire ranges; a missing q takes 0.7071,
	 * a missing `enabled` means enabled. */
	[gDefaults setObject:@{
		@"correction" : @{
			@"preampDb" : @(-99),
			@"filters" : @[
				@{@"type" : @"PK",
				  @"freq" : @5,
				  @"gain" : @50},
				@{@"type" : @"LP",
				  @"freq" : @99999}
			],
		}
	}
	              forKey:@"profile.clamp"];
	TMBProfile *c = [gStore profileForDeviceId:@"clamp" kind:GEQ_DEVICE_USB];
	CHECK(c.hasCorrection);
	CHECK(c.correction.count == 2);
	CHECK_NEAR(c.correction.filters[0].freq_hz, 20, 1e-9);
	CHECK_NEAR(c.correction.filters[0].gain_db, 24, 1e-9);
	CHECK_NEAR(c.correction.filters[0].q, 0.7071, 1e-9);
	CHECK_NEAR(c.correction.filters[1].freq_hz, 20000, 1e-9);
	CHECK_NEAR(c.correction.preamp_db, -25.5, 1e-9);
	tearDownSuite();
}

static void testCorruptProfileIsSkippedNotFatal(void)
{
	setUpSuite();
	/* The profile itself is a string. */
	[gDefaults setObject:@"garbage" forKey:@"profile.str"];
	TMBProfile *s = [gStore profileForDeviceId:@"str" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK(s.enabled);
	CHECK([s.soundPresetId isEqualToString:@"builtin.flat"]);
	CHECK(!s.hasCorrection);

	/* Wrong types inside, and filters that are strings. */
	[gDefaults setObject:@{
		@"enabled" : @"yes",
		@"soundPresetId" : @42,
		@"correction" : @{
			@"preampDb" : @"loud",
			@"filters" : @[
				@"junk", @7, pk(100, 1), @{@"type" : @"XX", @"freq" : @100},
				@{@"type" : @"PK"}, @{@"freq" : @100}
			],
		},
	}
	              forKey:@"profile.mix"];
	TMBProfile *m = [gStore profileForDeviceId:@"mix" kind:GEQ_DEVICE_SPEAKER];
	CHECK(!m.enabled); /* wrong type: the kind's default */
	CHECK([m.soundPresetId isEqualToString:@"builtin.flat"]);
	CHECK(m.hasCorrection);
	CHECK(m.correction.count == 1);
	CHECK_NEAR(m.correction.preamp_db, 0, 1e-9);

	/* filters is not an array: no correction. */
	[gDefaults setObject:@{@"correction" : @{@"filters" : @"nope"}} forKey:@"profile.nf"];
	CHECK(![gStore profileForDeviceId:@"nf" kind:GEQ_DEVICE_WIRED].hasCorrection);
	[gDefaults setObject:@{@"correction" : @"nope"} forKey:@"profile.nc"];
	CHECK(![gStore profileForDeviceId:@"nc" kind:GEQ_DEVICE_WIRED].hasCorrection);

	/* 40 filters: truncated to the 24-filter budget. */
	NSMutableArray *many = [NSMutableArray array];
	for (int i = 0; i < 40; i++)
		[many addObject:pk(100 + i, 1)];
	[gDefaults setObject:@{@"correction" : @{@"filters" : many}} forKey:@"profile.many"];
	TMBProfile *big = [gStore profileForDeviceId:@"many" kind:GEQ_DEVICE_WIRED];
	CHECK(big.hasCorrection);
	CHECK(big.correction.count == GEQ_MAX_FILTERS);

	/* presets.user: malformed entries are skipped, good ones survive. */
	[gDefaults setObject:@[
		@"junk",
		@{@"id" : @5,
		  @"name" : @"x",
		  @"filters" : @[]},
		@{@"id" : @"user.nofilters", @"name" : @"x"},
		@{@"id" : @"builtin.sneaky",
		  @"name" : @"x",
		  @"filters" : @[ pk(100, 1) ]},
		@{@"id" : @"user.good",
		  @"name" : @"Good",
		  @"filters" : @[ pk(100, 1) ]},
	]
	              forKey:@"presets.user"];
	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:@"user.good"]);
	CHECK(![gStore soundFilters:&set forPresetId:@"user.nofilters"]);
	CHECK(![gStore soundFilters:&set forPresetId:@"builtin.sneaky"]);

	/* presets.user itself the wrong type. */
	[gDefaults setObject:@"nope" forKey:@"presets.user"];
	CHECK(![gStore soundFilters:&set forPresetId:@"user.good"]);
	/* ...and saving over it recovers. */
	CHECK([gStore saveCustomBands:(int[GEQ_NUM_BANDS]){0} forDeviceId:@"d"] != nil);
	CHECK([gStore soundFilters:&set forPresetId:@"user.custom.d"]);
	tearDownSuite();
}

static void testDisabledFilterSkipped(void)
{
	setUpSuite();
	NSMutableDictionary *off = [pk(200, 5) mutableCopy];
	off[@"enabled"] = @NO;
	[gDefaults setObject:@{
		@"correction" : @{@"filters" : @[ pk(100, 1), off, pk(300, 2) ]}
	}
	              forKey:@"profile.d"];
	TMBProfile *p = [gStore profileForDeviceId:@"d" kind:GEQ_DEVICE_WIRED];
	CHECK(p.correction.count == 2);
	CHECK_NEAR(p.correction.filters[0].freq_hz, 100, 1e-9);
	CHECK_NEAR(p.correction.filters[1].freq_hz, 300, 1e-9);
	tearDownSuite();
}

static void testRecordSeenIsNewOnlyOnce(void)
{
	setUpSuite();
	CHECK([gStore recordSeenDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH name:@"Buds"]);
	CHECK(![gStore recordSeenDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH name:@"Buds Pro"]);
	NSDictionary *seen = [gDefaults dictionaryForKey:@"seen.bt1"];
	CHECK([seen[@"displayName"] isEqualToString:@"Buds Pro"]);
	CHECK([seen[@"kind"] intValue] == GEQ_DEVICE_BLUETOOTH);
	CHECK([seen[@"lastSeen"] isKindOfClass:[NSDate class]]);

	/* SpringBoard's only write is seen.<id>: nothing else may appear. */
	CHECK([gDefaults objectForKey:@"profile.bt1"] == nil);
	CHECK([gDefaults objectForKey:@"presets.user"] == nil);
	NSDictionary *domain = [gDefaults persistentDomainForName:gSuiteName];
	CHECK(domain.count == 1);
	CHECK(domain[@"seen.bt1"] != nil);

	/* A corrupt existing entry counts as new and is replaced. */
	[gDefaults setObject:@"junk" forKey:@"seen.bt2"];
	CHECK([gStore recordSeenDeviceId:@"bt2" kind:GEQ_DEVICE_USB name:@"DAC"]);
	CHECK([[gDefaults dictionaryForKey:@"seen.bt2"][@"displayName"] isEqualToString:@"DAC"]);
	tearDownSuite();
}

static void testGlobalInputDefaultsAndClamps(void)
{
	setUpSuite();
	geq_profile_input in = [gStore globalInput];
	CHECK(in.enabled == 1);
	CHECK(in.auto_preamp == 1);
	CHECK_NEAR(in.manual_preamp_db, 0, 1e-9);
	CHECK(in.target == GEQ_TARGET_AUTO);
	CHECK(in.process_audiomxd == 1);
	CHECK(in.process_mediaserverd == 1);
	CHECK(in.verbose == 0);
	CHECK(in.profile_enabled == 1);
	CHECK(in.correction == NULL);
	CHECK(in.sound == NULL);

	[gDefaults setDouble:40 forKey:@"preamp"];
	[gDefaults setInteger:9 forKey:@"target"];
	[gDefaults setBool:NO forKey:@"enabled"];
	[gDefaults setBool:NO forKey:@"autoPreamp"];
	[gDefaults setBool:NO forKey:@"audiomxd"];
	[gDefaults setBool:YES forKey:@"verbose"];
	in = [gStore globalInput];
	CHECK_NEAR(in.manual_preamp_db, 6, 1e-9);
	CHECK(in.target == GEQ_TARGET_AUTO); /* out of range: default */
	CHECK(in.enabled == 0);
	CHECK(in.auto_preamp == 0);
	CHECK(in.process_audiomxd == 0);
	CHECK(in.process_mediaserverd == 1);
	CHECK(in.verbose == 1);

	[gDefaults setDouble:-99 forKey:@"preamp"];
	[gDefaults setInteger:3 forKey:@"target"];
	in = [gStore globalInput];
	CHECK_NEAR(in.manual_preamp_db, -24, 1e-9);
	CHECK(in.target == GEQ_TARGET_ALL);

	/* Wrong types fall back to defaults. */
	[gDefaults setObject:@"x" forKey:@"preamp"];
	[gDefaults setObject:@"x" forKey:@"enabled"];
	[gDefaults setObject:@"x" forKey:@"target"];
	in = [gStore globalInput];
	CHECK_NEAR(in.manual_preamp_db, 0, 1e-9);
	CHECK(in.enabled == 1);
	CHECK(in.target == GEQ_TARGET_AUTO);
	tearDownSuite();
}

static void testFixRound1Hardening(void)
{
	setUpSuite();
	/* Truncation keeps the FIRST 24. */
	NSMutableArray *many = [NSMutableArray array];
	for (int i = 0; i < 40; i++)
		[many addObject:pk(100 + i, 1)];
	[gDefaults setObject:@{@"correction" : @{@"filters" : many}} forKey:@"profile.t"];
	TMBProfile *t = [gStore profileForDeviceId:@"t" kind:GEQ_DEVICE_WIRED];
	CHECK(t.correction.count == GEQ_MAX_FILTERS);
	CHECK_NEAR(t.correction.filters[0].freq_hz, 100, 1e-9);
	CHECK_NEAR(t.correction.filters[23].freq_hz, 123, 1e-9);

	/* NaN / Inf freq skipped. */
	NSMutableDictionary *nan = [pk(100, 1) mutableCopy];
	nan[@"freq"] = @(NAN);
	NSMutableDictionary *inf = [pk(100, 1) mutableCopy];
	inf[@"freq"] = @(INFINITY);
	[gDefaults setObject:@{
		@"correction" : @{@"filters" : @[ nan, inf, pk(500, 1) ]}
	}
	              forKey:@"profile.n"];
	TMBProfile *n = [gStore profileForDeviceId:@"n" kind:GEQ_DEVICE_WIRED];
	CHECK(n.correction.count == 1);
	CHECK_NEAR(n.correction.filters[0].freq_hz, 500, 1e-9);

	/* Wrong-typed `enabled` skips the filter. */
	NSMutableDictionary *bad = [pk(200, 1) mutableCopy];
	bad[@"enabled"] = @"no";
	[gDefaults setObject:@{
		@"correction" : @{@"filters" : @[ bad, pk(300, 1) ]}
	}
	              forKey:@"profile.e"];
	TMBProfile *e = [gStore profileForDeviceId:@"e" kind:GEQ_DEVICE_WIRED];
	CHECK(e.correction.count == 1);
	CHECK_NEAR(e.correction.filters[0].freq_hz, 300, 1e-9);

	/* A correction with no decodable filter is no correction; preamp ignored. */
	[gDefaults setObject:@{
		@"correction" : @{@"preampDb" : @(-6), @"filters" : @[]}
	}
	              forKey:@"profile.z"];
	CHECK(![gStore profileForDeviceId:@"z" kind:GEQ_DEVICE_WIRED].hasCorrection);
	[gDefaults setObject:@{
		@"correction" : @{@"preampDb" : @(-6), @"filters" : @[ bad, @"x" ]}
	}
	              forKey:@"profile.z2"];
	CHECK(![gStore profileForDeviceId:@"z2" kind:GEQ_DEVICE_WIRED].hasCorrection);

	/* saveCustomBands: clamps and NULL gains. */
	const int wild[GEQ_NUM_BANDS] = {13, -13, 100, -100, 0, 0, 0, 0, 0, 12};
	NSString *pid = [gStore saveCustomBands:wild forDeviceId:@"c"];
	int out[GEQ_NUM_BANDS];
	CHECK([gStore tenBandGains:out forPresetId:pid]);
	CHECK(out[0] == 12 && out[1] == -12 && out[2] == 12 && out[3] == -12 && out[9] == 12);
	CHECK([gStore saveCustomBands:NULL forDeviceId:@"c"] == nil);
	tearDownSuite();

	/* A store with no suite reads defaults and ignores writes. */
	TMBStore *none = [[TMBStore alloc] initWithDefaults:nil];
	[none setProfileEnabled:NO forDeviceId:@"x" kind:GEQ_DEVICE_WIRED];
	CHECK([none profileForDeviceId:@"x" kind:GEQ_DEVICE_WIRED].enabled);
	CHECK([none globalInput].enabled == 1);
}

int main(void)
{
	@autoreleasepool {
		RUN(testSpeakerDefaultsDisabled);
		RUN(testBuiltinPresetIdsResolve);
		RUN(testUnknownPresetIdIsNo);
		RUN(testCustomBandsRoundTrip);
		RUN(testCorrectionDecodes);
		RUN(testCorruptProfileIsSkippedNotFatal);
		RUN(testDisabledFilterSkipped);
		RUN(testRecordSeenIsNewOnlyOnce);
		RUN(testGlobalInputDefaultsAndClamps);
		RUN(testFixRound1Hardening);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
