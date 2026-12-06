#!/bin/sh
# Builds if needed, runs the benchmark and records the run in data/<UTC>_linux_x86_64_zeroing_methods.txt.
#   ./record.sh [note]
# The file starts with a header (date, git commit and branch plus the note, run exit status) followed
# by the console output (the program prints the CPU model, features and pinned core itself).
. "$(dirname "$0")/lib.sh"
NOTE="${1:-}"
cd "$APP"
[ -x "$OUT" ] || "$APP/build.sh" || exit $?
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
status=0
"$APP/run.sh" > "$tmp" || status=$?
stamp=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p data
base="data/${stamp}_linux_x86_64_zeroing_methods"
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
    echo "# x86_zeroing_methods on linux_x86_64"
    echo "# date (UTC): $(date -u)"
    echo "# git: $git"
    echo "# run exit status: $status"
    cat "$tmp"
} > "$file"
cat "$file"
echo "recorded $APP/$file" >&2
exit $status
