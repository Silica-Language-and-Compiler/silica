#!/bin/sh
# Runs the claim_free_cold benchmark for one hosted target and prints its console output (builds
# first when build/<target>/ has no program).
#   ./run.sh <target>
# Exit status: the program's (0 when every checksum was right).
. "$(dirname "$0")/lib.sh"
cd "$APP"
[ -f "$OUT" ] || "$APP/build.sh" "$TARGET" || exit $?
exec "$OUT"
