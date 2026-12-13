#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <time.h>
#import <os/log.h>

#import "../Shared/TMBDiagnostics.h"
#import "../Shared/TMBOutputs.h"
#import "../Shared/TMBPaneSupport.h"
#import "../Shared/TMBPublisher.h"
#import "../Shared/TMBStore.h"
#import "../Shared/geq_cpu.h"
#import "../Shared/geq_status.h"

/* AVAudioSession's route-change notification, by its string value: this bundle
 * does not link AVFAudio (TMBOutputs looks it up at runtime). */
static NSString *const kRouteChangeNotification = @"AVAudioSessionRouteChangeNotification";

static os_log_t PaneLog(void)
{
	static os_log_t log;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		log = os_log_create("com.timbreeq", "prefs");
	});
	return log;
}

/* The band sliders carry the ids band0..band9 (see scripts/gen_root_plist.py).
 * Returns the band index, or -1 for any other specifier. */
static int BandIndexForSpecifier(PSSpecifier *specifier)
{
	NSString *identifier = specifier.identifier;
	if (![identifier hasPrefix:@"band"]) return -1;
	NSInteger band = [[identifier substringFromIndex:4] integerValue];
	return (band >= 0 && band < GEQ_NUM_BANDS) ? (int)band : -1;
}

/* The audio daemons that answer "Check my setup". */
#define DAEMON_COUNT 2
static NSArray<NSString *> *DaemonNames(void)
{
	return @[ @"audiomxd", @"mediaserverd" ];
}

/* How long the daemons get to answer a status request. */
static const int64_t kCheckReplyWaitNs = 300 * NSEC_PER_MSEC;

/* "Check my setup" plumbing, one per process (not per controller): the notify
 * tokens are registered exactly once, so reopening the pane never leaks
 * tokens, and the state words are shared by every instance. All of it is used
 * from sCheckQueue only, except the reply handlers, which only signal
 * sReplySems under sReplyLock. */
static dispatch_queue_t sCheckQueue;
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

/* Once per process, on sCheckQueue. Status names use a dispatch registration
 * (its handler wakes the waiter when the daemon posts); the CPU name is a
 * check token (the daemon posts it just before the status name, so reading it
 * after the status post is enough). */
