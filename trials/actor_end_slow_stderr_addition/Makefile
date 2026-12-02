# Makefile for the actor-end trials with a slow standard-error reader (dangerous actors) in actor_end_slow_stderr_addition.
# The trials are FFI worker (dangerous) actors, so they link the wrapper archives of ffi_addition and
# reuse that suite's fixtures and integrate body (ffi_addition/common_app.mk), as the app trials of
# transport_addition do. This directory is one app directory: every trial is a main-bearing unit.
THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
APP_TRIAL_DIR := $(abspath $(THIS_DIR))
APP_LABEL := actor_end_slow_stderr_addition
APP_EXECUTABLES := \
	dangerous_root_actors_end_normally_slow_stderr \
	dangerous_actors_fail_reports_to_stderr_slow_stderr \
	dangerous_actors_fail_with_reporter_slow_stderr

FFI_TRIAL_DIR := $(abspath $(THIS_DIR)/../ffi_addition)
# The platform's view of dangerous_exposure_source, relative to this directory (FFI_PLATFORM comes
# from fixtures_paths.mk, read by the include below, so the assignment is recursive).
APP_EXPOSURE_LINK = ../ffi_addition/fixtures/build/$(FFI_PLATFORM)/dangerous_exposure_source

include $(FFI_TRIAL_DIR)/common_app.mk

.PHONY: all integrate clean fixtures

all: integrate

integrate-run: fixtures
integrate-run:
	$(APP_INTEGRATE_BODY)

clean:
	@cd "$(THIS_DIR)" && $(call TRIAL_RM_UNTRACKED,$(APP_EXECUTABLES) dangerous_exposure_source); rm -f *.sams *.o *.iface  silica.config silica.link .integrate_counts silica.compile.order silica.needs_runtime silica.atoms *$(SOUT_EXT)
