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

# Trial targets for `make integrate` (see README.md in this directory). Called by the integrate
# wrapper in ../silica_compiler.mk; not meant to be run by hand, except `status`.
#
#   trial_target.sh lock   <pid> <label> <target>     take the trial lock of <target> for process <pid>
#   trial_target.sh check  <label> [<target>]         exit 1 (with a message) while another run holds <target>'s lock
#   trial_target.sh unlock <pid>                      release every lock <pid> holds
#   trial_target.sh status                            print who holds which lock
#   trial_target.sh hostbusy [<own pid>]              exit 0 and print the pid while a live process other than <own pid>
#                                                     holds THIS machine's host lock; exit 1 when it is free or <own pid>'s
#   trial_target.sh choose                            menu on the terminal; prints a selection (see below)
#   trial_target.sh normalize <selection>             print `host` or the canonical target list; exit 1 on an unknown name
#   trial_target.sh run <selection> <dir> <make>      run the trials of <dir> (trials/ or one suite) there
#   trial_target.sh boards <target>                   list the boards a board target would use (--list of run_trials_all_platforms.sh)
#   trial_target.sh mixed-check <target>...           the preflight of SILICA_BOARD_POOLS=mixed (boards AND emulator) for those board
#                                                     targets, nothing started; exit 1 with what is missing (README.md, "Mixed pools")
#
# A selection is host, a board target (a <name>.conf here), a remote hosted machine (linux_aarch64,
# linux_x86_64: a line of .silica_build_hosts), `all` (host + the remotes + the boards), `both`
# (host + the boards), or a comma/space list of those. Several targets run IN PARALLEL.
#
# One trial run per TARGET, not one in total: each target has its own lock directory,
# trials/.integrate.lock.<target> (mkdir is atomic); the host's key is the machine's own target name
# (macos_applesilicon on the Mac, linux_aarch64 / linux_x86_64 on the Linux machines). Its `owner` file
# names the holder; a lock whose holder process no longer exists is stale and is taken over. Two runs
# of the SAME target are refused (they share the suite directories); runs of different targets overlap.

set -u

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
trials_root=$(cd "$here/.." && pwd)
repo_root=$(cd "$trials_root/.." && pwd)
hosts_file="${SILICA_BUILD_HOSTS:-$repo_root/.silica_build_hosts}"

# The emit-target name of the machine running the trials (the key platforms.mk and .silica_build_hosts use).
native_emit() {
    case "$(uname -s):$(uname -m)" in
        Darwin:arm64)              echo apple_silicon_mac ;;
        Linux:x86_64)              echo linux_x86_64 ;;
        Linux:aarch64|Linux:arm64) echo linux_aarch64 ;;
        *)                         echo "$(uname -s)_$(uname -m)" ;;
    esac
}

# The key a host run names its files after: macos_applesilicon on the Mac, else the emit target.
# Keep in step with SOUT_TARGET in ../silica_compiler.mk.
host_key() {
    case "$(native_emit)" in
        apple_silicon_mac) echo macos_applesilicon ;;
        *)                 native_emit ;;
    esac
}

# Name of the machine running the trials, for the menu and notices.
host_label() {
    case "$(uname -s):$(uname -m)" in
        Darwin:arm64)           echo "this Mac (Apple Silicon)" ;;
        Darwin:*)               echo "this Mac" ;;
        Linux:x86_64)           echo "this machine (Linux x86-64)" ;;
        Linux:aarch64|Linux:arm64) echo "this machine (Linux AArch64)" ;;
        *)                      echo "this machine" ;;
    esac
}

# Seconds since the file or directory was modified; 0 if it cannot be read (GNU stat, then BSD).
mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

die() {
    printf '❌❌ %s\n' "$*" >&2
    exit 1
}

# A missing prerequisite of one target. A single-target run stops with it (status 1). Inside a
# multi-target run (TRIAL_ALLOW_SKIP=1) it ends only that target with status 77, which the combined
# summary reports as SKIPPED with this reason; the other targets carry on.
SKIP_RC=77
pdie() {
    printf '❌❌ %s\n' "$*" >&2
    # Mixed pools (MIXED_STRICT=1) never skip: a missing emulator or board is a failure, not a quiet single-pool run.
    if [ "${TRIAL_ALLOW_SKIP:-}" = 1 ] && [ "${MIXED_STRICT:-}" != 1 ]; then exit "$SKIP_RC"; fi
    exit 1
}

