#!/usr/bin/env bash
# run_trial.sh: run one trial on x86_64-pc_uefi and compare it with its .scout file.
#
#   run_trial.sh <trial.silica> [<expected.scout>]
#
# Compiles the trial with $SILICA_COMPILER (the linux_x86_64 compiler built from this tree until the
# x86_64-pc_uefi compiler exists; decision D-Q6), links it into a UEFI image (build_image.sh), boots it
# under QEMU (run_in_qemu.sh), and takes the program's output: the console text between
# \x02SILICA:START\x03 and \x02SILICA:EXIT:<n>\x03, carriage returns removed, then the status n on a
# line of its own. That is compared with <expected.scout> (default: the trial's name with .scout).
# Exits 0 on a match; on a difference prints both and exits 1.
set -euo pipefail

die() { echo "run_trial: $*" >&2; exit 2; }

[ $# -ge 1 ] || die "usage: run_trial.sh <trial.silica> [<expected.scout>]"
trial="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
expected="${2:-${trial%.silica}.scout}"
[ -f "$trial" ] || die "no trial $trial"
[ -f "$expected" ] || die "no expected output $expected"
tools="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$tools/../../../../../.." && pwd)"
: "${SILICA_COMPILER:=$repo/compiler/build/linux_x86_64/silica-compiler}"
[ -x "$SILICA_COMPILER" ] || die "no compiler at $SILICA_COMPILER (set SILICA_COMPILER)"
export SILICA_COMPILER SILICA_SKIP_UPDATE_CHECK=1 SILICA_SKIP_CLI_UPDATE=1
stem="$(basename "${trial%.silica}")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/$stem"
cp "$trial" "$work/$stem/main.silica"
export PATH="$HOME/.silica/bin:$PATH"
# `silica build` ends with a hosted Linux link, which fails on what only this pack provides (for one,
# silica_plat_actor_ended, defined in board/runtime/rt_uefi_device.S); the image is built from the objects, so
# only a compile failure counts (as in run_suite.py).
if ! silica build "$work/$stem" > "$work/build.log" 2>&1; then
  if ! { grep -q "linking failed\|undefined reference" "$work/build.log" && ls "$work/$stem/.silica-build/$stem"/*.o > /dev/null 2>&1; }; then
    cat "$work/build.log"; die "compile failed"
  fi
fi
"$tools/build_image.sh" "$work/$stem/.silica-build/$stem" "$work/$stem.efi" > /dev/null
set +e
SILICA_STDERR_FILE="$work/stderr" "$tools/run_in_qemu.sh" "$work/$stem.efi" "${TRIAL_TIMEOUT:-60}" > "$work/console" 2>&1
status=$?
set -e

python3 -I - "$work/console" "$status" > "$work/got" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
start = data.find(b"\x02SILICA:START\x03")
end = data.find(b"\x02SILICA:EXIT:")
out = b"" if start < 0 else data[start + len(b"\x02SILICA:START\x03"):end if end >= 0 else len(data)]
sys.stdout.write(out.replace(b"\r", b"").decode("utf-8", "replace"))
if out and not out.endswith(b"\n"):
    sys.stdout.write("\n")
sys.stdout.write(sys.argv[2] + "\n")
PY

# A trial whose expected output has a "[silica]" report line (a fault or an abort) is compared as the
# repository compares such trials: standard output, then standard error, both sides through
# trials/normalize_fatal_reports.awk (addresses and the like folded to <PTR>).
compare_with="$expected"
if grep -q '^\[silica\]' "$expected"; then
  python3 -I - "$work/stderr" > "$work/err" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
mark = data.find(b"\x02SILICA:START\x03")
sys.stdout.write(("" if mark < 0 else data[mark + len(b"\x02SILICA:START\x03"):].replace(b"\r", b"").decode("utf-8", "replace")))
PY
  { head -n -1 "$work/got"; cat "$work/err"; tail -n 1 "$work/got"; } > "$work/got_all"
  awk -f "$repo/trials/normalize_fatal_reports.awk" "$work/got_all" > "$work/got"
  awk -f "$repo/trials/normalize_fatal_reports.awk" "$expected" > "$work/expected"
  compare_with="$work/expected"
fi

if cmp -s "$work/got" "$compare_with"; then
  echo "ok   $stem"
  exit 0
fi
echo "FAIL $stem"
echo "--- expected"; cat "$expected"
echo "--- got"; cat "$work/got"
echo "--- console"; tr -d '\r' < "$work/console" | tail -20
echo "--- standard error"; tr -d '\r' < "$work/stderr" 2>/dev/null | tail -20
exit 1
