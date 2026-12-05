#!/bin/sh
# Builds the claim_free benchmark for one target into build/<target>/. Touches no board.
#   ./build.sh [target]
# target: apple_silicon_mac | linux_aarch64 | linux_x86_64 (build on that host) | ESP32-S3_raw |
#         STM32-L476RG_raw (default). Hosted targets produce build/<target>/claim_free; the boards a
#         RAM image build/<target>/image/claim_free.{bin,elf}.
# Override the compiler with SILICA_COMPILER. Default: binaries/silica-compiler on a hosted target,
# binaries/silica-compiler-<target> for a board (the file name sets the emit target, so keep it).
set -e
. "$(dirname "$0")/lib.sh"
[ -x "$COMPILER" ] || { echo "no compiler at $COMPILER (set SILICA_COMPILER)" >&2; exit 2; }
B="$APP/build/$TARGET"; rm -rf "$B"; mkdir -p "$B"
cp "$APP/main.silica" "$B/"; echo main.silica > "$B/silica.config"
cd "$B"
# The compiler handles one unit per run and exits 75 or 76 when there is more to do.
while true; do
    ec=0; "$COMPILER" || ec=$?
    [ $ec -eq 0 ] && break
    [ $ec -eq 75 ] || [ $ec -eq 76 ] || { echo "compile failed (exit $ec)" >&2; exit $ec; }
done
case "$TARGET" in
    apple_silicon_mac)
        for f in main __silica_runtime; do clang -c -x assembler $f.sams -o $f.o; done
        clang main.o __silica_runtime.o -o claim_free -Wl,-e,main ;;
    linux_aarch64|linux_x86_64)
        for f in main __silica_runtime; do cc -c -x assembler $f.sams -o $f.o; done
        # -z relro -z now: libc is bound at load, so no call from an actor's stack chunk runs the dynamic linker.
        cc main.o __silica_runtime.o -o claim_free -no-pie -rdynamic -Wl,-z,relro -Wl,-z,now -lpthread ;;
    *)
        sh "$BOARD/tools/build_image.sh" -o image/claim_free main.sams __silica_runtime.sams ;;
esac
echo "built $OUT"