board_targets() {
    local f
    for f in "$here"/*.conf; do
        [ -f "$f" ] && basename "$f" .conf
    done
}

# The remote hosted machines this tree can drive: the hosted Linux targets other than this machine.
remote_targets() {
    local t
    for t in linux_aarch64 linux_x86_64; do
        [ "$t" = "$(native_emit)" ] || echo "$t"
    done
}

is_board()  { [ -f "$here/$1.conf" ]; }
is_remote() { local t; for t in $(remote_targets); do [ "$t" = "$1" ] && return 0; done; return 1; }

# Short description of a remote target for the menu; never prints the machine's address.
remote_desc() {
    case "$1" in
        linux_aarch64) echo "Linux AArch64 (pix), remote hosted: sync, then its own binaries/silica-compiler" ;;
        linux_x86_64)  echo "Linux x86-64 (nix), remote hosted: sync, then its own binaries/silica-compiler" ;;
        *)             echo "remote hosted machine" ;;
    esac
}

# "<user@host> <path>" of a remote target from .silica_build_hosts (read, never printed by this script
# except inside a command it runs); fails when the file has no such machine.
remote_machine() {
    local t conn path
    [ -f "$hosts_file" ] || return 1
    while read -r t conn path; do
        case "$t" in ''|\#*) continue ;; esac
        if [ "$t" = "$1" ]; then
            case "$conn" in local|ask|-|'') return 1 ;; esac
            printf '%s %s\n' "$conn" "${path:-~/silica}"
            return 0
        fi
    done < "$hosts_file"
    return 1
}

# Canonical names: host, a remote, or a board. host_key and the native emit name mean host.
canon_token() {
    case "$1" in
        host|"$(host_key)"|"$(native_emit)"|macos_applesilicon|apple_silicon_mac|mac) echo host ;;
        *) echo "$1" ;;
    esac
}

# Expand a selection (comma/space separated) to one canonical target per line, without repeats.
# `all` = host, the remotes, the boards; `both` = host, the boards. An unknown name is an error.
expand_selection() {
    local sel=${1//,/ } tok t out="" known
    [ -n "${sel// /}" ] || sel=host
    for tok in $sel; do
        case "$tok" in
            all)  for t in host $(remote_targets) $(board_targets); do out="$out $t"; done ;;
            both) for t in host $(board_targets); do out="$out $t"; done ;;
            *)
                t=$(canon_token "$tok")
                if [ "$t" != host ] && ! is_remote "$t" && ! is_board "$t"; then
                    known="host $(remote_targets | tr '\n' ' ')$(board_targets | tr '\n' ' ')all both"
                    printf '❌❌ unknown trial target '"'"'%s'"'"' (defined: %s)\n' "$tok" "$known" >&2
                    return 1
                fi
                out="$out $t"
                ;;
        esac
    done
    printf '%s\n' $out | awk '!seen[$0]++'
}

# The lock key of a canonical target: the host's own key, else the target's name.
key_of() { if [ "$1" = host ]; then host_key; else echo "$1"; fi; }
lock_dir_of() { echo "$trials_root/.integrate.lock.$(key_of "$(canon_token "$1")")"; }

tty_ok() {
    [ "${TRIAL_NONINTERACTIVE:-}" != 1 ] || return 1
    { : </dev/tty; } 2>/dev/null && { : >/dev/tty; } 2>/dev/null
}

# Prints "<pid>\t<target>\t<label>\t<start>" of a live holder of lock directory $1, or nothing.
lock_holder() {
    local d=$1 opid otarget olabel ostart
    [ -d "$d" ] || return 0
    IFS=$'\t' read -r opid otarget olabel ostart < "$d/owner" 2>/dev/null || return 0
    if [ -n "$opid" ] && kill -0 "$opid" 2>/dev/null; then
        printf '%s\t%s\t%s\t%s\n' "$opid" "$otarget" "$olabel" "$ostart"
    fi
}

busy_message() {  # $1 = holder line, $2 = lock dir
    local opid otarget olabel ostart
    IFS=$'\t' read -r opid otarget olabel ostart <<< "$1"
    printf '❌❌ another trial run of target %s is in progress: %s (started %s, pid %s).\n' "$otarget" "$olabel" "$ostart" "$opid" >&2
    printf '   Two runs of one target cannot overlap (runs of other targets can). Wait for it to finish or stop it (Ctrl-C in its terminal).\n' >&2
    printf '   If that process no longer exists, the lock is taken over automatically; to clear it by hand: rm -rf %s\n' "$2" >&2
}

cmd_check() {
    local label=${1:-} t=${2:-host} d h
    d=$(lock_dir_of "$t")
    h=$(lock_holder "$d")
    if [ -n "$h" ]; then busy_message "$h" "$d"; exit 1; fi
}

# Take the lock of canonical target $3 for process $1. Returns 0 taken, 1 busy (message printed).
try_lock() {
    local pid=$1 label=$2 target=$3 d attempt h age key
    key=$(key_of "$target")
    d=$(lock_dir_of "$target")
    for attempt in 1 2 3; do
        if mkdir "$d" 2>/dev/null; then
            printf '%s\t%s\t%s\t%s\n' "$pid" "$key" "$label" "$(date '+%Y-%m-%d %H:%M:%S')" > "$d/owner"
            return 0
        fi
        h=$(lock_holder "$d")
        if [ -n "$h" ]; then busy_message "$h" "$d"; return 1; fi
        # No live holder. A lock directory whose owner file is not written yet may belong to a run
        # that is starting this very moment: give it a few seconds before calling it stale.
        if [ ! -f "$d/owner" ]; then
            age=$(( $(date +%s) - $(mtime_of "$d") ))
            if [ "$age" -lt 5 ]; then sleep 2; continue; fi
        fi
        rm -rf "$d"
    done
    printf '❌❌ could not take the trial lock %s\n' "$d" >&2
    return 1
}

cmd_lock() {
    local pid=$1 label=$2 target=${3:-host}
    try_lock "$pid" "$label" "$(canon_token "$target")" || exit 1
}

# Release every lock <pid> holds (one per target it locked).
cmd_unlock() {
    local pid=$1 d opid rest
    for d in "$trials_root"/.integrate.lock.*; do
        [ -d "$d" ] || continue
        [ -f "$d/owner" ] || continue
        IFS=$'\t' read -r opid rest < "$d/owner" 2>/dev/null || continue
        if [ "$opid" = "$pid" ]; then rm -rf "$d"; fi
    done
    return 0
}

cmd_status() {
    local d h opid otarget olabel ostart any=0
    for d in "$trials_root"/.integrate.lock.*; do
        [ -d "$d" ] || continue
        h=$(lock_holder "$d")
        [ -n "$h" ] || continue
        any=1
        IFS=$'\t' read -r opid otarget olabel ostart <<< "$h"
        printf 'trial run in progress: %s (target %s, started %s, pid %s)\n' "$olabel" "$otarget" "$ostart" "$opid"
    done
    [ "$any" = 1 ] || echo "no trial run in progress"
    return 0
}

# `hostbusy [<own pid>]`: is this machine's host run in progress? Exit 0 and print the holder's pid when a
# live process other than <own pid> holds the host lock (a nested run, a board or remote run, or any other
# caller counts as "other"); exit 1 when the lock is free, stale, or held by <own pid> itself. Used by
# ensure-silica-compiler (../silica_compiler.mk) to leave binaries/silica-compiler alone during a host run.
cmd_hostbusy() {
    local own=${1:-} h pid
    h=$(lock_holder "$(lock_dir_of host)")
    [ -n "$h" ] || return 1
    pid=${h%%$'\t'*}
    [ -z "$own" ] || [ "$pid" != "$own" ] || return 1
    printf '%s\n' "$pid"
}

# The menu: every target, then `all`. Without a usable terminal the answer is host. The answer is one
# name, a number, or several of them separated by spaces or commas.
cmd_choose() {
    local names=() descs=() t i answer n tok pick sel
    names+=(host); descs+=("$(host_label), binaries/silica-compiler  [default]")
    for t in $(remote_targets); do names+=("$t"); descs+=("$(remote_desc "$t")"); done
    for t in $(board_targets); do
        # shellcheck disable=SC1090
        descs+=("$(TARGET_DESCRIPTION=""; . "$here/$t.conf"; printf '%s, binaries/silica-compiler-%s' "$TARGET_DESCRIPTION" "$t")")
        names+=("$t")
    done
    n=${#names[@]}
    if ! tty_ok; then echo host; return 0; fi
    while :; do
        {
            printf 'Select the trial target (make integrate):\n'
            for i in $(seq 1 "$n"); do
                printf '  %d) %s   %s\n' "$i" "${names[$((i - 1))]}" "${descs[$((i - 1))]}"
            done
            printf '  %d) all   every target above, at the same time (the host run, the remote runs and the boards)\n' $((n + 1))
            printf '  (several: "2 3 5" or "linux_x86_64,ESP32-S3_raw"; `both` = host + the boards. Runs of different targets overlap.)\n'
            printf 'Number(s) or name(s) [host]: '
        } >/dev/tty
        read -r answer </dev/tty || { echo host; return 0; }
        answer=${answer//,/ }
        [ -n "${answer// /}" ] && [ "$answer" != "1" ] || { echo host; return 0; }
        sel="" pick=1
        for tok in $answer; do
            if [ "$tok" = "$((n + 1))" ]; then tok=all
            elif [ "$tok" -ge 1 ] 2>/dev/null && [ "$tok" -le "$n" ] 2>/dev/null; then tok=${names[$((tok - 1))]}; fi
            if ! expand_selection "$tok" >/dev/null 2>&1; then
                printf 'Unknown choice "%s"; pick one of the listed numbers or names.\n' "$tok" >/dev/tty
                pick=0; break
            fi
            sel="$sel $tok"
        done
        [ "$pick" = 1 ] && { echo $sel; return 0; }
    done
}

cmd_normalize() {
    local list
    list=$(expand_selection "${1:-host}") || exit 1
    if [ "$list" = host ]; then echo host; else echo $list; fi
}

# SILICA_BOARD_EMULATOR=qemu: a conf's TARGET_EMULATOR_* settings (STM32-L476RG_raw.conf) replace its
# Python, modules, tools and run slots for the run. Called right after a conf is sourced.
apply_emulator_settings() {
    [ "${SILICA_BOARD_EMULATOR:-}" = qemu ] || return 0
    [ -z "$TARGET_EMULATOR_PYTHON" ] || TARGET_PYTHON=$TARGET_EMULATOR_PYTHON
    [ -z "$TARGET_EMULATOR_PY_MODULES" ] || TARGET_PY_MODULES=$TARGET_EMULATOR_PY_MODULES
    [ -z "$TARGET_EMULATOR_TOOLS" ] || TARGET_TOOLS=$TARGET_EMULATOR_TOOLS
    [ -z "$TARGET_EMULATOR_RUN_SLOTS" ] || TARGET_RUN_SLOTS=$TARGET_EMULATOR_RUN_SLOTS
    [ -z "$TARGET_EMULATOR_TOOLS" ] || TARGET_DESCRIPTION="$TARGET_DESCRIPTION, emulated in QEMU (SILICA_BOARD_EMULATOR=qemu)"
}

# The ports other board targets (and every alias port of a board) claim in their confs: TARGET_PORTS,
# TARGET_PORT_DEFAULT and TARGET_PORT_ALIASES. Port auto-detection never picks one of these for another
# target: the second ESP32-S3, the first one's native USB connector and the Nucleo all appear as
# /dev/cu.usbmodem*. $1 = the target choosing (its own ports are not excluded).
claimed_ports() {
    local f t
    for f in "$here"/*.conf; do
        [ -f "$f" ] || continue
        t=$(basename "$f" .conf)
        ( TARGET_PORTS=""; TARGET_PORT_DEFAULT=""; TARGET_PORT_ALIASES=""
          # shellcheck disable=SC1090
          . "$f"
          if [ "$t" != "$1" ]; then printf '%s\n' $TARGET_PORTS $TARGET_PORT_DEFAULT $TARGET_PORT_ALIASES; fi
          # an alias port of this target's own board is never a board of its own
          if [ "$t" = "$1" ]; then printf '%s\n' $TARGET_PORT_ALIASES; fi )
    done | awk 'NF && !seen[$0]++'
}

# Board port: $BOARD_PORT, else the target's TARGET_PORT_DEFAULT when that exists, else the single
# candidate; with several, ask (terminal) or fail. $3 is TARGET_PORT_DEFAULT (may be empty), $4 the target
# (ports claimed by other targets are not candidates).
choose_port() {
    local py=$1 runner=$2 default=${3:-} ports=() p i answer claimed
    if [ -n "${BOARD_PORT:-}" ]; then echo "$BOARD_PORT"; return 0; fi
    if [ -n "$default" ] && [ -e "$default" ]; then echo "$default"; return 0; fi
    claimed=$(claimed_ports "${4:-}")
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        printf '%s\n' "$claimed" | grep -qxF "$p" && continue
        ports+=("$p")
    done < <("$py" "$runner" --list-ports)
    if [ "${#ports[@]}" -eq 0 ]; then
        pdie "no board found: no USB serial port. Is the board plugged in and switched on? (Or set BOARD_PORT.)"
    fi
    if [ "${#ports[@]}" -eq 1 ]; then echo "${ports[0]}"; return 0; fi
    tty_ok || pdie "several serial ports (${ports[*]}); set BOARD_PORT=<port> to choose the board."
    while :; do
        {
            printf 'Several serial ports; which one is the board?\n'
            i=0
            for p in "${ports[@]}"; do i=$((i + 1)); printf '  %d) %s\n' "$i" "$p"; done
            printf 'Number: '
        } >/dev/tty
        read -r answer </dev/tty || pdie "no port chosen"
        i=0
        for p in "${ports[@]}"; do
            i=$((i + 1))
            if [ "$answer" = "$i" ] || [ "$answer" = "$p" ]; then echo "$p"; return 0; fi
        done
    done
}

# An emulator is given by environment variable, not necessarily on PATH: SILICA_QEMU_ARM is the qemu-system-arm of the
# STM32 target (run_in_qemu.py reads it too), SILICA_QEMU the qemu-system-xtensa of the ESP32-S3. PATH is the fallback.
tool_present() {
    case "$1" in
        qemu-system-arm)     if [ -n "${SILICA_QEMU_ARM:-}" ]; then [ -x "$SILICA_QEMU_ARM" ]; return; fi ;;
        qemu-system-xtensa)  if [ -n "${SILICA_QEMU:-}" ]; then [ -x "$SILICA_QEMU" ]; return; fi ;;
    esac
    command -v "$1" > /dev/null 2>&1
}
tool_hint() {
    case "$1" in
        qemu-system-arm)    echo "Set SILICA_QEMU_ARM=<path of qemu-system-arm> (9.1 or later), or put it on PATH; to obtain it elsewhere see .github/scripts/install_stm32_emulator.sh." ;;
        qemu-system-xtensa) echo "Set SILICA_QEMU=<path of Espressif's qemu-system-xtensa>; to obtain it see .github/scripts/install_esp32_emulator.sh." ;;
    esac
}

# The suites of <dir>: every suite of the tree for trials/ (or the ones TRIAL_SUITES names), else
# the one suite <dir> names.
suites_of() {
    local dir=$1 rel d
    if [ "$dir" = "$trials_root" ] && [ -n "${TRIAL_SUITES:-}" ]; then
        for d in $TRIAL_SUITES; do
            [ -f "$trials_root/$d/Makefile" ] || [ -f "$trials_root/$d/makefile" ] || die "TRIAL_SUITES: no suite named $d"
            echo "$d"
        done
        return 0
    fi
    if [ "$dir" = "$trials_root" ]; then
        for d in "$trials_root"/*/; do
            d=${d%/}
            [ -f "$d/Makefile" ] || [ -f "$d/makefile" ] || continue
            basename "$d"
        done | LC_ALL=C sort
        return 0
    fi
    rel=${dir#"$trials_root"/}
    case "$rel" in
        */*|"$dir") die "board trials run from trials/ or from a top-level suite directory, not $dir" ;;
    esac
    [ -f "$dir/Makefile" ] || [ -f "$dir/makefile" ] || die "$dir has no Makefile"
    echo "$rel"
}

# --- several boards -------------------------------------------------------------------------------
# A board target may list several boards: TARGET_PORTS in its conf (BOARD_PORTS overrides it, BOARD_PORT=<one>
# means that board alone), TARGET_PORT_MACS ("<port>=<mac> ...", BOARD_PORT_MACS overrides) for the identity
# check of each, TARGET_PORT_ALIASES for other ports of the same boards (the native USB connector of a board
# whose UART bridge is listed). The run then drives every attached board that answers (board_pool.sh).

# The ports a run of $1 would use: BOARD_PORT, else BOARD_PORTS, else TARGET_PORTS ("" = no list: the single-port rules).
board_port_list() {
    local list=${BOARD_PORT:-}
    [ -n "$list" ] || list=${BOARD_PORTS:-$TARGET_PORTS}
    list=${list//,/ }
    printf '%s\n' $list
}

# The MAC the board on port $1 must have, "" for none. $2 = number of listed ports (BOARD_MAC only for one).
mac_for_port() {
    local tok maps=${BOARD_PORT_MACS:-$TARGET_PORT_MACS}
    maps=${maps//,/ }
    for tok in $maps; do
        if [ "${tok%%=*}" = "$1" ]; then echo "${tok#*=}"; return 0; fi
    done
    if [ "${2:-1}" -le 1 ] && [ -n "${BOARD_MAC:-}" ]; then echo "$BOARD_MAC"; fi
    return 0
}

# board_id <port>: the name a board goes by in reports and file names (/dev/cu.usbserial-120 -> usbserial-120).
board_id() { local i=${1#/dev/}; echo "${i#cu.}"; }

cmd_boards() {  # boards <target>: print the boards a run of the target would use, with their state
    local target=${1:-} p n=0 conf
    conf="$here/$target.conf"
    [ -f "$conf" ] || die "unknown trial target '$target'"
    TARGET_PORTS=""; TARGET_PORT_DEFAULT=""; TARGET_PORT_MACS=""
    # shellcheck disable=SC1090
    . "$conf"
    if [ -z "${BOARD_PORT:-}${BOARD_PORTS:-}${TARGET_PORTS}" ]; then
        printf '%s (one board: %s)\n' "$target" "${TARGET_PORT_DEFAULT:-the single USB serial port}"
        return 0
    fi
    for p in $(board_port_list); do
        n=$((n + 1))
        if [ -e "$p" ]; then printf '%s board %d: %s (attached)\n' "$target" "$n" "$p"
        else printf '%s board %d: %s (not attached; skipped)\n' "$target" "$n" "$p"; fi
    done
}

run_board() {
    local target=$1 dir=$2 make=$3
    local conf="$here/$target.conf"
    [ -f "$conf" ] || die "unknown trial target '$target' (defined: host $(board_targets | tr '\n' ' '))"
    TARGET_DESCRIPTION=""; TARGET_BOARD_DIR=""; TARGET_PYTHON=""; TARGET_ASCOMP_PLATFORM=""
    TARGET_IMAGE_EXT="bin"; TARGET_PORT_DEFAULT=""; TARGET_PY_MODULES="esptool serial"; TARGET_TOOLS=""
    TARGET_COMPILER=""; TARGET_GOLDENS=""; TARGET_RUN_SLOTS=1
    TARGET_EMULATOR_PYTHON=""; TARGET_EMULATOR_PY_MODULES=""; TARGET_EMULATOR_TOOLS=""; TARGET_EMULATOR_RUN_SLOTS=""
    TARGET_PORTS=""; TARGET_PORT_MACS=""; TARGET_PORT_ALIASES=""
    # shellcheck disable=SC1090
    . "$conf"
    apply_emulator_settings
    local board_dir="$repo_root/$TARGET_BOARD_DIR"
    local tools="$board_dir/tools"
    local py="${BOARD_PYTHON:-$TARGET_PYTHON}"
    # TARGET_COMPILER: the emit target whose compiler this trial target uses, when it is not its own
    # (ESP32-S3_idf runs what the ESP32-S3_raw compiler emits, on another board runtime).
    local emit="${TARGET_COMPILER:-$target}"
    local compiler="${BOARD_SILICA_COMPILER:-$repo_root/binaries/silica-compiler-$emit}"
    # A pool of a mixed run (or a board-only rerun) has its own work directory; see "Mixed pools" below.
    local mirror="${POOL_MIRROR:-$trials_root/.target/$target}"
    local reqs="docs/required-software.md"

    # --- preflight: everything that can fail is checked before anything is compiled ---
    [ -x "$compiler" ] || pdie "missing $compiler.
   Build and publish it: cd compiler/src && make TARGET=$emit
   (or point BOARD_SILICA_COMPILER at a built compiler)."
    [ -x "$py" ] || pdie "no Python with ${TARGET_PY_MODULES// / and } at $py (see $reqs, or set BOARD_PYTHON)."
    "$py" -c "import ${TARGET_PY_MODULES// /, }" 2>/dev/null || pdie "$py cannot import ${TARGET_PY_MODULES// / and } (see $reqs)."
    local tool
    for tool in $TARGET_TOOLS; do
        tool_present "$tool" || pdie "$tool not found (needed by trial target $target; see $reqs). $(tool_hint "$tool")"
    done
    [ -f "$tools/run_on_board.py" ] && [ -f "$tools/build_image.sh" ] || pdie "board tools missing under $tools"

    local suites=() s
    if [ -n "${POOL_SUITES_FILE:-}" ]; then
        # a pool's own suite list (mixed run, rerun); every name is a suite of the tree
        while IFS= read -r s; do
            [ -n "$s" ] || continue
            [ -f "$trials_root/$s/Makefile" ] || [ -f "$trials_root/$s/makefile" ] || die "no suite named $s"
            suites+=("$s")
        done < "$POOL_SUITES_FILE"
    else
        while IFS= read -r s; do [ -n "$s" ] && suites+=("$s"); done < <(suites_of "$dir")
    fi

    local port probe multi=0 notes=() uports=() uprobes=() umacs=() k i
    # CI runs the ESP32-S3 image in QEMU. There is no serial port to probe; run_on_board.py
    # reads SILICA_BOARD_EMULATOR and boots each image itself. STM32-L476RG_raw does the same
    # (its runner checks qemu-system-arm and the machine on --probe).
    if [ "${SILICA_BOARD_EMULATOR:-}" = qemu ] && [ "$target" != ESP32-S3_raw ] && [ -n "$TARGET_EMULATOR_TOOLS" ]; then
        port=qemu
        probe=$("$py" "$tools/run_on_board.py" --probe 2>&1) \
            || pdie "emulator check failed: ${probe#run_on_board: }
   (the STM32 emulator is qemu-system-arm 9.1 or later with the b-l475e-iot01a machine plus the Arm toolchain: on macOS
   brew install qemu arm-none-eabi-gcc arm-none-eabi-binutils, see .github/scripts/install_stm32_emulator.sh)"
    elif [ "${SILICA_BOARD_EMULATOR:-}" = qemu ] && [ "$target" = ESP32-S3_raw ]; then
        [ -n "${SILICA_QEMU:-}" ] && [ -x "${SILICA_QEMU}" ] \
            || pdie "SILICA_BOARD_EMULATOR=qemu but SILICA_QEMU is not an executable (${SILICA_QEMU:-unset}). The ESP32-S3 emulator is Espressif's qemu-system-xtensa; install it with .github/scripts/install_esp32_emulator.sh (macOS commands: trials/targets/README.md, \"Installing the emulators on macOS\") and set SILICA_QEMU to it."
        # Start QEMU once before any trial. A QEMU that cannot load (a missing Homebrew dylib makes
        # dyld abort it: status -6) otherwise fails every trial as "board unavailable" and
        # run_on_board.py drops its stderr; here the dyld message is shown and the run stops.
        probe=$("$SILICA_QEMU" --version 2>&1) \
            || pdie "SILICA_QEMU does not start ($SILICA_QEMU): $(printf '%s' "$probe" | head -n 5)
   (a missing Homebrew library: .github/scripts/install_esp32_emulator.sh installs them on macOS)"
        port=qemu
        probe="qemu ESP32-S3 (Espressif QEMU, no board; $(printf '%s' "$probe" | head -n 1))"
    elif [ -n "${BOARD_PORT:-}" ] || { [ -z "${BOARD_PORTS:-}" ] && [ -z "$TARGET_PORTS" ]; }; then
        # One board: BOARD_PORT, or a conf with no port list (the single-port rules, as ever).
        port=$(choose_port "$py" "$tools/run_on_board.py" "$TARGET_PORT_DEFAULT" "$target") || exit $?
        probe=$("$py" "$tools/run_on_board.py" --probe --port "$port" ${BOARD_MAC:+--expect-mac "$BOARD_MAC"} 2>&1) \
            || pdie "board check failed: ${probe#run_on_board: }"
    else
        # The listed boards: each attached one is probed (and identity-checked); an absent or failing one is
        # left out with one line; two ports reporting one MAC are one board, used once.
        local cand=() p want mac pr q ncand
        while IFS= read -r p; do [ -n "$p" ] && cand+=("$p"); done < <(board_port_list)
        ncand=${#cand[@]}
        if [ "$ncand" -gt 1 ] && [ -n "${BOARD_MAC:-}" ]; then
            pdie "BOARD_MAC names one board but ${ncand} ports are listed; use BOARD_PORT_MACS=\"<port>=<mac> ...\" or BOARD_PORT=<port>."
        fi
        for p in "${cand[@]}"; do
            if [ ! -e "$p" ]; then notes+=("board $p: not attached, skipped"); continue; fi
            want=$(mac_for_port "$p" "$ncand")
            if ! pr=$("$py" "$tools/run_on_board.py" --probe --port "$p" ${want:+--expect-mac "$want"} 2>&1); then
                notes+=("board $p: dropped, the check failed: ${pr#run_on_board: }"); continue
            fi
            mac=${pr##* }
            q=""
            for i in "${!umacs[@]}"; do [ "${umacs[$i]}" = "$mac" ] && q=${uports[$i]}; done
            if [ -n "$q" ]; then notes+=("board $p: dropped, it is the board on $q (same MAC $mac); a board is used once"); continue; fi
            uports+=("$p"); uprobes+=("$pr"); umacs+=("$mac")
        done
        if [ "${#uports[@]}" -eq 0 ]; then
            pdie "no board found among ${cand[*]}: $(printf '%s; ' "${notes[@]}")Is the board plugged in and switched on? (Or set BOARD_PORT.)"
        fi
        # Mixed pools need every listed board: a quiet run on fewer would be a different run than the owner asked for.
        if [ "${POOL_STRICT:-0}" = 1 ] && [ "${#notes[@]}" -gt 0 ]; then
            pdie "mixed pools need every listed board and: $(printf '%s; ' "${notes[@]}")Attach it or name the boards you have with BOARD_PORTS=\"<port> <port>\" (or BOARD_PORT=<port>)."
        fi
        port=${uports[0]}; probe=${uprobes[0]}
        [ "${#uports[@]}" -le 1 ] || multi=1
    fi

    [ "${POOL_PREFLIGHT_ONLY:-0}" != 1 ] || return 0

    rm -rf "$mirror"
    mkdir -p "$mirror"
    sh "$tools/build_image.sh" -r "$mirror/.rt" --prepare > "$mirror/.rt.log" 2>&1 \
        || pdie "cannot assemble the board runtime (is the target's toolchain installed? see $reqs):
$(head -5 "$mirror/.rt.log")"

    # Several boards: the run's board list and each board's own directory (lock, lost marker, runtime cache).
    if [ "$multi" = 1 ]; then
        local bid
        : > "$mirror/.boards"
        for k in "${!uports[@]}"; do
            bid=$(board_id "${uports[$k]}")
            printf '%s\t%s\n' "$bid" "${uports[$k]}" >> "$mirror/.boards"
            mkdir -p "$mirror/.board/$bid"
            cp -R "$mirror/.rt" "$mirror/.board/$bid/rt"
        done
    fi

    # TARGET_GOLDENS: a target whose <trial>.<target>.scout goldens and skip list this one shares; its
    # own goldens and its own skip list come first.
    local skipfile="$here/$target.skip"
    if [ -n "$TARGET_GOLDENS" ] && [ -f "$here/$TARGET_GOLDENS.skip" ]; then
        { [ -f "$skipfile" ] && cat "$skipfile"; cat "$here/$TARGET_GOLDENS.skip"; } > "$mirror/.skip"
        skipfile="$mirror/.skip"
    fi

    # An emulator-only run (SILICA_BOARD_EMULATOR=qemu outside a mixed pool; CI's board shards) has no board to
    # give <target>.hardware_only's suites and trials to, so it skips them and says so. A mixed pool routes them
    # itself. SILICA_BOARD_RUN_HARDWARE_ONLY=1 runs them in the emulator anyway (to investigate one).
    local hw_only_stems=""
    if [ "${SILICA_BOARD_EMULATOR:-}" = qemu ] && [ -z "${POOL_NAME:-}" ] && [ "${SILICA_BOARD_RUN_HARDWARE_ONLY:-}" != 1 ] \
        && [ -f "$here/$target.hardware_only" ]; then
        hw_only_stems=$(hardware_only_entries "$target") || pdie "$here/$target.hardware_only is not usable (see above)"
        {
            [ ! -f "$skipfile" ] || cat "$skipfile"
            awk '!/^[[:space:]]*#/ && NF { e = $1; $1 = ""; sub(/^[[:space:]]+/, ""); printf "%s\thardware only, not run in the emulator: %s\n", e, $0 }' "$here/$target.hardware_only"
        } > "$mirror/.skip.emulator"
        skipfile="$mirror/.skip.emulator"
    fi

    # --- skip list: whole suites and single trials ---
    local entry reason run_suites=() skipped_suites=()
    : > "$mirror/.skipped_suites"
    for s in "${suites[@]}"; do
        reason=""
        if [ -f "$skipfile" ]; then
            reason=$(awk -v s="$s" '!/^[[:space:]]*#/ && NF >= 1 && $1 == s { $1 = ""; sub(/^[[:space:]]+/, ""); print; exit }' "$skipfile")
            [ -n "$reason" ] || reason=$(awk -v s="$s" '!/^[[:space:]]*#/ && NF == 1 && $1 == s { print "listed in '"$target"'.skip"; exit }' "$skipfile")
        fi
        # INTEGRATE_PENDING keeps a suite out of whole-tree runs only; a suite named by TRIAL_SUITES
        # or run from its own directory is run (board-only suites such as device_actor_addition).
        if [ -z "$reason" ] && [ "$dir" = "$trials_root" ] && [ -z "${TRIAL_SUITES:-}" ] && [ "${POOL_EXPLICIT:-0}" != 1 ] \
            && [ -f "$trials_root/$s/INTEGRATE_PENDING" ]; then
            reason="INTEGRATE_PENDING (see $s/README.md)"
        fi
        # TRIAL_TARGETS (the same file the host rule TRIAL_TARGETS_EXCLUDE in silica_compiler.mk and
        # .github/scripts/trial_matrix.py read): whitespace-separated words, # comments; a suite whose file
        # omits this board target stays out of a whole-tree run, and a run that names the suite runs it.
        # `host` names only the three hosted targets, so it never matches a board. A target that shares another's
        # goldens (TARGET_GOLDENS, ESP32-S3_idf) also matches that target's name.
        if [ -z "$reason" ] && [ "$dir" = "$trials_root" ] && [ -z "${TRIAL_SUITES:-}" ] && [ "${POOL_EXPLICIT:-0}" != 1 ] \
            && [ -f "$trials_root/$s/TRIAL_TARGETS" ] \
            && ! grep -v '^[[:space:]]*#' "$trials_root/$s/TRIAL_TARGETS" | tr -s ' \t' '\n\n' | grep -qxE -- "$target${TARGET_GOLDENS:+|$TARGET_GOLDENS}"; then
            reason="TRIAL_TARGETS"
        fi
        if [ -n "$reason" ]; then
            skipped_suites+=("$s")
            printf '%s\t%s\n' "$s" "$reason" >> "$mirror/.skipped_suites"
        else
            run_suites+=("$s")
            mkdir -p "$mirror/$s"
            : > "$mirror/$s/.skip_trials"
            # A pool that runs only some trials of a suite (board_suite.sh compiles all, runs these): one stem per line.
            rm -f "$mirror/$s/.only_trials" "$mirror/$s/.except_trials"
            [ -z "${POOL_ONLY_FILE:-}" ] || awk -v s="$s" '!/^[[:space:]]*#/ && NF { n = split($1, a, "/"); if (n == 2 && a[1] == s && a[2] != "") print a[2] }' "$POOL_ONLY_FILE" > "$mirror/$s/.only_trials"
            [ -z "${POOL_EXCEPT_FILE:-}" ] || awk -v s="$s" '!/^[[:space:]]*#/ && NF { n = split($1, a, "/"); if (n == 2 && a[1] == s && a[2] != "") print a[2] }' "$POOL_EXCEPT_FILE" > "$mirror/$s/.except_trials"
            if [ -f "$skipfile" ]; then
                awk -v s="$s" '!/^[[:space:]]*#/ && index($1, s "/") == 1 { stem = substr($1, length(s) + 2); $1 = ""; sub(/^[[:space:]]+/, ""); printf "%s\t%s\n", stem, $0 }' \
                    "$skipfile" > "$mirror/$s/.skip_trials"
            fi
            # A trial this target skips on its own, while it shares another target's goldens, is still
            # compiled (board_suite.sh): the suite is one compile, and leaving a program out of it changes
            # the numbers in the assembly of the others, which the shared assembly goldens would not match.
            : > "$mirror/$s/.skip_run_only"
            if [ -n "$TARGET_GOLDENS" ] && [ -f "$here/$target.skip" ]; then
                awk -v s="$s" '!/^[[:space:]]*#/ && index($1, s "/") == 1 { print substr($1, length(s) + 2) }' \
                    "$here/$target.skip" > "$mirror/$s/.skip_run_only"
            fi
            # A hardware-only trial of an emulator-only run is likewise compiled with its suite and not run.
            if [ -n "$hw_only_stems" ]; then
                printf '%s\n' "$hw_only_stems" | awk -v s="$s" 'index($0, s "/") == 1 { print substr($0, length(s) + 2) }' >> "$mirror/$s/.skip_run_only"
            fi
            {
                printf '# Generated by trials/targets/trial_target.sh for one %s trial run; do not edit.\n' "$target"
                printf 'TRIAL_MIRROR := 1\nTRIAL_TARGET := %s\nBOARD_SUITE := %s\n' "$target" "$s"
                printf 'INTEGRATE_LABEL_OVERRIDE := %s/%s\n' "$target" "$s"
                printf 'include %s/board_suite.mk\n' "$here"
            } > "$mirror/$s/Makefile"
        fi
    done
    # Several boards: the suites are handed out longest first by the elapsed times of the last run over
    # several boards (trials/.target/<target>.suite_times), unknown suites after them in the usual order.
    if [ "$multi" = 1 ]; then
        local times="$trials_root/.target/$target.suite_times" t0
        for s in $(printf '%s\n' "${run_suites[@]:-}" | awk '$0 == "error_enforcement_addition"') \
                 $(printf '%s\n' "${run_suites[@]:-}" | awk '$0 != "error_enforcement_addition"'); do
            t0=$(awk -F'\t' -v s="$s" '$1 == s { print $2; exit }' "$times" 2>/dev/null)
            printf '%s\t%s\n' "${t0:--1}" "$s"
        done | sort -s -t "$(printf '\t')" -k1,1nr | cut -f2 > "$mirror/.board_order"
    fi
    {
        printf '# Generated by trials/targets/trial_target.sh for one %s trial run; do not edit.\n' "$target"
        printf 'TRIAL_MIRROR := 1\nTRIAL_TARGET := %s\n' "$target"
        printf 'BOARD_SUITES := %s\n' "${run_suites[*]:-}"
        printf 'BOARD_SKIPPED_SUITES := %s\n' "${skipped_suites[*]:-}"
        printf 'INTEGRATE_LABEL_OVERRIDE := %s\n' "$target${POOL_NAME:+:$POOL_NAME}"
        printf 'include %s/board_root.mk\n' "$here"
    } > "$mirror/Makefile"

    printf 'Trial target %s: %s\n' "$target" "$TARGET_DESCRIPTION"
    [ -z "${POOL_NAME:-}" ] || printf '  pool:     %s (a part of a mixed run, or a board-only rerun)\n' "$POOL_NAME"
    printf '  compiler: %s -> %s\n' "$compiler" "$(readlink "$compiler" 2>/dev/null || echo "$compiler")"
    if [ "$multi" = 1 ]; then
        printf '  boards:   %d, one whole suite at a time on each, the next unstarted suite to whichever frees up\n' "${#uports[@]}"
        for k in "${!uports[@]}"; do printf '  board:    %s\n' "${uprobes[$k]}"; done
    else
        printf '  board:    %s\n' "$probe"
    fi
    for k in ${notes[@]+"${!notes[@]}"}; do printf '  note:     %s\n' "${notes[$k]}"; done
    printf '  suites:   %d to run, %d skipped (%s)\n' "${#run_suites[@]}" "${#skipped_suites[@]}" "targets/$target.skip"
    printf '  outputs:  <suite>/<trial>.%s.sout next to each trial; report: trials/.integrate_report.%s\n' "$target" "$target"
    if [ "${#run_suites[@]}" -gt 1 ]; then
        printf '  A board run of the whole tree takes hours; the host is kept awake while it runs (where caffeinate or systemd-inhibit exists).\n'
    fi

    # BOARD_ASCOMP=off: output only, no assembly-golden check (a target whose .ascomp goldens are not written yet)
    local ascomp_platform="$TARGET_ASCOMP_PLATFORM"
    [ "${BOARD_ASCOMP:-}" != off ] || ascomp_platform=""
    export TRIAL_TARGET="$target" BOARD_PORT="$port" BOARD_SILICA_COMPILER="$compiler" BOARD_PYTHON="$py" \
        BOARD_TOOLS="$tools" BOARD_RT_CACHE="$mirror/.rt" TRIALS_ROOT="$trials_root" \
        BOARD_ASCOMP_PLATFORM="$ascomp_platform" BOARD_IMAGE_EXT="$TARGET_IMAGE_EXT" BOARD_GOLDEN_TARGET="$TARGET_GOLDENS" \
        BOARD_RUN_SLOTS="${BOARD_RUN_SLOTS:-$TARGET_RUN_SLOTS}" BOARD_EMIT_TARGET="$emit"
    # TRIAL_TARGET goes on the command line: a TRIAL_TARGET given to the user's make is passed down
    # in MAKEFLAGS and would override both the environment and the generated makefile.
    local st
    if command -v caffeinate > /dev/null 2>&1; then
        caffeinate -i "$make" --no-print-directory -C "$mirror" integrate TRIAL_TARGET="$target"
    # systemd-inhibit can exist and still be refused (a CI runner: "Failed to inhibit: Access denied"),
    # which would end the run before any trial; use it only when a probe inhibit succeeds.
    elif command -v systemd-inhibit > /dev/null 2>&1 \
            && systemd-inhibit --what=idle:sleep --why="silica trials probe" true > /dev/null 2>&1; then
        systemd-inhibit --what=idle:sleep --why="silica trials" "$make" --no-print-directory -C "$mirror" integrate TRIAL_TARGET="$target"
    else
        "$make" --no-print-directory -C "$mirror" integrate TRIAL_TARGET="$target"
    fi
    st=$?
    # Several boards: which board ran each suite and each board's time, in the report and on the terminal.
    if [ "$multi" = 1 ] && [ -s "$mirror/.board_assign" ]; then
        bash "$here/board_pool.sh" report "$mirror" > "$mirror/.boards_report"
        # (a pool of a mixed run, or a rerun of some trials, ran partial suites: their times are not the suites' times)
        [ -n "${POOL_NAME:-}" ] || bash "$here/board_pool.sh" times "$mirror" "$trials_root/.target/$target.suite_times"
        cat "$mirror/.boards_report"
        if [ -f "$mirror/.integrate_report" ]; then
            awk -v f="$mirror/.boards_report" 'BEGIN { while ((getline l < f) > 0) b = b l "\n" } /^log: / { printf "%s", b } { print }' \
                "$mirror/.integrate_report" > "$mirror/.integrate_report.new" && mv "$mirror/.integrate_report.new" "$mirror/.integrate_report"
        fi
    fi
    if [ -f "$mirror/.integrate_report" ] && [ -z "${POOL_NAME:-}" ]; then
        cp "$mirror/.integrate_report" "$trials_root/.integrate_report.$target"
        [ "$dir" != "$trials_root" ] && cp "$mirror/.integrate_report" "$dir/.integrate_report.$target"
    elif [ -f "$mirror/.integrate_report" ] && [ "${POOL_PUBLISH:-0}" = 1 ]; then
        # a board-only rerun has its own report; it never replaces the report of a full or mixed run
        cp "$mirror/.integrate_report" "$trials_root/.integrate_report.$target.rerun"
        [ "$dir" != "$trials_root" ] && cp "$mirror/.integrate_report" "$dir/.integrate_report.$target.rerun"
        printf 'Rerun report: %s (the report of the last full or mixed run, %s, is left as it was)\n' "$trials_root/.integrate_report.$target.rerun" "$trials_root/.integrate_report.$target"
    fi
    return $st
}

# ---------------------------------------------------------------- mixed pools
# SILICA_BOARD_POOLS=mixed: ONE run of a board target uses the physical board(s) AND the emulator (README.md, "Mixed pools").
#   - <target>.hardware_only lists what the emulator cannot do (suites, or suite/trial); those run on the boards, everything else
#     runs in the emulator, concurrently: the hardware pool (board_pool.sh spreads its suites over the boards) and the emulator
#     pool (SILICA_MIXED_EMULATOR_SLOTS QEMUs at once, default half the logical CPUs). Each pool is a run_board() with its own work directory
#     trials/.target/<target>/pool_<name>/, its own make and its own log; the emulator writes <trial>.<target>.qemu.sout.
#   - every trial that failed in the emulator is rerun on the board (pool "verify", also pool_verify/): the report shows both
#     results, counts only the board's.
#   - the report is trials/.integrate_report.<target>, written by mixed_report.sh.
# Variables run_board() reads for a pool (shell variables set in the pool's subshell, not exported): POOL_NAME, POOL_MIRROR,
# POOL_SUITES_FILE, POOL_ONLY_FILE, POOL_EXCEPT_FILE, POOL_EXPLICIT (named suites run even when INTEGRATE_PENDING), POOL_STRICT,
# POOL_PREFLIGHT_ONLY, POOL_PUBLISH.

board_pools() {
    case "${SILICA_BOARD_POOLS:-}" in
        ""|hardware) echo hardware ;;
        mixed)       echo mixed ;;
        *) die "SILICA_BOARD_POOLS must be 'mixed' (or unset / 'hardware' for the usual single-environment run), not '${SILICA_BOARD_POOLS}'" ;;
    esac
}

# The size of a file in bytes, 0 when it is missing.
fsize() { stat -f %z "$1" 2>/dev/null || stat -c %s "$1" 2>/dev/null || echo 0; }

# kill_tree <pid>: the process and all its descendants (a pool is a subshell, caffeinate, make, perl, python, qemu...).
kill_tree() {
    local c
    for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
    kill -TERM "$1" 2>/dev/null
}

# hardware_only_entries <target>: prints the entries of <target>.hardware_only ("<suite>" or "<suite>/<trial>", one per line);
# status 1 (message on stderr) when the file is missing or an entry names no suite or trial of the tree (a typo must not
# quietly move work to the emulator).
hardware_only_entries() {
    local f="$here/$1.hardware_only" e suite stem
    [ -f "$f" ] || return 1
    awk '!/^[[:space:]]*#/ && NF { print $1 }' "$f" | while IFS= read -r e; do
        suite=${e%%/*}; stem=""; case "$e" in */*) stem=${e#*/} ;; esac
        if [ ! -f "$trials_root/$suite/Makefile" ] && [ ! -f "$trials_root/$suite/makefile" ]; then
            printf '❌❌ %s: names the suite %s, which is not a suite of trials/\n' "$f" "$e" >&2; exit 1
        fi
        if [ -n "$stem" ] && [ ! -f "$trials_root/$suite/$stem.silica" ] && ! ls "$trials_root/$suite"/app_*/"$stem.silica" > /dev/null 2>&1; then
            printf '❌❌ %s: %s names no trial %s.silica in %s\n' "$f" "$e" "$stem" "$suite" >&2; exit 1
        fi
        printf '%s\n' "$e"
    done
}

# The preflight of one pool of a board target, nothing started or written: $1 = target, $2 = hardware|emulator.
mixed_preflight_pool() {
    local target=$1 pool=$2 dir=${3:-$trials_root} make=${4:-make}
    (
        POOL_PREFLIGHT_ONLY=1; POOL_STRICT=1; MIXED_STRICT=1; POOL_NAME=$pool
        if [ "$pool" = emulator ]; then export SILICA_BOARD_EMULATOR=qemu; else unset SILICA_BOARD_EMULATOR; fi
        run_board "$target" "$dir" "$make"
    )
}

# Both pools' preflights for each target; status 1 (messages already printed) when anything is missing. Used before anything
# starts: by cmd_run for a mixed selection and by `trial_target.sh mixed-check` (run_trials_all_platforms.sh --board-pools mixed).
mixed_check_targets() {
    local t rc=0 dir=$trials_root
    for t in "$@"; do
        is_board "$t" || continue
        [ -f "$here/$t.hardware_only" ] || continue       # no emulator pool defined for it: it runs on its boards only, said in its run
        hardware_only_entries "$t" > /dev/null || { rc=1; continue; }
        mixed_preflight_pool "$t" hardware "$dir" || { printf '   (mixed pools, hardware pool of %s: the physical board(s) are missing)\n' "$t" >&2; rc=1; }
        mixed_preflight_pool "$t" emulator "$dir" || { printf '   (mixed pools, emulator pool of %s: the emulator is missing)\n' "$t" >&2; rc=1; }
    done
    return $rc
}

cmd_mixed_check() {
    local t
    [ $# -gt 0 ] || die "usage: trial_target.sh mixed-check <board target>..."
    for t in "$@"; do is_board "$t" || die "unknown board target '$t'"; done
    for t in "$@"; do
        [ -f "$here/$t.hardware_only" ] || printf 'note: %s has no emulator pool (ESP32-S3 images fault in Espressif QEMU): it runs on its boards only, not mixed.\n' "$t"
    done
    mixed_check_targets "$@" || exit 1
    printf 'mixed pools: the boards and the emulators are present for: %s\n' "$*"
}

# Start one pool in the background (log: pool_<name>.log in the target's mixed directory); its pid is left in LAST_POOL_PID.
#   run_pool_bg <name> <emulated 0|1> <slots> <suites file> <only file> <except file> <explicit 0|1>
run_pool_bg() {
    local name=$1 emu=$2 slots=$3 sfile=$4 ofile=$5 efile=$6 explicit=$7
    (
        POOL_NAME=$name; POOL_MIRROR="$UMB/pool_$name"; POOL_SUITES_FILE=$sfile; POOL_ONLY_FILE=$ofile; POOL_EXCEPT_FILE=$efile
        POOL_EXPLICIT=$explicit; POOL_STRICT=1; MIXED_STRICT=1
        if [ "$emu" = 1 ]; then
            export SILICA_BOARD_EMULATOR=qemu BOARD_SOUT_SUFFIX=qemu BOARD_RUN_SLOTS=$slots BOARD_PARALLEL_PROGRAMS=1
        else
            # the physical boards: one program at a time, and the program output keeps its usual name
            unset SILICA_BOARD_EMULATOR BOARD_SOUT_SUFFIX BOARD_RUN_SLOTS BOARD_PARALLEL_PROGRAMS
        fi
        run_board "$MIX_TARGET" "$MIX_DIR" "$MIX_MAKE"
    ) > "$UMB/pool_$name.log" 2>&1 < /dev/null &
    LAST_POOL_PID=$!
}

# The failed program trials of the emulator pool that a board can say something about (not golden problems):
# "<suite>/<trial><TAB><kind>: <message>" lines.
emulator_failures() {
    local f
    find "$UMB/pool_emulator" -maxdepth 2 -name .trial_results 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
        awk -F'\t' '$1 == "FAIL" && $4 != "golden" { printf "%s/%s\t%s: %s\n", $2, $3, $4, $5 }' "$f"
    done
}

run_board_mixed() {
    local target=$1 dir=$2 make=$3 conf="$here/$target.conf"
    [ -f "$conf" ] || die "unknown trial target '$target'"
    if [ ! -f "$here/$target.hardware_only" ]; then
        # No emulator pool is defined for this target (ESP32-S3_idf): a single-target run stops, a run of several says so loudly.
        [ "${TRIAL_ALLOW_SKIP:-}" = 1 ] || pdie "SILICA_BOARD_POOLS=mixed is not available for $target: it has no emulator pool (no $target.hardware_only; only STM32-L476RG_raw has one). ESP32-S3 images fault in Espressif QEMU at start, so ESP32-S3 trials run on the boards only: unset SILICA_BOARD_POOLS (hardware mode, both boards): make integrate TRIAL_TARGET=$target"
        printf '⚠  SILICA_BOARD_POOLS=mixed: %s has no emulator pool (no %s.hardware_only; ESP32-S3 images fault in Espressif QEMU); this target runs on its boards only.\n' "$target" "$target"
        ( unset SILICA_BOARD_EMULATOR; run_board "$target" "$dir" "$make" )
        return $?
    fi
    export MIX_TARGET=$target MIX_DIR=$dir MIX_MAKE=$make
    UMB="$trials_root/.target/$target"
    local slots st
    # Emulator programs at once: SILICA_MIXED_EMULATOR_SLOTS, else half the logical CPUs (an image build and a QEMU per slot).
    slots=${SILICA_MIXED_EMULATOR_SLOTS:-}
    if [ -z "$slots" ]; then
        slots=$(( $(sysctl -n hw.logicalcpu 2>/dev/null || nproc 2>/dev/null || echo 2) / 2 ))
        [ "$slots" -ge 1 ] || slots=1
    fi
    case "$slots" in ''|*[!0-9]*|0) pdie "SILICA_MIXED_EMULATOR_SLOTS must be a positive number, not '$slots'" ;; esac

    # --- classification: what the emulator cannot do (the target's .hardware_only) ---
    local entries
    entries=$(hardware_only_entries "$target") || pdie "$here/$target.hardware_only is not usable (see above)"
    local suites=() s
    while IFS= read -r s; do [ -n "$s" ] && suites+=("$s"); done < <(suites_of "$dir")

    # --- the preflight of BOTH pools, before anything is written or started ---
    mixed_preflight_pool "$target" hardware "$dir" "$make" || pdie "mixed pools: the physical board(s) of $target are not usable (see above); nothing was started."
    mixed_preflight_pool "$target" emulator "$dir" "$make" || pdie "mixed pools: the emulator of $target is not usable (see above); nothing was started."

    mkdir -p "$UMB"
    rm -rf "$UMB/pool_hardware" "$UMB/pool_emulator" "$UMB/pool_verify" "$UMB"/pool_*.log
    rm -f "$UMB/.hw_suites" "$UMB/.emu_suites" "$UMB/.hw_only_trials" "$UMB/.verify_suites" "$UMB/emulator_failures.list" "$UMB/.integrate_report" "$UMB/.mixed_start"
    date +%s > "$UMB/.mixed_start"
    : > "$UMB/.hw_suites"; : > "$UMB/.emu_suites"; : > "$UMB/.hw_only_trials"
    local whole partial
    for s in ${suites[@]+"${suites[@]}"}; do
        whole=$(printf '%s\n' "$entries" | grep -cxF -- "$s")
        partial=$(printf '%s\n' "$entries" | grep -c -- "^$s/")
        if [ "$whole" -gt 0 ]; then
            printf '%s\n' "$s" >> "$UMB/.hw_suites"
        elif [ "$partial" -gt 0 ]; then
            printf '%s\n' "$s" >> "$UMB/.hw_suites"; printf '%s\n' "$s" >> "$UMB/.emu_suites"
            printf '%s\n' "$entries" | grep -- "^$s/" >> "$UMB/.hw_only_trials"
        else
            printf '%s\n' "$s" >> "$UMB/.emu_suites"
        fi
    done
    local n_hw n_emu
    n_hw=$(grep -c . "$UMB/.hw_suites"); n_emu=$(grep -c . "$UMB/.emu_suites")

    printf 'Mixed pools for %s (SILICA_BOARD_POOLS=mixed): the hardware-only suites and trials run on the physical board(s) while\n' "$target"
    printf '  everything else runs in the emulator, at the same time; every emulator failure is then rerun on the board.\n'
    printf '  hardware pool: %d suites (%d of them split: only their listed trials)  [targets/%s.hardware_only]\n' "$n_hw" "$(awk -F/ '{ print $1 }' "$UMB/.hw_only_trials" | sort -u | grep -c .)" "$target"
    printf '  emulator pool: %d suites, %s programs at a time\n' "$n_emu" "$slots"
    printf '  logs:          %s/pool_<hardware|emulator|verify>.log; report: trials/.integrate_report.%s\n' "$UMB" "$target"

    # --- one lock per pool (visible in `trial_target.sh status`), on top of the target's own lock ---
    local pl
    for pl in hardware emulator; do
        try_lock "${SILICA_INTEGRATE_LOCK_PID:-$$}" "mixed $pl pool" "$target.$pl" || pdie "the $pl pool of $target is locked by another run (see above)"
    done

    local pids=() hw_pid="" emu_pid=""
    trap 'for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; exit 130' INT TERM
    if [ "$n_hw" -gt 0 ]; then
        run_pool_bg hardware 0 1 "$UMB/.hw_suites" "$UMB/.hw_only_trials" "" 0; hw_pid=$LAST_POOL_PID; pids+=("$hw_pid")
    else
        printf '  (no hardware-only suite is selected: the boards are used only to verify emulator failures)\n'
    fi
    if [ "$n_emu" -gt 0 ]; then
        run_pool_bg emulator 1 "$slots" "$UMB/.emu_suites" "" "$UMB/.hw_only_trials" 0; emu_pid=$LAST_POOL_PID; pids+=("$emu_pid")
    else
        printf '  (no emulator-capable suite is selected: only the hardware pool runs)\n'
    fi

    # progress: the pools' marks, redrawn on a terminal, one line every five minutes otherwise
    local tty=0 tick=0 alive p
    [ -t 1 ] && tty=1
    while :; do
        alive=0
        for p in ${pids[@]+"${pids[@]}"}; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = 1 ] || break
        tick=$((tick + 1))
        if [ "$tty" = 1 ] || [ $((tick % 150)) -eq 0 ]; then
            [ "$tty" = 0 ] || printf '\r'
            printf '[%s mixed] hardware ✅✅ %s ❌❌ %s | emulator ✅✅ %s ❌❌ %s ' "$target" \
                "$(fsize "$UMB/pool_hardware/.integrate_pass_marks")" "$(fsize "$UMB/pool_hardware/.integrate_fail_marks")" \
                "$(fsize "$UMB/pool_emulator/.integrate_pass_marks")" "$(fsize "$UMB/pool_emulator/.integrate_fail_marks")"
            [ "$tty" = 1 ] || printf '\n'
        fi
        sleep 2
    done
    [ "$tty" = 0 ] || printf '\n'
    local hw_rc=0 emu_rc=0 ver_rc=0 nfail=0
    [ -z "$hw_pid" ] || { wait "$hw_pid"; hw_rc=$?; }
    [ -z "$emu_pid" ] || { wait "$emu_pid"; emu_rc=$?; }
    pids=()
    printf '  hardware pool finished (status %s), emulator pool finished (status %s)\n' "$hw_rc" "$emu_rc"

    # --- every emulator failure is rerun on the board: "failed in the emulator" is a claim until a board has seen it ---
    emulator_failures > "$UMB/.emulator_failures.new"
    nfail=$(grep -c . "$UMB/.emulator_failures.new")
    if [ "$nfail" -gt 0 ]; then
        {
            printf '# Trials that failed in the emulator in the last mixed run of %s: suite/trial, then the emulator result.\n' "$target"
            printf '# On the physical board only: make integrate TRIAL_TARGET=%s BOARD_RERUN_TRIALS=%s\n' "$target" "$UMB/emulator_failures.list"
            cat "$UMB/.emulator_failures.new"
        } > "$UMB/emulator_failures.list"
    fi
    rm -f "$UMB/.emulator_failures.new"
    if [ "$nfail" -gt 0 ] && [ "${SILICA_MIXED_VERIFY:-1}" != 0 ]; then
        printf '  %d trial(s) failed in the emulator: rerunning them on the board (%s)\n' "$nfail" "$UMB/emulator_failures.list"
        awk -F'\t' '!/^#/ && NF { split($1, a, "/"); if (!seen[a[1]]++) print a[1] }' "$UMB/emulator_failures.list" > "$UMB/.verify_suites"
        run_pool_bg verify 0 1 "$UMB/.verify_suites" "$UMB/emulator_failures.list" "" 1; pids+=("$LAST_POOL_PID")
        wait "$LAST_POOL_PID"; ver_rc=$?; pids=()
        printf '  verification on the board finished (status %s)\n' "$ver_rc"
    elif [ "$nfail" -gt 0 ]; then
        printf '  %d trial(s) failed in the emulator; SILICA_MIXED_VERIFY=0: they are not rerun on the board and count as failures\n' "$nfail"
    fi
    trap - INT TERM

    # --- the merged report ---
    bash "$here/mixed_report.sh" "$UMB" "$target" "${SILICA_MIXED_VERIFY:-1}" "$slots" > "$UMB/.integrate_report"
    st=$?
    cp "$UMB/.integrate_report" "$trials_root/.integrate_report.$target"
    [ "$dir" = "$trials_root" ] || cp "$UMB/.integrate_report" "$dir/.integrate_report.$target"
    cat "$UMB/.integrate_report"
    return $st
}

