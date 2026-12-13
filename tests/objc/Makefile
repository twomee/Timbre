# macOS host tests for the Objective-C settings store (needs Foundation, so
# macOS only; CI runs it in the macOS build job).
CC = clang
SHARED := ../../Shared
# Only the C sources TMBStore.m links against.
C_SRC := $(SHARED)/geq_dsp.c $(SHARED)/geq_settings.c $(SHARED)/geq_publish.c $(SHARED)/geq_wire.c \
	$(SHARED)/geq_chain.c $(SHARED)/geq_xfade.c
CFLAGS := -fobjc-arc -Wall -Wextra -Werror -g -DTMB_TESTING -I$(SHARED) -I..
BUILD := build

.PHONY: run clean

$(BUILD):
	mkdir -p $(BUILD)

run: | $(BUILD)
	$(CC) $(CFLAGS) -o $(BUILD)/tmbstore_tests TMBStoreTests.m $(SHARED)/TMBStore.m $(C_SRC) \
		-framework Foundation
	./$(BUILD)/tmbstore_tests

clean:
	rm -rf $(BUILD)
