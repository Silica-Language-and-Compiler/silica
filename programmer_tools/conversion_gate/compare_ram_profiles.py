#!/usr/bin/env python3
"""Compare two compiler RAM profiles (benchmarking/memory_use_reports/data/*.tsv), joined by module basename.

usage: compare_ram_profiles.py [--top N] [--tolerance-mb MB] [--seconds-tolerance PCT] OLD.tsv NEW.tsv

Profiles are written by programmer_tools/ram_profile_unit.sh: '#' comment lines, then the columns
unit, lines, bytes, exit, seconds, peak_footprint_MB, sampling_pid. Units are joined by the basename of the unit path
(paths change when files move; a basename that occurs twice is joined in path order). Prints the largest units of
each profile, the maximum peak, the unit count, the total seconds, and the per-unit differences.

Exit status: 0 no growth; 3 the largest unit peak or the maximum peak grew by more than --tolerance-mb (default 0),
or a unit's peak grew by more than the tolerance; 2 unreadable input.
Note: a per-unit profile cannot show the whole-build peak footprint of the compiler building itself (Lee's measure:
under 4 GB); record that figure separately from a profiled clean build. NA peaks are skipped.
"""
import argparse
import os
import sys


def read_profile(path):
    rows = []
    meta = {}
    try:
        fh = open(path, "r")
    except IOError as e:
        sys.stderr.write("compare_ram_profiles: cannot read %s: %s\n" % (path, e))
        sys.exit(2)
    with fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            if line.startswith("#"):
                body = line[1:].strip()
                if ":" in body:
                    k, v = body.split(":", 1)
                    meta[k.strip()] = v.strip()
                continue
            cols = line.split("\t")
            if cols[0] == "unit":
                continue
            if len(cols) < 6:
                continue
            try:
                secs = float(cols[4])
            except ValueError:
                secs = 0.0
            try:
                peak = float(cols[5])
            except ValueError:
                peak = None
            rows.append((cols[0], secs, peak))
    # join key: basename, with an ordinal for a repeated basename (path order)
    seen = {}
    keyed = {}
    for unit, secs, peak in sorted(rows):
        b = os.path.basename(unit)
        n = seen.get(b, 0)
        seen[b] = n + 1
        key = b if n == 0 else "%s#%d" % (b, n + 1)
        keyed[key] = (unit, secs, peak)
    return meta, keyed


def summary(label, meta, keyed, top):
    peaks = [(v[2], k) for k, v in keyed.items() if v[2] is not None]
    peaks.sort(reverse=True)
    print("%s: %s" % (label, meta.get("compiler", "?")))
    print("  compiler_sha256 %s  git_head %s  date %s" % (meta.get("compiler_sha256", "?"), meta.get("git_head", "?"), meta.get("date_utc", "?")))
    print("  units %d, total seconds %.1f, maximum peak %s MB" % (
        len(keyed), sum(v[1] for v in keyed.values()), ("%.1f" % peaks[0][0]) if peaks else "NA"))
    for p, k in peaks[:top]:
        print("    %9.1f MB  %s" % (p, k))
    return peaks[0][0] if peaks else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("old")
    ap.add_argument("new")
    ap.add_argument("--top", type=int, default=10)
    ap.add_argument("--tolerance-mb", type=float, default=0.0)
    args = ap.parse_args()

    mo, old = read_profile(args.old)
    mn, new = read_profile(args.new)
    po = summary("OLD", mo, old, args.top)
    pn = summary("NEW", mn, new, args.top)
    print()
    only_old = sorted(set(old) - set(new))
    only_new = sorted(set(new) - set(old))
    print("units only in OLD: %d, only in NEW: %d" % (len(only_old), len(only_new)))
    for k in only_old[:20]:
        print("    - %s" % k)
    for k in only_new[:20]:
        print("    + %s" % k)

    deltas = []
    for k in set(old) & set(new):
        a, b = old[k][2], new[k][2]
        if a is None or b is None:
            continue
        deltas.append((b - a, k, a, b))
    deltas.sort(reverse=True)
    print()
    print("largest peak growth per unit (MB, new - old):")
    for d, k, a, b in deltas[:args.top]:
        print("    %+9.1f  %-60s %8.1f -> %8.1f" % (d, k, a, b))
    print("largest peak reduction per unit:")
    for d, k, a, b in sorted(deltas)[:args.top]:
        print("    %+9.1f  %-60s %8.1f -> %8.1f" % (d, k, a, b))
    so = sum(v[1] for v in old.values())
    sn = sum(v[1] for v in new.values())
    print()
    print("total seconds: %.1f -> %.1f (%+.1f)" % (so, sn, sn - so))

    grew = []
    tol = args.tolerance_mb
    if po is not None and pn is not None and pn > po + tol:
        grew.append("maximum unit peak grew: %.1f -> %.1f MB" % (po, pn))
    for d, k, a, b in deltas:
        if d > tol:
            grew.append("unit %s peak grew: %.1f -> %.1f MB" % (k, a, b))
    if grew:
        print()
        print("GROWTH (tolerance %.1f MB): %d finding(s); the first 20:" % (tol, len(grew)))
        for g in grew[:20]:
            print("    " + g)
        print("RESULT: GROWTH")
        return 3
    print("RESULT: NO GROWTH")
    return 0


if __name__ == "__main__":
    sys.exit(main())
