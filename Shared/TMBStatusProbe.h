/*
 * TMBStatusProbe - the request/reply half of the app's "Check my setup": zero
 * the daemons' reply words, post the status request, wait for the replies
 * (300 ms at most) and read the words. TimbreKit turns them into advice.
 *
 * notifyd keeps one state per name for the whole device, so two askers (two
 * app processes, or a debugging tool) would clear each other's replies. A check therefore holds
 * a cross-process lock (flock on TMB_CHECK_LOCK_PATH, never waited for) from
 * clearing the words to reading them; a second asker gets "busy" instead.
 */
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* One daemon's two state words from a single check. A zero status word means
 * the daemon did not reply; a zero cpu word means it sent no CPU numbers. */
@interface TMBDaemonSample : NSObject
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly) uint64_t statusWord;
@property(nonatomic, readonly) uint64_t cpuWord;
/* When the words were read (seconds on a clock that keeps running during sleep: CLOCK_MONOTONIC).
 */
@property(nonatomic, readonly) NSTimeInterval uptime;
- (instancetype)initWithName:(NSString *)name
                  statusWord:(uint64_t)statusWord
                     cpuWord:(uint64_t)cpuWord
                      uptime:(NSTimeInterval)uptime NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

#define TMB_CHECK_LOCK_PATH "/var/mobile/Library/Caches/com.timbreeq.check.lock"

/* What a check found: the samples (one per daemon, in +daemonNames order), or
 * busy (another check, in any process, was in flight: nothing was cleared,
 * posted or read). */
@interface TMBCheckResult : NSObject
@property(nonatomic, readonly) BOOL busy;
/* Empty when busy. Busy too when the lock was released early
 * (+releaseCheckLock) during this check: another asker may have cleared the
 * replies, so its result is void. */
@property(nonatomic, readonly, copy) NSArray<TMBDaemonSample *> *samples;
/* The config last published (the wire header in notifyd, read just before
 * the request is posted): its generation, to compare with each daemon's
 * applied generation, and its enabled bit (master && the output's profile).
 * hasWireGeneration is NO when the header is unreadable: never published
 * since boot, not a valid header, or a publish in progress (WRITING). A
 * publish landing during the check can make the daemons look behind for
 * that one check, whichever of the header read and the replies it lands
 * between: the advice may then say a change was not applied, and the next
 * check is right. */
@property(nonatomic, readonly) BOOL hasWireGeneration;
@property(nonatomic, readonly) uint16_t wireGeneration;
@property(nonatomic, readonly) BOOL wireEnabled;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface TMBStatusProbe : NSObject

/* The audio daemons that answer: @[ @"audiomxd", @"mediaserverd" ]. */
+ (NSArray<NSString *> *)daemonNames;

/* Runs one check on the probe's serial queue (never the caller's thread) and
 * calls `completion` on the main queue. */
+ (void)checkWithCompletion:(void (^)(TMBCheckResult *result))completion;

/* The blocking check (up to ~300 ms), with the lock file at `lockPath`. If the
 * lock file cannot be opened at all (no such directory), the check runs
 * unguarded (logged): a missing guard must not hide the daemons' answer.
 * Never call it on the main thread. */
+ (TMBCheckResult *)runCheckWithLockPath:(NSString *)lockPath;

/* Releases the check lock of a check in flight in this process, if any (the
 * check still finishes and closes its file). For an app about to be
 * suspended mid-check: the other asker must not stay locked out. Any thread. */
+ (void)releaseCheckLock;

/* The published generation and enabled bit from a header word
 * (geq_wire_unpack_header). NO for an invalid header or one with WRITING set.
 * Either out pointer may be NULL. */
+ (BOOL)wireGeneration:(nullable uint16_t *)generation
               enabled:(nullable BOOL *)enabled
        fromHeaderWord:(uint64_t)word;

@end

NS_ASSUME_NONNULL_END
