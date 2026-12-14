#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <os/log.h>

#import "../Shared/TMBDiagnostics.h"
#import "../Shared/TMBOutputs.h"
#import "../Shared/TMBPaneSupport.h"
#import "../Shared/TMBPublisher.h"
#import "../Shared/TMBStatusProbe.h"
#import "../Shared/TMBStore.h"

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

@implementation GEQRootListController {
	/* Main queue only: the last good CPU sample per daemon, the baseline for
	 * the "since last check" line. */
	NSArray<TMBDaemonSample *> *_baseline;
	/* Main queue only: a check of this pane is in flight (a second tap is ignored). */
	BOOL _checking;
	/* Main queue only. The failure alert is shown once per failure streak. */
	BOOL _failureAlertShown;
	/* The output being shown (never nil once read; no route = the speaker). */
	TMBOutput *_output;
	/* "Changes apply after the call." while the output is a call route. */
	NSString *_callFooter;
	/* The name of the sound preset of the output being shown (read-only). */
	NSString *_soundName;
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

/* Re-reads the playing output and its sound's name. The current output is a
 * cheap property read of the audio session, so it runs on the main queue. */
- (void)refreshOutput
{
	TMBOutput *current = [TMBOutputs currentOutput];
	/* During a call on the earpiece the speaker profile is shown. */
	_output = [TMBPaneSupport editableOutputForCurrent:current];
	_callFooter = [TMBPaneSupport callFooterForOutput:current];
	TMBProfile *profile = [TMBStore.shared profileForDeviceId:_output.deviceId
	                                                     kind:_output.kind];
	_soundName = [TMBPaneSupport soundNameForPresetId:profile.soundPresetId
	                                            store:TMBStore.shared];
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

- (id)currentSoundName:(PSSpecifier *)specifier
{
	return _soundName;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	/* Opening the pane re-publishes, which also recovers from a daemon or
	 * notifyd restart without needing a respring. */
	[self publish];
}

/* The master switch is the only specifier bound to a key (plist `key` +
 * `defaults`): the superclass writes it. Everything else on this page is
 * read-only; the Timbre app is the single writer of profiles and presets
 * (docs/STORE.md). */
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier
{
	[super setPreferenceValue:value specifier:specifier];
	[self publish];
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

/* "Open Timbre" button: the app owns every other setting. */
- (void)openTimbre:(PSSpecifier *)sender
{
	__weak GEQRootListController *weakSelf = self;
	[[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"timbre://"]
	                                   options:@{}
	                         completionHandler:^(BOOL success) {
		                         if (success) return;
		                         os_log_error(PaneLog(), "could not open the Timbre app");
		                         dispatch_async(dispatch_get_main_queue(), ^{
			                         [weakSelf showOpenFailure];
		                         });
	                         }];
}

/* Main queue. */
- (void)showOpenFailure
{
	if (!self.isViewLoaded || !self.view.window) return;
	UIAlertController *alert = [UIAlertController
	        alertControllerWithTitle:@"Timbre"
	                         message:@"Could not open the Timbre app. Is it installed?"
	                  preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK"
	                                          style:UIAlertActionStyleDefault
	                                        handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Check my setup

/* Tap handler. Main thread: only builds the UI. TMBStatusProbe does the
 * notifyd work and the wait for the daemons' replies on its own queue. */
- (void)checkSetup:(PSSpecifier *)sender
{
	if (_checking) return;
	_checking = YES;
	__weak GEQRootListController *weakSelf = self;
	[TMBStatusProbe checkWithCompletion:^(TMBCheckResult *result) {
		[weakSelf showCheckResult:result];
	}];
}

/* Main queue. */
- (void)showCheckResult:(TMBCheckResult *)result
{
	_checking = NO;
	NSString *message;
	if (result.busy) {
		/* The app (or another pane) is checking: asking now would clear its
		 * replies. Nothing was read, so the baseline stays. */
		message = @"Another check is running. Try again in a moment.";
	} else {
		message = [TMBDiagnostics messageForSamples:result.samples previous:_baseline];
		_baseline = [TMBDiagnostics baselineAfterCheck:result.samples previous:_baseline];
	}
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
