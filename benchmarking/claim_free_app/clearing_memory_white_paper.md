
# Clearing Memory on Claim and Release in Silica: Five Targets

Dec 2, 2026; revised Dec 6, 2026 · Lee

Exported from the Claude Docs white paper. The Claude Docs copy and this file hold the same content.

## Executive summary

Silica zeroes memory when it is claimed and again when it is released, on every target, and a warm claim and free of 8 KiB takes from about 0.1 microseconds on the Apple M4 to about 0.1 milliseconds on the two microcontroller boards.

This is the language's design (specification section 12.4.4): neither zeroing is ever skipped, on any platform. Memory that its owner keeps, such as a state hole that is reused, is cleared when it is freed only. The measurements below are of that design, on 2026-12-06 at one compiler commit (2c30640a41) for the Mac, the Pi 5 and the two boards, and on 2026-12-07 for the Ryzen (commit 0c4735e0cf, after the release-path changes).

| Target | Hardware | Warm claim and free of 8 KiB (ns) | Runs |
| --- | --- | --- | --- |
| apple_silicon_mac | Apple M4 | 93-143 (four of five runs 93-103) | 5 |
| linux_aarch64 | Raspberry Pi 5 | 284-341 | 5 |
| linux_x86_64 | AMD Ryzen 5 PRO 3400G | 605-747 (two clusters: 605 and 737-747; 2026-12-07 rerun) | 5 |
| ESP32-S3_raw | ESP32-S3 | 97,056 | 3, identical |
| STM32-L476RG_raw | NUCLEO-L476RG | 116,718 | 3, identical |

Source: benchmarking/claim_free_app/data/20261206T*.txt, except the Ryzen row: 20261207T111121Z_linux_x86_64_claim_free*.txt. Each time is the mean of 10,000 cycles within one run.

- The two boards repeat to the nanosecond. The three hosted targets vary from run to run.
- On Linux x86-64 the five runs of 2026-12-07 fall into two clusters (605 ns twice, 737-747 ns three times) about 1.22 times apart. The 2026-12-06 runs on the older compiler split about 2.3 times apart (766-804 and 1,734-1,815 ns). The cause is not established; the clusters are reported separately and are not averaged.
- With cold memory (not in any cache level) the same claim and free costs about 20 ns more on the Apple M4, about 700 ns more on the Raspberry Pi 5 and about 800 ns more on the Ryzen, for 8 KiB (Ryzen: 2026-12-07 rerun).
- The rewritten zero loops, and DC ZVA and PIE stores where a chip has them, are what keep the cost of the second zeroing small. The sections below give the earlier measurements that led to them.

| Target | Cold minus warm, 8 KiB (ns) | Cold minus warm, 2 KiB (ns) |
| --- | --- | --- |
| Apple M4 | about 19 (19-20) | about 25 (24-27) |
| Raspberry Pi 5 | about 700 (669-753) | about 385 (368-404) |
| Ryzen 5 PRO 3400G | about 800 (791-809) | about 318 (317-320) |

Source: benchmarking/claim_free_cold_app/data/20261206T*.txt, three runs per target (the Ryzen row: 20261207T1111*_linux_x86_64_claim_free_cold.txt, three runs); the Cold memory section gives the method.

## Targets and chips

Five Silica targets on five chips were measured, spanning a 12-core-class laptop part down to an 80 MHz microcontroller with no cache.

Machine facts for the Mac, pix and nix were read from those machines. Board figures are partly from vendor documentation as recalled: approximate, not fetched.

