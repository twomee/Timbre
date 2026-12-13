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

+ (NSString *)soundNameForPresetId:(NSString *)presetId store:(TMBStore *)store
{
	return [TMBStore soundNameForPresetId:presetId
	                           storedName:[self storedNameForPresetId:presetId store:store]];
}

/* The stored name of a built-in or user preset; nil when no preset has the id. */
+ (NSString *)storedNameForPresetId:(NSString *)presetId store:(TMBStore *)store
{
	if (presetId.length == 0) return nil;
	for (int i = 0; i < geq_preset_count; i++)
		if ([[TMBStore builtinPresetIdForName:geq_presets[i].name]
		            isEqualToString:presetId])
			return @(geq_presets[i].name);
	for (NSDictionary *preset in [store userPresets])
		if ([preset[@"id"] isEqualToString:presetId]) return preset[@"name"] ?: @"";
	return nil;
}

@end
