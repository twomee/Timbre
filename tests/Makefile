# Host unit tests (Linux/macOS, no iOS SDK needed).
CC ?= cc
SRC := ../Shared/geq_dsp.c ../Shared/geq_settings.c ../Shared/geq_policy.c ../Shared/geq_stream.c ../Shared/geq_chain.c ../Shared/geq_xfade.c ../Shared/geq_wire.c ../Shared/geq_publish.c ../Shared/geq_config_slot.c ../Shared/geq_status.c ../Shared/geq_device.c ../Shared/geq_profile.c ../Shared/geq_cpu.c
CFLAGS_COMMON := -std=c11 -D_DEFAULT_SOURCE -Wall -Wextra -Werror -g
BUILD := build
TESTS := test_main.c test_filters.c test_chain.c test_xfade.c test_wire.c test_publish.c test_config_slot.c test_status.c test_device.c test_profile.c test_cpu.c
MIN_COVERAGE ?= 80

.PHONY: run sanitize coverage clean

$(BUILD):
	mkdir -p $(BUILD)

run: | $(BUILD)
	$(CC) $(CFLAGS_COMMON) -O2 -o $(BUILD)/test_main $(TESTS) $(SRC) -lm
	./$(BUILD)/test_main

# Catches out-of-bounds writes into audio buffers and UB in the DSP.
sanitize: | $(BUILD)
	$(CC) $(CFLAGS_COMMON) -O1 -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer \
		-o $(BUILD)/test_san $(TESTS) $(SRC) -lm
	./$(BUILD)/test_san

coverage: | $(BUILD)
	cd $(BUILD) && $(CC) $(CFLAGS_COMMON) -O0 --coverage -o test_cov $(addprefix ../,$(TESTS)) \
		$(addprefix ../,$(SRC)) -lm && ./test_cov
	cd $(BUILD) && gcov -n test_cov-*.gcda | tee coverage.txt
	python3 ../scripts/check_coverage.py $(BUILD)/coverage.txt $(MIN_COVERAGE)

clean:
	rm -rf $(BUILD)
