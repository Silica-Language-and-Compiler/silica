#!/bin/bash
# arm-none-eabi toolchain and qemu-system-arm (>= 9.1, machine b-l475e-iot01a) for the
# STM32-L476RG_raw trial shards.
#   macOS: Homebrew's qemu, arm-none-eabi-gcc and arm-none-eabi-binutils.
#   Linux: apt's gcc-arm-none-eabi and binutils-arm-none-eabi (build_image.sh links only libgcc,
#          so no newlib), and qemu-system-arm built from a pinned release tarball, because
#          Ubuntu 24.04's apt qemu (8.2) predates the STM32L4x5 model. The build goes into
#          $SILICA_STM32_TOOLS/qemu; a stamp skips it when the cache already has this version.
# Exports SILICA_QEMU_ARM, ARM_BIN, and SILICA_BOARD_EMULATOR to $GITHUB_ENV, then runs the
# board runner's --probe.

set -euo pipefail

qemu_version="10.2.2"
qemu_url="https://download.qemu.org/qemu-${qemu_version}.tar.xz"
stamp_text="qemu-${qemu_version} arm-softmmu minimal-v1"

repo="$(cd "$(dirname "$0")/../.." && pwd)"

if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
else
    SUDO="sudo"
fi

apt_install() {
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

case "$(uname -s)" in
Darwin)
    brew install qemu arm-none-eabi-gcc arm-none-eabi-binutils
    qemu="$(command -v qemu-system-arm)"
    ;;
Linux)
    root="${SILICA_STM32_TOOLS:?}"
    mkdir -p "$root"
    qemu="$root/qemu/bin/qemu-system-arm"

    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update
    # Toolchain, and the shared libraries the built qemu loads (needed on cache hits too).
    apt_install gcc-arm-none-eabi binutils-arm-none-eabi libglib2.0-0 libpixman-1-0 libfdt1

    ready() {
        [ -f "$root/stamp" ] && [ "$(cat "$root/stamp")" = "$stamp_text" ] \
            && [ -x "$qemu" ] && "$qemu" --version >/dev/null 2>&1 \
            && "$qemu" -machine help 2>/dev/null | grep -q '^b-l475e-iot01a '
    }

    if ready; then
        echo "qemu-system-arm ${qemu_version} is already built"
    else
        apt_install build-essential ninja-build pkg-config libglib2.0-dev libpixman-1-dev libfdt-dev \
            flex bison python3 python3-venv python3-pip xz-utils curl ca-certificates
        work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/qemu-build.XXXXXX")"
        trap 'rm -rf "$work"' EXIT
        curl -fL --retry 5 --retry-delay 2 -o "$work/qemu.tar.xz" "$qemu_url"
        tar -xJf "$work/qemu.tar.xz" -C "$work"
        rm -rf "$root/qemu"
        mkdir -p "$work/build"
        (
            cd "$work/build"
            "../qemu-${qemu_version}/configure" \
                --prefix="$root/qemu" \
                --target-list=arm-softmmu \
                --disable-docs --disable-user --disable-tools --disable-guest-agent \
                --disable-gtk --disable-sdl --disable-vnc --disable-opengl --disable-curses \
                --disable-kvm --disable-xen --disable-slirp --disable-download \
                --disable-werror
            make -j"$(nproc)"
            make install
        )
        rm -f "$root/stamp"
        "$qemu" --version >/dev/null
        printf '%s\n' "$stamp_text" > "$root/stamp"
        rm -rf "$work"
        trap - EXIT
    fi
    ;;
*)
    echo "unsupported OS: $(uname -s)" >&2
    exit 1
    ;;
esac

gcc="$(command -v arm-none-eabi-gcc)"
arm_bin="$(dirname "$gcc")"
"$qemu" --version | head -n 1
"$gcc" --version | head -n 1
"$qemu" -machine help | grep '^b-l475e-iot01a ' \
    || { echo "$qemu has no b-l475e-iot01a machine (needs QEMU 9.1 or later)" >&2; exit 1; }

if [ -n "${GITHUB_ENV:-}" ]; then
    {
        echo "SILICA_QEMU_ARM=$qemu"
        echo "ARM_BIN=$arm_bin"
        echo "SILICA_BOARD_EMULATOR=qemu"
    } >> "$GITHUB_ENV"
fi

SILICA_BOARD_EMULATOR=qemu SILICA_QEMU_ARM="$qemu" ARM_BIN="$arm_bin" \
    python3 "$repo/compiler/src/emitter/STM32-L476RG_raw/board/tools/run_on_board.py" --probe
