#!/usr/bin/env bash
# Shared functions of the conversion gate scripts (sourced, never run).
# Works with bash 3.2 (macOS) and bash on Linux. No GNU-only flags without a fallback.
# See README.md in this directory.

GATE_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# The repository this copy of the scripts lives in (programmer_tools/conversion_gate/../..).
SELF_REPO=$(cd "$GATE_LIB_DIR/../.." && pwd)
# The main checkout (the one the worktrees hang off). Other sessions run their trials there.
MAIN_REPO=$( cd "$SELF_REPO" && d=$(git rev-parse --git-common-dir 2>/dev/null) && cd "$d" && cd .. && pwd ) || MAIN_REPO=$SELF_REPO

GATE_TARGETS="STM32-L476RG_raw ESP32-S3_raw apple_silicon_mac linux_aarch64 linux_x86_64"

gate_die()  { printf 'gate: ERROR: %s\n' "$*" >&2; exit 2; }
gate_info() { printf 'gate: %s\n' "$*"; }
gate_warn() { printf 'gate: WARNING: %s\n' "$*" >&2; }

# --- cleanup stack (run in reverse order on exit, also after Ctrl-C) -------------------------------
GATE_CLEANUP_CMDS=()
gate_at_exit() { GATE_CLEANUP_CMDS[${#GATE_CLEANUP_CMDS[@]}]="$1"; }
gate_run_cleanups() {
    local i
    trap - EXIT
    i=${#GATE_CLEANUP_CMDS[@]}
    while [ "$i" -gt 0 ]; do
        i=$((i - 1))
        eval "${GATE_CLEANUP_CMDS[$i]}" || true
    done
}
trap gate_run_cleanups EXIT
trap 'exit 130' INT TERM

# --- targets ---------------------------------------------------------------------------------------
gate_known_target() {
    local t
    for t in $GATE_TARGETS; do [ "$t" = "$1" ] && return 0; done
    return 1
}
gate_is_raw() { case "$1" in STM32-L476RG_raw|ESP32-S3_raw) return 0 ;; *) return 1 ;; esac; }

gate_native_emit() {
    case "$(uname -s):$(uname -m)" in
        Darwin:arm64)               echo apple_silicon_mac ;;
        Linux:x86_64)               echo linux_x86_64 ;;
        Linux:aarch64|Linux:arm64)  echo linux_aarch64 ;;
        *)                          echo "$(uname -s)_$(uname -m)" ;;
    esac
}

# The key a run names its files after: <trial>.<key>.sout, .integrate_report.<key>.
gate_key() {
    if gate_is_raw "$1"; then echo "$1"
    elif [ "$1" = apple_silicon_mac ]; then echo macos_applesilicon
    else echo "$1"; fi
}

gate_require_target() {
    gate_known_target "$1" || gate_die "unknown target '$1' (one of: $GATE_TARGETS)"
    if ! gate_is_raw "$1" && [ "$1" != "$(gate_native_emit)" ]; then
        gate_die "hosted target $1 runs on its own machine; this machine is $(gate_native_emit). Run the script there (sync first)."
    fi
}

# Golden file extension of a target in tree $2 (the form the harness reads):
#   board targets: .<TARGET_ASCOMP_PLATFORM of trials/targets/<T>.conf>.ascomp   (board_suite.sh check_ascomp)
#   apple_silicon_mac: .ascomp;  other hosted: .<golden-name-for-target>.ascomp (trials/silica_compiler.mk)
# Note: for ESP32-S3_raw the board harness names goldens .esp32_s3.ascomp, while the hosted rule would
# say .ESP32-S3_raw.ascomp; the code is followed (the plan does not distinguish them).
gate_golden_ext() {
    local t=$1 tree=$2 plat n
    if gate_is_raw "$t"; then
        plat=$(sed -n 's/^TARGET_ASCOMP_PLATFORM="\([^"]*\)".*/\1/p' "$tree/trials/targets/$t.conf" | head -n 1)
        [ -n "$plat" ] || gate_die "no TARGET_ASCOMP_PLATFORM in $tree/trials/targets/$t.conf"
        echo ".$plat.ascomp"
    elif [ "$t" = apple_silicon_mac ]; then
        echo ".ascomp"
    else
        n=$(cd "$tree" && ${MAKE:-make} -s -f project_makefiles/platform/platforms.mk golden-name-for-target TARGET="$t" 2>/dev/null | head -n 1)
        [ -n "$n" ] || n=$t
        echo ".$n.ascomp"
    fi
}

