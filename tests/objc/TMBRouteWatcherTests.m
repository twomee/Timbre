/* Host tests for TMBRouteWatcher's event handler (macOS). The notification
 * wiring needs AVAudioSession and is not built here (TMB_TESTING); the
 * publisher runs with its hooks, so nothing touches notifyd or real prefs. */
#import <Foundation/Foundation.h>
#include <unistd.h>

#include "TMBNewDeviceNotifier.h"
#include "TMBOutput.h"
#include "TMBPublisher.h"
#include "TMBRouteWatcher.h"
#include "TMBStore.h"
#include "check.h"

int g_failures, g_checks;

/* Records what would be posted; no UserNotifications anywhere. */
@interface FakePoster : NSObject <TMBNotificationPosting>
@property(nonatomic, readonly) NSMutableArray<NSDictionary *> *posts;
@end

@implementation FakePoster
- (instancetype)init
{
	if ((self = [super init])) _posts = [NSMutableArray array];
	return self;
}
- (void)postTitle:(NSString *)t body:(NSString *)b url:(NSURL *)u identifier:(NSString *)i
{
	[_posts addObject:@{@"title" : t, @"body" : b, @"url" : u.absoluteString, @"id" : i}];
}
@end

/* Hands out a fixed poster. */
static TMBPosterProvider providerFor(id<TMBNotificationPosting> poster)
{
	return ^id<TMBNotificationPosting>
	{
		return poster;
	};
}

/* Counts how often the poster is asked for: the live poster's factory is
 * what starts the private UserNotifications API in SpringBoard, so it must
 * only run once every offer check has passed. */
@interface CountingPosterFactory : NSObject
@property(nonatomic, readonly) FakePoster *poster;
@property(nonatomic, readonly) NSUInteger calls;
- (TMBPosterProvider)provider;
@end

@implementation CountingPosterFactory
- (instancetype)init
{
	if ((self = [super init])) _poster = [FakePoster new];
	return self;
}
- (TMBPosterProvider)provider
{
	__weak CountingPosterFactory *weakSelf = self;
	return ^id<TMBNotificationPosting>
	{
		CountingPosterFactory *strongSelf = weakSelf;
		strongSelf->_calls++;
		return strongSelf.poster;
	};
}
@end

/* Defaults whose writes never stick: a store that cannot persist seen.*. */
@interface ForgetfulDefaults : NSUserDefaults
@end

@implementation ForgetfulDefaults
- (void)setObject:(id)value forKey:(NSString *)key
{
	(void)value, (void)key;
}
@end

static NSString *suiteFor(NSString *tag)
{
	return [NSString stringWithFormat:@"com.timbreeq.tests.notifier.%@.%d", tag, getpid()];
}

static NSUserDefaults *freshDefaults(NSString *tag)
{
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suiteFor(tag)];
	[defaults removePersistentDomainForName:suiteFor(tag)];
	return defaults;
}

/* The publisher runs with its hooks: nothing reaches notifyd. */
static void hookPublisher(TMBStore *store)
{
	[TMBPublisher setStoreForTesting:store];
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		return YES;
	}];
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return nil;
	}];
}

static void unhookPublisher(void)
{
	[TMBPublisher waitForPendingPublishesForTesting];
	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setOutputProviderForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
}

static void testHandler(void)
{
	NSString *suite = [NSString stringWithFormat:@"com.timbreeq.tests.watcher.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	[TMBPublisher setStoreForTesting:store];

	__block int publishes = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		publishes++;
		return YES;
	}];
	__block TMBOutput *current = nil;
	[TMBPublisher setOutputProviderForTesting:^TMBOutput *_Nullable {
		return current;
	}];
	FakePoster *poster = [FakePoster new];

	/* nil route: no record, no publish. */
	[TMBRouteWatcher handleOutput:nil store:store posterProvider:providerFor(poster)];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK(![defaults objectForKey:@"seen.speaker"]);

	/* A call route is ignored (and never recorded). */
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"u1" name:@"Buds"];
	current = hfp;
	[TMBRouteWatcher handleOutput:hfp store:store posterProvider:providerFor(poster)];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK(![defaults objectForKey:@"seen.bt.u1"]);

	/* A2DP: recorded as new, one publish. */
	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"u1"
	                                           name:@"Buds"];
	current = a2dp;
	[TMBRouteWatcher handleOutput:a2dp store:store posterProvider:providerFor(poster)];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 1);
	CHECK([defaults objectForKey:@"seen.bt.u1"] != nil);

	/* The same device again: already seen, still republishes. */
	CHECK(![store recordSeenDeviceId:a2dp.deviceId kind:a2dp.kind name:a2dp.displayName]);
	[TMBRouteWatcher handleOutput:a2dp store:store posterProvider:providerFor(poster)];
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 2);

	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setOutputProviderForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
	[defaults removePersistentDomainForName:suite];
}

