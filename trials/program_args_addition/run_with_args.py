#!/usr/bin/env python3
"""Start a program_args trial with the arguments listed in its <base>.args file.

Usage: run_with_args.py <executable> <args file>

The args file holds one Python list of bytes literals, for example

    # build -v, then an empty argument
    [b"build", b"-v", b""]

so an argument may be empty, hold spaces, or hold bytes that are not UTF-8 (b"\\xff"). Lines that start
with # are comments. The executable replaces this process (os.execv): its standard output, standard
error and exit status are the trial's own, and no shell splits, joins or expands anything.
"""
import ast
import os
import sys


def main():
    if len(sys.argv) != 3:
        sys.stderr.write("usage: run_with_args.py <executable> <args file>\n")
        return 2
    exe, args_file = sys.argv[1], sys.argv[2]
    with open(args_file, "r", encoding="utf-8") as f:
        text = "".join(line for line in f if not line.lstrip().startswith("#"))
    args = ast.literal_eval(text)
    if not isinstance(args, list) or not all(isinstance(a, bytes) for a in args):
        sys.stderr.write("%s: expected a list of bytes literals\n" % args_file)
        return 2
    sys.stdout.flush()
    os.execv(exe, [os.fsencode(exe)] + args)


if __name__ == "__main__":
    sys.exit(main())
