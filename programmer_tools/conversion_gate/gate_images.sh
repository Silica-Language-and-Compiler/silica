#!/usr/bin/env bash
# Compare the board images two runs built (raw binary, objcopy -O binary as build_image.sh writes <name>.bin), so
# paths and debug data in the .elf cannot hide or fake a difference. For steps that move or split board runtime .S
# files (plan 5.2 item 2.5).
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_images.sh --target T --base B --new N [--report FILE]
  --base B   baseline capture (gate_baseline.sh)   --new N   new capture (gate_compare.sh)
Compares B/img with N/img byte for byte: every program trial's .bin (one per trial, named <suite>/<stem>.bin).
gate_compare.sh already runs the same comparison as part of its verdict whenever the captures hold images; this
script exists to run it alone on two existing captures and to print one line per differing image.
NOT PROVIDED: a rebuild-only loop (build every image with the old and new runtime layout without running the
trials). The images come from a harness run; a switch in board_suite.sh would be needed to build without running.
Exit status: 0 identical, 1 differences or no images, 2 setup error. Raw targets only.
USAGE
    exit 2
}
target= base= new= rep=
while [ $# -gt 0 ]; do
    case "$1" in
        --target) target=${2:?}; shift 2 ;;
        --base) base=${2:?}; shift 2 ;;
        --new) new=${2:?}; shift 2 ;;
        --report) rep=${2:?}; shift 2 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
[ -n "$target" ] && [ -n "$base" ] && [ -n "$new" ] || usage
gate_is_raw "$target" || gate_die "images are compared for the raw board targets only"
[ -d "$base/img" ] && [ -d "$new/img" ] || gate_die "both captures need an img/ directory"
[ -n "$rep" ] || rep=$(mktemp "${TMPDIR:-/tmp}/gate_images.XXXXXX")
: > "$rep"
gate_cmp_dirs "$base/img" "$new/img" "board images (.bin)" "$rep"
cat "$rep"
n=$((GATE_ID + GATE_DIFF))
if [ "$n" -eq 0 ]; then echo "RESULT: FAIL (no images in common: nothing was compared)"; exit 1; fi
if [ $((GATE_DIFF + GATE_MISS + GATE_EXTRA)) -eq 0 ]; then echo "RESULT: PASS ($n images identical)"; else echo "RESULT: FAIL"; exit 1; fi
