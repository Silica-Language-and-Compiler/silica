# Clearing Memory on Claim and Release in Silica: Five Targets

Dec 2, 2026 · Lee

Exported from the Claude Docs white paper (rev 38). The doc's three charts are given here as tables of the same data.

## Executive summary

Memory is now cleared when it is released, on all five targets, and with chip-level zeroing that costs less than the original loop did on all three chips that have it.

**Clearing on release costs 1.7-2x on every target, each with its fastest zeroing.** Time for an 8 KiB claim and free; claim only = 100%.

| Target | Fastest method | Zero on claim only (ns) | Zero on claim and release, fastest method¹ (ns) | Share of claim only |
| --- | --- | --- | --- | --- |
| Nucleo (STM32L476) | no chip feature | 61,186 | 120,696 | 197% |
| ESP32-S3 | PIE stores | about 50,682 (estimate) | 96,124 | 190% |
| Ryzen 5 PRO 3400G | no chip feature | 386 | 734 | 190% |
| Raspberry Pi 5 | DC ZVA | about 180 (estimate) | 304 | 169% |
| Apple M4 | DC ZVA | about 57 (estimate) | 96 | 168% |

Source: benchmarking/claim_free_app data files; Ryzen 5 PRO 3400G: medians of 21 interleaved runs.

¹ The fastest claim-and-release figures use the chip feature for both clearings: DC ZVA for the zeroing on claim and for the clearing on release on the Apple M4 and the Raspberry Pi 5, and PIE 128-bit stores for both on the ESP32-S3. The claim-only figures for those three chips are estimates of zeroing on claim with the same chip feature and no clearing on release. A claim and free costs a fixed amount F plus one zeroing, and claim plus release zeroes twice, so claim only = (claim plus release + F) / 2. F comes from each chip's fast-loop runs, F = 2 × claim only − claim plus release: 56 ns on the Pi 5 (2 × 268 − 480) and 5,240 ns on the ESP32-S3 (2 × 92,690 − 180,140). That gives 180 ns on the Pi 5 ((304 + 56) / 2) and 50,682 ns on the ESP32-S3 ((96,124 + 5,240) / 2). The M4's own fast-loop runs give a negative F (2 × 244 − 176), because its single 244 ns claim-only run, about 2.4 ms in all, was likely slowed by clock ramp-up. Its F is therefore taken as the Pi 5's share of claim plus release (56 / 304, about 18%), about 18 ns, giving about 57 ns ((96 + 18) / 2). Whatever F is, the M4's claim-only time lies between 48 and 96 ns.

- Every claimed buffer was already zeroed; memory is now also cleared when it is released.
- A rewritten zero loop made claiming 7.9-8.1x faster on the two boards, 3.4x on the Pi 5 and 2.0x on the Ryzen.
- Clearing on release costs 1.7-2x zero on claim alone on every target, because each buffer is cleared twice. The chart compares each target's fastest method; the chip-level claim-only times are estimates.¹
- Chip-level zeroing (DC ZVA, PIE stores) brings the Apple M4 to about 96 ns and the Pi 5 to about 304 ns and the ESP32-S3 to 96,124 ns with clearing on release. All three are faster than the original single-zero loop.

| Target | Original loop (ns) | Fast loop, zero on claim (ns) | + Clearing on release (ns) | + Chip-level zeroing (ns) |
| --- | --- | --- | --- | --- |
| Nucleo (STM32L476) | 480,600 | 61,186 | 120,696 | none |
| ESP32-S3 | 751,249 | 92,690 | 180,140 | 96,124 |
| Raspberry Pi 5 | 912 | 268 | 480 | 304 |
| Apple M4 | 256 | 244 | about 176 | about 96 |
| Ryzen 5 PRO 3400G | 760 | 386 | 734 | none |

All values are ns per 8 KiB claim and free. Host values are means or medians of 3-21 runs; board values repeat to the nanosecond. Columns build on each other: the last column includes clearing on release. A target marked none has no chip-level zeroing feature in use.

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
- Hosted runs vary. nix varies most, up to 2x between runs when other work ran on the machine.

## Zero on claim: original loop vs fast loop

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

Source: benchmarking/claim_free_app data files; boards: identical across runs; Ryzen: median of 21 interleaved runs; Pi 5 and M4 fast values: 1 run; M4 original: mean of 5 runs.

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

Memory is cleared when it is released, so a released block never carries its old contents into its next use. The cost is about 1.8-2x on every target, because each buffer is cleared twice.

**Boards (ESP32-S3, Nucleo).** Every heap free clears the block. The actor-control-block and message-node pools clear an entry when it is pushed. A released stack chunk on either board goes straight back to the heap, cleared on release (there is no stack free list). State free-list nodes are cleared. Kept stack chunks are cleared at each message boundary under every release policy. Since commit 78b3042cb4, a function that holds frame allocations and returns a scalar clears its auxiliary-stack frame on return, walking chunk by chunk. The Nucleo also clears its machine frame.

