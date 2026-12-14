/* Host tests for TMBPaneSupport (macOS): the app's output rules. */
#import <Foundation/Foundation.h>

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

	/* HFP keeps editing the headset's own profile, but is a call route. */
	TMBOutput *hfp = [TMBOutput outputWithPortType:@"BluetoothHFP"
	                                           uid:@"AA:BB-tsco"
	                                          name:@"Buds"];
	CHECK([TMBPaneSupport editableOutputForCurrent:hfp] == hfp);
	CHECK([TMBPaneSupport isCallRouteOutput:hfp]);

	/* Normal outputs and no route: not a call, no remap. */
	TMBOutput *a2dp = [TMBOutput outputWithPortType:@"BluetoothA2DPOutput"
	                                            uid:@"AA:BB-tacl"
	                                           name:@"Buds"];
	CHECK([TMBPaneSupport editableOutputForCurrent:a2dp] == a2dp);
	CHECK(![TMBPaneSupport isCallRouteOutput:a2dp]);
	CHECK(![TMBPaneSupport isCallRouteOutput:nil]);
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

int main(void)
{
	@autoreleasepool {
		RUN(testSpeakerFallback);
		RUN(testCallRoutes);
		RUN(testDisplayNames);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