# BOARD_RERUN_TRIALS=<file>: run only the listed trials, on the physical board(s) (no emulator), the way a full run runs them
# (the whole suite is compiled, so atoms and code are the suite's): `suite/trial` per line, a bare `suite` for the whole suite,
# `#` comments, anything after the first word ignored. The file a mixed run writes, trials/.target/<target>/emulator_failures.list,
# is in this format. The result is trials/.integrate_report.<target>.rerun; the report of the last full or mixed run is not touched.
run_board_rerun() {
    local target=$1 dir=$2 make=$3 f
    f=${BOARD_RERUN_TRIALS}
    [ -f "$f" ] || f="$PWD/${BOARD_RERUN_TRIALS}"
    [ -f "$f" ] || f="$repo_root/${BOARD_RERUN_TRIALS}"
    [ -f "$f" ] || f="$trials_root/${BOARD_RERUN_TRIALS}"
    [ -f "$f" ] || die "BOARD_RERUN_TRIALS: no file ${BOARD_RERUN_TRIALS}"
    [ "${SILICA_BOARD_EMULATOR:-}" != qemu ] || die "BOARD_RERUN_TRIALS reruns trials on the physical board; unset SILICA_BOARD_EMULATOR"
    local work="$trials_root/.target/$target" sfile="$trials_root/.target/$target/.rerun_suites"
    mkdir -p "$work"
    awk '!/^[[:space:]]*#/ && NF { split($1, a, "/"); if (!seen[a[1]]++) print a[1] }' "$f" > "$sfile"
    [ -s "$sfile" ] || die "BOARD_RERUN_TRIALS: $f lists no trials"
    printf 'Rerun on the physical board(s) of %s: %s suite(s), %s line(s) from %s\n' "$target" "$(grep -c . "$sfile")" "$(awk '!/^[[:space:]]*#/ && NF' "$f" | grep -c .)" "$f"
    (
        POOL_NAME=rerun; POOL_MIRROR="$work/pool_rerun"; POOL_SUITES_FILE=$sfile; POOL_ONLY_FILE=$f; POOL_EXPLICIT=1; POOL_PUBLISH=1
        unset SILICA_BOARD_EMULATOR BOARD_SOUT_SUFFIX
        run_board "$target" "$dir" "$make"
    )
}