/* The boot path records the current output (but never publishes by itself)
 * and skips nil and call routes. */
static void testRecordSeenOutput(void)
{
	NSString *suite =
	        [NSString stringWithFormat:@"com.timbreeq.tests.watcher.boot.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	[TMBPublisher setStoreForTesting:store];
	__block int publishes = 0;
	[TMBPublisher setPublishHookForTesting:^BOOL(const geq_config *c) {
		(void)c;
		publishes++;
		return YES;
	}];

	[TMBRouteWatcher recordSeenOutput:nil store:store];
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP"
	                                           uid:@"AA:BB-tsco"
	                                          name:@"Buds"];
	[TMBRouteWatcher recordSeenOutput:hfp store:store];
	CHECK(![defaults objectForKey:@"seen.bt.AA:BB"]);

	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"AA:BB-tacl"
	                                           name:@"Buds"];
	[TMBRouteWatcher recordSeenOutput:a2dp store:store];
	CHECK([defaults objectForKey:@"seen.bt.AA:BB"] != nil);
	CHECK(![store recordSeenDeviceId:a2dp.deviceId kind:a2dp.kind name:@"Buds"]);
	[TMBPublisher waitForPendingPublishesForTesting];
	CHECK(publishes == 0);
	CHECK([a2dp.portType isEqualToString:@"BluetoothA2DPOutput"]);
	CHECK([a2dp.rawUid isEqualToString:@"AA:BB-tacl"]);

	[TMBPublisher setStoreForTesting:nil];
	[TMBPublisher setPublishHookForTesting:nil];
	[defaults removePersistentDomainForName:suite];
}

#ifndef TIMBRE_NO_AUTOEQ_SEARCH /* these offers post: the kill-switch build never does */
/* A true first sighting of a non-speaker playback output posts once; a known
 * device (a route change back, or after a respring) never does. The boot path
 * records without posting. */
static void testNotifiesOnlyNewNonSpeakerWhenOn(void)
{
	NSUserDefaults *defaults = freshDefaults(@"new");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	FakePoster *poster = [FakePoster new];

	TMBOutput *speaker = [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@"Speaker"];
	[TMBRouteWatcher handleOutput:speaker store:store posterProvider:providerFor(poster)];
	CHECK([defaults objectForKey:@"seen.speaker"] != nil); /* recorded */
	CHECK(poster.posts.count == 0);                        /* never offered */

	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio"
	                                           uid:@"moondrop-1"
	                                          name:@"Moondrop Dongle"];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);
	NSDictionary *post = poster.posts.firstObject;
	CHECK([post[@"title"] isEqualToString:@"Find a correction for Moondrop Dongle?"]);
	CHECK([post[@"body"]
	        isEqualToString:@"Timbre can look up a measured fix for these headphones."]);
	CHECK([post[@"url"] isEqualToString:@"timbre://find?q=Moondrop%20Dongle"]);
	CHECK([post[@"id"]
	        isEqualToString:[@"com.timbreeq.newdevice." stringByAppendingString:usb.deviceId]]);

	/* Back to the speaker, then the same adapter again: known, no post. */
	[TMBRouteWatcher handleOutput:speaker store:store posterProvider:providerFor(poster)];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);

	/* A respring: a new store over the same domain. The boot path records a
	 * device it has never seen but does not post; the next route event for it
	 * finds it known. A device seen before the respring stays known. */
	TMBStore *afterRespring = [[TMBStore alloc] initWithDefaults:defaults];
	TMBOutput *wired = [TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@"Headphones"];
	[TMBRouteWatcher recordSeenOutput:wired store:afterRespring];
	[TMBRouteWatcher handleOutput:wired store:afterRespring posterProvider:providerFor(poster)];
	[TMBRouteWatcher handleOutput:usb store:afterRespring posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);

	/* Another new device: one more post, with its own identifier. */
	TMBOutput *buds = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"AA:BB-tacl"
	                                           name:@"KZ ZSN & Co"];
	[TMBRouteWatcher handleOutput:buds store:afterRespring posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 2);
	CHECK([poster.posts[1][@"id"] isEqualToString:@"com.timbreeq.newdevice.bt.AA:BB"]);
	/* Its HFP side (a call) is the same device and a call route: nothing. */
	TMBOutput *budsCall = [TMBOutput outputWithPortType:@"BluetoothHFP"
	                                                uid:@"AA:BB-tsco"
	                                               name:@"KZ ZSN & Co"];
	[TMBRouteWatcher handleOutput:budsCall
	                        store:afterRespring
	               posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 2);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"new")];
}

