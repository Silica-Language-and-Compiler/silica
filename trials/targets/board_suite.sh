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

# One suite of a board trial run (called by board_suite.mk; see README.md in this directory).
#
#   board_suite.sh <target> <suite> <work-dir>
#   board_suite.sh --fail-one <target> <suite> <work-dir> <stem>     (internal: one compile-failure trial)
#
# Reads trials/<suite>/ and writes only the board's own outputs there (<stem>.<target>.sout and
# <stem>.<target>.cur_fail, never tracked); everything else goes to <work-dir>
# (trials/.target/<target>/<suite>/).
#
# The suite's layout is read, not configured, and matches what the host Makefiles do:
#   - program trials: the top-level <stem>.silica files; <stem>.scout is the golden. All the suite's
#     sources (subdirectories such as lib/ and traits/ included) are compiled in one run, as on the
#     host; each program's image links its .sams with the modules it reaches through `use` and the runtime.
#   - compile-failure trials: a top-level <stem>.silica with <stem>.golden_fail, compiled alone
#     (a one-line silica.config), the compiler output compared with the golden, as on the host.
#   - a top-level <stem>.no_golden_fail marks a file that is not a trial (as on the host).
#   - app directories: in a suite with a common_app.mk (ffi_addition), each app_*/ sub-suite is run in app
#     mode: compiled alone with the trial-support modules and the board's C fixtures
#     (fixtures_board.mk), one image per program with the compiler's silica.link archives, goldens and
#     .wait_for_exit read from the app directory (<stem>.scout.sorted selects the unordered compare).
#   - guest_c_sources: a suite whose programs call ESP-IDF's libraries through a Fifi wrapper (the
#     NimBLE wrapper of transport_ble_board_addition) lists the wrapper's C sources there, one path
#     per line relative to the repository root. Each is compiled into every program's image as ESP-IDF
#     code, which only the guest's build_image.sh does: on a target whose board tools are not the
#     guest's the suite's programs are skipped. For the compile, the directory of each source is
#     linked under dangerous_exposure_source/ (its .meta files resolve there) and every .meta's
#     link_library gets an archive holding only its symbols, which the compiler's existence check
#     wants; the image links the real code.
#   - other subdirectories with their own Makefile are sub-suites; they are skipped and reported;
#     hidden directories (.pid_registry_impl) hold no trials, as for the host's `*.silica` globs.
# Assembly: after each compile, every program's .sams (and each top-level module's of the suite) is compared with
# <stem>.<platform>.ascomp next to the trial, with diff -Bw as the host Makefiles do; a missing golden is a failure
# ("has no .<platform>.ascomp file"), as on the host. Goldens are written by gen_board_ascomp.sh.
# A golden named <stem>.<target>.scout / <stem>.<target>.golden_fail, when present, is used instead
# of the shared one. Such overrides are for real target differences and are written by hand after
# review, never generated.
#
# Environment (exported by trial_target.sh and the integrate wrapper): BOARD_SILICA_COMPILER,
# BOARD_PYTHON, BOARD_TOOLS, BOARD_PORT, BOARD_RT_CACHE, TRIALS_ROOT, SILICA_INTEGRATE_ROOT;
# optional BOARD_LOCK_FILE and BOARD_LOST_FILE (this board's run lock and lost marker; default .board.lock and .board_lost under SILICA_INTEGRATE_ROOT);
# optional BOARD_IMAGE_EXT (image extension, default bin), BOARD_ONLY_STEM (run one trial only), BOARD_TRIAL_TIMEOUT (seconds a program may run on the board, default 300),
# BOARD_ASCOMP_PLATFORM (the platform name of the assembly goldens, from the conf's TARGET_ASCOMP_PLATFORM;
# unset = no assembly check), BOARD_FAIL_JOBS (parallel compile-failure trials, default 4), SILICA_COMPILE_TIMEOUT.
#
# Mixed board pools (trial_target.sh, SILICA_BOARD_POOLS=mixed; README.md "Mixed pools"):
#   BOARD_SOUT_SUFFIX=qemu   the program output is copied to <stem>.<target>.qemu.sout instead of <stem>.<target>.sout, so
#                            an emulator's output and a physical board's output of one trial are different files.
#   <work-dir>/.only_trials  stems (one per line): the whole suite is still compiled, but only these programs run
#                            (a suite split between pools, and the rerun of emulator failures on the board).
#   <work-dir>/.except_trials  stems that this run leaves out (they run in the other pool).
#   <work-dir>/.trial_results  written here: status, suite, stem, kind, message (TAB separated) per program trial; the
#                            mixed report reads it (kind: ok | output | hang | runner | image | notrun | golden).

set -u

MARK_ROOT="${SILICA_INTEGRATE_ROOT:-.}"
# Per-board files. A single-board run keeps them at the root of the run (.board.lock, .board_lost); a run
# over several boards (board_pool.sh) gives each board its own, through BOARD_LOCK_FILE / BOARD_LOST_FILE.
BOARD_LOCK="${BOARD_LOCK_FILE:-$MARK_ROOT/.board.lock}"
BOARD_LOST="${BOARD_LOST_FILE:-$MARK_ROOT/.board_lost}"
# The target the compiler emits for (the conf's TARGET_COMPILER, else the trial target itself): the board
# C fixtures (fixtures_board_<emit target>.mk, fixtures/build/<emit target>/) are built for it.
emit_target="${BOARD_EMIT_TARGET:-$1}"
TRIAL_TIMEOUT="${BOARD_TRIAL_TIMEOUT:-300}"
COMPILE_TIMEOUT="${SILICA_COMPILE_TIMEOUT:-300}"
# Extension of the image build_image.sh writes and run_on_board.py loads (conf TARGET_IMAGE_EXT: bin for
# the ESP32-S3, elf for the STM32).
IMG_EXT="${BOARD_IMAGE_EXT:-bin}"
# BOARD_ONLY_STEM=<stem> (tools/run_one_trial.sh): stage and run only that program or compile-failure trial.
ONLY="${BOARD_ONLY_STEM:-}"
# Mixed pools: the suffix of the program output file ("" = <stem>.<target>.sout as ever).
SOUT_SFX="${BOARD_SOUT_SUFFIX:+.$BOARD_SOUT_SUFFIX}"

mark_ok()   { { printf P >> "$MARK_ROOT/.integrate_pass_marks"; } 2>/dev/null || true; }
mark_fail() { { printf F >> "$MARK_ROOT/.integrate_fail_marks"; } 2>/dev/null || true; }

# target_golden <dir> <stem> <scout|golden_fail>: the golden written for this target, <stem>.<target>.<ext>,
# else the one written for the target whose goldens this one shares (BOARD_GOLDEN_TARGET, from the conf's
# TARGET_GOLDENS: ESP32-S3_idf runs the code the ESP32-S3_raw compiler emits and prints what ESP32-S3_raw
# prints), else nothing: the caller then uses the common <stem>.<ext>.
target_golden() {
    if [ -f "$1/$2.$target.$3" ]; then printf '%s\n' "$1/$2.$target.$3"
    elif [ -n "${BOARD_GOLDEN_TARGET:-}" ] && [ -f "$1/$2.$BOARD_GOLDEN_TARGET.$3" ]; then printf '%s\n' "$1/$2.$BOARD_GOLDEN_TARGET.$3"
    fi
}

