/*
 * TMBStatusProbe - the request/reply half of "Check my setup", shared by the
 * Settings pane and the app: zero the daemons' reply words, post the status
 * request, wait for the replies (300 ms at most) and read the words.
 *
 * notifyd keeps one state per name for the whole device, so two askers (the
 * pane and the app) would clear each other's replies. A check therefore holds
 * a cross-process lock (flock on TMB_CHECK_LOCK_PATH, never waited for) from
 * clearing the words to reading them; a second asker gets "busy" instead.
 */
#import <Foundation/Foundation.h>

#import "TMBDiagnostics.h"

NS_ASSUME_NONNULL_BEGIN

#define TMB_CHECK_LOCK_PATH "/var/mobile/Library/Caches/com.timbreeq.check.lock"

/* What a check found: the samples (one per daemon, in +daemonNames order), or
 * busy (another check, in any process, was in flight: nothing was cleared,
 * posted or read). */
@interface TMBCheckResult : NSObject
@property(nonatomic, readonly) BOOL busy;
/* Empty when busy. */
@property(nonatomic, readonly, copy) NSArray<TMBDaemonSample *> *samples;
/* The generation of the config last published (the wire header in notifyd,
 * read right after the replies), to compare with each daemon's applied
 * generation. NO when the header is unreadable: never published since boot,
 * not a valid header, or a publish in progress (WRITING). */
@property(nonatomic, readonly) BOOL hasWireGeneration;
@property(nonatomic, readonly) uint16_t wireGeneration;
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

/* The published wire generation from a header word (geq_wire_unpack_header).
 * NO for an invalid header or one with WRITING set. */
+ (BOOL)wireGeneration:(uint16_t *)generation fromHeaderWord:(uint64_t)word;

@end

NS_ASSUME_NONNULL_END
