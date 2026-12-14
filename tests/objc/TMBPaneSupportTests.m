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

static void testSoundNames(void)
{
	NSString *suite = [NSString stringWithFormat:@"com.timbreeq.tests.pane.%d", getpid()];
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	[defaults removePersistentDomainForName:suite];
	TMBStore *store = [[TMBStore alloc] initWithDefaults:defaults];

	/* Built-ins show their geq_presets name. */
	CHECK([[TMBPaneSupport soundNameForPresetId:@"builtin.bass-boost"
	                                      store:store] isEqualToString:@"Bass Boost"]);
	CHECK([[TMBPaneSupport soundNameForPresetId:@"builtin.flat"
	                                      store:store] isEqualToString:@"Flat"]);

	/* A user preset shows its own name. */
	NSString *pid = [store addUserPresetNamed:@"Late night"
	                                  filters:@[
		                                  @{@"type" : @"PK",
			                            @"freq" : @100,
			                            @"gain" : @3}
	                                  ]];
	CHECK([[TMBPaneSupport soundNameForPresetId:pid
	                                      store:store] isEqualToString:@"Late night"]);

	/* A hand-made preset without a name is not flat. */
	[defaults setObject:@[ @{
			  @"id" : @"user.noname",
			  @"name" : @"",
			  @"filters" :
			          @[ @{@"type" : @"PK",
				       @"freq" : @100,
				       @"gain" : @3} ]
		  } ]
	             forKey:@"presets.user"];
	CHECK([[TMBPaneSupport soundNameForPresetId:@"user.noname"
	                                      store:store] isEqualToString:@"Untitled"]);

	/* nil and unknown ids play flat and say so, as in the app (TMBStore's rule). */
	CHECK([[TMBPaneSupport soundNameForPresetId:nil
	                                      store:store] isEqualToString:@"Missing preset"]);
	CHECK([[TMBPaneSupport soundNameForPresetId:@"user.nope"
	                                      store:store] isEqualToString:@"Missing preset"]);
	CHECK([[TMBPaneSupport soundNameForPresetId:@"user.custom.bt.AA"
	                                      store:store] isEqualToString:@"Custom"]);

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
		RUN(testSoundNames);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
