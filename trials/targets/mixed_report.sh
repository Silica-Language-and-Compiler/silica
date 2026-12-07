#!/usr/bin/env bash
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

# The merged report of a mixed-pools run (SILICA_BOARD_POOLS=mixed; README.md in this directory, "Mixed pools").
# Called by trial_target.sh when the pools are done:
#
#   mixed_report.sh <umbrella dir> <target> <verify 1|0> <emulator slots>      prints the report; exit 1 when it has failures
#
# <umbrella dir> is trials/.target/<target>/: pool_hardware/, pool_emulator/ and pool_verify/ (each the work directory of one
# pool run: per-suite directories with .integrate_counts and .trial_results, the pool's .integrate_report), and the lists
# .hw_suites, .emu_suites, .hw_only_trials, .verify_suites written by trial_target.sh.
#
# What counts. success and fail are the sum of the three pools' counts, except that a program trial that FAILED in the emulator
# (output, hang, runner or image failure) is not counted as a failure when the board has rerun it: the board's result replaces
# it (a pass is a success; a failure is one failure, shown with the board's diff). A trial that failed in the emulator and
# passed on the board is an emulator difference: listed in its own section, with the emulator's output kept
# (<trial>.<target>.qemu.sout beside the board's <trial>.<target>.sout), and not a failure of the target.
# Compile and golden problems are the compiler's and the goldens' and never rerun. A pool that was lost (its emulator could not
# start) keeps its one failure line; the trials it did not run are rerun on the board as well.

set -u
umb=${1:?umbrella dir}; target=${2:?target}; verify=${3:-1}; slots=${4:-1}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/mixed_report.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT

counts() {  # <pool dir>: "ok ko" from its .integrate_counts, "- -" when it has none
    local ok ko
    if [ -f "$1/.integrate_counts" ] && read -r ok ko < "$1/.integrate_counts"; then echo "${ok:-0} ${ko:-0}"; else echo "- -"; fi
}
fmt_secs() {
    local s=$1
    if [ "$s" -ge 3600 ]; then printf '%dh %02dm %02ds' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
    elif [ "$s" -ge 60 ]; then printf '%dm %02ds' $((s / 60)) $((s % 60))
    else printf '%ds' "$s"; fi
}
results() {  # <pool dir>: every .trial_results line of its suites
    find "$1" -maxdepth 2 -name .trial_results 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do cat "$f"; done
}
failures_of() {  # <pool dir>: the failure blocks of the pool's report, as printed there (indented four spaces)
    [ -f "$1/.integrate_report" ] || return 0
    awk '/^failures:/ { on = 1; next } /^log: / { on = 0 } on' "$1/.integrate_report"
}

H="$umb/pool_hardware"; E="$umb/pool_emulator"; V="$umb/pool_verify"
read -r ok_h ko_h <<< "$(counts "$H")"; read -r ok_e ko_e <<< "$(counts "$E")"; read -r ok_v ko_v <<< "$(counts "$V")"

lost=0; lost_msgs=""
exp_pool() {  # <name> <dir> <list file>: a pool that should have run but left no counts
    local name=$1 dir=$2 list=$3
    if [ -s "$list" ] && [ ! -f "$dir/.integrate_counts" ]; then
        lost=$((lost + 1)); lost_msgs="$lost_msgs    ❌❌ the $name pool produced no result (see $umb/pool_$name.log)
"
    fi
}
exp_pool hardware "$H" "$umb/.hw_suites"
exp_pool emulator "$E" "$umb/.emu_suites"
[ "$verify" = 0 ] || exp_pool verify "$V" "$umb/.verify_suites"
num() { case "$1" in ''|-) echo 0 ;; *) echo "$1" ;; esac; }
ok_h=$(num "$ok_h"); ko_h=$(num "$ko_h"); ok_e=$(num "$ok_e"); ko_e=$(num "$ko_e"); ok_v=$(num "$ok_v"); ko_v=$(num "$ko_v")

