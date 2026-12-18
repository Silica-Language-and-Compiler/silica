#!/usr/bin/env bash

set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
ROOT_DIR="$(cd .. && pwd)"

# Versioned compilers look like either:
#   silica-<NNNNNN>-<kind>-<platform>   e.g. silica-999998-seed-macos-applesilicon
#   silica-<NNNNNN>-<platform>          e.g. silica-999991-macos-applesilicon
# Lower NNNNNN sorts first and is treated as the latest build.
#
# <platform> is a canonical host id (may contain hyphens). Optional <kind> is a
# single hyphen-free token (e.g. seed).

# Host platforms this script understands (must match detect_local_platform).
CANONICAL_PLATFORMS=$'macos-applesilicon\nmacos-x86_64\nlinux-aarch64\nlinux-x86_64'
# The one platform table wins when it is present.
if [[ -f "$ROOT_DIR/project_makefiles/platform/platforms.mk" ]]; then
    from_table="$(MAKEFLAGS= MAKELEVEL= make -s --no-print-directory -f "$ROOT_DIR/project_makefiles/platform/platforms.mk" platforms 2>/dev/null || true)"
    [[ -z "$from_table" ]] || CANONICAL_PLATFORMS="$from_table"
fi

is_canonical_platform() {
    local needle="$1"
    printf '%s\n' "$CANONICAL_PLATFORMS" | grep -Fxq -- "$needle"
}

# Print the canonical platform for a versioned filename, or return 1.
# Accepts silica-NNNNNN-<platform> and silica-NNNNNN-<kind>-<platform>.
platform_of_file() {
    local file="$1"
    local rest
    rest="$(printf '%s\n' "$file" | sed -nE 's/^silica-[0-9]{6}-(.+)$/\1/p')"
    if [[ -z "$rest" ]]; then
        return 1
    fi
    # Prefer the full remainder as platform (kind-optional form).
    if is_canonical_platform "$rest"; then
        printf '%s\n' "$rest"
        return 0
    fi
    # kind-platform: single-token kind, then canonical platform.
    if [[ "$rest" =~ ^[^-]+-(.+)$ ]]; then
        local maybe="${BASH_REMATCH[1]}"
        if is_canonical_platform "$maybe"; then
            printf '%s\n' "$maybe"
            return 0
        fi
    fi
    return 1
}

versioned_files="$(
    find . \
        -maxdepth 1 \
        -type f \
        -name 'silica-[0-9][0-9][0-9][0-9][0-9][0-9]-*' \
        -print |
        sed 's|^\./||' |
        LC_ALL=C sort
)"

if [[ -z "$versioned_files" ]]; then
    echo "No versioned silica compiler file was found in $(pwd)." >&2
    echo "Expected names like:" >&2
    echo "  silica-999998-seed-macos-applesilicon" >&2
    echo "  silica-999991-macos-applesilicon" >&2
    exit 1
fi

# Platforms present among versioned binaries (canonical ids only).
platforms="$(
    while IFS= read -r file; do
        platform_of_file "$file" || true
    done <<< "$versioned_files" |
        LC_ALL=C sort -u
)"

if [[ -z "$platforms" ]]; then
    echo "Found versioned silica files, but none match a known platform suffix." >&2
    echo "Expected names like:" >&2
    echo "  silica-999998-seed-macos-applesilicon" >&2
    echo "  silica-999991-macos-applesilicon" >&2
    echo >&2
    echo "Known platforms:" >&2
    printf '%s\n' "$CANONICAL_PLATFORMS" | sed 's/^/  - /' >&2
    echo >&2
    echo "Files found:" >&2
    printf '%s\n' "$versioned_files" | sed 's/^/  /' >&2
    exit 1
fi

platform_count="$(printf '%s\n' "$platforms" | grep -c .)"

# silica-compiler must resolve to a SELFHOST build and never to a seed. The two are not
# interchangeable: seed-compiler builds src, silica-compiler compiles applications and
# trials, and comparing the two is how miscompiles get found. Because a lower NNNNNN is newer and
# both kinds share one countdown, an unfiltered scan picks silica-<NNNNNN>-seed-<platform>
# whenever the seed is newer than the selfhost -- as it is at 999989-seed against 999990 -- and
# would silently compile everything with the wrong compiler.
#
# Only the kind-less form silica-<NNNNNN>-<platform> is a selfhost build. Anchoring both ends also
# rejects archived variants such as silica-999990-macos-applesilicon.smoke-aug6.
#
# Builds normally publish and link themselves through binaries/install_compiler.bash; this script
# is the recovery path for a missing or stale link.
is_selfhost_file() {
    local file="$1" platform="$2"
    [[ "$file" =~ ^silica-[0-9]{6}-${platform}$ ]]
}