# --- hashing ---------------------------------------------------------------------------------------
gate_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

gate_abs() {  # absolute path of an existing file or directory
    local d f
    if [ -d "$1" ]; then (cd "$1" && pwd)
    else d=$(dirname "$1"); f=$(basename "$1"); (cd "$d" && printf '%s/%s\n' "$(pwd)" "$f"); fi
}

gate_need_exec() { [ -f "$1" ] && [ -x "$1" ] || gate_die "$2 is not an executable file: $1"; }

# --- the one-run-per-target lock ---------------------------------------------------------------------
# trial_target.sh keeps trials/.integrate.lock.<key> in the tree it belongs to. Other sessions use the main
# checkout, so both this repo's and the main checkout's lock are checked and taken. The scratch worktree's
# own harness takes its own lock inside the scratch tree (separate directory).
GATE_LOCK_ROOTS=""
gate_unlock_all() {
    local r
    for r in $GATE_LOCK_ROOTS; do bash "$r/trials/targets/trial_target.sh" unlock $$ >/dev/null 2>&1 || true; done
}
gate_lock_acquire() {   # <target> <label>
    local t=$1 label=$2 key roots r tt
    [ "${GATE_LOCK_HELD:-}" = 1 ] && return 0
    key=$t; gate_is_raw "$t" || key=host
    roots=$SELF_REPO
    [ "$MAIN_REPO" = "$SELF_REPO" ] || roots="$roots $MAIN_REPO"
    for r in $roots; do
        tt=$r/trials/targets/trial_target.sh
        [ -f "$tt" ] || continue
        bash "$tt" check "$label" "$key" || gate_die "target $t is locked by another trial run (see above); not starting"
    done
    for r in $roots; do
        tt=$r/trials/targets/trial_target.sh
        [ -f "$tt" ] || continue
        bash "$tt" lock $$ "$label" "$key" || gate_die "could not take the trial lock of $t in $r"
        GATE_LOCK_ROOTS="$GATE_LOCK_ROOTS $r"
    done
    gate_at_exit gate_unlock_all
    export GATE_LOCK_HELD=1
}

# --- scratch worktrees -------------------------------------------------------------------------------
# A tree is a scratch tree only when git lists it as a linked worktree of this repository AND the gate
# marked it (a file in its git admin dir, which git clean never touches). Every destructive operation
# checks this first, so the real tree can never be cleaned or have goldens written into it.
gate_tree_gitdir() { git -C "$1" rev-parse --absolute-git-dir 2>/dev/null; }
gate_tree_check() {
    local w=$1 gd
    [ -d "$w/trials" ] || gate_die "$w is not a trials tree"
    gd=$(gate_tree_gitdir "$w") || gate_die "$w is not a git worktree"
    [ -f "$gd/conversion_gate_scratch" ] || gate_die "$w is not a conversion-gate scratch worktree (create it with gate_tree.sh create); refusing to modify it"
    [ "$(cd "$w" && pwd -P)" != "$(cd "$SELF_REPO" && pwd -P)" ] || gate_die "refusing: $w is the repository the scripts live in"
    [ "$(cd "$w" && pwd -P)" != "$(cd "$MAIN_REPO" && pwd -P)" ] || gate_die "refusing: $w is the main checkout"
}
# Remove everything untracked and ignored except assembly goldens (used before the NEW run).
gate_tree_clean_keep_goldens() { gate_tree_check "$1"; git -C "$1" clean -fdxq -e '*.ascomp'; }

