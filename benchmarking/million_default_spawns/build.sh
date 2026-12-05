#!/bin/sh
# Builds each program at each size into build/<host>/<program>_<N>/prog, with the compiler you name.
#   ./build.sh <compiler> [sizes...]
# <compiler> is a path; the published compiler is never assumed. sizes default to SIZES of lib.sh
# (1000 100000 1000000 on the Mac and nix; 1000 100000 on pix). PROGRAMS and SIZES may be set in the
# environment. Each size is one build: the body of target_count() in the source is replaced by N.
set -e
. "$(dirname "$0")/lib.sh"
[ $# -ge 1 ] || { echo "usage: build.sh <compiler> [sizes...]" >&2; exit 2; }
COMPILER="$1"; shift
[ $# -eq 0 ] || SIZES="$*"
[ -x "$COMPILER" ] || { echo "no compiler at $COMPILER" >&2; exit 2; }
case "$COMPILER" in /*) ;; *) COMPILER="$PWD/$COMPILER" ;; esac
mkdir -p "$BUILD"
if command -v md5sum >/dev/null 2>&1; then sum=$(md5sum "$COMPILER" | cut -d' ' -f1); else sum=$(md5 -q "$COMPILER"); fi
printf '%s\n' "$COMPILER" > "$BUILD/compiler.path"
printf '%s\n' "$sum" > "$BUILD/compiler.md5"
for p in $PROGRAMS; do
    for n in $SIZES; do
        [ $((n % 1000)) -eq 0 ] || { echo "size $n is not a multiple of 1000" >&2; exit 2; }
        d="$BUILD/${p}_$n"
        mkdir -p "$d"; rm -f "$d"/*.sams "$d"/*.o "$d"/*.iface "$d"/prog
        # Replace the line after "fn target_count() -> int64 {" (the literal 1000).
        awk -v n="$n" '/^fn target_count\(\)/ {f=1} f && /^    [0-9]+$/ {print "    " n; f=0; next} {print}' "$APP/$p.silica" > "$d/main.silica"
        echo main.silica > "$d/silica.config"
        ( cd "$d"
          # The compiler handles one unit per run and exits 75 or 76 when there is more to do.
          while true; do
              ec=0; "$COMPILER" > compile.log 2>&1 || ec=$?
              [ $ec -eq 0 ] && break
              [ $ec -eq 75 ] || [ $ec -eq 76 ] || { cat compile.log; echo "compile of $p at $n failed (exit $ec)" >&2; exit $ec; }
          done
          case "$HOST" in
              apple_silicon_mac)
                  for f in main __silica_runtime; do clang -c -x assembler $f.sams -o $f.o; done
                  clang main.o __silica_runtime.o -o prog -Wl,-e,main ;;
              *)
                  for f in main __silica_runtime; do cc -c -x assembler $f.sams -o $f.o; done
                  cc main.o __silica_runtime.o -o prog -no-pie -rdynamic -Wl,-z,relro -Wl,-z,now -lpthread ;;
          esac )
        echo "built $d/prog"
    done
done
echo "compiler $COMPILER md5 $sum"
