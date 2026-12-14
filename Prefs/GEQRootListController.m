#import "GEQRootListController.h"

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

#import "../Shared/GEQPrefsBridge.h"

@implementation GEQRootListController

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

- (void)publish
{
	if (![GEQPrefsBridge publishFromPreferences]) {
		UIAlertController *alert = [UIAlertController
		        alertControllerWithTitle:@"GlobalEQ"
		                         message:@"Could not deliver settings to the audio "
		                                 @"service. Try reopening this page."
		                  preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"OK"
		                                          style:UIAlertActionStyleDefault
		                                        handler:nil]];
		[self presentViewController:alert animated:YES completion:nil];
	}
}

- (void)applyGains:(const int *)gains
{
	[GEQPrefsBridge writeBandGains:gains];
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
