# macOS host tests for the Objective-C store, output identity and publisher
# (needs Foundation, so macOS only; CI runs it in the macOS build job).
# TMBOutputs.m (the AVAudioSession lookup) is deliberately not built here:
# under TMB_TESTING the publisher never references it.
CC = clang
SHARED := ../../Shared
# Only the C sources the ObjC classes link against.
C_SRC := $(SHARED)/geq_dsp.c $(SHARED)/geq_settings.c $(SHARED)/geq_publish.c $(SHARED)/geq_wire.c \
	$(SHARED)/geq_chain.c $(SHARED)/geq_xfade.c $(SHARED)/geq_device.c $(SHARED)/geq_profile.c
CFLAGS := -fobjc-arc -Wall -Wextra -Werror -g -DTMB_TESTING -I$(SHARED) -I.. -I../../Tweak
BUILD := build

.PHONY: run clean

$(BUILD):
	mkdir -p $(BUILD)

run: | $(BUILD)
	$(CC) $(CFLAGS) -o $(BUILD)/tmbstore_tests TMBStoreTests.m $(SHARED)/TMBStore.m $(C_SRC) \
		-framework Foundation
	./$(BUILD)/tmbstore_tests
	$(CC) $(CFLAGS) -o $(BUILD)/tmbpublisher_tests TMBPublisherTests.m $(SHARED)/TMBPublisher.m \
		$(SHARED)/TMBStore.m $(SHARED)/TMBOutput.m $(C_SRC) -framework Foundation
	./$(BUILD)/tmbpublisher_tests
	$(CC) $(CFLAGS) -o $(BUILD)/tmbroutewatcher_tests TMBRouteWatcherTests.m \
		../../Tweak/TMBRouteWatcher.m $(SHARED)/TMBPublisher.m $(SHARED)/TMBStore.m \
		$(SHARED)/TMBOutput.m $(C_SRC) -framework Foundation
	./$(BUILD)/tmbroutewatcher_tests
	$(CC) $(CFLAGS) -o $(BUILD)/tmbpanesupport_tests TMBPaneSupportTests.m $(SHARED)/TMBPaneSupport.m \
		$(SHARED)/TMBStore.m $(SHARED)/TMBOutput.m $(C_SRC) -framework Foundation
	./$(BUILD)/tmbpanesupport_tests
	$(CC) $(CFLAGS) -o $(BUILD)/tmbdiagnostics_tests TMBDiagnosticsTests.m $(SHARED)/TMBDiagnostics.m \
		$(SHARED)/geq_status.c $(SHARED)/geq_cpu.c -framework Foundation
	./$(BUILD)/tmbdiagnostics_tests
	$(CC) $(CFLAGS) -o $(BUILD)/tmbstatusprobe_tests TMBStatusProbeTests.m $(SHARED)/TMBStatusProbe.m \
		$(SHARED)/TMBDiagnostics.m $(SHARED)/geq_status.c $(SHARED)/geq_cpu.c $(SHARED)/geq_wire.c \
		$(SHARED)/geq_dsp.c $(SHARED)/geq_settings.c -framework Foundation
	./$(BUILD)/tmbstatusprobe_tests

clean:
	rm -rf $(BUILD)
