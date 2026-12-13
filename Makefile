# Timbre - rootless (Dopamine / palera1n rootless) build.
# Canonical release builds run on macOS in CI (see .github/workflows/ci.yml):
# arm64e binaries for system daemons need Apple clang's arm64e ABI.
# The 16.5 SDK is Theos' patched SDK, which ships Preferences.framework stubs.
export THEOS_PACKAGE_SCHEME ?= rootless
export ARCHS ?= arm64 arm64e
export TARGET ?= iphone:clang:16.5:15.0

# test/lint targets work without Theos (CI runs them on plain Ubuntu).
ifdef THEOS

INSTALL_TARGET_PROCESSES = audiomxd mediaserverd Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Timbre

Timbre_FILES = Tweak/Tweak.x Tweak/TMBRouteWatcher.m \
	Shared/geq_dsp.c Shared/geq_settings.c Shared/geq_policy.c Shared/geq_stream.c \
	Shared/geq_chain.c Shared/geq_xfade.c Shared/geq_wire.c Shared/geq_publish.c Shared/geq_config_slot.c Shared/geq_status.c Shared/geq_device.c Shared/geq_profile.c Shared/geq_cpu.c \
	Shared/TMBPublisher.m Shared/TMBStore.m Shared/TMBOutput.m Shared/TMBOutputs.m
Timbre_CFLAGS = -fobjc-arc -O2 -Wall -Werror
Timbre_FRAMEWORKS = AudioToolbox Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Prefs App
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
