#!/bin/sh
# Compiles and links every program in one work directory (made by gen.py).
#   ./build.sh WORKDIR
# The compiler is $SILICA_COMPILER, default <repo>/binaries/silica-compiler. Hosted hosts only
# (apple_silicon_mac, linux_aarch64, linux_x86_64); run it on the machine being measured.
set -e
APP=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$APP/../.." && pwd)
COMPILER="${SILICA_COMPILER:-$REPO/binaries/silica-compiler}"
[ $# -eq 1 ] || { echo "usage: build.sh WORKDIR" >&2; exit 2; }
[ -x "$COMPILER" ] || { echo "no compiler at $COMPILER (set SILICA_COMPILER)" >&2; exit 2; }
W="$1"
[ -f "$W/names.txt" ] || { echo "$W/names.txt missing (run gen.py first)" >&2; exit 2; }
cp "$REPO/compiler/stdlib/Supervisor.silica" "$REPO/trials/lib_trial_support/trial_support_int64.silica" "$W/"
{ echo Supervisor.silica; echo trial_support_int64.silica; sed 's/$/.silica/' "$W/names.txt"; } > "$W/silica.config"
cd "$W"
rm -f ./*.sams ./*.o ./*.iface
# The compiler handles one unit per run and exits 75 or 76 when there is more to do.
while true; do
    ec=0; "$COMPILER" > compile.log 2>&1 || ec=$?
    [ $ec -eq 0 ] && break
    [ $ec -eq 75 ] || [ $ec -eq 76 ] || { tail -n 20 compile.log; echo "compile failed (exit $ec)" >&2; exit $ec; }
done
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) CC=clang; LINK="-Wl,-e,main" ;;
    Linux-*) CC=cc; LINK="-no-pie -rdynamic -Wl,-z,relro -Wl,-z,now -lpthread" ;;
    *) echo "unsupported host" >&2; exit 2 ;;
esac
for s in __silica_runtime Supervisor trial_support_int64; do $CC -c -x assembler $s.sams -o $s.o; done
for f in $(cat names.txt); do
    $CC -c -x assembler $f.sams -o $f.o
    $CC $f.o __silica_runtime.o trial_support_int64.o Supervisor.o -o $f $LINK
done
echo "built $(wc -l < names.txt) programs in $W"