# Program output against its golden, the host Makefiles' way: a trial marked <stem>.scout.multiset is
# compared with the suite's compare_scout_multiset.sh (actor failure reports as a set, pointers folded:
# the order of concurrent actors' output is not fixed); otherwise through the suite's
# compare_scout_normalized.sh when it has one (it folds the addresses in the process-fatal report lines
# of spec §15.4.5.5, which differ between the board and the host); otherwise diff -Bw.
# $3 is the trial stem.
scout_matches() {
    if [ -n "${3:-}" ] && [ -f "$gdir/$3.scout.sorted" ] && [ -f "$src/compare_scout_sorted.sh" ]; then
        bash "$src/compare_scout_sorted.sh" "$1" "$2" > /dev/null 2>&1
    elif [ -n "${3:-}" ] && [ -f "$gdir/$3.scout.multiset" ] && [ -f "$src/compare_scout_multiset.sh" ]; then
        bash "$src/compare_scout_multiset.sh" "$1" "$2" > /dev/null 2>&1
    elif [ -f "$src/compare_scout_normalized.sh" ]; then
        bash "$src/compare_scout_normalized.sh" "$1" "$2" > /dev/null 2>&1
    else
        diff -Bw -q "$1" "$2" > /dev/null 2>&1
    fi
}
scout_diff() {
    if [ -n "${3:-}" ] && [ -f "$gdir/$3.scout.sorted" ] && [ -f "$src/compare_scout_sorted.sh" ]; then
        bash "$src/compare_scout_sorted.sh" "$1" "$2"
    elif [ -n "${3:-}" ] && [ -f "$gdir/$3.scout.multiset" ] && [ -f "$src/compare_scout_multiset.sh" ]; then
        bash "$src/compare_scout_multiset.sh" "$1" "$2"
    elif [ -f "$src/compare_scout_normalized.sh" ]; then
        bash "$src/compare_scout_normalized.sh" "$1" "$2"
    else
        diff -Bw "$1" "$2"
    fi
}

# The compiler's reclaim loop (exit 75/76 = continue with the next unit), with the per-unit alarm.
run_compiler() {
    local ec
    rm -f silica.compile.inprogress silica.compile.crashed
    while true; do
        perl -e 'alarm shift @ARGV; exec @ARGV' "$COMPILE_TIMEOUT" "$BOARD_SILICA_COMPILER"
        ec=$?
        [ $ec -eq 0 ] && return 0
        { [ $ec -eq 75 ] || [ $ec -eq 76 ]; } && continue
        [ $ec -eq 142 ] && echo "❌❌ compiler TIMED OUT after ${COMPILE_TIMEOUT}s (compile hang)"
        return $ec
    done
}

# --- one compile-failure trial (run in parallel through xargs) ---------------------------------
if [ "${1:-}" = "--fail-one" ]; then
    target=$2 suite=$3 work=$4 stem=$5
    src="$TRIALS_ROOT/$suite"
    prefix="[$target] $suite/"
    tmp=$(mktemp -d)
    ln -s "$src/$stem.silica" "$tmp/$stem.silica"
    echo "$stem.silica" > "$tmp/silica.config"
    # Suite-local helper modules: a `use <Module>;` the suite itself provides in $src/lib/ or $src/traits/ (the host
    # Makefile, e.g. compile_defects_ambiguous_float_width_addition, links it right after the trial); trial_* modules
    # and the per-trial app directories are not helpers
    for m in $(LC_ALL=C sed -nE 's/^use ([A-Za-z0-9_]+);.*/\1/p' "$src/$stem.silica"); do
        case "$m" in trial_*) continue ;; esac
        for d in lib traits; do
            if [ -f "$src/$d/$m.silica" ] && ! grep -qx "$m.silica" "$tmp/silica.config"; then
                ln -sfn "$src/$d/$m.silica" "$tmp/$m.silica"
                echo "$m.silica" >> "$tmp/silica.config"
                break
            fi
        done
    done
    # Item M: the trial-support module the trial uses, then Supervisor (TRIAL_SUPPORT_IN_TMP's order)
    for m in $(sed -nE 's/^use (trial_[a-z0-9_]+);.*/\1/p' "$src/$stem.silica"); do
        ln -sfn "$TRIALS_ROOT/lib_trial_support/$m.silica" "$tmp/$m.silica"
        ln -sfn "$TRIALS_ROOT/../compiler/stdlib/Supervisor.silica" "$tmp/Supervisor.silica"
        printf '%s\n' "$m.silica" Supervisor.silica >> "$tmp/silica.config"
    done
    # error_enforcement_addition/Makefile stages WireFormat/Carrier for `use` lines
    for tr in WireFormat Carrier Link; do
        if grep -q "use $tr;" "$src/$stem.silica"; then
            ln -sfn "$TRIALS_ROOT/../compiler/stdlib/$tr.silica" "$tmp/$tr.silica"
            echo "$tr.silica" >> "$tmp/silica.config"
        fi
    done
    # and wire_etf for an :etf trial, wireframe for `use wireframe;` (the same rules as the host Makefile)
    if grep -q ':etf' "$src/$stem.silica"; then
        ln -sfn "$TRIALS_ROOT/../compiler/stdlib/wire_etf.silica" "$tmp/wire_etf.silica"
        echo "wire_etf.silica" >> "$tmp/silica.config"
    fi
    if grep -q "use wireframe;" "$src/$stem.silica"; then
        ln -sfn "$TRIALS_ROOT/../compiler/stdlib/wireframe.silica" "$tmp/wireframe.silica"
        echo "wireframe.silica" >> "$tmp/silica.config"
    fi
    # Sidecar .meta files named by wrapper_meta "<rel path>"; the host (error_enforcement_addition/Makefile)
    # links them into its scratch dir at the same relative path from <suite>/ffi_addition/error_app_sidecar_metadata/
    for rel in $(sed -nE 's/^wrapper_meta "([^"]+)";.*/\1/p' "$src/$stem.silica"); do
        meta="$src/ffi_addition/error_app_sidecar_metadata/$rel"
        if [ -f "$meta" ]; then
            mkdir -p "$tmp/$(dirname "$rel")"
            ln -sfn "$meta" "$tmp/$rel"
        fi
    done
    # error_enforcement_addition: these stems expect the NORMAL compiler's E2007 (same list as that suite's
    # Makefile, NORMAL_COMPILER_TRIALS). BOARD_NORMAL_COMPILER overrides; default compiler/build/<emit>/silica-compiler,
    # else binaries/silica-compiler-<emit>. Missing = the trial fails with a message.
    if [ "$suite" = error_enforcement_addition ]; then
        case "$stem" in
        runtime_internal_name_failure_agent_type_rejected|runtime_internal_name_failure_reason_atom_rejected|runtime_internal_name_failure_reason_tag_rejected|runtime_internal_name_failure_release_rejected|runtime_internal_name_supervision_wait_and_drain_one_rejected)
            normal="${BOARD_NORMAL_COMPILER:-}"
            if [ -z "$normal" ]; then
                normal="$TRIALS_ROOT/../compiler/build/${BOARD_EMIT_TARGET:-$target}/silica-compiler"
                [ -x "$normal" ] || normal="$TRIALS_ROOT/../binaries/silica-compiler-${BOARD_EMIT_TARGET:-$target}"
            fi
            if [ ! -x "$normal" ]; then
                rm -rf "$tmp"
                mark_fail
                printf '❌❌ %s%s: needs the normal compiler, missing %s (set BOARD_NORMAL_COMPILER)\n' "$prefix" "$stem" "$normal"
                printf 'FAIL\t%s\n' "$stem" >> "$work/.fail_results"
                exit 0
            fi
            BOARD_SILICA_COMPILER="$normal"; export BOARD_SILICA_COMPILER ;;
        esac
    fi
    ( cd "$tmp" && run_compiler ) > "$work/build/$stem.cur_fail" 2>&1
    rm -rf "$tmp"
    cp "$work/build/$stem.cur_fail" "$src/$stem.$target.cur_fail"
    golden="$src/$stem.golden_fail"
    tg=$(target_golden "$src" "$stem" golden_fail); [ -n "$tg" ] && golden="$tg"
    if diff -q "$work/build/$stem.cur_fail" "$golden" > /dev/null 2>&1; then
        mark_ok
        printf '✅✅ %s%s\n' "$prefix" "$stem"
        printf 'PASS\t%s\n' "$stem" >> "$work/.fail_results"
        rm -f "$work/build/$stem.cur_fail"
    else
        mark_fail
        { printf '❌❌ %s%s: .cur_fail differs from %s\n' "$prefix" "$stem" "$(basename "$golden")"
          diff "$work/build/$stem.cur_fail" "$golden" || true; } > "$work/build/$stem.msg"
        cat "$work/build/$stem.msg"
        printf 'FAIL\t%s\n' "$stem" >> "$work/.fail_results"
    fi
    exit 0
