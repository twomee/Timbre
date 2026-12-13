/* Host tests for TMBPaneSupport (macOS): the pane's pure rules. */
#import <Foundation/Foundation.h>
#include <unistd.h>

#include "TMBPaneSupport.h"
#include "check.h"

int g_failures, g_checks;

static void testSpeakerFallback(void)
{
	TMBOutput *speaker = [TMBPaneSupport outputOrSpeaker:nil];
	CHECK(speaker != nil);
	CHECK([speaker.deviceId isEqualToString:@"speaker"]);
	CHECK(speaker.kind == GEQ_DEVICE_SPEAKER);
	CHECK([speaker.displayName isEqualToString:@"iPhone Speaker"]);

	TMBOutput *bt = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                          uid:@"u1"
	                                         name:@"Buds"];
	CHECK([TMBPaneSupport outputOrSpeaker:bt] == bt);
}

static void testCallRoutes(void)
{
	TMBOutput *receiver = [TMBOutput outputWithPortType:@"Receiver" uid:@"" name:@"Receiver"];
	TMBOutput *edited = [TMBPaneSupport editableOutputForCurrent:receiver];
	CHECK([edited.deviceId isEqualToString:@"speaker"]);
	CHECK(edited.kind == GEQ_DEVICE_SPEAKER);
	CHECK([TMBPaneSupport isCallRouteOutput:receiver]);
	CHECK([[TMBPaneSupport callFooterForOutput:receiver]
	        isEqualToString:@"Changes apply after the call."]);

	/* HFP keeps editing the headset's own profile, but is a call route. */
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP"
	                                           uid:@"AA:BB-tsco"
	                                          name:@"Buds"];
	CHECK([TMBPaneSupport editableOutputForCurrent:hfp] == hfp);
	CHECK([TMBPaneSupport isCallRouteOutput:hfp]);
	CHECK([TMBPaneSupport callFooterForOutput:hfp] != nil);

	/* Normal outputs and no route: no footer, no remap. */
	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"AA:BB-tacl"
	                                           name:@"Buds"];
	CHECK([TMBPaneSupport editableOutputForCurrent:a2dp] == a2dp);
	CHECK(![TMBPaneSupport isCallRouteOutput:a2dp]);
	CHECK([TMBPaneSupport callFooterForOutput:a2dp] == nil);
	CHECK(![TMBPaneSupport isCallRouteOutput:nil]);
	CHECK([TMBPaneSupport callFooterForOutput:nil] == nil);
	CHECK([[TMBPaneSupport editableOutputForCurrent:nil].deviceId isEqualToString:@"speaker"]);
}

static void testDisplayNames(void)
{
	TMBOutput *named = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                             uid:@"u1"
	                                            name:@"Buds"];
	CHECK([[TMBPaneSupport displayNameForOutput:named] isEqualToString:@"Buds"]);

	/* A blank name falls back to the kind's generic name. */
	TMBOutput *blank = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                             uid:@"u1"
	                                            name:@"  "];
	CHECK([[TMBPaneSupport displayNameForOutput:blank] isEqualToString:@"Bluetooth"]);

	CHECK([[TMBPaneSupport genericNameForKind:GEQ_DEVICE_SPEAKER]
	        isEqualToString:@"iPhone Speaker"]);
	CHECK([[TMBPaneSupport genericNameForKind:GEQ_DEVICE_WIRED] isEqualToString:@"Headphones"]);
	CHECK([[TMBPaneSupport genericNameForKind:GEQ_DEVICE_USB] isEqualToString:@"USB Audio"]);
	CHECK([[TMBPaneSupport genericNameForKind:GEQ_DEVICE_OTHER] isEqualToString:@"Other"]);
}

static NSDictionary *pk(double freq, double gain)
{
	return @{
		@"type" : @"PK",
		@"freq" : @(freq),
		@"gain" : @(gain),
		@"q" : @1.41,
		@"enabled" : @YES
	};
}

static void testSliderGains(void)
{
	NSString *suite = [NSString stringWithFormat:@"com.timbreeq.tests.pane.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];
	int g[GEQ_NUM_BANDS];

	/* A built-in is a ten-band preset. */
	[TMBPaneSupport sliderGains:g forPresetId:@"builtin.bass-boost" store:store];
	CHECK(g[0] > 0);

	/* nil and unknown ids show flat sliders. */
	for (int i = 0; i < GEQ_NUM_BANDS; i++)
		g[i] = 5;
	[TMBPaneSupport sliderGains:g forPresetId:nil store:store];
	for (int i = 0; i < GEQ_NUM_BANDS; i++)
		CHECK(g[i] == 0);
	[TMBPaneSupport sliderGains:g forPresetId:@"user.nope" store:store];
	CHECK(g[3] == 0);

	/* A hand-edited ten-band preset holding +-24 is clamped to the sliders. */
	static const double f[GEQ_NUM_BANDS] = {32,   64,   125,  250,  500,
	                                        1000, 2000, 4000, 8000, 16000};
	NSMutableArray *filters = [NSMutableArray array];
	for (int i = 0; i < GEQ_NUM_BANDS; i++)
		[filters addObject:pk(f[i], i == 0 ? 24 : (i == 1 ? -24 : 3))];
	[defaults setObject:@[
		@{@"id" : @"user.custom.dev", @"name" : @"Custom", @"filters" : filters}
	]
	             forKey:@"presets.user"];
	[TMBPaneSupport sliderGains:g forPresetId:@"user.custom.dev" store:store];
	CHECK(g[0] == 12);
	CHECK(g[1] == -12);
	CHECK(g[2] == 3);

	/* The slug helper matches the stored ids. */
	CHECK([[TMBStore builtinPresetIdForName:"Bass Boost"]
	        isEqualToString:@"builtin.bass-boost"]);
	[defaults removePersistentDomainForName:suite];
}

int main(void)
{
	@autoreleasepool {
		RUN(testSpeakerFallback);
		RUN(testCallRoutes);
		RUN(testDisplayNames);
		RUN(testSliderGains);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
