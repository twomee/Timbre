#import <Preferences/PSListController.h>

/*
 * Settings > GlobalEQ. Thin UI layer: every change is persisted by
 * PSListController (cfprefsd) and then handed to GEQPrefsBridge, which owns
 * packing and publishing. No DSP or encoding logic lives here.
 */
@interface GEQRootListController : PSListController
@end
