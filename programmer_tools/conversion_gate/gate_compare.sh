#!/usr/bin/env bash
# New run + comparison: clean the scratch worktree, run the whole tree with the NEW compiler and
# TRIAL_CHECK_ASCOMP=1, harvest, then compare with the baseline byte for byte (assembly, diagnostics, run
# output, board images). Writes gate_report.<target>.txt into the output directory.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_compare.sh --target T --compiler NEW --tree W --base B --out N [options]      (run + compare)
       gate_compare.sh --target T --compare-only --base B --out N [--tree W] [options]    (compare two captures)
  --target T         as for gate_baseline.sh
  --compiler NEW     the NEW compiler binary
  --tree W           scratch worktree (gate_tree.sh create), at the commit under test, with the baseline .sams
                     installed as goldens (gate_install_expected.sh). Run mode cleans it first (keeping *.ascomp).
  --base B           baseline directory (gate_baseline.sh)
  --out N            directory for the new capture and the report (must not exist or be empty in run mode;
                     with --compare-only it must already hold an earlier capture)
  --compare-only     do not run anything: compare capture B with the capture already in N (used by --self-test)
  --emulator E, --board-confirmed, --suites "a b", --jobs N      as for gate_baseline.sh (use the same values)
  --ignore-comments  ONLY for the alignment steps (plan 5.4 and 5.5), never for a conversion commit: strips whole-line
                     and trailing assembly comments (and .loh lines on apple_silicon_mac) before comparing assembly
Verdict (exit status): 0 PASS = assembly, diagnostics, output and images byte-identical (output may differ only where
the suite's own harness comparison, scout.multiset/sorted or compare_scout_normalized.sh, accepts it) AND the
harness failure count equals the baseline's; 1 FAIL; 2 setup error. The real tree is never modified.
USAGE
    exit 2
}

target= comp= tree= base= out= emu= suites= jobs= confirmed=0 ignore=0 conly=0
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --compiler) comp=${2:?}; shift 2 ;;
        --tree) tree=${2:?}; shift 2 ;;
        --base) base=${2:?}; shift 2 ;;
        --out) out=${2:?}; shift 2 ;;
        --emulator) emu=${2:?}; shift 2 ;;
        --board-confirmed) confirmed=1; shift ;;
        --suites) suites=${2:?}; shift 2 ;;
        --jobs) jobs=${2:?}; shift 2 ;;
        --ignore-comments) ignore=1; shift ;;
        --compare-only) conly=1; shift ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$base" ] && [ -n "$out" ] || usage
gate_known_target "$target" || gate_die "unknown target $target (one of: $GATE_TARGETS)"
[ -f "$base/meta.txt" ] || gate_die "$base is not a baseline directory (no meta.txt)"
[ "$(gate_meta_get "$base/meta.txt" target)" = "$target" ] || gate_die "baseline is for '$(gate_meta_get "$base/meta.txt" target)', not $target"
base=$(gate_abs "$base")
key=$(gate_key "$target")

if [ "$conly" = 0 ]; then
    [ -n "$comp" ] && [ -n "$tree" ] || usage
    gate_require_target "$target"
    gate_need_exec "$comp" "NEW compiler"; comp=$(gate_abs "$comp")
    tree=$(gate_abs "$tree"); gate_tree_check "$tree"
    if gate_is_raw "$target"; then
        [ -n "$emu" ] || emu=$(gate_meta_get "$base/meta.txt" emulator)
        [ -n "$emu" ] || emu=qemu
        case "$emu" in
            qemu) ;;
            board) [ "$confirmed" = 1 ] || gate_die "a real-board run needs --board-confirmed (announce each board run to Lee first)" ;;
            *) gate_die "--emulator must be qemu or board" ;;
        esac
        [ "$emu" = "$(gate_meta_get "$base/meta.txt" emulator)" ] || gate_warn "emulator differs from the baseline's ($(gate_meta_get "$base/meta.txt" emulator))"
    else
        emu=none
    fi
    if [ -e "$out" ] && [ -n "$(ls -A "$out" 2>/dev/null)" ]; then gate_die "$out exists and is not empty"; fi
    mkdir -p "$out"; out=$(gate_abs "$out")
    gate_lock_acquire "$target" "conversion gate compare"
    gate_tree_clean_keep_goldens "$tree"
    gate_run_trials "$tree" "$target" "$comp" "$emu" "$suites" "$jobs" 1 "$out/run.log"
    rc=$GATE_RUN_RC
    gate_harvest "$tree" "$target" "$out"
    gate_write_meta "$out/meta.txt" "$target" "$comp" "$tree" "$emu" "$suites" "$rc"
else
    [ -d "$out/asm" ] || gate_die "$out has no capture (asm/)"
    out=$(gate_abs "$out")
    [ -z "$tree" ] || tree=$(gate_abs "$tree")
fi

rep=$out/gate_report.$target.txt
: > "$rep"
tmpc=$(mktemp -d "${TMPDIR:-/tmp}/gate_compare.XXXXXX")
gate_at_exit "rm -rf '$tmpc'"

