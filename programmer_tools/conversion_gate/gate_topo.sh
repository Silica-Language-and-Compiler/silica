#!/usr/bin/env bash
# Membership check: no build, no compiler. For all five targets, records the compile units (basename, path, sha256)
# and the topological order that compiler/src/topo_silica_config.sh gives, and compares two recordings.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
    cat >&2 <<'USAGE'
usage: gate_topo.sh record --out DIR [--tree W] [--targets "T1 T2 ..."]
       gate_topo.sh compare --before DIR --after DIR [--moves] [--targets "..."]
record   for each target writes DIR/<T>.units.tsv (basename, path, sha256: sorted by basename then path),
         DIR/<T>.order.txt (the ordered unit paths) and DIR/<T>.order_names.txt (the ordered basenames). Default tree:
         the repository these scripts are in; --tree may name any checkout or scratch worktree. Default targets: all five.
compare  without --moves: units and order must be identical, paths included (use before and after a build-system change).
         with --moves: the same basenames with the same content hashes, and the same order of basenames; paths may
         differ (use before and after a pure git mv).
topo_silica_config.sh itself rejects duplicate module basenames, so basename is a unique key. Only .silica units are
covered; runtime .S/.ld files are covered by gate_images.sh.
Exit status: 0 identical, 1 differences, 2 setup error.
USAGE
    exit 2
}
[ $# -ge 1 ] || usage
mode=$1; shift
tree=$SELF_REPO out= before= after= moves=0 targets=$GATE_TARGETS
while [ $# -gt 0 ]; do
    case "$1" in
        --out) out=${2:?}; shift 2 ;;
        --tree) tree=${2:?}; shift 2 ;;
        --before) before=${2:?}; shift 2 ;;
        --after) after=${2:?}; shift 2 ;;
        --moves) moves=1; shift ;;
        --targets) targets=${2:?}; shift 2 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
for t in $targets; do gate_known_target "$t" || gate_die "unknown target $t"; done

case "$mode" in
record)
    [ -n "$out" ] || usage
    topo=$tree/compiler/src/topo_silica_config.sh
    [ -f "$topo" ] || gate_die "no $topo"
    mkdir -p "$out"
    for t in $targets; do
        src=$tree/compiler/src
        bash "$topo" --list-units "$t" > "$out/$t.units.raw"
        bash "$topo" "$t" > "$out/$t.order.txt"
        : > "$out/$t.units.tsv"
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            if [ -f "$src/$p" ]; then f=$src/$p; elif [ -f "$p" ]; then f=$p; else gate_die "$t: unit $p not found under $src"; fi
            printf '%s\t%s\t%s\n' "$(basename "$p")" "$p" "$(gate_sha256 "$f")" >> "$out/$t.units.tsv"
        done < "$out/$t.units.raw"
        LC_ALL=C sort -o "$out/$t.units.tsv" "$out/$t.units.tsv"
        while IFS= read -r p; do [ -n "$p" ] && basename "$p"; done < "$out/$t.order.txt" > "$out/$t.order_names.txt"
        rm -f "$out/$t.units.raw"
        gate_info "$t: $(wc -l < "$out/$t.units.tsv" | tr -d ' ') units recorded"
    done
    ;;
compare)
    [ -n "$before" ] && [ -n "$after" ] || usage
    bad=0
    for t in $targets; do
        [ -f "$before/$t.units.tsv" ] && [ -f "$after/$t.units.tsv" ] || gate_die "$t: missing recording in $before or $after"
        if [ "$moves" = 1 ]; then
            cut -f1,3 "$before/$t.units.tsv" | LC_ALL=C sort > "${TMPDIR:-/tmp}/gate_topo_a.$$"
            cut -f1,3 "$after/$t.units.tsv"  | LC_ALL=C sort > "${TMPDIR:-/tmp}/gate_topo_b.$$"
            orda=$before/$t.order_names.txt; ordb=$after/$t.order_names.txt
        else
            cp "$before/$t.units.tsv" "${TMPDIR:-/tmp}/gate_topo_a.$$"; cp "$after/$t.units.tsv" "${TMPDIR:-/tmp}/gate_topo_b.$$"
            orda=$before/$t.order.txt; ordb=$after/$t.order.txt
        fi
        if cmp -s "${TMPDIR:-/tmp}/gate_topo_a.$$" "${TMPDIR:-/tmp}/gate_topo_b.$$" && cmp -s "$orda" "$ordb"; then
            gate_info "$t: identical ($(wc -l < "$before/$t.units.tsv" | tr -d ' ') units)"
        else
            bad=1
            echo "gate: $t: DIFFERENT"
            diff "${TMPDIR:-/tmp}/gate_topo_a.$$" "${TMPDIR:-/tmp}/gate_topo_b.$$" | head -n 20 || true
            diff "$orda" "$ordb" | head -n 20 || true
        fi
        rm -f "${TMPDIR:-/tmp}/gate_topo_a.$$" "${TMPDIR:-/tmp}/gate_topo_b.$$"
    done
    if [ "$bad" = 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
    ;;
*) usage ;;
esac