| Target | Chip | Cores and clock | Cache | Memory | Notes |
| --- | --- | --- | --- | --- | --- |
| apple_silicon_mac | Apple M4 (Mac) | 4 performance + 6 efficiency cores | 128-byte line; P-core L1D 128 KiB; L2 16 MiB | 16 GB | Measured with sysctl |
| linux_aarch64 | Raspberry Pi 5, BCM2712 (pix) | 4x Cortex-A76, up to 2.4 GHz | L1D 64 KiB and L2 512 KiB per core; L3 2 MiB shared | 4 GB | |
| linux_x86_64 | AMD Ryzen 5 PRO 3400G, Zen+ (nix) | 4 cores, 8 threads, up to 3.7 GHz | L1D 32 KiB and L2 512 KiB per core; L3 4 MiB | about 14 GB | Flags include clzero and avx2; no erms or fsrm |
| ESP32-S3_raw | ESP32-S3 | 2x Xtensa LX7, 240 MHz | Not characterised here | about 512 KB internal SRAM; about 350 KB heap for programs | Bare metal; actor stacks are chains of heap chunks; PIE SIMD extension (128-bit vector loads and stores) |
| STM32-L476RG_raw | STM32L476RG on NUCLEO-L476RG | Cortex-M4F, 80 MHz | None (no data cache) | 96 KB SRAM1 + 32 KB SRAM2; 1 MB flash | Image runs from SRAM1; buffers sit in SRAM2 chunks on the D-bus while code fetch uses the S-bus |

## Method

One small Silica program, claim_free_app, times how long an actor takes to claim and free one 8 KiB buffer, and proves each buffer arrived zeroed.

In each cycle an actor claims one 8 KiB alloc_buf (1,024 int64 elements) in a normal region inside a helper function. It reads the last element, writes the first and last, and returns. A run does 16 warm-up cycles, then 10,000 timed cycles.

Time comes from monotonic_time(). Its resolution is 12.5 ns on the Nucleo (SysTick at 80 MHz). The program prints time per cycle and bytes per second. It also prints a checksum, the sum of the cycle numbers (50,005,000). The checksum is reached only if every buffer read back as zero.

The program lives in benchmarking/claim_free_app. Each target is run with build.sh, run.sh and record.sh. Every run writes data/\<UTC\>\_\<target\>\_claim_free.txt, which records the git commit, the compiler and its md5.

- Compilers: each target's normal build at each commit on branch clear-on-release. The first Nucleo run used published compiler 999965.
- Repeats: three runs per configuration where noted.
- Board runs are exactly repeatable, identical to the nanosecond across runs.
- Hosted runs vary from run to run. On Linux x86-64 the runs form two clusters (see Warm claim and free, 2026-12-06 and the Ryzen rerun below).

## Warm claim and free, 2026-12-06

Every target except the Ryzen was run on the same commit, 2c30640a41, with that target's normal compiler; the git line and the compiler md5 are in each data file's header. The Ryzen was rerun on 2026-12-07 (see below).

| Target | Runs (ns per 8 KiB claim and free) | Range (ns) |
| --- | --- | --- |
| Apple M4 | 143, 103, 101, 102, 93 | 93-143 |
| Raspberry Pi 5 | 284, 295, 300, 310, 341 | 284-341 |
| Ryzen 5 PRO 3400G, 2026-12-07, low cluster | 605, 605 | 605 |
| Ryzen 5 PRO 3400G, 2026-12-07, high cluster | 739, 747, 737 | 737-747 |
| ESP32-S3 | 97,056, 97,056, 97,056 | 97,056 |
| NUCLEO-L476RG | 116,718, 116,718, 116,718 | 116,718 |
| NUCLEO-L476RG, 2026-12-07, with the return-path clearing | 117,331, 117,331, 117,331 | 117,331 |

**Nucleo, 2026-12-07.** With the return-path clearing, `claim_free_app` on STM32-L476RG_raw measured 117,331 ns per 8 KiB claim and free (three runs, identical; 16 warm-up and 10,000 timed cycles, checksum 50005000), against the 116,718 ns baseline from commit 2c30640a41: +613 ns, +0.53%. The figure includes all emitter changes since that commit, not only the clearing.