# the emulator's failed program trials (never golden problems) and the board's results for them
results "$E" | awk -F'\t' '$1 == "FAIL" && $4 != "golden" { printf "%s/%s\t%s\t%s\n", $2, $3, $4, $5 }' > "$tmp/elig"
results "$V" | awk -F'\t' '{ printf "%s/%s\t%s\t%s\t%s\n", $2, $3, $1, $4, $5 }' > "$tmp/board"
: > "$tmp/diff"; : > "$tmp/real"; : > "$tmp/unverified"; : > "$tmp/subkeys"
n_sub=0
while IFS='	' read -r key kind msg; do
    [ -n "$key" ] || continue
    b=$(awk -F'\t' -v k="$key" '$1 == k { print $2 "\t" $4; exit }' "$tmp/board")
    st=${b%%	*}; bmsg=${b#*	}
    if [ -z "$b" ]; then printf '%s\t%s\t%s\n' "$key" "$kind" "$msg" >> "$tmp/unverified"; continue; fi
    case "$kind" in output|hang|runner|image) n_sub=$((n_sub + 1)); printf '%s\n' "$key" >> "$tmp/subkeys" ;; esac
    if [ "$st" = PASS ]; then printf '%s\t%s\t%s\n' "$key" "$kind" "$msg" >> "$tmp/diff"
    else printf '%s\t%s\t%s\t%s\n' "$key" "$kind" "$msg" "$bmsg" >> "$tmp/real"; fi
done < "$tmp/elig"
[ "$verify" = 0 ] && n_sub=0

success=$((ok_h + ok_e + ok_v))
fail=$((ko_h + ko_e - n_sub + ko_v + lost))
[ "$fail" -ge 0 ] || fail=0

start=$(cat "$umb/.mixed_start" 2>/dev/null || date +%s); el=$(( $(date +%s) - start ))
n_diff=$(grep -c . "$tmp/diff"); n_real=$(grep -c . "$tmp/real"); n_unv=$(grep -c . "$tmp/unverified"); n_elig=$(grep -c . "$tmp/elig")

printf '════ integrate report: %s ════\n' "$target"
printf 'success: ✅✅ %s\n' "$success"
printf 'fail: ❌❌ %s\n' "$fail"
printf 'elapsed: %s\n' "$(fmt_secs "$el")"
printf 'mode: mixed pools (SILICA_BOARD_POOLS=mixed): the hardware-only suites on the physical board(s), the rest in the emulator, then every emulator failure on the board\n'
printf 'pools:\n'
printf '  hardware   suites %-4s ✅✅ %-6s ❌❌ %s\n' "$(grep -c . "$umb/.hw_suites" 2>/dev/null || echo 0)" "$ok_h" "$ko_h"
printf '  emulator   suites %-4s ✅✅ %-6s ❌❌ %-6s (%s programs at a time; %s trial(s) failed in the emulator)\n' "$(grep -c . "$umb/.emu_suites" 2>/dev/null || echo 0)" "$ok_e" "$ko_e" "$slots" "$n_elig"
if [ "$verify" = 0 ]; then printf '  verify     off (SILICA_MIXED_VERIFY=0): emulator failures were NOT rerun on the board and are counted as failures\n'
else printf '  verify     rerun on the board: %s trial(s)  ✅✅ %s ❌❌ %s   (%s emulator failure(s) replaced by the board'"'"'s result)\n' "$n_elig" "$ok_v" "$ko_v" "$n_sub"; fi
printf '  counted: success = hardware + emulator + verify passes; fail = their failures, minus the emulator failures the board replaced\n'