/* The setting off, a call route, the receiver, no route: nothing is posted.
 * A device first seen while the setting was off is never offered later. */
static void testNoNotifyWhenOffOrCallRoute(void)
{
	NSUserDefaults *defaults = freshDefaults(@"off");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	FakePoster *poster = [FakePoster new];

	[store setOfferCorrectionForNewDevices:NO]; /* the app's write, here for the test */
	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"d1" name:@"Dongle"];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:providerFor(poster)];
	CHECK([defaults objectForKey:[@"seen." stringByAppendingString:usb.deviceId]] != nil);
	CHECK(poster.posts.count == 0);
	[store setOfferCorrectionForNewDevices:YES];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 0); /* already seen */

	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"C:D" name:@"Car"];
	TMBOutput *receiver = [TMBOutput outputWithPortType:@"Receiver" uid:@"" name:@"Receiver"];
	[TMBRouteWatcher handleOutput:hfp store:store posterProvider:providerFor(poster)];
	[TMBRouteWatcher handleOutput:receiver store:store posterProvider:providerFor(poster)];
	[TMBRouteWatcher handleOutput:nil store:store posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 0);

	/* The notifier's own guards, called directly. */
	TMBOutput *speaker = [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@"Speaker"];
	TMBOutput *fresh = [TMBOutput outputWithPortType:@"USBAudio" uid:@"d2" name:@"DAC"];
	[TMBNewDeviceNotifier offerCorrectionForOutput:speaker
	                                         store:store
	                                posterProvider:providerFor(poster)];
	[TMBNewDeviceNotifier offerCorrectionForOutput:hfp
	                                         store:store
	                                posterProvider:providerFor(poster)];
	[TMBNewDeviceNotifier offerCorrectionForOutput:receiver
	                                         store:store
	                                posterProvider:providerFor(poster)];
	[TMBNewDeviceNotifier offerCorrectionForOutput:nil
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 0);
	[store setOfferCorrectionForNewDevices:NO];
	[TMBNewDeviceNotifier offerCorrectionForOutput:fresh
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 0);
	[store setOfferCorrectionForNewDevices:YES];
	[TMBNewDeviceNotifier offerCorrectionForOutput:fresh
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);

	/* The notifier reads the setting and writes nothing. */
	NSDictionary *before = [defaults dictionaryRepresentation];
	[TMBNewDeviceNotifier offerCorrectionForOutput:fresh
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK([[defaults dictionaryRepresentation] isEqual:before]);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"off")];
}

/* Only USB and Bluetooth outputs are offered. Wired shares one generic id
 * ("wired") for every plug; the speaker and OTHER (AirPlay, CarPlay, HDMI,
 * the receiver) are not headphones; a shared fallback id (*.unknown) has no
 * name worth searching. */
