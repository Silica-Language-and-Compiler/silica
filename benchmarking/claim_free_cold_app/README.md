# claim_free_cold: cold and warm memory claim speed

`claim_free_app` claims its 8 KiB buffer at the same stack address every time, so the buffer is always in L1. This program reports the time of one claim and free (8 KiB `alloc_buf`, zeroed on claim, cleared on release) when the memory is cold, next to the same time when it is warm, measured the same way. Targets: `apple_silicon_mac`, `linux_aarch64`, `linux_x86_64` (each built and run natively on its host). No boards: the Nucleo has no cache.

## Method

The clock is read inside the worker actor, immediately before the claim and immediately after the free (the return of the claim function), and the intervals are added up:

```
t0 <- monotonic_time();  answer <- claim_one(1, words);  t1 <- monotonic_time();  interval = t1 - t0
```

Inside the interval: the call to `claim_one`, the claim (the zeroing of the buffer), the buffer reads and writes, the free (the clear of the frame as `claim_one` returns), and one clock read's worth of overhead. Outside it: message delivery, the worker's dispatch, the cast that forwards the token, and the message-boundary clear of the stack chunks. Since hosted actors use chained stack chunks, that boundary clear covers the whole usable part of every chunk a message reached in every pass; an earlier version of this benchmark subtracted a 1-element control pass and the subtraction cancelled the cold cost, because the control paid the same boundary clear. Nothing is subtracted from a control pass now.

Clock overhead is measured directly: pass kind CLOCK times the same two clock reads and the same `case` with the claim replaced by a constant. Its per-interval average is printed and subtracted once from every figure (the raw interval per visit is printed too).

Cold: 8,192 workers (`worker_count()`) form a chain and one token goes through them. A worker claims on its own stack chunk, forwards the token and sleeps until the next pass. Workers use `:keep_high_water`, so every pass hits the same chunks. Between two visits of one worker the other 8,191 each touch their kept first chunk (16,384 bytes on Mac and linux_aarch64, 8,192 on linux_x86_64) and clear it at their boundary: at least 128 MiB written, against 16 MiB of M4 L2, 2 MiB of Pi 5 L3 and tens of MiB of x86 L3. No sweep loop of our own is involved; the eviction is the other workers' ordinary work. Constant to change: `worker_count()`.

Warm: a WARM visit makes the same claim and free once untimed, then again inside the timed interval, so the second claim finds the same lines (same chunk, address and size) in L1. Cold and warm visits share the chain, the messages, the clock reads and the cache pressure; the five pass kinds (CLOCK, COLD 8 KiB, WARM 8 KiB, COLD 2 KiB, WARM 2 KiB) are interleaved `rounds()` = 8 times, so drift hits all alike. Pass 1 only primes: each worker takes its chunk(s) from the system.

What is still partly warm in a COLD visit: the worker's dispatch and frames sit at the top of the chunk, just above the buffer, and the actor's control block and state are read before the clock starts, so a few lines near the buffer are fetched before the interval. The buffer itself (64 lines of 128 bytes for 8 KiB on the Mac) is the cold part.

## Claim sizes and the linux_x86_64 first chunk

The first stack chunk has 14,272 usable bytes on AArch64 hosts and 4,032 on linux_x86_64. The 8 KiB claim fits it on Mac and linux_aarch64. On linux_x86_64 it moves to a second chunk (16,384 bytes); that chunk change is inside the timed interval, and the second chunk is cleared at the boundary like the first. So the 8 KiB figure is claim_free's size but not the same path on x86. A 2 KiB claim is therefore measured as well; with its frames it should fit the 4,032-byte first chunk on every host (not verified; see the report), and is the figure comparable across hosts.

## Output

```
claim sizes bytes: 8192 and 2048
workers: 8192, rounds: 8, timed intervals per kind: 65536
wall ns of all passes: <ns>
interval totals ns: clock <..>, cold 8 KiB <..>, warm 8 KiB <..>, cold 2 KiB <..>, warm 2 KiB <..>
CLOCK ns per empty interval (subtracted from every figure): <ns> (<ps> ps)
COLD ns per 8 KiB claim+free: <ns> (<ps> ps), raw interval ns: <ns>
WARM ns per 8 KiB claim+free: <ns> (<ps> ps), raw interval ns: <ns>
COLD minus WARM ns, 8 KiB: <ns>
COLD ns per 2 KiB claim+free: ...
WARM ns per 2 KiB claim+free: ...
COLD minus WARM ns, 2 KiB: <ns>
bad passes: 0, pass checksum expected 8192
```

Each claim reads its buffer's last element before storing; a pass adds the answers (1 each when zeroed), so the sum must be 8192 (`bad passes: 0`; exit status 0 when all are right, 1 otherwise). The `COLD ns per 8 KiB claim+free:` and `WARM ns per 8 KiB claim+free:` prefixes are unchanged; the old `footprint bytes`, `warm cycles` and control-pass lines are gone, so data files from before this change are not comparable and were made with the invalid subtraction method.

## Limits

- monotonic_time resolves about 1 us on the Mac: one interval is 0 or 1,000 ns. The sum over 65,536 intervals is unbiased if the clock phase is uncorrelated with the loop; standard error about 2 ns or less per claim. The CLOCK figure is a sample of the same kind.
- The token hops between carrier threads, so a worker's line may be in another core's cache (a cross-core transfer, not a memory read). Workers are visited in allocation order, which may help a prefetcher.
- If COLD is close to WARM, either cold zeroing is cheap (DC ZVA allocates lines without reading them) or eviction failed; vary `worker_count()` (512, 2,048, 8,192, 32,768) to see whether COLD moves. On Linux 32,768 workers may reach `vm.max_map_count` (one mapping per chunk and state segment).

## Run

```sh
cd claim_free_cold_app
./build.sh <target>
./run.sh <target>
./record.sh <target> [note]    # writes data/<UTC>_<target>_claim_free_cold.txt
```
