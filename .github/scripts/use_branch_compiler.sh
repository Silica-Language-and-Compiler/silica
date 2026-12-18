#!/bin/bash
# Use this branch's compilers for one trial target: committed host compilers, and for the board targets the
# cross compiler built in this CI run when one was provided (SILICA_CI_CROSS_DIR), else the committed one. The Trials workflow
# runs this on every ref except main (main installs the latest release with install_trial_compiler.sh).
#
#   use_branch_compiler.sh <emit target>
#       emit target: apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw or STM32-L476RG_raw
#
# It only reads the checkout (a fresh checkout holds tracked files only) and never falls back to a release.
#   Host target, macOS runner: the committed link binaries/silica-compiler, as it is.
#   Host target, Linux runner: the newest (lowest number) binaries/silica-NNNNNN-<platform> file, which
#       binaries/silica-compiler is re-pointed at. Cross (silica-NNNNNN-<target>-<platform>), seed
#       (silica-NNNNNN-seed-<platform>), .local-prebuild and TRIAL_BUILD_ names never match.
#   Board target, macOS runner: the committed link binaries/silica-compiler-<target> must resolve to an
#       existing file whose name ends in this runner's platform (-macos-applesilicon).
#   Board target, Linux runner with SILICA_CI_CROSS_DIR set to a directory holding one
#       silica-NNNNNN-<token>-<platform> file (the Trials workflow downloads the cross compiler its build_esp32 /
#       build_stm32 job built from this branch's source): that file is copied to binaries/ as
#       silica-000000-<token>-<platform> and binaries/silica-compiler-<target> is pointed at it.
#       An empty or missing directory is an error when the variable is set; unset, the next rule applies.
#   Board target, Linux runner, no SILICA_CI_CROSS_DIR (the board shards run in QEMU on ubuntu-24.04-arm): the newest (lowest
#       number) binaries/silica-NNNNNN-<token>-<platform> cross compiler (<token> is the target with
#       hyphens written as underscores), which binaries/silica-compiler-<target> is re-pointed at. The
#       committed link points at a macOS build, which cannot run there.
#   For a board target the host link binaries/silica-compiler is set up as for a host target too,
#       because a trial run on a board still reads it.
#
# SILICA_CI_BUILT_FROM (optional) is the commit the CI-built compiler came from, for the summary.
#
# Test-only: SILICA_CI_PLATFORM overrides the runner platform (a platforms.mk host-platform id such as
# macos-applesilicon, linux-aarch64, linux-x86_64); SILICA_CI_ROOT overrides the directory that holds
# binaries/ and project_makefiles/ (default: the current directory).

set -euo pipefail

target="${1:?emit target}"
root="${SILICA_CI_ROOT:-.}"
cd "$root"

fail() { echo "use_branch_compiler: $*" >&2; exit 1; }

if [ -n "${SILICA_CI_PLATFORM:-}" ]; then
    platform="$SILICA_CI_PLATFORM"
else
    platform="$(make -s --no-print-directory -f project_makefiles/platform/platforms.mk host-platform)"
fi
[ -n "$platform" ] || fail "could not determine the runner platform"
echo "runner platform: ${platform}"
echo "emit target: ${target}"

# Host compiler for this platform; sets host_name (file name inside binaries/).
use_host() {
    case "$platform" in
        macos-*)
            [ -L binaries/silica-compiler ] || [ -e binaries/silica-compiler ] \
                || fail "binaries/silica-compiler is not in this branch"
            [ -e binaries/silica-compiler ] \
                || fail "binaries/silica-compiler -> $(readlink binaries/silica-compiler 2>/dev/null || echo '?') does not exist in this branch"
            host_name="$(readlink binaries/silica-compiler 2>/dev/null || basename binaries/silica-compiler)"
            case "$host_name" in
                *-"$platform") ;;
                *) fail "binaries/silica-compiler -> ${host_name} is not a ${platform} build" ;;
            esac
            ;;
        *)
            # Lowest number is the newest compiler.
            host_name="$(find binaries -maxdepth 1 -type f -name "silica-[0-9][0-9][0-9][0-9][0-9][0-9]-${platform}" \
                | sort | head -n 1 | sed 's|^binaries/||')"
            [ -n "$host_name" ] || fail "binaries/ in this branch has no silica-NNNNNN-${platform} compiler; build it on that platform and commit it"
            ln -sfn "$host_name" binaries/silica-compiler
            ;;
    esac
    chmod +x "binaries/${host_name}"
}

use_host
used="binaries/silica-compiler -> ${host_name}"

case "$target" in
    apple_silicon_mac|linux_aarch64|linux_x86_64)
        ;;
    ESP32-S3_raw|STM32-L476RG_raw)
        link="binaries/silica-compiler-${target}"
        token="${target//-/_}"
        case "$platform" in
            macos-*)
                [ -L "$link" ] || [ -e "$link" ] || fail "${link} is not in this branch"
                [ -e "$link" ] || fail "${link} -> $(readlink "$link" 2>/dev/null || echo '?') does not exist in this branch"
                board_name="$(readlink "$link" 2>/dev/null || basename "$link")"
                ;;
            *)
              if [ -n "${SILICA_CI_CROSS_DIR:-}" ]; then
                built="$(find "$SILICA_CI_CROSS_DIR" -maxdepth 1 -type f -name "silica-[0-9][0-9][0-9][0-9][0-9][0-9]-${token}-${platform}" | sort | head -n 1)"
                [ -n "$built" ] || fail "${SILICA_CI_CROSS_DIR} has no silica-NNNNNN-${token}-${platform} file: the CI build of ${target} produced nothing"
                board_name="silica-000000-${token}-${platform}"
                cp -p "$built" "binaries/${board_name}"
                ln -sfn "$board_name" "$link"
                built_note="built in CI from ${SILICA_CI_BUILT_FROM:-the branch source} ($(basename "$built"))"
              else
                # Lowest number is the newest compiler.
                board_name="$(find binaries -maxdepth 1 -type f -name "silica-[0-9][0-9][0-9][0-9][0-9][0-9]-${token}-${platform}" \
                    | sort | head -n 1 | sed 's|^binaries/||')"
                [ -n "$board_name" ] || fail "binaries/ in this branch has no silica-NNNNNN-${token}-${platform} cross compiler; build ${target} on ${platform} and commit it"
                ln -sfn "$board_name" "$link"
              fi
                ;;
        esac
        case "$board_name" in
            silica-[0-9][0-9][0-9][0-9][0-9][0-9]-"${token}"-"${platform}") ;;
            *) fail "${link} -> ${board_name} is not a ${target} compiler for ${platform}; the ${target} shard runs on a ${platform} runner" ;;
        esac
        chmod +x "binaries/${board_name}"
        used="${used}; ${link} -> ${board_name}${built_note:+ (${built_note})}"
        ;;
    *)
        fail "unknown emit target ${target}"
        ;;
esac

echo "using: ${used}"
{
    echo "### Compiler"
    echo "Trials for \`${target}\` use this branch's compilers (not a release; a board cross compiler is built in CI from the branch's source, the rest are committed in \`binaries/\`): ${used}."
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