static void testOffersOnlyForUSBAndBluetooth(void)
{
	NSUserDefaults *defaults = freshDefaults(@"kinds");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	FakePoster *poster = [FakePoster new];
	NSArray<NSArray<NSString *> *> *cases = @[
		@[ @"Speaker", @"", @"Speaker", @"0" ],
		@[ @"Headphones", @"", @"Headphones", @"0" ],
		@[ @"LineOut", @"", @"Line Out", @"0" ],
		@[ @"AirPlay", @"ap1", @"Living Room", @"0" ],
		@[ @"CarAudio", @"car1", @"My Car", @"0" ],
		@[ @"HDMIOutput", @"h1", @"TV", @"0" ],
		@[ @"USBAudio", @"", @"", @"0" ],            /* usb.unknown */
		@[ @"BluetoothA2DPOutput", @"", @"", @"0" ], /* bt.unknown */
		@[ @"USBAudio", @"dac1", @"Apple USB-C to 3.5mm", @"1" ],
		@[ @"BluetoothA2DPOutput", @"AA:01-tacl", @"WH-1000XM5", @"1" ],
		@[ @"BluetoothLE", @"AA:02", @"Buds LE", @"1" ],
	];
	NSUInteger expected = 0;
	for (NSArray<NSString *> *c in cases) {
		TMBOutput *o = [TMBOutput outputWithPortType:c[0] uid:c[1] name:c[2]];
		[TMBNewDeviceNotifier offerCorrectionForOutput:o
		                                         store:store
		                                posterProvider:providerFor(poster)];
		expected += (NSUInteger)c[3].integerValue;
		if (poster.posts.count != expected)
			fprintf(stderr, "  kind case %s (%s)\n", c[0].UTF8String,
			        o.deviceId.UTF8String);
		CHECK(poster.posts.count == expected);
	}
	CHECK(expected == 3);
	[defaults removePersistentDomainForName:suiteFor(@"kinds")];
}

#endif

/* The name is percent-encoded with URLQueryAllowedCharacterSet minus &=+#. */
static void testNotificationURLEncodesName(void)
{
	CHECK([[TMBNewDeviceNotifier findURLForName:@"KZ ZSN & Co"].absoluteString
	        isEqualToString:@"timbre://find?q=KZ%20ZSN%20%26%20Co"]);
	CHECK([[TMBNewDeviceNotifier findURLForName:@"a=b+c#d%e?f/g"].absoluteString
	        isEqualToString:@"timbre://find?q=a%3Db%2Bc%23d%25e?f/g"]);
	CHECK([[TMBNewDeviceNotifier findURLForName:@"Sennheiser HD 800 S"].absoluteString
	        isEqualToString:@"timbre://find?q=Sennheiser%20HD%20800%20S"]);
	NSURLComponents *c =
	        [NSURLComponents componentsWithURL:[TMBNewDeviceNotifier findURLForName:@"Ü & 😀"]
	                   resolvingAgainstBaseURL:NO];
	CHECK(c.queryItems.count == 1);
	CHECK([c.queryItems.firstObject.value isEqualToString:@"Ü & 😀"]);
}

#ifndef TIMBRE_NO_AUTOEQ_SEARCH
/* A system-supplied name can hold anything: control and bidi characters,
 * newlines, a query of its own, thousands of characters. The title and the
 * link get the cleaned name, capped at 128 scalars before encoding; one that
 * cleans to nothing posts nothing. */
