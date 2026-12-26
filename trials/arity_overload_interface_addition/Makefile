# Qualified calls resolved from a module's .iface (same function name, different parameter counts).
#
# The compiler parses every unit of silica.config in one process when there are 32 units or fewer. With
# more than 32 it compiles one unit per process (exit 75 between them), and the process that compiles a
# unit parses only that unit and the used modules that have no usable .iface. This suite therefore pads
# silica.config past 32 units with generated one-function units (arity_pad_NN.silica): the library is
# compiled first, and the caller is then compiled by a process that reads the library's .iface instead
# of parsing it. The compiler output is checked to show that this happened.

THIS_DIR        := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
include $(THIS_DIR)../silica_compiler.mk

TRIAL_DIR := $(notdir $(patsubst %/,%,$(THIS_DIR)))
MSG_PREFIX := $(TRIAL_DIR)/

# Rust toolchain linker (rust-lld) - optional override
RUST_SYSROOT := $(shell rustc --print sysroot 2>/dev/null)
RUST_TARGET := $(shell rustc -vV 2>/dev/null | sed -n "s/^host: *//p")
RUST_LLD := $(RUST_SYSROOT)/lib/rustlib/$(RUST_TARGET)/bin/rust-lld

LINKER := $(shell test -x "$(RUST_LLD)" && echo "$(RUST_LLD)" || echo "clang")
ASSEMBLER := clang

MACOS_SDK := $(shell xcrun --sdk macosx --show-sdk-path 2>/dev/null)
MACOS_MIN_VERSION ?= 26.0
ASFLAGS_macos := -mmacosx-version-min=$(MACOS_MIN_VERSION)
LDFLAGS_rust-lld := -arch arm64 -platform_version macos $(MACOS_MIN_VERSION) $(MACOS_MIN_VERSION) -syslibroot $(MACOS_SDK) -lSystem -e main
LDFLAGS_clang := -Wl,-e,main -Wl,-macos_version_min,$(MACOS_MIN_VERSION)

LIB := arity_overload_interface_lib
CALLER := product_call_arity_overload_interface
# 30 padding units + library + caller + trial support + Supervisor = 34 units.
PADS := 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30
COMPILE_LOG := silica.compile.attempt.log

.DEFAULT_GOAL := all
.PHONY: all clean assembly integrate help silica.config

silica.config:
	@cd "$(THIS_DIR)" && { \
		for n in $(PADS); do printf 'export pad/0;\n\nfn pad() -> int64 {\n    1\n}\n' > "arity_pad_$$n.silica"; done; \
		find "$$PWD" -type f -name '*.silica' | sed "s|^$$PWD/||" | LC_ALL=C sort; \
		echo "../../compiler/stdlib/Supervisor.silica"; \
	} > silica.config && $(TRIAL_SUPPORT_CONFIG) && $(TRIAL_PRIVATE_SUPERVISOR)

all: assembly

# Compile only.
assembly: clean silica.config
	@echo "Compiling with silica-compiler..."
	@cd "$(THIS_DIR)" && { $(RUN_SILICA_COMPILER); }
	@echo "✅ $(MSG_PREFIX)Assembly generated"

