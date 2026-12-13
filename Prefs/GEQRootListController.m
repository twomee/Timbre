#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <os/log.h>

#import "../Shared/TMBOutputs.h"
#import "../Shared/TMBPaneSupport.h"
#import "../Shared/TMBPublisher.h"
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

/* The band sliders carry the ids band0..band9 (see scripts/gen_root_plist.py).
 * Returns the band index, or -1 for any other specifier. */
static int BandIndexForSpecifier(PSSpecifier *specifier)
{
	NSString *identifier = specifier.identifier;
	if (![identifier hasPrefix:@"band"]) return -1;
	NSInteger band = [[identifier substringFromIndex:4] integerValue];
	return (band >= 0 && band < GEQ_NUM_BANDS) ? (int)band : -1;
}

@implementation GEQRootListController {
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

@end
