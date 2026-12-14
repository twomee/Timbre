/*
 * TMBOutputs - reads the current audio route. The only code that talks to
 * AVAudioSession, and it does so at runtime (dlopen + NSClassFromString):
 * nothing links AVFAudio/AVFoundation, so the audio daemons the dylib is
 * injected into never load it. Only SpringBoard and the Settings app call it.
 * Not built into the macOS host tests.
 */
#import <Foundation/Foundation.h>

#import "TMBOutput.h"

NS_ASSUME_NONNULL_BEGIN

@interface TMBOutputs : NSObject
/* First output port of AVAudioSession.sharedInstance.currentRoute; nil if
 * there is none or AVAudioSession is unavailable (logged once). Any thread. */
+ (nullable TMBOutput *)currentOutput;
@end

NS_ASSUME_NONNULL_END
