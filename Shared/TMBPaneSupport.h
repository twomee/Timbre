/*
 * TMBPaneSupport - the small pure-Foundation rules behind the Settings pane,
 * kept out of the UI controller so they are host-tested: the no-route ->
 * speaker fallback, generic output names, and slider-range clamping.
 */
#import <Foundation/Foundation.h>

#import "TMBOutput.h"
#import "TMBStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBPaneSupport : NSObject

/* `output`, or the built-in speaker (id "speaker", name "iPhone Speaker")
 * when there is no route. Never nil. */
+ (TMBOutput *)outputOrSpeaker:(nullable TMBOutput *)output;

/* The output the pane edits: the speaker profile when the current output is
 * the call earpiece ("Receiver" port: during a call the speaker profile is
 * what the user would hear on loudspeaker), else `output` (nil -> speaker). */
+ (TMBOutput *)editableOutputForCurrent:(nullable TMBOutput *)output;

/* YES when the current output is a call route (BluetoothHFP or Receiver):
 * edits are stored but only take effect after the call. */
+ (BOOL)isCallRouteOutput:(nullable TMBOutput *)output;

/* The footer of the "now playing" group: @"Changes apply after the call." for
 * a call route, else nil (keep the plist's footer). */
+ (nullable NSString *)callFooterForOutput:(nullable TMBOutput *)output;

/* The output's name, or the kind's generic name when it is empty/blank:
 * "iPhone Speaker", "Bluetooth", "Headphones", "USB Audio", "Other". */
+ (NSString *)displayNameForOutput:(TMBOutput *)output;
+ (NSString *)genericNameForKind:(geq_device_kind)kind;

/* Fills GEQ_NUM_BANDS slider values for the profile's sound preset: its
 * ten-band gains clamped to the slider range -12..+12 (hand-edited presets may
 * hold up to +-24), or all 0 when it is not a ten-band preset. */
+ (void)sliderGains:(int *)out forPresetId:(nullable NSString *)presetId store:(TMBStore *)store;

@end

NS_ASSUME_NONNULL_END
