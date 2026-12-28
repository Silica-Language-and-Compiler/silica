# Makefile for the transport trials (transport_serialization_design.md): wire protocols, the
# transport builtins, the carrier properties and framing. The built-in modules the trials use
# (STDLIB_MODS) are linked into .trial_stdlib/ as Supervisor is. The TCP listener trial, which
# links the socket wrappers, is the sub-trial app_transport_tcp_listener (SUB_TRIALS); app_transport_tcp_listen_any app_transport_tcp_link_rules app_transport_udp_link_rules
# is the same with the "listen:any:<port>" wildcard listener.
# Uses silica-compiler (Phase 2) to generate assembly, then assembles and links
# No Rust code - only silica-compiler + assembler + linker
#
# silica-compiler reads silica.config and outputs .sams (assembly) files.
# Assembler: clang -c (Rust toolchain does not ship a standalone assembler)
# Linker: rust-lld if available, else clang

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
include $(THIS_DIR)../silica_compiler.mk

# Rust toolchain linker (rust-lld) - optional override
RUST_SYSROOT := $(shell rustc --print sysroot 2>/dev/null)
RUST_TARGET := $(shell rustc -vV 2>/dev/null | sed -n "s/^host: *//p")
RUST_LLD := $(RUST_SYSROOT)/lib/rustlib/$(RUST_TARGET)/bin/rust-lld

# Use rust-lld if it exists, otherwise clang for linking
LINKER := $(shell test -x "$(RUST_LLD)" && echo "$(RUST_LLD)" || echo "clang")
ASSEMBLER := clang

# macOS: linker flags for minimal executable (when using rust-lld)
MACOS_SDK := $(shell xcrun --sdk macosx --show-sdk-path 2>/dev/null)
MACOS_MIN_VERSION := 26.0
ASFLAGS_macos := -mmacosx-version-min=$(MACOS_MIN_VERSION)
LDFLAGS_rust-lld := -arch arm64 -platform_version macos $(MACOS_MIN_VERSION) $(MACOS_MIN_VERSION) -syslibroot $(MACOS_SDK) -lSystem -e main
LDFLAGS_clang := -Wl,-e,main -Wl,-macos_version_min,$(MACOS_MIN_VERSION)

TRIAL_DIR := $(notdir $(patsubst %/,%,$(THIS_DIR)))
MSG_PREFIX := $(TRIAL_DIR)/

# The language's built-in modules (compiler/stdlib) the flat trials here link.
STDLIB_MODS := wire_etf wireframe Carrier Link storelog
# Sub-trials with a Makefile of their own, run after the flat trials and counted with them.
SUB_TRIALS := app_transport_tcp_listener app_transport_tcp_loopback_link app_transport_tcp_listen_any app_transport_store_memory app_transport_store_backing app_transport_tcp_link_rules app_transport_udp_link_rules app_transport_tcp_both_sides app_transport_tcp_peer_close app_transport_tcp_large_frame app_transport_tcp_max_frame app_transport_tcp_close_after_end app_transport_tcp_accept_supervised app_transport_tcp_many_connections app_transport_tcp_many_burst app_transport_tcp_malformed app_transport_udp_malformed
# The (:ble_gatt) carrier linked with the BlueZ wrapper, on the one target whose app harness links it (its Makefile
# says why).
SUB_TRIALS += $(if $(filter linux_aarch64,$(SILICA_EMIT_TARGET)),app_transport_ble_open_refused)


.DEFAULT_GOAL := all
.PHONY: all clean assembly objects executables integrate help silica.config

all: executables

# Stage 1: Rebuild silica.config (all *.silica under this directory, relative paths)
silica.config:
	@cd "$(THIS_DIR)" && find "$$PWD" -maxdepth 1 -type f -name '*.silica' | LC_ALL=C sort | sed "s|^$$PWD/||" > silica.config && $(TRIAL_SUPPORT_CONFIG) && mkdir -p .trial_stdlib && for m in $(STDLIB_MODS); do ln -sfn ../../../compiler/stdlib/$$m.silica .trial_stdlib/$$m.silica && echo .trial_stdlib/$$m.silica >> silica.config; done