static void testHostileNameIsSanitised(void)
{
	NSMutableString *hostile =
	        [NSMutableString stringWithString:@"‮evil\n\r\t\x01​ name&q=x#frag "];
	for (int i = 0; i < 400; i++)
		[hostile appendString:@"A"];
	NSString *clean = [TMBNewDeviceNotifier sanitizedName:hostile];
	CHECK([clean hasPrefix:@"evil name&q=x#frag AAA"]);
	__block NSUInteger scalars = 0;
	[clean enumerateSubstringsInRange:NSMakeRange(0, clean.length)
	                          options:NSStringEnumerationByComposedCharacterSequences
	                       usingBlock:^(NSString *sub, NSRange r1, NSRange r2, BOOL *stop) {
		                       (void)r1, (void)r2, (void)stop;
		                       scalars += [sub lengthOfBytesUsingEncoding:
		                                                  NSUTF32StringEncoding] /
		                                  4;
	                       }];
	CHECK(scalars == 128);
	CHECK([clean rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location ==
	      NSNotFound);
	CHECK([clean rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location ==
	      NSNotFound);

	/* An emoji at the cap is not split into half a surrogate pair. */
	NSMutableString *emoji = [NSMutableString string];
	for (int i = 0; i < 127; i++)
		[emoji appendString:@"a"];
	[emoji appendString:@"😀😀"];
	NSString *cut = [TMBNewDeviceNotifier sanitizedName:emoji];
	CHECK([cut hasSuffix:@"a😀"]);
	CHECK(cut.length == 129); /* 127 + one surrogate pair */

	NSUserDefaults *defaults = freshDefaults(@"hostile");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	FakePoster *poster = [FakePoster new];
	TMBOutput *bad = [TMBOutput outputWithPortType:@"USBAudio" uid:@"h1" name:hostile];
	[TMBNewDeviceNotifier offerCorrectionForOutput:bad
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);
	NSString *title = poster.posts.firstObject[@"title"];
	NSString *expected = [NSString stringWithFormat:@"Find a correction for %@?", clean];
	CHECK([title isEqualToString:expected]);
	NSURLComponents *c =
	        [NSURLComponents componentsWithString:poster.posts.firstObject[@"url"]];
	CHECK([c.scheme isEqualToString:@"timbre"] && [c.host isEqualToString:@"find"]);
	CHECK(c.queryItems.count == 1);
	CHECK([c.queryItems.firstObject.name isEqualToString:@"q"]);
	CHECK([c.queryItems.firstObject.value isEqualToString:clean]);
	CHECK(c.fragment == nil);

	/* Nothing left after cleaning: no post. */
	TMBOutput *blank = [TMBOutput outputWithPortType:@"USBAudio"
	                                             uid:@"h2"
	                                            name:@"‮​\x01 \n"];
	[TMBNewDeviceNotifier offerCorrectionForOutput:blank
	                                         store:store
	                                posterProvider:providerFor(poster)];
	CHECK(poster.posts.count == 1);
	CHECK([[TMBNewDeviceNotifier sanitizedName:@"  \x7f "] isEqualToString:@""]);
	[defaults removePersistentDomainForName:suiteFor(@"hostile")];
}

#endif

#pragma mark - the poster factory runs only after every offer check (I1)

/* Every output that is never offered, as a first sighting through the event
 * handler: the speaker, wired, line out, AirPlay, CarPlay, HDMI, the receiver,
 * the shared fallback ids and a Bluetooth call route. */
static NSArray<TMBOutput *> *excludedOutputs(void)
{
	return @[
		[TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@"Speaker"],
		[TMBOutput outputWithPortType:@"Headphones" uid:@"" name:@"Headphones"],
		[TMBOutput outputWithPortType:@"LineOut" uid:@"" name:@"Line Out"],
		[TMBOutput outputWithPortType:@"AirPlay" uid:@"ap1" name:@"Living Room"],
		[TMBOutput outputWithPortType:@"CarAudio" uid:@"car1" name:@"My Car"],
		[TMBOutput outputWithPortType:@"HDMIOutput" uid:@"h1" name:@"TV"],
		[TMBOutput outputWithPortType:@"Receiver" uid:@"" name:@"Receiver"],
		[TMBOutput outputWithPortType:@"USBAudio" uid:@"" name:@""],
		[TMBOutput outputWithPortType:@"BluetoothA2DPOutput" uid:@"" name:@""],
		[TMBOutput outputWithPortType:@"BluetoothHFP" uid:@"C:D-tsco" name:@"Car"],
	];
}

#ifndef TIMBRE_NO_AUTOEQ_SEARCH
/* The control: a real first sighting of USB headphones with the setting on
 * asks for the poster exactly once, and posts once. */
static void testPosterFactoryCalledOnceForRealOffer(void)
{
	NSUserDefaults *defaults = freshDefaults(@"factory.on");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	CountingPosterFactory *factory = [CountingPosterFactory new];

	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"f1" name:@"DAC"];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:factory.provider];
	CHECK(factory.calls == 1);
	CHECK(factory.poster.posts.count == 1);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"factory.on")];
}
#endif

/* The setting off: a first sighting of USB and Bluetooth headphones never
 * asks for the poster. */
static void testPosterFactoryNotCalledWhenOff(void)
{
	NSUserDefaults *defaults = freshDefaults(@"factory.off");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	CountingPosterFactory *factory = [CountingPosterFactory new];
	[store setOfferCorrectionForNewDevices:NO]; /* the app's write, here for the test */

	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"f2" name:@"DAC"];
	TMBOutput *bt = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                          uid:@"F:2-tacl"
	                                         name:@"Buds"];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:factory.provider];
	[TMBRouteWatcher handleOutput:bt store:store posterProvider:factory.provider];
	CHECK([defaults objectForKey:[@"seen." stringByAppendingString:usb.deviceId]] != nil);
	CHECK(factory.calls == 0);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"factory.off")];
}

