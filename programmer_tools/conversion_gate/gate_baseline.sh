#!/usr/bin/env bash
# Baseline run: run the whole trial tree (or some suites) in a scratch worktree with the OLD compiler and
# capture every .sams, .cur_fail, run output (.sout) and (board targets) image into a baseline directory.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_baseline.sh --target T --compiler OLD --tree W --out B [options]
  --target T       STM32-L476RG_raw | ESP32-S3_raw | apple_silicon_mac | linux_aarch64 | linux_x86_64
                   (a hosted target must be this machine's own)
  --compiler OLD   absolute or relative path of the OLD compiler binary (hosted: the host compiler; raw: the cross compiler)
  --tree W         a scratch worktree made by gate_tree.sh create (refused otherwise)
  --out B          baseline directory to write (must not exist, or be empty)
  --emulator E     raw targets only: qemu (default) or board (a real board; needs --board-confirmed)
  --board-confirmed  you announced the board run to Lee and he agreed
  --suites "a b"   limit to these suites (TRIAL_SUITES); default every suite
  --jobs N         JOBS for make (hosted nix: leave unset, -j8 hits the pid limit)
Runs: hosted   make -C W/trials integrate TRIAL_TARGET=host SILICA_TARGET_PROMPT=0 SILICA_COMPILER=OLD
      raw      [SILICA_BOARD_EMULATOR=qemu] make -C W/trials integrate TRIAL_TARGET=T SILICA_COMPILER=OLD BOARD_SILICA_COMPILER=OLD
Refuses to start while the target's trial lock is held (here or in the main checkout). Never touches binaries/.
Exit status: 0 when the run was captured (the harness may still have failures; they are recorded), 2 on a setup error.
USAGE
    exit 2
}

target= comp= tree= out= emu= suites= jobs= confirmed=0
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --compiler) comp=${2:?}; shift 2 ;;
        --tree) tree=${2:?}; shift 2 ;;
        --out) out=${2:?}; shift 2 ;;
        --emulator) emu=${2:?}; shift 2 ;;
        --board-confirmed) confirmed=1; shift ;;
        --suites) suites=${2:?}; shift 2 ;;
        --jobs) jobs=${2:?}; shift 2 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$comp" ] && [ -n "$tree" ] && [ -n "$out" ] || usage
gate_require_target "$target"
gate_need_exec "$comp" "OLD compiler"; comp=$(gate_abs "$comp")
[ -d "$tree" ] || gate_die "no such tree $tree"; tree=$(gate_abs "$tree")
gate_tree_check "$tree"
if gate_is_raw "$target"; then
    [ -n "$emu" ] || emu=qemu
    case "$emu" in
        qemu) ;;
        board) [ "$confirmed" = 1 ] || gate_die "a real-board run needs --board-confirmed (announce each board run to Lee first)" ;;
        *) gate_die "--emulator must be qemu or board" ;;
    esac
else
    emu=none
fi
if [ -e "$out" ] && [ -n "$(ls -A "$out" 2>/dev/null)" ]; then gate_die "$out exists and is not empty"; fi
mkdir -p "$out"; out=$(gate_abs "$out")

gate_lock_acquire "$target" "conversion gate baseline"
git -C "$tree" clean -fdxq
gate_run_trials "$tree" "$target" "$comp" "$emu" "$suites" "$jobs" 0 "$out/run.log"
rc=$GATE_RUN_RC
gate_harvest "$tree" "$target" "$out"
gate_write_meta "$out/meta.txt" "$target" "$comp" "$tree" "$emu" "$suites" "$rc"

key=$(gate_key "$target")
cnt=$(gate_report_counts "$out/report/.integrate_report.$key")
printf 'gate: baseline captured in %s\n' "$out"
printf 'gate:   assembly files %s, diagnostics %s, outputs %s, images %s\n' \
    "$(find "$out/asm" -type f | wc -l | tr -d ' ')" "$(find "$out/diag" -type f | wc -l | tr -d ' ')" \
    "$(find "$out/out" -type f | wc -l | tr -d ' ')" "$(find "$out/img" -type f | wc -l | tr -d ' ')"
printf 'gate:   harness report (pass fail): %s\n' "$cnt"
[ -f "$out/report/.integrate_report.$key" ] || gate_warn "no .integrate_report.$key was produced; read $out/run.log"
[ "$(find "$out/asm" -type f | wc -l | tr -d ' ')" -gt 0 ] || gate_warn "no .sams captured; the baseline is useless. Read $out/run.log"
