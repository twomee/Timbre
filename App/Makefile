# The Timbre app: SwiftUI, installed at /var/jb/Applications/Timbre.app.
#
# The Swift sources are the app's own plus every TimbreKit file, compiled into
# one module (Theos has no SwiftPM package support for apps). The C engine and
# the Objective-C store are the same files as the GEQCore and TimbreStoreObjC
# SwiftPM targets, reached through Timbre-Bridging-Header.h (Theos picks up
# <instance>-Bridging-Header.h by name).
include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Timbre

# Keep in step with TimbreKit/Sources/GEQCore and TimbreKit/Sources/TimbreStoreObjC.
TIMBRE_C_FILES = ../Shared/geq_chain.c ../Shared/geq_cpu.c ../Shared/geq_device.c \
	../Shared/geq_dsp.c ../Shared/geq_profile.c ../Shared/geq_publish.c \
	../Shared/geq_settings.c ../Shared/geq_status.c ../Shared/geq_wire.c
TIMBRE_OBJC_FILES = ../Shared/TMBOutput.m ../Shared/TMBOutputs.m ../Shared/TMBPaneSupport.m \
	../Shared/TMBPublisher.m ../Shared/TMBStore.m

Timbre_FILES = $(sort $(wildcard Sources/*.swift)) \
	$(sort $(shell find ../TimbreKit/Sources/TimbreKit -name '*.swift')) \
	$(TIMBRE_C_FILES) $(TIMBRE_OBJC_FILES)
Timbre_FRAMEWORKS = UIKit SwiftUI Combine
Timbre_CFLAGS = -fobjc-arc -Wall -Werror
Timbre_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
