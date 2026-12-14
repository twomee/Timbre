/* Host tests for TMBStatusProbe (macOS, real notifyd): the request/reply
 * protocol of "Check my setup" and the cross-process check lock. A fake
 * daemon answers the request on its own queue, as audiomxd would. */
#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <notify.h>
#import <sys/file.h>
#import <unistd.h>

#include "TMBStatusProbe.h"
#include "check.h"
#include "geq_cpu.h"
#include "geq_status.h"
#include "geq_wire.h"

int g_failures, g_checks;

static NSString *LockPath(void)
{
	return [NSTemporaryDirectory()
	        stringByAppendingPathComponent:[NSString stringWithFormat:@"tmbcheck-%d.lock",
	                                                                  getpid()]];
}

static uint64_t StatusWord(int mixers)
{
	geq_status s = {0};
	s.active = 1;
	s.mixer_streams = mixers;
	s.tokens_ok = 1;
	s.listening = 1;
	return geq_status_pack(&s);
}

static void SetState(const char *name, uint64_t word)
{
	int token;
	if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return;
	notify_set_state(token, word);
	notify_cancel(token);
}

static uint64_t GetState(const char *name)
{
	int token;
	uint64_t word = 0;
	if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return 0;
	notify_get_state(token, &word);
	notify_cancel(token);
	return word;
}

#define STATUS_MX GEQ_NOTIFY_STATUS_PREFIX "audiomxd"
#define CPU_MX    GEQ_NOTIFY_CPU_PREFIX "audiomxd"

static void testWireGenerationFromHeader(void)
{
	geq_config c;
	geq_config_default(&c);
	uint16_t g = 0;
	BOOL on = NO;
	c.enabled = 1;
	CHECK([TMBStatusProbe wireGeneration:&g
	                             enabled:&on
	                      fromHeaderWord:geq_wire_pack_header(&c, 65535)]);
	CHECK(g == 65535 && on);
	c.enabled = 0;
	CHECK([TMBStatusProbe wireGeneration:&g
	                             enabled:&on
	                      fromHeaderWord:geq_wire_pack_header(&c, 0)]);
	CHECK(g == 0 && !on); /* wrapped, off */
	CHECK(![TMBStatusProbe wireGeneration:&g
	                              enabled:NULL
	                       fromHeaderWord:0]); /* never published */
	CHECK(![TMBStatusProbe wireGeneration:NULL
	                              enabled:NULL
	                       fromHeaderWord:geq_wire_pack_header(&c, 7) | GEQ_WIRE_HDR_WRITING]);
}

/* The check reads the header the publisher left in notifyd. */
static void testCheckReadsWireGeneration(void)
{
	/* notifyd forgets a name's state when its last token goes, so hold one
	 * open as the publisher and the daemons do on a device. */
	int holder;
	notify_register_check(GEQ_NOTIFY_V2_HDR, &holder);
	const uint64_t saved = GetState(GEQ_NOTIFY_V2_HDR);
	geq_config c;
	geq_config_default(&c);
	c.enabled = 1;
	SetState(GEQ_NOTIFY_V2_HDR, geq_wire_pack_header(&c, 4242));
	TMBCheckResult *result = [TMBStatusProbe runCheckWithLockPath:LockPath()];
	CHECK(result.hasWireGeneration && result.wireGeneration == 4242 && result.wireEnabled);
	SetState(GEQ_NOTIFY_V2_HDR, 0);
	CHECK(![TMBStatusProbe runCheckWithLockPath:LockPath()].hasWireGeneration);
	SetState(GEQ_NOTIFY_V2_HDR, saved);
	notify_cancel(holder);
}

/* +releaseCheckLock frees the lock of a check still in flight. */
static void testReleaseCheckLockMidCheck(void)
{
	NSString *path = LockPath();
	__block BOOL done = NO;
	__block BOOL voided = NO;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		/* ~300 ms: nobody answers */
		voided = [TMBStatusProbe runCheckWithLockPath:path].busy;
		done = YES;
	});
	usleep(100 * 1000);
	const int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
	CHECK(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) != 0); /* held by the check */
	[TMBStatusProbe releaseCheckLock];
	CHECK(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0); /* released early */
	if (fd >= 0) {
		flock(fd, LOCK_UN);
		close(fd);
	}
	while (!done)
		usleep(10 * 1000);
	CHECK(voided);                     /* released early: its replies may have been cleared */
	[TMBStatusProbe releaseCheckLock]; /* nothing in flight: no-op */
	CHECK(![TMBStatusProbe runCheckWithLockPath:path].busy); /* the next check is not void */
}

