#!/bin/sh
# Runs every built program at every size REPEATS times (default 5) and prints one tab-separated row per
# run on standard output (first line is the header); progress goes to standard error.
#   ./run.sh
# Environment: PROGRAMS, SIZES, REPEATS, RUN_TIMEOUT (seconds per run, default 600).
# Columns: program n run exit wall_s user_s sys_s max_rss_mb spawn_ms confirm_ms startup_exit_s
#          maps_peak max_map_count note
#   wall_s/user_s/sys_s/max_rss_mb  from /usr/bin/time -l (macOS) or -v (Linux): the whole process
#   spawn_ms     T_SPAWN_DONE - T_FIRST_SPAWN: first spawner message until the last spawn returned
#   confirm_ms   T_ALL_CONFIRMED - T_FIRST_SPAWN: until every actor has been heard from
#   startup_exit_s  wall_s - confirm_ms: process start, exit and everything outside the timed span
#   maps_peak    Linux: highest line count of /proc/<pid>/maps seen by a 20 ms sampler (a lower bound);
#                max_map_count is /proc/sys/vm/max_map_count. "-" on macOS.
#   note         first line of standard error when the run failed, else "-"
. "$(dirname "$0")/lib.sh"
TMO="${RUN_TIMEOUT:-600}"
if [ "$IS_LINUX" = 1 ]; then MMC=$(cat /proc/sys/vm/max_map_count); else MMC=-; fi
TO=""; command -v timeout >/dev/null 2>&1 && TO="timeout $TMO"
printf 'program\tn\trun\texit\twall_s\tuser_s\tsys_s\tmax_rss_mb\tspawn_ms\tconfirm_ms\tstartup_exit_s\tmaps_peak\tmax_map_count\tnote\n'
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for p in $PROGRAMS; do
  for n in $SIZES; do
    exe="$BUILD/${p}_$n/prog"
    [ -x "$exe" ] || { echo "$exe not built (run build.sh)" >&2; exit 2; }
    i=1
    while [ "$i" -le "$REPEATS" ]; do
        echo "run $p n=$n $i/$REPEATS" >&2
        rm -f "$W/peak" "$W/out" "$W/err" "$W/time"
        if [ "$IS_LINUX" = 1 ]; then
            # The sampler finds the program by its command line ("./prog", started in the run directory
            # by the subshell below) and its working directory, and records its peak map count.
            rdir=$(cd "$BUILD/${p}_$n" && pwd -P)
            ( echo 0 > "$W/peak"; best=0
              while [ ! -e "$W/done" ]; do
                  for pid in $(pgrep -f '^\./prog$' 2>/dev/null); do
                      [ "$(readlink /proc/$pid/cwd 2>/dev/null)" = "$rdir" ] || continue
                      c=$(wc -l < /proc/$pid/maps 2>/dev/null) || continue
                      [ -n "$c" ] && [ "$c" -gt "$best" ] && { best=$c; echo $best > "$W/peak"; }
                  done
                  sleep 0.02
              done ) &
            samp=$!
            ( cd "$BUILD/${p}_$n" && exec /usr/bin/time -v -o "$W/time" $TO ./prog ) > "$W/out" 2> "$W/err"
            ec=$?
            touch "$W/done"; wait $samp 2>/dev/null; rm -f "$W/done"
            peak=$(cat "$W/peak")
            wall=$(awk -F': ' '/Elapsed \(wall clock\)/ {n=split($2,a,":"); s=0; for(k=1;k<=n;k++) s=s*60+a[k]; print s}' "$W/time")
            user=$(awk -F': ' '/User time/ {print $2}' "$W/time")
            sys=$(awk -F': ' '/System time/ {print $2}' "$W/time")
            rss=$(awk -F': ' '/Maximum resident set size/ {printf "%.1f", $2/1024}' "$W/time")
        else
            peak=-
            ( cd "$BUILD/${p}_$n" && exec /usr/bin/time -l -o "$W/time" $TO ./prog ) > "$W/out" 2> "$W/err"
            ec=$?
            wall=$(awk '/ real / {print $1}' "$W/time")
            user=$(awk '/ real / {print $3}' "$W/time")
            sys=$(awk '/ real / {print $5}' "$W/time")
            rss=$(awk '/maximum resident set size/ {printf "%.1f", $1/1048576}' "$W/time")
        fi
        t0=$(awk '/^T_FIRST_SPAWN/ {print $2}' "$W/out"); t1=$(awk '/^T_SPAWN_DONE/ {print $2}' "$W/out")
        t2=$(awk '/^T_ALL_CONFIRMED/ {print $2}' "$W/out")
        alive=$(awk '/ actors alive$/ {print $1}' "$W/out")
        if [ -n "$t0" ] && [ -n "$t1" ]; then sp=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.1f",(b-a)/1e6}'); else sp=-; fi
        if [ -n "$t0" ] && [ -n "$t2" ]; then
            cf=$(awk -v a="$t0" -v b="$t2" 'BEGIN{printf "%.1f",(b-a)/1e6}')
            se=$(awk -v w="${wall:-0}" -v c="$cf" 'BEGIN{printf "%.2f", w-c/1000}')
        else cf=-; se=-; fi
        note=-
        if [ "$ec" -ne 0 ] || [ "$alive" != "$n" ]; then
            note="exit $ec alive=${alive:-none}: $(head -n 1 "$W/err" | tr '\t' ' ' | cut -c1-200)"
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$p" "$n" "$i" "$ec" "${wall:--}" "${user:--}" "${sys:--}" "${rss:--}" "$sp" "$cf" "$se" "$peak" "$MMC" "$note"
        i=$((i + 1))
    done
  done
done
