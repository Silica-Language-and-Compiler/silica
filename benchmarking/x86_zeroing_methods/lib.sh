# Sourced by build.sh, run.sh and record.sh: resolves paths and checks the host (Linux x86-64 only).
APP=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$APP/../.." && pwd)
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) ;;
    *) echo "x86_zeroing_methods runs on Linux x86-64 only; this host is $(uname -s)-$(uname -m)" >&2; exit 2 ;;
esac
OUT="$APP/build/zeroing"
