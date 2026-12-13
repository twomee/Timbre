/*
 * TMBDiagnostics - the wording of "Check my setup", kept out of the UI
 * controller so it is host-tested: daemon status lines, the CPU meter's
 * seconds/percent text, and the whole alert message.
 */
#import <Foundation/Foundation.h>

#include "geq_cpu.h"
#include "geq_status.h"

NS_ASSUME_NONNULL_BEGIN

/* One daemon's two state words from a single check. A zero status word means
 * the daemon did not reply; a zero cpu word means it sent no CPU numbers. */
@interface TMBDaemonSample : NSObject
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly) uint64_t statusWord;
@property(nonatomic, readonly) uint64_t cpuWord;
- (instancetype)initWithName:(NSString *)name
                  statusWord:(uint64_t)statusWord
                     cpuWord:(uint64_t)cpuWord NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface TMBDiagnostics : NSObject

/* "never", "<1 s ago", "<10 s ago", "<1 min ago", ">1 min ago". */
+ (NSString *)ageTextForBucket:(geq_age)bucket;
/* 12345 ms -> "12.3 s". */
+ (NSString *)secondsTextForMs:(uint32_t)ms;
/* "0.10 %" below 1 %, else "12.3 %". */
+ (NSString *)percentText:(double)percent;
/* "audiomxd: loaded, EQ active yes, last audio <1 s ago" or
 * "audiomxd: not responding" (status word 0). */
+ (NSString *)daemonLineForName:(NSString *)name statusWord:(uint64_t)statusWord;

/* The alert text: a status line per daemon, the CPU totals since daemon start,
 * and, when `previous` (same daemons, an earlier check) is given, the share of
 * one core over `elapsedSeconds`. */
+ (NSString *)messageForSamples:(NSArray<TMBDaemonSample *> *)samples
                       previous:(nullable NSArray<TMBDaemonSample *> *)previous
                 elapsedSeconds:(NSTimeInterval)elapsedSeconds;

@end

NS_ASSUME_NONNULL_END
