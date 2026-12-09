#!/bin/sh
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

# Build a bare-metal ESP32-S3 image from program sources plus the board runtime.
#
#   build_image.sh [-q] [-r <runtime-cache-dir>] -o <out_dir>/<name> <source>...
#   build_image.sh -r <runtime-cache-dir> --prepare
#
# -r keeps the assembled runtime objects in <runtime-cache-dir> and reuses them (reassembling a
#    file only when its source is newer), instead of assembling the runtime for every image; the
#    trial driver prepares the cache once per run with --prepare, before any parallel use.
# -q prints nothing on success (the section sizes and the image path are otherwise printed).
#
# Sources are .S/.s hand-written assembly, .sams emitted by an ESP32-S3_raw silica-compiler, .c files
# (foreign-call wrappers, spec §20.4: compiled freestanding by the same toolchain's GCC, no C library
# in the image beyond the memory functions of board/runtime/rt_ffi.S; BOARD_CFLAGS adds flags,
# BOARD_ASFLAGS adds flags for the runtime's and the sources' assembly (-DNCORES_RUN=1: one core);
# BOARD_STACK_ALLOWANCE=N keeps N more bytes above every stack's guard band, for an interrupt handler
# of foreign code (rt_vectors.S);
# BOARD_LDFLAGS adds link options, such as further linker scripts; BOARD_FLASH_FILES names files
# whose code and constants run from flash: tools/flash_layout.py, and the program maps them), and
# prebuilt .o objects and .a archives for this triple (an archive built with xtensa-esp32s3-elf-ar
# rcs; archives are placed after every object on the link line). BOARD_FFI_STACK=N sets the machine
# stack a foreign call runs on (the link's _silica_ffi_stack_size; 4 KB when unset).
# Produces <name>.elf, <name>.map, <name>.bin (flash at offset 0x0 with flash_image.sh) and
# <name>.stack, the sizes chosen for main's two stacks. Actor stacks are chunks grown at run time
# (actor_memory_budget_plan.md item F) and need nothing from the build.
#
# main's stacks are sized per image (actor_memory_budget_plan.md §4.1, item D): the image is linked
# once with small main stacks (4 KB + 1 KB, only to measure), main_stack_bound.py walks the linked code from _start for
# the deepest chain of windowed frames and the deepest auxiliary-stack reservation, and the image is
# linked again with --defsym _silica_main_stack_req / _silica_main_aux_req set to those bounds plus
# margin (a quarter, at least 128 bytes, then the 64-byte guard band, rounded up to 64) and
# _silica_rt_depth_reserve set to the deepest runtime chain emitted code can call (the limit every
# emitted prologue checks against). A main the walk cannot bound keeps the script's machine default
# (128 KB) and the .stack file says why; when only its auxiliary stack has no bound (a list,
# a string or another value of run-time size built in main's frame) the machine stack keeps its
# bound. In both unbounded cases the auxiliary stack takes 32 KB by default
# (BOARD_MAIN_AUX_UNBOUNDED=<bytes, a multiple of 64> overrides both). What the auxiliary stack holds
# beyond the fixed reservations is a value of run-time size (a reply or another result moved into
# main's frame, a string a runtime call builds). Measured on the board (2026-12-08): 16 KB is too small
# (transport_addition/transport_storelog aborts out of memory, transport_etf_rejections hits the stack
# guard), 32 KB and 64 KB both pass, and 64 KB left transport_addition/transport_etf_list_sum 12,224
# bytes over the RAM below the ROM's area, so it was 64 KB until 2026-12-08 and is 32 KB now (20,544 bytes
# spare on that trial). The second link moves only the heap/stack boundary, so the
# bound taken from the first image holds for the second.
#
# Toolchain: Espressif's xtensa-esp-elf GCC (assembler, linker, libgcc) and esptool from the
# ESP-IDF Python environment. No ESP-IDF component, header or library is linked.
# Override XTENSA_BIN / ESPTOOL if they live elsewhere.

