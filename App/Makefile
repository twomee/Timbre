# The Timbre app: SwiftUI, installed at /var/jb/Applications/Timbre.app.
#
# The Swift sources are the app's own plus every TimbreKit file, compiled into
# one module (Theos has no SwiftPM package support for apps). The C engine and
# the Objective-C store are the same files as the GEQCore and TimbreStoreObjC
# SwiftPM targets, reached through Timbre-Bridging-Header.h (Theos picks up
# <instance>-Bridging-Header.h by name).

# SDK: the active Xcode's iOS SDK, not the TARGET/SYSROOT the package build
# passes down (Theos' patched 16.5 SDK in CI). That SDK's Swift interfaces were
# built by Swift 5.8, and a newer compiler cannot rebuild SwiftUI's interface
# from it ("this SDK is not supported by the compiler"). The patched SDK is only
# needed for the Prefs bundle's private Preferences.framework; the app uses public
# frameworks only. The deployment target stays iOS 15.0.
APP_SDK_PATH := $(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
APP_SDK_VERSION := $(shell xcrun --sdk iphoneos --show-sdk-version 2>/dev/null)
ifeq ($(APP_SDK_PATH),)
$(error The app needs Xcode's iOS SDK (xcrun --sdk iphoneos found none))
endif
override TARGET := iphone:clang:$(APP_SDK_VERSION):15.0
override SYSROOT := $(APP_SDK_PATH)
override ISYSROOT := $(APP_SDK_PATH)

# arm64 only. arm64e is needed only by code injected into arm64e system
# processes (the tweak dylib, the Prefs bundle); an arm64 main executable runs
# natively on arm64e devices. It also avoids a mixed arm64e image: swiftc does
# not sign class_ro pointers while clang does, so ld marks the image unsigned
# while the ObjC classes keep signed fixups.
override ARCHS := arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Timbre

# Derived from the SwiftPM targets' symlink directories (the source of truth),
# compiled from Shared/ itself so object paths stay readable.
TIMBRE_C_FILES = $(addprefix ../Shared/,$(sort $(notdir \
	$(wildcard ../TimbreKit/Sources/GEQCore/*.c))))
TIMBRE_OBJC_FILES = $(addprefix ../Shared/,$(sort $(notdir \
	$(wildcard ../TimbreKit/Sources/TimbreStoreObjC/*.m))))
ifeq ($(TIMBRE_C_FILES),)
$(error no C sources found under ../TimbreKit/Sources/GEQCore)
endif

Timbre_FILES = $(sort $(shell find Sources -name '*.swift')) \
	$(sort $(shell find ../TimbreKit/Sources/TimbreKit -name '*.swift')) \
	$(TIMBRE_C_FILES) $(TIMBRE_OBJC_FILES)
Timbre_FRAMEWORKS = UIKit SwiftUI Combine
Timbre_CFLAGS = -fobjc-arc -Wall -Werror
Timbre_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