/* Each excluded kind, first seen with the setting on: no poster. */
static void testPosterFactoryNotCalledForExcludedKinds(void)
{
	NSUserDefaults *defaults = freshDefaults(@"factory.kinds");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	for (TMBOutput *o in excludedOutputs()) {
		CountingPosterFactory *factory = [CountingPosterFactory new];
		[TMBRouteWatcher handleOutput:o store:store posterProvider:factory.provider];
		if (factory.calls != 0)
			fprintf(stderr, "  excluded kind %s (%s) asked for the poster\n",
			        o.portType.UTF8String, o.deviceId.UTF8String);
		CHECK(factory.calls == 0);
	}
	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"factory.kinds")];
}

/* A device already seen (a route change back, a respring), or a seen.* write
 * that did not stick, is not a first sighting: no poster. */
static void testPosterFactoryNotCalledWhenAlreadySeen(void)
{
	NSUserDefaults *defaults = freshDefaults(@"factory.seen");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	CountingPosterFactory *factory = [CountingPosterFactory new];

	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"f3" name:@"DAC"];
	CHECK([TMBRouteWatcher recordSeenOutput:usb store:store]); /* the boot path */
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:factory.provider];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:factory.provider];
	CHECK(factory.calls == 0);

	/* The write is not confirmed: every sighting looks new to the read
	 * before it, but none is recorded, so none is offered. */
	NSString *suite = suiteFor(@"factory.forgetful");
	ForgetfulDefaults *forgetful = [[ForgetfulDefaults alloc] initWithSuiteName:suite];
	TMBStore *noPersist = [[TMBStore alloc] initWithDefaults:forgetful];
	TMBOutput *bt = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                          uid:@"F:3-tacl"
	                                         name:@"Buds"];
	[TMBRouteWatcher handleOutput:bt store:noPersist posterProvider:factory.provider];
	CHECK(factory.calls == 0);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"factory.seen")];
}

#ifdef TIMBRE_NO_AUTOEQ_SEARCH
/* The kill-switch build: even a real offer never asks for a poster, and the
 * live poster is not compiled in at all. */
static void testKillSwitchNeverAsksForPoster(void)
{
	NSUserDefaults *defaults = freshDefaults(@"factory.killswitch");
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	hookPublisher(store);
	CountingPosterFactory *factory = [CountingPosterFactory new];

	TMBOutput *usb = [TMBOutput outputWithPortType:@"USBAudio" uid:@"k1" name:@"DAC"];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:factory.provider];
	[TMBRouteWatcher handleOutput:usb store:store posterProvider:nil];
	TMBOutput *other = [TMBOutput outputWithPortType:@"USBAudio" uid:@"k2" name:@"DAC 2"];
	[TMBNewDeviceNotifier offerCorrectionForOutput:other
	                                         store:store
	                                posterProvider:factory.provider];
	CHECK(factory.calls == 0);
	CHECK(NSClassFromString(@"TMBLiveNotificationPoster") == Nil);

	unhookPublisher();
	[defaults removePersistentDomainForName:suiteFor(@"factory.killswitch")];
}
#endif

#ifndef TIMBRE_NO_AUTOEQ_SEARCH
#pragma mark - the live poster, over fake UserNotifications classes

static NSInteger gFakeAuthorization;
static NSMutableArray *gFakeRequests;

@interface FakeUNSettings : NSObject
@property(nonatomic) NSInteger authorizationStatus;
@end
@implementation FakeUNSettings
@end

@interface FakeUNCenter : NSObject
@property(nonatomic, copy) NSString *bundleIdentifier;
@end
@implementation FakeUNCenter
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier
{
	if ((self = [super init])) _bundleIdentifier = [bundleIdentifier copy];
	return self;
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(id))handler
{
	FakeUNSettings *s = [FakeUNSettings new];
	s.authorizationStatus = gFakeAuthorization;
	handler(s);
}
- (void)addNotificationRequest:(id)request withCompletionHandler:(void (^)(NSError *))handler
{
	[gFakeRequests addObject:@[ self.bundleIdentifier, request ]];
	if (handler) handler(nil);
}
@end

/* A center with a plain -init and the public methods, but without the
 * private initializer (an iOS that dropped it): only that check can stop it. */
static int gWithoutInitCalls;
@interface FakeUNCenterWithoutInit : NSObject
@end
@implementation FakeUNCenterWithoutInit
- (instancetype)init
{
	return [super init];
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(id))handler
{
	gWithoutInitCalls++;
	FakeUNSettings *s = [FakeUNSettings new];
	s.authorizationStatus = 2;
	handler(s);
}
- (void)addNotificationRequest:(id)request withCompletionHandler:(void (^)(NSError *))handler
{
	gWithoutInitCalls++;
	[gFakeRequests addObject:@[ @"", request ]];
	if (handler) handler(nil);
}
@end

