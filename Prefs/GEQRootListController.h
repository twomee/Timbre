#import <Preferences/PSListController.h>

/*
 * Settings > Timbre. Thin UI layer: every change is persisted by
 * PSListController (cfprefsd) and then handed to TMBPublisher, which owns
 * building and publishing the config. No DSP or encoding logic lives here.
 */
@interface GEQRootListController : PSListController
@end
