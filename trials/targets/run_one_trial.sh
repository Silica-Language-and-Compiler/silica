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

# Run ONE trial of a board target, the way `make integrate TRIAL_TARGET=<target>` runs it, without the
# rest of the suite (see README.md in this directory).
#
#   run_one_trial.sh [--check-ascomp] [--no-ascomp] [--work <dir>] <target> <suite> <stem>
#
# It reads trials/targets/<target>.conf, then calls board_suite.sh with BOARD_ONLY_STEM=<stem>, so the
# staging (the trial, the suite's lib/ modules, the trial-support module the trial `use`s and Supervisor),
# the compile with binaries/silica-compiler-<target>, the assembly-golden check, the image build with the
# target's board/tools/build_image.sh, the load and run through the target's board/tools/run_on_board.py
# and the comparison with <stem>.scout (or <stem>.<target>.scout) with the suite's compare script are the
# suite run's own code. The diff is printed on a mismatch. A compile-failure trial (.golden_fail) works too.
#
# Work area: <dir>, else a new directory under $TMPDIR (kept; its path is printed). The board's output is
# written beside the trial as <stem>.<target>.sout, as in a suite run.
# The <stem>.<platform>.ascomp assembly check is OFF unless --check-ascomp is given (output only by
# default; --no-ascomp is accepted as a no-op for compatibility; no environment variable turns it on). Takes the target's own trial lock and refuses to start
# while a `make integrate` run of the same target holds it (trial_target.sh status); other targets are unaffected. Exit status: 0 the trial passed, 1 it failed, 2 usage or setup.

set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
trials_root=$(cd "$here/.." && pwd)
repo_root=$(cd "$trials_root/.." && pwd)
die() { printf 'run_one_trial: %s\n' "$*" >&2; exit 2; }

ascomp=0 work=""
while [ $# -gt 0 ]; do
    case "$1" in
        --check-ascomp) ascomp=1; shift ;;
        --no-ascomp) shift ;;   # compatibility no-op: the check is off by default
        --work) [ $# -ge 2 ] || die "--work needs a directory"; work=$2; shift 2 ;;
        -h|--help) sed -n '15,35p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        --) shift; break ;;
        -*) die "unknown option $1" ;;
        *) break ;;
    esac
done
[ $# -eq 3 ] || die "usage: run_one_trial.sh [--check-ascomp] [--no-ascomp (no-op)] [--work <dir>] <target> <suite> <stem>"
target=$1 suite=$2 stem=$3

conf="$here/$target.conf"
[ -f "$conf" ] || die "unknown trial target '$target' (no $conf)"
[ -d "$trials_root/$suite" ] || die "no suite $suite"
# a program of an app directory (ffi_addition's app_*/, board_suite.sh "app directories") is named by its stem
[ -f "$trials_root/$suite/$stem.silica" ] \
    || { [ -f "$trials_root/$suite/common_app.mk" ] && ls "$trials_root/$suite"/app_*/"$stem.silica" > /dev/null 2>&1; } \
    || die "no trial $suite/$stem.silica"

TARGET_DESCRIPTION=""; TARGET_BOARD_DIR=""; TARGET_PYTHON=""; TARGET_ASCOMP_PLATFORM=""
TARGET_IMAGE_EXT="bin"; TARGET_PORT_DEFAULT=""; TARGET_PY_MODULES="esptool serial"; TARGET_TOOLS=""
TARGET_COMPILER=""; TARGET_GOLDENS=""; TARGET_RUN_SLOTS=1
TARGET_EMULATOR_PYTHON=""; TARGET_EMULATOR_PY_MODULES=""; TARGET_EMULATOR_TOOLS=""; TARGET_EMULATOR_RUN_SLOTS=""
# shellcheck disable=SC1090
. "$conf"
# SILICA_BOARD_EMULATOR=qemu: the conf's TARGET_EMULATOR_* settings apply (trial_target.sh apply_emulator_settings)
emulated=0
if [ "${SILICA_BOARD_EMULATOR:-}" = qemu ] && [ -n "$TARGET_EMULATOR_TOOLS" ]; then
    emulated=1
    [ -z "$TARGET_EMULATOR_PYTHON" ] || TARGET_PYTHON=$TARGET_EMULATOR_PYTHON
    [ -z "$TARGET_EMULATOR_PY_MODULES" ] || TARGET_PY_MODULES=$TARGET_EMULATOR_PY_MODULES
    TARGET_TOOLS=$TARGET_EMULATOR_TOOLS
    [ -z "$TARGET_EMULATOR_RUN_SLOTS" ] || TARGET_RUN_SLOTS=$TARGET_EMULATOR_RUN_SLOTS
fi
tools="$repo_root/$TARGET_BOARD_DIR/tools"
py="${BOARD_PYTHON:-$TARGET_PYTHON}"
compiler="${BOARD_SILICA_COMPILER:-$repo_root/binaries/silica-compiler-${TARGET_COMPILER:-$target}}"

# The per-target trial lock (trials/.integrate.lock.<target>): refuses while a run of this target is in
# progress, and keeps one off while this trial runs; other targets are not affected.
bash "$here/trial_target.sh" lock $$ "run_one_trial $target $suite/$stem" "$target" || exit 2
trap 'bash "$here/trial_target.sh" unlock $$' EXIT
trap 'exit 130' INT TERM
[ -x "$compiler" ] || die "missing $compiler (cd compiler/src && make TARGET=${TARGET_COMPILER:-$target})"
[ -x "$py" ] || die "no Python at $py (set BOARD_PYTHON)"
"$py" -c "import ${TARGET_PY_MODULES// /, }" 2>/dev/null || die "$py cannot import ${TARGET_PY_MODULES// /, }"
for t in $TARGET_TOOLS; do
    case "$t" in    # an emulator may be given by variable instead of PATH (trial_target.sh tool_present)
        qemu-system-arm)    [ -z "${SILICA_QEMU_ARM:-}" ] || { [ -x "$SILICA_QEMU_ARM" ] || die "SILICA_QEMU_ARM is not an executable ($SILICA_QEMU_ARM)"; continue; } ;;
        qemu-system-xtensa) [ -z "${SILICA_QEMU:-}" ] || { [ -x "$SILICA_QEMU" ] || die "SILICA_QEMU is not an executable ($SILICA_QEMU)"; continue; } ;;
    esac
    command -v "$t" > /dev/null 2>&1 || die "$t not found on PATH"
