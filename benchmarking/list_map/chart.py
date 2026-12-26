#!/usr/bin/env python3
"""Writes fast_map_vs_map.svg from data/table.tsv (standard library only).

usage: chart.py [TABLE.tsv] [OUT.svg]

One chart: nanoseconds per element for fast_map and map (logarithmic axis), grouped by element type, for the
`x + 1` kernel (float64: `x * 1.5 + 2.0`) at 100,000 elements, with the speed-up labelled on each group.
"""
import csv
import math
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
table = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, 'data', 'table.tsv')
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(here, 'fast_map_vs_map.svg')
TYPES = ['int8', 'int16', 'int32', 'int64', 'float64']
rows = {}
for r in csv.DictReader(open(table), delimiter='\t'):
    kernel_ok = r['kernel'] == ('x * 1.5 + 2.0' if r['element'] == 'float64' else 'x + 1')
    if kernel_ok and r['length'] == '100000':
        rows[r['element']] = (float(r['fast_map_ns_per_element']), float(r['map_ns_per_element']),
                              float(r['map_over_fast_map']))
assert set(rows) == set(TYPES), rows

W, H = 900, 590
L, R, T, B = 100, 880, 60, 470          # plot area
LO, HI = 0.1, 100.0                     # axis range in ns (log10)
BLUE, ORANGE = '#1d3f8f', '#f2a33a'     # dark and light, so they differ in lightness as well as hue
FONT = 'font-family="Helvetica, Arial, sans-serif"'


def y(v):
    return B - (math.log10(v) - math.log10(LO)) / (math.log10(HI) - math.log10(LO)) * (B - T)


def fmt(v):
    return f'{v:.2f}' if v < 10 else f'{v:.0f}'


o = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" role="img" '
     f'aria-label="Time per element of fast_map and map by element type">',
     f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
     f'<text x="{W / 2}" y="30" text-anchor="middle" {FONT} font-size="22" font-weight="bold" fill="#111">'
     f'fast_map against map, time per element (100,000 elements)</text>']
d = LO
while d <= HI * 1.01:
    o.append(f'<line x1="{L}" y1="{y(d):.1f}" x2="{R}" y2="{y(d):.1f}" stroke="#d0d0d0" stroke-width="1"/>')
    o.append(f'<text x="{L - 10}" y="{y(d) + 6:.1f}" text-anchor="end" {FONT} font-size="18" fill="#222">'
             f'{d:g}</text>')
    d *= 10
o.append(f'<line x1="{L}" y1="{B}" x2="{R}" y2="{B}" stroke="#222" stroke-width="2"/>')
o.append(f'<line x1="{L}" y1="{T}" x2="{L}" y2="{B}" stroke="#222" stroke-width="2"/>')
o.append(f'<text transform="translate(26 {(T + B) / 2}) rotate(-90)" text-anchor="middle" {FONT} font-size="19" '
         f'fill="#111">Nanoseconds per element (log scale)</text>')
gw = (R - L) / len(TYPES)
bw = 54
for i, t in enumerate(TYPES):
    fast, mp, ratio = rows[t]
    cx = L + gw * (i + 0.5)
    for x0, v, col in ((cx - bw - 3, fast, BLUE), (cx + 3, mp, ORANGE)):
        o.append(f'<rect x="{x0:.1f}" y="{y(v):.1f}" width="{bw}" height="{B - y(v):.1f}" fill="{col}" '
                 f'stroke="#222" stroke-width="1"/>')
        o.append(f'<text x="{x0 + bw / 2:.1f}" y="{y(v) - 7:.1f}" text-anchor="middle" {FONT} font-size="18" '
                 f'fill="#111">{fmt(v)}</text>')
    ratio_text = f'{ratio:.1f}' if ratio < 10 else f'{ratio:.0f}'
    o.append(f'<text x="{cx:.1f}" y="{y(40) + 6:.1f}" text-anchor="middle" {FONT} font-size="22" '
             f'font-weight="bold" fill="#111">{ratio_text}x</text>')
    o.append(f'<text x="{cx:.1f}" y="{B + 28}" text-anchor="middle" {FONT} font-size="20" fill="#111">{t}</text>')
ly = H - 58
for x0, col, name in ((L + 190, BLUE, 'fast_map'), (L + 420, ORANGE, 'map')):
    o.append(f'<rect x="{x0}" y="{ly - 16}" width="22" height="22" fill="{col}" stroke="#222" stroke-width="1"/>')
    o.append(f'<text x="{x0 + 32}" y="{ly + 2}" {FONT} font-size="20" fill="#111">{name}</text>')
o.append(f'<text x="{W / 2}" y="{H - 34}" text-anchor="middle" {FONT} font-size="17" fill="#333">'
         f'Label over each pair: map time divided by fast_map time (higher is a bigger gain)</text>')
o.append(f'<text x="{W / 2}" y="{H - 10}" text-anchor="middle" {FONT} font-size="17" fill="#333">'
         f'Kernel x + 1 (float64: x * 1.5 + 2.0); one Apple silicon Mac</text>')
o.append('</svg>')
open(out, 'w').write('\n'.join(o) + '\n')
print('wrote', out)
