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
 * with a fake. The poster comes from a provider that is called only after
 * every check has passed, so the live poster (and with it the private API) is
 * never started for an output that is not offered. The live poster uses the
 * private -[UNUserNotificationCenter initWithBundleIdentifier:] for the app's
 * bundle id, behind runtime checks: if the API is missing or the app has no
 * permission it posts nothing and logs one line, once.
 *
 * In the AUTOEQ_SEARCH=0 build (TIMBRE_NO_AUTOEQ_SEARCH) nothing is offered
 * and TMBLiveNotificationPoster is not compiled in at all.
 */
#import <Foundation/Foundation.h>

#import "../Shared/TMBOutput.h"
#import "../Shared/TMBStore.h"

NS_ASSUME_NONNULL_BEGIN

@protocol TMBNotificationPosting <NSObject>
/* `identifier` names the request: posting the same one again replaces it. */
- (void)postTitle:(NSString *)t body:(NSString *)b url:(NSURL *)u identifier:(NSString *)i;
@end

/* Gives the poster to post through. Called at most once per offer, and only
 * once the offer is certain; nil posts nothing. */
typedef id<TMBNotificationPosting> _Nullable (^TMBPosterProvider)(void);

@interface TMBNewDeviceNotifier : NSObject

/* Posts the offer for `output` when it is a USB or Bluetooth output
 * (offersForOutput:), not a call route (BluetoothHFP), the setting is on and
 * its name cleans to something. Only then is `posterProvider` called. The
 * identifier is "com.timbreeq.newdevice.<deviceId>". The AUTOEQ_SEARCH=0
 * build returns at once and never calls the provider. */
+ (void)offerCorrectionForOutput:(nullable TMBOutput *)output
                           store:(TMBStore *)store
                  posterProvider:(TMBPosterProvider)posterProvider;

/* USB or Bluetooth, and not a shared fallback id (usb.unknown, bt.unknown).
 * Never the speaker, wired (one id for every plug) or OTHER (AirPlay, CarPlay,
 * HDMI, the receiver). */
+ (BOOL)offersForOutput:(TMBOutput *)output;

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

#ifndef TIMBRE_NO_AUTOEQ_SEARCH
/* The live TMBNotificationPosting over UserNotifications. Not built in the
 * AUTOEQ_SEARCH=0 flavour. */
@interface TMBLiveNotificationPoster : NSObject <TMBNotificationPosting>

/* For the app's bundle id (com.timbreeq.app). Built on first use (the first
 * offer that passes every check), never at SpringBoard start. UserNotifications is not linked (the
 * dylib is also injected into the audio daemons): the classes are looked up at runtime, loading the
 * framework only if SpringBoard has not already. */
+ (instancetype)shared;

/* Tests pass stand-in classes. A nil class, or a center class whose instances
 * lack initWithBundleIdentifier:, gives a poster that is not `available`.
 * Every call into the private API is inside @try: an exception or a nil
 * answer logs once and turns the poster off for the process. */
- (instancetype)initWithCenterClass:(nullable Class)centerClass
                       contentClass:(nullable Class)contentClass
                       requestClass:(nullable Class)requestClass
                   bundleIdentifier:(NSString *)bundleIdentifier NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* A center was made with the private initializer and nothing has failed hard. */
@property(nonatomic, readonly) BOOL available;
/* Failures logged so far: 0 or 1 (only the first failure is logged). */
@property(nonatomic, readonly) NSUInteger failureLogCount;
/* The first (logged) failure, or nil. */
@property(nonatomic, readonly, copy, nullable) NSString *failureReason;

@end
#endif /* !TIMBRE_NO_AUTOEQ_SEARCH */

NS_ASSUME_NONNULL_END
