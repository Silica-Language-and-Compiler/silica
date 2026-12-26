#!/bin/sh
# Runs the whole benchmark: generate the programs, compile and link them, time them, derive the table
# and draw the chart. Hosted hosts only (apple_silicon_mac, linux_aarch64, linux_x86_64); run it on the
# machine being measured, with as little else running as you can.
#   ./run.sh              results stay in work/; the commands to publish them are printed at the end
#   ./run.sh --publish    also copies timing.json and table.tsv into data/ and the chart into this directory
#                         (overwrites the published run; without the option nothing in data/ is touched)
# Environment: SILICA_COMPILER (default <repo>/binaries/silica-compiler), ROUNDS (runs per program,
# default 11), WORK (work directory, default <this directory>/work, not committed).
# Output: $WORK/timing.json (raw), $WORK/table.tsv (derived), $WORK/fast_map_vs_map.svg, and the Markdown
# table on standard output. Peak memory of the largest program is about 3.5 GB (see README.md).
set -e
APP=$(cd "$(dirname "$0")" && pwd)
PUBLISH=no
case "${1:-}" in
    --publish) PUBLISH=yes ;;
    "") ;;
    *) echo "usage: run.sh [--publish]" >&2; exit 2 ;;
esac
WORK="${WORK:-$APP/work}"
ROUNDS="${ROUNDS:-$(python3 -c "import sys; sys.path.insert(0, '$APP'); import params; print(params.DEFAULT_ROUNDS)")}"
mkdir -p "$WORK"
# Set a: no-mapping baseline, fast_map and map (short, for the identical-results check).
# Set b: fast_map and map repeated many times (fastlong, maplong; factors per element type in params.py).
python3 "$APP/gen.py" "$WORK/a" base,fast,map
python3 "$APP/gen.py" "$WORK/b" fastlong,maplong
"$APP/build.sh" "$WORK/a"
"$APP/build.sh" "$WORK/b"
python3 "$APP/timeit.py" "$WORK/timing.json" "$ROUNDS" "$WORK/a" "$WORK/b"
# analyze.py exits 0 when it refuses some rows (it prints warnings); non-zero means differing results.
python3 "$APP/analyze.py" "$WORK/timing.json" "$WORK/table.tsv" "$WORK"
# The chart needs numbers in its five rows; it fails if analyze.py refused one of them.
python3 "$APP/chart.py" "$WORK/table.tsv" "$WORK/fast_map_vs_map.svg" || echo "chart not drawn (see above)" >&2
if [ "$PUBLISH" = yes ]; then
    cp "$WORK/timing.json" "$WORK/table.tsv" "$APP/data/"
    [ -f "$WORK/fast_map_vs_map.svg" ] && cp "$WORK/fast_map_vs_map.svg" "$APP/"
    echo "published into $APP/data/ and $APP/"
else
    echo
    echo "Nothing in data/ was changed. To keep this run:"
    echo "  cp '$WORK/timing.json' '$WORK/table.tsv' '$APP/data/'"
    echo "  cp '$WORK/fast_map_vs_map.svg' '$APP/'"
fi
