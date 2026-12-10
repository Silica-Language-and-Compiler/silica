# Multi-step rejection trial: E4051 (spec 3.4.1.2), a call to an inline_fn of another module whose .iface carries no usable
# body. Ordinary source cannot reach E4051 (see the comment in main_use_damaged.silica), so the trial runs in a work directory
# (build/, under this trial's directory, removed at the end of every run and by `clean`):
#   1. compile inline_fn_iface_lib.silica alone: its .sams and .iface appear in build/;
#   2. damage_iface.sh breaks the one inline_fn= record of build/inline_fn_iface_lib.iface (fails loudly if the file does
#      not have the expected shape);
#   3. compile inline_fn_iface_lib.silica + main_use_damaged.silica with build/silica.up_to_date listing the library, so the
#      compiler keeps the library's damaged .iface (main_unit@compile_one_sorted_unit: "a unit listed in silica.up_to_date
#      keeps the .sams/.iface an earlier build made and is not compiled again") and compiles the caller against it;
#   4. the output of step 3 is compared with main_use_damaged.golden_fail.
# The damaged .iface lives only in build/, which is deleted whether the trial passes or fails; nothing in the trial's own
# directory or in any other suite is touched. One trial, one result line, counted in .integrate_counts; a failed step is
# this trial's failure only.
# Run from this directory or via the parent (error_enforcement_addition) `make integrate`.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
include $(THIS_DIR)../../silica_compiler.mk
# Same binary as parent SILICA_COMPILER; parent passes COMPILER= when invoking.
COMPILER ?= $(SILICA_COMPILER)

TRIAL_DIR := $(notdir $(patsubst %/,%,$(THIS_DIR)))
MSG_PREFIX := $(TRIAL_DIR)/
NAME := inline_fn_iface_damaged_trial

.DEFAULT_GOAL := all
.PHONY: all integrate check clean help

all: integrate

integrate-run: check

check:
	@cd "$(THIS_DIR)" && rm -rf build main_use_damaged.cur_fail .integrate_counts && mkdir build && \
	ln -s "$(THIS_DIR)inline_fn_iface_lib.silica" build/inline_fn_iface_lib.silica && \
	ln -s "$(THIS_DIR)main_use_damaged.silica" build/main_use_damaged.silica; \
	fail=""; \
	echo inline_fn_iface_lib.silica > build/silica.config; \
	( cd build && { $(call RUN_SILICA_COMPILER_QUIET_WITH,"$(COMPILER)"); } ) > build/step1.log 2>&1 || true; \
	if [ ! -f build/inline_fn_iface_lib.iface ] || [ ! -f build/inline_fn_iface_lib.sams ]; then \
		fail="step 1 (compile the library) left no .iface/.sams; see its output below"; cat build/step1.log; \
	elif ! sh "$(THIS_DIR)damage_iface.sh" build/inline_fn_iface_lib.iface; then \
		fail="step 2 (damage_iface.sh) failed; see its message above"; \
	else \
		printf 'inline_fn_iface_lib.silica\nmain_use_damaged.silica\n' > build/silica.config; \
		printf 'inline_fn_iface_lib.silica\n' > build/silica.up_to_date; \
		( cd build && { $(call RUN_SILICA_COMPILER_QUIET_WITH,"$(COMPILER)"); } ) > main_use_damaged.cur_fail 2>&1 || true; \
	fi; \
	rm -rf build; \
	if [ -z "$$fail" ] && diff -q main_use_damaged.cur_fail main_use_damaged.golden_fail > /dev/null 2>&1; then \
		echo "✅✅ $(MSG_PREFIX)$(NAME)"; \
		$(INTEGRATE_DOT_OK); \
		printf '%d %d\n' 1 0 > .integrate_counts; \
	else \
		if [ -n "$$fail" ]; then echo "❌❌ $(MSG_PREFIX)$(NAME): $$fail"; \
		else echo "❌❌ $(MSG_PREFIX)$(NAME): .cur_fail differs from .golden_fail"; diff main_use_damaged.cur_fail main_use_damaged.golden_fail || true; fi; \
		$(INTEGRATE_DOT_FAIL); \
		printf '%d %d\n' 0 1 > .integrate_counts; \
		exit 1; \
	fi

clean:
	@rm -rf "$(THIS_DIR)build" "$(THIS_DIR)main_use_damaged.cur_fail" "$(THIS_DIR).integrate_counts"

help:
	@echo "$(NAME): E4051 through a damaged .iface (see the header of this Makefile)"
	@echo "Targets: all/integrate (run the trial), check, clean, help"
