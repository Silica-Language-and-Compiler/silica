#!/usr/bin/env python3
"""Generates the benchmark programs.

usage: gen.py OUTDIR MODES      MODES is a comma list of base, fast, map, fastlong, maplong

For every combination of element type, kernel and list length it writes one program per mode into
OUTDIR and the list of program names into OUTDIR/names.txt. The programs differ only in the mapping step:
  base    no mapping (builds the list, then reads it)
  fast    fast_map applied REPS times in a row
  map     map applied REPS times in a row
  fastlong, maplong   the same with REPS multiplied by a per-element-type factor (params.py), so the
          mapping runs long enough to measure
REPS is chosen per length so that map does 10,000,000 element-mappings per run in `map`.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from params import LENGTHS, repetitions  # noqa: E402

# kernel tag -> (function body, the value at which the built list wraps to 0)
KERNELS = {
    'add1': ('x + 1', 39),
    'mul3p7': ('x * 3 + 7', 39),
    'select': ('case x > 500 of { true -> x - 500; false -> x }', 999),
}
COMBOS = [('int64', k) for k in ('add1', 'mul3p7', 'select')] + [('float64', 'fmul')]
COMBOS += [(t, k) for t in ('int8', 'int16', 'int32') for k in ('add1', 'mul3p7')]


def kernel(t, k):
    if t == 'float64':
        return 'x * 1.5 + 2.0', 39
    return KERNELS[k]


def lit(t, v):
    return f'{v}.0' if t == 'float64' else str(v)


def program(t, k, n, count, mode):
    body, top = kernel(t, k)
    lst = f'List[{t}, mem(normal)]'
    printer = 'print_float64' if t == 'float64' else f'print_{t}'
    one = '1.0' if t == 'float64' else '1'
    fn_lit = f'fn(x: {t}) -> {t} {{ {body} }}'
    if mode in ('fast', 'fastlong'):
        mapcall = f'fast_map[{t}, mem(normal)](xs, {fn_lit})'
        seq = 'sequence proc[mem(normal)]'
    elif mode in ('map', 'maplong'):
        mapcall = f'map[{t}, {t}, mem(normal)](xs, {fn_lit})'
        seq = 'sequence proc[mem(normal)]'
    s = f'''use trial_support_int64;

fn build(n: int64, v: {t}, acc: {lst}) -> {lst} {{
    case n == 0 of {{
        true -> acc;
        false -> build_step(n, v, acc)
    }}
}}

fn build_step(n: int64, v: {t}, acc: {lst}) -> {lst} {{
    sequence proc[mem(normal)]
        next: {lst} <- prepend[{t}, mem(normal)](v, acc);
        out: {lst} <- build(n - 1, case v == {lit(t, top)} of {{ true -> {lit(t, 0)}; false -> v + {one} }}, next)
    produces
        pure out
    end
}}
'''
    if mode != 'base':
        s += f'''
fn rep(xs: {lst}, k: int64, prev: {lst}) -> {lst} {{
    case k == 0 of {{
        true -> prev;
        false -> rep_step(xs, k, prev)
    }}
}}

fn rep_step(xs: {lst}, k: int64, prev: {lst}) -> {lst} {{
    {seq}
        ys: {lst} <- {mapcall};
        out: {lst} <- rep(xs, k - 1, ys)
    produces
        pure out
    end
}}
'''
    s += f'''
fn main() -> int64 {{
    sequence proc[concurrency, device_io]
        _: supervisor_ref <- trial_support_int64@start();
        _: boolean <- trial_support_int64@run(fn() -> int64 {{
            sequence proc[mem(normal), device_io]
                e: {lst} <- empty[{t}, mem(normal)]();
                xs: {lst} <- build({n}, {lit(t, 0)}, e);
'''
    if mode == 'base':
        s += f'                ys: {lst} <- xs;\n'
    else:
        s += f'                ys: {lst} <- rep(xs, {count}, xs);\n'
    s += f'''                n: int64 <- length[{t}, mem(normal)](ys);
                a: {t} <- list_at[{t}, mem(normal)](ys, 0);
                b: {t} <- list_at[{t}, mem(normal)](ys, {n // 2});
                c: {t} <- list_at[{t}, mem(normal)](ys, {n - 1});
                _: atom <- print_int64(n);
                _: atom <- println(" ");
                _: atom <- {printer}(a);
                _: atom <- println(" ");
                _: atom <- {printer}(b);
                _: atom <- println(" ");
                _: atom <- {printer}(c);
                _: atom <- println("")
            produces
                pure 0
            end
        }});
        code: int64 <- wait_for_exit()
    produces
        pure code
    end
}}
'''
    return s


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    out, modes = sys.argv[1], sys.argv[2].split(',')
    os.makedirs(out, exist_ok=True)
    names = []
    for t, k in COMBOS:
        for tag, (n, _) in LENGTHS.items():
            for mode in modes:
                name = f'{t}_{k}_{tag}_{mode}'
                with open(os.path.join(out, name + '.silica'), 'w') as f:
                    f.write(program(t, k, n, repetitions(t, tag, mode), mode))
                names.append(name)
    with open(os.path.join(out, 'names.txt'), 'w') as f:
        f.write('\n'.join(names) + '\n')


main()
