#import "TMBStatusProbe.h"

#import <errno.h>
#import <fcntl.h>
#import <notify.h>
#import <os/lock.h>
#import <os/log.h>
#import <sys/file.h>
#import <time.h>
#import <unistd.h>

#include "geq_cpu.h"
#include "geq_status.h"
#include "geq_wire.h"

static os_log_t ProbeLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "check");
	});
	return log;
}

@implementation TMBDaemonSample

- (instancetype)initWithName:(NSString *)name
                  statusWord:(uint64_t)statusWord
                     cpuWord:(uint64_t)cpuWord
                      uptime:(NSTimeInterval)uptime
{
	self = [super init];
	if (self) {
		_name = [name copy];
		_statusWord = statusWord;
		_cpuWord = cpuWord;
		_uptime = uptime;
	}
	return self;
}

@end

@interface TMBCheckResult ()
- (instancetype)initWithBusy:(BOOL)busy samples:(NSArray<TMBDaemonSample *> *)samples;
@property(nonatomic, readwrite) BOOL hasWireGeneration;
@property(nonatomic, readwrite) uint16_t wireGeneration;
@property(nonatomic, readwrite) BOOL wireEnabled;
@end

@implementation TMBCheckResult

- (instancetype)initWithBusy:(BOOL)busy samples:(NSArray<TMBDaemonSample *> *)samples
{
	self = [super init];
	if (self) {
		_busy = busy;
		_samples = [samples copy];
	}
	return self;
}

@end

#define DAEMON_COUNT 2

/* How long the daemons get to answer a status request. */
static const int64_t kCheckReplyWaitNs = 300 * NSEC_PER_MSEC;

/* One set per process: the notify tokens are registered exactly once, so
 * repeated checks never leak tokens. Used from one check at a time (the
 * callers' serial queue), except the reply handlers, which only signal
 * sReplySems under sReplyLock. */
static dispatch_queue_t sReplyQueue;
static int sStatusTokens[DAEMON_COUNT];
static int sCpuTokens[DAEMON_COUNT];
static BOOL sStatusReady[DAEMON_COUNT];
static BOOL sCpuReady[DAEMON_COUNT];
static dispatch_semaphore_t sReplySems[DAEMON_COUNT];
static NSLock *sReplyLock;

static void SignalReply(NSUInteger index)
{
	[sReplyLock lock];
	dispatch_semaphore_t sem = sReplySems[index];
	[sReplyLock unlock];
	if (sem) dispatch_semaphore_signal(sem);
}

/* Status names use a dispatch registration (its handler wakes the waiter when
 * the daemon posts); the CPU name is a check token (the daemon posts it just
 * before the status name, so reading it after the status post is enough). */
static void RegisterCheckTokensOnce(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sReplyLock = [[NSLock alloc] init];
		sReplyQueue =
		        dispatch_queue_create("com.timbreeq.check.reply", DISPATCH_QUEUE_SERIAL);
		NSArray<NSString *> *names = [TMBStatusProbe daemonNames];
		for (NSUInteger i = 0; i < DAEMON_COUNT; i++) {
			NSString *status =
			        [@GEQ_NOTIFY_STATUS_PREFIX stringByAppendingString:names[i]];
			NSString *cpu = [@GEQ_NOTIFY_CPU_PREFIX stringByAppendingString:names[i]];
			sStatusReady[i] =
			        notify_register_dispatch(status.UTF8String, &sStatusTokens[i],
			                                 sReplyQueue, ^(int unused) {
				                                 (void)unused;
				                                 SignalReply(i);
			                                 }) == NOTIFY_STATUS_OK;
			sCpuReady[i] = notify_register_check(cpu.UTF8String, &sCpuTokens[i]) ==
			               NOTIFY_STATUS_OK;
			if (!sStatusReady[i])
				os_log_error(
				        ProbeLog(),
				        "check: could not register the status name for %{public}@",
				        names[i]);
		}
	});
}

static uint64_t ReadState(int token, BOOL ready)
{
	uint64_t state = 0;
	if (!ready || notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
	return state;
}

/* notifyd keeps a name's last state, so zero both words before asking: a
 * daemon that does not answer in time then reads as "not responding" instead
 * of showing its previous answer. */
static void ClearReplies(void)
{
	for (NSUInteger i = 0; i < DAEMON_COUNT; i++) {
		if (sStatusReady[i]) notify_set_state(sStatusTokens[i], 0);
		if (sCpuReady[i]) notify_set_state(sCpuTokens[i], 0);
	}
}

/* Posts one request and waits for both daemons' status posts or the timeout,
 * whichever comes first. */
static NSArray<TMBDaemonSample *> *CollectSamples(void)
{
	RegisterCheckTokensOnce();
	ClearReplies();

	dispatch_semaphore_t sems[DAEMON_COUNT];
	[sReplyLock lock];
	for (NSUInteger i = 0; i < DAEMON_COUNT; i++) {
		sems[i] = dispatch_semaphore_create(0);
		sReplySems[i] = sems[i];
	}
	[sReplyLock unlock];

	notify_post(GEQ_NOTIFY_STATUS_REQUEST);
	const dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, kCheckReplyWaitNs);
	for (NSUInteger i = 0; i < DAEMON_COUNT; i++)
		if (sStatusReady[i]) {
			/* A wake from a late reply of an earlier round leaves the word
			 * at 0: keep waiting until it is set or the deadline passes. */
			while (dispatch_semaphore_wait(sems[i], deadline) == 0 &&
			       ReadState(sStatusTokens[i], sStatusReady[i]) == 0) {
			}
		}

	NSMutableArray<TMBDaemonSample *> *samples = [NSMutableArray array];
	NSArray<NSString *> *names = [TMBStatusProbe daemonNames];
	/* CLOCK_MONOTONIC on Darwin keeps counting while the device sleeps
	 * (unlike systemUptime), so an idle gap is measured in full. */
	const NSTimeInterval uptime = (NSTimeInterval)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
	for (NSUInteger i = 0; i < DAEMON_COUNT; i++) {
		[samples addObject:[[TMBDaemonSample alloc]
		                           initWithName:names[i]
		                             statusWord:ReadState(sStatusTokens[i], sStatusReady[i])
		                                cpuWord:ReadState(sCpuTokens[i], sCpuReady[i])
		                                 uptime:uptime]];
	}
	return samples;
}

