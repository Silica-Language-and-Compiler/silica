#!/bin/bash
# Xtensa toolchain, esptool, and Espressif's qemu-system-xtensa for the ESP32-S3 trial shards.
# Supported hosts: macOS arm64 (aarch64-apple-darwin), Linux arm64 (aarch64-linux-gnu) and
# Linux x86_64 (x86_64-linux-gnu). macOS fixes up Homebrew dylibs; Linux installs qemu's shared
# libraries and python3-venv via apt. A stamp (which includes the host triple) skips the
# download when the cache already has this set for this host.
# Exports XTENSA_BIN, ESPTOOL, BOARD_PYTHON, SILICA_QEMU, and SILICA_BOARD_EMULATOR.

set -euo pipefail

root="${SILICA_ESP32_TOOLS:?}"
case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) host=aarch64-apple-darwin ;;
    Linux/aarch64 | Linux/arm64) host=aarch64-linux-gnu ;;
    Linux/x86_64 | Linux/amd64) host=x86_64-linux-gnu ;;
    *)
        echo "unsupported host $(uname -s)/$(uname -m); supported: macOS arm64, Linux aarch64, Linux x86_64" >&2
        exit 1
        ;;
esac
case "$host" in *-linux-gnu) is_linux=1 ;; *) is_linux=0 ;; esac

stamp_text="xtensa-esp-16.1.0_20260609 qemu-esp-develop-9.2.2-20261109 esptool-5.4.0 $host"
xtensa_url="https://github.com/espressif/crosstool-NG/releases/download/esp-16.1.0_20260609/xtensa-esp-elf-16.1.0_20260609-$host.tar.xz"
qemu_url="https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-xtensa-softmmu-esp_develop_9.2.2_20261109-$host.tar.xz"

# Run a command as root, using sudo only when not already root.
as_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

# Install the given apt packages that are not yet installed (Linux only).
apt_ensure() {
    local pkg need=()
    for pkg in "$@"; do
        dpkg -s "$pkg" >/dev/null 2>&1 || need+=("$pkg")
    done
    if [ "${#need[@]}" -gt 0 ]; then
        echo "installing apt packages: ${need[*]}"
        as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
        as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${need[@]}"
    fi
}

mkdir -p "$root"

first_file() {
    local found="" path
    while IFS= read -r path; do
        found=$path
        break
    done < <(find "$1" -name "$2" -type f)
    printf '%s\n' "$found"
}

ready() {
    [ -f "$root/stamp" ] && [ "$(cat "$root/stamp")" = "$stamp_text" ] \
        && [ -n "$(first_file "$root/xtensa" xtensa-esp32s3-elf-gcc)" ] \
        && [ -n "$(first_file "$root/qemu" qemu-system-xtensa)" ] \
        && "$root/py/bin/python" -c "import esptool, serial" >/dev/null 2>&1
}

fetch() {
    url=$1
    dir=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    archive="${RUNNER_TEMP}/$(basename "$url")"
    curl -fL --retry 5 --retry-delay 2 -o "$archive" "$url"
    tar -xJf "$archive" -C "$dir"
    rm -f "$archive"
}

if ready; then
    echo "ESP32 emulator tools are already installed"
else
    fetch "$xtensa_url" "$root/xtensa"
    fetch "$qemu_url" "$root/qemu"
    rm -rf "$root/py"
    if [ "$is_linux" = 1 ] && ! python3 -c "import ensurepip" >/dev/null 2>&1; then
        apt_ensure python3-venv
    fi
    python3 -m venv "$root/py"
    "$root/py/bin/pip" install --disable-pip-version-check "esptool==5.4.0" pyserial
    printf '%s\n' "$stamp_text" > "$root/stamp"
fi

gcc=$(first_file "$root/xtensa" xtensa-esp32s3-elf-gcc)
qemu=$(first_file "$root/qemu" qemu-system-xtensa)
if [ -z "$gcc" ] || [ -z "$qemu" ]; then
    echo "toolchain or qemu did not unpack (gcc=${gcc:-missing} qemu=${qemu:-missing})" >&2
    exit 1
fi
# The venv's python is a symlink to the runner's own interpreter, which this user may not chmod
# ("Operation not permitted" on a hosted runner); venv already made it executable.
chmod +x "$gcc" "$qemu" "$root/py/bin/esptool"

if [ "$is_linux" = 1 ]; then
    # Espressif's Linux qemu-system-xtensa links these system libraries dynamically.
    apt_ensure libgcrypt20 libglib2.0-0 libpixman-1-0 libsdl2-2.0-0 libslirp0
else
    # Espressif's macOS qemu-system-xtensa links Homebrew dylibs by absolute path
    # (/opt/homebrew/opt/<formula>/lib/..., e.g. pixman, libgcrypt, sdl2-compat). They live outside
    # the cached tool directory, so install whichever are missing on every run; without them dyld
    # aborts QEMU at load (SIGABRT, "qemu exited before the console opened (status -6)").
    missing=()
    while IFS= read -r formula; do
        [ -n "$formula" ] && [ ! -d "/opt/homebrew/opt/$formula" ] && missing+=("$formula")
    done < <(otool -L "$qemu" | sed -n 's|^[[:space:]]*/opt/homebrew/opt/\([^/]*\)/.*|\1|p' | sort -u)
    if [ "${#missing[@]}" -gt 0 ]; then
        echo "installing the Homebrew libraries qemu links against: ${missing[*]}"
        HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 \
            brew install "${missing[@]}"
    fi
fi
"$qemu" --version || { echo "qemu-system-xtensa does not start (see the loader message above)" >&2; exit 1; }

{
    echo "XTENSA_BIN=$(dirname "$gcc")"
    echo "ESPTOOL=$root/py/bin/esptool"
    echo "BOARD_PYTHON=$root/py/bin/python"
    echo "SILICA_QEMU=$qemu"
    echo "SILICA_BOARD_EMULATOR=qemu"
} >> "${GITHUB_ENV:?}"
echo "XTENSA_BIN=$(dirname "$gcc")"
echo "SILICA_QEMU=$qemu"