# --- comment stripping for the alignment steps --------------------------------------------------------
gate_comment_sed() {
    local common='/^[[:space:]]*$/d;s/[[:space:]]+$//'
    case "$1" in
        apple_silicon_mac) echo "/^[[:space:]]*(;|\\/\\/)/d;/^[[:space:]]*\\.loh/d;s/[[:space:]]*\\/\\/.*\$//;$common" ;;
        linux_aarch64)     echo "/^[[:space:]]*\\/\\//d;s/[[:space:]]*\\/\\/.*\$//;$common" ;;
        linux_x86_64)      echo "/^[[:space:]]*#/d;s/[[:space:]]+#.*\$//;$common" ;;
        STM32-L476RG_raw)  echo "/^[[:space:]]*(#|@|\\/\\/)/d;$common" ;;
        ESP32-S3_raw)      echo "/^[[:space:]]*(#|;)/d;$common" ;;
    esac
}
gate_strip_tree() {   # <in dir> <out dir>
    local f s; s=$(gate_comment_sed "$target")
    (cd "$1" && find . -type f | sed 's|^\./||') | while IFS= read -r f; do
        mkdir -p "$2/$(dirname "$f")"
        sed -E "$s" "$1/$f" > "$2/$f"
    done
}

GATE_TREE=$tree GATE_KEY=$key
# Run output: bytes may differ where the suite's own harness comparison accepts the difference.
gate_sout_filter() {
    local rel=${1#./} a=$2 b=$3 suite stem s
    [ -n "${GATE_TREE:-}" ] || return 1
    suite=${rel%%/*}; stem=${rel%.$GATE_KEY.sout}; s=$GATE_TREE/trials/$suite
    if [ -f "$GATE_TREE/trials/$stem.scout.sorted" ] && [ -f "$s/compare_scout_sorted.sh" ]; then
        bash "$s/compare_scout_sorted.sh" "$a" "$b" >/dev/null 2>&1
    elif [ -f "$GATE_TREE/trials/$stem.scout.multiset" ] && [ -f "$s/compare_scout_multiset.sh" ]; then
        bash "$s/compare_scout_multiset.sh" "$a" "$b" >/dev/null 2>&1
    elif [ -f "$s/compare_scout_normalized.sh" ]; then
        bash "$s/compare_scout_normalized.sh" "$a" "$b" >/dev/null 2>&1
    else
        return 1
    fi
}

{
    echo "conversion gate report: target $target"
    echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "baseline: $base"
    echo "  compiler $(gate_meta_get "$base/meta.txt" compiler)"
    echo "  sha256   $(gate_meta_get "$base/meta.txt" compiler_sha256)"
    echo "  commit   $(gate_meta_get "$base/meta.txt" tree_commit)  suites '$(gate_meta_get "$base/meta.txt" suites)'"
    echo "new: $out"
    echo "  compiler $(gate_meta_get "$out/meta.txt" compiler)"
    echo "  sha256   $(gate_meta_get "$out/meta.txt" compiler_sha256)"
    echo "  commit   $(gate_meta_get "$out/meta.txt" tree_commit)  suites '$(gate_meta_get "$out/meta.txt" suites)'"
    [ "$(gate_meta_get "$base/meta.txt" compiler_sha256)" != "$(gate_meta_get "$out/meta.txt" compiler_sha256)" ] \
        || echo "note: OLD and NEW are the same compiler binary (a self-test comparison)"
    [ "$(gate_meta_get "$base/meta.txt" suites)" = "$(gate_meta_get "$out/meta.txt" suites)" ] \
        || echo "WARNING: the two runs used different suite lists"
    [ "$ignore" = 0 ] || echo "MODE: --ignore-comments (alignment steps only; not valid for a conversion commit)"
    echo
} >> "$rep"

failed=0
if [ "$ignore" = 1 ]; then
    gate_strip_tree "$base/asm" "$tmpc/asm_a"; gate_strip_tree "$out/asm" "$tmpc/asm_b"
    gate_cmp_dirs "$tmpc/asm_a" "$tmpc/asm_b" "assembly (.sams, comments stripped)" "$rep"
else
    gate_cmp_dirs "$base/asm" "$out/asm" "assembly (.sams)" "$rep"
fi
[ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
gate_cmp_dirs "$base/diag" "$out/diag" "diagnostics (.cur_fail)" "$rep"
[ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
gate_cmp_dirs "$base/out" "$out/out" "run output (.$key.sout)" "$rep" gate_sout_filter
[ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
gate_has_files() { [ -d "$1" ] && [ -n "$(ls -A "$1" 2>/dev/null)" ]; }
if gate_has_files "$base/img" || gate_has_files "$out/img"; then
    gate_cmp_dirs "$base/img" "$out/img" "board images (.bin)" "$rep"
    [ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ] || failed=1
fi

bc=$(gate_report_counts "$base/report/.integrate_report.$key"); nc=$(gate_report_counts "$out/report/.integrate_report.$key")
{
    echo "== harness reports (pass fail): baseline $bc, new $nc"
    echo "   (the new run also compared .sams with the installed goldens by the harness's diff -Bw)"
} >> "$rep"
[ "${bc#* }" = "${nc#* }" ] || { failed=1; echo "-- harness failure count differs from the baseline's" >> "$rep"; }
case "$nc" in '? ?') failed=1; echo "-- the new run produced no readable report; see $out/run.log" >> "$rep" ;; esac

if [ "$failed" = 0 ]; then verdict="RESULT: PASS"; [ "$ignore" = 0 ] || verdict="$verdict (comments ignored: alignment step only)"
else verdict="RESULT: FAIL"; fi
{ echo; echo "$verdict"; } >> "$rep"
cat "$rep"
echo "gate: report written to $rep"
[ "$failed" = 0 ]
