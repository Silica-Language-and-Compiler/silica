# Sourced by build.sh, run.sh and record.sh: resolves the host, the programs, the sizes and the paths.
# Hosted hosts only: Darwin-arm64 (apple_silicon_mac), Linux-x86_64 (linux_x86_64), Linux-aarch64
# (linux_aarch64). Every script runs natively on the machine being measured.
APP=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$APP/../.." && pwd)
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) HOST=apple_silicon_mac; IS_LINUX=0 ;;
    Linux-x86_64) HOST=linux_x86_64; IS_LINUX=1 ;;
    Linux-aarch64|Linux-arm64) HOST=linux_aarch64; IS_LINUX=1 ;;
    *) echo "unsupported host $(uname -s)-$(uname -m)" >&2; exit 2 ;;
esac
# Both programs spawn with the default policies; the second gives every actor a record as state.
PROGRAMS="${PROGRAMS:-million_default_spawns million_one_record_actors}"
# Sizes (multiples of 1000, the spawner's batch). The million is for macOS and nix; pix has less RAM and
# gets the smaller sizes unless SIZES says otherwise.
if [ -z "${SIZES:-}" ]; then
    case "$HOST" in
        linux_aarch64) SIZES="1000 100000" ;;
        *) SIZES="1000 100000 1000000" ;;
    esac
fi
REPEATS="${REPEATS:-5}"
BUILD="$APP/build/$HOST"