# Newest selfhost binary for a platform: lowest NNNNNN.
latest_for_platform() {
    local platform="$1"
    local file plat
    while IFS= read -r file; do
        plat="$(platform_of_file "$file" || true)"
        if [[ "$plat" == "$platform" ]] && is_selfhost_file "$file" "$platform"; then
            printf '%s\n' "$file"
            return 0
        fi
    done <<< "$versioned_files"
    return 1
}

count_for_platform() {
    local platform="$1"
    local file plat
    local count=0
    while IFS= read -r file; do
        plat="$(platform_of_file "$file" || true)"
        if [[ "$plat" == "$platform" ]] && is_selfhost_file "$file" "$platform"; then
            count=$((count + 1))
        fi
    done <<< "$versioned_files"
    printf '%s\n' "$count"
}

platform_at_index() {
    local index="$1"
    printf '%s\n' "$platforms" | sed -n "${index}p"
}

platform_known() {
    local needle="$1"
    printf '%s\n' "$platforms" | grep -Fxq -- "$needle"
}

# Map this host to a silica platform id (e.g. macos-applesilicon).
# Returns 0 and prints the id when known; returns 1 when unsupported/unknown.
detect_local_platform() {
    local os arch distro id_like
    # The one platform table decides when it is present (project_makefiles/platform/platforms.mk);
    # the case statement below is the fallback for a checkout without it.
    local table="$ROOT_DIR/project_makefiles/platform/platforms.mk" from_table
    if [[ -f "$table" ]] && from_table="$(MAKEFLAGS= MAKELEVEL= make -s --no-print-directory -f "$table" host-platform 2>/dev/null)" && [[ -n "$from_table" ]]; then
        echo "$from_table"
        return 0
    fi
    os="$(uname -s)"
    arch="$(uname -m)"

    case "$os" in
        Darwin)
            case "$arch" in
                arm64)  echo "macos-applesilicon" ;;
                x86_64) echo "macos-x86_64" ;;
                *)      return 1 ;;
            esac
            ;;
        Linux)
            distro="unknown"
            id_like=""
            if [[ -r /etc/os-release ]]; then
                local ID="" ID_LIKE=""
                # shellcheck disable=SC1091
                . /etc/os-release
                distro="${ID:-unknown}"
                id_like="${ID_LIKE:-}"
            fi
            case "${distro}:${arch}" in
                debian:aarch64|ubuntu:aarch64)
                    echo "linux-aarch64"
                    ;;
                debian:x86_64|ubuntu:x86_64)
                    echo "linux-x86_64"
                    ;;
                *)
                    # Debian-family IDs (e.g. raspbian) via ID_LIKE.
                    case " ${id_like} " in
                        *" debian "*)
                            case "$arch" in
                                aarch64) echo "linux-aarch64" ;;
                                x86_64)  echo "linux-x86_64" ;;
                                *)       return 1 ;;
                            esac
                            ;;
                        *)
                            return 1
                            ;;
                    esac
                    ;;
            esac
            ;;
        *)
            return 1
            ;;
    esac
}

detected_platform=""
if detected_platform="$(detect_local_platform)"; then
    :
else
    detected_platform=""
fi

default_platform=""
if [[ -n "$detected_platform" ]] && platform_known "$detected_platform"; then
    default_platform="$detected_platform"
fi

print_usage() {
    cat <<EOF
Update the local silica-compiler symlink to the latest compiler for your
local host platform (the machine where the compiler runs).

This is NOT a cross-compile target. Choose the platform of this computer
so silica-compiler is a native binary you can execute locally.

When run with no argument, the script detects this host (macOS / Linux
distro + arch) and, if a matching binary platform exists, offers it as the
default — press Enter to accept.

Usage:
  $(basename -- "$0") [local-platform]

Accepted binary names:
  silica-<NNNNNN>-<kind>-<platform>   (e.g. silica-999998-seed-macos-applesilicon)
  silica-<NNNNNN>-<platform>          (e.g. silica-999991-macos-applesilicon)

Local platforms found in $(pwd):
$(printf '%s\n' "$platforms" | sed 's/^/  - /')
$(
    if [[ -n "$detected_platform" ]]; then
        echo
        echo "Detected host platform: $detected_platform"
        if [[ -n "$default_platform" ]]; then
            echo "Default selection:     $default_platform"
        else
            echo "No matching binary found for the detected host platform."
        fi
    else
        echo
        echo "Host platform could not be auto-detected."
    fi
)

Examples:
  $(basename -- "$0")
  $(basename -- "$0") macos-applesilicon

The selected local platform's newest binary (lowest silica-NNNNNN number) becomes:
  silica-compiler -> <chosen binary>
EOF
}

