/*
 * TMBPaneSupport - the small pure-Foundation output rules the app's route
 * reading uses (TimbreKit's OutputInfo+Route), host-tested: the no-route ->
 * speaker fallback, the call-earpiece remap and generic output names. The name
 * is historical: these rules began in the Settings pane, removed in ADR 0004.
 */
#import <Foundation/Foundation.h>

#import "TMBOutput.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBPaneSupport : NSObject

/* `output`, or the built-in speaker (id "speaker", name "iPhone Speaker")
 * when there is no route. Never nil. */
+ (TMBOutput *)outputOrSpeaker:(nullable TMBOutput *)output;

/* The output the app edits: the speaker profile when the current output is
 * the call earpiece ("Receiver" port: during a call the speaker profile is
 * what the user would hear on loudspeaker), else `output` (nil -> speaker). */
+ (TMBOutput *)editableOutputForCurrent:(nullable TMBOutput *)output;

/* YES when the current output is a call route (BluetoothHFP or Receiver):
 * edits are stored but only take effect after the call. */
+ (BOOL)isCallRouteOutput:(nullable TMBOutput *)output;

/* The output's name, or the kind's generic name when it is empty/blank:
 * "iPhone Speaker", "Bluetooth", "Headphones", "USB Audio", "Other". */
+ (NSString *)displayNameForOutput:(TMBOutput *)output;
+ (NSString *)genericNameForKind:(geq_device_kind)kind;

@end

NS_ASSUME_NONNULL_END