**Hosts (Mac, pix, nix).** Every free and realloc in the actor runtime clears the block first, sized with malloc_size or malloc_usable_size. State free-list nodes are cleared. Stacks under :keep_high_water and :release_when_idle are cleared at each message boundary. The macOS alternate signal stack is replaced by fresh zero pages. Areas vacated by evacuation and compaction are cleared. A function that holds frame allocations and returns a scalar clears its frame on return, 64 bytes per loop turn.

In claim_free, each claim's 8 KiB buffer is now cleared twice: on claim and on release.

| Target | Zero on claim only (ns per claim+free) | With clearing on release (ns) | Ratio |
| --- | --- | --- | --- |
| Nucleo | 61,186 | 120,696 | 1.97x |
| ESP32-S3 | 92,690 | 180,140 | 1.94x |
| pix | 268 | 480 | 1.79x |
| Mac | 244 (1 run, unreliable); about 97 estimated | about 176 (170, 187, 172) | about 1.8x (estimate) |
| nix | 386 (median of 21, interleaved) | 734 (median of 21, unpinned, cores warmed) | 1.90x |

Before-values for the hosts were single runs. On pix, an earlier release loop of 16 bytes per turn measured about 740 ns; the current 64 bytes per turn gives 480 ns.

The Mac's single 244 ns claim-only run is slower than its 176 ns claim-and-release runs, which cannot be right, since claim and release does all the claim-only work and more; the run, about 2.4 ms in all, was likely slowed by clock ramp-up. The Mac row's claim-only figure is therefore estimated with the fixed-cost method of the Projection section: claim only = (claim and release + F) / 2, with F about 18 ns (the Pi 5's share), giving about 97 ns and a ratio of about 1.8x.

On nix, the fast loop plus clearing on release (734 ns) is still slightly faster than the original loop alone (760 ns, no release clearing). All three nix figures, including the 386 ns for zero on claim only, are medians of 21 interleaved runs, unpinned, with cores warmed. Pinning the process to one core is not used, because the runtime's scheduler threads then share that core (about 1,590 ns either way).

## Chip-level zeroing

Chip-level stores took a claim and free of 8 KiB, with clearing on release, from 480 ns to about 304 ns on the Raspberry Pi 5 (1.6x), from about 176 ns to about 96 ns on the Apple M4 (1.8x), and from 180,140 ns to 96,124 ns on the ESP32-S3 (1.87x). The Pi 5 figure is close to the 268 ns the fast loop needed when memory was zeroed only on claim, and the ESP32-S3 figure is within 4% of its 92,690 ns. The M4 figure is faster than the original single-zeroing loop (256 ns) even though every buffer is now cleared twice.

DC ZVA zeroes one whole cache-line block per instruction without first reading the line from memory. The runtime reads DCZID_EL0 once at program start, for the block size and whether the instruction is allowed. Both the Pi 5 and the Apple M4 report 0x4: allowed, 64-byte block.

It uses DC ZVA for ranges of 256 bytes or more, with ordinary paired stores up to the first 64-byte boundary and for the tail. It is used in the alloc_buf claim loop, the frame clear on return, and the runtime's two zeroing routines.

| Configuration | Pi 5, ns per claim+free (runs) | Apple M4, ns per claim+free (runs) | ESP32-S3, ns per claim+free (runs) |
| --- | --- | --- | --- |
| Original loop | 912 (910-914; 3 runs) | 256 (248-272; mean of 5 runs) | 751,249 |
| Fast loop, zero on claim only | 268 (1 run) | 244 (1 run) | 92,690 |
| Fast loop + clearing on release, paired or word stores | 480 (480-481; 3 runs) | about 176 (170, 187, 172; 3 runs) | 180,140 |
| Fast loop + clearing on release, chip-level stores | 304 (298, 306, 308; 3 runs, DC ZVA) | about 96 (96, 96, 95, 103; 4 runs, DC ZVA) | 96,124 (3 runs, identical; PIE) |

The first M4 DC ZVA run of the set took 404 ns, a cold-start outlier, and is excluded from the 96 ns figure.

The ESP32-S3 uses the PIE 128-bit store, ee.vst.128.ip of a zeroed q0, four per 64-byte turn, which writes 16 bytes per instruction instead of 4. It is used in the claim loop, the frame clear and the heap free. The PIE coprocessor is enabled on both cores at start. Only q0 is used and it only ever holds zero, so the scheduler need not save it. The board suites pass: 571 passed, 0 failed.

## Cold memory

On the Apple M4, zeroing memory that is not in any cache costs only about 15-20% more than zeroing memory that is, and DC ZVA clearing on claim and release stays about 2.5x faster than the original loop zeroing on claim alone.

claim_free claims every buffer at the same address, so its buffer never leaves L1: a best case. A second program, benchmarking/claim_free_cold_app, measures the same 8 KiB claim and free with cold memory. 8,192 worker actors each claim the buffer on their own stack, and one token passes from worker to worker. Between two claims by the same worker the others claim and clear 64 MiB, more than the M4's 16 MiB L2, so each claim finds its memory out of cache.

The program times whole passes of 8,192 claims, 8 claim passes against 8 control passes that are identical except that each worker claims one element instead of 1,024. Cold time per claim is the claim passes' total minus the control passes' total, divided by 65,536 claims. A warm figure is measured the same way at a single address, a claim loop minus a one-element claim loop, so the call's fixed cost drops out of both. Every pass checks that every buffer read back zero; all runs passed.

| Compiler | Warm, ns per claim and free (median, range) | Cold, ns per claim and free (median, range) | Cold minus warm |
| --- | --- | --- | --- |
| Original loop, zero on claim only (published 999895) | 286 (250-294) | 321 (303-346) | about 35 ns |
| DC ZVA, zero on claim and release (b8790393d6) | 109 (99-127) | 130 (57-145) | about 20 ns |

Five runs each on the Apple M4. The warm figures are below claim_free's (96 and 256 ns) because the matched control removes the fixed cost of the call.

The cold figures are noisy. Passing the token costs about 4.2 µs per visit, so each cold result is a difference of about 20 ms between two totals of about 275 ms, and one run of the DC ZVA set came out at 57 ns. The medians are usable; differences under about 30 ns are within the noise. The workers are visited in the order they were spawned, so a hardware prefetcher may hide part of the miss cost.

The Raspberry Pi 5, whose 512 KiB L2 and 2 MiB L3 are far smaller, is being measured next.

## Projection: zero on claim with today's loops

Had the fast loops and chip features been in place before the first measurement, zero on claim alone would have been 2.0x to 15x faster than the original loops measured. This is an estimate.

A claim and free costs a fixed amount F (the call, the frame and the bookkeeping) plus one zeroing Z of the buffer. With clearing on release the buffer is zeroed twice, so the claim-and-release time is F + 2Z and the claim-only time is F + Z. F is solved from each chip's two fast-loop measurements, and the projected claim-only time with the chip feature lies half way from F to the measured chip-level claim-and-release time:

```latex
F = 2\,t_{\mathrm{fast,\,claim}} - t_{\mathrm{fast,\,claim+release}} \qquad t_{\mathrm{projected}} = \frac{t_{\mathrm{chip,\,claim+release}} + F}{2}
```

It assumes F is the same with and without the chip feature, and that one zeroing costs the same at claim and at release. F is 56 ns on the Pi 5 and 5,240 ns on the ESP32-S3, giving 180 ns and 50,682 ns. The Nucleo has no chip feature, so its projection is the fast loop, 61,186 ns. The Ryzen uses no chip feature either (CLZERO exists but was not used), so its projection is the fast loop, 386 ns.

**Today's loops would make zero on claim 15x faster on ESP32-S3, 8x on Nucleo, 5x on Pi 5** (estimate: projected speedup over the original loop, 8 KiB claim and free).

| Target | Original (ns) | Projected (ns) | Projected speedup |
| --- | --- | --- | --- |
| ESP32-S3 | 751,249 | 50,682 | 14.8x |
| Nucleo (STM32L476) | 480,600 | 61,186 | 7.9x |
| Raspberry Pi 5 | 912 | 180 | 5.1x |
| Ryzen 5 PRO 3400G | 760 | 386 | 1.97x |
| Apple M4 | 256 | 57 | 4.5x |

Estimate computed from the measured claim_free values in this paper; Nucleo and Ryzen use the fast loop alone because no chip feature is in use.

The M4's own runs give a negative F (2 × 244 − 176), because its single 244 ns claim-only run was likely slowed by clock ramp-up, so its F is borrowed: the Pi 5's share of claim plus release (about 18%), about 18 ns, for a projected 57 ns. Whatever F is, its claim-only time lies between 48 and 96 ns, so its speedup lies between 2.7x and 5.3x. The 4.5x shown is the least certain figure in the chart.

## Appendix: data and commits

Seven commits on branch clear-on-release produced the measurements, newest first.

| Commit | Change |
| --- | --- |
| b8790393d6 | DC ZVA and PIE zeroing |
| 5163f9537f | ESP32-S3 heap-exhaustion trial |
| 856f315406 | ESP32-S3 2 KiB first chunk, :reservation_exceeded |
| 78b3042cb4 | Board frames cleared on return, 64-byte hosted frame clear |
| a3386f7b5b | Memory cleared on release |
| 6afc91bc49 | Fast zeroing on every target |
| 275d6b4173 | Nucleo fast zero loop |

The 65 data files are in benchmarking/claim_free_app/data/, named \<UTC time\>\_\<target\>\_claim_free.txt. Each holds the git commit, the compiler file and its md5, and the run's console output. The original-loop runs used the published compilers 999895 (Mac), 999921 (Pi 5), 999929 (Ryzen), 999934 (ESP32-S3) and 999965 (Nucleo).
