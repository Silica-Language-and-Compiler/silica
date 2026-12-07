THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
APP_TRIAL_DIR := $(abspath $(THIS_DIR))
APP_LABEL := app_foreign_chunk_trials
# Hosted foreign calls run on their own guarded chunk of the actor's chain (default 256 KiB,
# SILICA_FFI_STACK_BYTES). A trial that needs another size keeps it in <name>.env beside its source;
# common_app.mk adds that file to the run's environment.
APP_EXECUTABLES := \
	dangerous_ffi_call_deep_in_chunk \
	dangerous_ffi_stack_within_limit \
	dangerous_ffi_stack_overflow_is_foreign_fault \
	dangerous_ffi_guarded_fault_at_depth \
	dangerous_ffi_call_null_function_pointer \
	dangerous_ffi_eight_int_args \
	dangerous_ffi_text_echo_at_depth \
	dangerous_ffi_chunk_memory_usage \
	dangerous_ffi_call_frame_cleared

include $(abspath $(THIS_DIR)/../common_app.mk)

.PHONY: all integrate clean fixtures

all: integrate

integrate-run: fixtures
integrate-run:
	$(APP_INTEGRATE_BODY)

clean:
	@cd "$(THIS_DIR)" && $(call TRIAL_RM_UNTRACKED,$(APP_EXECUTABLES) dangerous_exposure_source); rm -f *.sams *.o *.iface  silica.config silica.link .integrate_counts silica.compile.order silica.needs_runtime silica.atoms *$(SOUT_EXT)