# --- one comparison of two directories of captured files ----------------------------------------------
# gate_cmp_dirs <base dir> <new dir> <label> <report file> [<filter function for differing files>]
# Sets GATE_ID, GATE_DIFF, GATE_MISS, GATE_EXTRA, GATE_JUDGED (differing bytes but judged equal by the filter).
# The filter is called as: filter <relative file> <base file> <new file>; return 0 = judged equal.
GATE_ID=0 GATE_DIFF=0 GATE_MISS=0 GATE_EXTRA=0 GATE_JUDGED=0
gate_cmp_dirs() {
    local a=$1 b=$2 label=$3 rep=$4 filter=${5:-} t f shown=0
    t=$(mktemp -d "${TMPDIR:-/tmp}/gate_cmp.XXXXXX")
    GATE_ID=0 GATE_DIFF=0 GATE_MISS=0 GATE_EXTRA=0 GATE_JUDGED=0
    if [ -d "$a" ]; then (cd "$a" && find . -type f | LC_ALL=C sort) > "$t/a"; else : > "$t/a"; fi
    if [ -d "$b" ]; then (cd "$b" && find . -type f | LC_ALL=C sort) > "$t/b"; else : > "$t/b"; fi
    LC_ALL=C comm -23 "$t/a" "$t/b" > "$t/missing"
    LC_ALL=C comm -13 "$t/a" "$t/b" > "$t/extra"
    LC_ALL=C comm -12 "$t/a" "$t/b" > "$t/common"
    GATE_MISS=$(wc -l < "$t/missing" | tr -d ' ')
    GATE_EXTRA=$(wc -l < "$t/extra" | tr -d ' ')
    : > "$t/diffs"; : > "$t/judged"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if cmp -s "$a/$f" "$b/$f"; then
            GATE_ID=$((GATE_ID + 1))
        elif [ -n "$filter" ] && "$filter" "$f" "$a/$f" "$b/$f"; then
            GATE_JUDGED=$((GATE_JUDGED + 1)); printf '%s\n' "$f" >> "$t/judged"
        else
            GATE_DIFF=$((GATE_DIFF + 1)); printf '%s\n' "$f" >> "$t/diffs"
        fi
    done < "$t/common"
    {
        printf '== %s: identical %d, differing %d, missing in new %d, extra in new %d' "$label" "$GATE_ID" "$GATE_DIFF" "$GATE_MISS" "$GATE_EXTRA"
        [ "$GATE_JUDGED" -eq 0 ] || printf ', differing bytes but equal under the harness comparison %d' "$GATE_JUDGED"
        printf '\n'
        if [ "$GATE_DIFF" -gt 0 ]; then
            echo "-- differing (first 30 files; first 12 diff lines of the first 10):"
            while IFS= read -r f; do
                shown=$((shown + 1))
                [ "$shown" -le 30 ] || break
                printf '   %s\n' "$f"
                if [ "$shown" -le 10 ]; then diff "$a/$f" "$b/$f" 2>&1 | head -n 12 | sed 's/^/       /'; fi
            done < "$t/diffs"
        fi
        if [ "$GATE_MISS" -gt 0 ]; then echo "-- in the baseline but not in the new run (first 30):"; head -n 30 "$t/missing" | sed 's/^/   /'; fi
        if [ "$GATE_EXTRA" -gt 0 ]; then echo "-- in the new run but not in the baseline (first 30):"; head -n 30 "$t/extra" | sed 's/^/   /'; fi
        if [ "$GATE_JUDGED" -gt 0 ]; then echo "-- bytes differ but the harness comparison accepts (first 30):"; head -n 30 "$t/judged" | sed 's/^/   /'; fi
    } >> "$rep"
    rm -rf "$t"
}

# --- harvest -----------------------------------------------------------------------------------------
# gate_copy_list <from root> <list file of relative paths> <to root>
gate_copy_list() {
    local from=$1 list=$2 to=$3 f
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        mkdir -p "$to/$(dirname "$f")"
        cp "$from/$f" "$to/$f"
    done < "$list"
}