# Stage 2: silica-compiler generates .sams (reads silica.config)
assembly: clean silica.config
	@echo "Compiling with silica-compiler..."
	@rm -f *.sams silica.compile.order silica.needs_runtime silica.atoms silica.shapes silica.link __silica_runtime.sams; \
	$(RUN_SILICA_COMPILER)
	@echo "✅ $(MSG_PREFIX)Assembly generated"

# Stage 3: Assemble .sams -> .o (no Rust code, clang assembler only)
objects: assembly
	@for sams in *.sams; do \
		[ -f "$$sams" ] || continue; \
	base=$${sams%.sams}; \
	echo "Assembling: $$sams -> $$base.o"; \
	$(ASSEMBLER) $(ASFLAGS_macos) -c -x assembler $$sams -o $$base.o; \
	done

# Stage 4: Link .o -> executable (rust-lld or clang)
executables: objects
	@$(TRIAL_SUPPORT_ASSEMBLE); \
	for m in $(STDLIB_MODS); do [ -f .trial_stdlib/$$m.sams ] && { $(ASSEMBLER) $(ASFLAGS_macos) -c -x assembler .trial_stdlib/$$m.sams -o .trial_stdlib/$$m.o || echo "❌❌ assembling $$m failed"; }; done; \
	for o in *.o; do \
	[ -f "$$o" ] || continue; \
	base=$${o%.o}; \
[ "$$base" = "__silica_runtime" ] && continue; \
runtime_obj=""; \
[ -f "__silica_runtime.o" ] && runtime_obj="__silica_runtime.o"; \
runtime_obj="$$runtime_obj $(call TRIAL_SUPPORT_OBJ,$$base.silica)"; \
	for m in $(STDLIB_MODS); do [ -f ".trial_stdlib/$$m.o" ] && runtime_obj="$$runtime_obj .trial_stdlib/$$m.o"; done; \
	if test -x "$(RUST_LLD)"; then \
		$(RUST_LLD) -flavor darwin -o $$base $$o $$runtime_obj $(LDFLAGS_rust-lld) && echo "  ✅ $(MSG_PREFIX)$$base (rust-lld)"; \
	else \
		$(ASSEMBLER) $$o $$runtime_obj -o $$base $(LDFLAGS_clang) && echo "  ✅ $(MSG_PREFIX)$$base (clang)"; \
	fi; \
	done

