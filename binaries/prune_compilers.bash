#!/usr/bin/env bash
# Delete old numbered compilers from binaries/ so it stops growing by one file per publish.
#
#   prune_compilers.bash [--dry-run] [--only <kind-platform>] [--keep-file <name>]...
#
# Files are grouped by what follows the number: silica-NNNNNN-<rest>. Each group is one
# kind+platform (seed-macos-applesilicon, linux-aarch64, ESP32_S3_raw-macos-applesilicon, ...).
# In every group the newest SILICA_KEEP_COMPILERS files are kept (default 2; a LOWER number is
# newer), plus every file any symlink in binaries/ points at, plus each --keep-file.
# --only limits pruning to one group (the part after the number, e.g. linux-aarch64).
# Never touched: other groups, silica-gen1/gen2, TRIAL_BUILD_*, scripts, links, and names with
# a dot (archived variants such as ...smoke-aug6). Removal is `git rm` for a tracked file
# in a git work tree, otherwise rm. Every removed file is printed.

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEEP="${SILICA_KEEP_COMPILERS:-2}"
[[ "$KEEP" =~ ^[0-9]+$ ]] || { echo "prune_compilers: SILICA_KEEP_COMPILERS must be a number" >&2; exit 1; }
dry=0
only=""
keepfiles=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) dry=1 ;;
        --only) shift; only="${1:?--only needs a group}" ;;
        --keep-file) shift; keepfiles+=("${1:?--keep-file needs a name}") ;;
        *) echo "usage: prune_compilers.bash [--dry-run] [--only <group>] [--keep-file <name>]..." >&2; exit 1 ;;
    esac
    shift
done

cd "$DIR"
protected=$'\n'
for l in *; do
    [[ -L "$l" ]] && protected+="$(basename "$(readlink "$l")")"$'\n'
done
for k in ${keepfiles[@]+"${keepfiles[@]}"}; do protected+="$k"$'\n'; done

in_git=0
git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 && in_git=1

removed=0
prev_rest=""
seen=0
# Sorted by group then number ascending, so within a group the newest come first.
while IFS= read -r f; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    rest="${f#silica-??????-}"
    if [[ "$rest" != "$prev_rest" ]]; then prev_rest="$rest"; seen=0; fi
    [[ -z "$only" || "$rest" == "$only" ]] || continue
    seen=$((seen + 1))
    (( seen > KEEP )) || continue
    [[ "$protected" != *$'\n'"$f"$'\n'* ]] || continue
    if (( dry )); then
        echo "would remove binaries/$f"
    elif (( in_git )) && git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
        git rm -q -f -- "$f"; echo "removed binaries/$f"
    else
        rm -f -- "$f"; echo "removed binaries/$f"
    fi
    removed=$((removed + 1))
done < <(ls -1 | grep -E '^silica-[0-9]{6}-[A-Za-z0-9_-]+$' | awk '{ r=substr($0,15); print r "\t" $0 }' | LC_ALL=C sort | cut -f2)

echo "prune_compilers: $removed old compiler(s) $( ((dry)) && echo 'would be ')removed (keeping newest $KEEP per kind+platform and all link targets)"
