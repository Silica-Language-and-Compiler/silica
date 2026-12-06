#!/usr/bin/env bash
[ -n "$BASH_VERSION" ] || exec bash "$0" "$@"   # pipefail needs bash
# Ordered .sout / .scout compare (diff -Bw) after dropping the lines "[silica] root actor exited (no supervisor)":
# this suite ends thousands of unsupervised actors and the runtime writes one such line to standard error for
# each (spec §15.4, Root actors); how many depends on the target and on which senders were refused, so they are
# not part of the golden. Every other line is compared exactly.
set -euo pipefail
if [ "$#" -ne 2 ]; then
  echo "usage: compare_scout_drop_root_notes.sh <actual.sout> <golden.scout>" >&2
  exit 2
fi
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
grep -v -x '\[silica\] root actor exited (no supervisor)' "$1" > "$tmp" || true
diff -Bw "$tmp" "$2"
