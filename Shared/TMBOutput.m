#import "TMBOutput.h"

#include <string.h>

/* Decodes the C device id. geq_device_identify truncates bytewise, so the
 * last character may be cut short: drop trailing bytes until the rest is
 * valid UTF-8. Never nil. */
static NSString *TMBStringFromDeviceId(const char *cId)
{
	size_t len = strlen(cId);
	while (len > 0) {
		NSString *s = [[NSString alloc] initWithBytes:cId
		                                       length:len
		                                     encoding:NSUTF8StringEncoding];
		if (s) return s;
		len--;
	}
	/* Unreachable for ids built from NSStrings (valid UTF-8 apart from the
	 * cut); Latin-1 decodes any bytes, so the id still round-trips. */
	return [[NSString alloc] initWithBytes:cId
	                                length:strlen(cId)
	                              encoding:NSISOLatin1StringEncoding]
	               ?: @"";
}

@implementation TMBOutput

- (instancetype)initWithDeviceId:(NSString *)deviceId
                            kind:(geq_device_kind)kind
                     displayName:(NSString *)displayName
                     isCallRoute:(BOOL)isCallRoute
                        portType:(NSString *)portType
                          rawUid:(NSString *)rawUid
{
	if ((self = [super init])) {
		_deviceId = [deviceId copy];
		_kind = kind;
		_displayName = [displayName copy];
		_isCallRoute = isCallRoute;
		_portType = [portType copy];
		_rawUid = [rawUid copy];
	}
	return self;
}

+ (nullable instancetype)outputWithPortType:(nullable NSString *)type
                                        uid:(nullable NSString *)uid
                                       name:(nullable NSString *)name
{
	const char *cType = type.UTF8String ?: "";
	const char *cUid = uid.UTF8String ?: "";
	const char *cName = name.UTF8String ?: "";

	char cId[GEQ_DEVICE_ID_MAX];
	geq_device_kind kind = GEQ_DEVICE_OTHER;
	if (!geq_device_identify(cType, cUid, cName, cId, &kind)) return nil;

	NSString *display = name.length ? name : type;
	return [[self alloc] initWithDeviceId:TMBStringFromDeviceId(cId)
	                                 kind:kind
	                          displayName:display
	                          isCallRoute:geq_device_is_call_route(cType) != 0
	                             portType:type
	                               rawUid:uid ?: @""];
}

/* Contains device identifiers (Bluetooth UID, the user's device name): log it
 * only as %{private}@, never %{public}@. */
- (NSString *)description
{
	return [NSString stringWithFormat:@"<TMBOutput %@ kind=%d \"%@\"%@>", self.deviceId,
	                                  (int)self.kind, self.displayName,
	                                  self.isCallRoute ? @" call" : @""];
}

@end