fi

target=$1 suite=$2 work=${3%/}
src="$TRIALS_ROOT/$suite"
prefix="[$target] $suite/"
ok=0 ko=0 skipped=0

cd "$work" || exit 1
rm -rf src build apps runtmp .integrate_counts .fail_results .skipped_count .trial_results
mkdir -p src build
: > .trial_results
# Pool filters (see the header): which programs of the suite this run runs. Everything is compiled either way,
# so the numbering of atoms and the assembly are those of the whole suite.
ONLY_LIST=$(cat .only_trials 2>/dev/null | sed '/^[[:space:]]*$/d')
EXCEPT_LIST=$(cat .except_trials 2>/dev/null | sed '/^[[:space:]]*$/d')
FILTERED=0; [ -z "$ONLY_LIST$EXCEPT_LIST" ] || FILTERED=1
# want_stem <stem>: 0 when this run runs the program.
want_stem() {
    [ "$FILTERED" = 1 ] || return 0
    if [ -n "$ONLY_LIST" ]; then printf '%s\n' "$ONLY_LIST" | grep -qxF -- "$1"; return $?; fi
    ! printf '%s\n' "$EXCEPT_LIST" | grep -qxF -- "$1"
}
# record_result <PASS|FAIL> <stem> <kind> <message>: one line of .trial_results (read by the mixed report).
record_result() {
    local msg=${4:-}
    msg=$(printf '%s' "$msg" | tr '\t\n' '  ' | cut -c1-400)
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$suite" "$2" "$3" "$msg" >> "$work/.trial_results"
}
# record_unrun <stem>...: programs of a loop that ended early (board or emulator lost) were never run.
record_unrun() {
    local st
    for st in "$@"; do
        grep -q "^[A-Z]*	$suite	$st	" "$work/.trial_results" 2>/dev/null \
            || record_result FAIL "$st" notrun "not run: the board or emulator became unavailable"
    done
}
ASCOMP_PLATFORM="${BOARD_ASCOMP_PLATFORM:-}"
# Generator mode (gen_board_ascomp.sh): BOARD_ASCOMP_GEN=dry|write compiles only and, instead of checking
# the assembly or running the board, lists (dry) or writes (write) the goldens of the trials whose last
# board result matches their expected output. BOARD_GEN_TRIAL limits it to one stem.
GEN="${BOARD_ASCOMP_GEN:-}"
GEN_TRIAL="${BOARD_GEN_TRIAL:-}"
gen_elig=0
own_modules=()                # the suite's own top-level support modules (assembly-checked like programs)
cdir=src gdir=$src            # compile directory and golden directory (app mode changes them per app)

finish() {
    printf '%d\n' "$skipped" > "$work/.skipped_count"
    printf '%d %d\n' "$ok" "$ko" > "$work/.integrate_counts"
    [ "$ko" -eq 0 ]
    exit $?
}

# --- the suite's layout --------------------------------------------------------------------------
# Sub-suites: subdirectories holding their own Makefile.
subsuites=()
while IFS= read -r d; do [ -n "$d" ] && subsuites+=("$d"); done < <(
    cd "$src" && find . -mindepth 2 \( -name Makefile -o -name makefile \) | sed 's|^\./||; s|/[^/]*$||' | LC_ALL=C sort -u)
# App directories: a suite with a common_app.mk (ffi_addition) runs its app_*/ sub-suites in app mode
# (see "app directories" below); every other sub-suite is skipped here.
appdirs=()
for d in "${subsuites[@]:-}"; do
    [ -n "$d" ] || continue
    case "$d" in
        app_*) if [ -f "$src/common_app.mk" ]; then appdirs+=("$d"); continue; fi ;;
    esac
    printf 'SKIP: %s%s/ (sub-suite with its own Makefile; not run by the board driver yet)\n' "$prefix" "$d"
    skipped=$((skipped + 1))
done
in_subsuite() {
    local f=$1 d
    for d in "${subsuites[@]:-}"; do
        [ -n "$d" ] || continue
        case "$f" in "$d"/*) return 0 ;; esac
    done
    return 1
}

# Skip list entries for this suite (stem<TAB>reason), from trial_target.sh.
skip_reason() {
    awk -F'\t' -v s="$1" '$1 == s { print $2; exit }' "$work/.skip_trials" 2>/dev/null
}

programs=() modules=() failtrials=() staged=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    in_subsuite "$f" && continue
    case "$f" in
        */*)            # a module in a subdirectory (lib/, traits/, ...): compiled with the programs
            mkdir -p "src/$(dirname "$f")"
            ln -s "$src/$f" "src/$f"
            staged=$((staged + 1))
            continue ;;
    esac
    stem=${f%.silica}
    reason=$(skip_reason "$stem")
    if [ -n "$reason" ]; then
        printf 'SKIP: %s%s (%s)\n' "$prefix" "$stem" "$reason"
        skipped=$((skipped + 1))
        # Skipped by this target alone (.skip_run_only, from trial_target.sh): compiled with the rest, not run.
        if grep -qxF "$stem" "$work/.skip_run_only" 2>/dev/null && [ ! -f "$src/$stem.golden_fail" ] \
           && [ -z "$(target_golden "$src" "$stem" golden_fail)" ]; then
            ln -s "$src/$f" "src/$f"
            staged=$((staged + 1))
        fi
        continue
    fi
    if [ -f "$src/$stem.golden_fail" ] || [ -n "$(target_golden "$src" "$stem" golden_fail)" ]; then
        [ -z "$ONLY" ] || [ "$ONLY" = "$stem" ] || continue
        failtrials+=("$stem")
        continue
    fi
    if [ -f "$src/$stem.no_golden_fail" ] && [ ! -f "$src/$stem.scout" ]; then
        continue            # not a trial (as on the host)
    fi
    # A top-level source with no expected output is a support module, not a program: it has no main,
    # and the programs in the suite link against it. Stage it so they can, but never build an image
    # from it, which is what produced "undefined reference to `main'" for every such module, and
    # "undefined reference to <Module>_<fn>" for the programs that needed one.
    if [ ! -f "$src/$stem.scout" ] && [ -z "$(target_golden "$src" "$stem" scout)" ]; then
        modules+=("$stem")
        own_modules+=("$stem")
        ln -s "$src/$f" "src/$f"
        staged=$((staged + 1))
        continue
    fi
    [ -z "$ONLY" ] || [ "$ONLY" = "$stem" ] || continue
    programs+=("$stem")
    ln -s "$src/$f" "src/$f"
    staged=$((staged + 1))
done < <(cd "$src" && {
        find . -type f -name '*.silica' -not -path './.*'
        # Symlinked units the suite's Makefile names as a relative path of its own (`echo lib/wbt_map.silica`,
        # compile_defects_trait_typed_record_call_x8_addition): the host's silica.config lists them by that
        # path, so the board stages them too. Paths that start with . or / (the stdlib named by path, see
        # below) are not matched, so those are never staged twice.
        grep -oE 'echo +"?[A-Za-z0-9_][A-Za-z0-9_./-]*\.silica' Makefile 2>/dev/null | sed 's/^echo *"*//' | LC_ALL=C sort -u |
            while IFS= read -r _l; do [ -L "$_l" ] && printf './%s\n' "$_l"; done
    } | sed 's|^\./||' | LC_ALL=C sort -u)
# Regular files by find, as the host Makefiles' `find "$PWD" -type f -name '*.silica'`: a suite's lib/ may hold
# symlinks to the stdlib modules its Makefile also names by path (compile_defects_priority_queue_
# supervisor_addition). Staging those too compiled every such module twice, and the two objects
# defined every function of the module again (ld: multiple definition of `brodal_okasaki_...`).