# What a board target's run calls: the usual run, a mixed run, or a board-only rerun of listed trials.
run_board_entry() {
    local target=$1 dir=$2 make=$3
    if [ -n "${BOARD_RERUN_TRIALS:-}" ]; then run_board_rerun "$target" "$dir" "$make"
    elif [ "$(board_pools)" = mixed ]; then run_board_mixed "$target" "$dir" "$make"
    else run_board "$target" "$dir" "$make"; fi
}

# The suites of <dir> are chosen by suites_of above. The rest of this file runs a selection.

# ---------------------------------------------------------------- remote hosted machines

# Per-machine parallelism, as programmer_tools/run_trials_all_platforms.sh uses it (4 GB Pi, 13 GB nix).
remote_jobs() {  # $1 = target; prints "<JOBS> <SDS_JOBS>"
    case "$1" in
        linux_aarch64) echo "${PI_JOBS:-2} ${PI_SDS_JOBS:-1}" ;;
        linux_x86_64)  echo "${NIX_JOBS:-3} ${NIX_SDS_JOBS:-1}" ;;
        *)             echo " 1" ;;
    esac
}

# ssh -o BatchMode=yes to the machine; a clear message (never a password prompt or a hang) when key
# authentication fails. The machine's address is replaced in ssh's message.
remote_ssh_check() {  # $1 = target, $2 = conn
    local err rc=0
    err=$(ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new "$2" true 2>&1 < /dev/null) || rc=$?
    [ "$rc" -eq 0 ] && return 0
    err=$(printf '%s' "$err" | tail -n 1 | sed "s|$2|<machine>|g; s|${2#*@}|<machine>|g")
    pdie "ssh key authentication to the $1 machine failed (ssh -o BatchMode=yes <the $1 machine in .silica_build_hosts> true, status $rc): ${err:-no message}
   Set the key up with ssh-keygen and ssh-copy-id; no password is ever typed here."
}

