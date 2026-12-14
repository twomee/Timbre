#import "TMBPaneSupport.h"

static const int kSliderMin = -12;
static const int kSliderMax = 12;

@implementation TMBPaneSupport

+ (TMBOutput *)outputOrSpeaker:(TMBOutput *)output
{
	if (output) return output;
	/* "Speaker" always identifies, so this cannot be nil. */
	return [TMBOutput outputWithPortType:@"Speaker" uid:@"" name:@"iPhone Speaker"];
}

+ (TMBOutput *)editableOutputForCurrent:(TMBOutput *)output
{
	if (output && [output.portType isEqualToString:@"Receiver"])
		return [self outputOrSpeaker:nil];
	return [self outputOrSpeaker:output];
}

+ (BOOL)isCallRouteOutput:(TMBOutput *)output
{
	return output.isCallRoute;
}

+ (NSString *)callFooterForOutput:(TMBOutput *)output
{
	return [self isCallRouteOutput:output] ? @"Changes apply after the call." : nil;
}

+ (NSString *)genericNameForKind:(geq_device_kind)kind
{
	switch (kind) {
	case GEQ_DEVICE_SPEAKER:
		return @"iPhone Speaker";
	case GEQ_DEVICE_BLUETOOTH:
		return @"Bluetooth";
	case GEQ_DEVICE_WIRED:
		return @"Headphones";
	case GEQ_DEVICE_USB:
		return @"USB Audio";
	case GEQ_DEVICE_OTHER:
		break;
	}
	return @"Other";
}

+ (NSString *)displayNameForOutput:(TMBOutput *)output
{
	NSString *name = [output.displayName
	        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	return name.length ? output.displayName : [self genericNameForKind:output.kind];
}

+ (void)sliderGains:(int *)out forPresetId:(NSString *)presetId store:(TMBStore *)store
{
	if (![store tenBandGains:out forPresetId:presetId]) {
		for (int i = 0; i < GEQ_NUM_BANDS; i++)
			out[i] = 0;
		return;
	}
	for (int i = 0; i < GEQ_NUM_BANDS; i++)
		out[i] = out[i] < kSliderMin ? kSliderMin
		                             : (out[i] > kSliderMax ? kSliderMax : out[i]);
}

@end