# TRIAL_SUITE_SLICE=<suite>:<mod>:<res> keeps one slice of this suite. Other
# suites in the same job are named in full and ignore the variable.
case "${TRIAL_SUITE_SLICE:-}" in
    "$suite":*:*)
        _slice=${TRIAL_SUITE_SLICE#"$suite":}
        _mod=${_slice%%:*}
        _res=${_slice#*:}
        _kept=()
        _i=0
        for _stem in "${programs[@]+"${programs[@]}"}"; do
            if [ $((_i % _mod)) -eq "$_res" ]; then _kept+=("$_stem"); fi
            _i=$((_i + 1))
        done
        programs=("${_kept[@]+"${_kept[@]}"}")
        _kept=()
        _i=0
        for _stem in "${failtrials[@]+"${failtrials[@]}"}"; do
            if [ $((_i % _mod)) -eq "$_res" ]; then _kept+=("$_stem"); fi
            _i=$((_i + 1))
        done
        failtrials=("${_kept[@]+"${_kept[@]}"}")
        printf 'Slice %s of %s: %d programs, %d compile-failure trials\n' \
            "$_res" "$_mod" "${#programs[@]}" "${#failtrials[@]}"
        ;;
esac

# Standard-library modules the suite's Makefile adds to its silica.config (echo "../../compiler/stdlib/
# <Module>.silica"): compiled with the programs as support modules, the way the host does.
while IFS= read -r m; do
    [ -n "$m" ] || continue
    f="$src/$m"
    [ -f "$f" ] || continue
    b=$(basename "$f" .silica)
    [ -e "src/$b.silica" ] && continue
    ln -s "$f" "src/$b.silica"
    modules+=("$b")
    staged=$((staged + 1))
# Also the form transport_addition's Makefile uses (ln -sfn ../../../compiler/stdlib/<Module>.silica
# .trial_stdlib/<Module>.silica, written relative to .trial_stdlib/): one ../ is dropped to read it from $src.
# A suite's `STDLIB_MODS := a b c` line names modules of compiler/stdlib the host links into .trial_stdlib/
# in a loop (so no literal path is in the recipe): each is staged here too.
done < <({ sed -n -e 's#.*echo *"\(\.\./\.\./compiler/[^"]*\.silica\)".*#\1#p' -e 's#.*ln -sfn *\.\./\(\.\./\.\./compiler/[^ ]*\.silica\) *\.trial_stdlib/.*#\1#p' "$src/Makefile" 2>/dev/null
    sed -n 's#^STDLIB_MODS *:\{0,1\}= *##p' "$src/Makefile" 2>/dev/null | tr -s ' \t' '\n\n' | sed -n '/./s#.*#../../compiler/stdlib/&.silica#p'
  } | LC_ALL=C sort -u)

# Item M: the trial-support modules the suite's programs use (trials/lib_trial_support), and the
# Supervisor trait they implement, staged as support modules the way TRIAL_SUPPORT_CONFIG adds them
# to the host's silica.config. link_closure then links each program with the one it `use`s.
while IFS= read -r m; do
    [ -n "$m" ] || continue
    [ -e "src/$m.silica" ] && continue
    ln -s "$TRIALS_ROOT/lib_trial_support/$m.silica" "src/$m.silica"
    modules+=("$m")
    staged=$((staged + 1))
    if [ ! -e src/Supervisor.silica ] && ! find src -name Supervisor.silica | grep -q .; then
        ln -s "$TRIALS_ROOT/../compiler/stdlib/Supervisor.silica" src/Supervisor.silica
        modules+=("Supervisor")
        staged=$((staged + 1))
    fi
done < <(cd "$src" && cat ./*.silica 2>/dev/null | sed -nE 's/^use (trial_(support|wait|call)_[a-z0-9_]+);.*/\1/p' | LC_ALL=C sort -u)

# --- guest_c_sources: wrappers compiled into the image as ESP-IDF code (see the header) ----------
guest_c=()
if [ -f "$src/guest_c_sources" ]; then
    # (the generator compiles only and has no board tools: it stages the wrapper as the guest does)
    if [ -z "$GEN" ] && [ ! -f "$BOARD_TOOLS/../idf_app/CMakeLists.txt" ]; then
        printf 'SKIP: %s (target: its programs call ESP-IDF code; they run as a guest of ESP-IDF only)\n' "$prefix"
        skipped=$((skipped + 1))
        programs=()
    elif [ "${#programs[@]}" -gt 0 ]; then
        xt="${XTENSA_BIN:-$HOME/.espressif/tools/xtensa-esp-elf/esp-16.1.0_20260609/xtensa-esp-elf/bin}"
        mkdir -p src/dangerous_exposure_source/lib build/guest_stub
        while IFS= read -r c; do
            case "$c" in ''|'#'*) continue ;; esac
            c="$TRIALS_ROOT/../$c"
            if [ ! -f "$c" ]; then
                mark_fail; printf '❌❌ %sguest_c_sources names %s, which is not there\n' "$prefix" "$c"; ko=$((ko + 1)); continue
            fi
            guest_c+=("$(cd "$(dirname "$c")" && pwd)/$(basename "$c")")
            d=$(dirname "${guest_c[${#guest_c[@]}-1]}")
            ln -sfn "$d" "src/dangerous_exposure_source/$(basename "$d")"
            for meta in "$d"/*.meta; do
                [ -f "$meta" ] || continue
                lib=$(sed -n 's/^link_library: *"\(.*\)".*/\1/p' "$meta" | head -n 1)
                [ -n "$lib" ] || continue
                [ -f "src/dangerous_exposure_source/lib/lib$lib.a" ] && continue
                sed -n 's/^ *symbol: "\(.*\)"$/long long \1(void) { return 0; }/p' "$meta" > "build/guest_stub/$lib.c"
                "$xt/xtensa-esp32s3-elf-gcc" -c -mlongcalls -Os -ffreestanding "build/guest_stub/$lib.c" -o "build/guest_stub/$lib.o" \
                    && "$xt/xtensa-esp32s3-elf-ar" rcs "src/dangerous_exposure_source/lib/lib$lib.a" "build/guest_stub/$lib.o"
            done
        done < "$src/guest_c_sources"
    fi
fi

# --- program trials: one compile, then image + board run + golden per program -------------------
# Each program links only the units it transitively reaches through `use` declarations, plus the
# runtime support unit. Board memory is small and a unit cannot be garbage-collected (each
# compiled unit is one .text section and carries the application's atom table in .rodata), so
# linking every staged module gave unused code a share of the heap and starved the programs.
# A `use` whose .sams is not found is skipped (inlined or unstaged; the compiler resolved it).
#
# Where things are (set by the caller before link_closure / run_program):
#   cdir   the compile directory (relative to $work): its <stem>.sams and the modules' .sams are here
#   gdir   the directory holding the goldens and <stem>.wait_for_exit: $src for a suite's top-level
#          programs, $src/<app> for an app directory (ffi_addition's app_*)
#   closure_programs  " stem stem ... " the entry programs of this compile (never libraries)
#   link_archives     archive paths (relative to $work) placed last on the link line; set by the app mode
#   app_link_sams     .sams the app's Makefile names in APP_LINK_OBJECTS (linked with every program)
cdir=src gdir=$src closure_programs="" left=0
link_archives=() app_link_sams=()

link_closure() {
    local stem=$1 queue=$1 seen cur f s m out=""
    seen=$'\n'"$1"$'\n'
    while [ -n "$queue" ]; do
        cur=${queue%%$'\n'*}
        case "$queue" in *$'\n'*) queue=${queue#*$'\n'} ;; *) queue="" ;; esac
        if [ "$cur" = "$stem" ]; then
            f="$cdir/$stem.silica"
        else
            # A top-level entry program (it has a golden and its own main) is never a library:
            # a suite such as compiler_addition links each entry alone, and a second main
            # fails the link with "multiple definition of `main'".
            case "$closure_programs" in *" $cur "*) continue ;; esac
            s=$(find "$cdir" -name "$cur.sams" | LC_ALL=C sort | head -n 1)
            [ -n "$s" ] || continue
            out+="$s"$'\n'
            f="${s%.sams}.silica"
        fi
        [ -f "$f" ] || continue
        while IFS= read -r m; do
            case "$seen" in *$'\n'"$m"$'\n'*) continue ;; esac
            seen+="$m"$'\n'
            queue+="${queue:+$'\n'}$m"
        done < <(sed -E 's|//.*||' "$f" | sed -nE 's/^[[:space:]]*use[[:space:]]+([A-Za-z_][A-Za-z0-9_, \t]*)[[:space:]]*;.*/\1/p' | tr -s ', \t' '\n\n\n' | sed '/^$/d')
    done
    [ -n "$out" ] && printf '%s' "$out" | LC_ALL=C sort
    [ -f "$cdir/__silica_runtime.sams" ] && echo "$cdir/__silica_runtime.sams"
    return 0
}

