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
/* When the words were read (seconds on a clock that keeps running during sleep: CLOCK_MONOTONIC).
 */
@property(nonatomic, readonly) NSTimeInterval uptime;
- (instancetype)initWithName:(NSString *)name
                  statusWord:(uint64_t)statusWord
                     cpuWord:(uint64_t)cpuWord
                      uptime:(NSTimeInterval)uptime NS_DESIGNATED_INITIALIZER;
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

/* The alert text: a status line per daemon, the CPU totals since daemon start
 * and, for each daemon with a good earlier sample in `previous` taken at least
 * 10 s before, the share of one core over the time between the two samples
 * ("over 45 s" under a minute, else "over 10 min"). */
+ (NSString *)messageForSamples:(NSArray<TMBDaemonSample *> *)samples
                       previous:(nullable NSArray<TMBDaemonSample *> *)previous;

/* The baseline for the next check: per daemon in `current`, itself when it
 * carried CPU numbers, else its sample from `previous` (the last good one),
 * else nothing. */
+ (NSArray<TMBDaemonSample *> *)baselineAfterCheck:(NSArray<TMBDaemonSample *> *)current
                                          previous:(nullable NSArray<TMBDaemonSample *> *)previous;

@end

NS_ASSUME_NONNULL_END