The Apple M4's first run (143 ns) is the slowest of its five; the other four are 93-103 ns. The cause was not investigated.

**Linux x86-64, rerun on 2026-12-07.** The Ryzen was measured again with the same procedure and run counts as on 2026-12-06 (five claim_free runs, three claim_free_cold runs). Conditions: AMD Ryzen 5 PRO 3400G (Zen+, 4 cores, 8 threads, 4 KiB pages) on nix, idle (load 0.00), unpinned, frequency governor performance (set for this run; the 2026-12-06 runs used the default schedutil), boost on. The compiler was md5 701e2d13, built from 0c4735e0cf; the data headers' git line reads "84b6e087a0 on memory-followups" because the remote copy was not a checkout, and the x86 compiler code is identical between the two. The 2026-12-06 Ryzen data used md5 619ce33d at 2c30640a41, which is older and predates the release-path changes, so the two sets differ in compiler as well as in governor.

The five runs gave 605, 739, 747, 737 and 605 ns per claim and free. They form two clusters, 605 ns (two runs) and 737-747 ns (three runs), about 1.22 times apart. On 2026-12-06 the same machine gave 766, 798 and 804 ns in one cluster and 1,734 and 1,815 ns in the other, about 2.3 times apart; runs on 2026-12-03 and 2026-12-05 also split, for example 579 to 795 ns in the low cluster and 1,326 to 1,868 ns in the high one. The split has therefore narrowed from about 2.3 times to about 1.22 times between the two compiler builds, and the low cluster is faster than before (605 against 766-804 ns). Whether the compiler change caused either is not established, because the governor changed at the same time.

A frequency test on the same day ran claim_free 80 times, in series of 20: governor schedutil and governor performance, each pinned to CPU 2 and unpinned. No series showed clusters. The medians were 606-610 ns, with one unpinned outlier of about 780-790 ns per series. So the governor setting alone is not the cause of the clusters, and the clusters of the five-run set did not reappear in the 80-run test with the same binary. During those runs cpu2's scaling_cur_freq kept switching between about 2.59 and 3.11 GHz even under performance. That ratio, about 1.2, matches the 1.22 gap between the new clusters. This is a hypothesis and has not been tested; we have not established the cause of the clusters, and a single x86-64 figure would still mislead, so both clusters are given.

## Zero on claim: original loop vs fast loop

These are earlier runs that zero on claim only, kept as the baseline the rewritten loops were measured against.

The fast zeroing loop made a claim and free of 8 KiB 7.9-8.1x faster on the two boards and 3.4x on the Pi 5, 2.0x on the Ryzen, and with little change on the Apple M4.

The original emitted loop does one store per 8-byte element and keeps its byte counter in memory; the next section sets it beside the rewrite.

The fast loop keeps the count in a core register and clears 64 bytes per turn, with 8, 16 and 32-byte tail steps; each target uses its widest cheap store:

| Target | Store used for 64 bytes per turn |
| --- | --- |
| AArch64 (Mac, Pi 5) | 4x STP XZR,XZR |
| x86-64 (Ryzen) | 8x 8-byte mov |
| Xtensa (ESP32-S3) | 16x s32i |
| Cortex-M4 (Nucleo) | STRD plus STMIA of four zero registers |

| Target | Original loop (ns) | Fast loop, zero on claim only (ns) | Speedup |
| --- | --- | --- | --- |
| Nucleo (STM32L476) | 480,600 | 61,186 | 7.9x |
| ESP32-S3 | 751,249 | 92,690 | 8.1x |
| Raspberry Pi 5 | 912 | 268 | 3.4x |
| Ryzen 5 PRO 3400G | 760 | 386 | 2.0x |
| Apple M4 | 256 | 244 | 1.05x |


Ryzen values are medians of 21 interleaved runs, unpinned, with cores warmed. Board runs are identical to the nanosecond across runs. The Pi 5 and M4 fast-loop values are single runs. The M4 already retires the original loop near one store per cycle, so wider stores barely matter there.

