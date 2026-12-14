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
# from it ("this SDK is not supported by the compiler"). The app uses public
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
# processes (the tweak dylib); an arm64 main executable runs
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
Timbre_FRAMEWORKS = UIKit SwiftUI Combine UserNotifications
Timbre_CFLAGS = -fobjc-arc -Wall -Werror
Timbre_CODESIGN_FLAGS = -Sentitlements.plist

# The version comes from ../control, the single source. Before anything is
# compiled or signed, a copy of Resources/Info.plist gets
#   TMBPackageVersion          the full package version (1.0.0~beta1), which
#                              About and the AutoEq User-Agent show;
#   CFBundleShortVersionString its numeric base (1.0.0): Apple's key must be
#                              dot-separated integers.
# The copy sits in a resource dir listed after Resources, so it replaces the
# original in the bundle (Theos rsyncs the dirs in order).
TIMBRE_VERSION := $(shell sed -n 's/^Version:[[:space:]]*//p' ../control)
TIMBRE_SHORT_VERSION := $(shell printf '%s' '$(TIMBRE_VERSION)' | sed -E 's/[~+-].*$$//')
ifeq ($(shell printf '%s' '$(TIMBRE_VERSION)' | grep -Ex '[0-9][0-9A-Za-z.+~-]*'),)
$(error control has no usable Version (got "$(TIMBRE_VERSION)"))
endif
ifeq ($(shell printf '%s' '$(TIMBRE_SHORT_VERSION)' | grep -Ex '[0-9]+(\.[0-9]+){0,2}'),)
$(error the numeric base of Version $(TIMBRE_VERSION) is not 1 to 3 integers: "$(TIMBRE_SHORT_VERSION)")
endif
# One fixed folder (THEOS_OBJ_DIR changes per architecture pass); its content
# depends only on control.
TIMBRE_GENERATED_RESOURCES := .theos/generated-resources
_TIMBRE_PLIST := $(shell mkdir -p '$(TIMBRE_GENERATED_RESOURCES)' \
	&& cp Resources/Info.plist '$(TIMBRE_GENERATED_RESOURCES)/Info.plist' \
	&& plutil -replace CFBundleShortVersionString -string '$(TIMBRE_SHORT_VERSION)' '$(TIMBRE_GENERATED_RESOURCES)/Info.plist' \
	&& plutil -replace TMBPackageVersion -string '$(TIMBRE_VERSION)' '$(TIMBRE_GENERATED_RESOURCES)/Info.plist' \
	&& echo ok)
ifneq ($(_TIMBRE_PLIST),ok)
$(error could not write the versioned Info.plist into $(TIMBRE_GENERATED_RESOURCES))
endif
Timbre_RESOURCE_DIRS = Resources $(TIMBRE_GENERATED_RESOURCES)

# The owner's AutoEq kill switch (the top-level Makefile exports it):
# AUTOEQ_SEARCH=0 compiles the app with TIMBRE_NO_AUTOEQ_SEARCH and leaves the
# network adapters out, so the binary has no code that can reach AutoEq.
AUTOEQ_SEARCH ?= 1
ifeq ($(AUTOEQ_SEARCH),0)
Timbre_SWIFTFLAGS += -DTIMBRE_NO_AUTOEQ_SEARCH
Timbre_FILES := $(filter-out %/Live/URLSessionFetcher.swift %/Live/FileIndexCache.swift,$(Timbre_FILES))
endif

include $(THEOS_MAKE_PATH)/application.mk
