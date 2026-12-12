#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

#import "../Shared/TMBPublisher.h"

@implementation GEQRootListController {
	/* Main queue only. The failure alert is shown once per failure streak. */
	BOOL _failureAlertShown;
}

- (NSArray *)specifiers
{
	if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
	return _specifiers;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	/* Opening the pane re-publishes, which also recovers from a daemon or
	 * notifyd restart without needing a respring. */
	[self publish];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier
{
	/* Sliders deliver fractional values; the engine works in whole dB. */
	if ([value isKindOfClass:[NSNumber class]] &&
	    [[specifier propertyForKey:@"cell"] isEqualToString:@"PSSliderCell"])
		value = @(lround([value doubleValue]));

	[super setPreferenceValue:value specifier:specifier];
	[self publish];
}

/* Never blocks the UI: TMBPublisher publishes on its own queue (it may wait
 * for the cross-process publish lock) and coalesces rapid slider changes. */
- (void)publish
{
	__weak GEQRootListController *weakSelf = self;
	[TMBPublisher publishFromPreferencesAsync:^(BOOL ok) {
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

- (void)applyGains:(const int *)gains
{
	[TMBPublisher writeBandGains:gains];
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
		[sheet addAction:[UIAlertAction actionWithTitle:@(preset->name)
		                                          style:UIAlertActionStyleDefault
		                                        handler:^(UIAlertAction *action) {
			                                        [self applyGains:preset->gains_db];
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