# The interface-path check reads the compiler output: each process after the first announces the files
# it parses, and the one that parses the caller must not parse the library.
integrate-run:
	@$(MAKE) -f "$(THIS_DIR)Makefile" clean
	@$(MAKE) -f "$(THIS_DIR)Makefile" silica.config
	@cd "$(THIS_DIR)" || exit 1; \
	rm -f .integrate_counts; ok=0; ko=0; failed=0; base="$(CALLER)"; \
	echo "Compiling with silica-compiler..."; \
	if ! ( $(RUN_SILICA_COMPILER) ) > $(COMPILE_LOG) 2>&1; then \
		cat $(COMPILE_LOG); \
		echo "❌❌ $(MSG_PREFIX)compilation failed"; \
		$(INTEGRATE_DOT_FAIL); \
		printf '%d %d\n' 0 1 > .integrate_counts; \
		exit 1; \
	fi; \
	cat $(COMPILE_LOG); \
	rm -f arity_pad_*.sams arity_pad_*.iface; \
	if awk -v lib="$(LIB).silica..." -v caller="$(CALLER).silica..." ' \
		function close_process() { if (n > 0 && saw_caller && !saw_lib) found = 1; saw_caller = 0; saw_lib = 0 } \
		/reclaiming memory; continuing next unit/ { close_process(); n++; next } \
		index($$0, lib) { saw_lib = 1 } \
		index($$0, caller) { saw_caller = 1 } \
		END { close_process(); exit found ? 0 : 1 }' $(COMPILE_LOG); then \
		echo "✅✅ $(MSG_PREFIX)$$base compiled from the library interface"; \
		$(INTEGRATE_DOT_OK); \
		ok=$$((ok + 1)); \
	else \
		echo "❌❌ $(MSG_PREFIX)$$base was not compiled from the library interface (library parsed with the caller)"; \
		$(INTEGRATE_DOT_FAIL); \
		ko=$$((ko + 1)); failed=1; \
	fi; \
	for unit in $(LIB) $(CALLER); do \
		if [ -n "$(TRIAL_SKIP_GOLDEN)" ]; then \
			: golden assembly check skipped; \
		elif [ ! -f "$$unit$(ASCOMP_EXT)" ]; then \
			echo "❌❌ $(MSG_PREFIX)$$unit has no .ascomp file"; \
			$(INTEGRATE_DOT_FAIL); \
			ko=$$((ko + 1)); failed=1; \
		elif ! diff -Bw -q "$$unit.sams" "$$unit$(ASCOMP_EXT)" > /dev/null 2>&1; then \
			echo "❌❌ $(MSG_PREFIX)$$unit .sams differs from .ascomp"; \
			$(INTEGRATE_DOT_FAIL); \
			diff -Bw "$$unit.sams" "$$unit$(ASCOMP_EXT)" || true; \
			ko=$$((ko + 1)); failed=1; \
		else \
			echo "✅✅ $(MSG_PREFIX)$$unit assembly matches .ascomp"; \
			$(INTEGRATE_DOT_OK); \
			ok=$$((ok + 1)); \
		fi; \
	done; \
	objs=""; asm_ok=1; \
	for unit in $(CALLER) $(LIB) __silica_runtime; do \
		[ "$$unit" = "__silica_runtime" ] && [ ! -f "$$unit.sams" ] && continue; \
		echo "Assembling $$unit.sams..."; \
		if $(ASSEMBLER) $(ASFLAGS_macos) -c -x assembler "$$unit.sams" -o "$$unit.o"; then \
			objs="$$objs $$unit.o"; \
		else \
			asm_ok=0; \
		fi; \
	done; \
	$(TRIAL_SUPPORT_ASSEMBLE); \
	objs="$$objs $(call TRIAL_SUPPORT_OBJ,$$base.silica)"; \
	if [ "$$asm_ok" = 1 ]; then \
		echo "Linking $$base..."; \
		if test -x "$(RUST_LLD)"; then \
			$(RUST_LLD) -flavor darwin -o "$$base" $$objs $(LDFLAGS_rust-lld) || asm_ok=0; \
		else \
			$(ASSEMBLER) $$objs -o "$$base" $(LDFLAGS_clang) || asm_ok=0; \
		fi; \
	fi; \
	if [ "$$asm_ok" != 1 ]; then \
		echo "❌❌ $(MSG_PREFIX)$$base assemble/link failed"; \
		$(INTEGRATE_DOT_FAIL); \
		ko=$$((ko + 1)); failed=1; \
	else \
		$(call INTEGRATE_RUN_TRIAL,$(MSG_PREFIX)$$base,$$base$(SOUT_EXT),./$$base); \
		if [ "$$integrate_killed" = 1 ]; then \
			echo "❌❌ $(MSG_PREFIX)$$base $(INTEGRATE_KILLED_MSG)"; \
			$(INTEGRATE_DOT_FAIL); \
			ko=$$((ko + 1)); failed=1; \
		elif ! diff -Bw -q "$$base$(SOUT_EXT)" "$(call SCOUT_FOR,$$base)" > /dev/null 2>&1; then \
			echo "❌❌ $(MSG_PREFIX)$$base .sout differs from .scout"; \
			$(INTEGRATE_DOT_FAIL); \
			diff -Bw "$$base$(SOUT_EXT)" "$(call SCOUT_FOR,$$base)" || true; \
			ko=$$((ko + 1)); failed=1; \
		else \
			echo "✅✅ $(MSG_PREFIX)$$base output matches .scout"; \
			$(INTEGRATE_DOT_OK); \
			ok=$$((ok + 1)); \
		fi; \
	fi; \
	rm -f arity_pad_*.silica; \
	printf '%d %d\n' "$$ok" "$$ko" > .integrate_counts; \
	exit $$failed

clean:
	@cd "$(THIS_DIR)" && \
	$(call TRIAL_RM_UNTRACKED,"$(CALLER)"); \
	rm -f arity_pad_* *.sams *.o *.iface *$(SOUT_EXT) silica.config silica.link silica.compile.order silica.needs_runtime silica.atoms silica.shapes .integrate_counts; \
	rm -rf .trial_stdlib; \
	echo "✅ $(MSG_PREFIX)Clean complete"

help:
	@echo "arity_overload_interface_addition: qualified arity-overloaded calls resolved from a .iface."
	@echo "Targets: all (default, compile only), integrate (interface-path, assembly and output checks), clean"

# Under -j, `clean` and `silica.config` must not run side by side (clean deletes the config).
silica.config: | clean
