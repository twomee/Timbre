#import "TMBPaneSupport.h"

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

@end
