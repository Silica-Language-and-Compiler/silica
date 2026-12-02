# The hosted (:ble_gatt) carrier on Linux without a radio (transport_ble_plan.md stage 11): the carrier's spawn line,
# the link with the BlueZ wrapper (libsilica_ble.a from compiler/stdlib/ble/silica_ble_bluez.c, built by the
# ffi_addition fixtures on Linux hosts) and the two :open addresses the carrier refuses before any Bluetooth traffic.
# Run on Linux AArch64 only (the suite Makefile adds it to SUB_TRIALS there): the macOS wrapper needs CoreBluetooth's
# frameworks at link time, which the app harness does not pass, and Linux x86-64 does not provide the carrier yet.
THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
APP_TRIAL_DIR := $(abspath $(THIS_DIR))
APP_LABEL := app_transport_ble_open_refused
APP_EXECUTABLES := dangerous_ble_open_refused
APP_LINK_OBJECTS := Carrier.o carrier_support.o dangerous_ble.o dangerous_ble_gatt_carrier.o

FFI_TRIAL_DIR := $(abspath $(THIS_DIR)/../../ffi_addition)
# The platform's view of dangerous_exposure_source, relative to this directory (FFI_PLATFORM comes
# from fixtures_paths.mk, read by the include below, so the assignment is recursive).
APP_EXPOSURE_LINK = ../../ffi_addition/fixtures/build/$(FFI_PLATFORM)/dangerous_exposure_source

include $(FFI_TRIAL_DIR)/common_app.mk

.PHONY: all integrate clean fixtures

all: integrate

integrate-run: fixtures
integrate-run:
	$(APP_INTEGRATE_BODY)

clean:
	@cd "$(THIS_DIR)" && $(call TRIAL_RM_UNTRACKED,$(APP_EXECUTABLES) dangerous_exposure_source); rm -f *.sams *.o *.iface  silica.config silica.link .integrate_counts silica.compile.order silica.needs_runtime silica.atoms *.sout