static void RegisterCheckTokensOnce(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sReplyLock = [[NSLock alloc] init];
		sReplyQueue =
		        dispatch_queue_create("com.timbreeq.prefs.reply", DISPATCH_QUEUE_SERIAL);
		NSArray<NSString *> *names = DaemonNames();
		for (NSUInteger i = 0; i < names.count; i++) {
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
				        PaneLog(),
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

/* Runs on sCheckQueue. Posts one request and waits for both daemons' status
 * posts or the timeout, whichever comes first. Never touches the main thread. */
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
	NSArray<NSString *> *names = DaemonNames();
	/* CLOCK_MONOTONIC on Darwin keeps counting while the device sleeps
	 * (unlike systemUptime), so an idle gap is measured in full. */
	const NSTimeInterval uptime = (NSTimeInterval)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
	for (NSUInteger i = 0; i < names.count; i++) {
		[samples addObject:[[TMBDaemonSample alloc]
		                           initWithName:names[i]
		                             statusWord:ReadState(sStatusTokens[i], sStatusReady[i])
		                                cpuWord:ReadState(sCpuTokens[i], sCpuReady[i])
		                                 uptime:uptime]];
	}
	return samples;
}

@implementation GEQRootListController {
	/* Main queue only: the last good CPU sample per daemon, the baseline for
	 * the "since last check" line. */
	NSArray<TMBDaemonSample *> *_baseline;
	/* Main queue only. The failure alert is shown once per failure streak. */
	BOOL _failureAlertShown;
	/* The output being edited (never nil once read; no route = the speaker). */
	TMBOutput *_output;
	/* "Changes apply after the call." while the output is a call route. */
	NSString *_callFooter;
	/* What the ten band sliders show, in whole dB. The slider handler writes
	 * these back, so a change never re-reads the specifiers. */
	int _gains[GEQ_NUM_BANDS];
	id _routeObserver;
}

- (void)dealloc
{
	if (_routeObserver) [[NSNotificationCenter defaultCenter] removeObserver:_routeObserver];
}

- (NSArray *)specifiers
{
	if (!_specifiers) {
		[self refreshOutput];
		_specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
		[self applyCallFooter];
	}
	return _specifiers;
}

/* Re-reads the playing output and the sliders' gains. The current output is a
 * cheap property read of the audio session, so it runs on the main queue. */
- (void)refreshOutput
{
	TMBOutput *current = [TMBOutputs currentOutput];
	/* During a call on the earpiece the speaker profile is edited. */
	_output = [TMBPaneSupport editableOutputForCurrent:current];
	_callFooter = [TMBPaneSupport callFooterForOutput:current];
	TMBProfile *profile = [TMBStore.shared profileForDeviceId:_output.deviceId
	                                                     kind:_output.kind];
	[TMBPaneSupport sliderGains:_gains forPresetId:profile.soundPresetId store:TMBStore.shared];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	if (!_routeObserver) {
		__weak GEQRootListController *weakSelf = self;
		_routeObserver = [[NSNotificationCenter defaultCenter]
		        addObserverForName:kRouteChangeNotification
		                    object:nil
		                     queue:NSOperationQueue.mainQueue
		                usingBlock:^(NSNotification *note) {
			                [weakSelf reloadForCurrentOutput];
		                }];
	}
	if (_specifiers) [self reloadForCurrentOutput];
}

- (void)viewWillDisappear:(BOOL)animated
{
	[super viewWillDisappear:animated];
	if (_routeObserver) {
		[[NSNotificationCenter defaultCenter] removeObserver:_routeObserver];
		_routeObserver = nil;
	}
}

- (void)reloadForCurrentOutput
{
	[self refreshOutput];
	[self reloadSpecifiers]; /* re-runs -specifiers, which applies the footer */
}

/* The current-output group (id "currentOutputGroup") keeps the plist's
 * explanatory footer, except during a call. */
- (void)applyCallFooter
{
	if (!_callFooter) return;
	PSSpecifier *group = [self specifierForID:@"currentOutputGroup"];
	[group setProperty:_callFooter forKey:@"footerText"];
}

- (id)currentOutputName:(PSSpecifier *)specifier
{
	return [TMBPaneSupport displayNameForOutput:_output];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	/* Opening the pane re-publishes, which also recovers from a daemon or
	 * notifyd restart without needing a respring. */
	[self publish];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier
{
	int band = BandIndexForSpecifier(specifier);
	if (band >= 0) return @(_gains[band]);
	if ([specifier.identifier isEqualToString:@"profileEnabled"])
		return @([TMBStore.shared profileForDeviceId:_output.deviceId kind:_output.kind]
		                 .enabled);
	return [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier
{
	/* Sliders deliver fractional values; the engine works in whole dB. */
	if ([value isKindOfClass:[NSNumber class]] &&
	    [[specifier propertyForKey:@"cell"] isEqualToString:@"PSSliderCell"])
		value = @(lround([value doubleValue]));

	int band = BandIndexForSpecifier(specifier);
	if (band >= 0) {
		[self setBand:band gain:[value intValue]];
	} else if ([specifier.identifier isEqualToString:@"profileEnabled"]) {
		[TMBStore.shared setProfileEnabled:[value boolValue]
		                       forDeviceId:_output.deviceId
		                              kind:_output.kind];
	} else {
		[super setPreferenceValue:value specifier:specifier];
	}
	[self publish];
}

/* A slider moved: the device's "Custom" preset now holds all ten values. */
- (void)setBand:(int)band gain:(int)gain
{
	_gains[band] = gain < -12 ? -12 : (gain > 12 ? 12 : gain);
	[self saveGainsAsCustomPreset];
}

- (void)saveGainsAsCustomPreset
{
	NSString *presetId = [TMBStore.shared saveCustomBands:_gains forDeviceId:_output.deviceId];
	if (!presetId) {
		os_log_error(PaneLog(), "could not save custom bands for %{private}@",
		             _output.deviceId);
		return;
	}
	[TMBStore.shared setSoundPresetId:presetId forDeviceId:_output.deviceId kind:_output.kind];
}

/* Never blocks the UI: TMBPublisher publishes on its own queue (it may wait
 * for the cross-process publish lock) and coalesces rapid slider changes. */
- (void)publish
{
	__weak GEQRootListController *weakSelf = self;
	[TMBPublisher publishForCurrentOutputAsync:^(BOOL ok) {
		[weakSelf publishFinished:ok];
	}];
}

/* Main queue. */
- (void)publishFinished:(BOOL)ok
{
	if (ok) {
		_failureAlertShown = NO;
		return;
	}
	if (_failureAlertShown || !self.isViewLoaded || !self.view.window) return;
	_failureAlertShown = YES;

	UIAlertController *alert = [UIAlertController
	        alertControllerWithTitle:@"Timbre"
	                         message:@"Could not deliver settings to the audio "
	                                 @"service. Try reopening this page."
	                  preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK"
	                                          style:UIAlertActionStyleDefault
	                                        handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

/* A preset was chosen for the current output: select it, show its gains. */
- (void)applyPresetId:(NSString *)presetId
{
	[TMBStore.shared setSoundPresetId:presetId forDeviceId:_output.deviceId kind:_output.kind];
	[TMBPaneSupport sliderGains:_gains forPresetId:presetId store:TMBStore.shared];
	[self reloadSpecifiers];
	[self publish];
}

- (void)showPresets:(PSSpecifier *)sender
{
	UIAlertController *sheet =
	        [UIAlertController alertControllerWithTitle:@"Presets"
	                                            message:nil
	                                     preferredStyle:UIAlertControllerStyleActionSheet];

	for (int i = 0; i < geq_preset_count; i++) {
		const geq_preset *preset = &geq_presets[i];
		[sheet addAction:
		                [UIAlertAction
		                        actionWithTitle:@(preset->name)
		                                  style:UIAlertActionStyleDefault
		                                handler:^(UIAlertAction *action) {
			                                [self applyPresetId:
			                                                [TMBStore
			                                                        builtinPresetIdForName:
			                                                                preset->
			                                                                name]];
		                                }]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel"
	                                          style:UIAlertActionStyleCancel
	                                        handler:nil]];

	/* iPad needs an anchor for action sheets. */
	UIPopoverPresentationController *popover = sheet.popoverPresentationController;
	if (popover) {
		popover.sourceView = self.view;
		popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),
		                                CGRectGetMidY(self.view.bounds), 1, 1);
	}
	[self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Check my setup

/* Tap handler. Main thread: only builds the UI. The notifyd work and the wait
 * for the daemons' replies happen on a background queue. */
- (void)checkSetup:(PSSpecifier *)sender
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sCheckQueue =
		        dispatch_queue_create("com.timbreeq.prefs.check", DISPATCH_QUEUE_SERIAL);
	});
	__weak GEQRootListController *weakSelf = self;
	dispatch_async(sCheckQueue, ^{
		NSArray<TMBDaemonSample *> *samples = CollectSamples();
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf showCheckResult:samples];
		});
	});
}

/* Main queue. */
- (void)showCheckResult:(NSArray<TMBDaemonSample *> *)samples
{
	NSString *message = [TMBDiagnostics messageForSamples:samples previous:_baseline];
	_baseline = [TMBDiagnostics baselineAfterCheck:samples previous:_baseline];
	if (!self.isViewLoaded || !self.view.window) return;

	UIAlertController *alert =
	        [UIAlertController alertControllerWithTitle:@"Check my setup"
	                                            message:message
	                                     preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK"
	                                          style:UIAlertActionStyleDefault
	                                        handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
