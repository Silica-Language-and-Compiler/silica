#!/usr/bin/env python3
"""Build the Trials workflow matrix: one row per target and shard.

Suites are the top-level trials/* directories that have a Makefile and are not
marked INTEGRATE_PENDING. That is the set `make integrate` runs. A pending
suite stays out, including the board suites that a whole-tree board run skips
until they are named on their own.

A suite also stays out of a target's rows when it does not apply to that target:
  - TRIAL_TARGETS (optional file in the suite): whitespace-separated target names
    (apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw,
    STM32-L476RG_raw) or `host` for the three hosted ones; `#` lines are comments.
    The suite runs only on the listed targets. No file means every target.
  - BOARD_ONLY (older marker): the suite is not run on the hosted targets.
`make integrate` applies the same two files to a whole-tree host run, so local
and CI agree. A suite a target merely skips for a stated reason
(trials/targets/<target>.skip) stays in: the driver reports it as skipped, so
it is visible rather than hidden. The same holds for STM32-L476RG_raw.hardware_only:
CI's board shards are emulator-only runs, in which the driver skips what it lists.

The suites are packed per target (so a board's shards stay balanced when it
runs a different set than the hosts) into N shards by source count, heaviest
first. error_enforcement_addition is about half the sources, so every shard
also runs one slice of it (TRIAL_SUITE_SLICE) when the target runs it. The
pack is deterministic. A shard left with no suite and no slice is dropped.
"""

from __future__ import annotations

import argparse
import json
import os

TARGETS = (
    "apple_silicon_mac",
    "linux_aarch64",
    "linux_x86_64",
    "ESP32-S3_raw",
    "STM32-L476RG_raw",
)

RUNNERS = {
    "apple_silicon_mac": "macos-latest",
    "linux_aarch64": "ubuntu-24.04-arm",
    "linux_x86_64": "ubuntu-24.04",
    "ESP32-S3_raw": "ubuntu-24.04-arm",
    "STM32-L476RG_raw": "ubuntu-24.04-arm",
}

# On the matching runner, "host" is that machine. ESP32-S3_raw is the board
# target (CI runs none of its trials, see NO_CI_TRIALS). So is STM32-L476RG_raw: the workflow
# runs the NUCLEO-L476RG trials in QEMU's STM32L4x5 model (SILICA_BOARD_EMULATOR=qemu).
TRIAL_TARGET = {
    "apple_silicon_mac": "host",
    "linux_aarch64": "host",
    "linux_x86_64": "host",
    "ESP32-S3_raw": "ESP32-S3_raw",
    "STM32-L476RG_raw": "STM32-L476RG_raw",
}

# Both board targets are optional because their Linux-hosted cross compilers
# (linux-aarch64) may not be released yet. Their rows carry
# skip_without_release, and the workflow skips the shard (install, run,
# collect) when the latest release has no compiler for the emit target,
# instead of failing it.
OPTIONAL_RELEASE = {
    "ESP32-S3_raw": "ESP32-S3_raw",
    "STM32-L476RG_raw": "STM32-L476RG_raw",
}

# CI builds the ESP32-S3_raw cross compiler but runs none of its trials: the runtime uses a CPU
# behaviour Espressif QEMU lacks. Those trials run locally on the boards. The target stays valid
# (it yields no rows), so dispatching it only builds the compiler.
NO_CI_TRIALS = ("ESP32-S3_raw",)

HOSTS = ("apple_silicon_mac", "linux_aarch64", "linux_x86_64")
BOARDS = ("ESP32-S3_raw", "STM32-L476RG_raw")

# This suite is large enough that giving it a whole shard wastes the other fourteen.
SLICED_SUITE = "error_enforcement_addition"


def applies(trials: str, suite: str, target: str) -> bool:
    """True when the suite's TRIAL_TARGETS / BOARD_ONLY markers allow this target."""
    path = os.path.join(trials, suite)
    if target in HOSTS and os.path.isfile(os.path.join(path, "BOARD_ONLY")):
        return False
    marker = os.path.join(path, "TRIAL_TARGETS")
    if not os.path.isfile(marker):
        return True
    words: set[str] = set()
    with open(marker, encoding="utf-8") as handle:
        for line in handle:
            if line.lstrip().startswith("#"):
                continue
            words.update(line.split())
    unknown = words - (set(HOSTS) | set(BOARDS) | {"host", "x86_64-pc_uefi"})  # x86_64-pc_uefi runs by hand (no matrix row)
    if unknown or not words:
        raise SystemExit("%s: bad TRIAL_TARGETS (%s)" % (marker, ", ".join(sorted(unknown)) or "empty"))
    return target in words or ("host" in words and target in HOSTS)


def suites_of(trials: str) -> list[tuple[str, int]]:
    found = []
    for name in sorted(os.listdir(trials)):
        path = os.path.join(trials, name)
        if not os.path.isdir(path):
            continue
        if not (os.path.isfile(os.path.join(path, "Makefile")) or os.path.isfile(os.path.join(path, "makefile"))):
            continue
        if os.path.isfile(os.path.join(path, "INTEGRATE_PENDING")):
            continue
        weight = 0
        for root, dirs, files in os.walk(path):
            dirs[:] = [d for d in dirs if not d.startswith(".")]
            weight += sum(1 for f in files if f.endswith(".silica"))
        found.append((name, max(weight, 1)))
    if not found:
        raise SystemExit("no trial suites under %s" % trials)
    return found


def pack(weighted: list[tuple[str, int]], shards: int) -> list[list[str]]:
    bins: list[list[str]] = [[] for _ in range(shards)]
    loads = [0] * shards
    for name, weight in sorted(weighted, key=lambda item: (-item[1], item[0])):
        index = min(range(shards), key=lambda i: (loads[i], i))
        bins[index].append(name)
        loads[index] += weight
    return [sorted(bin_) for bin_ in bins]


def matrix(trials: str, target: str, shards: int) -> list[dict[str, object]]:
    if target == "all":
        chosen = [t for t in TARGETS if t not in NO_CI_TRIALS]
    elif target in NO_CI_TRIALS:
        return []
    elif target in TARGETS:
        chosen = [target]
    else:
        raise SystemExit("unknown target %s" % target)
    all_suites = suites_of(trials)
    if not any(name == SLICED_SUITE for name, _weight in all_suites):
        raise SystemExit("missing suite %s" % SLICED_SUITE)
    rows = []
    for name in chosen:
        mine = [(n, w) for n, w in all_suites if applies(trials, n, name)]
        sliced = any(n == SLICED_SUITE for n, _w in mine)
        packed = pack([(n, w) for n, w in mine if n != SLICED_SUITE], shards)
        for shard in range(shards):
            suites = list(packed[shard])
            if sliced:
                suites.append(SLICED_SUITE)
            if not suites:
                continue
            rows.append({
                "target": name,
                "shard": shard,
                "runner": RUNNERS[name],
                "trial_target": TRIAL_TARGET[name],
                "suites": " ".join(sorted(suites)),
                "suite_slice": ("%s:%d:%d" % (SLICED_SUITE, shards, shard)) if sliced else "",
                "skip_without_release": OPTIONAL_RELEASE.get(name, ""),
            })
    return rows


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--trials", required=True)
    ap.add_argument("--target", required=True)
    ap.add_argument("--shards", type=int, default=15)
    args = ap.parse_args()
    if args.shards < 1:
        raise SystemExit("--shards must be at least 1")
    print(json.dumps(matrix(args.trials, args.target, args.shards), separators=(",", ":")))


if __name__ == "__main__":
    main()