# Generator mode, one unit. A program is eligible when its last board result (<stem>.<target>.sout beside the
# trial) matches its golden by the board run's own comparison (scout_matches, with the <stem>.<target>.scout
# override); a support module when its compile unit has an eligible program. An existing golden is kept.
gen_ascomp() {
    local stem=$1 g=$2 kind=$3 sout golden label="$suite/$stem"
    [ -z "$GEN_TRIAL" ] || [ "$GEN_TRIAL" = "$stem" ] || return 0
    if [ "$kind" = module ]; then
        if [ "$gen_elig" -eq 0 ]; then printf 'GEN-SKIP\t%s\tsupport module; no eligible program in its compile unit\n' "$label"; return 0; fi
    else
        sout="$gdir/$stem.$target.sout"
        golden="$gdir/$stem.scout"
        tg=$(target_golden "$gdir" "$stem" scout); [ -n "$tg" ] && golden="$tg"
        if [ ! -f "$sout" ]; then printf 'GEN-SKIP\t%s\tno last board result (%s.%s.sout)\n' "$label" "$stem" "$target"; return 0; fi
        if [ ! -f "$golden" ]; then printf 'GEN-SKIP\t%s\tno .scout golden\n' "$label"; return 0; fi
        if ! scout_matches "$sout" "$golden" "$stem"; then
            printf 'GEN-SKIP\t%s\tlast board result differs from %s\n' "$label" "$(basename "$golden")"; return 0
        fi
        gen_elig=$((gen_elig + 1))
    fi
    if [ -f "$g" ]; then printf 'GEN-KEEP\t%s\t%s exists\n' "$label" "$(basename "$g")"; return 0; fi
    if [ "$GEN" = write ]; then cp "$cdir/$stem.sams" "$g"; printf 'GEN-WRITE\t%s\t%s\n' "$label" "$(basename "$g")"
    else printf 'GEN-WOULD-WRITE\t%s\t%s\n' "$label" "$(basename "$g")"; fi
}

# Assembly golden check for one unit of the current compile, the host's rule (base/makefile integrate-run):
# <stem>.<platform>.ascomp in the golden directory against <stem>.sams with diff -Bw. Counts one ok/ko.
# Nothing is checked when the target has no assembly platform. $1 is the stem.
check_ascomp() {
    local stem=$1 g
    [ -n "$ASCOMP_PLATFORM" ] || return 0
    [ -f "$cdir/$stem.sams" ] || return 0
    g="$gdir/$stem.$ASCOMP_PLATFORM.ascomp"
    if [ -n "$GEN" ]; then gen_ascomp "$stem" "$g" "${2:-program}"; return 0; fi
    # The assembly is compared only when TRIAL_ASCOMP_ACTIVE=1 (the makefiles export it for
    # TRIAL_CHECK_ASCOMP=1; run_one_trial.sh sets it for --check-ascomp) and TRIAL_SKIP_GOLDEN is not
    # set. Otherwise it is skipped, and the run's report says so. A stray environment cannot turn it on.
    [ "${TRIAL_ASCOMP_ACTIVE:-}" = 1 ] || return 0
    case "${TRIAL_SKIP_GOLDEN:-}" in ""|0|false) ;; *) return 0 ;; esac
    if [ ! -f "$g" ]; then
        mark_fail; printf '❌❌ %s%s has no .%s.ascomp file\n' "$prefix" "$stem" "$ASCOMP_PLATFORM"; ko=$((ko + 1))
    elif ! diff -Bw -q "$cdir/$stem.sams" "$g" > /dev/null 2>&1; then
        mark_fail
        printf '❌❌ %s%s .sams differs from .%s.ascomp\n' "$prefix" "$stem" "$ASCOMP_PLATFORM"
        diff -Bw "$cdir/$stem.sams" "$g" || true
        ko=$((ko + 1))
    else
        mark_ok; printf '✅✅ %s%s assembly matches .%s.ascomp\n' "$prefix" "$stem" "$ASCOMP_PLATFORM"; ok=$((ok + 1))
    fi
}