## The original and the rewritten zero loop

The rewrite keeps the byte count in a core register and clears 64 bytes per loop turn with the widest plain store each core has, where the original reloaded and re-stored a counter every element and wrote one element per turn.

| Architecture | Original: instructions per 8 bytes, memory accesses besides the store | Rewritten: instructions per 64 bytes, store width | Measured speedup |
| --- | --- | --- | --- |
| Cortex-M4 (Nucleo) | 18; 4 loads and 3 stores of the counter and pointer in the register block | STRD for an odd element, then STMIA of four zero registers, four times per 64 bytes (about 1.5 cycles per 32-bit word) | 7.9x |
| Xtensa LX7 (ESP32-S3) | about 24; the 64-bit counter is reloaded from the THREADPTR register block | 16 s32i plus 2 | 8.1x |
| AArch64 (Pi 5, M4) | STR XZR,[X9],#8 + SUB + CBZ + B | 4x STP XZR,XZR + ADD + CMP + B.NE | 3.4x on the Pi 5; 1.05x on the M4 |
| x86-64 (Ryzen) | mov qword [r10],0 + 2 lea + test/jz + jmp | 8 movs + add + cmp + jne | 2.0x |

On the two boards the original loop runs through the register block on every element, so removing those accesses and widening the store together give the 8x. The hosts keep the counter in a register either way, which is why their gain is smaller.

AArch64, original:

```
SUB X8, X7, #8
MOV X9, X4
1: CBZ X8, 2f
STR XZR, [X9], #8
SUB X8, X8, #8
B 1b
2:
```

AArch64, rewritten:

```
SUB X8, X7, #8
MOV X9, X4
TBZ X8, #3, 1f
STR XZR, [X9], #8
1: TBZ X8, #4, 2f
STP XZR, XZR, [X9], #16
2: TBZ X8, #5, 3f
STP XZR, XZR, [X9], #16
STP XZR, XZR, [X9], #16
3: AND X8, X8, #0xffffffffffffffc0
CBZ X8, 5f
ADD X8, X9, X8
4: STP XZR, XZR, [X9]
STP XZR, XZR, [X9, #16]
STP XZR, XZR, [X9, #32]
STP XZR, XZR, [X9, #48]
ADD X9, X9, #64
CMP X9, X8
B.NE 4b
5:
```

x86-64, original:

```
lea rbx, [r15-8]
mov r10, r8
1: test rbx, rbx
jz 2f
mov QWORD PTR [r10], 0
lea r10, [r10+8]
lea rbx, [rbx-8]
jmp 1b
2:
```

x86-64, rewritten (the 2-, 4- and 8-store groups are written out in full):

```
lea rbx, [r15-8]
mov r10, r8
xor eax, eax
test bl, 8
jz 1f
mov [r10], rax
add r10, 8
1: test bl, 16
jz 2f
mov [r10], rax
mov [r10+8], rax
add r10, 16
2: test bl, 32
jz 3f
mov [r10], rax
mov [r10+8], rax
mov [r10+16], rax
mov [r10+24], rax
add r10, 32
3: and rbx, -64
jz 5f
add rbx, r10
4: mov QWORD PTR [r10+0], rax
mov QWORD PTR [r10+8], rax
mov QWORD PTR [r10+16], rax
mov QWORD PTR [r10+24], rax
mov QWORD PTR [r10+32], rax
mov QWORD PTR [r10+40], rax
mov QWORD PTR [r10+48], rax
mov QWORD PTR [r10+56], rax
add r10, 64
cmp r10, rbx
jne 4b
5:
```

The tail needs no separate code. Element byte counts are multiples of 8, so the 8, 16 and 32-byte steps, chosen by bits 3 to 5 of the count, leave a multiple of 64 for the main turn. A count of 0 stores nothing.

