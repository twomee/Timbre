#import "TMBNewDeviceNotifier.h"

#import <dlfcn.h>
#import <os/log.h>
#import <stdatomic.h>

/* Wording (spec, "New-device prompt"). */
static NSString *const kTitleFormat = @"Find a correction for %@?";
static NSString *const kBody = @"Timbre can look up a measured fix for these headphones.";
static NSString *const kIdentifierPrefix = @"com.timbreeq.newdevice.";
static NSString *const kFindURLPrefix = @"timbre://find?q=";
static NSString *const kAppBundleId = @"com.timbreeq.app";
/* RootTab.maxFindQuery: the app keeps at most this many scalars of a query. */
static const NSUInteger kMaxNameScalars = 128;

static os_log_t TMBNotifierLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "newdevice");
	});
	return log;
}

@implementation TMBNewDeviceNotifier

+ (void)offerCorrectionForOutput:(TMBOutput *)output
                           store:(TMBStore *)store
                          poster:(id<TMBNotificationPosting>)poster
{
	if (!output || output.isCallRoute || output.kind == GEQ_DEVICE_SPEAKER) return;
	if (![store offerCorrectionForNewDevices]) return;
	NSString *name = [self sanitizedName:output.displayName];
	NSURL *url = name.length ? [self findURLForName:name] : nil;
	if (!url) {
		os_log(TMBNotifierLog(), "new device %{private}@ has no usable name; not offered",
		       output.deviceId);
		return;
	}
	[poster postTitle:[NSString stringWithFormat:kTitleFormat, name]
	              body:kBody
	               url:url
	        identifier:[kIdentifierPrefix stringByAppendingString:output.deviceId]];
}

+ (NSString *)sanitizedName:(NSString *)name
{
	if (![name isKindOfClass:[NSString class]]) return @"";
	NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
	/* Cc and Cf: C0/C1 controls, bidi overrides and isolates, zero-width. */
	NSCharacterSet *control = [NSCharacterSet controlCharacterSet];
	NSMutableString *out = [NSMutableString string];
	NSUInteger scalars = 0;
	BOOL pendingSpace = NO;
	const NSUInteger length = name.length;
	for (NSUInteger i = 0; i < length && scalars < kMaxNameScalars;) {
		unichar unit = [name characterAtIndex:i];
		UTF32Char c = unit;
		NSUInteger width = 1;
		if (CFStringIsSurrogateHighCharacter(unit) && i + 1 < length &&
		    CFStringIsSurrogateLowCharacter([name characterAtIndex:i + 1])) {
			c = CFStringGetLongCharacterForSurrogatePair(unit,
			                                             [name characterAtIndex:i + 1]);
			width = 2;
		} else if (CFStringIsSurrogateHighCharacter(unit) ||
		           CFStringIsSurrogateLowCharacter(unit)) {
			i += 1; /* a lone surrogate: dropped */
			continue;
		}
		const NSRange range = NSMakeRange(i, width);
		i += width;
		if ([space longCharacterIsMember:c]) {
			pendingSpace = out.length > 0; /* collapses runs, trims the start */
			continue;
		}
		if ([control longCharacterIsMember:c]) continue;
		if (pendingSpace) {
			/* A space is only worth keeping with a character after it. */
			if (scalars + 2 > kMaxNameScalars) break;
			[out appendString:@" "];
			scalars++;
			pendingSpace = NO;
		}
		[out appendString:[name substringWithRange:range]];
		scalars++;
	}
	return out;
}

+ (NSURL *)findURLForName:(NSString *)name
{
	static NSCharacterSet *allowed;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableCharacterSet *set =
		        [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
		[set removeCharactersInString:@"&=+#"];
		allowed = [set copy];
	});
	NSString *encoded = [name stringByAddingPercentEncodingWithAllowedCharacters:allowed];
	if (!encoded) return nil;
	return [NSURL URLWithString:[kFindURLPrefix stringByAppendingString:encoded]];
}

@end

#pragma mark - live poster

/* The parts of UserNotifications used, declared here rather than imported, so
 * nothing links the framework into the audio daemons. Declaring the private
 * initializer in a protocol keeps ARC's init-family ownership rules. */
@protocol TMBUNCenter <NSObject>
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier;
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(id settings))completionHandler;
- (void)addNotificationRequest:(id)request
         withCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
@end

@protocol TMBUNSettings <NSObject>
- (NSInteger)authorizationStatus;
@end

@protocol TMBUNContent <NSObject>
- (void)setTitle:(NSString *)title;
- (void)setBody:(NSString *)body;
- (void)setUserInfo:(NSDictionary *)userInfo;
@end