set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
RT="$HERE/../runtime"
XTENSA_BIN=${XTENSA_BIN:-$HOME/.espressif/tools/xtensa-esp-elf/esp-16.1.0_20260609/xtensa-esp-elf/bin}
ESPTOOL=${ESPTOOL:-$HOME/.espressif/python_env/idf6.2_py3.14_env/bin/esptool}
CC="$XTENSA_BIN/xtensa-esp32s3-elf-gcc"

out=""
rtcache=""
quiet=0
prepare=0
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift 2 ;;
        -r) rtcache=$2; shift 2 ;;
        -q) quiet=1; shift ;;
        --prepare) prepare=1; shift ;;
        *) break ;;
    esac
done
if [ "$prepare" = 1 ] && [ -z "$rtcache" ]; then
    echo "usage: $0 -r <runtime-cache-dir> --prepare" >&2
    exit 2
fi
if [ "$prepare" = 0 ] && { [ -z "$out" ] || [ $# -eq 0 ]; }; then
    echo "usage: $0 [-q] [-r <runtime-cache-dir>] -o <out_dir>/<name> <source>..." >&2
    exit 2
fi

# --longcalls: CALL8 reaches +-512 KB, relaxed to L32R+CALLX8 when a target is further away.
# --auto-litpools is NOT used: literals go to .literal sections, which the link script puts in
# front of .text (L32R only reaches backwards, 256 KB).
ASFLAGS="-c -mlongcalls ${BOARD_ASFLAGS:-}"
# C wrappers: freestanding (no C library is linked; rt_ffi.S provides memcpy/memmove/memset/memcmp/
# strlen), one section per function so --gc-sections keeps only what the program calls, literals in
# .literal sections as for the runtime. A wrapper's own directory is on the include path.
CFLAGS="-c -mlongcalls -Os -ffreestanding -ffunction-sections -fdata-sections -Wall -Wextra ${BOARD_CFLAGS:-}"
ffi_defsym=""
[ -n "${BOARD_FFI_STACK:-}" ] && ffi_defsym="-Wl,--defsym,_silica_ffi_stack_req=$BOARD_FFI_STACK"

RUNTIME_SOURCES="rt_vectors.S rt_start.S rt_console.S rt_heap.S rt_frame.S rt_state.S rt_board.S rt_device.S rt_string.S rt_list.S rt_transport.S rt_float.S rt_ordering.S rt_actors.S rt_supervisors.S rt_ffi.S"

# Runtime objects: from the cache (assembled only when missing or older than the source; written
# to a temporary name and renamed, so a concurrent reader never sees a partial object), or fresh.
objs=""
if [ -n "$rtcache" ]; then
    mkdir -p "$rtcache"
    for f in $RUNTIME_SOURCES; do
        obj="$rtcache/${f%.S}.o"
        if [ ! -f "$obj" ] || [ "$RT/$f" -nt "$obj" ]; then
            "$CC" $ASFLAGS "$RT/$f" -o "$obj.tmp.$$" && mv "$obj.tmp.$$" "$obj"
        fi
        objs="$objs $obj"
    done
    [ "$prepare" = 1 ] && exit 0
fi

mkdir -p "$(dirname "$out")"
objdir="$out.objs"
rm -rf "$objdir"
mkdir -p "$objdir"

n=0
if [ -z "$rtcache" ]; then
    for f in $RUNTIME_SOURCES; do
        n=$((n + 1))
        obj="$objdir/$n.${f%.S}.o"
        "$CC" $ASFLAGS "$RT/$f" -o "$obj"
        objs="$objs $obj"
    done
fi
libs=""
for src in "$@"; do
    n=$((n + 1))
    base=$(basename "$src")
    obj="$objdir/$n.${base%.*}.o"
    case "$src" in
        *.sams) "$CC" $ASFLAGS -x assembler "$src" -o "$obj" ;;
        *.c)    "$CC" $CFLAGS -I"$(dirname "$src")" "$src" -o "$obj" ;;
        *.o)    obj=$src ;;
        *.a)    libs="$libs $src"; continue ;;
        *)      "$CC" $ASFLAGS "$src" -o "$obj" ;;
    esac
    objs="$objs $obj"
