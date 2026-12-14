#import "TMBDiagnostics.h"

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

@implementation TMBDiagnostics

+ (NSString *)ageTextForBucket:(geq_age)bucket
{
	switch (bucket) {
	case GEQ_AGE_NEVER:
		return @"never";
	case GEQ_AGE_UNDER_1S:
		return @"<1 s ago";
	case GEQ_AGE_UNDER_10S:
		return @"<10 s ago";
	case GEQ_AGE_UNDER_60S:
		return @"<1 min ago";
	case GEQ_AGE_OLDER:
		break;
	}
	return @">1 min ago";
}

+ (NSString *)secondsTextForMs:(uint32_t)ms
{
	return [NSString stringWithFormat:@"%.1f s", (double)ms / 1000.0];
}

+ (NSString *)percentText:(double)percent
{
	return [NSString stringWithFormat:percent < 1.0 ? @"%.2f %%" : @"%.1f %%", percent];
}

+ (NSString *)daemonLineForName:(NSString *)name statusWord:(uint64_t)statusWord
{
	geq_status status;
	if (!geq_status_unpack(statusWord, &status))
		return [NSString stringWithFormat:@"%@: not responding", name];
	return [NSString stringWithFormat:@"%@: loaded, EQ active %@, last audio %@", name,
	                                  status.active ? @"yes" : @"no",
	                                  [self ageTextForBucket:status.last_render]];
}

/* The shortest window worth a percentage: the daemons count in whole ms. */
static const NSTimeInterval kMinDeltaSeconds = 10;

static TMBDaemonSample *SampleNamed(NSString *name, NSArray<TMBDaemonSample *> *samples)
{
	for (TMBDaemonSample *candidate in samples)
		if ([candidate.name isEqualToString:name]) return candidate;
	return nil;
}

+ (NSString *)windowTextForSeconds:(NSTimeInterval)seconds
{
	if (seconds < 60) return [NSString stringWithFormat:@"%.0f s", seconds];
	return [NSString stringWithFormat:@"%.0f min", seconds / 60.0];
}

+ (NSString *)messageForSamples:(NSArray<TMBDaemonSample *> *)samples
                       previous:(NSArray<TMBDaemonSample *> *)previous
{
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	for (TMBDaemonSample *sample in samples)
		[lines addObject:[self daemonLineForName:sample.name statusWord:sample.statusWord]];

	NSMutableArray<NSString *> *totals = [NSMutableArray array];
	for (TMBDaemonSample *sample in samples) {
		if (sample.cpuWord == 0) continue;
		geq_cpu_report r;
		geq_cpu_unpack(sample.cpuWord, &r);
		[totals addObject:[NSString stringWithFormat:
		                                    @"%@ %@, Timbre %@", sample.name,
		                                    [self secondsTextForMs:r.process_cpu_ms],
		                                    [self secondsTextForMs:r.timbre_cpu_ms]]];
	}
	if (totals.count)
		[lines addObject:[@"CPU since daemon start: "
		                         stringByAppendingString:
		                                 [totals componentsJoinedByString:@"; "]]];

	NSMutableArray<NSString *> *deltas = [NSMutableArray array];
	for (TMBDaemonSample *sample in samples) {
		TMBDaemonSample *earlier = SampleNamed(sample.name, previous);
		if (!earlier || earlier.cpuWord == 0 || sample.cpuWord == 0) continue;
		const NSTimeInterval elapsed = sample.uptime - earlier.uptime;
		if (elapsed < kMinDeltaSeconds) continue;

		geq_cpu_report before, after;
		geq_cpu_unpack(earlier.cpuWord, &before);
		geq_cpu_unpack(sample.cpuWord, &after);
		double processPercent = -1;
		const double timbrePercent =
		        geq_cpu_share_percent(&before, &after, elapsed, &processPercent);
		if (timbrePercent < 0)
			[deltas addObject:[NSString stringWithFormat:@"%@ daemon restarted",
			                                             sample.name]];
		else
			[deltas addObject:[NSString
			                          stringWithFormat:
			                                  @"%@ %@ of one core, Timbre %@ (over %@)",
			                                  sample.name,
			                                  [self percentText:processPercent],
			                                  [self percentText:timbrePercent],
			                                  [self windowTextForSeconds:elapsed]]];
	}
	if (deltas.count)
		[lines addObject:[@"Since last check: "
		                         stringByAppendingString:
		                                 [deltas componentsJoinedByString:@"; "]]];
	if (totals.count) [lines addObject:@"Timbre's figure is an upper bound (wall time)."];
	return [lines componentsJoinedByString:@"\n"];
}

+ (NSArray<TMBDaemonSample *> *)baselineAfterCheck:(NSArray<TMBDaemonSample *> *)current
                                          previous:(NSArray<TMBDaemonSample *> *)previous
{
	NSMutableArray<TMBDaemonSample *> *baseline = [NSMutableArray array];
	for (TMBDaemonSample *sample in current) {
		TMBDaemonSample *keep =
		        sample.cpuWord != 0 ? sample : SampleNamed(sample.name, previous);
		if (keep && keep.cpuWord != 0) [baseline addObject:keep];
	}
	return baseline;
}

@end
