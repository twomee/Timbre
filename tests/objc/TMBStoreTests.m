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

	/* A stored newDeviceDefaultPresetId (the old global) is ignored. */
	[gDefaults setObject:@"builtin.rock" forKey:@"newDeviceDefaultPresetId"];
	CHECK([[gStore profileForDeviceId:@"new" kind:GEQ_DEVICE_WIRED].soundPresetId
	        isEqualToString:@"builtin.flat"]);

	/* Empty id: default profile, no writes. */
	TMBProfile *empty = [gStore profileForDeviceId:@"" kind:GEQ_DEVICE_USB];
	CHECK(empty.enabled);
	[gStore setProfileEnabled:NO forDeviceId:@"" kind:GEQ_DEVICE_USB];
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
	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.bass-boost"]);
	CHECK(set.count == GEQ_NUM_BANDS);
	int found = 0;
	for (int i = 0; i < geq_preset_count; i++) {
		if (strcmp(geq_presets[i].name, "Bass Boost") != 0) continue;
		found = 1;
		for (int b = 0; b < GEQ_NUM_BANDS; b++)
			CHECK_NEAR(set.filters[b].gain_db, geq_presets[i].gains_db[b], 1e-9);
	}
	CHECK(found);

	/* Every built-in resolves under its slug, with hyphenated names too. */
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.hip-hop"]);
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.v-shape"]);
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.spoken-word"]);
	CHECK([gStore soundFilters:&set forPresetId:@"builtin.flat"]);
	for (int b = 0; b < set.count; b++)
		CHECK_NEAR(set.filters[b].gain_db, 0, 1e-9);
	tearDownSuite();
}

static void testUnknownPresetIdIsNo(void)
{
	setUpSuite();
	geq_filter_set set;
	set.count = 77;
	CHECK(![gStore soundFilters:&set forPresetId:@"builtin.nope"]);
	CHECK(![gStore soundFilters:&set forPresetId:nil]);
	CHECK(![gStore soundFilters:&set forPresetId:@"user.missing"]);
	CHECK(set.count == 77);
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
	NSString *recovered = [gStore addUserPresetNamed:@"R" filters:@[ pk(100, 1) ]];
	CHECK(recovered != nil);
	CHECK([gStore soundFilters:&set forPresetId:recovered]);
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

	/* New only if the write stuck: a store whose suite failed to open never
	 * reports a device as new (SpringBoard would offer it on every sighting). */
	TMBStore *none = [[TMBStore alloc] initWithDefaults:nil];
	CHECK(![none recordSeenDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH name:@"Buds"]);
	CHECK(![none recordSeenDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH name:@"Buds"]);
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

	tearDownSuite();

	/* A store with no suite reads defaults and ignores writes. */
	TMBStore *none = [[TMBStore alloc] initWithDefaults:nil];
	[none setProfileEnabled:NO forDeviceId:@"x" kind:GEQ_DEVICE_WIRED];
	CHECK([none profileForDeviceId:@"x" kind:GEQ_DEVICE_WIRED].enabled);
	CHECK([none globalInput].enabled == 1);
}

#pragma mark - app-facing API

static NSString *gFlatBuiltinId = @"builtin.flat";

static void testAddRenameDeleteUserPreset(void)
{
	setUpSuite();
	NSString *pid = [gStore addUserPresetNamed:@"Late night"
	                                   filters:@[ pk(100, 3), pk(1000, -2) ]];
	CHECK([pid hasPrefix:@"user."]);
	NSArray *list = [gStore userPresets];
	CHECK(list.count == 1);
	CHECK([list[0][@"id"] isEqualToString:pid]);
	CHECK([list[0][@"name"] isEqualToString:@"Late night"]);
	CHECK([list[0][@"filters"] count] == 2);

	CHECK([gStore renameUserPreset:pid to:@"  Day  "]);
	CHECK([[gStore userPresets][0][@"name"] isEqualToString:@"Day"]);
	CHECK(![gStore renameUserPreset:pid to:@" "]);
	CHECK(![gStore renameUserPreset:@"user.nope" to:@"x"]);
	CHECK(![gStore renameUserPreset:@"builtin.flat" to:@"x"]);
	CHECK([[gStore userPresets][0][@"name"] isEqualToString:@"Day"]);

	/* The preset is usable as a sound. */
	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:pid]);
	CHECK(set.count == 2);

	CHECK([gStore deleteUserPreset:pid]);
	CHECK([gStore userPresets].count == 0);
	CHECK(![gStore deleteUserPreset:pid]);
	CHECK(![gStore deleteUserPreset:@"builtin.rock"]);
	tearDownSuite();
}

static void testAddUserPresetRejectsEmptyNameAndBadFilters(void)
{
	setUpSuite();
	CHECK([gStore addUserPresetNamed:@"  " filters:@[ pk(100, 3) ]] == nil);
	CHECK([gStore addUserPresetNamed:@"" filters:@[ pk(100, 3) ]] == nil);
	CHECK([gStore addUserPresetNamed:@"Bad" filters:@[ @{@"type" : @"XX"} ]] == nil);
	CHECK([gStore addUserPresetNamed:@"Empty" filters:@[]] == nil);
	CHECK([gDefaults persistentDomainForName:gSuiteName].count == 0);
	CHECK([gStore userPresets].count == 0);
	tearDownSuite();
}

static void testDeletePresetResetsProfilesUsingIt(void)
{
	setUpSuite();
	NSString *pid = [gStore addUserPresetNamed:@"Mine" filters:@[ pk(100, 3) ]];
	NSString *other = [gStore addUserPresetNamed:@"Other" filters:@[ pk(200, 3) ]];
	[gStore setSoundPresetId:pid forDeviceId:@"a" kind:GEQ_DEVICE_WIRED];
	[gStore setSoundPresetId:other forDeviceId:@"b" kind:GEQ_DEVICE_WIRED];
	[gStore setSoundPresetId:pid forDeviceId:@"c" kind:GEQ_DEVICE_WIRED];
	[gStore setProfileEnabled:NO forDeviceId:@"c" kind:GEQ_DEVICE_WIRED];
	CHECK([gStore deleteUserPreset:pid]);

	/* The key is removed, so the profile resolves to Flat. */
	CHECK([[gDefaults dictionaryForKey:@"profile.a"] objectForKey:@"soundPresetId"] == nil);
	CHECK([[gStore profileForDeviceId:@"a" kind:GEQ_DEVICE_WIRED].soundPresetId
	        isEqualToString:gFlatBuiltinId]);
	/* Others are untouched, including a profile's other keys. */
	CHECK([[gStore profileForDeviceId:@"b"
	                             kind:GEQ_DEVICE_WIRED].soundPresetId isEqualToString:other]);
	CHECK(![gStore profileForDeviceId:@"c" kind:GEQ_DEVICE_WIRED].enabled);

	tearDownSuite();
}

/* A device with no Sound plays Flat, whatever an old store value says. */
static void testNoSoundPlaysFlat(void)
{
	setUpSuite();
	[gDefaults setObject:@"user.x" forKey:@"newDeviceDefaultPresetId"];
	CHECK([[gStore profileForDeviceId:@"n" kind:GEQ_DEVICE_WIRED].soundPresetId
	        isEqualToString:@"builtin.flat"]);
	tearDownSuite();
}

