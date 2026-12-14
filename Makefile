# Timbre - rootless (Dopamine / palera1n rootless) build.
# Canonical release builds run on macOS in CI (see .github/workflows/ci.yml):
# arm64e binaries for system daemons need Apple clang's arm64e ABI.
# The tweak needs public frameworks only (AudioToolbox, Foundation), so any iOS
# SDK Theos can use works; CI passes Theos' 16.5 SDK. The app picks its own SDK
# (App/Makefile). UserNotifications is deliberately not linked: the dylib is
# injected into the audio daemons too, and only SpringBoard's new-device
# notifier uses it, looking its classes up at runtime (TMBNewDeviceNotifier.m).
export THEOS_PACKAGE_SCHEME ?= rootless
export ARCHS ?= arm64 arm64e
export TARGET ?= iphone:clang:16.5:15.0
# The owner's AutoEq kill switch: `make package AUTOEQ_SEARCH=0` builds without
# AutoEq search (App/Makefile) and without the new-headphones offer (below).
export AUTOEQ_SEARCH ?= 1
ifeq ($(filter $(AUTOEQ_SEARCH),0 1),)
$(error AUTOEQ_SEARCH must be 0 or 1, not "$(AUTOEQ_SEARCH)")
endif

# test/lint targets work without Theos (CI runs them on plain Ubuntu).
ifdef THEOS

INSTALL_TARGET_PROCESSES = audiomxd mediaserverd

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Timbre

Timbre_FILES = Tweak/Tweak.x Tweak/TMBRouteWatcher.m Tweak/TMBNewDeviceNotifier.m \
	Shared/geq_dsp.c Shared/geq_settings.c Shared/geq_policy.c Shared/geq_stream.c \
	Shared/geq_chain.c Shared/geq_xfade.c Shared/geq_wire.c Shared/geq_publish.c Shared/geq_config_slot.c Shared/geq_status.c Shared/geq_device.c Shared/geq_profile.c Shared/geq_cpu.c \
	Shared/TMBPublisher.m Shared/TMBStore.m Shared/TMBOutput.m Shared/TMBOutputs.m
Timbre_CFLAGS = -fobjc-arc -O2 -Wall -Werror
ifeq ($(AUTOEQ_SEARCH),0)
Timbre_CFLAGS += -DTIMBRE_NO_AUTOEQ_SEARCH
endif
Timbre_FRAMEWORKS = AudioToolbox Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += App
include $(THEOS_MAKE_PATH)/aggregate.mk
endif

.PHONY: test coverage lint format objc-test
test:
	$(MAKE) -C tests run

objc-test:
	$(MAKE) -C tests/objc run

coverage:
	$(MAKE) -C tests coverage

lint:
	./scripts/lint.sh

format:
	./scripts/lint.sh --fix