if [ "$fail" -ne 0 ]; then
    printf 'failures:\n'
    [ -z "$lost_msgs" ] || printf '%s' "$lost_msgs"
    if [ -n "$(failures_of "$H")" ]; then printf '    ── hardware pool (on the board) ──\n'; failures_of "$H"; fi
    if [ -s "$tmp/subkeys" ]; then
        # the emulator's own failure blocks of trials the board replaced are not repeated
        awk 'NR == FNR { keys[$0] = 1; next }
             /^    ❌❌ / { skip = 0; for (k in keys) if (index($0, "] " k " ") || index($0, "] " k ":")) { skip = 1; break } }
             !skip' "$tmp/subkeys" <(failures_of "$E") > "$tmp/e_fail"
    else failures_of "$E" > "$tmp/e_fail"; fi
    if [ -s "$tmp/e_fail" ]; then printf '    ── emulator pool (not rerun: compile, golden or emulator-loss problems, or SILICA_MIXED_VERIFY=0) ──\n'; cat "$tmp/e_fail"; fi
    if [ "$n_real" -gt 0 ]; then
        printf '    ── failed in the emulator AND on the board: real failures (%s) ──\n' "$n_real"
        while IFS='	' read -r key kind msg bmsg; do printf '    ❌❌ %s: emulator: %s: %s\n' "$key" "$kind" "$msg"; done < "$tmp/real"
    fi
    if [ -n "$(failures_of "$V")" ]; then printf '    ── the board'"'"'s expected/actual for the rerun trials ──\n'; failures_of "$V"; fi
    if [ "$n_unv" -gt 0 ]; then
        printf '    ── failed in the emulator, no board result (the verification did not run them): counted ──\n'
        while IFS='	' read -r key kind msg; do printf '    ❌❌ %s: emulator: %s: %s\n' "$key" "$kind" "$msg"; done < "$tmp/unverified"
    fi
fi

if [ "$n_diff" -gt 0 ]; then
    printf 'emulator differences (failed in the emulator, PASSED on the board; not failures of %s, not in fail:): %s\n' "$target" "$n_diff"
    while IFS='	' read -r key kind msg; do
        suite=${key%%/*}; stem=${key#*/}
        printf '    %s: failed in QEMU (%s: %s), PASSED on board\n' "$key" "$kind" "$msg"
        printf '        emulator output kept: trials/%s/%s.%s.qemu.sout   board output: trials/%s/%s.%s.sout\n' "$suite" "$stem" "$target" "$suite" "$stem" "$target"
        printf '        suggestion: the emulator does not model what this trial needs; if that is so, add `%s<TAB>reason` to trials/targets/%s.hardware_only (it still runs, on the board)\n' "$key" "$target"
    done < "$tmp/diff"
fi
[ "$n_real" -eq 0 ] || printf 'failed in the emulator AND on the board: %s (counted above)\n' "$n_real"
[ ! -f "$umb/emulator_failures.list" ] || printf 'the emulator failures, for a board-only rerun after a fix: make integrate TRIAL_TARGET=%s BOARD_RERUN_TRIALS=%s\n' "$target" "$umb/emulator_failures.list"

# which pool ran which suite
printf 'suites by pool:\n'
pool_suite_lines() {  # <label> <pool dir> <list file>
    local label=$1 dir=$2 list=$3 s a b note
    [ -s "$list" ] || return 0
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        read -r a b <<< "$(counts "$dir/$s")"
        note=""
        if [ -f "$dir/$s/.only_trials" ] && [ -s "$dir/$s/.only_trials" ]; then note="  (only its $(grep -c . "$dir/$s/.only_trials") hardware-only trial(s))"; fi
        if [ -f "$dir/$s/.except_trials" ] && [ -s "$dir/$s/.except_trials" ]; then note="  (all but $(grep -c . "$dir/$s/.except_trials") hardware-only trial(s))"; fi
        if [ "$a" = - ] && grep -q "^$s	" "$dir/.skipped_suites" 2>/dev/null; then
            printf '  %-9s %-46s SKIPPED (%s)\n' "$label" "$s" "$(awk -F'\t' -v s="$s" '$1 == s { print $2; exit }' "$dir/.skipped_suites")"
        else
            printf '  %-9s %-46s ✅✅ %6s  ❌❌ %6s%s\n' "$label" "$s" "$a" "$b" "$note"
        fi
    done < "$list"
}
pool_suite_lines hardware "$H" "$umb/.hw_suites"
pool_suite_lines emulator "$E" "$umb/.emu_suites"
[ ! -s "$umb/.verify_suites" ] || pool_suite_lines board-rerun "$V" "$umb/.verify_suites"

for pool in "$H" "$V"; do
    if [ -s "$pool/.boards_report" ]; then
        printf 'boards (%s):\n' "$(basename "$pool" | sed 's/^pool_//')"
        sed 's/^/  /' "$pool/.boards_report"
    fi
done
printf 'logs: %s/pool_hardware.log, pool_emulator.log, pool_verify.log; work: %s/pool_*/\n' "$umb" "$umb"
printf 'log: %s/.integrate_report\n' "$umb"
[ "$fail" -eq 0 ]
