# Benchmarking

Small Erlang and Silica programs for comparing how each runtime handles many lightweight actors/processes.

## spawn_bench.erl (Erlang): process spawn cost

Spawns N idle Erlang processes (default 1,000,000) and reports spawn time, memory per process and teardown time. With `--send` it also sends every process one message and waits for all replies, timing delivery and the round trip.

```sh
./run.sh                    # 1,000,000 processes
./run.sh 100000             # a different count
./run.sh 100000 --send      # also run the send/reply phase
```

`run.sh` compiles the module and starts the VM with `+P` raised to twice the count (the default process limit is only 262,144).

## erlang_app/ (Erlang): 1000 processes x 1000 messages

Spawns 1000 processes and sends each 1000 messages. Each message is `{Id, N, Last}`; the process calls `work(Id, N)` (`Id * N + 1`), adds the returned value to its running sum, and on the last message sends the sum to the main process. The main process adds the 1000 sums and prints the total and elapsed time.

```sh
./erlang_app/run.sh
```

Expected output: `1000 actors x 1000 messages, total 250501250000`.

## silica_app/ (Silica): 1000 actors x 1000 messages

The same workload as `erlang_app/`, written in Silica: 1000 actors, each cast 1000 messages `(id, n, last)`. The behavior calls `work(id, n)`, accumulates the result in its state, and on the last message casts its sum to a registered `:collector` actor. The collector prints the grand total and ends the program.

```sh
./silica_app/build.sh       # compile and link ./silica_app/actor_msgs
./silica_app/run.sh         # build if needed, run, and time it
```

Requirements: the Silica compiler at `/Volumes/2T/silica/binaries/silica-compiler` (override with `SILICA_COMPILER=/path/to/compiler`), and `clang` on macOS, Apple silicon.

Expected output: `1000 actors x 1000 messages, total 250501250000`.

## claim_free_app/ (Silica): memory claim speed

Claims one block of memory, frees it, and repeats: 10,000 cycles of the same 8 KiB claim. It builds and runs on all five targets: `apple_silicon_mac`, `linux_aarch64`, `linux_x86_64` (each natively on its own host), `ESP32-S3_raw` and `STM32-L476RG_raw` (the ST NUCLEO-L476RG). A claim is `alloc_buf` into a `normal` region; the compiled code zeroes every element of the buffer before the program sees it, and the buffer is freed when the function that claimed it returns. The app has no zeroing loop of its own, so the time it reports is the cost of the claim's zeroing plus the fixed cost of one claim and free. The same `main.silica` is built for every target.

The claim size is the one constant `claim_bytes()` at the top of `main.silica` (a multiple of 8); `cycle_count()` is the number of timed cycles. On the Nucleo, 8 KiB fits the chip's 96 KiB + 32 KiB of SRAM with room to spare: the buffer takes one stack chunk of about 9.1 KiB out of the 29,696-byte SRAM2 chunk arena. Sixteen untimed warm-up cycles run first, so the timed cycles do not include the runtime taking that chunk from the heap. Time comes from `monotonic_time()`, which on the Nucleo resolves 12.5 ns (SysTick at 80 MHz).

Memory is zeroed on claim and again on release on every target (specification section 12.4.4), so each cycle's buffer is cleared twice. Warm claim and free of 8 KiB, 2026-12-06 (commit 2c30640a41) except linux_x86_64, rerun 2026-12-07 (compiler built from 0c4735e0cf, governor performance; data in `claim_free_app/data/`):

| Target | Time per claim (ns) |
| --- | --- |
| apple_silicon_mac (M4) | 93-143 |
| linux_aarch64 (Pi 5) | 284-341 |
| linux_x86_64 (Ryzen 5 PRO 3400G) | 605-747: two clusters, 605 (two runs) and 737-747 (three runs), about 1.22x apart; 2026-12-06 on an older compiler was 766-804 and 1,734-1,815 (cause not established) |
| ESP32-S3_raw | 97,056 |
| STM32-L476RG_raw (Nucleo) | 116,718 |

On the Nucleo, with the return-path clearing, `claim_free_app` measured 117,331 ns per 8 KiB claim and free on 2026-12-07 (three runs, identical; 16 warm-up and 10,000 timed cycles, checksum 50005000), against the 116,718 ns baseline from commit 2c30640a41: +613 ns, +0.53%. The figure includes all emitter changes since that commit, not only the clearing.

