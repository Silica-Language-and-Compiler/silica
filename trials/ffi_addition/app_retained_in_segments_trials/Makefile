THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
APP_TRIAL_DIR := $(abspath $(THIS_DIR))
APP_LABEL := app_retained_in_segments_trials
# Retained buffers (alloc_buf_retained) are legal only when handed to a retaining C wrapper, so these
# state-segment trials need the FFI harness. A trial that needs a runtime knob keeps it in <name>.env.
APP_EXECUTABLES := \
	dangerous_retained_buffer_larger_than_first_chunk_room \
	dangerous_retained_hole_reused_after_retire \
	dangerous_retained_many_small_buffers_stay_put \
	dangerous_retained_one_mib_buffer_stays_put

include $(abspath $(THIS_DIR)/../common_app.mk)

.PHONY: all integrate clean fixtures

all: integrate

integrate-run: fixtures
integrate-run:
	$(APP_INTEGRATE_BODY)

clean:
	@cd "$(THIS_DIR)" && $(call TRIAL_RM_UNTRACKED,$(APP_EXECUTABLES) dangerous_exposure_source); rm -f *.sams *.o *.iface  silica.config silica.link .integrate_counts silica.compile.order silica.needs_runtime silica.atoms *$(SOUT_EXT)
