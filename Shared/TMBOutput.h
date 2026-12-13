/*
 * TMBOutput - one audio output (speaker, a Bluetooth device, wired, USB...)
 * identified by the stable profile ID geq_device_identify gives it. Pure
 * Foundation, no AVFAudio: built from the port's strings, so it is
 * host-tested. Reading the current route is TMBOutputs' job.
 */
#import <Foundation/Foundation.h>

#include "geq_device.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBOutput : NSObject
/* Never nil or empty. Valid UTF-8 even when the C id was truncated in the
 * middle of a multibyte character (only whole characters are kept). */
@property(nonatomic, readonly, copy) NSString *deviceId;
@property(nonatomic, readonly) geq_device_kind kind;
/* The port's name; the port type when the name is empty. */
@property(nonatomic, readonly, copy) NSString *displayName;
/* The AVAudioSession port type ("Speaker", "Receiver", ...) and the port's raw
 * UID as reported (before any normalisation; may be empty). Private data. */
@property(nonatomic, readonly, copy) NSString *portType;
@property(nonatomic, readonly, copy) NSString *rawUid;
/* Call-only ports (BluetoothHFP, Receiver): the route watcher ignores them. */
@property(nonatomic, readonly) BOOL isCallRoute;

/* `type` is the AVAudioSessionPort string value ("Speaker",
 * "BluetoothA2DPOutput", ...). nil arguments are treated as @"". Returns nil
 * only when `type` is nil or empty. */
+ (nullable instancetype)outputWithPortType:(nullable NSString *)type
                                        uid:(nullable NSString *)uid
                                       name:(nullable NSString *)name;

- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
