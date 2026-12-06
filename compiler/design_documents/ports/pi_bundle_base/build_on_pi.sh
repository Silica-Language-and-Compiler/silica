#!/bin/sh
# On the Pi (64-bit Raspberry Pi OS, build-essential installed):
set -e
as -march=armv8.2-a+fp16 -o test.o test.sams
as -march=armv8.2-a+fp16 -o __silica_runtime.o __silica_runtime.sams
# -z relro -z now: libc is bound at load, so no call from an actor's stack chunk runs the dynamic linker.
gcc -no-pie -Wl,-z,relro -Wl,-z,now -o test test.o __silica_runtime.o -lpthread
./test; echo "exit=$? (expected 42; expected stdout is in test.scout)"
