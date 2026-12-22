#!/usr/bin/env bash
# build_image.sh: link a compiled Silica program into a UEFI application for x86_64-pc_uefi.
#
#   build_image.sh <build-dir> <out.efi>
#   build_image.sh [-q] [-r <runtime-cache-dir>] -o <out-dir>/<name> <source>...
#   build_image.sh -r <runtime-cache-dir> --prepare
#
# The first form takes every *.sams in <build-dir> (__silica_runtime.sams among them), as a `silica build`
# leaves them in .silica-build/<name>/. The second is the board interface the trial harness uses
# (trials/targets/board_suite.sh), as the ESP32-S3_raw and STM32-L476RG_raw packs have it: the sources are
# .sams emitted by an x86_64-pc_uefi compiler (the program's units and __silica_runtime.sams), .S/.s assembly and
# .o objects; it writes <name>.efi and <name>.elf. -r keeps the assembled pack runtime (board/runtime/rt_uefi_*.S)
# in <runtime-cache-dir> and reuses it, reassembling a file only when its source is newer; --prepare fills the
# cache and exits (the harness prepares it once, before any parallel use). -q prints nothing on success.
#
# The units are assembled as ELF, linked with the pack's start code and OS services (board/runtime) by
# silica_pc_uefi.ld into a static position-independent executable, checked, and converted to PE32+ by objcopy
# (target sheet, decision D-Q3). Runs on a Linux host with clang and GNU binutils (decision D-Q8: nix).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the trial harness runs it with sh (dash on Ubuntu)
set -euo pipefail

die() { echo "build_image: $*" >&2; exit 1; }

here="$(cd "$(dirname "$0")" && pwd)"
runtime="$here/../runtime"
quiet=0 cache="" outbase="" prepare=0
sources=()
if [ $# -eq 2 ] && [ -d "$1" ]; then
  shopt -s nullglob
  sources=("$1"/*.sams)
  shopt -u nullglob
  [ ${#sources[@]} -gt 0 ] || die "no .sams units in $1"
  out="$2"
else
  while [ $# -gt 0 ]; do
    case "$1" in
      -q) quiet=1; shift ;;
      -r) cache="${2:?-r needs a directory}"; shift 2 ;;
      -o) outbase="${2:?-o needs <out-dir>/<name>}"; shift 2 ;;
      --prepare) prepare=1; shift ;;
      -*) die "unknown option $1" ;;
      *) sources+=("$1"); shift ;;
    esac
  done
  if [ "$prepare" = 0 ]; then
    [ -n "$outbase" ] || die "usage: build_image.sh [-q] [-r <cache>] -o <out-dir>/<name> <source>... | -r <cache> --prepare | <build-dir> <out.efi>"
    [ ${#sources[@]} -gt 0 ] || die "no sources"
    out="$outbase.efi"
  fi
fi
[ "$prepare" = 1 ] || mkdir -p "$(dirname "$out")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The pack's runtime: assembled into the cache (when -r) or the work directory.
rt_dir="${cache:-$work/rt}"
mkdir -p "$rt_dir"
rt_objects=()
for src in "$runtime"/rt_uefi_*.S; do
  obj="$rt_dir/$(basename "${src%.S}").o"
  if [ ! -f "$obj" ] || [ "$src" -nt "$obj" ]; then
    clang -c -o "$obj.tmp.$$" "$src" && mv -f "$obj.tmp.$$" "$obj"
  fi
  rt_objects+=("$obj")
done
[ "$prepare" = 0 ] || exit 0

objects=()
n=0
for unit in "${sources[@]}"; do
  n=$((n + 1))
  obj="$work/$n.$(basename "${unit%.*}").o"
  case "$unit" in
    *.sams) clang -c -x assembler -o "$obj" "$unit" ;;
    *.S|*.s) clang -c -o "$obj" "$unit" ;;
    *.o) cp "$unit" "$obj" ;;
    *) die "unsupported source $unit (.sams, .S, .s and .o only)" ;;
  esac
  objects+=("$obj")
done
objects+=("${rt_objects[@]}")

# The symbol table dladdr searches (rt_uefi_libc.S): every function, sorted by address. A first link without it
# gives the addresses; the table is data, placed after all code, so the second link moves no function (checked).
symtab_obj() {   # symtab_obj <elf or ""> <out.o>
  local src="$work/symtab.S"
  {
    echo '    .section .rodata.silica_symtab, "a"'
    echo '    .p2align 3'
    echo '    .globl silica_plat_symtab_count'
    echo 'silica_plat_symtab_count:'
    if [ -n "$1" ]; then
      nm -n --defined-only "$1" | awk '$2 ~ /^[tT]$/ && $3 !~ /^\./ { n++ } END { printf "    .quad %d\n", n }'
      echo '    .globl silica_plat_symtab'
      echo 'silica_plat_symtab:'
      nm -n --defined-only "$1" | awk '$2 ~ /^[tT]$/ && $3 !~ /^\./ { printf "    .quad 0x%s, .Lsym%d\n", $1, n++ }'
      nm -n --defined-only "$1" | awk '$2 ~ /^[tT]$/ && $3 !~ /^\./ { printf ".Lsym%d: .asciz \"%s\"\n", n++, $3 }'
    else
      echo '    .quad 0'
      echo '    .globl silica_plat_symtab'
      echo 'silica_plat_symtab:'
    fi
    echo '    .section .note.GNU-stack, "", @progbits'
  } > "$src"
  clang -c -o "$2" "$src"
}

link() {   # link <out.elf> <symtab.o>
  ld -static -pie --no-dynamic-linker -nostdlib -Bsymbolic -z norelro -z noexecstack \
     -T "$runtime/silica_pc_uefi.ld" -o "$1" "${objects[@]}" "$2" \
    || die "link failed (an undefined symbol is a service rt_uefi_platform.S must provide or stub)"
}

symtab_obj "" "$work/symtab0.o"
link "$work/first.elf" "$work/symtab0.o"
symtab_obj "$work/first.elf" "$work/symtab.o"
elf="$work/program.elf"
link "$elf" "$work/symtab.o"
cmp -s <(nm -n --defined-only "$work/first.elf" | awk '$2 ~ /^[tT]$/') <(nm -n --defined-only "$elf" | awk '$2 ~ /^[tT]$/') \
  || die "the second link moved a function; the symbol table would be wrong"

# The start code applies only R_X86_64_RELATIVE relocations and assumes a TLS segment aligned to 64.
others="$(readelf -rW "$elf" | awk '/R_X86_64_/ && $3 != "R_X86_64_RELATIVE" {print $3}' | sort -u)"
[ -z "$others" ] || die "relocations other than R_X86_64_RELATIVE: $others"
tls_align="$(readelf -lW "$elf" | awk '$1 == "TLS" {print $NF}')"
[ -z "$tls_align" ] || [ "$tls_align" = "0x40" ] || die "TLS segment alignment is $tls_align, not 0x40"

objcopy -j .text -j .reloc -j .data -j .tdata -j .dynamic -j .rela -j .dynsym \
        --target efi-app-x86_64 --subsystem=10 "$elf" "$out"
cp "$elf" "${out%.efi}.elf"   # kept beside the image, for mapping addresses to symbols
[ "$quiet" = 1 ] || echo "build_image: $out ($(stat -c %s "$out") bytes, $(readelf -rW "$elf" | grep -c R_X86_64_RELATIVE) relocations)"