On chips that have them, DC ZVA and PIE replace the 64-byte turn; see Chip-level zeroing below.

## Clearing on release

Memory is cleared when it is released, as well as when it is claimed, so a released block never carries its old contents into its next use. Specification section 12.4.4 makes this part of the language on every target: neither zeroing is ever skipped, not even when the memory is known to be zero already, and a program cannot turn it off. Memory that its owner keeps is cleared when it is freed only: a state hole is cleared when it is freed and not again when it is reused.

**Boards (ESP32-S3, Nucleo).** Every heap free clears the block. The actor-control-block and message-node pools clear an entry when it is pushed. A released stack chunk on either board goes straight back to the heap, cleared on release (there is no stack free list). State free-list nodes are cleared. Kept stack chunks are cleared at each message boundary under every release policy. A function that holds frame allocations and returns a scalar clears its auxiliary-stack frame on return, walking chunk by chunk. The Nucleo also clears its machine frame.

**Hosts (Mac, pix, nix).** Every free and realloc in the actor runtime clears the block first, sized with malloc_size or malloc_usable_size. State free-list nodes are cleared. Stacks under :keep_high_water and :release_when_idle are cleared at each message boundary. The macOS alternate signal stack is replaced by fresh zero pages. Areas vacated by evacuation and compaction are cleared. A function that holds frame allocations and returns a scalar clears its frame on return, 64 bytes per loop turn.

In claim_free, each claim's 8 KiB buffer is therefore cleared twice: on claim and on release. The table sets the earlier claim-only measurements (fast zero loop, before clearing on release was added) beside the measurements that clear on both.

| Target | Fast loop, zero on claim only (ns) | Fast loop, zero on claim and release (ns) | Ratio |
| --- | --- | --- | --- |
| Nucleo | 61,186 | 120,696 | 1.97x |
| ESP32-S3 | 92,690 | 180,140 | 1.94x |
| Raspberry Pi 5 | 268 | 480 | 1.79x |
| Ryzen 5 PRO 3400G | 386 (median of 21 interleaved runs) | 734 (median of 21, unpinned, cores warmed) | 1.90x |

These are the 2026-12-03 and earlier runs. The Apple M4 is left out: its single claim-only run (244 ns) was slower than its claim-and-release runs (about 176 ns), which cannot be right, since claim and release does all the claim-only work and more; the run, about 2.4 ms in all, was probably slowed by clock ramp-up. Two zeroings cost about 1.8 to 2 times one on every target that has a usable pair. The Ryzen figures are before the two-cluster behaviour above was recognised, and the medians of 21 runs sit in the low cluster. They were taken with an older compiler than the 2026-12-07 rerun, whose low cluster (605 ns) is faster than that 734 ns median, so the 1.90x ratio is not restated for the newer compiler. Pinning the process to one core is not used, because the runtime's scheduler threads then share that core (about 1,590 ns either way).

## Chip-level zeroing

With chip-level stores, a claim and free of 8 KiB that zeroes on both claim and release took 304 ns on the Raspberry Pi 5 instead of 480 ns (1.6x), about 96 ns on the Apple M4 instead of about 176 ns (1.8x), and 96,124 ns on the ESP32-S3 instead of 180,140 ns (1.87x) in the 2026-12-03 to 2026-12-05 runs. The 2026-12-06 runs on commit 2c30640a41 give 284-341 ns, 93-143 ns and 97,056 ns. The Pi 5 figure is close to the 268 ns the fast loop needed when memory was zeroed only on claim, and the ESP32-S3 figure is within 5% of its 92,690 ns. The M4 figure is lower than the original single-zeroing loop (256 ns) even though every buffer is now cleared twice.

DC ZVA zeroes one whole cache-line block per instruction without first reading the line from memory. The runtime reads DCZID_EL0 once at program start, for the block size and whether the instruction is allowed. Both the Pi 5 and the Apple M4 report 0x4: allowed, 64-byte block.

