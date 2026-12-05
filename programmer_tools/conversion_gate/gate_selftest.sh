#!/usr/bin/env bash
# Proves the gate can fail. Offline part: synthetic captures, no compiler, no build, no trial run, no lock, a few
# seconds. Live part: real runs with OLD = NEW (must pass) and one byte of a real captured .sams perturbed (must fail).
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_selftest.sh --offline
       gate_selftest.sh --live --target T --compiler C [--other-compiler C2] [--suites "a b"] [--work DIR]
                               [--emulator qemu|board --board-confirmed] [--keep]
--offline  compares synthetic captures with gate_compare.sh --compare-only, and exercises compare_ram_profiles.py,
           gate_topo.sh compare and gate_images.sh on synthetic input. Expects PASS for identical input and FAIL for a
           one-byte change, a missing file, an extra file, changed diagnostics, changed output, a comment-only change
           (only --ignore-comments accepts it) and a changed harness failure count. Safe to run any time.
--live     1. gate_run.sh with OLD = NEW = C on the given suites (default: one small suite per the README): must PASS.
           2. copies the baseline, flips one byte of one captured .sams, and compares again: must FAIL and name the file.
           3. with --other-compiler C2: gate_run.sh with OLD = C, NEW = C2: reports whether differences were found
              (informational: two compilers that happen to emit identical assembly for the chosen suites prove nothing).
           Takes the target's trial lock like any gate run; needs the compiler(s), tools and (raw) QEMU.
Exit status: 0 every expectation held, 1 an expectation failed, 2 setup error.
USAGE
    exit 2
}
mode= target= comp= other= suites= work= emu= confirmed=0 keep=0
while [ $# -gt 0 ]; do
    case "$1" in
        --offline) mode=offline; shift ;;
        --live) mode=live; shift ;;
        --target) target=${2:?}; shift 2 ;;
        --compiler) comp=${2:?}; shift 2 ;;
        --other-compiler) other=${2:?}; shift 2 ;;
        --suites) suites=${2:?}; shift 2 ;;
        --work) work=${2:?}; shift 2 ;;
        --emulator) emu=${2:?}; shift 2 ;;
        --board-confirmed) confirmed=1; shift ;;
        --keep) keep=1; shift ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$mode" ] || usage

fails=0
expect() {   # <expected exit status> <description> <command...>
    local want=$1 what=$2 got
    shift 2
    set +e
    "$@" > "${TMPDIR:-/tmp}/gate_selftest.out.$$" 2>&1
    got=$?
    set -e
    if { [ "$want" = 0 ] && [ "$got" = 0 ]; } || { [ "$want" != 0 ] && [ "$got" != 0 ] && [ "$got" != 2 ]; }; then
        printf 'ok    %s (exit %s)\n' "$what" "$got"
    else
        printf 'FAIL  %s: expected %s, got exit %s\n' "$what" "$([ "$want" = 0 ] && echo 0 || echo 1)" "$got"
        sed 's/^/        /' "${TMPDIR:-/tmp}/gate_selftest.out.$$" | head -n 20
        fails=$((fails + 1))
    fi
    rm -f "${TMPDIR:-/tmp}/gate_selftest.out.$$"
}
flip_byte() {   # change one byte of a file in place (portable: dd)
    printf 'Z' | dd of="$1" bs=1 seek=3 count=1 conv=notrunc 2>/dev/null
}
mkcapture() {   # <dir> <target> <fails in the harness report>
    local d=$1 t=$2 key
    key=$(gate_key "$t")
    mkdir -p "$d/asm/suite_a" "$d/diag/suite_a" "$d/out/suite_a" "$d/img/suite_a" "$d/report"
    printf '\t.text\n\t# a comment\n\tmov x0, #1 // trailing\n\tret\n' > "$d/asm/suite_a/t1.sams"
    printf '\t.text\n\tmov x0, #2\n\tret\n' > "$d/asm/suite_a/t2.sams"
    printf 'error E0001: something\n' > "$d/diag/suite_a/bad.cur_fail"
    printf 'hello\nexit status 0\n' > "$d/out/suite_a/t1.$key.sout"
    printf 'IMAGEBYTES-0123456789\n' > "$d/img/suite_a/t1.bin"
    printf 'success: 5\nfail: %s\n' "${3:-0}" > "$d/report/.integrate_report.$key"
    { echo "target=$t"; echo "compiler=/synthetic"; echo "compiler_sha256=00"; echo "tree="; echo "tree_commit=x"; echo "emulator=none"; echo "suites="; echo "run_rc=0"; } > "$d/meta.txt"
}