# gate_harvest <tree> <target> <dest>
#   dest/asm   every .sams       (hosted: trials/<suite>/.../<stem>.sams; board: .target/<T>/<suite>/{src,apps}/...)
#   dest/diag  every .cur_fail   (hosted <stem>.cur_fail; board <stem>.<T>.cur_fail beside the trial)
#   dest/out   every <stem>.<key>.sout beside the trial
#   dest/img   board only: every .target/<T>/<suite>/build/<stem>/<stem>.bin  (raw image; paths cannot hide a difference)
#   dest/report  .integrate_report.<key> and .integrate_log.<key> of the tree root
gate_harvest() {
    local tree=$1 t=$2 dest=$3 key tr l f suite rel
    key=$(gate_key "$t"); tr=$tree/trials
    rm -rf "$dest"; mkdir -p "$dest/asm" "$dest/diag" "$dest/out" "$dest/img" "$dest/report"
    l=$(mktemp -d "${TMPDIR:-/tmp}/gate_harvest.XXXXXX")
    # outside .target (the board work areas)
    (cd "$tr" && find . -path ./.target -prune -o -type f -name '*.cur_fail' -print | sed 's|^\./||' | LC_ALL=C sort) > "$l/diag"
    (cd "$tr" && find . -path ./.target -prune -o -type f -name "*.$key.sout" -print | sed 's|^\./||' | LC_ALL=C sort) > "$l/out"
    gate_copy_list "$tr" "$l/diag" "$dest/diag"
    gate_copy_list "$tr" "$l/out" "$dest/out"
    if gate_is_raw "$t"; then
        # board: .sams and images live in the work area; the golden-relative path drops the src/ or apps/ level
        if [ -d "$tr/.target/$t" ]; then
            (cd "$tr/.target/$t" && find . -type f -name '*.sams' \( -path '*/src/*' -o -path '*/apps/*' \) | sed 's|^\./||' | LC_ALL=C sort) > "$l/sams"
            while IFS= read -r f; do
                suite=${f%%/*}; rel=${f#*/}
                case "$rel" in src/*) rel=${rel#src/} ;; apps/*) rel=${rel#apps/} ;; esac
                mkdir -p "$dest/asm/$suite/$(dirname "$rel")"
                cp "$tr/.target/$t/$f" "$dest/asm/$suite/$rel"
            done < "$l/sams"
            (cd "$tr/.target/$t" && find . -type f -name '*.bin' -path '*/build/*' | sed 's|^\./||' | LC_ALL=C sort) > "$l/img"
            while IFS= read -r f; do
                suite=${f%%/*}; rel=${f##*/}
                mkdir -p "$dest/img/$suite"
                cp "$tr/.target/$t/$f" "$dest/img/$suite/$rel"
            done < "$l/img"
        fi
    else
        (cd "$tr" && find . -path ./.target -prune -o -type f -name '*.sams' -print | sed 's|^\./||' | LC_ALL=C sort) > "$l/sams"
        gate_copy_list "$tr" "$l/sams" "$dest/asm"
    fi
    for f in ".integrate_report.$key" ".integrate_log.$key"; do
        [ -f "$tr/$f" ] && cp "$tr/$f" "$dest/report/$f"
    done
    rm -rf "$l"
}

# gate_report_counts <report file> -> "<pass> <fail>" (digits; ? when absent). Same reading as trial_target.sh.
gate_report_counts() {
    local p f
    p=$(grep -m1 'success:' "$1" 2>/dev/null | tr -dc '0-9'); f=$(grep -m1 'fail:' "$1" 2>/dev/null | tr -dc '0-9')
    echo "${p:-?} ${f:-?}"
}

# gate_run_trials <tree> <target> <compiler> <emulator: qemu|board|none> <suites or ""> <jobs or ""> <check_ascomp 0|1> <log>
# Runs the whole trial tree (or the named suites) in the scratch tree. Never fails the caller: prints and
# returns the make exit status in GATE_RUN_RC.
GATE_RUN_RC=0
gate_run_trials() {
    local tree=$1 t=$2 comp=$3 emu=$4 suites=$5 jobs=$6 chk=$7 log=$8
    local -a args
    args=(-C "$tree/trials" integrate "SILICA_TARGET_PROMPT=0" "SILICA_COMPILER=$comp")
    if gate_is_raw "$t"; then args[${#args[@]}]="TRIAL_TARGET=$t"; args[${#args[@]}]="BOARD_SILICA_COMPILER=$comp"
    else args[${#args[@]}]="TRIAL_TARGET=host"; fi
    [ "$chk" = 1 ] && args[${#args[@]}]="TRIAL_CHECK_ASCOMP=1"
    [ -z "$suites" ] || args[${#args[@]}]="TRIAL_SUITES=$suites"
    [ -z "$jobs" ] || args[${#args[@]}]="JOBS=$jobs"
    gate_info "running: ${emu:+SILICA_BOARD_EMULATOR=$emu }${MAKE:-make} ${args[*]}"
    gate_info "log: $log"
    set +e
    if [ "$emu" = qemu ] && gate_is_raw "$t"; then
        SILICA_BOARD_EMULATOR=qemu ${MAKE:-make} "${args[@]}" > "$log" 2>&1
    else
        ${MAKE:-make} "${args[@]}" > "$log" 2>&1
    fi
    GATE_RUN_RC=$?
    set -e
    gate_info "make exit status $GATE_RUN_RC"
}

# gate_write_meta <file> <target> <compiler> <tree> <emulator> <suites> <run_rc>
gate_write_meta() {
    {
        echo "target=$2"
        echo "compiler=$3"
        echo "compiler_sha256=$(gate_sha256 "$3")"
        echo "tree=$4"
        echo "tree_commit=$(git -C "$4" rev-parse HEAD 2>/dev/null)"
        echo "emulator=$5"
        echo "suites=$6"
        echo "run_rc=$7"
        echo "date_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "host=$(hostname)"
    } > "$1"
}
gate_meta_get() { sed -n "s/^$2=//p" "$1" | head -n 1; }