# Run <dir>'s trials on the remote machine of target $1: check ssh, sync this tree with
# programmer_tools/sync_to_hosts.sh, run `make integrate` there with the machine's own compiler (its own
# host run, its own lock), stream its output, and copy its report to .integrate_report.<target> here.
# TRIAL_REMOTE_SYNC=0 skips the sync; SILICA_REMOTE_DRY_RUN=1 checks ssh, runs the sync as a dry run
# (nothing changes on either side) and prints the remote command instead of running it.
run_remote() {
    local target=$1 dir=$2 line conn rpath rel mirror jobs sds suites_arg="" cmd st rrep rc_sync=0
    line=$(remote_machine "$target") || pdie "no machine for $target in .silica_build_hosts (a line '$target <user@host> <path>'); add it, or give SILICA_BUILD_HOSTS"
    conn=${line%% *}; rpath=${line#* }
    remote_ssh_check "$target" "$conn" || exit $?
    [ -f "$repo_root/programmer_tools/sync_to_hosts.sh" ] || pdie "programmer_tools/sync_to_hosts.sh is missing"
    mirror="$trials_root/.target/$target"
    mkdir -p "$mirror"
    rel=${dir#"$repo_root"/}
    read -r jobs sds <<< "$(remote_jobs "$target")"
    [ -z "${TRIAL_SUITES:-}" ] || suites_arg=" TRIAL_SUITES='${TRIAL_SUITES}'"
    # the assembly check is off unless TRIAL_CHECK_ASCOMP=1 is on the user's make command line (then in MAKEFLAGS)
    case " ${MAKEFLAGS:-} " in *" TRIAL_CHECK_ASCOMP=1 "*|*" TRIAL_CHECK_ASCOMP=true "*|*" TRIAL_CHECK_ASCOMP=yes "*) suites_arg="$suites_arg TRIAL_CHECK_ASCOMP=1" ;; esac
    cmd="cd $rpath/$rel && make integrate SILICA_TARGET_PROMPT=0 TRIAL_TARGET=host${jobs:+ JOBS=$jobs} SDS_JOBS=${sds:-1}$suites_arg"

    printf 'Trial target %s: %s\n' "$target" "$(remote_desc "$target")"
    printf '  machine:  reached with ssh -o BatchMode=yes (key authentication)\n'
    printf '  outputs:  the remote log streams below and is kept in trials/.target/%s/.integrate_log; report: trials/.integrate_report.%s\n' "$target" "$target"

    if [ "${TRIAL_REMOTE_SYNC:-1}" != 0 ]; then
        printf '  sync:     programmer_tools/sync_to_hosts.sh %s--targets %s\n' "$([ "${SILICA_REMOTE_DRY_RUN:-}" = 1 ] || printf -- '--apply ')" "$target"
        bash "$repo_root/programmer_tools/sync_to_hosts.sh" $([ "${SILICA_REMOTE_DRY_RUN:-}" = 1 ] || echo --apply) \
            --targets "$target" --list-dir "$mirror/sync" || rc_sync=$?
        [ "$rc_sync" -eq 0 ] || { printf '❌❌ sync to the %s machine failed (status %s); not running the trials there.\n' "$target" "$rc_sync" >&2; return 1; }
    else
        printf '  sync:     skipped (TRIAL_REMOTE_SYNC=0)\n'
    fi
    if [ "${SILICA_REMOTE_DRY_RUN:-}" = 1 ]; then
        printf '  dry run:  would run on the %s machine: %s\n' "$target" "$cmd"
        return 0
    fi

    : > "$mirror/.integrate_log"
    ssh -o BatchMode=yes -o ServerAliveInterval=30 "$conn" "$cmd" 2>&1 < /dev/null | tee -a "$mirror/.integrate_log"
    st=${PIPESTATUS[0]}

    # The remote's own report is named after its native target (its host run), the plain name on an older tree.
    rrep="$mirror/.integrate_report.remote"
    ssh -o BatchMode=yes "$conn" "cd $rpath/$rel && { cat .integrate_report.$target 2>/dev/null || cat .integrate_report; }" > "$rrep" 2>/dev/null < /dev/null
    if [ ! -s "$rrep" ]; then
        { printf '════ integrate report: %s ════\n' "$target"
          printf 'success: ✅✅ 0\nfail: ❌❌ 1\nelapsed: -\nfailures:\n    (the remote run produced no report; ssh/make status %s; see %s)\n' "$st" "$mirror/.integrate_log"
          printf 'log: %s\n' "$mirror/.integrate_log"; } > "$rrep"
        [ "$st" -ne 0 ] || st=1
    fi
    cp "$rrep" "$trials_root/.integrate_report.$target"
    [ "$dir" = "$trials_root" ] || cp "$rrep" "$dir/.integrate_report.$target"
    return "$st"
}

# ---------------------------------------------------------------- one target, then the selection

run_one_target() {  # $1 = canonical target, $2 = dir, $3 = make
    case "$1" in
        host)
            "$3" --no-print-directory -C "$2" integrate TRIAL_TARGET=host
            ;;
        *)
            if is_board "$1"; then run_board_entry "$1" "$2" "$3"
            elif is_remote "$1"; then run_remote "$1" "$2"
            else die "unknown trial target '$1'"; fi
            ;;
    esac
}