/* The private initializer exists but raises (say, an entitlement check). */
@interface FakeUNCenterThrowingInit : FakeUNCenter
@end
@implementation FakeUNCenterThrowingInit
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier
{
	(void)bundleIdentifier;
	[NSException raise:NSInternalInconsistencyException format:@"not entitled"];
	return nil;
}
@end

/* Adding a request raises. Counts the settings reads, to see it is disabled. */
static int gThrowingAddSettingsReads;
@interface FakeUNCenterThrowingAdd : FakeUNCenter
@end
@implementation FakeUNCenterThrowingAdd
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(id))handler
{
	gThrowingAddSettingsReads++;
	[super getNotificationSettingsWithCompletionHandler:handler];
}
- (void)addNotificationRequest:(id)request withCompletionHandler:(void (^)(NSError *))handler
{
	(void)request, (void)handler;
	[NSException raise:NSInvalidArgumentException format:@"bad request"];
}
@end

/* The request factory answers nil. */
@interface FakeUNNilRequest : NSObject
+ (id)requestWithIdentifier:(NSString *)identifier content:(id)content trigger:(id)trigger;
@end
@implementation FakeUNNilRequest
+ (id)requestWithIdentifier:(NSString *)identifier content:(id)content trigger:(id)trigger
{
	(void)identifier, (void)content, (void)trigger;
	return nil;
}
@end

@interface FakeUNContent : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *body;
@property(nonatomic, copy) NSDictionary *userInfo;
@end
@implementation FakeUNContent
@end

@interface FakeUNRequest : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) id content;
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(id)content
                              trigger:(id)trigger;
@end
@implementation FakeUNRequest
+ (instancetype)requestWithIdentifier:(NSString *)identifier content:(id)content trigger:(id)trigger
{
	(void)trigger;
	FakeUNRequest *r = [self new];
	r.identifier = identifier;
	r.content = content;
	return r;
}
@end

/* Review Focus 4: a missing private initializer or a denied permission posts
 * nothing, never crashes, never retries, and logs one line. */