done
[ -f "$tools/run_on_board.py" ] && [ -f "$tools/build_image.sh" ] || die "board tools missing under $tools"

# Port, as trial_target.sh chooses it (without the interactive menu); the emulator's is "qemu". A target with a
# port list (TARGET_PORTS, or BOARD_PORTS) and no BOARD_PORT: the first listed board that is attached and answers
# (the run lock this script holds means no run of the target is using any of them).
TARGET_PORTS=""; TARGET_PORT_MACS=""
# shellcheck disable=SC1090
. "$conf"       # again, for the port list (the settings above are unchanged)
port=${BOARD_PORT:-}
[ "$emulated" = 0 ] || port=qemu
if [ -z "$port" ] && [ -n "${BOARD_PORTS:-$TARGET_PORTS}" ]; then
    maps=${BOARD_PORT_MACS:-$TARGET_PORT_MACS}; maps=${maps//,/ }
    for p in $(echo "${BOARD_PORTS:-$TARGET_PORTS}" | tr ',' ' '); do
        [ -e "$p" ] || continue
        want=""; for tok in $maps; do [ "${tok%%=*}" = "$p" ] && want=${tok#*=}; done
        if "$py" "$tools/run_on_board.py" --probe --port "$p" ${want:+--expect-mac "$want"} > /dev/null 2>&1; then port=$p; break; fi
    done
    [ -n "$port" ] || die "no board answers on any of: ${BOARD_PORTS:-$TARGET_PORTS}"
fi
if [ -z "$port" ] && [ -n "$TARGET_PORT_DEFAULT" ] && [ -e "$TARGET_PORT_DEFAULT" ]; then port=$TARGET_PORT_DEFAULT; fi
if [ -z "$port" ]; then
    ports=$("$py" "$tools/run_on_board.py" --list-ports)
    # ports other targets (or other ports of a listed board) claim are not candidates
    claimed=$(cd "$here" && for f in *.conf; do
        t=${f%.conf}; ( TARGET_PORTS=""; TARGET_PORT_DEFAULT=""; TARGET_PORT_ALIASES=""; . "./$f"
            [ "$t" = "$target" ] && printf '%s\n' $TARGET_PORT_ALIASES || printf '%s\n' $TARGET_PORTS $TARGET_PORT_DEFAULT $TARGET_PORT_ALIASES ); done)
    ports=$(printf '%s\n' "$ports" | grep -vxFf <(printf '%s\n' "$claimed" | grep .) || true)
    case "$ports" in
        "") die "no board found: no USB serial port" ;;
        *$'\n'*) die "several serial ports ($(echo $ports)); set BOARD_PORT" ;;
    esac
    port=$ports
fi
probe=$("$py" "$tools/run_on_board.py" --probe --port "$port" ${BOARD_MAC:+--expect-mac "$BOARD_MAC"} 2>&1) \
    || die "board check failed: ${probe#run_on_board: }"

if [ -z "$work" ]; then work=$(mktemp -d "${TMPDIR:-/tmp}/run_one_trial.XXXXXX") || die "cannot make a work directory"; fi
mkdir -p "$work" || die "cannot make $work"
work=$(cd "$work" && pwd)
sh "$tools/build_image.sh" -r "$work/.rt" --prepare > "$work/.rt.log" 2>&1 \
    || die "cannot assemble the board runtime: $(head -5 "$work/.rt.log")"
: > "$work/.skip_trials"

platform="$TARGET_ASCOMP_PLATFORM"
[ "$ascomp" = 1 ] || platform=""
if [ "$ascomp" = 1 ]; then export TRIAL_ASCOMP_ACTIVE=1; unset TRIAL_SKIP_GOLDEN; else unset TRIAL_ASCOMP_ACTIVE; export TRIAL_SKIP_GOLDEN=1; fi
printf 'run_one_trial: %s %s/%s on %s (%s); work area %s\n' "$target" "$suite" "$stem" "$port" "$probe" "$work"

export TRIAL_TARGET="$target" BOARD_PORT="$port" BOARD_SILICA_COMPILER="$compiler" BOARD_PYTHON="$py" \
    BOARD_TOOLS="$tools" BOARD_RT_CACHE="$work/.rt" TRIALS_ROOT="$trials_root" \
    BOARD_ASCOMP_PLATFORM="$platform" BOARD_IMAGE_EXT="$TARGET_IMAGE_EXT" BOARD_GOLDEN_TARGET="$TARGET_GOLDENS" \
    BOARD_RUN_SLOTS="${BOARD_RUN_SLOTS:-$TARGET_RUN_SLOTS}" BOARD_EMIT_TARGET="${TARGET_COMPILER:-$target}" \
    BOARD_ONLY_STEM="$stem" SILICA_INTEGRATE_ROOT="$work"
bash "$here/board_suite.sh" "$target" "$suite" "$work"
st=$?
if [ "$st" -eq 0 ]; then echo "run_one_trial: PASS $suite/$stem"; else echo "run_one_trial: FAIL $suite/$stem (work area $work)"; st=1; fi
exit $st
