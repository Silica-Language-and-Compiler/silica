#!/usr/bin/env bash
# The fast development loop: compile the trial tree with the OLD and the NEW compiler, no image build and no run,
# and compare the .sams (and, for raw targets, the compile-failure diagnostics) byte for byte.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_compile_only.sh --target T --old OLD --new NEW --tree W --out D [--suites "a b"]
  --tree W   scratch worktree (gate_tree.sh create). Both compilers compile the SAME tree.
  --out D    work directory (must not exist or be empty): D/old, D/new, D/compile_only_report.txt
Raw targets (STM32-L476RG_raw, ESP32-S3_raw): uses trials/targets/gen_board_ascomp.sh --dry-run, which runs
  board_suite.sh in its existing BOARD_ASCOMP_GEN=dry mode (compile only, no board, no QEMU) for each suite, then
  compiles every compile-failure trial (those with a .golden_fail) through board_suite.sh --fail-one. The skip file
  of the target is honoured (a skipped trial is not compared, in either run).
Hosted targets: runs `make -C trials/<suite> assembly` for each suite whose Makefile has an `assembly:` target.
  UNVERIFIED: no TRIAL_COMPILE_ONLY switch exists in trials/silica_compiler.mk, so this uses the suites' own
  assembly stage. Suites without one (the compile-failure suites) are listed as not covered.
Exit status: 0 identical, 1 differences, 2 setup error. This is a development aid; gate_compare.sh is the gate.
USAGE
    exit 2
}
target= old= new= tree= out= suites=
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --old) old=${2:?}; shift 2 ;;
        --new) new=${2:?}; shift 2 ;;
        --tree) tree=${2:?}; shift 2 ;;
        --out) out=${2:?}; shift 2 ;;
        --suites) suites=${2:?}; shift 2 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$old" ] && [ -n "$new" ] && [ -n "$tree" ] && [ -n "$out" ] || usage
gate_require_target "$target"
gate_need_exec "$old" "OLD compiler"; old=$(gate_abs "$old")
gate_need_exec "$new" "NEW compiler"; new=$(gate_abs "$new")
tree=$(gate_abs "$tree"); gate_tree_check "$tree"
if [ -e "$out" ] && [ -n "$(ls -A "$out" 2>/dev/null)" ]; then gate_die "$out exists and is not empty"; fi
mkdir -p "$out"; out=$(gate_abs "$out")
gate_lock_acquire "$target" "conversion gate compile-only"
tr=$tree/trials
rep=$out/compile_only_report.txt; : > "$rep"

all_suites() {
    local d
    for d in "$tr"/*/; do
        d=${d%/}
        [ -f "$d/Makefile" ] || [ -f "$d/makefile" ] || continue
        basename "$d"
    done
}
[ -n "$suites" ] || suites=$(all_suites | tr '\n' ' ')

skip_reason() {   # <suite> [<stem>] against the target's skip file
    local sf=$tr/targets/$target.skip key=$1
    [ -f "$sf" ] || return 1
    [ -z "${2:-}" ] || key=$1/$2
    awk -v k="$key" '!/^[[:space:]]*#/ && NF >= 1 && $1 == k { found = 1 } END { exit found ? 0 : 1 }' "$sf"
}

if gate_is_raw "$target"; then
    for tag in old new; do
        if [ "$tag" = old ]; then c=$old; else c=$new; fi
        w=$out/$tag; mkdir -p "$w" "$w/.marks"
        gate_info "[$tag] compiling programs and modules of: $suites"
        args=(--dry-run --work "$w")
        for s in $suites; do args[${#args[@]}]=--suite; args[${#args[@]}]=$s; done
        TRIALS_ROOT=$tr BOARD_SILICA_COMPILER=$c bash "$tr/targets/gen_board_ascomp.sh" "${args[@]}" "$target" > "$w/gen.log" 2>&1 \
            || gate_warn "[$tag] gen_board_ascomp.sh exited non-zero; see $w/gen.log"
        gate_info "[$tag] compile-failure trials"
        for s in $suites; do
            skip_reason "$s" && continue
            for g in "$tr/$s"/*.golden_fail; do
                [ -f "$g" ] || continue
                stem=$(basename "$g" .golden_fail); stem=${stem%."$target"}
                echo "$s $stem"
            done
            for g in "$tr/$s"/*."$target".golden_fail; do
                [ -f "$g" ] || continue
                stem=$(basename "$g" ".$target.golden_fail"); echo "$s $stem"
            done
        done | LC_ALL=C sort -u | while read -r s stem; do
            skip_reason "$s" "$stem" && continue
            mkdir -p "$w/$s/build" "$w/diag/$s"
            : > "$w/$s/.fail_results"
            TRIALS_ROOT=$tr BOARD_SILICA_COMPILER=$c SILICA_INTEGRATE_ROOT=$w/.marks BOARD_ASCOMP_PLATFORM= \
                BOARD_TOOLS=/nonexistent BOARD_RT_CACHE=/nonexistent BOARD_PYTHON=/nonexistent \
                bash "$tr/targets/board_suite.sh" --fail-one "$target" "$s" "$w/$s" "$stem" > /dev/null 2>&1 || true
            if [ -f "$w/$s/build/$stem.cur_fail" ]; then cp "$w/$s/build/$stem.cur_fail" "$w/diag/$s/$stem.cur_fail"; fi
        done
        # capture: .sams relative to the run's work directory
        mkdir -p "$w.cap/asm" "$w.cap/diag"
        (cd "$w" && find . -type f -name '*.sams' -not -path './.marks/*' | sed 's|^\./||' | LC_ALL=C sort) > "$out/$tag.list"
        gate_copy_list "$w" "$out/$tag.list" "$w.cap/asm"
        [ ! -d "$w/diag" ] || cp -R "$w/diag/." "$w.cap/diag/"
    done
else
    echo "(hosted compile-only is UNVERIFIED: it uses each suite's own 'assembly' make target)" >> "$rep"
    for tag in old new; do
        if [ "$tag" = old ]; then c=$old; else c=$new; fi
        git -C "$tree" clean -fdxq -e '*.ascomp'
        for s in $suites; do
            if grep -qs '^assembly:' "$tr/$s/Makefile" "$tr/$s/makefile" 2>/dev/null; then
                gate_info "[$tag] make -C $s assembly"
                ${MAKE:-make} -C "$tr/$s" assembly SILICA_COMPILER="$c" SILICA_TARGET_PROMPT=0 > "$out/$tag.$s.log" 2>&1 \
                    || gate_warn "[$tag] $s: assembly stage exited non-zero (see $out/$tag.$s.log)"
            else
                [ "$tag" = new ] || echo "not covered (no assembly: target): $s" >> "$rep"
            fi
        done
        gate_harvest "$tree" "$target" "$out/$tag.cap"
    done
fi

gate_cmp_dirs "$out/old.cap/asm" "$out/new.cap/asm" "compile-only assembly (.sams): old compiler vs new compiler" "$rep"
failed=0; [ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
n_asm=$((GATE_ID + GATE_DIFF))
gate_cmp_dirs "$out/old.cap/diag" "$out/new.cap/diag" "compile-only diagnostics (.cur_fail)" "$rep"
[ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
[ "$n_asm" -gt 0 ] || { failed=1; echo "-- no .sams were produced at all; read the logs in $out" >> "$rep"; }
if [ "$failed" = 0 ]; then echo "RESULT: PASS (compile-only)" >> "$rep"; else echo "RESULT: FAIL (compile-only)" >> "$rep"; fi
cat "$rep"
[ "$failed" = 0 ]
