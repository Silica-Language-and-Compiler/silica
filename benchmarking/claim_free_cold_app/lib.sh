# Sourced by build.sh, run.sh and record.sh: resolves the target and its paths.
# Targets: apple_silicon_mac, linux_aarch64, linux_x86_64 (hosted, natively on that host). Cache
# behaviour is the point of this benchmark, so there are no board targets.
APP=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$APP/../.." && pwd)
TARGET="${1:-}"
case "$TARGET" in
    apple_silicon_mac|linux_aarch64|linux_x86_64)
        case "$(uname -s)-$(uname -m)" in
            Darwin-arm64) HOST=apple_silicon_mac ;;
            Linux-aarch64|Linux-arm64) HOST=linux_aarch64 ;;
            Linux-x86_64) HOST=linux_x86_64 ;;
            *) HOST=unknown ;;
        esac
        [ "$HOST" = "$TARGET" ] || { echo "target $TARGET runs natively on its own host; this host is $HOST" >&2; exit 2; }
        COMPILER="${SILICA_COMPILER:-$REPO/binaries/silica-compiler}"
        OUT="$APP/build/$TARGET/claim_free_cold" ;;
    *) echo "usage: <script> apple_silicon_mac|linux_aarch64|linux_x86_64" >&2; exit 2 ;;
esac