It uses DC ZVA for ranges of 256 bytes or more, with ordinary paired stores up to the first 64-byte boundary and for the tail. It is used in the alloc_buf claim loop, the frame clear on return, and the runtime's two zeroing routines.

| Configuration | Pi 5, ns per claim+free (runs) | Apple M4, ns per claim+free (runs) | ESP32-S3, ns per claim+free (runs) |
| --- | --- | --- | --- |
| Original loop | 912 (910-914; 3 runs) | 256 (248-272; mean of 5 runs) | 751,249 |
| Fast loop, zero on claim only | 268 (1 run) | 244 (1 run) | 92,690 |
| Fast loop + clearing on release, paired or word stores | 480 (480-481; 3 runs) | about 176 (170, 187, 172; 3 runs) | 180,140 |
| Fast loop + clearing on release, chip-level stores | 304 (298, 306, 308; 3 runs, DC ZVA) | about 96 (96, 96, 95, 103; 4 runs, DC ZVA) | 96,124 (3 runs, identical; PIE) |

The first M4 DC ZVA run of the set took 404 ns, a cold-start outlier, and is excluded from the 96 ns figure.

The ESP32-S3 uses the PIE 128-bit store, ee.vst.128.ip of a zeroed q0, four per 64-byte turn, which writes 16 bytes per instruction instead of 4. It is used in the claim loop, the frame clear and the heap free. The PIE coprocessor is enabled on both cores at start. Only q0 is used and it only ever holds zero, so the scheduler need not save it.

The x86-64 target uses no chip-level feature in its runtime. CLZERO exists on the Ryzen 5 PRO 3400G and was not used; benchmarking/x86_zeroing_methods compares x86-64 zeroing methods separately.

## Cold memory

With 8 KiB of memory that is in no cache level, a claim and free costs about 20 ns more than warm on the Apple M4, about 700 ns more on the Raspberry Pi 5 and about 800 ns more on the Ryzen 5 PRO 3400G (rerun of 2026-12-07).

claim_free claims every buffer at the same address, so its buffer never leaves L1: a best case. A second program, benchmarking/claim_free_cold_app, measures the same claim and free (8 KiB alloc_buf, zeroed on claim, cleared on release) when the memory is cold, next to the same claim when it is warm, on the three hosted targets. There is no board version: the Nucleo has no cache.

**Method.** The clock is read inside a worker actor, immediately before the claim and immediately after the free (the return of the claim function), and the intervals are added up. 8,192 workers form a chain and one token goes through them; each worker claims on its own stack chunk, forwards the token and sleeps until the next pass. The workers' stacks are kept (:keep_high_water), so every pass hits the same chunks. Between two visits of one worker, the other 8,191 each touch their kept first chunk (16,384 bytes on the Mac and the Pi 5, 8,192 on x86-64) and clear it at the message boundary: at least 128 MiB written, against 16 MiB of M4 L2, 2 MiB of Pi 5 L3 and tens of MiB of x86 L3. No sweep loop of the program's own is involved; the other workers' ordinary work evicts the chunk.

A warm visit makes the same claim once untimed and again inside the timed interval, so the second claim finds the same lines in L1. Cold and warm visits share the chain, the messages, the clock reads and the cache pressure. Five pass kinds (a clock-only pass, cold and warm at 8 KiB, cold and warm at 2 KiB) are interleaved eight times, giving 65,536 timed intervals of each kind. The clock-only pass times the two clock reads with no claim; its per-interval average (25 ns on the Mac) is subtracted once from every figure. Every claim reads its buffer's last element before storing, and a pass checks the sum; all runs report bad passes: 0.

A 2 KiB claim is measured as well. On Linux x86-64 the first stack chunk has 4,032 usable bytes, so the 8 KiB claim moves to a second chunk (16,384 bytes) inside the timed interval; the 2 KiB claim fits the first chunk on every host and is the figure to compare across hosts. On the Mac and the Pi 5 the first chunk has 14,272 usable bytes and holds the 8 KiB claim.

