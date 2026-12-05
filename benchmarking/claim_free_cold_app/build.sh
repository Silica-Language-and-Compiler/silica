#!/bin/sh
# Builds the claim_free_cold benchmark for one hosted target into build/<target>/.
#   ./build.sh <target>
# target: apple_silicon_mac | linux_aarch64 | linux_x86_64 (build on that host). Produces
# build/<target>/claim_free_cold. Override the compiler with SILICA_COMPILER (default
# binaries/silica-compiler).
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
        clang main.o __silica_runtime.o -o claim_free_cold -Wl,-e,main ;;
    *)
        for f in main __silica_runtime; do cc -c -x assembler $f.sams -o $f.o; done
        cc main.o __silica_runtime.o -o claim_free_cold -no-pie -rdynamic -Wl,-z,relro -Wl,-z,now -lpthread ;;
esac
echo "built $OUT"
