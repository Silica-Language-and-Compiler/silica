#!/bin/sh
# Runs the benchmark (builds first when build/ has no program) and prints the TSV table and summary
# on stdout; progress goes to stderr.
#   ./run.sh
# Environment: ZB_CPU (core to pin to), ZB_REPEATS (default 7), ZB_COLD_MIB (default 256),
# ZB_SIZES (comma/space-separated byte counts, multiples of 64, replacing the default size list).
. "$(dirname "$0")/lib.sh"
[ -x "$OUT" ] || "$APP/build.sh" || exit $?
exec "$OUT"