/* The fd of the check in flight (-1: none), so +releaseCheckLock can unlock
 * it from another thread. Guarded by sHeldLock. */
static os_unfair_lock sHeldLock = OS_UNFAIR_LOCK_INIT;
static int sHeldFd = -1;
/* +releaseCheckLock released the check in flight: its result is void. */
static BOOL sReleasedEarly;

static void SetHeldFd(int fd)
{
	os_unfair_lock_lock(&sHeldLock);
	sHeldFd = fd;
	sReleasedEarly = NO;
	os_unfair_lock_unlock(&sHeldLock);
}

/* Clears the held fd; YES if +releaseCheckLock released it meanwhile. */
static BOOL TakeBackHeldFd(void)
{
	os_unfair_lock_lock(&sHeldLock);
	const BOOL released = sReleasedEarly;
	sHeldFd = -1;
	sReleasedEarly = NO;
	os_unfair_lock_unlock(&sHeldLock);
	return released;
}

/* The wire header as the publisher left it (one atomic word). Read before
 * the request is posted. */
static uint64_t ReadWireHeader(void)
{
	static int token;
	static BOOL ready;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		ready = notify_register_check(GEQ_NOTIFY_V2_HDR, &token) == NOTIFY_STATUS_OK;
	});
	return ReadState(token, ready);
}

@implementation TMBStatusProbe

+ (NSArray<NSString *> *)daemonNames
{
	return @[ @"audiomxd", @"mediaserverd" ];
}

+ (TMBCheckResult *)runCheckWithLockPath:(NSString *)lockPath
{
	const int fd = open(lockPath.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
	if (fd < 0) {
		os_log_error(ProbeLog(), "check: no lock file (errno %d); checking unguarded",
		             errno);
	} else if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
		const int err = errno;
		close(fd);
		if (err == EWOULDBLOCK)
			return [[TMBCheckResult alloc] initWithBusy:YES samples:@[]];
		os_log_error(ProbeLog(), "check: flock failed (errno %d); checking unguarded", err);
		return [self collectedResult];
	}
	if (fd >= 0) SetHeldFd(fd);
	TMBCheckResult *result = [self collectedResult];
	if (fd >= 0) {
		const BOOL released = TakeBackHeldFd();
		flock(fd, LOCK_UN);
		close(fd);
		if (released) return [[TMBCheckResult alloc] initWithBusy:YES samples:@[]];
	}
	return result;
}

+ (TMBCheckResult *)collectedResult
{
	const uint64_t header = ReadWireHeader();
	TMBCheckResult *result = [[TMBCheckResult alloc] initWithBusy:NO samples:CollectSamples()];
	uint16_t generation = 0;
	BOOL enabled = NO;
	if ([self wireGeneration:&generation enabled:&enabled fromHeaderWord:header]) {
		result.hasWireGeneration = YES;
		result.wireGeneration = generation;
		result.wireEnabled = enabled;
	}
	return result;
}

+ (void)releaseCheckLock
{
	os_unfair_lock_lock(&sHeldLock);
	if (sHeldFd >= 0) {
		flock(sHeldFd, LOCK_UN);
		sReleasedEarly = YES;
	}
	os_unfair_lock_unlock(&sHeldLock);
}

+ (BOOL)wireGeneration:(uint16_t *)generation enabled:(BOOL *)enabled fromHeaderWord:(uint64_t)word
{
	geq_config config;
	uint16_t value = 0;
	if (!geq_wire_unpack_header(word, &config, &value)) return NO;
	if (word & GEQ_WIRE_HDR_WRITING) return NO; /* a publish is in progress */
	if (generation) *generation = value;
	if (enabled) *enabled = config.enabled != 0;
	return YES;
}

+ (void)checkWithCompletion:(void (^)(TMBCheckResult *result))completion
{
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		queue = dispatch_queue_create("com.timbreeq.check", DISPATCH_QUEUE_SERIAL);
	});
	dispatch_async(queue, ^{
		TMBCheckResult *result = [self runCheckWithLockPath:@TMB_CHECK_LOCK_PATH];
		dispatch_async(dispatch_get_main_queue(), ^{
			completion(result);
		});
	});
}

@end