done

# BOARD_FLASH_FILES: the files whose code and constants run from flash (flash_layout.py)
# BOARD_FLASH_IRAM=1: their code marked for RAM (.iram1) as well
ldscript="$RT/silica_esp32s3.ld"
if [ -n "${BOARD_FLASH_FILES:-}" ]; then
    ldscript="$objdir/silica_esp32s3_flash.ld"
    # shellcheck disable=SC2086
    "${BOARD_PYTHON:-python3}" "$HERE/flash_layout.py" script ${BOARD_FLASH_IRAM:+--iram} "$RT/silica_esp32s3.ld" "$ldscript" $BOARD_FLASH_FILES
fi

link() {   # the --defsym options must precede -T: the script tests DEFINED() on them
    "$CC" -nostdlib -nostartfiles -Wl,--gc-sections $ffi_defsym "$@" ${BOARD_LDFLAGS:-} -Wl,-T,"$ldscript" \
        -Wl,-Map,"$out.map" -o "$out.elf" $objs -Wl,--start-group $libs -lgcc -Wl,--end-group
}

# Pass 1: small main stacks, only to measure. Pass 2: main's stacks and the runtime reserve from
# the bound, or the script's defaults (the code's addresses must not move between the passes: the
# bound was taken from pass 1; the stack sizes move only the heap/stack boundary). Measuring with
# the 128 KB + 64 KB defaults made a large but legal image fail the linker's heap-room assertion
# before its stack bound was ever taken.
link -Wl,--defsym,_silica_main_stack_req=4096 -Wl,--defsym,_silica_main_aux_req=1024
PY=${BOARD_PYTHON:-python3}
bound=$("$PY" "$HERE/main_stack_bound.py" --objdump "$XTENSA_BIN/xtensa-esp32s3-elf-objdump" "$out.elf") || {
    echo "main_stack_bound.py failed for $out.elf" >&2; exit 1; }
main1=$("$XTENSA_BIN/xtensa-esp32s3-elf-nm" "$out.elf" | awk '$3 == "_silica_iram_end" {print $1}')
status=$(printf '%s\n' "$bound" | sed -n 's/^status //p')
machine=$(printf '%s\n' "$bound" | sed -n 's/^machine //p')
aux=$(printf '%s\n' "$bound" | sed -n 's/^aux //p')
rt_depth=$(printf '%s\n' "$bound" | sed -n 's/^rt_depth //p')
[ "$rt_depth" -lt 64 ] && rt_depth=64        # the overflow handlers' own two frames
# room on every stack for an interrupt handler of foreign code, which runs on the stack it interrupts
rt_depth=$(( rt_depth + ${BOARD_STACK_ALLOWANCE:-0} ))
size_with_margin() {                         # bound -> bound + max(bound/4, 128) + guard 64, up to 64
    m=$(( $1 / 4 )); [ "$m" -lt 128 ] && m=128
    echo $(( ( $1 + m + 64 + 63 ) / 64 * 64 ))
}
case "$status $aux" in
    "bounded "[0-9]*)
        stack=$(size_with_margin "$machine")
        auxsz=$(size_with_margin "$aux")
        [ "$auxsz" -lt 256 ] && auxsz=256
        link -Wl,--defsym,_silica_main_stack_req=$stack -Wl,--defsym,_silica_main_aux_req=$auxsz \
             -Wl,--defsym,_silica_rt_depth_req=$rt_depth
        printf 'main_stack %d\nmain_aux %d\nbound_machine %d\nbound_aux %d\nrt_depth %d\nstatus bounded\n' \
            "$stack" "$auxsz" "$machine" "$aux" "$rt_depth" > "$out.stack"
        ;;
    "bounded unbounded"*)
        # only the auxiliary stack has no bound (a frame allocation or an evacuation of run-time
        # size): the machine stack keeps its bound, the auxiliary stack takes 32 KB (see the header)
        stack=$(size_with_margin "$machine")
        auxsz=$(( ${BOARD_MAIN_AUX_UNBOUNDED:-0x8000} ))
        link -Wl,--defsym,_silica_main_stack_req=$stack -Wl,--defsym,_silica_main_aux_req=$auxsz \
             -Wl,--defsym,_silica_rt_depth_req=$rt_depth
        printf 'main_stack %d\nmain_aux %d\nbound_machine %d\nbound_aux %s\nrt_depth %d\nstatus %s\n' \
            "$stack" "$auxsz" "$machine" "$aux" "$rt_depth" "aux $aux" > "$out.stack"
        ;;
    *)
        # unbounded (recursion from main, a call through a function value, or an untracked SP
        # store): the script's defaults stay; the reserve is still exact for this image
        # the machine stack keeps 128 KB; the auxiliary stack takes 32 KB (see the header)
        stack=$(( 0x20000 )); auxsz=$(( ${BOARD_MAIN_AUX_UNBOUNDED:-0x8000} ))
        link -Wl,--defsym,_silica_main_aux_req=$auxsz -Wl,--defsym,_silica_rt_depth_req=$rt_depth
        reason=$status; case "$aux" in unbounded*) [ "$status" = bounded ] && reason="aux $aux" ;; esac
        printf 'main_stack %d\nmain_aux %d\nbound_machine %s\nbound_aux %s\nrt_depth %d\nstatus %s\n' \
            "$stack" "$auxsz" "$machine" "$aux" "$rt_depth" "$reason" > "$out.stack"
        ;;