static void testLivePosterGuardsMissingAPIAndAuthorization(void)
{
	gFakeRequests = [NSMutableArray array];
	NSURL *url = [NSURL URLWithString:@"timbre://find?q=DAC"];

	TMBLiveNotificationPoster *missing = [[TMBLiveNotificationPoster alloc]
	        initWithCenterClass:[FakeUNCenterWithoutInit class]
	               contentClass:[FakeUNContent class]
	               requestClass:[FakeUNRequest class]
	           bundleIdentifier:@"com.timbreeq.app"];
	CHECK(!missing.available);
	[missing postTitle:@"t" body:@"b" url:url identifier:@"i"];
	[missing postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gFakeRequests.count == 0);
	CHECK(gWithoutInitCalls == 0);
	CHECK(missing.failureLogCount == 1);
	/* Stopped by the selector check, not by catching the unrecognized selector. */
	CHECK([missing.failureReason hasPrefix:@"initWithBundleIdentifier: unavailable"]);

	TMBLiveNotificationPoster *noClass =
	        [[TMBLiveNotificationPoster alloc] initWithCenterClass:Nil
	                                                  contentClass:Nil
	                                                  requestClass:Nil
	                                              bundleIdentifier:@"com.timbreeq.app"];
	CHECK(!noClass.available);
	[noClass postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(noClass.failureLogCount == 1);

	TMBLiveNotificationPoster *live =
	        [[TMBLiveNotificationPoster alloc] initWithCenterClass:[FakeUNCenter class]
	                                                  contentClass:[FakeUNContent class]
	                                                  requestClass:[FakeUNRequest class]
	                                              bundleIdentifier:@"com.timbreeq.app"];
	CHECK(live.available);
	gFakeAuthorization = 1; /* denied */
	[live postTitle:@"t" body:@"b" url:url identifier:@"i"];
	gFakeAuthorization = 0; /* not determined */
	[live postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gFakeRequests.count == 0);
	CHECK(live.failureLogCount == 1);

	gFakeAuthorization = 2; /* authorized */
	[live postTitle:@"Find a correction for DAC?"
	              body:@"Timbre can look up a measured fix for these headphones."
	               url:url
	        identifier:@"com.timbreeq.newdevice.usb.d1"];
	CHECK(gFakeRequests.count == 1);
	CHECK([gFakeRequests.firstObject[0] isEqualToString:@"com.timbreeq.app"]);
	FakeUNRequest *request = gFakeRequests.firstObject[1];
	CHECK([request.identifier isEqualToString:@"com.timbreeq.newdevice.usb.d1"]);
	FakeUNContent *content = request.content;
	CHECK([content.title isEqualToString:@"Find a correction for DAC?"]);
	CHECK([content.userInfo[@"url"] isEqualToString:@"timbre://find?q=DAC"]);
	gFakeAuthorization = 3; /* provisional delivers quietly */
	[live postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gFakeRequests.count == 2);
	CHECK(live.failureLogCount == 1);
}

/* I1: the private API raising is contained. The poster then stays off for
 * the process: nothing is retried, one line is logged, SpringBoard lives. */
static void testLivePosterContainsExceptions(void)
{
	gFakeRequests = [NSMutableArray array];
	gFakeAuthorization = 2;
	NSURL *url = [NSURL URLWithString:@"timbre://find?q=DAC"];

	TMBLiveNotificationPoster *throwingInit = [[TMBLiveNotificationPoster alloc]
	        initWithCenterClass:[FakeUNCenterThrowingInit class]
	               contentClass:[FakeUNContent class]
	               requestClass:[FakeUNRequest class]
	           bundleIdentifier:@"com.timbreeq.app"];
	CHECK(!throwingInit.available);
	[throwingInit postTitle:@"t" body:@"b" url:url identifier:@"i"];
	[throwingInit postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gFakeRequests.count == 0);
	CHECK(throwingInit.failureLogCount == 1);
	CHECK([throwingInit.failureReason containsString:@"not entitled"]);

	gThrowingAddSettingsReads = 0;
	TMBLiveNotificationPoster *throwingAdd = [[TMBLiveNotificationPoster alloc]
	        initWithCenterClass:[FakeUNCenterThrowingAdd class]
	               contentClass:[FakeUNContent class]
	               requestClass:[FakeUNRequest class]
	           bundleIdentifier:@"com.timbreeq.app"];
	CHECK(throwingAdd.available);
	[throwingAdd postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gThrowingAddSettingsReads == 1);
	CHECK(!throwingAdd.available); /* disabled for the rest of the process */
	[throwingAdd postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gThrowingAddSettingsReads == 1); /* never tried again */
	CHECK(throwingAdd.failureLogCount == 1);
	CHECK([throwingAdd.failureReason containsString:@"bad request"]);

	TMBLiveNotificationPoster *nilRequest =
	        [[TMBLiveNotificationPoster alloc] initWithCenterClass:[FakeUNCenter class]
	                                                  contentClass:[FakeUNContent class]
	                                                  requestClass:[FakeUNNilRequest class]
	                                              bundleIdentifier:@"com.timbreeq.app"];
	[nilRequest postTitle:@"t" body:@"b" url:url identifier:@"i"];
	CHECK(gFakeRequests.count == 0);
	CHECK(!nilRequest.available);
	CHECK(nilRequest.failureLogCount == 1);
}

#endif /* !TIMBRE_NO_AUTOEQ_SEARCH: the live poster */

int main(void)
{
	@autoreleasepool {
		RUN(testHandler);
		RUN(testRecordSeenOutput);
		RUN(testNotificationURLEncodesName);
		RUN(testPosterFactoryNotCalledWhenOff);
		RUN(testPosterFactoryNotCalledForExcludedKinds);
		RUN(testPosterFactoryNotCalledWhenAlreadySeen);
#ifdef TIMBRE_NO_AUTOEQ_SEARCH
		RUN(testKillSwitchNeverAsksForPoster);
#else
		RUN(testNotifiesOnlyNewNonSpeakerWhenOn);
		RUN(testNoNotifyWhenOffOrCallRoute);
		RUN(testHostileNameIsSanitised);
		RUN(testLivePosterGuardsMissingAPIAndAuthorization);
		RUN(testLivePosterContainsExceptions);
		RUN(testOffersOnlyForUSBAndBluetooth);
		RUN(testPosterFactoryCalledOnceForRealOffer);
#endif
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
