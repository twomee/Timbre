#import "TMBOutputs.h"

#import <dlfcn.h>
#import <os/log.h>

/* The few AVAudioSession messages used, declared locally so that nothing
 * imports or links AVFAudio. Every call is guarded by respondsToSelector:. */
@protocol TMBAudioSessionClass <NSObject>
- (id)sharedInstance;
@end

@protocol TMBAudioSession <NSObject>
- (id)currentRoute;
@end

@protocol TMBAudioRoute <NSObject>
- (id)outputs;
@end

@protocol TMBAudioPort <NSObject>
- (id)portType;
- (id)UID;
- (id)portName;
@end

static os_log_t TMBOutputsLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "outputs");
	});
	return log;
}

/* Why AVAudioSession could not be read. A plain empty route (no outputs,
 * normal early in boot) is not one of them and is never logged. */
typedef enum {
	TMBUnavailableClass = 0,
	TMBUnavailableSharedInstance,
	TMBUnavailableCurrentRoute,
	TMBUnavailableOutputs,
	TMBUnavailablePort,
	TMBUnavailableCount,
} TMBUnavailableReason;

/* Logs each reason once per process: if a piece is missing it stays
 * missing, and the route is read on every route change. */
static void TMBLogUnavailableOnce(TMBUnavailableReason reason, const char *what)
{
	static dispatch_once_t once[TMBUnavailableCount];
	dispatch_once(&once[reason], ^{
		os_log_error(TMBOutputsLog(),
		             "AVAudioSession unavailable (%{public}s); "
		             "publishing the speaker profile",
		             what);
	});
}

static Class TMBAudioSessionClass(void)
{
	static Class cls;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		/* RTLD_LAZY: only the framework's own load cost; the handle is
		 * kept for the life of the process. */
		if (!dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio", RTLD_LAZY) &&
		    !dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation",
		            RTLD_LAZY))
			os_log_error(TMBOutputsLog(),
			             "dlopen AVFAudio/AVFoundation failed: %{public}s",
			             dlerror() ?: "?");
		cls = NSClassFromString(@"AVAudioSession");
	});
	return cls;
}

static NSString *TMBStringOrEmpty(id value)
{
	return [value isKindOfClass:[NSString class]] ? value : @"";
}

@implementation TMBOutputs

+ (nullable TMBOutput *)currentOutput
{
	id<TMBAudioSessionClass> cls = (id<TMBAudioSessionClass>)TMBAudioSessionClass();
	if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) {
		TMBLogUnavailableOnce(TMBUnavailableClass, "no AVAudioSession class");
		return nil;
	}
	id<TMBAudioSession> session = [cls sharedInstance];
	if (![session respondsToSelector:@selector(currentRoute)]) {
		TMBLogUnavailableOnce(TMBUnavailableSharedInstance, "no shared session");
		return nil;
	}
	id<TMBAudioRoute> route = [session currentRoute];
	if (!route) return nil; /* no route: normal early in boot */
	if (![route respondsToSelector:@selector(outputs)]) {
		TMBLogUnavailableOnce(TMBUnavailableCurrentRoute, "route has no outputs selector");
		return nil;
	}
	id outputs = [route outputs];
	if (!outputs) return nil;
	if (![outputs isKindOfClass:[NSArray class]]) {
		TMBLogUnavailableOnce(TMBUnavailableOutputs, "route outputs is not an array");
		return nil;
	}
	if ([outputs count] == 0) return nil;

	id<TMBAudioPort> port = [outputs firstObject];
	if (![port respondsToSelector:@selector(portType)] ||
	    ![port respondsToSelector:@selector(UID)] ||
	    ![port respondsToSelector:@selector(portName)]) {
		TMBLogUnavailableOnce(TMBUnavailablePort, "port description selectors missing");
		return nil;
	}
	return [TMBOutput outputWithPortType:TMBStringOrEmpty([port portType])
	                                 uid:TMBStringOrEmpty([port UID])
	                                name:TMBStringOrEmpty([port portName])];
}

@end
