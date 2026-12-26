#!/usr/bin/env python3
"""Times every built program in round-robin rounds.

usage: timeit.py OUT.json ROUNDS DIR [DIR...]     each DIR has names.txt and the linked programs

Wall time is time.perf_counter() around the run. OUT.json maps program name to a list of
[wall_s, user_s, sys_s, max_rss_bytes, exit_code], one entry per round. Standard output of the first
round is kept as DIR/out_<name>.txt for the result check in analyze.py.
"""
import json
import os
import platform
import subprocess
import sys
import time


def load():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    return sys.argv[1], int(sys.argv[2]), sys.argv[3:]


def load_avg():
    return subprocess.run(['uptime'], capture_output=True, text=True).stdout.strip()


def main():
    out, rounds, dirs = load()
    progs = [(d, n.strip()) for d in dirs for n in open(os.path.join(d, 'names.txt')) if n.strip()]
    res = {n: [] for _, n in progs}
    scale = 1 if platform.system() == 'Darwin' else 1024   # ru_maxrss is bytes on macOS, KiB on Linux
    print('START', load_avg(), flush=True)
    for r in range(rounds):
        for d, n in progs:
            sink = open(os.path.join(d, f'out_{n}.txt'), 'w') if r == 0 else subprocess.DEVNULL
            t = time.perf_counter()
            p = subprocess.Popen([f'./{n}'], cwd=d, stdout=sink, stderr=subprocess.DEVNULL)
            _, st, ru = os.wait4(p.pid, 0)
            w = time.perf_counter() - t
            if r == 0:
                sink.close()
            res[n].append((w, ru.ru_utime, ru.ru_stime, ru.ru_maxrss * scale, os.waitstatus_to_exitcode(st)))
        print('round', r, load_avg(), flush=True)
    print('END', load_avg())
    json.dump(res, open(out, 'w'))


main()