# One program of the current compile: image, board run, golden. Returns 9 when the board is gone and
# the remaining programs must not run; 0 otherwise (the outcome is in $ok / $ko).
run_program() {
    local stem=$1 img m send marker marker_count integrate_killed pid reg rc golden
    local -a extra=()
    if [ -f "$BOARD_LOST" ]; then
        mark_fail
        printf '❌❌ %s%d trials not run: the board became unavailable (%s)\n' "$prefix" "$left" "$(cat "$BOARD_LOST")"
        ko=$((ko + 1))
        return 9
    fi
    left=$((left - 1))
    check_ascomp "$stem"
    [ -z "$GEN" ] || return 0
    if [ ! -f "$cdir/$stem.sams" ]; then
        mark_fail; printf '❌❌ %s%s: no %s.sams was emitted\n' "$prefix" "$stem" "$stem"; ko=$((ko + 1)); record_result FAIL "$stem" golden "no .sams was emitted"; return 0
    fi
    img="build/$stem/$stem"
    while IFS= read -r m; do [ -n "$m" ] && extra+=("$m"); done < <(link_closure "$stem")
    # The units the app's Makefile links into every program (APP_LINK_OBJECTS), unless the closure has them
    for m in ${app_link_sams[@]+"${app_link_sams[@]}"}; do
        case " ${extra[*]:-} " in *" $m "*) ;; *) extra+=("$m") ;; esac
    done
    # Archives (C wrappers, spec §20.4) go last: build_image.sh places .a files after every object.
    if ! sh "$BOARD_TOOLS/build_image.sh" -q -r "$BOARD_RT_CACHE" -o "$img" "$cdir/$stem.sams" ${extra[@]+"${extra[@]}"} ${guest_c[@]+"${guest_c[@]}"} ${link_archives[@]+"${link_archives[@]}"} > "build/$stem.image.log" 2>&1; then
        mark_fail
        printf '❌❌ %s%s: image build failed (assembler or linker)\n' "$prefix" "$stem"
        grep -m 12 -i 'error\|undefined' "build/$stem.image.log" || head -n 12 "build/$stem.image.log"
        record_result FAIL "$stem" image "image build failed (assembler or linker): $(grep -m 1 -i 'error\|undefined' "build/$stem.image.log" | cut -c1-200)"
        ko=$((ko + 1)); return 0
    fi
    # The board runs one trial at a time for the whole run (flock on .board.lock). An emulated target
    # (BOARD_RUN_SLOTS > 1, the conf's TARGET_RUN_SLOTS) runs up to that many at once, each holding one
    # of .board.lock.1 .. .board.lock.N. The run is
    # registered like every host trial so the integrate watchdog can stop it.
    # $^F: perl closes every descriptor above 2 on exec, which released the lock the moment
    # run_on_board.py started; two suites then opened the port together and the second one
    # found it busy (the run reported the board as lost after ~60 trials). Raising $^F keeps
    # the lock descriptor open, and so the lock held, for the life of the exec'd process.
    # A trial with a <stem>.wait_for_exit marker ends only on the `exit` line (spec §15.1.2.5;
    # on the board standard input is the console). The host harness writes it after the
    # marker text appears; run_on_board.py can write it a fixed delay after the start marker,
    # so the delay must cover the trial's run up to its marker: BOARD_EXIT_DELAY seconds
    # (default 5).
    # A suite whose host Makefile runs every trial through run_integration_exit_after_marker.py
    # with the marker "done" (supervisors_addition, record_shapes_actors_addition) gets the
    # `exit` line for every trial, as on the host.
    # The `exit` line also waits for the trial's marker, by the host harness's rule: the
    # .wait_for_exit file's first non-blank line -- a trailing integer is the count (default 1),
    # the rest of the line is the marker, however many words (=== End Silica Actor Failure === 1)
    # -- then 1.5 s of quiet output (run_on_board.py --send-marker). A trial that needs
    # longer than BOARD_EXIT_DELAY to reach its marker (100,000 dispatches take tens of
    # seconds on the board) is then not cut short; a faster one gets `exit` as before.
    send=()
    if [ -f "$gdir/$stem.wait_for_exit" ] || grep -q 'run_integration_exit_after_marker.py" "$(THIS_DIR)" "$$base" "$$base$(SOUT_EXT)" "done"' "$src/Makefile" 2>/dev/null; then
        marker=done marker_count=1
        if [ -f "$gdir/$stem.wait_for_exit" ]; then
            marker=$(awk 'NF { if ($NF ~ /^[0-9]+$/) { m=$0; sub(/[ \t]+[0-9]+$/, "", m); print m } else print $0; exit } END { if (!NR) print "done" }' "$gdir/$stem.wait_for_exit")
            marker_count=$(awk 'NF { if ($NF ~ /^[0-9]+$/) print $NF; else print 1; exit } END { if (!NR) print 1 }' "$gdir/$stem.wait_for_exit")
        fi
        send=(--send 'exit\n' --send-delay "${BOARD_EXIT_DELAY:-5}" --send-marker "$marker" --send-marker-count "$marker_count")
    fi
    integrate_killed=0
    perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' \
        perl -MFcntl=:flock -e '$^F = 255; my ($lock, $n) = splice(@ARGV, 0, 2); my $f;
            if ($n <= 1) { open($f, ">>", $lock) or die "board lock: $!\n"; flock($f, LOCK_EX) or die "board lock: $!\n"; }
            else { SLOT: while (1) { for my $i (1 .. $n) { open($f, ">>", "$lock.$i") or die "board lock: $!\n"; last SLOT if flock($f, LOCK_EX | LOCK_NB); close($f); } select(undef, undef, undef, 0.05); } }
            exec @ARGV or exit 127' \
        "$BOARD_LOCK" "${BOARD_RUN_SLOTS:-1}" "$BOARD_PYTHON" "$BOARD_TOOLS/run_on_board.py" --port "$BOARD_PORT" \
        --timeout "$TRIAL_TIMEOUT" ${send[@]+"${send[@]}"} --out "build/$stem.sout" "$img.$IMG_EXT" 2> "build/$stem.run.err" &
    pid=$!
    reg="$MARK_ROOT/.integrate_running/$pid"
    { printf '%s %s\n' "$pid" "$suite/$stem" > "$reg"; } 2>/dev/null
    wait $pid; rc=$?
    [ -f "$reg.killed" ] && integrate_killed=1
    rm -f "$reg" "$reg.killed" 2>/dev/null
    if [ "$integrate_killed" = 1 ]; then
        mark_fail; printf '❌❌ %s%s killed by the watchdog after %s minutes of silence; trial incomplete\n' "$prefix" "$stem" "${SILICA_INTEGRATE_WATCHDOG_MINUTES:-15}"; ko=$((ko + 1)); record_result FAIL "$stem" hang "killed by the watchdog"; return 0
    fi
    if [ "$rc" -eq 4 ]; then
        sed -n 's/^run_on_board: //p' "build/$stem.run.err" | head -1 > "$BOARD_LOST"
        [ -s "$BOARD_LOST" ] || echo "the board stopped answering" > "$BOARD_LOST"
        mark_fail
        printf '❌❌ %s%d trials not run: the board became unavailable (%s)\n' "$prefix" "$((left + 1))" "$(cat "$BOARD_LOST")"
        ko=$((ko + 1))
        record_result FAIL "$stem" notrun "the board or emulator became unavailable: $(cat "$BOARD_LOST")"
        return 9
    fi
    if [ "$rc" -eq 3 ]; then
        mark_fail
        printf '❌❌ %s%s: no exit marker within %ss (the program hung, or died before reporting)\n' "$prefix" "$stem" "$TRIAL_TIMEOUT"
        head -c 600 "build/$stem.run.err"; echo
        record_result FAIL "$stem" hang "no exit marker within ${TRIAL_TIMEOUT}s (the program hung, or died before reporting)"
        ko=$((ko + 1)); return 0
    fi
    if [ "$rc" -ne 0 ] || [ ! -f "build/$stem.sout" ]; then
        mark_fail; printf '❌❌ %s%s: the board runner failed (exit %s)\n' "$prefix" "$stem" "$rc"; head -n 5 "build/$stem.run.err"; record_result FAIL "$stem" runner "the runner failed (exit $rc): $(head -n 1 "build/$stem.run.err")"; ko=$((ko + 1)); return 0
    fi
    cp "build/$stem.sout" "$gdir/$stem.$target$SOUT_SFX.sout"
    golden="$gdir/$stem.scout"
    tg=$(target_golden "$gdir" "$stem" scout); [ -n "$tg" ] && golden="$tg"
    if [ ! -f "$golden" ]; then
        mark_fail; printf '❌❌ %s%s has no .scout file\n' "$prefix" "$stem"; ko=$((ko + 1)); record_result FAIL "$stem" golden "has no .scout file"
    elif scout_matches "build/$stem.sout" "$golden" "$stem"; then
        mark_ok; printf '✅✅ %s%s output matches %s\n' "$prefix" "$stem" "$(basename "$golden")"; ok=$((ok + 1)); record_result PASS "$stem" ok ""
        rm -rf "build/$stem" "build/$stem".*        # keep the artefacts of failures only
    else
        mark_fail
        printf '❌❌ %s%s .sout differs from %s\n' "$prefix" "$stem" "$(basename "$golden")"
        scout_diff "build/$stem.sout" "$golden" "$stem" || true
        if [ -s "build/$stem.run.err" ]; then printf '   (board diagnostic: %s)\n' "$(head -n 1 "build/$stem.run.err")"; fi
        record_result FAIL "$stem" output ".sout differs from $(basename "$golden")"
        ko=$((ko + 1))
    fi
    return 0
}