On the Nucleo the zero loop was 480.6 us per claim before the faster loop (commit 275d6b4173) and 61.2 us after it, with zeroing on claim only. `clearing_memory_white_paper.md` in `claim_free_app/` has the full history.

```sh
cd claim_free_app
./build.sh [target]            # compile and link into build/<target>/ (touches no board)
./run.sh [target]              # build if needed, run, print the console
./record.sh <target> [note]    # build if needed, run, write data/<UTC>_<target>_claim_free.txt
```

`target` is one of `apple_silicon_mac`, `linux_aarch64`, `linux_x86_64`, `ESP32-S3_raw`, `STM32-L476RG_raw`; with no argument it is `STM32-L476RG_raw`, so the earlier commands still work. Each target builds in its own `build/<target>/`, so builds do not overwrite each other. `record.sh` writes a header (date, git commit and branch plus the note, compiler and its md5, run exit status) followed by the console output. A second run in the same UTC second gets `_2`, `_3`, ... before `.txt` instead of overwriting the first. The header's git line comes from the tree's git checkout; on pix and nix the tree is an rsync copy or a stale checkout whose HEAD does not match the synced files, so pass `SILICA_GIT_REV="<sha> on <branch>"` of the Mac tree that was synced (it is used verbatim; without it and without a git checkout the line reads `unknown (not a git checkout)`).

Requirements: the compiler is `binaries/silica-compiler` for the three hosted targets (build and run on the matching host with `clang` on the Mac, `cc` on Linux), `binaries/silica-compiler-ESP32-S3_raw` or `binaries/silica-compiler-STM32-L476RG_raw` for the boards; `SILICA_COMPILER` overrides it (a board compiler must keep its file name, which sets the emit target). Boards also need their toolchain (Espressif's `xtensa-esp-elf` GCC for the ESP32-S3; Homebrew's `arm-none-eabi-gcc` and `openocd` for the Nucleo), a Python with pyserial and esptool (`BOARD_PYTHON`, default the ESP-IDF environment), and the board attached with nothing else using it. Images are loaded into RAM by `board/tools/run_on_board.py`; nothing is written to flash. `BOARD_PORT` chooses the serial port (default `/dev/cu.usbserial-120` for the ESP32-S3) and `BOARD_TIMEOUT` the wait in seconds (default 120).

Expected output shape (the times and speeds are whatever the board measures; the other numbers are fixed):

```
claim size bytes: 8192
cycles: 10000
total bytes: 81920000
total time ns: <elapsed>
time per cycle ns: <elapsed / 10000>
bytes per second: <speed>
KiB per second: <speed / 1024>
MB per second: <speed / 1048576>
checksum: 50005000 expected 50005000
```

`bytes per second` is the benchmark speed: bytes claimed (and so zeroed) per second. Each cycle stores its number in the buffer's first and last element and reads the last element before storing; a claim that was not zeroed would make the checksum larger than expected. Exit status 0 means the checksum matched, 1 that it did not.

## claim_free_cold_app/ (Silica): memory claim speed with cold memory

`claim_free_app` claims its 8 KiB buffer at the same stack address every time, so the buffer is always in L1: a best case. `claim_free_cold_app` times the same claim and free (`alloc_buf`, zeroed on claim, cleared on release) when the buffer's memory is in no cache level, next to the same claim when it is warm, on `apple_silicon_mac` (M4), `linux_aarch64` (Pi 5) and `linux_x86_64`. Two sizes are measured, 8 KiB and 2 KiB. No boards: the Nucleo has no cache.

The program spawns 8,192 workers (`worker_count()`) and passes one token through them in a chain. Each worker claims on its own kept stack chunk (`:keep_high_water`), so between two visits of one worker the other workers have each written their chunk at the message boundary, at least 128 MiB in all, far above the last-level caches. The clock is read inside the worker, immediately before the claim and after the free, and the intervals are added up; a clock-only pass measures the method's overhead, which is subtracted once from every figure. A warm visit makes the same claim once untimed, then again inside the timed interval. The five pass kinds (clock, cold and warm at 8 KiB, cold and warm at 2 KiB) are interleaved 8 times, 65,536 intervals of each kind. It prints:

```
COLD ns per 8 KiB claim+free: <ns> ...
WARM ns per 8 KiB claim+free: <ns> ...
COLD minus WARM ns, 8 KiB: <ns>
(and the same three lines for 2 KiB)
```

