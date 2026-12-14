/*
 * TMBNewDeviceNotifier - SpringBoard only. The first time an output is seen,
 * offers a correction for it: a local notification "Find a correction for
 * <name>?" that opens timbre://find?q=<name> in the app.
 *
 * Called by TMBRouteWatcher only when -[TMBStore recordSeenDeviceId:...]
 * reported a new device, so it runs once per device id ever (seen.* outlives
 * resprings). Event-driven: no timers, no polling. It reads
 * offerCorrectionForNewDevices and writes nothing (the app is that key's only
 * writer; see scripts/check_single_writer.py).
 *
 * Posting goes through TMBNotificationPosting so the decision is host-tested
 * with a fake. The live poster uses the private
 * -[UNUserNotificationCenter initWithBundleIdentifier:] for the app's bundle id,
 * behind runtime checks: if the API is missing or the app has no permission it
 * posts nothing and logs one line, once.
 */
#import <Foundation/Foundation.h>

#import "../Shared/TMBOutput.h"
#import "../Shared/TMBStore.h"

NS_ASSUME_NONNULL_BEGIN

@protocol TMBNotificationPosting <NSObject>
/* `identifier` names the request: posting the same one again replaces it. */
- (void)postTitle:(NSString *)t body:(NSString *)b url:(NSURL *)u identifier:(NSString *)i;
@end

@interface TMBNewDeviceNotifier : NSObject

/* Posts the offer for `output`, unless it is nil, the speaker, a call route
 * (BluetoothHFP, Receiver), the setting is off, or its name cleans to nothing.
 * The identifier is "com.timbreeq.newdevice.<deviceId>". */
+ (void)offerCorrectionForOutput:(nullable TMBOutput *)output
                           store:(TMBStore *)store
                          poster:(id<TMBNotificationPosting>)poster;

/* The name as shown and searched: whitespace and line breaks become single
 * spaces, control and format characters (C0, C1, bidi overrides, zero-width)
 * are removed, the ends trimmed, and the result capped at 128 Unicode scalars
 * (RootTab.maxFindQuery) without splitting a scalar. */
+ (NSString *)sanitizedName:(NSString *)name;

/* timbre://find?q=<name>, with `name` percent-encoded by
 * URLQueryAllowedCharacterSet minus "&=+#". `name` is used as given: pass it
 * through sanitizedName: first. */
+ (nullable NSURL *)findURLForName:(NSString *)name;

@end

/* The live TMBNotificationPosting over UserNotifications. */
@interface TMBLiveNotificationPoster : NSObject <TMBNotificationPosting>

/* For the app's bundle id (com.timbreeq.app). Built on first use, never at
 * SpringBoard start. UserNotifications is not linked (the dylib is also
 * injected into the audio daemons): the classes are looked up at runtime,
 * loading the framework only if SpringBoard has not already. */
+ (instancetype)shared;

/* Tests pass stand-in classes. A nil class, or a center class whose instances
 * lack initWithBundleIdentifier:, gives a poster that is not `available`. */
- (instancetype)initWithCenterClass:(nullable Class)centerClass
                       contentClass:(nullable Class)contentClass
                       requestClass:(nullable Class)requestClass
                   bundleIdentifier:(NSString *)bundleIdentifier NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* A center was made with the private initializer. */
@property(nonatomic, readonly) BOOL available;
/* Failures logged so far: 0 or 1 (only the first failure is logged). */
@property(nonatomic, readonly) NSUInteger failureLogCount;

@end

NS_ASSUME_NONNULL_END
