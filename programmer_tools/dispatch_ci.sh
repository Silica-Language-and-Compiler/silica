#!/usr/bin/env bash
# Dispatch the GitHub Trials workflow (trials.yml) for a pushed branch and watch it.
#
#   bash programmer_tools/dispatch_ci.sh                       # current branch, target all, watch to the end
#   bash programmer_tools/dispatch_ci.sh --ref my-branch       # another branch
#   bash programmer_tools/dispatch_ci.sh --target linux_x86_64 # one target: all | apple_silicon_mac | linux_aarch64 |
#                                                              #   linux_x86_64 | ESP32-S3_raw | STM32-L476RG_raw
#   bash programmer_tools/dispatch_ci.sh --no-watch            # dispatch, print the run URL, stop
#
# This is step 5 of the compiler-fix flow (Lee 2026-12-18): the added or affected suites pass locally, the
# compilers are published into binaries/, the branch is committed and pushed, and THEN the whole set runs in CI.
# After this: reproduce every CI failure locally on the same target with the same suite; fix real ones, test
# them, commit, push and run this again; open the PR only when the CI run is clean or its failures are explained.
#
# The script refuses when the branch is not on origin or has unpushed commits, and prints the push command.
# On a branch other than main the workflow uses the compilers committed in that branch's binaries/.
# It waits for the new run to appear, prints its URL, watches it (gh run watch --exit-status) unless
# --no-watch, then prints a per-job pass/fail summary. Exit status: 0 only when every job succeeded; with
# --no-watch, 0 once the run is dispatched.

set -uo pipefail

usage() {  # every comment line of the header
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
    exit "${1:-0}"
}

REF=""; TARGET="all"; WATCH=1
while [ $# -gt 0 ]; do
    case "$1" in
        --ref)      [ $# -ge 2 ] || { echo "--ref needs a branch" >&2; exit 1; }; REF="$2"; shift ;;
        --target)   [ $# -ge 2 ] || { echo "--target needs a value" >&2; exit 1; }; TARGET="$2"; shift ;;
        --no-watch) WATCH=0 ;;
        -h|--help)  usage 0 ;;
        *)          echo "unknown argument: $1" >&2; usage 1 ;;
    esac
    shift
done
case "$TARGET" in
    all|apple_silicon_mac|linux_aarch64|linux_x86_64|ESP32-S3_raw|STM32-L476RG_raw) ;;
    *) echo "unknown --target: $TARGET" >&2; usage 1 ;;
esac

REPO="${SILICA_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$REPO" || exit 1
[ -n "$REF" ] || REF="$(git rev-parse --abbrev-ref HEAD)"
[ "$REF" != "HEAD" ] || { echo "detached HEAD: pass --ref <branch>" >&2; exit 1; }

git fetch -q origin "$REF" 2>/dev/null
if ! git rev-parse -q --verify "refs/remotes/origin/$REF" >/dev/null; then
    echo "branch $REF is not on origin. Push it first:  git push -u origin $REF" >&2; exit 1
fi
if git rev-parse -q --verify "refs/heads/$REF" >/dev/null; then
    ahead="$(git rev-list --count "origin/$REF..$REF")"
    if [ "$ahead" != 0 ]; then
        echo "branch $REF has $ahead unpushed commit(s). Push first:  git push origin $REF" >&2; exit 1
    fi
fi

before="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
gh workflow run trials.yml --ref "$REF" -f target="$TARGET" || { echo "dispatch failed" >&2; exit 1; }
echo "dispatched trials.yml on $REF, target=$TARGET"

id=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    sleep 5
    row="$(gh run list --workflow trials.yml --branch "$REF" --limit 1 --json databaseId,createdAt \
           --jq '.[0] | "\(.databaseId) \(.createdAt)"' 2>/dev/null)"
    rid="${row%% *}"; created="${row#* }"
    # ISO-8601 UTC strings compare correctly as text
    if [ -n "$rid" ] && [[ "$created" > "$before" || "$created" = "$before" ]]; then id="$rid"; break; fi
done
[ -n "$id" ] || { echo "the new run did not appear; check: gh run list --workflow trials.yml --branch $REF" >&2; exit 1; }
echo "run $id: $(gh run view "$id" --json url --jq .url)"
[ "$WATCH" = 1 ] || exit 0

gh run watch "$id" --exit-status
echo
echo "=== per-job summary"
gh run view "$id" --json jobs --jq '.jobs[] | "\(.conclusion // .status)\t\(.name)"' | sort
failed="$(gh run view "$id" --json jobs --jq '[.jobs[] | select(.conclusion != "success" and .conclusion != "skipped")] | length')"
if [ "${failed:-1}" != 0 ]; then
    echo "$failed job(s) did not pass. Reproduce each locally on the same target with the same suite."; exit 1
fi
echo "all jobs passed."