Each claim reads its buffer's last element before storing and the passes check the sums (`bad passes: 0`; exit status 0 when all are right). Caveats: the workers are visited in allocation order, so a hardware prefetcher may help the cold zeroing; the token may hop between cores; on `linux_x86_64` the first stack chunk is 4,032 bytes, so the 8 KiB claim moves to a second chunk inside the timed interval and the 2 KiB figure is the one to compare across hosts. Its own README has the details.

Results on 2026-12-06 (commit 2c30640a41, three runs per host; the Ryzen row is the 2026-12-07 rerun at 0c4735e0cf with governor performance, the 2026-12-06 Ryzen figures were about 3,190 / 2,380 / 800 and 920 / 510 / 410; data in `claim_free_cold_app/data/`):

| Host | 8 KiB cold / warm / difference (ns) | 2 KiB cold / warm / difference (ns) |
| --- | --- | --- |
| Apple M4 | 172-176 / about 154 / about 19 | about 112 / 86 / about 25 |
| Raspberry Pi 5 | about 1,110 / about 400 / about 700 | about 480 / 88-112 / about 385 |
| Ryzen 5 PRO 3400G | about 1,650 / about 855 / about 800 | about 495 / 176 / about 318 |

```sh
cd claim_free_cold_app
./build.sh <target>
./run.sh <target>
./record.sh <target> [note]    # writes data/<UTC>_<target>_claim_free_cold.txt, same header as claim_free
```

## x86_zeroing_methods/ (C): x86-64 zeroing methods

A standalone C program with GNU assembler routines (Linux x86-64 only, no Silica compiler) that times eight ways to zero a buffer: the runtime's claim clear (`rep stosq`) and release clear (8 x `MOVNTI` + `SFENCE`) as baselines, against AVX2, SSE2, `rep stosb` and AMD `CLZERO` variants, at 256 B to 16 MiB, warm and cold, alone and as a claim, write, release sequence. It prints a TSV table (median, min, max, GB/s over repeats, pinned to one core) and a summary of the fastest method per size against the baseline. Results from one CPU model do not transfer; see its README.md.

```sh
cd x86_zeroing_methods
./build.sh
./run.sh
./record.sh [note]    # writes data/<UTC>_linux_x86_64_zeroing_methods.txt
```

## list_map/ (Silica): `fast_map` against `map`

Times the two list builtins that apply a function to every element: `fast_map`, which runs the function on the processor's vector unit, and `map`, which calls it once per element. Element types `int8`, `int16`, `int32`, `int64` and `float64`, three kernels for `int64` and two for the narrower integers, lists of 1,000, 100,000 and 1,000,000 elements. For each case a baseline program with no mapping is timed too and subtracted. On one Apple silicon Mac `fast_map` took about 2 ns per element for 64-bit elements against 6 to 8 ns for `map` (3.3 to 3.8 times), and the gap grows as the element gets narrower, to about 14 to 23 times for `int8`. Two of the 30 cases have no `fast_map` figure because the machine was too noisy for them. One machine, one run, under load; timings are the mean of the runs left after dropping outliers; the README has the method, the full table, the chart and the caveats.

```sh
cd list_map
./run.sh                       # generate, compile, link, time, analyze, chart (into work/)
python3 chart.py               # redraw fast_map_vs_map.svg from data/table.tsv (no compiler needed)
```

The compiler is `binaries/silica-compiler` (override with `SILICA_COMPILER`). Details: [list_map/README.md](list_map/README.md).

## measure.sh: time and RAM

`./measure.sh` runs both 1000 x 1000 apps under `/usr/bin/time -l` and prints wall time, maximum resident set size and peak memory footprint. The Silica app spawns its workers with the `:keep_last_message` stack-release policy (stacks keep what the last message used).

## memory_use_reports/: RAM use of each compiler build

Each compiler build writes a RAM profile (`<UTC>_<compiler>.tsv`) to `memory_use_reports/data/`; `build_display.py` turns them into pages. `SILICA_RAM_PROFILE=0` disables the profile. The build's job count is RAM-aware (`JOBS` defaults to `max(1, min(ncpu, floor(usable_RAM_MB / PER_JOB_MB)))`, `PER_JOB_MB` defaults to 2048 from the newest profile; `make JOBS=N` overrides, `make print-jobs` shows it). Details: [memory_use_reports/README.md](memory_use_reports/README.md) and [../compiler/src/README.md](../compiler/src/README.md).
