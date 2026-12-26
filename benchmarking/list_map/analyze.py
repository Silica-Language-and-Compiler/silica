#!/usr/bin/env python3
"""Derives the table from the raw timings.

usage: analyze.py TIMING.json OUT.tsv [WORKDIR]     WORKDIR has the a/ and b/ directories of run.sh

Per case: for each program, the wall times of all rounds are screened with Tukey fences (quartiles by the inclusive
method; a run outside [Q1 - 1.5 IQR, Q3 + 1.5 IQR] is dropped) and the mean of the kept runs is the
program's figure; the base program (no mapping) is subtracted from the fastlong and maplong programs; the result is
divided by the number of element-mappings (params.py: reps * element-type factor * length). The long
programs repeat the mapping many times so that it dominates the base. A figure is refused (printed as
n/a, with a warning, and the row marked in the `warning` column) when the mapping time is less than twice
the spread (max - min) of the base program's kept runs. Prints a Markdown table and writes OUT.tsv.
With WORKDIR it also checks that fast_map and map printed the same results (short and long programs).
"""
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from params import LENGTHS, repetitions  # noqa: E402

if len(sys.argv) not in (3, 4):
    sys.exit(__doc__)
res = json.load(open(sys.argv[1]))
KERNEL_TEXT = {'add1': 'x + 1', 'mul3p7': 'x * 3 + 7', 'select': 'select on x > 500', 'fmul': 'x * 1.5 + 2.0'}
ORDER = [('int64', 'add1'), ('int64', 'mul3p7'), ('int64', 'select'), ('float64', 'fmul'),
         ('int32', 'add1'), ('int32', 'mul3p7'), ('int16', 'add1'), ('int16', 'mul3p7'),
         ('int8', 'add1'), ('int8', 'mul3p7')]


def kept(n):
    w = [x[0] for x in res[n]]
    q1, _, q3 = statistics.quantiles(w, n=4, method='inclusive')
    lo, hi = q1 - 1.5 * (q3 - q1), q3 + 1.5 * (q3 - q1)
    return [v for v in w if lo <= v <= hi], len(w)


def best(n):
    k, _ = kept(n)
    return sum(k) / len(k)


def dropped(n):
    k, total = kept(n)
    return total - len(k)


def spread(n):
    k, _ = kept(n)
    return (max(k) - min(k)) / min(k) * 100


def peak_mb(n):
    return max(x[3] for x in res[n]) / 1048576


def kept(n):
    w = [x[0] for x in res[n]]
    q1, _, q3 = statistics.quantiles(w, n=4, method='inclusive')
    lo, hi = q1 - 1.5 * (q3 - q1), q3 + 1.5 * (q3 - q1)
    return [v for v in w if lo <= v <= hi], len(w)


def best(n):
    k, _ = kept(n)
    return sum(k) / len(k)


def dropped(n):
    k, total = kept(n)
    return total - len(k)


def spread(n):
    k, _ = kept(n)
    return (max(k) - min(k)) / min(k) * 100


def span(n):
    k, _ = kept(n)
    return max(k) - min(k)


def peak_mb(n):
    return max(x[3] for x in res[n]) / 1048576


assert all(x[4] == 0 for v in res.values() for x in v), 'a run exited non-zero'
rows = []
warnings = []
for t, k in ORDER:
    for tag, (n, _) in LENGTHS.items():
        b = f'{t}_{k}_{tag}'
        base, fl, ml = best(b + '_base'), best(b + '_fastlong'), best(b + '_maplong')
        noise = span(b + '_base')
        fast_n = n * repetitions(t, tag, 'fastlong')
        map_n = n * repetitions(t, tag, 'maplong')
        bad = []
        if fl - base < 2 * noise:
            bad.append('fast_map')
        if ml - base < 2 * noise:
            bad.append('map')
        fast = (fl - base) / fast_n * 1e9
        mapped = (ml - base) / map_n * 1e9
        fast_s = 'n/a' if 'fast_map' in bad else f'{fast:.2f}'
        map_s = 'n/a' if 'map' in bad else f'{mapped:.2f}'
        ratio = 'n/a' if bad else f'{mapped / fast:.1f}'
        warn = ''
        if bad:
            warn = 'mapping time under twice the base spread: ' + ', '.join(bad)
            warnings.append(f'WARNING {t} `{KERNEL_TEXT[k]}` {n:,}: {warn} (base spread {noise * 1000:.0f} ms, '
                            f'fast_map mapping {(fl - base) * 1000:.0f} ms, map mapping {(ml - base) * 1000:.0f} ms); figure refused')
        rows.append([t, KERNEL_TEXT[k], n, fast_s, map_s, ratio,
                     f'{peak_mb(b + "_fastlong"):.0f}', f'{peak_mb(b + "_maplong"):.0f}',
                     f'{spread(b + "_fastlong"):.0f}', f'{spread(b + "_maplong"):.0f}',
                     dropped(b + '_base'), dropped(b + '_fastlong'), dropped(b + '_maplong'),
                     f'{(fl - base):.3f}', f'{(ml - base):.3f}', f'{noise:.3f}', warn])
head = ['element', 'kernel', 'length', 'fast_map_ns_per_element', 'map_ns_per_element', 'map_over_fast_map',
        'fast_map_peak_mb', 'map_peak_mb', 'fast_map_spread_pct', 'map_spread_pct', 'base_runs_dropped',
        'fast_map_runs_dropped', 'map_runs_dropped', 'fast_map_mapping_s', 'map_mapping_s', 'base_spread_s',
        'warning']
with open(sys.argv[2], 'w') as f:
    f.write('\t'.join(head) + '\n')
    for r in rows:
        f.write('\t'.join(str(c) for c in r) + '\n')
print('| element | kernel | length | fast_map ns/element | map ns/element | map / fast_map |')
print('| --- | --- | ---: | ---: | ---: | ---: |')
for r in rows:
    print(f'| {r[0]} | `{r[1]}` | {r[2]:,} | {r[3]} | {r[4]} | {r[5]}{"x" if r[5] != "n/a" else ""}{" (!)" if r[-1] else ""} |')
for w in warnings:
    print(w)
if warnings:
    print(f'\n{len(warnings)} of {len(rows)} rows refused: mapping time under twice the base spread; '
          'raise the factors in params.py or re-run on a quieter machine')
if len(sys.argv) == 4:
    same = total = 0
    for t, k in ORDER:
        for tag in LENGTHS:
            b = f'{t}_{k}_{tag}'
            for sub, pair in (('a', ('fast', 'map')), ('b', ('fastlong', 'maplong'))):
                fa, ma = (os.path.join(sys.argv[3], sub, f'out_{b}_{m}.txt') for m in pair)
                total += 1
                same += open(fa).read() == open(ma).read()
    print(f'\nfast_map and map printed identical results in {same} of {total} comparisons')
    if same != total:
        sys.exit(1)