# Several programs at a time (an emulator pool of a mixed run: BOARD_PARALLEL_PROGRAMS=1 with BOARD_RUN_SLOTS > 1). A suite's programs
# used to go one after the other (image build, then the run), so a pool of N emulator slots was never fuller than the number of
# suites in flight. Here a window of BOARD_RUN_SLOTS programs of the suite is in flight, each one in a subshell that first takes
# one of BOARD_RUN_SLOTS work slots shared by every suite of the run (a directory per slot, mkdir is atomic), so the image builds
# and the emulators together stay at the slot count. A program's output is kept and printed in program order when it is reaped.
# The hardware boards keep the sequential loop.
slot_acquire() {
    local i d
    while :; do
        i=1
        while [ "$i" -le "${BOARD_RUN_SLOTS:-1}" ]; do
            d="$BOARD_LOCK.work.$i"
            if mkdir "$d" 2>/dev/null; then WORK_SLOT_HELD=$d; return 0; fi
            i=$((i + 1))
        done
        sleep 0.1
    done
}
slot_release() { [ -z "${WORK_SLOT_HELD:-}" ] || rmdir "$WORK_SLOT_HELD" 2>/dev/null; WORK_SLOT_HELD=""; }
WORK_SLOT_HELD=""
_inflight=""; _lost=0
reap_oldest() {
    local first=${_inflight%% *} pid stem a b rc
    pid=${first%%:*}; stem=${first#*:}
    case "$_inflight" in *" "*) _inflight=${_inflight#* } ;; *) _inflight="" ;; esac
    wait "$pid" 2>/dev/null
    cat "runtmp/$stem.out" 2>/dev/null
    a=0; b=1; rc=0
    read -r a b rc 2>/dev/null < "runtmp/$stem.cnt" || { mark_fail; printf '❌❌ %s%s: the run was lost (no result)\n' "$prefix" "$stem"; record_result FAIL "$stem" runner "the run was lost"; }
    ok=$((ok + a)); ko=$((ko + b))
    [ "$rc" -ne 9 ] || _lost=1
    rm -f "runtmp/$stem.out" "runtmp/$stem.cnt"
}
# run_programs <stem>...: the programs of the current compile (cdir, gdir, closure_programs set by the caller).
run_programs() {
    local stem total=$# launched=0 n=${BOARD_RUN_SLOTS:-1} inflight_n=0
    if [ "${BOARD_PARALLEL_PROGRAMS:-0}" != 1 ] || [ "$n" -le 1 ]; then
        for stem in "$@"; do run_program "$stem" || break; done
        return 0
    fi
    mkdir -p runtmp; _inflight=""; _lost=0
    for stem in "$@"; do
        [ ! -f "$BOARD_LOST" ] && [ "$_lost" = 0 ] || break
        if [ "$inflight_n" -ge "$n" ]; then reap_oldest; inflight_n=$((inflight_n - 1)); fi
        (
            slot_acquire
            trap slot_release EXIT
            ok=0; ko=0; left=$((total - launched))
            run_program "$stem" > "runtmp/$stem.out" 2>&1
            rc=$?
            printf '%s %s %s\n' "$ok" "$ko" "$rc" > "runtmp/$stem.cnt"
        ) &
        _inflight="${_inflight:+$_inflight }$!:$stem"
        inflight_n=$((inflight_n + 1)); launched=$((launched + 1))
    done
    while [ -n "$_inflight" ]; do reap_oldest; done
    if [ "$launched" -lt "$total" ]; then
        mark_fail; ko=$((ko + 1))
        printf '❌❌ %s%d trials not run: the board became unavailable (%s)\n' "$prefix" "$((total - launched))" "$(cat "$BOARD_LOST" 2>/dev/null || echo "an earlier program lost it")"
    fi
    return 0
}

# FFI in a program suite (bees_gaps_open_addition): a top-level unit whose wrapper_meta names
# dangerous_exposure_source/... gets the ffi_addition fixtures' board view, as the suite's host Makefile
# links ../ffi_addition/fixtures/build/<platform>/dangerous_exposure_source; the archives the compiler
# lists in silica.link go last on every program's link line.
suite_ffi=0
if [ "${#programs[@]}" -gt 0 ] && grep -qs '^wrapper_meta "dangerous_exposure_source/' "$src"/*.silica; then
    ffi_src="$TRIALS_ROOT/ffi_addition"
    ffi_mk="$ffi_src/fixtures_board.mk"
    [ -f "$ffi_src/fixtures_board_$emit_target.mk" ] && ffi_mk="$ffi_src/fixtures_board_$emit_target.mk"
    if [ -f "$ffi_mk" ] && make -s -f "$ffi_mk" > build/fixtures_board.log 2>&1; then
        ln -sfn "$ffi_src/fixtures/build/$emit_target/dangerous_exposure_source" src/dangerous_exposure_source
        suite_ffi=1
    else
        mark_fail
        printf '❌❌ %sfixtures: the board C fixtures did not build (%s)\n' "$prefix" "$ffi_mk"
        head -n 20 build/fixtures_board.log 2>/dev/null
        ko=$((ko + 1))
    fi
fi

wanted_programs=0
for stem in ${programs[@]+"${programs[@]}"}; do want_stem "$stem" && wanted_programs=$((wanted_programs + 1)); done
if [ "${#programs[@]}" -gt 0 ] && [ "$wanted_programs" -gt 0 ]; then
    ( cd src && find . -name '*.silica' -not -path './.*' | sed 's|^\./||' | LC_ALL=C sort > silica.config )
    echo "Compiling ${#programs[@]} programs with $(basename "$BOARD_SILICA_COMPILER")..."
    if ! ( cd src && run_compiler ) > build/compile.log 2>&1; then
        mark_fail
        printf '❌❌ %scompilation failed (%s)\n' "$prefix" "$(basename "$BOARD_SILICA_COMPILER")"
        tail -n 40 build/compile.log
        ko=$((ko + 1))
    else
        cdir=src gdir=$src closure_programs=" ${programs[*]} " left=0
        for stem in "${programs[@]}"; do want_stem "$stem" && left=$((left + 1)); done
        link_archives=() app_link_sams=()
        if [ "$suite_ffi" = 1 ] && [ -f src/silica.link ]; then
            while IFS= read -r m; do [ -n "$m" ] && link_archives+=("src/$m"); done < <(awk -F'"' '/^archive:/ { print $2 }' src/silica.link)
        fi
        gen_elig=0
        run_programs $(for stem in "${programs[@]}"; do want_stem "$stem" && printf '%s\n' "$stem"; done)
        record_unrun $(for stem in "${programs[@]}"; do want_stem "$stem" && printf '%s\n' "$stem"; done)
        [ "$FILTERED" = 1 ] || for stem in ${own_modules[@]+"${own_modules[@]}"}; do check_ascomp "$stem" module; done
    fi
fi

# --- app directories (ffi_addition's app_*/) -----------------------------------------------------
# A suite with a common_app.mk keeps each runnable app in its own directory (<app>/<stem>.silica with
# <stem>.scout, <stem>.wait_for_exit, a Makefile naming APP_LINK_OBJECTS). Each app is compiled alone,
# the way its host Makefile does (common_app.mk / the supervisor and guarded-fault Makefiles):
#   - the app's top-level *.silica, linked in a compile directory (apps/<app>/);
#   - the trial-support modules the programs `use` (lib_trial_support/trial_{support,call,wait}_*) and
#     Supervisor, linked into apps/<app>/.trial_stdlib/ (TRIAL_SUPPORT_CONFIG), plus any
#     compiler/stdlib entry the app's Makefile echoes into silica.config (Supervisor goes to .trial_stdlib);
#     Supervisor is also linked there for an app whose Makefile sets APP_USES_SUPERVISOR (common_app.mk);
#   - dangerous_exposure_source -> the board's platform view of the suite's fixtures
#     (fixtures/build/ESP32-S3_raw/dangerous_exposure_source: metas plus the Xtensa archives, built by
#     fixtures_board.mk), so wrapper_meta paths resolve and the compiler's archive existence check passes.
# Then each program's image links its .sams, its `use` closure, the units APP_LINK_OBJECTS names, the
# runtime, and the archives of the compiler-emitted silica.link, archives last. Programs listed in
# the skip file (<suite>/<stem>) are reported as skipped and left out of the compile.
if [ "${#appdirs[@]}" -gt 0 ]; then
    export XTENSA_BIN=${XTENSA_BIN:-$HOME/.espressif/tools/xtensa-esp-elf/esp-16.1.0_20260609/xtensa-esp-elf/bin}
    # the board's C fixtures: fixtures_board_<emit target>.mk when the suite has one (STM32-L476RG_raw),
    # else fixtures_board.mk (ESP32-S3_raw); each builds fixtures/build/<emit target>/. The emit target
    # is the compiler's (BOARD_EMIT_TARGET): ESP32-S3_idf links the ESP32-S3_raw fixtures.
    fixtures_mk="$src/fixtures_board.mk"
    [ -f "$src/fixtures_board_$emit_target.mk" ] && fixtures_mk="$src/fixtures_board_$emit_target.mk"
    view="$src/fixtures/build/$emit_target/dangerous_exposure_source"
    fixtures_ok=0
    fixtures_started=0
    mkdir -p apps
    for app in "${appdirs[@]}"; do
        adir="$src/$app"
        app_programs=() app_modules=() app_skipped=0
        reason=$(skip_reason "$app")
        if [ -n "$reason" ]; then
            printf 'SKIP: %s%s/ (%s)\n' "$prefix" "$app" "$reason"
            skipped=$((skipped + 1))
            continue
        fi
        for f in $(cd "$adir" && ls ./*.silica 2>/dev/null | sed 's|^\./||' | LC_ALL=C sort); do
            stem=${f%.silica}
            reason=$(skip_reason "$stem")
            if [ -n "$reason" ]; then
                printf 'SKIP: %s%s/%s (%s)\n' "$prefix" "$app" "$stem" "$reason"
                skipped=$((skipped + 1)); app_skipped=$((app_skipped + 1))
                continue
            fi
            if [ -f "$adir/$stem.scout" ] || [ -n "$(target_golden "$adir" "$stem" scout)" ]; then
                # BOARD_ONLY_STEM: only that program runs (the app's other sources are still compiled)
                if [ -n "$ONLY" ] && [ "$ONLY" != "$stem" ]; then app_modules+=("$stem"); continue; fi
                if ! want_stem "$stem"; then app_modules+=("$stem"); continue; fi
                app_programs+=("$stem")
            else
                app_modules+=("$stem")
            fi
        done
        if [ "${#app_programs[@]}" -eq 0 ]; then
            [ -n "$ONLY" ] && continue
            [ "$FILTERED" = 1 ] && continue
            [ "$app_skipped" -eq 0 ] && { printf 'SKIP: %s%s/ (no program with a golden)\n' "$prefix" "$app"; skipped=$((skipped + 1)); }
            continue
        fi
        if [ "$fixtures_started" = 0 ]; then
            fixtures_started=1
            if make -s -f "$fixtures_mk" > build/fixtures_board.log 2>&1; then
                fixtures_ok=1
            else
                mark_fail
                printf '❌❌ %sfixtures: the board C fixtures did not build (%s)\n' "$prefix" "$fixtures_mk"
                head -n 20 build/fixtures_board.log
                ko=$((ko + 1))
            fi
        fi
        if [ "$fixtures_ok" != 1 ]; then
            printf 'SKIP: %s%s/ (fixtures not built)\n' "$prefix" "$app"
            skipped=$((skipped + ${#app_programs[@]}))
            continue
        fi

        cdir="apps/$app"
        rm -rf "$cdir"; mkdir -p "$cdir"
        for stem in "${app_programs[@]}" ${app_modules[@]+"${app_modules[@]}"}; do
            ln -s "$adir/$stem.silica" "$cdir/$stem.silica"
        done
        ln -sfn "$view" "$cdir/dangerous_exposure_source"
        ( cd "$cdir" && ls ./*.silica | sed 's|^\./||' | LC_ALL=C sort > silica.config )
        # trial-support modules the staged programs use, and Supervisor (private copy, as TRIAL_SUPPORT_CONFIG)
        mods=$(cd "$cdir" && cat ./*.silica | sed -nE 's/^use (trial_(support|call|wait)_[a-z0-9_]+);.*/\1/p' | LC_ALL=C sort -u)
        stdlib_entries=$(sed -n 's#.*echo *"\(\(\.\./\)*compiler/stdlib/[^"]*\.silica\)".*#\1#p' "$adir/Makefile" 2>/dev/null | LC_ALL=C sort -u)
        # APP_USES_SUPERVISOR := 1 in the app's Makefile (common_app.mk): the programs `use Supervisor;`
        uses_supervisor=$(sed -n 's/^APP_USES_SUPERVISOR[[:space:]]*:\{0,1\}=[[:space:]]*//p' "$adir/Makefile" 2>/dev/null)
        if [ -n "$mods" ] || [ -n "$stdlib_entries" ] || [ -n "$uses_supervisor" ]; then
            mkdir -p "$cdir/.trial_stdlib"
            ln -sfn "$TRIALS_ROOT/../compiler/stdlib/Supervisor.silica" "$cdir/.trial_stdlib/Supervisor.silica"
            echo ".trial_stdlib/Supervisor.silica" >> "$cdir/silica.config"
            for m in $mods; do
                ln -sfn "$TRIALS_ROOT/lib_trial_support/$m.silica" "$cdir/.trial_stdlib/$m.silica"
                echo ".trial_stdlib/$m.silica" >> "$cdir/silica.config"
            done
            for e in $stdlib_entries; do
                b=$(basename "$e")
                [ "$b" = "Supervisor.silica" ] && continue
                ln -sfn "$TRIALS_ROOT/../compiler/stdlib/$b" "$cdir/.trial_stdlib/$b"
                echo ".trial_stdlib/$b" >> "$cdir/silica.config"
            done
        fi
        printf 'Compiling %s/ (%d programs) with %s...\n' "$app" "${#app_programs[@]}" "$(basename "$BOARD_SILICA_COMPILER")"
        if ! ( cd "$cdir" && run_compiler ) > "build/$app.compile.log" 2>&1; then
            mark_fail
            printf '❌❌ %s%s/: compilation failed (%s)\n' "$prefix" "$app" "$(basename "$BOARD_SILICA_COMPILER")"
            tail -n 40 "build/$app.compile.log"
            ko=$((ko + 1))
            continue
        fi
        # archives named by the compiler-emitted manifest (paths relative to the compile directory)
        link_archives=()
        if [ -f "$cdir/silica.link" ]; then
            while IFS= read -r m; do [ -n "$m" ] && link_archives+=("$cdir/$m"); done < <(awk -F'"' '/^archive:/ { print $2 }' "$cdir/silica.link")
        fi
        app_link_sams=()
        for m in $(sed -n 's/^APP_LINK_OBJECTS[[:space:]]*:=[[:space:]]*//p' "$adir/Makefile" 2>/dev/null); do
            [ -f "$cdir/${m%.o}.sams" ] && app_link_sams+=("$cdir/${m%.o}.sams")
        done
        gdir=$adir closure_programs=" ${app_programs[*]} "
        gen_elig=0
        left=${#app_programs[@]}
        run_programs "${app_programs[@]}"
        record_unrun "${app_programs[@]}"
        [ "$FILTERED" = 1 ] || for stem in ${app_modules[@]+"${app_modules[@]}"}; do check_ascomp "$stem" module; done
        [ -f "$BOARD_LOST" ] && break
    done
    cdir=src gdir=$src link_archives=() app_link_sams=()
fi

# --- compile-failure trials: each compiled alone, in parallel ------------------------------------
if [ "$FILTERED" = 1 ]; then
    _kept=()
    for stem in ${failtrials[@]+"${failtrials[@]}"}; do want_stem "$stem" && _kept+=("$stem"); done
    failtrials=(${_kept[@]+"${_kept[@]}"})
fi
if [ "${#failtrials[@]}" -gt 0 ] && [ -z "$GEN" ]; then
    : > .fail_results
    echo "Compile-failure trials: ${#failtrials[@]} (compiled alone, ${BOARD_FAIL_JOBS:-4} at a time)..."
    printf '%s\n' "${failtrials[@]}" | xargs -P "${BOARD_FAIL_JOBS:-4}" -I{} bash "$0" --fail-one "$target" "$suite" "$work" {}
    ok=$((ok + $(grep -c '^PASS' .fail_results)))
    ko=$((ko + $(grep -c '^FAIL' .fail_results)))
fi

if [ "${#programs[@]}" -eq 0 ] && [ "${#failtrials[@]}" -eq 0 ] && [ "${#appdirs[@]}" -eq 0 ] && [ "$skipped" -eq 0 ] && [ "$FILTERED" = 0 ]; then
    echo "SKIP: ${prefix} no trials found"
fi
finish