esac
main2=$("$XTENSA_BIN/xtensa-esp32s3-elf-nm" "$out.elf" | awk '$3 == "_silica_iram_end" {print $1}')
if [ "$main1" != "$main2" ]; then
    echo "build_image: the code moved between the two links ($main1 -> $main2); the bound was taken from the first" >&2
    exit 1
fi

if [ -n "${BOARD_FLASH_FILES:-}" ]; then
    # the RAM part as the ROM loads it, then the constants and the code where the program maps them
    OBJCOPY="$XTENSA_BIN/xtensa-esp32s3-elf-objcopy"
    "$OBJCOPY" -O binary -j .flash.text "$out.elf" "$out.flash_text.bin"
    "$OBJCOPY" -O binary -j .flash.rodata "$out.elf" "$out.flash_rodata.bin"
    "${BOARD_PYTHON:-python3}" "$HERE/flash_layout.py" ram "$out.elf" "$out.ram.elf"
    "$ESPTOOL" --chip esp32s3 elf2image --flash-mode dio --flash-freq 80m --flash-size 2MB \
        -o "$out.ram.bin" "$out.ram.elf" >/dev/null
    "${BOARD_PYTHON:-python3}" "$HERE/flash_layout.py" merge "$out.ram.bin" "$out.flash_rodata.bin" "$out.flash_text.bin" "$out.bin"
else
    "$ESPTOOL" --chip esp32s3 elf2image --flash-mode dio --flash-freq 80m --flash-size 2MB \
        -o "$out.bin" "$out.elf" >/dev/null
fi

[ "$quiet" = 1 ] && exit 0
"$XTENSA_BIN/xtensa-esp32s3-elf-size" -A "$out.elf" | awk '/^\.(iram0|dram0|flash)/ {printf "  %-16s %7d bytes @ %s\n", $1, $2, sprintf("0x%x", $3)}'
hs=$("$XTENSA_BIN/xtensa-esp32s3-elf-nm" "$out.elf" | awk '$3 == "_silica_heap_start" {print $1}')
he=$("$XTENSA_BIN/xtensa-esp32s3-elf-nm" "$out.elf" | awk '$3 == "_silica_heap_end" {print $1}')
heap=$(( 0x$he - 0x$hs ))
echo "  main stacks: machine $stack aux $auxsz ($(sed -n 's/^status //p' "$out.stack"); bound $machine/$aux, runtime reserve $rt_depth)${heap:+; heap $heap bytes}"
echo "  image: $out.bin"
