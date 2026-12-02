# Copyright 2026 Lee Scott Barney
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Root of one board trial run: trials/.target/<target>/Makefile (written by trial_target.sh)
# sets TRIAL_TARGET, BOARD_SUITES and BOARD_SKIPPED_SUITES and includes this file. Same shape as
# trials/Makefile: the shared integrate wrapper (../silica_compiler.mk) provides the progress line,
# the watchdog, the log and the report; this file fans out over the suites and sums them.
#
# Suites run concurrently (their compiles and image builds overlap); the board itself is used by
# one trial at a time (board_suite.sh takes .board.lock around every run), so while one suite is
# on the board the others compile.
#
# Several boards (trial_target.sh writes .boards and .board_order when a run uses more than one): the
# same make fan-out, but every suite first takes a board from board_pool.sh. A suite takes a board only
# when every earlier suite of .board_order has taken one, so the queue is handed out in order (longest
# first when a previous run's times exist), each board runs one whole suite at a time, a suite is never
# split across boards, and a board that stops answering takes no further suites while the others carry on.

_BOARD_TARGETS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
include $(_BOARD_TARGETS_DIR)../silica_compiler.mk

# error_enforcement_addition is the longest (compile-only) suite: start it first.
BOARD_ORDER := $(filter error_enforcement_addition,$(BOARD_SUITES)) $(filter-out error_enforcement_addition,$(BOARD_SUITES))
ifneq ($(wildcard $(INTEGRATE_DIR).board_order),)
BOARD_ORDER := $(shell cat "$(INTEGRATE_DIR).board_order")
endif
BOARD_DIR_TARGETS := $(BOARD_ORDER:%=board-dir-%)

.DEFAULT_GOAL := integrate
.PHONY: integrate-run board-dirs board-summary clean $(BOARD_DIR_TARGETS)

integrate-run:
	@rm -f "$(INTEGRATE_DIR).board.lock" "$(INTEGRATE_DIR).board_lost"
	@$(MAKE) --no-print-directory -f "$(INTEGRATE_MAKEFILE)" board-dirs || true
	@$(MAKE) --no-print-directory -f "$(INTEGRATE_MAKEFILE)" board-summary

board-dirs: $(BOARD_DIR_TARGETS)

# One board: the suite runs with the run's board (BOARD_PORT, .board.lock, .board_lost), as ever. Several
# boards (.boards exists): it takes one from board_pool.sh first and runs on it, with that board's own port,
# lock, lost marker and runtime cache in the environment of its sub-make.
$(BOARD_DIR_TARGETS): board-dir-%:
	@if [ ! -f "$(INTEGRATE_DIR).boards" ]; then \
		$(call INTEGRATE_CHILD,$*); \
	else \
		pool="$(_BOARD_TARGETS_DIR)board_pool.sh"; \
		if asg=$$(bash "$$pool" acquire "$(INTEGRATE_DIR)" "$*"); then \
			eval "$$asg"; export BOARD_PORT BOARD_ID BOARD_RT_CACHE BOARD_LOCK_FILE BOARD_LOST_FILE; \
			$(call INTEGRATE_CHILD,$*); \
			bash "$$pool" release "$(INTEGRATE_DIR)" "$*" "$$BOARD_ID"; \
		else \
			printf '❌❌ [$(TRIAL_TARGET)] %s: not run, %s\n' "$*" "$$asg"; \
			$(INTEGRATE_DOT_FAIL); \
		fi; \
	fi

# Per-suite lines (skipped suites with their reason, run suites with their counts and the number
# of trials the skip list or the driver left out), then the tree totals in .integrate_counts.
board-summary:
	@cd "$(INTEGRATE_DIR)" && ok=0; ko=0; failed=0; \
	printf '──── %s: per-directory results ────\n' "$(INTEGRATE_LABEL)"; \
	for dir in $(BOARD_ORDER); do \
		n1=0; n2=0; \
		if [ -f "$$dir/.integrate_counts" ]; then read n1 n2 < "$$dir/.integrate_counts" || true; fi; \
		n1=$${n1:-0}; n2=$${n2:-0}; \
		cst=$$(cat "$$dir/.integrate_status" 2>/dev/null || echo 1); \
		if [ "$$cst" -ne 0 ] && [ "$$n2" -eq 0 ]; then n2=1; fi; \
		el=$$(sed -n 's/^elapsed: //p' "$$dir/.integrate_report" 2>/dev/null | head -1); \
		sk=$$(cat "$$dir/.skipped_count" 2>/dev/null || echo 0); \
		extra=""; [ "$$sk" -gt 0 ] && extra="  (skipped $$sk)"; \
		bd=$$(awk -F'\t' -v s="$$dir" '$$1 == s { print $$2; exit }' .board_assign 2>/dev/null); \
		[ -n "$$bd" ] && extra="$$extra  [board $$bd]"; \
		printf '  %-48s ✅✅ %6s  ❌❌ %6s  %s%s\n' "$$dir" "$$n1" "$$n2" "$$el" "$$extra"; \
		ok=$$((ok + n1)); ko=$$((ko + n2)); \
		[ "$$n2" -ne 0 ] && failed=1; \
	done; \
	while IFS='	' read -r dir reason; do \
		[ -n "$$dir" ] || continue; \
		printf '  %-48s SKIPPED (%s)\n' "$$dir" "$$reason"; \
	done < .skipped_suites; \
	if [ -f .board_lost ]; then printf '  board lost during the run: %s\n' "$$(cat .board_lost)"; fi; \
	for lf in .board/*/lost; do [ -f "$$lf" ] || continue; bd=$${lf#.board/}; printf '  board %s lost during the run: %s\n' "$${bd%/lost}" "$$(cat "$$lf")"; done; \
	printf '%d %d\n' "$$ok" "$$ko" > .integrate_counts; \
	[ "$$ko" -eq 0 ] && [ "$$failed" -eq 0 ]

clean:
	@for dir in $(BOARD_SUITES); do rm -rf "$(INTEGRATE_DIR)$$dir/src" "$(INTEGRATE_DIR)$$dir/build"; done
