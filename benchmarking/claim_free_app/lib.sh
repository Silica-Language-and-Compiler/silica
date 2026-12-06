# Sourced by build.sh, run.sh and record.sh: resolves the target and its paths.
# Targets: apple_silicon_mac, linux_aarch64, linux_x86_64 (hosted, natively on that host),
#          ESP32-S3_raw, STM32-L476RG_raw (bare metal; the default with no argument).
APP=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$APP/../.." && pwd)
TARGET="${1:-STM32-L476RG_raw}"
case "$TARGET" in
    apple_silicon_mac|linux_aarch64|linux_x86_64)
        KIND=hosted
        case "$(uname -s)-$(uname -m)" in
            Darwin-arm64) HOST=apple_silicon_mac ;;
            Linux-aarch64|Linux-arm64) HOST=linux_aarch64 ;;
            Linux-x86_64) HOST=linux_x86_64 ;;
            *) HOST=unknown ;;
        esac
        [ "$HOST" = "$TARGET" ] || { echo "target $TARGET runs natively on its own host; this host is $HOST" >&2; exit 2; }
        COMPILER="${SILICA_COMPILER:-$REPO/binaries/silica-compiler}"
        OUT="$APP/build/$TARGET/claim_free" ;;
    ESP32-S3_raw)
        KIND=board
        COMPILER="${SILICA_COMPILER:-$REPO/binaries/silica-compiler-ESP32-S3_raw}"
        BOARD="$REPO/compiler/src/emitter/ESP32-S3_raw/board"
        export BOARD_PORT="${BOARD_PORT:-/dev/cu.usbserial-120}"
        IMAGE="$APP/build/$TARGET/image/claim_free.bin"
        OUT="$IMAGE" ;;
    STM32-L476RG_raw)
        KIND=board
        COMPILER="${SILICA_COMPILER:-$REPO/binaries/silica-compiler-STM32-L476RG_raw}"
        BOARD="$REPO/compiler/src/emitter/STM32-L476RG_raw/board"
        IMAGE="$APP/build/$TARGET/image/claim_free.elf"
        OUT="$IMAGE" ;;
    *) echo "unknown target '$TARGET' (apple_silicon_mac linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw)" >&2; exit 2 ;;
esac
if [ "$KIND" = board ]; then
    export BOARD_PYTHON="${BOARD_PYTHON:-$HOME/.espressif/python_env/idf6.2_py3.14_env/bin/python}"
fi