static void testDaemonNames(void)
{
	CHECK([[TMBStatusProbe daemonNames] isEqualToArray:(@[ @"audiomxd", @"mediaserverd" ])]);
}

/* A reply word left over from an earlier check is cleared first, so a daemon
 * that stays silent reads as "no reply", after the 300 ms deadline. */
static void testSilentDaemonsReadZero(void)
{
	SetState(STATUS_MX, StatusWord(1));
	NSDate *start = [NSDate date];
	TMBCheckResult *result = [TMBStatusProbe runCheckWithLockPath:LockPath()];
	const NSTimeInterval took = -start.timeIntervalSinceNow;
	CHECK(!result.busy);
	CHECK(result.samples.count == 2);
	CHECK(result.samples[0].statusWord == 0);
	CHECK(result.samples[1].statusWord == 0);
	CHECK([result.samples[0].name isEqualToString:@"audiomxd"]);
	CHECK(took >= 0.25 && took < 2.0);
}

/* A fake audiomxd answers the request: its words are read, and the check
 * returns as soon as it answered (mediaserverd stays silent: 300 ms). */
static void testReplyIsRead(void)
{
	const uint64_t word = StatusWord(2);
	const geq_cpu_report report = {7000, 70};
	const uint64_t cpu = geq_cpu_pack(&report);
	dispatch_queue_t queue = dispatch_queue_create("fake.audiomxd", DISPATCH_QUEUE_SERIAL);
	int requestToken;
	notify_register_dispatch(GEQ_NOTIFY_STATUS_REQUEST, &requestToken, queue, ^(int t) {
		(void)t;
		SetState(CPU_MX, cpu);
		SetState(STATUS_MX, word);
		notify_post(STATUS_MX);
	});
	TMBCheckResult *result = [TMBStatusProbe runCheckWithLockPath:LockPath()];
	notify_cancel(requestToken);
	CHECK(!result.busy);
	CHECK(result.samples.count == 2 && result.samples[0].statusWord == word);
	CHECK(result.samples.count == 2 && result.samples[0].cpuWord == cpu);
	CHECK(result.samples.count == 2 && result.samples[1].statusWord == 0);
}

/* While another asker holds the lock nothing is cleared or posted. */
static void testBusyWhileAnotherCheckRuns(void)
{
	NSString *path = LockPath();
	const int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
	CHECK(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0);
	SetState(STATUS_MX, StatusWord(3));

	TMBCheckResult *result = [TMBStatusProbe runCheckWithLockPath:path];
	CHECK(result.busy);
	CHECK(result.samples.count == 0);
	CHECK(GetState(STATUS_MX) == StatusWord(3)); /* the other asker's reply survives */

	flock(fd, LOCK_UN);
	close(fd);
	CHECK(![TMBStatusProbe runCheckWithLockPath:path].busy); /* released: runs again */
	unlink(path.fileSystemRepresentation);
}

/* No lock directory (the Simulator, a broken install): the check still runs. */
static void testMissingLockDirectoryRunsUnguarded(void)
{
	TMBCheckResult *result =
	        [TMBStatusProbe runCheckWithLockPath:@"/nonexistent-timbre-dir/check.lock"];
	CHECK(!result.busy);
	CHECK(result.samples.count == 2);
}

static void testAsyncCompletesOnMain(void)
{
	__block BOOL done = NO;
	__block BOOL onMain = NO;
	[TMBStatusProbe checkWithCompletion:^(TMBCheckResult *result) {
		(void)result;
		onMain = [NSThread isMainThread];
		done = YES;
	}];
	NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
	while (!done && limit.timeIntervalSinceNow > 0)
		[[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode
		                      beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	CHECK(done);
	CHECK(onMain);
}

int main(void)
{
	@autoreleasepool {
		RUN(testDaemonNames);
		RUN(testWireGenerationFromHeader);
		RUN(testCheckReadsWireGeneration);
		RUN(testReleaseCheckLockMidCheck);
		RUN(testSilentDaemonsReadZero);
		RUN(testReplyIsRead);
		RUN(testBusyWhileAnotherCheckRuns);
		RUN(testMissingLockDirectoryRunsUnguarded);
		RUN(testAsyncCompletesOnMain);
	}
	fprintf(stderr, "%d checks, %d failures\n", g_checks, g_failures);
	return g_failures ? 1 : 0;
}