report_of() {  # $1 = canonical target, $2 = dir
    # a board-only rerun (BOARD_RERUN_TRIALS) has its own report and never replaces a full or mixed run's
    if [ -n "${BOARD_RERUN_TRIALS:-}" ] && is_board "$1"; then echo "$2/.integrate_report.$(key_of "$1").rerun"; return; fi
    echo "$2/.integrate_report.$(key_of "$1")"
}

# Counts a report states: "<pass> <fail>" (digits only; ? when it has none).
report_counts() {
    local p f
    p=$(grep -m1 'success:' "$1" 2>/dev/null | tr -dc '0-9'); f=$(grep -m1 'fail:' "$1" 2>/dev/null | tr -dc '0-9')
    echo "${p:-?} ${f:-?}"
}

cmd_run() {
    local sel=$1 dir=$2 make=$3 list t n i st=0 key
    local -a targets=() pids=() logs=() rcs=() started=()
    list=$(expand_selection "$sel") || exit 1
    while IFS= read -r t; do [ -n "$t" ] && targets+=("$t"); done <<< "$list"
    n=${#targets[@]}
    # Every run started from here is marked, and a marked run never dispatches again, so no
    # combination of settings can make trial runs start each other in a loop.
    export SILICA_INTEGRATE_DISPATCHED=1

    # One trial run per target: take every selected target's lock with this process's pid; the runs
    # started below share them through SILICA_INTEGRATE_LOCK_PID. A busy target stops a single-target run
    # and is skipped (with the holder named) in a multi-target run.
    local label=trials; [ "$dir" = "$trials_root" ] || label=${dir#"$trials_root"/}
    local -a run_targets=() skipped=() skip_why=()
    for t in "${targets[@]}"; do
        if try_lock "$$" "$label" "$t" 2> "${TMPDIR:-/tmp}/.trial_lock.$$"; then
            run_targets+=("$t")
        elif [ "$n" -eq 1 ]; then
            cat "${TMPDIR:-/tmp}/.trial_lock.$$" >&2; rm -f "${TMPDIR:-/tmp}/.trial_lock.$$"; exit 1
        else
            skipped+=("$t"); skip_why+=("$(sed -n 's/^❌❌ //p' "${TMPDIR:-/tmp}/.trial_lock.$$" | head -n 1)")
        fi
    done
    rm -f "${TMPDIR:-/tmp}/.trial_lock.$$"
    export SILICA_INTEGRATE_LOCK_PID=$$
    trap 'for p in ${pids[@]+"${pids[@]}"}; do pkill -TERM -P "$p" 2>/dev/null; kill -TERM "$p" 2>/dev/null; done; bash "$here/trial_target.sh" unlock $$; exit 130' INT TERM
    trap 'bash "$here/trial_target.sh" unlock $$' EXIT

    # Mixed pools: every selected board target needs its boards AND its emulator; check all of them before any run starts.
    if [ "$(board_pools)" = mixed ] && [ -z "${BOARD_RERUN_TRIALS:-}" ]; then
        mixed_check_targets "${run_targets[@]}" || { printf '❌❌ SILICA_BOARD_POOLS=mixed: something is missing (see above); nothing was started.\n' >&2; return 1; }
    fi

    if [ "${#run_targets[@]}" -eq 1 ] && [ "$n" -eq 1 ]; then
        # One target: in the foreground, on the terminal, exactly as before.
        ( run_one_target "${run_targets[0]}" "$dir" "$make" ); st=$?
        [ "$st" -ne "$SKIP_RC" ] || st=1
        return $st
    fi

    # Several targets: all at once, each with its own log; prerequisites missing -> skipped with the reason.
    export TRIAL_ALLOW_SKIP=1 TRIAL_NONINTERACTIVE=1
    printf 'Running %d targets at the same time: %s\n' "${#run_targets[@]}" "${run_targets[*]:-none}"
    case " ${run_targets[*]:-} " in *" host "*)
        printf 'Memory: the host run peaks at 6-8 GB; the remote and board runs add little on this machine.\n' ;;
    esac
    for t in "${run_targets[@]}"; do
        key=$(key_of "$t")
        mkdir -p "$trials_root/.target/$key"
        rm -f "$(report_of "$t" "$dir")"
        [ "$dir" = "$trials_root" ] || rm -f "$(report_of "$t" "$trials_root")"
        logs+=("$trials_root/.target/$key/.all.log")
        ( run_one_target "$t" "$dir" "$make" ) > "$trials_root/.target/$key/.all.log" 2>&1 < /dev/null &
        pids+=($!); started+=("$(date +%s)")
        printf '  started %-18s log %s\n' "$t" "$trials_root/.target/$key/.all.log"
    done
    for i in "${!pids[@]}"; do
        wait "${pids[$i]}"; rcs+=($?)
        printf '  finished %-17s status %s\n' "${run_targets[$i]}" "${rcs[$i]}"
    done

    # Combined summary.
    local rc rep cnt pass fail status detail overall=0
    printf '\n%-20s %-8s %-9s %-9s %s\n' TARGET STATUS PASSED FAILED 'REPORT / REASON'
    for i in "${!run_targets[@]}"; do
        t=${run_targets[$i]}; rc=${rcs[$i]}; rep=$(report_of "$t" "$dir")
        if [ "$rc" -eq "$SKIP_RC" ]; then
            detail=$(sed -n 's/^❌❌ //p' "${logs[$i]}" | head -n 1)
            printf '%-20s %-8s %-9s %-9s %s\n' "$t" SKIPPED - - "$detail"
            continue
        fi
        read -r pass fail <<< "$(report_counts "$rep")"
        if [ "$rc" -eq 0 ]; then status=PASS; else status=FAIL; overall=1; fi
        detail=$rep
        if [ ! -f "$rep" ]; then detail=$(sed -n 's/^❌❌ //p' "${logs[$i]}" | head -n 1); fi
        printf '%-20s %-8s %-9s %-9s %s\n' "$t" "$status" "$pass" "$fail" "$detail"
    done
    for i in "${!skipped[@]}"; do
        printf '%-20s %-8s %-9s %-9s %s\n' "${skipped[$i]}" SKIPPED - - "${skip_why[$i]}"
    done
    printf '\nFull logs: trials/.target/<target>/.all.log. A skipped target is not a failure; read each failing report.\n'
    return $overall
}

case "${1:-}" in
    check)     shift; cmd_check "$@" ;;
    lock)      shift; cmd_lock "$@" ;;
    unlock)    shift; cmd_unlock "$@" ;;
    status)    cmd_status ;;
    hostbusy)  cmd_hostbusy "${2:-}" ;;
    choose)    cmd_choose ;;
    normalize) shift; cmd_normalize "$@" ;;
    run)       shift; cmd_run "$@" ;;
    boards)    shift; cmd_boards "$@" ;;
    mixed-check) shift; cmd_mixed_check "$@" ;;
    *) echo "usage: trial_target.sh check|lock|unlock|status|hostbusy|choose|normalize|run|boards|mixed-check ..." >&2; exit 2 ;;
esac
