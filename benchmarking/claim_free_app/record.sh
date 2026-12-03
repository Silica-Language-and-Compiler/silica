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
# Unique name: a second run in the same UTC second gets _2, _3, ... before .txt.
base="data/${stamp}_${TARGET}_claim_free"
file="$base.txt"
n=2
while [ -e "$file" ]; do file="${base}_$n.txt"; n=$((n + 1)); done
# SILICA_GIT_REV ("<sha> on <branch>") overrides git, for hosts whose tree is a copy or a stale checkout.
if [ -n "${SILICA_GIT_REV:-}" ]; then
    git="$SILICA_GIT_REV"
elif rev=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null) && br=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null); then
    git="$rev on $br"
else
    git="unknown (not a git checkout)"
fi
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
