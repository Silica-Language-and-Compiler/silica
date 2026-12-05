#!/bin/sh
# Builds the x86_zeroing_methods benchmark into build/zeroing (gcc -O2, no -mavx2: the AVX2 and CLZERO
# routines are assembler in the one C file, so the binary starts on any x86-64 CPU).
#   ./build.sh
set -e
. "$(dirname "$0")/lib.sh"
mkdir -p "$APP/build"
gcc -O2 -Wall -o "$OUT" "$APP/zeroing.c"
echo "built $OUT"
