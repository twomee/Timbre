#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <notify.h>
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
static NSArray<NSString *> *DaemonNames(void)
{
	return @[ @"audiomxd", @"mediaserverd" ];
}

/* How long the daemons get to answer a status request. */
static const int64_t kCheckReplyWaitNs = 300 * NSEC_PER_MSEC;

/* Registers a check-only token for `name`: notifyd then lets us read the name's
 * state without a callback. Returns whether it worked. */
static BOOL RegisterCheckToken(NSString *name, int *token)
{
	return notify_register_check(name.UTF8String, token) == NOTIFY_STATUS_OK;
}

static uint64_t ReadState(int token, BOOL registered)
{
	uint64_t state = 0;
	if (!registered || notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
	return state;
}

@implementation GEQRootListController {
	/* "Check my setup": tokens are registered once, on _checkQueue only. */
	dispatch_queue_t _checkQueue;
	int _statusTokens[2];
	int _cpuTokens[2];
	BOOL _statusRegistered[2];
	BOOL _cpuRegistered[2];
	BOOL _tokensReady;
	/* Main queue only: the previous check, for the "since last check" line. */
	NSArray<TMBDaemonSample *> *_lastSamples;
	NSDate *_lastCheckTime;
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

/* Runs on _checkQueue: registers the reply names once. */
- (void)registerCheckTokensIfNeeded
{
	if (_tokensReady) return;
	NSArray<NSString *> *names = DaemonNames();
	for (NSUInteger i = 0; i < names.count; i++) {
		_statusRegistered[i] = RegisterCheckToken(
		        [@GEQ_NOTIFY_STATUS_PREFIX stringByAppendingString:names[i]],
		        &_statusTokens[i]);
		_cpuRegistered[i] = RegisterCheckToken(
		        [@GEQ_NOTIFY_CPU_PREFIX stringByAppendingString:names[i]], &_cpuTokens[i]);
		if (!_statusRegistered[i])
			os_log_error(PaneLog(),
			             "check: could not register the status name for %{public}@",
			             names[i]);
	}
	_tokensReady = YES;
}

/* Tap handler. Main thread: only builds the UI. The notifyd work and the wait
 * for the daemons' replies happen on a background queue. */
- (void)checkSetup:(PSSpecifier *)sender
{
	if (!_checkQueue)
		_checkQueue =
		        dispatch_queue_create("com.timbreeq.prefs.check", DISPATCH_QUEUE_SERIAL);
	__weak GEQRootListController *weakSelf = self;
	dispatch_async(_checkQueue, ^{
		GEQRootListController *strongSelf = weakSelf;
		if (!strongSelf) return;
		[strongSelf registerCheckTokensIfNeeded];
		/* Tokens exist before the request goes out. The replies are plain
		 * state reads, so a short timed wait on a semaphore nobody signals
		 * (a sleep that never spins) gives the daemons time to answer. */
		notify_post(GEQ_NOTIFY_STATUS_REQUEST);
		dispatch_semaphore_t sleeper = dispatch_semaphore_create(0);
		dispatch_semaphore_wait(sleeper,
		                        dispatch_time(DISPATCH_TIME_NOW, kCheckReplyWaitNs));

		NSMutableArray<TMBDaemonSample *> *samples = [NSMutableArray array];
		NSArray<NSString *> *names = DaemonNames();
		for (NSUInteger i = 0; i < names.count; i++) {
			const uint64_t status = ReadState(strongSelf->_statusTokens[i],
			                                  strongSelf->_statusRegistered[i]);
			const uint64_t cpu =
			        ReadState(strongSelf->_cpuTokens[i], strongSelf->_cpuRegistered[i]);
			[samples addObject:[[TMBDaemonSample alloc] initWithName:names[i]
			                                              statusWord:status
			                                                 cpuWord:cpu]];
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf showCheckResult:samples];
		});
	});
}

/* Main queue. */
- (void)showCheckResult:(NSArray<TMBDaemonSample *> *)samples
{
	NSDate *now = [NSDate date];
	const NSTimeInterval elapsed =
	        _lastCheckTime ? [now timeIntervalSinceDate:_lastCheckTime] : 0;
	NSString *message = [TMBDiagnostics messageForSamples:samples
	                                             previous:_lastSamples
	                                       elapsedSeconds:elapsed];
	_lastSamples = samples;
	_lastCheckTime = now;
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
