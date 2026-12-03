#!/bin/sh
# Builds if needed, runs the benchmark and records the run in data/<UTC>_<target>_claim_free.txt.
#   ./record.sh <target> [note]
# The file starts with a header (date, git commit and branch plus the note, compiler and its md5,
# run exit status) followed by the console output. The environment variables of build.sh and
# run.sh apply.
. "$(dirname "$0")/lib.sh"
[ $# -ge 1 ] || { echo "usage: record.sh <target> [note]" >&2; exit 2; }
NOTE="${2:-}"
cd "$APP"
[ -f "$OUT" ] || "$APP/build.sh" "$TARGET" || exit $?
# The compiler file behind any chain of links.
real="$COMPILER"
while [ -L "$real" ]; do
    l=$(readlink "$real")
    case "$l" in /*) real="$l" ;; *) real="$(dirname "$real")/$l" ;; esac
done
if command -v md5sum >/dev/null 2>&1; then sum=$(md5sum "$real" | cut -d' ' -f1); else sum=$(md5 -q "$real"); fi
case "$TARGET" in
    ESP32-S3_raw) title="ESP32-S3" ;;
    STM32-L476RG_raw) title="NUCLEO-L476RG" ;;
    *) title="$TARGET" ;;
esac
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
status=0
"$APP/run.sh" "$TARGET" > "$tmp" 2>&1 || status=$?
stamp=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p data
file="data/${stamp}_${TARGET}_claim_free.txt"
git="$(git -C "$REPO" rev-parse --short HEAD) on $(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
[ -z "$NOTE" ] || git="$git ($NOTE)"
{
    echo "# claim_free on $title"
    echo "# date (UTC): $(date -u)"
    echo "# git: $git"
    echo "# compiler: $(basename "$real") md5 $sum"
    echo "# run exit status: $status"
    cat "$tmp"
} > "$file"
cat "$file"
echo "recorded $APP/$file" >&2
exit $status