if [ "$mode" = offline ]; then
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/gate_selftest.XXXXXX")
    gate_at_exit "rm -rf '$tmp'"
    for t in linux_x86_64 STM32-L476RG_raw; do
        echo "--- compare-only, target $t"
        cmpc() { bash "$GATE_LIB_DIR/gate_compare.sh" --target "$t" --compare-only --base "$tmp/B" --out "$tmp/N" "$@"; }
        rm -rf "$tmp/B" "$tmp/N"; mkcapture "$tmp/B" "$t" 0; mkcapture "$tmp/N" "$t" 0
        expect 0 "identical captures pass" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; flip_byte "$tmp/N/asm/suite_a/t2.sams"
        expect 1 "one changed assembly byte fails" cmpc
        grep -q 't2.sams' "$tmp/N/gate_report.$t.txt" && echo "ok    the report names suite_a/t2.sams" || { echo "FAIL  the report does not name the file"; fails=$((fails + 1)); }
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; rm "$tmp/N/asm/suite_a/t2.sams"
        expect 1 "a missing assembly file fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; cp "$tmp/N/asm/suite_a/t2.sams" "$tmp/N/asm/suite_a/t3.sams"
        expect 1 "an extra assembly file fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; flip_byte "$tmp/N/diag/suite_a/bad.cur_fail"
        expect 1 "a changed diagnostic fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; flip_byte "$tmp/N/out/suite_a/t1.$(gate_key "$t").sout"
        expect 1 "a changed run output fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; flip_byte "$tmp/N/img/suite_a/t1.bin"
        expect 1 "a changed image fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 1
        expect 1 "a different harness failure count fails" cmpc
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0
        case "$t" in linux_x86_64) c1='# a comment'; c2='# a different comment' ;; *) c1='# a comment'; c2='# a different comment' ;; esac
        sed "s/$c1/$c2/" "$tmp/N/asm/suite_a/t1.sams" > "$tmp/x" && cp "$tmp/x" "$tmp/N/asm/suite_a/t1.sams"
        expect 1 "a comment-only change fails by default" cmpc
        rm -rf "$tmp/N/gate_report.$t.txt"
        expect 0 "a comment-only change passes with --ignore-comments" cmpc --ignore-comments
        rm -rf "$tmp/N"; mkcapture "$tmp/N" "$t" 0; flip_byte "$tmp/N/asm/suite_a/t2.sams"
        expect 1 "a code change still fails with --ignore-comments" cmpc --ignore-comments
    done
    echo "--- gate_images.sh"
    rm -rf "$tmp/B" "$tmp/N"; mkcapture "$tmp/B" STM32-L476RG_raw 0; mkcapture "$tmp/N" STM32-L476RG_raw 0
    expect 0 "identical images pass" bash "$GATE_LIB_DIR/gate_images.sh" --target STM32-L476RG_raw --base "$tmp/B" --new "$tmp/N"
    flip_byte "$tmp/N/img/suite_a/t1.bin"
    expect 1 "a changed image fails" bash "$GATE_LIB_DIR/gate_images.sh" --target STM32-L476RG_raw --base "$tmp/B" --new "$tmp/N"
    echo "--- compare_ram_profiles.py"
    printf '# compiler: a\nunit\tlines\tbytes\texit\tseconds\tpeak_footprint_MB\tsampling_pid\nx/a.silica\t1\t1\t0\t1.0\t100.0\t1\nx/b.silica\t1\t1\t0\t2.0\t200.0\t1\n' > "$tmp/old.tsv"
    printf '# compiler: b\nunit\tlines\tbytes\texit\tseconds\tpeak_footprint_MB\tsampling_pid\ny/a.silica\t1\t1\t0\t1.0\t100.0\t1\ny/b.silica\t1\t1\t0\t2.0\t200.0\t1\n' > "$tmp/same.tsv"
    printf '# compiler: c\nunit\tlines\tbytes\texit\tseconds\tpeak_footprint_MB\tsampling_pid\ny/a.silica\t1\t1\t0\t1.0\t100.0\t1\ny/b.silica\t1\t1\t0\t2.0\t260.0\t1\n' > "$tmp/grown.tsv"
    expect 0 "same profile (paths moved) passes" python3 -I "$GATE_LIB_DIR/compare_ram_profiles.py" "$tmp/old.tsv" "$tmp/same.tsv"
    expect 1 "a grown unit fails" python3 -I "$GATE_LIB_DIR/compare_ram_profiles.py" "$tmp/old.tsv" "$tmp/grown.tsv"
    echo "--- gate_topo.sh compare"
    for d in a b c; do mkdir -p "$tmp/topo_$d"; printf 'a.silica\tp/a.silica\t11\nb.silica\tp/b.silica\t22\n' > "$tmp/topo_$d/linux_x86_64.units.tsv"; printf 'p/a.silica\np/b.silica\n' > "$tmp/topo_$d/linux_x86_64.order.txt"; printf 'a.silica\nb.silica\n' > "$tmp/topo_$d/linux_x86_64.order_names.txt"; done
    printf 'a.silica\tq/a.silica\t11\nb.silica\tp/b.silica\t22\n' > "$tmp/topo_b/linux_x86_64.units.tsv"; printf 'q/a.silica\np/b.silica\n' > "$tmp/topo_b/linux_x86_64.order.txt"
    printf 'a.silica\tp/a.silica\t11\nb.silica\tp/b.silica\t99\n' > "$tmp/topo_c/linux_x86_64.units.tsv"
    topo() { bash "$GATE_LIB_DIR/gate_topo.sh" compare --targets linux_x86_64 "$@"; }
    expect 0 "identical membership passes" topo --before "$tmp/topo_a" --after "$tmp/topo_a"
    expect 1 "a moved file fails without --moves" topo --before "$tmp/topo_a" --after "$tmp/topo_b"
    expect 0 "a moved file passes with --moves" topo --before "$tmp/topo_a" --after "$tmp/topo_b" --moves
    expect 1 "a changed hash fails even with --moves" topo --before "$tmp/topo_a" --after "$tmp/topo_c" --moves
    echo
    if [ "$fails" = 0 ]; then echo "SELF-TEST (offline): PASS, every check held"; exit 0; fi
    echo "SELF-TEST (offline): FAIL, $fails check(s) did not hold"; exit 1