/* Deleting a preset makes its users fall back to Flat. */
static void testDeletedPresetFallsBackToFlat(void)
{
	setUpSuite();
	NSString *pid = [gStore addUserPresetNamed:@"Mine" filters:@[ pk(100, 3) ]];
	[gStore setSoundPresetId:pid forDeviceId:@"d" kind:GEQ_DEVICE_WIRED];
	CHECK([gStore deleteUserPreset:pid]);
	CHECK([[gStore profileForDeviceId:@"d" kind:GEQ_DEVICE_WIRED].soundPresetId
	        isEqualToString:@"builtin.flat"]);
	tearDownSuite();
}

static void testSetCorrectionRoundTripAndClear(void)
{
	setUpSuite();
	NSDictionary *c = @{
		@"source" : @"oratory1990",
		@"model" : @"Model X",
		@"rig" : @"GRAS",
		@"fetchedAt" : [NSDate date],
		@"preampDb" : @(-4.2),
		@"filters" : @[ pk(100, 3), pk(1000, -2), pk(5000, 1) ],
	};
	[gStore setCorrection:c forDeviceId:@"bt.x" kind:GEQ_DEVICE_BLUETOOTH];
	TMBProfile *p = [gStore profileForDeviceId:@"bt.x" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK(p.hasCorrection);
	CHECK(p.correction.count == 3);
	CHECK_NEAR(p.correction.preamp_db, -4.2, 1e-9);
	NSDictionary *back = [gStore correctionDictForDeviceId:@"bt.x"];
	CHECK([back[@"model"] isEqualToString:@"Model X"]);
	CHECK([back[@"filters"] count] == 3);
	CHECK([gStore correctionDictForDeviceId:@"other"] == nil);

	/* A correction that decodes to nothing is refused; the old one stays. */
	[gStore setCorrection:@{
		@"filters" : @[ @{@"type" : @"XX"} ]
	}
	          forDeviceId:@"bt.x"
	                 kind:GEQ_DEVICE_BLUETOOTH];
	CHECK([gStore profileForDeviceId:@"bt.x" kind:GEQ_DEVICE_BLUETOOTH].correction.count == 3);

	[gStore setCorrection:nil forDeviceId:@"bt.x" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK(![gStore profileForDeviceId:@"bt.x" kind:GEQ_DEVICE_BLUETOOTH].hasCorrection);
	CHECK([gStore correctionDictForDeviceId:@"bt.x"] == nil);
	/* Clearing keeps the other profile keys. */
	CHECK([gDefaults dictionaryForKey:@"profile.bt.x"][@"enabled"] != nil);

	/* An empty device id writes nothing. */
	[gStore setCorrection:c forDeviceId:@"" kind:GEQ_DEVICE_BLUETOOTH];
	CHECK([gStore correctionDictForDeviceId:@""] == nil);
	tearDownSuite();
}

static void testSeenDevicesNewestFirstAndForget(void)
{
	setUpSuite();
	/* SpringBoard's writer; lastSeen is backdated so ordering and "newer than
	 * the hide time" are deterministic. */
	NSDate *t0 = [NSDate dateWithTimeIntervalSinceNow:-300];
	[gDefaults setObject:@{
		@"kind" : @1,
		@"displayName" : @"A",
		@"lastSeen" : t0
	}
	              forKey:@"seen.A"];
	[gDefaults setObject:@{
		@"kind" : @2,
		@"displayName" : @"B",
		@"lastSeen" : [t0 dateByAddingTimeInterval:60]
	}
	              forKey:@"seen.B"];
	[gDefaults setObject:@"junk" forKey:@"seen.C"];
	NSArray *seen = [gStore seenDevices];
	CHECK(seen.count == 2);
	CHECK([seen[0][@"deviceId"] isEqualToString:@"B"]);
	CHECK([seen[1][@"deviceId"] isEqualToString:@"A"]);
	CHECK([seen[0][@"displayName"] isEqualToString:@"B"]);
	CHECK([seen[0][@"kind"] intValue] == 2);
	CHECK([seen[0][@"lastSeen"] isKindOfClass:[NSDate class]]);

	[gStore setProfileEnabled:NO forDeviceId:@"A" kind:GEQ_DEVICE_BLUETOOTH];
	[gStore forgetDeviceId:@"A"];
	seen = [gStore seenDevices];
	CHECK(seen.count == 1);
	CHECK([seen[0][@"deviceId"] isEqualToString:@"B"]);
	CHECK([gDefaults objectForKey:@"profile.A"] == nil);
	CHECK([gDefaults dictionaryForKey:@"hiddenDevices"][@"A"] != nil);
	/* SpringBoard's record is not ours to delete. */
	CHECK([gDefaults dictionaryForKey:@"seen.A"] != nil);

	/* It comes back the next time it connects. */
	[gStore recordSeenDeviceId:@"A" kind:GEQ_DEVICE_BLUETOOTH name:@"A"];
	seen = [gStore seenDevices];
	CHECK(seen.count == 2);
	CHECK([seen[0][@"deviceId"] isEqualToString:@"A"]);
	CHECK([seen[1][@"deviceId"] isEqualToString:@"B"]);

	[gStore forgetDeviceId:@""]; /* no-op */
	CHECK([gStore seenDevices].count == 2);
	tearDownSuite();
}

static void testGlobalSettersClamp(void)
{
	setUpSuite();
	[gStore setPreamp:99];
	CHECK_NEAR([gStore globalInput].manual_preamp_db, 6.0, 1e-9);
	[gStore setPreamp:-99];
	CHECK_NEAR([gStore globalInput].manual_preamp_db, -24.0, 1e-9);
	[gStore setPreamp:-3.5];
	CHECK_NEAR([gStore globalInput].manual_preamp_db, -3.5, 1e-9);
	[gStore setPreamp:NAN]; /* not written */
	CHECK_NEAR([gStore globalInput].manual_preamp_db, -3.5, 1e-9);

	[gStore setTarget:9];
	CHECK([[gDefaults objectForKey:@"target"] intValue] == 0);
	[gStore setTarget:3];
	CHECK([gStore globalInput].target == GEQ_TARGET_ALL);
	[gStore setTarget:-1];
	CHECK([[gDefaults objectForKey:@"target"] intValue] == 0);

	[gStore setAutoPreamp:NO];
	[gStore setAudiomxd:NO];
	[gStore setMediaserverd:NO];
	[gStore setVerbose:YES];
	[gStore setMasterEnabled:NO];
	geq_profile_input in = [gStore globalInput];
	CHECK(!in.auto_preamp && !in.process_audiomxd && !in.process_mediaserverd);
	CHECK(in.verbose && !in.enabled);

	tearDownSuite();
}

static void testFilterDictsForBuiltinAndUser(void)
{
	setUpSuite();
	NSArray *bass = [gStore filterDictsForPresetId:@"builtin.bass-boost"];
	CHECK(bass.count == GEQ_NUM_BANDS);
	for (int b = 0; b < GEQ_NUM_BANDS && bass.count == GEQ_NUM_BANDS; b++) {
		CHECK([bass[b][@"type"] isEqualToString:@"PK"]);
		CHECK_NEAR([bass[b][@"freq"] doubleValue], geq_band_freqs[b], 1e-9);
		CHECK_NEAR([bass[b][@"q"] doubleValue], GEQ_BAND_Q, 1e-9);
	}
	CHECK([bass[0][@"gain"] doubleValue] > 0);

	NSString *pid = [gStore addUserPresetNamed:@"U" filters:@[ pk(100, 3), pk(1000, -2) ]];
	NSArray *user = [gStore filterDictsForPresetId:pid];
	CHECK(user.count == 2);
	CHECK_NEAR([user[1][@"gain"] doubleValue], -2.0, 1e-9);

	CHECK([gStore filterDictsForPresetId:@"builtin.nope"] == nil);
	CHECK([gStore filterDictsForPresetId:@"user.nope"] == nil);
	CHECK([gStore filterDictsForPresetId:nil] == nil);
	tearDownSuite();
}

static void testRenameDeleteMissingPresetWriteNothing(void)
{
	setUpSuite();
	/* Absent list. */
	[gStore setSoundPresetId:@"user.ghost" forDeviceId:@"dev" kind:GEQ_DEVICE_WIRED];
	CHECK(![gStore renameUserPreset:@"user.ghost" to:@"x"]);
	CHECK(![gStore deleteUserPreset:@"user.ghost"]);
	CHECK([gDefaults objectForKey:@"presets.user"] == nil);
	CHECK([[gDefaults dictionaryForKey:@"profile.dev"][@"soundPresetId"]
	        isEqualToString:@"user.ghost"]);

	/* Corrupt list: left exactly as it is. */
	[gDefaults setObject:@"junk" forKey:@"presets.user"];
	CHECK(![gStore renameUserPreset:@"user.ghost" to:@"x"]);
	CHECK(![gStore deleteUserPreset:@"user.ghost"]);
	CHECK([[gDefaults objectForKey:@"presets.user"] isEqual:@"junk"]);

	/* A well-formed list without the id is untouched, and duplicates all go. */
	NSDictionary *a = @{@"id" : @"user.a", @"name" : @"A", @"filters" : @[ pk(100, 1) ]};
	[gDefaults setObject:@[ a, a ] forKey:@"presets.user"];
	CHECK(![gStore deleteUserPreset:@"user.b"]);
	CHECK([[gDefaults arrayForKey:@"presets.user"] count] == 2);
	CHECK([gStore deleteUserPreset:@"user.a"]);
	CHECK([[gDefaults arrayForKey:@"presets.user"] count] == 0);
	tearDownSuite();
}

static void testAppReadsAreSanitized(void)
{
	setUpSuite();
	NSDictionary *off = @{@"type" : @"PK", @"freq" : @100, @"enabled" : @NO};
	NSMutableArray *many = [NSMutableArray arrayWithObjects:@"junk", @7, off, pk(100, 99), nil];
	for (int i = 0; i < 30; i++)
		[many addObject:pk(200 + i, 1)];
	[gDefaults setObject:@[
		@"notadict",
		@{@"id" : @"user.a", @"name" : @"A", @"filters" : many},
		@{@"id" : @"user.nofilters", @"name" : @"N"},
		@{@"id" : @"builtin.x",
		  @"name" : @"B",
		  @"filters" : @[ pk(100, 1) ]},
	]
	              forKey:@"presets.user"];
	NSArray *list = [gStore userPresets];
	CHECK(list.count == 1);
	NSArray *filters = list[0][@"filters"];
	CHECK(filters.count == GEQ_MAX_FILTERS);
	for (id f in filters)
		CHECK([f isKindOfClass:[NSDictionary class]]);
	CHECK_NEAR([filters[0][@"gain"] doubleValue], GEQ_GAIN_LIMIT_DB, 1e-9);
	NSArray *dicts = [gStore filterDictsForPresetId:@"user.a"];
	CHECK(dicts.count == GEQ_MAX_FILTERS);
	for (id f in dicts)
		CHECK([f isKindOfClass:[NSDictionary class]]);

	/* Correction: bad filters dropped, preamp clamped; unusable = nil. */
	[gDefaults setObject:@{
		@"correction" : @{
			@"model" : @"M",
			@"preampDb" : @(-40),
			@"filters" : @[ @"junk", pk(100, 3) ]
		}
	}
	              forKey:@"profile.c"];
	NSDictionary *c = [gStore correctionDictForDeviceId:@"c"];
	CHECK([c[@"filters"] count] == 1);
	CHECK([c[@"filters"][0] isKindOfClass:[NSDictionary class]]);
	CHECK_NEAR([c[@"preampDb"] doubleValue], -GEQ_PREAMP_LIMIT_DB, 1e-9);
	CHECK([c[@"model"] isEqualToString:@"M"]);

	/* A seen entry with an out-of-range kind is not passed through. */
	[gDefaults setObject:@{
		@"kind" : @99,
		@"displayName" : @"X",
		@"lastSeen" : [NSDate date]
	}
	              forKey:@"seen.X"];
	NSArray *seen = [gStore seenDevices];
	CHECK(seen.count == 1);
	CHECK([seen[0][@"kind"] intValue] == GEQ_DEVICE_OTHER);
	tearDownSuite();
}

static void testSetUserPresetFiltersUpserts(void)
{
	setUpSuite();
	/* Creates the entry, with the given name, at the given id. */
	CHECK([gStore setUserPresetFilters:@[ pk(100, 3) ]
	                       forPresetId:@"user.custom.bt.X"
	                         nameIfNew:@"Custom"]);
	NSArray *list = [gStore userPresets];
	CHECK(list.count == 1);
	CHECK([list[0][@"id"] isEqualToString:@"user.custom.bt.X"]);
	CHECK([list[0][@"name"] isEqualToString:@"Custom"]);
	CHECK([list[0][@"filters"] count] == 1);

	/* Updates in place: the name stays, the filters are replaced (clamped). */
	CHECK([gStore renameUserPreset:@"user.custom.bt.X" to:@"Mine"]);
	NSArray *two = @[ pk(200, 99), pk(300, 1) ];
	CHECK([gStore setUserPresetFilters:two
	                       forPresetId:@"user.custom.bt.X"
	                         nameIfNew:@"Custom"]);
	list = [gStore userPresets];
	CHECK(list.count == 1);
	CHECK([list[0][@"name"] isEqualToString:@"Mine"]);
	CHECK([list[0][@"filters"] count] == 2);
	CHECK_NEAR([list[0][@"filters"][0][@"gain"] doubleValue], GEQ_GAIN_LIMIT_DB, 1e-9);

	/* An empty list is a valid (flat) preset. */
	CHECK([gStore setUserPresetFilters:@[]
	                       forPresetId:@"user.custom.bt.X"
	                         nameIfNew:@"Custom"]);
	CHECK([[gStore filterDictsForPresetId:@"user.custom.bt.X"] count] == 0);

	/* Refused, nothing written: built-in or malformed id, blank new name,
	 * filters that are all invalid. */
	NSArray *before = [gDefaults arrayForKey:@"presets.user"];
	CHECK(![gStore setUserPresetFilters:@[ pk(100, 1) ]
	                        forPresetId:@"builtin.flat"
	                          nameIfNew:@"X"]);
	CHECK(![gStore setUserPresetFilters:@[ pk(100, 1) ] forPresetId:@"user." nameIfNew:@"X"]);
	CHECK(![gStore setUserPresetFilters:@[ pk(100, 1) ]
	                        forPresetId:@"user.new"
	                          nameIfNew:@" "]);
	NSArray *junk = @[ @"junk" ];
	CHECK(![gStore setUserPresetFilters:junk forPresetId:@"user.custom.bt.X" nameIfNew:@"C"]);
	CHECK([[gDefaults arrayForKey:@"presets.user"] isEqual:before]);

	/* A corrupt list is not overwritten. */
	[gDefaults setObject:@"junk" forKey:@"presets.user"];
	CHECK(![gStore setUserPresetFilters:@[ pk(100, 1) ] forPresetId:@"user.a" nameIfNew:@"A"]);
	CHECK([[gDefaults objectForKey:@"presets.user"] isEqual:@"junk"]);
	tearDownSuite();
}

static void testBuiltinPresetsListsEveryBuiltin(void)
{
	setUpSuite();
	NSArray *list = [gStore builtinPresets];
	CHECK((int)list.count == geq_preset_count);
	for (int i = 0; i < geq_preset_count && i < (int)list.count; i++) {
		NSString *pid = [TMBStore builtinPresetIdForName:geq_presets[i].name];
		CHECK([list[i][@"id"] isEqualToString:pid]);
		CHECK([list[i][@"name"] isEqualToString:@(geq_presets[i].name)]);
		CHECK([list[i][@"filters"] isEqual:[gStore filterDictsForPresetId:pid]]);
	}
	CHECK([list[0][@"id"] isEqualToString:@"builtin.flat"]);
	tearDownSuite();
}

/* The app's master switch and quick actions write the global `enabled`, and
 * nothing else: the profiles keep their own switches. */
static void testSetMasterEnabledRoundTrips(void)
{
	setUpSuite();
	CHECK([gStore globalInput].enabled == 1); /* absent: on */
	[gStore setProfileEnabled:YES forDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH];
	NSDictionary *profileBefore = [gDefaults dictionaryForKey:@"profile.bt1"];

	[gStore setMasterEnabled:NO];
	CHECK([gStore globalInput].enabled == 0);
	CHECK([[gDefaults objectForKey:@"enabled"] isEqual:@NO]);
	[gStore setMasterEnabled:NO]; /* idempotent */
	CHECK([gStore globalInput].enabled == 0);
	[gStore setMasterEnabled:YES];
	CHECK([gStore globalInput].enabled == 1);
	CHECK([[gDefaults objectForKey:@"enabled"] isEqual:@YES]);

	/* Only `enabled` changed: the profile is untouched. */
	CHECK([[gDefaults dictionaryForKey:@"profile.bt1"] isEqual:profileBefore]);
	CHECK([gStore profileForDeviceId:@"bt1" kind:GEQ_DEVICE_BLUETOOTH].enabled);

	/* A corrupt stored value is overwritten by the next write. */
	[gDefaults setObject:@"junk" forKey:@"enabled"];
	[gStore setMasterEnabled:NO];
	CHECK([gStore globalInput].enabled == 0);
	tearDownSuite();
}

/* offerCorrectionForNewDevices (docs/STORE.md): a global, YES when absent or
 * not a bool-like value, written by the app only. Writing it touches no other key. */
static void testOfferSettingRoundTripsDefaultYes(void)
{
	setUpSuite();
	CHECK([gStore offerCorrectionForNewDevices]); /* absent: on */
	[gDefaults setObject:@"junk" forKey:@"offerCorrectionForNewDevices"];
	CHECK([gStore offerCorrectionForNewDevices]); /* wrong type: the default */

	[gStore setMasterEnabled:YES];
	NSDictionary *before = [gDefaults persistentDomainForName:gSuiteName];
	[gStore setOfferCorrectionForNewDevices:NO];
	CHECK(![gStore offerCorrectionForNewDevices]);
	CHECK([[gDefaults objectForKey:@"offerCorrectionForNewDevices"] isEqual:@NO]);
	NSMutableDictionary *after = [[gDefaults persistentDomainForName:gSuiteName] mutableCopy];
	after[@"offerCorrectionForNewDevices"] = before[@"offerCorrectionForNewDevices"];
	CHECK([after isEqual:before]); /* only that key changed */

	[gStore setOfferCorrectionForNewDevices:YES];
	CHECK([gStore offerCorrectionForNewDevices]);
	CHECK([[gDefaults objectForKey:@"offerCorrectionForNewDevices"] isEqual:@YES]);

	/* A nil-suite store reads the default and ignores the write. */
	TMBStore *readOnly = [[TMBStore alloc] initWithDefaults:nil];
	[readOnly setOfferCorrectionForNewDevices:NO];
	CHECK([readOnly offerCorrectionForNewDevices]);
	tearDownSuite();
}

/* Free text is trimmed and capped (docs/STORE.md): preset names at 64 UTF-16
 * units, a correction's source, model and rig at 128, never splitting a
 * character. A paste of a few hundred KB can't bloat every profile read. */
static void testFreeTextIsCapped(void)
{
	setUpSuite();
	NSString *longName = [@"" stringByPaddingToLength:300 withString:@"n" startingAtIndex:0];
	NSString *pid = [gStore addUserPresetNamed:longName filters:@[ pk(100, 3) ]];
	NSDictionary *saved = [gStore userPresets][0];
	CHECK([saved[@"name"] length] == TMBMaxPresetNameLength);

	CHECK([gStore renameUserPreset:pid to:[@"  " stringByAppendingString:longName]]);
	CHECK([[gStore userPresets][0][@"name"] length] == TMBMaxPresetNameLength);

	/* A character that would straddle the limit is left out whole. */
	NSString *emoji =
	        [[@"" stringByPaddingToLength:63 withString:@"e"
	                      startingAtIndex:0] stringByAppendingString:@"\U0001F3A7tail"];
	CHECK([gStore renameUserPreset:pid to:emoji]);
	NSString *cut = [gStore userPresets][0][@"name"];
	CHECK(cut.length == 63);
	CHECK([cut canBeConvertedToEncoding:NSUTF8StringEncoding]);

	CHECK([gStore setUserPresetFilters:@[ pk(200, 1) ]
	                       forPresetId:@"user.custom.dev"
	                         nameIfNew:longName]);
	CHECK([[gStore userPresets][1][@"name"] length] == TMBMaxPresetNameLength);

	NSString *longText = [@"" stringByPaddingToLength:5000 withString:@"m" startingAtIndex:0];
	[gStore setCorrection:@{
		@"source" : longText,
		@"model" : [@" " stringByAppendingString:longText],
		@"rig" : longText,
		@"filters" : @[ pk(100, -2) ]
	}
	          forDeviceId:@"dev"
	                 kind:GEQ_DEVICE_WIRED];
	NSDictionary *c = [gStore correctionDictForDeviceId:@"dev"];
	CHECK([c[@"source"] length] == TMBMaxCorrectionTextLength);
	CHECK([c[@"model"] length] == TMBMaxCorrectionTextLength);
	CHECK([c[@"rig"] length] == TMBMaxCorrectionTextLength);
	CHECK([c[@"model"] characterAtIndex:0] == 'm');
	tearDownSuite();
}

/* One naming rule for the Sound (TimbreKit's SoundNaming mirrors it). */
static void testSoundNameRule(void)
{
	CHECK([[TMBStore soundNameForPresetId:@"user.a"
	                           storedName:@"Late night"] isEqualToString:@"Late night"]);
	CHECK([[TMBStore soundNameForPresetId:@"user.a"
	                           storedName:@"  "] isEqualToString:@"Untitled"]);
	CHECK([[TMBStore soundNameForPresetId:@"user.custom.bt.AA"
	                           storedName:nil] isEqualToString:@"Custom"]);
	CHECK([[TMBStore soundNameForPresetId:@"user.gone"
	                           storedName:nil] isEqualToString:@"Missing preset"]);
	CHECK([[TMBStore soundNameForPresetId:nil
	                           storedName:nil] isEqualToString:@"Missing preset"]);
}

#pragma mark - headphones

static NSDictionary *storedProfile(NSString *deviceId)
{
	return [gDefaults dictionaryForKey:[@"profile." stringByAppendingString:deviceId]];
}

/* The active headphones' Sound and Correction are the profile's; Default (no
 * active id) uses the profile's own keys. */
static void testHeadphonesResolveActiveSoundAndCorrection(void)
{
	setUpSuite();
	[gDefaults setObject:@{
		@"soundPresetId" : @"builtin.rock",
		@"correction" : @{@"filters" : @[ pk(100, 2) ]},
		@"headphones" : @[
			@{
				@"id" : @"hp.A",
				@"name" : @"KZ ZSN",
				@"soundPresetId" : @"builtin.vocal",
				@"correction" : @{
					@"preampDb" : @(-2),
					@"filters" : @[ pk(200, 1), pk(300, 1) ]
				}
			},
			@{@"id" : @"hp.B", @"name" : @"Plain"},
		],
		@"activeHeadphones" : @"hp.A",
	}
	              forKey:@"profile.usb"];

	TMBProfile *p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([p.headphonesId isEqualToString:@"hp.A"]);
	CHECK([p.soundPresetId isEqualToString:@"builtin.vocal"]);
	CHECK(p.hasCorrection);
	CHECK(p.correction.count == 2);
	CHECK_NEAR(p.correction.preamp_db, -2, 1e-9);
	CHECK([[gStore activeHeadphonesIdForDeviceId:@"usb"] isEqualToString:@"hp.A"]);
	CHECK([[gStore correctionDictForDeviceId:@"usb"][@"filters"] count] == 2);

	/* New headphones start Flat with no correction. */
	CHECK([gStore setActiveHeadphones:@"hp.B" forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([p.headphonesId isEqualToString:@"hp.B"]);
	CHECK([p.soundPresetId isEqualToString:@"builtin.flat"]);
	CHECK(!p.hasCorrection);
	CHECK([gStore correctionDictForDeviceId:@"usb"] == nil);

	/* Default: the profile's own keys. */
	CHECK([gStore setActiveHeadphones:nil forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK(storedProfile(@"usb")[@"activeHeadphones"] == nil);
	p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK(p.headphonesId == nil);
	CHECK([p.soundPresetId isEqualToString:@"builtin.rock"]);
	CHECK(p.correction.count == 1);
	CHECK([gStore activeHeadphonesIdForDeviceId:@"usb"] == nil);

	/* An unknown id is refused and changes nothing. */
	CHECK(![gStore setActiveHeadphones:@"hp.nope" forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK([gStore activeHeadphonesIdForDeviceId:@"usb"] == nil);
	CHECK(![gStore setActiveHeadphones:@"hp.A" forDeviceId:@"" kind:GEQ_DEVICE_USB]);
	/* Selecting Default never creates a profile. */
	CHECK([gStore setActiveHeadphones:nil forDeviceId:@"fresh" kind:GEQ_DEVICE_USB]);
	CHECK(storedProfile(@"fresh") == nil);

	/* The list, in stored order, without Default. */
	NSArray *list = [gStore headphonesForDeviceId:@"usb"];
	CHECK(list.count == 2);
	CHECK([list[0][@"id"] isEqualToString:@"hp.A"]);
	CHECK([list[0][@"name"] isEqualToString:@"KZ ZSN"]);
	CHECK([list[1][@"id"] isEqualToString:@"hp.B"]);
	CHECK([list[0] count] == 2); /* {id, name} only */
	CHECK([gStore headphonesForDeviceId:@""].count == 0);
	CHECK([gStore headphonesForDeviceId:@"fresh"].count == 0);
	tearDownSuite();
}

/* Review Focus 1: an active id naming no entry resolves Default, never crashes. */
static void testStaleActiveIdResolvesDefault(void)
{
	setUpSuite();
	[gDefaults setObject:@{
		@"soundPresetId" : @"builtin.rock",
		@"headphones" : @[
			@{@"id" : @"hp.A", @"name" : @"A", @"soundPresetId" : @"builtin.vocal"}
		],
		@"activeHeadphones" : @"hp.gone",
	}
	              forKey:@"profile.wired"];
	TMBProfile *p = [gStore profileForDeviceId:@"wired" kind:GEQ_DEVICE_WIRED];
	CHECK(p.headphonesId == nil);
	CHECK([p.soundPresetId isEqualToString:@"builtin.rock"]);
	CHECK([gStore activeHeadphonesIdForDeviceId:@"wired"] == nil);

	/* Setters then write Default, not a ghost entry. */
	[gStore setSoundPresetId:@"builtin.loudness" forDeviceId:@"wired" kind:GEQ_DEVICE_WIRED];
	CHECK([storedProfile(@"wired")[@"soundPresetId"] isEqualToString:@"builtin.loudness"]);
	CHECK([storedProfile(@"wired")[@"headphones"] count] == 1);

	/* Wrong types: a non-string active id, a non-array list. */
	[gDefaults setObject:@{
		@"soundPresetId" : @"builtin.rock",
		@"headphones" : @"nope",
		@"activeHeadphones" : @42,
	}
	              forKey:@"profile.wired"];
	p = [gStore profileForDeviceId:@"wired" kind:GEQ_DEVICE_WIRED];
	CHECK(p.headphonesId == nil);
	CHECK([p.soundPresetId isEqualToString:@"builtin.rock"]);
	CHECK([gStore headphonesForDeviceId:@"wired"].count == 0);
	CHECK([gStore activeHeadphonesIdForDeviceId:@"wired"] == nil);
	/* A corrupt list is replaced by the first add. */
	NSString *hp = [gStore addHeadphonesNamed:@"New"
	                              forDeviceId:@"wired"
	                                     kind:GEQ_DEVICE_WIRED];
	CHECK(hp != nil);
	CHECK([gStore headphonesForDeviceId:@"wired"].count == 1);

	/* The active entry edited out by hand. */
	[gDefaults setObject:@{
		@"headphones" : @[],
		@"activeHeadphones" : @"hp.A"
	}
	              forKey:@"profile.wired"];
	CHECK([gStore profileForDeviceId:@"wired" kind:GEQ_DEVICE_WIRED].headphonesId == nil);
	tearDownSuite();
}

static void testDeleteActiveFallsBackToDefaultAndRemovesItsCustom(void)
{
	setUpSuite();
	[gStore setSoundPresetId:@"builtin.rock" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSString *a = [gStore addHeadphonesNamed:@"  KZ ZSN  "
	                             forDeviceId:@"usb"
	                                    kind:GEQ_DEVICE_USB];
	NSString *b = [gStore addHeadphonesNamed:@"Other" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([a hasPrefix:@"hp."] && a.length > 3);
	CHECK(![a isEqualToString:b]);
	/* Adding makes the new entry active. */
	CHECK([[gStore activeHeadphonesIdForDeviceId:@"usb"] isEqualToString:b]);
	CHECK([[gStore headphonesForDeviceId:@"usb"][0][@"name"] isEqualToString:@"KZ ZSN"]);
	CHECK([gStore setActiveHeadphones:a forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);

	NSString *customA = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:a];
	NSString *customB = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:b];
	NSString *customDefault = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:nil];
	CHECK([gStore setUserPresetFilters:@[ pk(100, 3) ]
	                       forPresetId:customA
	                         nameIfNew:@"Custom"]);
	CHECK([gStore setUserPresetFilters:@[ pk(200, 3) ]
	                       forPresetId:customB
	                         nameIfNew:@"Custom"]);
	CHECK([gStore setUserPresetFilters:@[ pk(300, 3) ]
	                       forPresetId:customDefault
	                         nameIfNew:@"Custom"]);
	[gStore setSoundPresetId:customA forDeviceId:@"usb" kind:GEQ_DEVICE_USB];

	CHECK([gStore deleteHeadphones:a forDeviceId:@"usb"]);
	TMBProfile *p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK(p.headphonesId == nil);
	CHECK([p.soundPresetId isEqualToString:@"builtin.rock"]);
	CHECK(storedProfile(@"usb")[@"activeHeadphones"] == nil);
	NSArray *left = [gStore headphonesForDeviceId:@"usb"];
	CHECK(left.count == 1 && [left[0][@"id"] isEqualToString:b]);
	/* Only its own Custom is gone. */
	NSArray *ids = [[gStore userPresets] valueForKey:@"id"];
	CHECK(![ids containsObject:customA]);
	CHECK([ids containsObject:customB]);
	CHECK([ids containsObject:customDefault]);

	/* Deleting an inactive entry leaves the active one. */
	CHECK([gStore setActiveHeadphones:b forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	NSString *c = [gStore addHeadphonesNamed:@"Third" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore setActiveHeadphones:b forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK([gStore deleteHeadphones:c forDeviceId:@"usb"]);
	CHECK([[gStore activeHeadphonesIdForDeviceId:@"usb"] isEqualToString:b]);

	/* Rename: trimmed, capped; refused for blank names and unknown ids. */
	CHECK([gStore renameHeadphones:b to:@"  Renamed " forDeviceId:@"usb"]);
	CHECK([[gStore headphonesForDeviceId:@"usb"][0][@"name"] isEqualToString:@"Renamed"]);
	CHECK(![gStore renameHeadphones:b to:@"   " forDeviceId:@"usb"]);
	CHECK(![gStore renameHeadphones:@"hp.nope" to:@"X" forDeviceId:@"usb"]);
	CHECK(![gStore renameHeadphones:b to:@"X" forDeviceId:@""]);
	NSString *longName = [@"" stringByPaddingToLength:300 withString:@"n" startingAtIndex:0];
	CHECK([gStore renameHeadphones:b to:longName forDeviceId:@"usb"]);
	CHECK([[gStore headphonesForDeviceId:@"usb"][0][@"name"] length] == TMBMaxPresetNameLength);
	NSString *emoji =
	        [[@"" stringByPaddingToLength:63 withString:@"e"
	                      startingAtIndex:0] stringByAppendingString:@"\U0001F3A7tail"];
	CHECK([gStore renameHeadphones:b to:emoji forDeviceId:@"usb"]);
	CHECK([[gStore headphonesForDeviceId:@"usb"][0][@"name"] length] == 63);

	/* Add refuses blank names and empty ids; delete refuses unknown ids. */
	CHECK([gStore addHeadphonesNamed:@" \n" forDeviceId:@"usb" kind:GEQ_DEVICE_USB] == nil);
	CHECK([gStore addHeadphonesNamed:@"X" forDeviceId:@"" kind:GEQ_DEVICE_USB] == nil);
	CHECK([[gStore addHeadphonesNamed:longName forDeviceId:@"usb"
	                             kind:GEQ_DEVICE_USB] length] > 0);
	CHECK([[gStore headphonesForDeviceId:@"usb"][1][@"name"] length] == TMBMaxPresetNameLength);
	CHECK(![gStore deleteHeadphones:@"hp.nope" forDeviceId:@"usb"]);
	CHECK(![gStore deleteHeadphones:b forDeviceId:@""]);

	/* Forgetting the output removes its whole profile, headphones included. */
	[gStore forgetDeviceId:@"usb"];
	CHECK(storedProfile(@"usb") == nil);
	CHECK([gStore headphonesForDeviceId:@"usb"].count == 0);
	CHECK([gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].headphonesId == nil);
	tearDownSuite();
}

static void testSettersWriteToActiveHeadphones(void)
{
	setUpSuite();
	[gStore setSoundPresetId:@"builtin.rock" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	[gStore setCorrection:@{
		@"model" : @"Default",
		@"filters" : @[ pk(100, 1) ]
	}
	          forDeviceId:@"usb"
	                 kind:GEQ_DEVICE_USB];
	NSString *a = [gStore addHeadphonesNamed:@"A" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];

	[gStore setSoundPresetId:@"builtin.vocal" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	[gStore setCorrection:@{
		@"model" : @"KZ",
		@"filters" : @[ pk(200, 1), pk(300, 1) ]
	}
	          forDeviceId:@"usb"
	                 kind:GEQ_DEVICE_USB];
	NSDictionary *stored = storedProfile(@"usb");
	CHECK([stored[@"soundPresetId"] isEqualToString:@"builtin.rock"]);
	CHECK([stored[@"correction"][@"model"] isEqualToString:@"Default"]);
	NSDictionary *entry = stored[@"headphones"][0];
	CHECK([entry[@"id"] isEqualToString:a]);
	CHECK([entry[@"soundPresetId"] isEqualToString:@"builtin.vocal"]);
	CHECK([entry[@"correction"][@"model"] isEqualToString:@"KZ"]);
	CHECK([[gStore correctionDictForDeviceId:@"usb"][@"model"] isEqualToString:@"KZ"]);

	/* Clearing clears the active entry's correction only. */
	[gStore setCorrection:nil forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	stored = storedProfile(@"usb");
	CHECK(stored[@"headphones"][0][@"correction"] == nil);
	CHECK([stored[@"correction"][@"model"] isEqualToString:@"Default"]);
	CHECK(![gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].hasCorrection);

	/* Back on Default, the profile's own keys are what the setters touch. */
	CHECK([gStore setActiveHeadphones:nil forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK([[gStore correctionDictForDeviceId:@"usb"][@"model"] isEqualToString:@"Default"]);
	[gStore setSoundPresetId:@"builtin.acoustic" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	stored = storedProfile(@"usb");
	CHECK([stored[@"soundPresetId"] isEqualToString:@"builtin.acoustic"]);
	CHECK([stored[@"headphones"][0][@"soundPresetId"] isEqualToString:@"builtin.vocal"]);

	/* Deleting a preset strips it from headphones entries too. */
	NSString *pid = [gStore addUserPresetNamed:@"Mine" filters:@[ pk(100, 3) ]];
	CHECK([gStore setActiveHeadphones:a forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	[gStore setSoundPresetId:pid forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore deleteUserPreset:pid]);
	CHECK(storedProfile(@"usb")[@"headphones"][0][@"soundPresetId"] == nil);
	CHECK([[gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].soundPresetId
	        isEqualToString:@"builtin.flat"]);
	CHECK([gStore headphonesForDeviceId:@"usb"].count == 1);
	tearDownSuite();
}

/* `enabled` belongs to the output, whatever headphones are active. */
static void testEnabledStaysOnTheOutput(void)
{
	setUpSuite();
	NSString *a = [gStore addHeadphonesNamed:@"A" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].enabled);
	[gStore setProfileEnabled:NO forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSDictionary *stored = storedProfile(@"usb");
	CHECK([stored[@"enabled"] isEqual:@NO]);
	CHECK(stored[@"headphones"][0][@"enabled"] == nil);
	CHECK(![gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].enabled);
	CHECK([gStore setActiveHeadphones:nil forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK(![gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].enabled);
	CHECK([gStore setActiveHeadphones:a forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	CHECK(![gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].enabled);
	/* An `enabled` hand-written into an entry is ignored. */
	NSMutableDictionary *edited = [storedProfile(@"usb") mutableCopy];
	edited[@"headphones"] = @[ @{@"id" : a, @"name" : @"A", @"enabled" : @YES} ];
	[gDefaults setObject:edited forKey:@"profile.usb"];
	CHECK(![gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].enabled);
	tearDownSuite();
}

/* Malformed entries are skipped (never fatal); entries we do not understand are
 * kept as stored by writers. */
static void testMalformedEntriesSkipped(void)
{
	setUpSuite();
	[gDefaults setObject:@{
		@"headphones" : @[
			@"not a dict",
			@{@"id" : @"hp.A"},                              /* no name */
			@{@"id" : @"hp.B", @"name" : @7},                /* bad name */
			@{@"id" : @"user.x", @"name" : @"Wrong prefix"}, /* bad id */
			@{@"id" : @"hp.", @"name" : @"Empty uuid"},      /* bad id */
			@{@"id" : @3, @"name" : @"Number id"},           /* bad id */
			@{
				@"id" : @"hp.ok",
				@"name" : @"Good",
				@"soundPresetId" : @5,
				@"correction" : @"nope"
			},
			@{@"id" : @"hp.ok", @"name" : @"Duplicate"},
		],
		@"activeHeadphones" : @"hp.A",
	}
	              forKey:@"profile.usb"];
	NSArray *list = [gStore headphonesForDeviceId:@"usb"];
	CHECK(list.count == 1);
	CHECK([list[0][@"id"] isEqualToString:@"hp.ok"]);
	CHECK([list[0][@"name"] isEqualToString:@"Good"]);
	/* The active id names a malformed entry: Default. */
	CHECK([gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].headphonesId == nil);
	CHECK(![gStore setActiveHeadphones:@"hp.A" forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);

	/* Wrong-typed Sound and Correction inside an entry take their defaults. */
	CHECK([gStore setActiveHeadphones:@"hp.ok" forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	TMBProfile *p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([p.headphonesId isEqualToString:@"hp.ok"]);
	CHECK([p.soundPresetId isEqualToString:@"builtin.flat"]);
	CHECK(!p.hasCorrection);
	CHECK([gStore correctionDictForDeviceId:@"usb"] == nil);

	/* Writers keep the entries they do not understand. */
	[gStore setSoundPresetId:@"builtin.vocal" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore renameHeadphones:@"hp.ok" to:@"Better" forDeviceId:@"usb"]);
	NSArray *raw = storedProfile(@"usb")[@"headphones"];
	CHECK(raw.count == 8);
	CHECK([raw[6][@"soundPresetId"] isEqualToString:@"builtin.vocal"]);
	CHECK([raw[6][@"name"] isEqualToString:@"Better"]);
	CHECK([raw[0] isEqual:@"not a dict"]);
	CHECK([[gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].soundPresetId
	        isEqualToString:@"builtin.vocal"]);
	CHECK([gStore deleteHeadphones:@"hp.ok" forDeviceId:@"usb"]);
	CHECK([storedProfile(@"usb")[@"headphones"] count] == 6);
	CHECK([gStore headphonesForDeviceId:@"usb"].count == 0);

	/* A profile that is not a dictionary. */
	[gDefaults setObject:@"junk" forKey:@"profile.usb"];
	CHECK([gStore headphonesForDeviceId:@"usb"].count == 0);
	CHECK([gStore activeHeadphonesIdForDeviceId:@"usb"] == nil);
	CHECK(![gStore renameHeadphones:@"hp.ok" to:@"X" forDeviceId:@"usb"]);
	CHECK(![gStore deleteHeadphones:@"hp.ok" forDeviceId:@"usb"]);
	tearDownSuite();
}

static void testCustomPresetIdShape(void)
{
	setUpSuite();
	CHECK([[TMBStore customPresetIdForDeviceId:@"usb"
	                              headphonesId:nil] isEqualToString:@"user.custom.usb"]);
	CHECK([[TMBStore customPresetIdForDeviceId:@"usb"
	                              headphonesId:@""] isEqualToString:@"user.custom.usb"]);
	CHECK([[TMBStore customPresetIdForDeviceId:@"usb" headphonesId:@"hp.X"]
	        isEqualToString:@"user.custom.usb/hp.X"]);
	/* A headphones entry's Custom reads "Custom" before it is first stored. */
	CHECK([[TMBStore soundNameForPresetId:@"user.custom.usb/hp.X"
	                           storedName:nil] isEqualToString:@"Custom"]);
	/* It is an ordinary user preset to the store. */
	NSString *custom = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:@"hp.X"];
	CHECK([gStore setUserPresetFilters:@[ pk(100, 3) ] forPresetId:custom nameIfNew:@"Custom"]);
	geq_filter_set set;
	CHECK([gStore soundFilters:&set forPresetId:custom]);
	CHECK(set.count == 1);
	tearDownSuite();
}

/* Forgetting an output deletes its headphones' Custom presets: their ids are
 * new UUIDs, so nothing could ever reach them again. Default's Custom stays:
 * the device can come back, and its next edit reuses it. */
static void testForgetDeletesHeadphonesCustoms(void)
{
	setUpSuite();
	NSString *a = [gStore addHeadphonesNamed:@"A" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSString *b = [gStore addHeadphonesNamed:@"B" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSString *customA = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:a];
	NSString *customB = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:b];
	NSString *customDefault = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:nil];
	/* A device whose id extends this one: its Customs are not this device's. */
	NSString *other = [TMBStore customPresetIdForDeviceId:@"usb/x" headphonesId:nil];
	for (NSString *pid in @[ customA, customB, customDefault, other ])
		CHECK([gStore setUserPresetFilters:@[ pk(100, 3) ]
		                       forPresetId:pid
		                         nameIfNew:@"Custom"]);

	[gStore forgetDeviceId:@"usb"];
	NSArray *ids = [[gStore userPresets] valueForKey:@"id"];
	CHECK(![ids containsObject:customA]);
	CHECK(![ids containsObject:customB]);
	CHECK([ids containsObject:customDefault]);
	CHECK([ids containsObject:other]);
	tearDownSuite();
}

/* The publisher's reader and the setters' writer pick the same entry, even
 * among malformed entries and duplicates (the first well-formed one). */
static void testReadersAndWritersPickTheSameEntry(void)
{
	setUpSuite();
	[gDefaults setObject:@{
		@"headphones" : @[
			@{@"id" : @"hp.X"}, /* no name: malformed */
			@{@"id" : @"hp.X", @"name" : @"First", @"soundPresetId" : @"builtin.rock"},
			@{@"id" : @"hp.X", @"name" : @"Second", @"soundPresetId" : @"builtin.pop"},
		],
		@"activeHeadphones" : @"hp.X",
	}
	              forKey:@"profile.usb"];
	CHECK([[gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB].soundPresetId
	        isEqualToString:@"builtin.rock"]);
	[gStore setSoundPresetId:@"builtin.vocal" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSArray *raw = storedProfile(@"usb")[@"headphones"];
	CHECK(raw[0][@"soundPresetId"] == nil);
	CHECK([raw[1][@"soundPresetId"] isEqualToString:@"builtin.vocal"]);
	CHECK([raw[2][@"soundPresetId"] isEqualToString:@"builtin.pop"]);
	TMBProfile *p = [gStore profileForDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([p.headphonesId isEqualToString:@"hp.X"]);
	CHECK([p.soundPresetId isEqualToString:@"builtin.vocal"]);
	CHECK([[gStore activeHeadphonesIdForDeviceId:@"usb"] isEqualToString:@"hp.X"]);
	tearDownSuite();
}

/* Gaps the Task 3 review listed (M5). */
static void testHeadphonesEdgeCases(void)
{
	setUpSuite();
	/* Deleting an inactive entry deletes its Custom and keeps the active one's. */
	NSString *a = [gStore addHeadphonesNamed:@"A" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSString *b = [gStore addHeadphonesNamed:@"B" forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	NSString *customA = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:a];
	NSString *customB = [TMBStore customPresetIdForDeviceId:@"usb" headphonesId:b];
	CHECK([gStore setUserPresetFilters:@[ pk(100, 3) ]
	                       forPresetId:customA
	                         nameIfNew:@"Custom"]);
	CHECK([gStore setUserPresetFilters:@[ pk(200, 3) ]
	                       forPresetId:customB
	                         nameIfNew:@"Custom"]);
	CHECK([gStore deleteHeadphones:a forDeviceId:@"usb"]);
	NSArray *ids = [[gStore userPresets] valueForKey:@"id"];
	CHECK(![ids containsObject:customA]);
	CHECK([ids containsObject:customB]);
	CHECK([[gStore activeHeadphonesIdForDeviceId:@"usb"] isEqualToString:b]);

	/* Deleting a preset that both Default and an entry use clears both. */
	NSString *pid = [gStore addUserPresetNamed:@"Shared" filters:@[ pk(100, 3) ]];
	[gStore setSoundPresetId:pid forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore setActiveHeadphones:nil forDeviceId:@"usb" kind:GEQ_DEVICE_USB]);
	[gStore setSoundPresetId:pid forDeviceId:@"usb" kind:GEQ_DEVICE_USB];
	CHECK([gStore deleteUserPreset:pid]);
	NSDictionary *stored = storedProfile(@"usb");
	CHECK(stored[@"soundPresetId"] == nil);
	CHECK(stored[@"headphones"][0][@"soundPresetId"] == nil);

	/* Rename touches the first of duplicate ids only. */
	[gDefaults setObject:@{
		@"headphones" : @[
			@{@"id" : @"hp.D", @"name" : @"One"},
			@{@"id" : @"hp.D", @"name" : @"Two"},
		]
	}
	              forKey:@"profile.dup"];
	CHECK([gStore renameHeadphones:@"hp.D" to:@"Renamed" forDeviceId:@"dup"]);
	NSArray *raw = storedProfile(@"dup")[@"headphones"];
	CHECK([raw[0][@"name"] isEqualToString:@"Renamed"]);
	CHECK([raw[1][@"name"] isEqualToString:@"Two"]);
	/* Rename and delete never add a defaulted `enabled`. */
	CHECK(storedProfile(@"dup")[@"enabled"] == nil);
	CHECK([gStore deleteHeadphones:@"hp.D" forDeviceId:@"dup"]);
	CHECK(storedProfile(@"dup")[@"enabled"] == nil);
	CHECK([storedProfile(@"dup")[@"headphones"] count] == 0);
	tearDownSuite();
}

int main(void)
{
	@autoreleasepool {
		RUN(testSpeakerDefaultsDisabled);
		RUN(testNoSoundPlaysFlat);
		RUN(testDeletedPresetFallsBackToFlat);
		RUN(testBuiltinPresetIdsResolve);
		RUN(testUnknownPresetIdIsNo);
		RUN(testCorrectionDecodes);
		RUN(testCorruptProfileIsSkippedNotFatal);
		RUN(testDisabledFilterSkipped);
		RUN(testRecordSeenIsNewOnlyOnce);
		RUN(testGlobalInputDefaultsAndClamps);
		RUN(testFixRound1Hardening);
		RUN(testAddRenameDeleteUserPreset);
		RUN(testAddUserPresetRejectsEmptyNameAndBadFilters);
		RUN(testDeletePresetResetsProfilesUsingIt);
		RUN(testSetCorrectionRoundTripAndClear);
		RUN(testSeenDevicesNewestFirstAndForget);
		RUN(testGlobalSettersClamp);
		RUN(testFilterDictsForBuiltinAndUser);
		RUN(testRenameDeleteMissingPresetWriteNothing);
		RUN(testAppReadsAreSanitized);
		RUN(testSetUserPresetFiltersUpserts);
		RUN(testBuiltinPresetsListsEveryBuiltin);
		RUN(testSetMasterEnabledRoundTrips);
		RUN(testOfferSettingRoundTripsDefaultYes);
		RUN(testFreeTextIsCapped);
		RUN(testSoundNameRule);
		RUN(testHeadphonesResolveActiveSoundAndCorrection);
		RUN(testStaleActiveIdResolvesDefault);
		RUN(testDeleteActiveFallsBackToDefaultAndRemovesItsCustom);
		RUN(testSettersWriteToActiveHeadphones);
		RUN(testEnabledStaysOnTheOutput);
		RUN(testMalformedEntriesSkipped);
		RUN(testCustomPresetIdShape);
		RUN(testForgetDeletesHeadphonesCustoms);
		RUN(testReadersAndWritersPickTheSameEntry);
		RUN(testHeadphonesEdgeCases);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