@protocol TMBUNRequestFactory <NSObject>
- (id)requestWithIdentifier:(NSString *)identifier content:(id)content trigger:(nullable id)trigger;
@end

/* UNAuthorizationStatus: 2 authorized, 3 provisional, 4 ephemeral deliver;
 * 0 not determined and 1 denied do not. */
static BOOL TMBCanDeliver(NSInteger status)
{
	return status >= 2 && status <= 4;
}

@implementation TMBLiveNotificationPoster {
	id<TMBUNCenter> _center;
	Class _contentClass;
	Class _requestClass;
	atomic_uint _failures;
}

+ (instancetype)shared
{
	static TMBLiveNotificationPoster *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		Class center = NSClassFromString(@"UNUserNotificationCenter");
		if (!center) {
			/* SpringBoard normally has it loaded already. */
			dlopen("/System/Library/Frameworks/UserNotifications.framework/"
			       "UserNotifications",
			       RTLD_LAZY);
			center = NSClassFromString(@"UNUserNotificationCenter");
		}
		shared = [[self alloc]
		        initWithCenterClass:center
		               contentClass:NSClassFromString(@"UNMutableNotificationContent")
		               requestClass:NSClassFromString(@"UNNotificationRequest")
		           bundleIdentifier:kAppBundleId];
	});
	return shared;
}

- (instancetype)initWithCenterClass:(Class)centerClass
                       contentClass:(Class)contentClass
                       requestClass:(Class)requestClass
                   bundleIdentifier:(NSString *)bundleIdentifier
{
	if (!(self = [super init])) return nil;
	atomic_init(&_failures, 0);
	const BOOL usable =
	        centerClass && contentClass && requestClass &&
	        [centerClass instancesRespondToSelector:@selector(initWithBundleIdentifier:)] &&
	        [centerClass instancesRespondToSelector:@selector
	                     (getNotificationSettingsWithCompletionHandler:)] &&
	        [centerClass instancesRespondToSelector:@selector(addNotificationRequest:
	                                                           withCompletionHandler:)] &&
	        [contentClass instancesRespondToSelector:@selector(setTitle:)] &&
	        [contentClass instancesRespondToSelector:@selector(setBody:)] &&
	        [contentClass instancesRespondToSelector:@selector(setUserInfo:)] &&
	        [requestClass respondsToSelector:@selector(requestWithIdentifier:content:trigger:)];
	if (usable) {
		_center = [(id<TMBUNCenter>)[centerClass alloc]
		        initWithBundleIdentifier:bundleIdentifier];
		_contentClass = contentClass;
		_requestClass = requestClass;
	}
	return self;
}

- (BOOL)available
{
	return _center != nil;
}

- (NSUInteger)failureLogCount
{
	return atomic_load(&_failures);
}

/* One line per process, whatever fails and however often: nothing retries,
 * and a missing API or a denied permission never floods the log. */
- (void)logFailureOnce:(NSString *)reason
{
	unsigned expected = 0;
	if (atomic_compare_exchange_strong(&_failures, &expected, 1))
		os_log_error(TMBNotifierLog(), "new-device notification not posted: %{public}@",
		             reason);
}

- (void)postTitle:(NSString *)t body:(NSString *)b url:(NSURL *)u identifier:(NSString *)i
{
	id<TMBUNCenter> center = _center;
	if (!center) {
		[self logFailureOnce:
		                @"UNUserNotificationCenter initWithBundleIdentifier: unavailable"];
		return;
	}
	Class contentClass = _contentClass;
	Class requestClass = _requestClass;
	NSDictionary *userInfo = @{@"url" : u.absoluteString ?: @""};
	__weak TMBLiveNotificationPoster *weakSelf = self;
	[center getNotificationSettingsWithCompletionHandler:^(id settings) {
		const NSInteger status =
		        [settings respondsToSelector:@selector(authorizationStatus)]
		                ? [(id<TMBUNSettings>)settings authorizationStatus]
		                : 0;
		if (!TMBCanDeliver(status)) {
			[weakSelf logFailureOnce:
			                  [NSString stringWithFormat:@"not authorized (status %ld)",
			                                             (long)status]];
			return;
		}
		id<TMBUNContent> content = [contentClass new];
		[content setTitle:t];
		[content setBody:b];
		[content setUserInfo:userInfo];
		id request = [(id<TMBUNRequestFactory>)requestClass requestWithIdentifier:i
		                                                                  content:content
		                                                                  trigger:nil];
		[center addNotificationRequest:request
		         withCompletionHandler:^(NSError *error) {
			         if (error)
				         [weakSelf
				                 logFailureOnce:
				                         [NSString
				                                 stringWithFormat:
				                                         @"add failed: %@",
				                                         error.localizedDescription]];
		         }];
	}];
}

@end