| Target | Size | Cold (ns) | Warm (ns) | Cold minus warm (ns) |
| --- | --- | --- | --- | --- |
| Apple M4 | 8 KiB | 172-176 | 152-156 | 19-20 |
| Apple M4 | 2 KiB | 111-113 | 86 | 24-27 |
| Raspberry Pi 5 | 8 KiB | 1,091-1,128 | 375-442 | 669-753 |
| Raspberry Pi 5 | 2 KiB | 473-493 | 88-112 | 368-404 |
| Ryzen 5 PRO 3400G, 2026-12-07 | 8 KiB | 1,648-1,661 | 852-858 | 791-809 |
| Ryzen 5 PRO 3400G, 2026-12-07 | 2 KiB | 494-496 | 176 | 317-320 |

Source: benchmarking/claim_free_cold_app/data/20261206T*.txt, three runs per target, commit 2c30640a41, except the Ryzen rows: 20261207T1111*_linux_x86_64_claim_free_cold.txt, three runs, commit 0c4735e0cf, governor performance, clock overhead about 47 ns. The Ryzen's 2026-12-06 figures (older compiler, default governor) were 8 KiB cold 3,155-3,222, warm 2,377-2,391, difference 763-844 ns and 2 KiB cold 918-930, warm 509-519, difference 408-411 ns. Times are per claim and free, with the clock overhead subtracted.

These warm figures are higher than the claim_free figures above. The two programs time different things: claim_free averages 10,000 back-to-back cycles, while claim_free_cold times one claim and free per worker visit, including the call and the second warm claim, so the two sets of figures are not interchangeable. The Ryzen's warm 8 KiB figure (about 0.86 microseconds) also includes the move to a second chunk. It was about 2.4 microseconds on 2026-12-06 and fell by about 2.8 times with the newer compiler and the performance governor; we have not separated the two effects. Known limits: the Mac's clock resolves about 1 microsecond, so single intervals are 0 or 1,000 ns and only their sum of 65,536 is meaningful (standard error about 2 ns or less per claim); the token hops between cores, so a worker's lines may sit in another core's cache; and the workers are visited in allocation order, which may help a hardware prefetcher. The three Ryzen cold-app runs of 2026-12-07 agree within about 1%; the cold app was not checked for the two-cluster behaviour of claim_free.

## Appendix: data and commits

Seven commits on branch clear-on-release produced the measurements up to 2026-12-05, newest first. The 2026-12-06 runs, warm and cold, were made at commit 2c30640a41; the 2026-12-07 Ryzen rerun used a compiler built from 0c4735e0cf.

| Commit | Change |
| --- | --- |
| 2c30640a41 | Head of the branch for the 2026-12-06 runs |
| b8790393d6 | DC ZVA and PIE zeroing |
| 5163f9537f | ESP32-S3 heap-exhaustion trial |
| 856f315406 | ESP32-S3 2 KiB first chunk, :reservation_exceeded |
| 78b3042cb4 | Board frames cleared on return, 64-byte hosted frame clear |
| a3386f7b5b | Memory cleared on release |
| 6afc91bc49 | Fast zeroing on every target |
| 275d6b4173 | Nucleo fast zero loop |

The 112 warm-run data files are in benchmarking/claim_free_app/data/, named \<UTC time\>\_\<target\>\_claim_free.txt; the 12 cold-run files are in benchmarking/claim_free_cold_app/data/, named \<UTC time\>\_\<target\>\_claim_free_cold.txt. Each holds the git commit, the compiler file and its md5, and the run's console output. The original-loop runs used the published compilers 999895 (Mac), 999921 (Pi 5), 999929 (Ryzen), 999934 (ESP32-S3) and 999965 (Nucleo).