fi

# --- live ----------------------------------------------------------------------------------------------
[ -n "$target" ] && [ -n "$comp" ] || usage
gate_require_target "$target"
gate_need_exec "$comp" "compiler"; comp=$(gate_abs "$comp")
if [ -z "$suites" ]; then
    suites=list_addition
    gate_warn "no --suites given; using '$suites' (check it exists and is not in the target's skip file)"
fi
if [ -z "$work" ]; then work=${SILICA_GATE_DIR:-$(dirname "$MAIN_REPO")/silica_gate}/selftest-$target-$(date -u +%Y%m%dT%H%M%SZ); fi
mkdir -p "$work"; work=$(gate_abs "$work")
extra=(); [ -z "$emu" ] || extra=(--emulator "$emu"); [ "$confirmed" = 0 ] || extra[${#extra[@]}]=--board-confirmed
echo "--- live self-test, target $target, suites '$suites', work $work"
expect 0 "OLD = NEW gives zero differences" bash "$GATE_LIB_DIR/gate_run.sh" --target "$target" --old "$comp" --new "$comp" --suites "$suites" --work "$work/same" --keep ${extra[@]+"${extra[@]}"}
if [ -d "$work/same/baseline/asm" ]; then
    cp -R "$work/same/baseline" "$work/perturbed"
    first=$(cd "$work/perturbed/asm" && find . -type f -name '*.sams' ! -name '__silica_runtime.sams' | sed 's|^\./||' | LC_ALL=C sort | head -n 1)
    if [ -n "$first" ]; then
        flip_byte "$work/perturbed/asm/$first"
        cp -R "$work/same/new" "$work/new_copy"
        expect 1 "one changed byte of $first in the baseline fails" bash "$GATE_LIB_DIR/gate_compare.sh" --target "$target" --compare-only --base "$work/perturbed" --out "$work/new_copy"
        grep -q "$(basename "$first")" "$work/new_copy/gate_report.$target.txt" && echo "ok    the report names it" || { echo "FAIL  the report does not name $first"; fails=$((fails + 1)); }
    else
        echo "FAIL  the baseline captured no .sams to perturb"; fails=$((fails + 1))
    fi
else
    echo "FAIL  no baseline was captured; the first step failed"; fails=$((fails + 1))
fi
if [ -n "$other" ]; then
    gate_need_exec "$other" "other compiler"; other=$(gate_abs "$other")
    set +e
    bash "$GATE_LIB_DIR/gate_run.sh" --target "$target" --old "$comp" --new "$other" --suites "$suites" --work "$work/other" --keep ${extra[@]+"${extra[@]}"} > "$work/other.log" 2>&1
    rc=$?
    set -e
    if [ "$rc" = 1 ]; then echo "ok    OLD != NEW reported differences (see $work/other/gate_report.$target.txt)"
    elif [ "$rc" = 0 ]; then echo "note  OLD != NEW found no differences on these suites: inconclusive, pick suites the compilers differ on"
    else echo "FAIL  OLD != NEW run could not complete (exit $rc); see $work/other.log"; fails=$((fails + 1)); fi
fi
if [ "$keep" = 0 ]; then
    for w in same other; do [ ! -d "$work/$w/tree" ] || bash "$GATE_LIB_DIR/gate_tree.sh" remove "$work/$w/tree" >/dev/null 2>&1 || true; done
fi
if [ "$fails" = 0 ]; then echo "SELF-TEST (live): PASS"; exit 0; fi
echo "SELF-TEST (live): FAIL, $fails check(s) did not hold"; exit 1