selected_platform="${1:-}"

if [[ "$selected_platform" == "-h" || "$selected_platform" == "--help" ]]; then
    print_usage
    exit 0
fi

if [[ -z "$selected_platform" ]]; then
    echo "Update local silica-compiler link"
    echo
    echo "Select the LOCAL host platform — the machine where this compiler will run."
    echo "Do not choose a cross-compile target; this only picks which native binary"
    echo "becomes ./silica-compiler on this computer."
    echo
    if [[ -n "$detected_platform" ]]; then
        echo "Detected host platform: $detected_platform"
        if [[ -n "$default_platform" ]]; then
            echo "Press Enter to accept the default: $default_platform"
        else
            echo "No binary matching the detected host was found; choose from the list."
        fi
        echo
    fi
    echo "Local platforms found:"
    i=1
    while IFS= read -r platform; do
        latest="$(latest_for_platform "$platform")"
        count="$(count_for_platform "$platform")"
        marker=""
        if [[ -n "$default_platform" && "$platform" == "$default_platform" ]]; then
            marker="  [default]"
        fi
        printf '  %2d) %-24s  (latest: %s, %d build(s))%s\n' \
            "$i" "$platform" "$latest" "$count" "$marker"
        i=$((i + 1))
    done <<< "$platforms"
    echo
    echo "Enter a local platform name (e.g. macos-applesilicon) or a number from the list."
    echo "Press Ctrl-C to cancel."
    echo
    if [[ -n "$default_platform" ]]; then
        read -r -p "Local platform [${default_platform}]: " selected_platform
        selected_platform="${selected_platform:-$default_platform}"
    else
        read -r -p "Local platform: " selected_platform
    fi
fi

if [[ -z "$selected_platform" ]]; then
    echo "No platform selected." >&2
    exit 1
fi

# Allow selecting by list number.
if [[ "$selected_platform" =~ ^[0-9]+$ ]]; then
    if (( selected_platform < 1 || selected_platform > platform_count )); then
        echo "Invalid selection: $selected_platform" >&2
        echo "Choose a number between 1 and ${platform_count}." >&2
        exit 1
    fi
    selected_platform="$(platform_at_index "$selected_platform")"
fi

if ! platform_known "$selected_platform"; then
    echo "Unknown local platform: $selected_platform" >&2
    echo >&2
    echo "Local platforms found:" >&2
    printf '%s\n' "$platforms" | sed 's/^/  - /' >&2
    echo >&2
    echo "Run: $(basename -- "$0") --help" >&2
    exit 1
fi

latest_file="$(latest_for_platform "$selected_platform")"

if [[ -z "$latest_file" ]]; then
    echo "No selfhost compiler binary found for local platform: $selected_platform" >&2
    echo "Expected silica-<NNNNNN>-$selected_platform (seed builds carry a -seed- token and are" >&2
    echo "reached through seed-compiler instead). Build one with:" >&2
    echo "  make -C compiler/src" >&2
    exit 1
fi

chmod +x "$latest_file"
ln -sfn "$latest_file" silica-compiler
# Linux builds use silica-compiler-<emit target> as the latest built compiler (compiler/src/Makefile).
platform_link=""
case "$selected_platform" in
    linux-*)
        platform_link="silica-compiler-${selected_platform//-/_}"
        ln -sfn "$latest_file" "$platform_link"
        ;;
esac

echo
echo "Selected local platform: $selected_platform"
echo "silica-compiler -> $latest_file"
[[ -z "$platform_link" ]] || echo "$platform_link -> $latest_file"
echo
echo "silica-compiler is now the native compiler binary for this local host."
echo "This selection is not a cross-compile target."
echo "Rebuild or re-run this script after adding a newer silica-NNNNNN-$selected_platform binary."
echo "A build publishes and links itself; see binaries/install_compiler.bash."