# integrate: compile .silica per silica.config, diff .sams vs .ascomp, run binaries, diff .sout vs .scout
integrate-run:
	@$(MAKE) -f "$(THIS_DIR)Makefile" clean
	@$(MAKE) -f "$(THIS_DIR)Makefile" silica.config
	@rm -f .integrate_counts; ok=0; ko=0; failed=0; \
	if [ ! -s silica.config ]; then \
		echo "❌❌ $(MSG_PREFIX)silica.config missing after generation"; \
		$(INTEGRATE_DOT_FAIL); \
		printf '%d %d\n' 0 1 > .integrate_counts; \
		exit 1; \
	fi; \
	rm -f *.sams *.iface silica.compile.order silica.needs_runtime silica.atoms silica.shapes silica.link __silica_runtime.sams; \
	$(call INTEGRATE_TARGET_FAIL_TRIALS); \
	echo "Compiling with silica-compiler..."; \
	if ! { $(call RUN_SILICA_COMPILER_ISOLATING_WITH,$(abspath $(SILICA_COMPILER))); }; then \
		echo "❌❌ $(MSG_PREFIX)compilation failed"; \
		$(INTEGRATE_DOT_FAIL); \
		printf '%d %d\n' 0 1 > .integrate_counts; \
		exit 1; \
	fi; \
	$(call INTEGRATE_COMPILE_REJECTS,$(MSG_PREFIX)); \
	for sams in *.sams; do \
		[ -f "$$sams" ] || continue; \
		base=$${sams%.sams}; \
	[ "$$base" = "__silica_runtime" ] && continue; \
	[ "$$base" = "__silica_runtime" ] && continue; \
		if [ -n "$(TRIAL_SKIP_GOLDEN)" ]; then \
			: golden assembly check skipped; \
		elif [ ! -f "$$base$(ASCOMP_EXT)" ]; then \
			echo "❌❌ $(MSG_PREFIX)$$base has no .ascomp file"; \
			$(INTEGRATE_DOT_FAIL); \
			ko=$$((ko + 1)); failed=1; \
		elif ! diff -Bw -q "$$sams" "$$base$(ASCOMP_EXT)" > /dev/null 2>&1; then \
			echo "❌❌ $(MSG_PREFIX)$$base .sams differs from .ascomp"; \
			$(INTEGRATE_DOT_FAIL); \
			diff -Bw "$$sams" "$$base$(ASCOMP_EXT)" || true; \
			ko=$$((ko + 1)); failed=1; \
		else \
			echo "✅✅ $(MSG_PREFIX)$$base assembly matches .ascomp"; \
			$(INTEGRATE_DOT_OK); \
			ok=$$((ok + 1)); \
		fi; \
	done; \
	for sams in *.sams; do \
		[ -f "$$sams" ] || continue; \
		base=$${sams%.sams}; \
		echo "Assembling $$sams..."; \
		if ! $(ASSEMBLER) $(ASFLAGS_macos) -c -x assembler $$sams -o $$base.o; then \
		echo "❌❌ $(MSG_PREFIX)$$base assemble failed"; \
		$(INTEGRATE_DOT_FAIL); \
		bf="$$bf $$base "; ko=$$((ko + 1)); failed=1; \
	fi; \
	done; \
	$(TRIAL_SUPPORT_ASSEMBLE); \
	for m in $(STDLIB_MODS); do [ -f .trial_stdlib/$$m.sams ] && { $(ASSEMBLER) $(ASFLAGS_macos) -c -x assembler .trial_stdlib/$$m.sams -o .trial_stdlib/$$m.o || echo "❌❌ assembling $$m failed"; }; done; \
	for o in *.o; do \
		[ -f "$$o" ] || continue; \
		base=$${o%.o}; \
	[ "$$base" = "__silica_runtime" ] && continue; \
	runtime_obj=""; \
	[ -f "__silica_runtime.o" ] && runtime_obj="__silica_runtime.o"; \
	runtime_obj="$$runtime_obj $(call TRIAL_SUPPORT_OBJ,$$base.silica)"; \
	for m in $(STDLIB_MODS); do [ -f ".trial_stdlib/$$m.o" ] && runtime_obj="$$runtime_obj .trial_stdlib/$$m.o"; done; \
		echo "Linking $$base..."; \
		if test -x "$(RUST_LLD)"; then \
			if ! $(RUST_LLD) -flavor darwin -o $$base $$o $$runtime_obj $(LDFLAGS_rust-lld); then \
			echo "❌❌ $(MSG_PREFIX)$$base link failed"; \
			$(INTEGRATE_DOT_FAIL); \
			bf="$$bf $$base "; ko=$$((ko + 1)); failed=1; \
		fi; \
		else \
			if ! $(ASSEMBLER) $$o $$runtime_obj -o $$base $(LDFLAGS_clang); then \
			echo "❌❌ $(MSG_PREFIX)$$base link failed"; \
			$(INTEGRATE_DOT_FAIL); \
			bf="$$bf $$base "; ko=$$((ko + 1)); failed=1; \
		fi; \
		fi; \
	done; \
	for exe in *.sams; do \
		[ -f "$$exe" ] || continue; \
		base=$${exe%.sams}; \
	[ "$$base" = "__silica_runtime" ] && continue; \
	[ "$$base" = "__silica_runtime" ] && continue; \
		if [ ! -x "$$base" ]; then \
			case "$$bf" in *" $$base "*) echo "$(MSG_PREFIX)$$base not run: assemble/link failed (reported above)";; *) \
			echo "❌❌ $(MSG_PREFIX)$$base missing executable (assemble/link failed earlier)"; \
			$(INTEGRATE_DOT_FAIL); \
			ko=$$((ko + 1)); failed=1;; esac; \
		elif [ -x "$$base" ]; then \
			$(call INTEGRATE_RUN_TRIAL,$(MSG_PREFIX)$$base,$$base$(SOUT_EXT),./$$base); \
			if [ "$$integrate_killed" = 1 ]; then \
				echo "❌❌ $(MSG_PREFIX)$$base $(INTEGRATE_KILLED_MSG)"; \
				$(INTEGRATE_DOT_FAIL); \
				ko=$$((ko + 1)); failed=1; continue; \
			fi; \
			if [ -f "$(call SCOUT_FOR,$$base)" ]; then \
				if ! diff -Bw -q "$$base$(SOUT_EXT)" "$(call SCOUT_FOR,$$base)" > /dev/null 2>&1; then \
					echo "❌❌ $(MSG_PREFIX)$$base .sout differs from .scout"; \
					$(INTEGRATE_DOT_FAIL); \
					diff -Bw "$$base$(SOUT_EXT)" "$(call SCOUT_FOR,$$base)" || true; \
					ko=$$((ko + 1)); failed=1; \
				else \
					echo "✅✅ $(MSG_PREFIX)$$base output matches .scout"; \
					$(INTEGRATE_DOT_OK); \
					ok=$$((ok + 1)); \
				fi; \
			else \
				echo "❌❌ $(MSG_PREFIX)$$base has no .scout file"; \
				$(INTEGRATE_DOT_FAIL); \
				ko=$$((ko + 1)); failed=1; \
			fi; \
		fi; \
	done; \
	[ "$$failed" -ne 0 ] && [ "$$ko" -eq 0 ] && ko=$$((ko + 1)); \
	for sub in $(SUB_TRIALS); do \
		[ -f "$(THIS_DIR)$$sub/Makefile" ] || continue; \
		if $(MAKE) -C "$(THIS_DIR)$$sub" integrate; then :; else failed=1; fi; \
		sf="$(THIS_DIR)$$sub/.integrate_counts"; \
		if [ -f "$$sf" ]; then \
			read sub_ok sub_ko < "$$sf" || true; \
			ok=$$((ok + $${sub_ok:-0})); \
			ko=$$((ko + $${sub_ko:-0})); \
		fi; \
	done; \
	printf '%d %d\n' "$$ok" "$$ko" > .integrate_counts; \
	exit $$failed

