# x86_zeroing_methods: how fast each x86-64 way of zeroing memory is

A standalone C program (gcc, libc only, Linux x86-64) with the clearing routines in GNU assembler. It is not Silica code and does not use the Silica compiler.

## Why

The Silica runtime zeroes memory twice (spec 12.4.4): a cache-keeping clear when memory is claimed, and a non-temporal clear when it is released. On x86-64 the first is `rep stosq` (`silica_rt_clear_claim`) and the second is eight `MOVNTI` per 64 bytes followed by `SFENCE` (`silica_rt_clear_release`; ordinary stores below 256 bytes). The owner wants numbers before deciding whether wider or AMD-specific instructions are worth using. This benchmark gives them for the candidates; it decides nothing.

## What it measures

Methods (1 and 5 are copies of the runtime's loops, instruction for instruction, and are the baselines):

| # | Style | Method |
|---|-------|--------|
| 1 | claim (cache-keeping) | `rep stosq` (baseline) |
| 2 | claim | AVX2 `vmovdqa ymm`, 64 bytes per turn |
| 3 | claim | `rep stosb` (needs ERMS; FSRM is reported) |
| 4 | claim | SSE2 `movdqa xmm`, 64 bytes per turn |
| 5 | release (non-temporal) | 8 x `MOVNTI` + `SFENCE` (baseline) |
| 6 | release | AVX2 `vmovntdq ymm` + `SFENCE` |
| 7 | release | SSE2 `movntdq xmm` + `SFENCE` |
| 8 | release | `CLZERO` per 64-byte line + `SFENCE` (AMD only) |
| 9 | release (cache-keeping) | SSE2 `pxor` + `movdqa xmm`, the same sequence as method 4, no `SFENCE`; compare with method 7 at the same size |

Sizes: 256 B, 4 KiB, 8 KiB (the white paper's benchmark), 64 KiB, 256 KiB (stack-chunk and state-segment cap), 1 MiB, 16 MiB (a proposed foreign-call stack). Buffers are page-aligned, so the baseline release loop's unaligned head and tail paths never run (the runtime's blocks may be unaligned; the 8-byte steps up to a 64-byte boundary cost a few ns).

Two regimes per size:

- WARM: one buffer zeroed over and over; it stays in whatever cache level it fits.
- COLD: a 256 MiB arena (`ZB_COLD_MIB`), far above any last-level cache, cut into buffers of the size under test and cleared in address order, one pass per timed batch. Before every pass the whole arena is filled with a non-zero pattern (outside the timed region), so pages are present and no line is already zero in cache. 16 MiB cold is 16 buffers, one pass.

Combined rows mirror real use on the same buffer: claim-style clear, write one byte per 4 KiB (one byte for smaller buffers), release-style clear. Pairings: 1+5 (baseline), 2+6, 2+8, 1+8. The poke is the same for all pairings and is inside the timing; the table's `GB_per_s` for a combined row is the buffer size per claim+release pair.

Method: `clock_gettime(CLOCK_MONOTONIC)` around batches of at least 10 ms (warm: the batch grows by doubling until it is; cold: a pass over 256 MiB is far longer). 7 repeats per cell (`ZB_REPEATS`); the first cold pass is discarded. The process pins itself to one core: the second allowed CPU (the first tends to take interrupts), or `ZB_CPU`; the output says which. After each method and size, outside the timed region and once, the buffer is checked to be all zero (and 64-byte guards on each side untouched); a failure aborts with exit status 3. The routines are external assembler, so the compiler cannot remove the calls; a volatile read follows every batch.

CPUID decides what runs: AVX2 (also needs OS YMM support via XGETBV), CLZERO (AMD, leaf 0x80000008 EBX bit 0), ERMS (leaf 7 EBX bit 9; FSRM, EDX bit 4, is printed). Unsupported methods are skipped with a `# SKIPPED` line. The CPU model string is printed.

## Run

```sh
cd x86_zeroing_methods
./build.sh                 # gcc -O2 -> build/zeroing (no -mavx2: it runs on any x86-64 CPU)
./run.sh                   # TSV table and summary on stdout, progress on stderr
./record.sh [note]         # writes data/<UTC>_linux_x86_64_zeroing_methods.txt (header: date, git commit, note, exit status)
```

Environment: `ZB_CPU` (core), `ZB_REPEATS` (default 7), `ZB_COLD_MIB` (default 256), `ZB_SIZES` (comma- or space-separated byte counts replacing the size list above; each must be a positive multiple of 64 and at most 16777216, because the assembler loops step 64 bytes; anything else exits with status 2 and a message). Method 9 is not part of the combined rows. Run it when the machine is otherwise idle: other load changes the cold numbers most. Expect a few minutes.

## Reading the output

Columns: `method`, `regime`, `size_bytes`, `median_ns` (per clear of one buffer), `min_ns`, `max_ns` (the spread over the repeats), `GB_per_s` (decimal, size / median). Lines starting with `#` are notes. The summary at the end gives, per regime and size, the fastest claim-style, release-style and combined method and its speedup over the baseline (baseline median / best median; 1.00x means the baseline wins). A wide min-max spread means the cell is noisy; do not read small differences into it.

## Caution

One CPU model's results do not transfer to another. `rep stosb`/`rep stosq`, non-temporal stores and CLZERO behave differently across Zen generations, Intel cores, and under virtualisation (a hypervisor may trap or disable CLZERO). Results also depend on the cache sizes, THP settings, and memory speed. Cold clears are sequential, so a hardware prefetcher may flatter them. Judge a change from runs on every CPU family the runtime targets, not from one.

## Choosing the non-temporal threshold

The runtime clears released memory with non-temporal stores only from some size upward. To find that size, compare two rows per size, warm and cold: method 9 (release with `movdqa`, cache-keeping) against method 7 (release with `movntdq`, non-temporal). Where 7 beats 9, non-temporal wins. Run the fine sweep:

```sh
ZB_SIZES="256,512,1024,2048,4096,8192" ./record.sh "threshold sweep"
```

### First result (nix, AMD Ryzen 5 PRO 3400G, 2026-12-04)

- Cold memory: non-temporal wins somewhere between 256 B and 4 KiB (at 4 KiB 151.9 ns vs 423.1 ns; at 256 B 60.8 vs 31.6, where cache-keeping wins).
- Warm memory: non-temporal does not win until somewhere between 1 MiB and 16 MiB.
- On that basis the runtime's x86-64 threshold was set to 4,096 bytes, pending the finer measurement above.
