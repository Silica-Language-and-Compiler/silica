#!/usr/bin/env bash
# One command for a whole gate: scratch worktree, baseline run with the OLD compiler, golden substitution, new run
# with the NEW compiler and TRIAL_CHECK_ASCOMP=1, comparison, removal of the scratch worktree.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_run.sh --target T --old OLD --new NEW [options]
  --target T         STM32-L476RG_raw | ESP32-S3_raw | apple_silicon_mac | linux_aarch64 | linux_x86_64
  --old OLD          compiler binary built from the BASE commit (a fresh build, not a stale link in binaries/)
  --new NEW          compiler binary built from the commit under test
  --commit REF       the commit under test (default HEAD of the repository holding these scripts); its trials/,
                     runtime and build scripts are what the NEW run uses. Commit your work first.
  --base-commit REF  the commit the OLD run uses (default: --commit). Differs only when the step changes the trial
                     tree or the board runtime (the board runtime is part of the tree: step 2.5 and later).
  --base B           reuse this baseline directory instead of running one (the baseline stays valid for every
                     commit of a step whose trial tree and runtime are unchanged; its target must match)
  --work DIR         work directory (default $SILICA_GATE_DIR or <parent of the main checkout>/silica_gate,
                     then /<target>-<UTC time>). Holds tree/, baseline/, new/ and the report.
  --emulator E       raw targets: qemu (default) or board (needs --board-confirmed)
  --board-confirmed  you announced the board run to Lee and he agreed (board runs: one at a time)
  --suites "a b"     limit both runs to these suites
  --jobs N           JOBS for make
  --ignore-comments  alignment steps only (plan 5.4, 5.5)
  --keep             keep the scratch worktree and all captures (default: the worktree is removed, captures kept)
Refuses to start while the target's trial lock is held; takes it for the whole gate. Never relinks binaries/, never
edits the real tree. Exit status: 0 PASS, 1 FAIL (differences), 2 setup error.
USAGE
    exit 2
}

target= old= new= commit=HEAD basecommit= base= work= emu= confirmed=0 suites= jobs= ignore=0 keep=0
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --old) old=${2:?}; shift 2 ;;
        --new) new=${2:?}; shift 2 ;;
        --commit) commit=${2:?}; shift 2 ;;
        --base-commit) basecommit=${2:?}; shift 2 ;;
        --base) base=${2:?}; shift 2 ;;
        --work) work=${2:?}; shift 2 ;;
        --emulator) emu=${2:?}; shift 2 ;;
        --board-confirmed) confirmed=1; shift ;;
        --suites) suites=${2:?}; shift 2 ;;
        --jobs) jobs=${2:?}; shift 2 ;;
        --ignore-comments) ignore=1; shift ;;
        --keep) keep=1; shift ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$old" ] && [ -n "$new" ] || usage
gate_require_target "$target"
gate_need_exec "$old" "OLD compiler"; old=$(gate_abs "$old")
gate_need_exec "$new" "NEW compiler"; new=$(gate_abs "$new")
[ -n "$basecommit" ] || basecommit=$commit
commit=$(git -C "$SELF_REPO" rev-parse --verify "$commit^{commit}") || gate_die "unknown commit $commit"
basecommit=$(git -C "$SELF_REPO" rev-parse --verify "$basecommit^{commit}") || gate_die "unknown commit $basecommit"
if [ -n "$base" ]; then
    [ -f "$base/meta.txt" ] || gate_die "$base is not a baseline directory"
    base=$(gate_abs "$base")
fi
if [ -z "$work" ]; then
    work=${SILICA_GATE_DIR:-$(dirname "$MAIN_REPO")/silica_gate}/$target-$(date -u +%Y%m%dT%H%M%SZ)
fi
[ ! -e "$work" ] || gate_die "$work already exists"
mkdir -p "$work"; work=$(gate_abs "$work")

if gate_is_raw "$target"; then
    [ -n "$emu" ] || emu=qemu
    [ "$emu" != board ] || [ "$confirmed" = 1 ] || gate_die "a real-board run needs --board-confirmed (announce each board run to Lee first)"
fi

gate_lock_acquire "$target" "conversion gate"
extra=()
[ -z "$emu" ] || extra=(--emulator "$emu")
[ "$confirmed" = 0 ] || extra[${#extra[@]}]=--board-confirmed
[ -z "$suites" ] || { extra[${#extra[@]}]=--suites; extra[${#extra[@]}]=$suites; }
[ -z "$jobs" ] || { extra[${#extra[@]}]=--jobs; extra[${#extra[@]}]=$jobs; }

tree=$work/tree
bash "$GATE_LIB_DIR/gate_tree.sh" create "$tree" --commit "$basecommit"
if [ "$keep" = 0 ]; then gate_at_exit "bash '$GATE_LIB_DIR/gate_tree.sh' remove '$tree' >/dev/null 2>&1"; fi

if [ -z "$base" ]; then
    gate_info "baseline run with the OLD compiler ($old) at $(git -C "$SELF_REPO" rev-parse --short=10 "$basecommit")"
    bash "$GATE_LIB_DIR/gate_baseline.sh" --target "$target" --compiler "$old" --tree "$tree" --out "$work/baseline" ${extra[@]+"${extra[@]}"}
    base=$work/baseline
else
    gate_info "reusing baseline $base"
fi

bash "$GATE_LIB_DIR/gate_tree.sh" reset "$tree" --commit "$commit"
bash "$GATE_LIB_DIR/gate_install_expected.sh" --target "$target" --from "$base" --tree "$tree"
cargs=(--target "$target" --compiler "$new" --tree "$tree" --base "$base" --out "$work/new")
[ "$ignore" = 0 ] || cargs[${#cargs[@]}]=--ignore-comments
set +e
bash "$GATE_LIB_DIR/gate_compare.sh" "${cargs[@]}" ${extra[@]+"${extra[@]}"}
rc=$?
set -e
cp "$work/new/gate_report.$target.txt" "$work/gate_report.$target.txt" 2>/dev/null || true
gate_info "captures and report kept in $work"
exit "$rc"
