#!/usr/bin/env bash
# Write each baseline .sams as that trial's assembly golden in the SCRATCH worktree only, so the harness's own
# TRIAL_CHECK_ASCOMP=1 comparison checks the new compiler against the old one (design section 14).
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_install_expected.sh --target T --from B --tree W
  --from B   a baseline directory made by gate_baseline.sh (its asm/ is read)
  --tree W   a scratch worktree made by gate_tree.sh create (refused otherwise). Its trials/ gets
             <stem>.ascomp (apple_silicon_mac), <stem>.<golden name>.ascomp (every other target:
             st_nucleo, esp32_s3, linux_aarch64, linux_x86_64) copied from the baseline .sams.
__silica_runtime.sams is not installed (every trial makefile skips it); the byte comparison still covers it.
The real tree's goldens are never touched. Run after the tree was reset to the commit under test.
USAGE
    exit 2
}
target= from= tree=
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --from) from=${2:?}; shift 2 ;;
        --tree) tree=${2:?}; shift 2 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$from" ] && [ -n "$tree" ] || usage
gate_known_target "$target" || gate_die "unknown target $target"
[ -d "$from/asm" ] || gate_die "$from has no asm/ (not a baseline directory)"
[ "$(gate_meta_get "$from/meta.txt" target)" = "$target" ] || gate_die "baseline $from is for target '$(gate_meta_get "$from/meta.txt" target)', not $target"
tree=$(gate_abs "$tree"); gate_tree_check "$tree"
ext=$(gate_golden_ext "$target" "$tree")
n=0 over=0 new=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$(basename "$f")" in __silica_runtime.sams) continue ;; esac
    g=$tree/trials/${f%.sams}$ext
    if [ -f "$g" ]; then over=$((over + 1)); else new=$((new + 1)); fi
    mkdir -p "$(dirname "$g")"
    cp "$from/asm/$f" "$g"
    n=$((n + 1))
done < <(cd "$from/asm" && find . -type f -name '*.sams' | sed 's|^\./||' | LC_ALL=C sort)
gate_info "installed $n goldens ($ext) in $tree/trials: $over replaced an existing golden, $new are new"