clean:
	@for s in *.sams; do \
		[ -f "$$s" ] || continue; \
		$(call TRIAL_RM_UNTRACKED,"$${s%.sams}"); \
	done
	rm -f *.cur_fail *.sams *.o *.iface silica.config silica.compile.order silica.needs_runtime silica.atoms silica.shapes silica.link .integrate_counts
	rm -rf .trial_stdlib
	@for sub in $(SUB_TRIALS); do [ -f "$(THIS_DIR)$$sub/Makefile" ] && $(MAKE) --no-print-directory -C "$(THIS_DIR)$$sub" clean; done; true
	@echo "✅ $(MSG_PREFIX)Clean complete"

help:
	@echo "Makefile - Silica assembly build (no Rust code)"
	@echo "=============================================="
	@echo "Uses: silica-compiler -> .sams -> .o -> executable"
	@echo ""
	@echo "Targets:"
	@echo "  all         - Build executables (default)"
	@echo "  assembly    - Run silica-compiler (generates .sams)"
	@echo "  objects     - Assemble .sams to .o"
	@echo "  executables - Full build: assembly + link"
	@echo "  integrate   - Compile, diff .sams vs .ascomp, run, diff .sout vs .scout"
	@echo "  clean       - Remove .sams, .o, executables"
	@echo "  help        - Show this help"
	@echo ""
	@echo "Config: silica.config — top-level *.silica in this folder (each SUB_TRIALS directory has its own)"
	@echo "Linker: $(LINKER)"

# Under -j, `clean` and `silica.config` must not run side by side (clean deletes the config).
silica.config: | clean
