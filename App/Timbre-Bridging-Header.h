/*
 * Bridging header of the Theos app build. SwiftPM reaches the shared C engine
 * and Objective-C store as the GEQCore and TimbreStoreObjC modules; Theos
 * compiles TimbreKit's Swift files into the app module instead, so the same
 * headers come in here (TimbreKit guards its imports with `#if canImport(...)`).
 *
 * Straight from Shared/, not through TimbreKit/Sources/<target>/include/: with
 * -fmodules, clang would find the module.modulemap there and try to build the
 * SwiftPM module, whose headers resolve only with SwiftPM's include paths.
 * scripts/check_bridging_header.py (run by lint) keeps this list equal to
 * GEQCore.h + TimbreStoreObjC.h.
 */
#include "../Shared/geq_chain.h"
#include "../Shared/geq_cpu.h"
#include "../Shared/geq_device.h"
#include "../Shared/geq_dsp.h"
#include "../Shared/geq_profile.h"
#include "../Shared/geq_publish.h"
#include "../Shared/geq_settings.h"
#include "../Shared/geq_status.h"
#include "../Shared/geq_wire.h"

#import "../Shared/TMBDiagnostics.h"
#import "../Shared/TMBOutput.h"
#import "../Shared/TMBOutputs.h"
#import "../Shared/TMBPaneSupport.h"
#import "../Shared/TMBPublisher.h"
#import "../Shared/TMBStatusProbe.h"
#import "../Shared/TMBStore.h"
