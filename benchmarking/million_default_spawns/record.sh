#!/bin/sh
# Runs run.sh and appends the rows to data/<host>.tsv, each with the run's context columns.
#   ./record.sh "<note>"
# Context columns put in front of run.sh's: date_utc host hostname cpu page_size ram_mb compiler_md5 git note.
# The compiler md5 is the one build.sh recorded. The file gets a header when it is new. Standard output
# shows the rows; the recorded path goes to standard error.
. "$(dirname "$0")/lib.sh"
NOTE="${1:-}"
[ -f "$BUILD/compiler.md5" ] || { echo "nothing built for $HOST (run build.sh <compiler>)" >&2; exit 2; }
sum=$(cat "$BUILD/compiler.md5")
if [ "$IS_LINUX" = 1 ]; then
    cpu=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//')
    [ -n "$cpu" ] || cpu=$(lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^ +/,"",$2); print $2; exit}')
    ram=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)
else
    cpu=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
    ram=$(( $(sysctl -n hw.memsize) / 1048576 ))
fi
page=$(getconf PAGESIZE)
if [ -n "${SILICA_GIT_REV:-}" ]; then git="$SILICA_GIT_REV"
elif rev=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null) && br=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null); then git="$rev on $br"
else git="unknown"; fi
date=$(date -u +%Y-%m-%dT%H:%M:%SZ)
mkdir -p "$APP/data"
f="$APP/data/$HOST.tsv"
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
"$APP/run.sh" > "$tmp" || { echo "run.sh failed" >&2; exit 1; }
if [ ! -s "$f" ]; then
    printf 'date_utc\thost\thostname\tcpu\tpage_size\tram_mb\tcompiler_md5\tgit\trecord_note\t%s\n' "$(head -n 1 "$tmp")" > "$f"
fi
tail -n +2 "$tmp" | while IFS= read -r row; do
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$date" "$HOST" "$(hostname -s)" "$cpu" "$page" "$ram" "$sum" "$git" "$NOTE" "$row"
done | tee -a "$f"
echo "recorded $f" >&2
