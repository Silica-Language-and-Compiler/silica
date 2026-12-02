#!/usr/bin/env bash
# Copyright 2026 Lee Scott Barney
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# The pool of boards of one board trial run that uses several boards (see README.md in this directory,
# "Several boards"). Called by board_root.mk for every suite; not meant to be run by hand.
#
#   board_pool.sh acquire <run-dir> <suite>        wait for this suite's turn and a free board; print shell
#                                                  assignments (BOARD_PORT, BOARD_ID, BOARD_RT_CACHE,
#                                                  BOARD_LOCK_FILE, BOARD_LOST_FILE); exit 1 when no board is left
#   board_pool.sh release <run-dir> <suite> <id>   record the suite's board and elapsed time; free the board
#                                                  unless it was lost during the suite (a lost board takes no more suites)
#   board_pool.sh report  <run-dir>                print the "boards:" section of the merged report
#   board_pool.sh times   <run-dir> <times-file>   merge this run's suite times into <times-file> (suite<TAB>seconds)
#
# <run-dir> is trials/.target/<target>/. Its files (all written by trial_target.sh or this script):
#   .boards         one line per usable board: <id><TAB><port>
#   .board_order    the suites, in the order they are handed out (longest first when a previous run's times exist)
#   .board/<id>/    this board's own files: busy (a directory while a suite owns the board), lost (the reason, once
#                   the board stopped answering), lock (board_suite.sh's run lock), rt/ (its runtime cache)
#   .claimed/       one file per suite that has been handed a board (or refused one)
#   .board_assign   suite, board id, start, end, seconds, status (ok | lost), tab separated
#
# The queue: make starts the suites in .board_order and any number of them may be waiting here; a suite takes a
# board only when every earlier suite has taken one (a ticket), so the order of the queue is the order of the work.
# A suite is never split: all its trials run on the board it took here. A board whose suite ends with the board
# lost keeps its busy mark, takes nothing more, and the other boards carry on with the queue; that suite is
# reported as failed exactly as a single-board run reports it. When no board is left a waiting suite fails at once.

set -u
cmd=${1:-}
dir=${2:-}
[ -n "$cmd" ] && [ -d "$dir" ] || { echo "usage: board_pool.sh acquire|release|report|times <run-dir> ..." >&2; exit 2; }
dir=${dir%/}

fmt_secs() {
    local s=$1
    if [ "$s" -ge 3600 ]; then printf '%dh %02dm %02ds' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
    elif [ "$s" -ge 60 ]; then printf '%dm %02ds' $((s / 60)) $((s % 60))
    else printf '%ds' "$s"; fi
}

case "$cmd" in
acquire)
    suite=${3:?suite}
    mkdir -p "$dir/.claimed"
    idx=$(awk -v s="$suite" '$0 == s { print NR - 1; exit }' "$dir/.board_order" 2>/dev/null)
    idx=${idx:-0}
    while :; do
        n=$(find "$dir/.claimed" -type f | wc -l | tr -d ' ')
        if [ "$n" -lt "$idx" ]; then sleep 0.2; continue; fi
        live=0
        while IFS='	' read -r id port; do
            [ -n "$id" ] || continue
            [ -f "$dir/.board/$id/lost" ] && continue
            live=$((live + 1))
            if mkdir "$dir/.board/$id/busy" 2>/dev/null; then
                : > "$dir/.claimed/$suite"
                date +%s > "$dir/.board/$id/start"
                printf "BOARD_PORT='%s'; BOARD_ID='%s'; BOARD_RT_CACHE='%s'; BOARD_LOCK_FILE='%s'; BOARD_LOST_FILE='%s'\n" \
                    "$port" "$id" "$dir/.board/$id/rt" "$dir/.board/$id/lock" "$dir/.board/$id/lost"
                exit 0
            fi
        done < "$dir/.boards"
        if [ "$live" -eq 0 ]; then
            : > "$dir/.claimed/$suite"
            why=$(while IFS='	' read -r id port; do [ -f "$dir/.board/$id/lost" ] && printf '%s: %s; ' "$id" "$(cat "$dir/.board/$id/lost")"; done < "$dir/.boards")
            printf 'every board was lost during the run (%s)\n' "${why%; }"
            exit 1
        fi
        sleep 0.3
    done
    ;;
release)
    suite=${3:?suite}; id=${4:?board id}
    end=$(date +%s)
    start=$(cat "$dir/.board/$id/start" 2>/dev/null || echo "$end")
    status=ok; [ -f "$dir/.board/$id/lost" ] && status=lost
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$suite" "$id" "$start" "$end" "$((end - start))" "$status" >> "$dir/.board_assign"
    [ "$status" = ok ] && rmdir "$dir/.board/$id/busy" 2>/dev/null
    exit 0
    ;;
report)
    [ -s "$dir/.board_assign" ] || exit 0
    nb=$(grep -c . "$dir/.boards" 2>/dev/null || echo 0)
    printf 'boards: %s used; every suite ran whole on one board, one suite at a time per board\n' "$nb"
    first=$(sort -n -k3,3 "$dir/.board_assign" | head -1 | cut -f3)
    last=$(sort -n -k4,4 "$dir/.board_assign" | tail -1 | cut -f4)
    while IFS='	' read -r id port; do
        [ -n "$id" ] || continue
        cnt=$(awk -F'\t' -v b="$id" '$2 == b { n++ } END { print n + 0 }' "$dir/.board_assign")
        tot=$(awk -F'\t' -v b="$id" '$2 == b { t += $5 } END { print t + 0 }' "$dir/.board_assign")
        note=""; [ -f "$dir/.board/$id/lost" ] && note="  [board lost: $(cat "$dir/.board/$id/lost")]"
        printf '  %s (%s): %s suites, %s on the board%s\n' "$id" "$port" "$cnt" "$(fmt_secs "$tot")" "$note"
        awk -F'\t' -v b="$id" '$2 == b { print $5 "\t" $1 "\t" $6 }' "$dir/.board_assign" | sort -rn | \
            while IFS='	' read -r secs s st; do
                printf '      %-46s %s%s\n' "$s" "$(fmt_secs "$secs")" "$([ "$st" = lost ] && echo '  (board lost)')"
            done
    done < "$dir/.boards"
    printf '  wall clock from the first suite to the last: %s\n' "$(fmt_secs $((last - first)))"
    exit 0
    ;;
times)
    f=${3:?times file}
    [ -s "$dir/.board_assign" ] || exit 0
    tmp="$f.new.$$"
    { awk -F'\t' '$6 == "ok" { print $1 "\t" $5 }' "$dir/.board_assign"
      [ -f "$f" ] && cat "$f"; } | awk -F'\t' '!seen[$1]++' > "$tmp" && mv "$tmp" "$f"
    exit 0
    ;;
*) echo "board_pool.sh: unknown command $cmd" >&2; exit 2 ;;
esac
