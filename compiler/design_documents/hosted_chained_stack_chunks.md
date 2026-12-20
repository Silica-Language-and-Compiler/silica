# Hosted chained stack chunks (design A, 2026-12-03; as built 2026-12-04)

Status: reviewed by Lee 2026-12-03 (decisions in §14); built in stages (§12) and, as of 2026-12-04, working on all three hosted targets. This document describes the runtime as built; decisions that changed after review are marked with their date (§14, §16). Open items are in §17. Branch `clear-on-release`. Targets: `apple_silicon_mac`,
`linux_aarch64`, `linux_x86_64`. The boards (`ESP32-S3_raw`, `STM32-L476RG_raw`) already chain chunks
([ports/esp32s3_xtensa_port.md](ports/esp32s3_xtensa_port.md) §8.3, `rt_actors.S` "Growable stacks",
[actor_memory_budget_plan.md](actor_memory_budget_plan.md) item F) and are not changed by this design.

## 1. Why

Before this design every hosted spawn reserved one contiguous inaccessible mapping of physical memory plus swap
(spec §15.1.2.2 "Reservation", commit 7deb300926) and the fault handler committed pages inside it. That had
three limits a million default spawns hit:

- address space: a million whole-machine reservations exceed a 47/48-bit user address space; the spec
  told such a program to lower the reservation, which is a declared size;
- mapping count: each actor costs two mappings (committed run + remainder); Linux's default
  `vm.max_map_count` (65,530) caps a process at about 32,000 actors;
- the message-boundary measure has to scan committed-but-unused stack to find what a message used.

Lee's requirement: hosted actors start small and grow without a declared size, a million default spawns
work, and clear-on-release (§12.4.4) clears exactly what a message touched.

## 2. Model in one paragraph

An actor's stack is a chain of chunks the actor maps for itself from the host (one anonymous mapping per
chunk) and gives back with `munmap`. There is no process-wide pool, no shared free list and no global
lock: the chain is the actor's own bookkeeping, and the limit is available memory. Nothing is taken at spawn.
The first dispatch gives the actor its first chunk; emitted code checks its stack need at function entry
against the current chunk and, when it does not fit, moves the new frame to the next chunk of the chain
(reusing a retained one or taking a new one). No frame or allocation ever moves once placed, so pointers
into frames stay valid. The current chunk is always the one that holds SP; chunks deeper than it are
dead and are reused by the next growth. At the message boundary the release policy keeps or returns
whole chunks, and the clear covers exactly the chunks the message reached.

## 3. Chunks

### 3.1 Chunk layout

```
 top  ────────────────  (16-aligned)
      frames, filled downward
      ...
 limit ──────────────── = base + 64 + R            (R: the reserve, §4.3)
      reserve R (unchecked leaves, runtime routines, the callee frame record)
 base + 64 ────────────
      header (64 B): next (deeper) chunk, prev (older) chunk, size, index in the chain,
                     owner ACB, flags (foreign, large), canary word (§10)
 base ────────────────
```

Sizes (D3, as built 2026-12-04): the first chunk is 16,384 bytes on 16 KiB-page hosts (Apple silicon) and
8,192 bytes on 4 KiB-page hosts; each new chunk is twice the previous up to 262,144 bytes, then 262,144; when
a single frame or frame allocation needs more, a large chunk of (need + R + one page) rounded up to the page.
Every size is whole pages, so the claim clear and the release clear run whole 64-byte turns. R is 2,048 bytes
on AArch64 and 4,096 bytes on x86-64 (§4.3). The first chunk is therefore 14,272 usable bytes above the limit
on AArch64 and 4,032 on x86-64.

### 3.2 Mapping and unmapping (design A)

- A chunk is one anonymous private read/write mapping (`mmap`), made by the actor that needs it, and
  given back by `munmap`. Chunks a release policy keeps stay on that actor's chain; nothing is shared
  between actors.
- Every chunk is zeroed when it is claimed, with cache-allocating stores (DC ZVA at 256 B+ on AArch64;
  `rep stosq` on x86-64, which is a cache-allocating clear, not a non-temporal one), although a fresh
  mapping reads zero: §12.4.4 forbids skipping the claim zeroing.
- A kept chunk the message touched is cleared at the boundary with cache-allocating stores; a chunk
  given back is cleared with the non-temporal release clear (`silica_rt_clear_release`) before `munmap`.
- Each chunk is one mapping. On Linux the runtime reads `/proc/sys/vm/max_map_count` once at start; when a
  chunk mapping fails, the actor ends with `(:explicit, :out_of_memory)` and the failure report names
  that limit and its value (a million actors each holding a chunk needs the limit raised on Linux).

## 4. The stack context and the entry check

### 4.1 Where the current chunk's bounds live

Each thread that runs emitted code has a **stack context**: `{ top, span }` of the current chunk, where
`span = top - limit`. A carrier loads the actor's context when it dispatches it; `grow` and the
re-derivation path (§4.4) update it.

- AArch64 (both targets), recommended: reserve **X28** as the pointer to the running context (the
  actor's ACB field, or main's static context). The check is one `LDP` off X28. X28 is callee-saved under
  AAPCS64, so libc and the runtime keep it. Cost: the register allocator loses one of X19..X28 (D1).
  Fallback: static TLS on Linux (`mrs` + two `add :tprel:` + `ldp`), Darwin TSD slot via `TPIDRRO_EL0`
  (an Apple private layout; not recommended).
- x86-64 (Linux only): static TLS, local-exec model: `fs:silica_rt_stack_top@tpoff` and
  `fs:silica_rt_stack_span@tpoff`, one memory operand each. x86-64 has no free register (regs/README.md:
  rbx, r12-r15 are all assigned).

### 4.2 The emitted check

`NEED(fn)` = the frame record + fixed part + the function's own transient bound (§4.3). It is known after
the body is emitted (the emitter already builds the prologue after the body: AArch64 inlines the sizes,
x86-64 sets `SVR_AREA` as an assembler symbol), so it is a constant per function.

AArch64, right after `STP X29, X30, [SP, #-32]!` / `MOV X29, SP` (X16, X17 are free at entry; SP cannot
be the second operand of SUB, so it goes through X17):

```
    MOV   X17, SP
    LDR   X16, [X28]                 // top
    SUB   X16, X16, X17              // top - SP (wraps when SP is above top: another chunk)
    ADDS  X16, X16, #NEED            // MOVZ/MOVK X17 + ADDS X16, X16, X17 when NEED > 4095
    LDR   X17, [X28, #8]             // span
    CCMP  X16, X17, #2, CC           // no carry: compare with span; carry: force HI
    B.LS  1f
    MOVZ  X16, #NEED_lo ; MOVK X16, #NEED_hi, LSL #16
    BL    silica_rt_stack_grow
1:
```

x86-64, right after the control prologue (`push rbp` / `mov rbp, rsp` / `sub rsp, SVR_AREA`; rax is free
at entry, D2):

```
    mov   rax, QWORD PTR fs:silica_rt_stack_top@tpoff
    sub   rax, rsp
    add   rax, NEED
    jc    2f                         // top - rsp wrapped: rsp above top
    cmp   rax, QWORD PTR fs:silica_rt_stack_span@tpoff
    jbe   1f
2:  mov   rax, NEED
    call  silica_rt_stack_grow
1:
```

The test is `limit <= SP - NEED` and `SP - NEED <= SP <= top`: the subtraction `top - SP` wraps when SP is
above top, and adding NEED can bring a wrapped value back below `2^64` (SP above top by less than NEED):
that case sets the carry, which fails the check. So a context that names a different chunk than the one
holding SP can only fail the check, never pass it (§4.4).

Leaf rule: a function that makes no calls and whose NEED is at most R_leaf (part of R) has no check; its
caller's check reserved R below the caller's own need.

### 4.3 The reserve and the transient bound

- **Transient bound.** Hosted code pushes operands and argument staging on SP between the fixed part
  and the floor (`STP ..., [SP, #-16]!`, `SUB SP, SP, #n`; x86 `push`, `sub rsp`). The emitter sums every
  SP decrement in the emitted body text (pushes and immediate subtractions; a pop never adds). The sum is
  an upper bound on the transient depth, so it is sound without a depth analysis. On x86-64 the sum also
  counts every `push` and `sub rsp, N` line (inline write sequences contain them). Every checked function
  keeps its transient bound T above the limit of the chunk it is in (the "floor rule"): the entry check
  establishes it for the first floor, and `L_dyn_alloc`, `L_adopt` and `L_ev_frame` keep it by testing for
  n + the unit's bound + 64 (§6). The unit's bound is the largest T of any function in the unit; the
  assembler computes it (`.set Lstb_cur` per function, emitted as `Lstb_unit`), so the compiler keeps no
  scan of the unit.
- **R** covers what runs below a checked function's deepest SP without a check of its own: the callee's
  frame record (32 B AArch64, 16 B x86-64 plus the return address), an unchecked leaf (R_leaf), and the
  deepest chain of runtime assembly routines callable from emitted code **excluding libc** (§9). Proposed
  R = 2,048 bytes on AArch64 (changed 2026-12-04 from the 65,536 the first build used) and 4,096 on
  x86-64. A static audit of the runtime's call graph (the cut is every native-call thunk, whose C function
  runs on the native stack) found the deepest straight chain below a checked function's SP at 1,328 bytes
  on Apple silicon, 1,376 on linux_aarch64 and 1,680 on linux_x86_64. The audit is an upper estimate and
  does not follow indirect calls; the x86-64 figure is approximate, hence 4,096 there until a run-time
  measurement shows 2,048 holds (§17).

### 4.4 The slow path: `silica_rt_stack_grow`

Entered with X16 = NEED (x86-64: r11), the frame record already pushed at SP (in the caller's reserve).

1. Find the chunk that holds the caller's SP: the context's chunk when SP is inside it, else walk the
   chain from the ACB (a stale context after an SP restore into an older chunk, §5). Reload the context.
2. If NEED fits below SP in that chunk, return (this was only a stale context).
3. Else take the next chunk: the retained `next` of the current chunk when its size fits NEED + R, else
   a new mapping (a too-small retained tail is cleared non-temporally and unmapped first), linked after
   the current chunk. The cap (§10) is tested against the stack chunks held, the new chunk and the state
   segments (and the foreign chunk): a growth that would pass it ends the actor with
   `(:explicit, :reservation_exceeded)`; a mapping the host refuses ends it with
   `(:explicit, :out_of_memory)` (D6). Main never grows (§10). `:stack_reserve_failed` keeps its atom
   index and is never raised on hosted targets.
4. Move the frame record: copy `[X29, X29 + 32)` (x86-64: `[rbp, rbp + 16)`, saved rbp and the return
   address; plus any incoming stack-passed arguments, D2) to the new chunk's top, set X29 = SP = that
   address (x86-64: rbp = rsp), update the context and the per-message reach (§8.1), and return to the
   prologue, which continues with its fixed part in the new chunk.

The old copy of the record is in the caller's dead transient area and is never read again.

There is **no shrink stub** and no return through the runtime: a hosted callee never pops SP (adopting
epilogue `LDP X29, X30, [X29]; RET`, x86-64 `jmp [rbp + 8]`), and every caller puts SP back itself after
the call (`call_post_sp_asm`: the pre-call SP, `L_adopt`, or `L_ev_frame`). SP returning into an older
chunk is therefore an ordinary instruction; the context goes stale and the next check that runs fails into
step 1. The deeper chunks are dead (everything below SP is dead, the hosted frame discipline) and stay
linked as the retained tail until the next growth or the message boundary.

## 5. SP restores and the stale context

Emitted SP restores that may cross into an older chunk: `MOV SP, [X29, #24]` after a call (all three
targets: `mov rsp, [rbp - 16]`), the self tail-call restart (`MOV SP, X29` / floor), `L_adopt`'s no-adopt
exit, and the runtime's switch back at the dispatch end. None of them touch the context. Soundness rests
on §4.2: the check compares against both ends of the context's chunk, chunks are disjoint, so SP in
another chunk always fails. Unchecked leaves run only under a checked caller in the same chunk.

## 6. Run-time-sized frame allocations, adoption and evacuation

These are the places that today assume caller and callee frames are contiguous.

- `L_dyn_alloc` (X16 = n): today `SP - n` with `silica_rt_stack_room` above 2,048 B. Chunked: if
  `n + transient + R` fits below SP in the current chunk, as today; else the block goes to the top of the
  next chunk (grow with need n + transient + R), the transient area `[SP, floor)` is copied under it,
  floor = block start. The frame then spans chunks; nothing already placed moves.
- `L_adopt`: today "SP below the pre-call SP" means the callee left nodes. Chunked: "SP differs from the
  pre-call SP" (a callee's SP is never above its entry SP within one chunk, and in another chunk the
  address order means nothing). The transient area moves under the callee's SP; when that chunk has no
  room, into the next chunk.
- `L_ev_frame`: today a node is the callee's when it lies in `[entry SP, pre-call SP)`. Chunked: a node is
  the callee's when it lies in the logical range from the callee's SP up to the pre-call SP: above SP in
  SP's chunk, anywhere in a chunk strictly between, below the pre-call SP in the pre-call SP's chunk. A
  helper `L_in_callee(p)` walks the (short) chain between the two chunks. The Cheney scratch and the final
  copies use the same "room or next chunk" rule as `L_dyn_alloc`.
- `silica_rt_stack_room` on an actor chunk becomes "room in the current chunk, else grow", for callers
  that can accept SP landing in the next chunk (all three above); on main and native thread stacks it
  keeps today's page probing.
- The frame clear on return (`frame_clear_on_return_asm`, §12.4.4) clears `[SP, X29)`. When SP and X29
  are in the same chunk (the common case: one compare against the context) the inline clear runs as now;
  otherwise `silica_rt_frame_clear_span(SP, X29)` clears `[SP, top of SP's chunk)`, every chunk between
  in full, and `[base + 64 of X29's chunk, X29)`, all with cache-allocating stores (the memory is reused at
  once).
- A prepend's "is the list's chunk in the prepending frame" test (`L_list_prepend_bytes`, which decides
  whether a pointer element may go into the chunk's free slot in place) is the same range. Added
  2026-12-20: it was the address test `SP <= chunk < X29` alone, which a frame lying across two chunks
  turns into "anything the host mapped between the two chunks" (the actor's state area, in the report:
  the element's pointer went into the state's list chunk, which the evacuation rightly takes for old,
  and was lost with the callee's frame). The address test now runs only when `SP <= X29` and both are
  within the chunk the context names (the entry check's arithmetic); otherwise
  `silica_rt_frame_holds(address)` walks the frame's parts as `silica_rt_frame_clear_span` does and
  answers. Trial: `stack_chunks_addition/prepend_state_list_frame_across_chunks`.

## 7. The state area (D4, superseded 2026-12-04)

Decision of 2026-12-03 (D4): the state area lives at the top of chunk 0, with the edge and the header as
in chunk 15, and the stack starting at the edge. **Superseded by Lee, 2026-12-04.** The actor's state
lives in its own chain of segments, separate from the stack chunks. This is the board design
(`rt_state.S`, "the state chain") ported to the hosts.

- **Segments.** A segment is one anonymous mapping of whole pages from the same chunk mapper, with a
  64-byte header (next, size, bump cursor, end, owner ACB, flags, canary). The first segment also holds
  the free-list head table. The first segment is one page; each further segment is twice the last, up to
  262,144 bytes; a node larger than that gets a segment sized to it, rounded up to the page.
  Sizes are whole pages so that the claim clear and the release clear both run whole 64-byte turns.
- **New nodes.** An exact-size hole in any segment, else a bump in the current segment, else a new
  segment linked at the tail. The tail a node does not fit is pushed on the free lists as one hole.
- **Containment.** "Is this pointer in the actor's state?" is a positive walk over the actor's segments,
  with a one-entry last-hit word in front. An unclassified pointer costs a redundant copy, never a
  pointer left into freed memory.
- **Nodes move only at a compaction.** A compaction maps one fresh segment sized to the live nodes,
  copies into it, and clears and unmaps the old segments, so the dispatch-end scratch is not needed.
  Under `:keep_state_area` the old chain's first segment is kept (cleared) as a spare, and the next
  compaction copies into it when it is large enough; a spare too small is unmapped first. The spare trails
  the state's size by one compaction, so committed state settles at twice the live size
  (2 x round_page(1,104 + live bytes)) one compaction after growth stops (worked out 2026-12-04 for
  `state_mixed_sizes_proven_path`; the first reading after growth is lower than the settled one). Under
  `:shrink_after_compaction` and `:compact_on_request` there is no spare.
- **Retained (pinned) buffers** are allocated directly in a segment, never in a frame, and never move
  (a pinned actor does not compact).
- **Clearing.** Every segment is zeroed on claim and cleared on release (§12.4.4); a freed node is
  cleared when it is freed, and a hole taken from a free list is not cleared again (it was cleared when
  freed). The kept spare is cleared when it is kept and again when it is taken (a claim).
- **Policies.** Stack release policies and the boundary clear do not touch the state segments. An idle
  actor holds its segments and nothing else, so chunk 0 is an ordinary chunk with no "kept only if it
  holds state" rule. The cap counts stack chunks, state segments and the foreign chunk together (§10); passing it is
  `:reservation_exceeded`, a refused mapping is `:out_of_memory`. `get_actor_memory_usage` adds the
  segments to `committed` and `high_water`, not to `retained`.

Rejected: relocating the state into a larger first chunk when it outgrows chunk 0 (a copy of the whole
state at each growth, and a scratch to house); and the "inverted test", where a pointer is new when it
lies in a stack chunk the message touched and old otherwise. The inverted test is unsound: the mailbox
buffer of the message being served, a call node's buffer and owned reports are new but lie outside the
stack chunks, so a state that kept part of its message would keep a pointer into memory freed a few
instructions later. Its failure direction is also wrong: an unclassified pointer is kept, not copied.

## 8. The message boundary

### 8.1 What a message touched

The ACB records the deepest chain index the message reached (set by grow). The touched chunks are
chunks 0..reach (the state is in segments, §7). Nothing is scanned: `silica_rt_stack_measure` goes away.

Within a touched chunk the whole usable part is cleared (open decision D5: an optional per-chunk low-water
SP, stored by the check's slow path only, cannot bound the reserve region used by unchecked code, so
whole-chunk clearing is the sound default; the first chunk is small).

### 8.2 Release policies (whole chunks)

| Policy | Kept after the boundary | Returned |
| --- | --- | --- |
| `:release_on_return` | nothing (the state segments are not chunks and stay) | every chunk |
| `:keep_last_message` | chunks 0..reach | the deeper retained ones |
| `:track_recent_peak` | chunks 0..max(reach over the last 32) | the deeper ones |
| `:keep_high_water` | all | none |
| `:release_when_idle` | all until the idle period, then as `:release_on_return` (the carrier's sweep, as today) | — |

### 8.3 Clearing (§12.4.4)

- Kept touched chunks: cleared with cache-allocating stores (DC ZVA on AArch64; `movdqa` on x86-64): they
  are reused by the next message.
- Returned chunks: cleared with the release clear (`silica_rt_clear_release`). AArch64: STNP + DMB ISHST.
  x86-64: `movntdq` + SFENCE from 4,096 bytes up, the claim-style clear below that. Then unmapped.
- The kept state spare is cleared once, when kept, and not on reuse.
- Kept chunks the message did not reach are already zero and are not touched (this is where the scan
  cost of today's design disappears).

### 8.4 Actor end

Every stack chunk and every state segment is cleared non-temporally and unmapped.

### 7.1 Values of any depth (2026-12-04)

The copier and the measurer that place values (send, call, reply, spawn state, the state placement at a
dispatch end, `add_child` / `start_child`) recurse once per nesting level. They are bounded walkers: at each
entered level they compare SP with the floor of the stack they are on, and when a level does not fit they
take the next chunk (`silica_rt_stack_next_chunk_try`) and run the level on its top. By where SP is:

- In a chunk of the current actor's chain: the level runs in place when it fits, else on the next chunk of
  the actor's chain. The cap applies as for any chunk.
- Not on the actor's chain (the state placement after SP has returned to a carrier's or a dangerous actor's
  thread stack, or `main`, which has no actor): the first 32,768 bytes are used in place, then the level
  runs on a chain of the walk's own (zeroed context, chunks from the same mapper, claim-cleared and
  release-cleared, unmapped when the walk ends). Its bound is memory. In `main` a margin of 65,536 bytes is
  kept under the floor of each such chunk for libc.
- A chunk that cannot be had ends the actor with the reason the entry would give (`:reservation_exceeded`
  when a cap would be passed, `:out_of_memory` for a host refusal).

So a value of any depth can be sent, replied, passed as spawn state and kept as state. Deep recursion in
`main`'s own frames is a different matter: `main` runs on the OS thread stack and ends with fault 70 at the
guard page (§10).

## 9. libc, FFI and signals

- **libc from the runtime.** Runtime routines called from emitted code run on the actor's chunk; libc's
  depth is not ours to bound. Every libc call the runtime makes while it may be on an actor chunk goes
  through `silica_rt_native_call`, which switches SP to the thread's native stack (a carrier's saved SP
  at ACB #368, a dangerous actor thread's own stack, main's own) for the call and back. This keeps R
  small. The alternative is R ≥ 16 KiB, which makes every first chunk 32 KiB.
- **FFI and guarded calls** (decision of 2026-12-04, replacing the D7 wording that put them on the native
  stack): foreign code runs on its own chunk of the actor's chain, with a guard page below it, as on the
  boards. The mapping is page 0 the header, page 1 `PROT_NONE`, then the foreign stack plus the reserve.
  The actor's stack policy releases it like any other chunk (the guard page is made accessible again
  before the clear and the unmap). A foreign frame that runs off the stack faults on the guard page, the
  fault handler takes the guarded foreign path, and the actor ends. The foreign stack is 262,144 bytes by
  default and `SILICA_FFI_STACK_BYTES=<bytes>` sets it per process. The foreign chunk is counted against
  the cap with the stack chunks and state segments (a cap smaller than the first chunk plus the foreign
  chunk ends the actor at its first foreign call). The runtime's own libc calls stay on the carrier's
  stack. Foreign calls are made only by dangerous actors, which run on an OS thread of their own for their
  whole life; the foreign function is called on that thread, on the actor's foreign chunk, with no separate
  FFI worker thread. Main's foreign calls run on main's stack.
- **FFI arena.** The hosted FFI arena is cleared when it is mapped and when it is released, and it is
  unmapped whole together with its guard page.
- **A state the runtime cannot follow.** A spawn whose initial state the type descriptors cannot follow
  ends the new actor with (`:explicit`, `:out_of_memory`), the same reason as a state chain that cannot be
  allocated; on `main` the spawn aborts as a message block does.
- **Immediate binding.** A hosted Linux program (linux_aarch64 and linux_x86_64) is linked with `-Wl,-z,relro -Wl,-z,now`, so every libc symbol is bound at load and no call from an actor's stack chunk ever runs the dynamic linker's lazy resolver on that chunk. The link lines of the trial makefiles, the compiler's own link (`LDFLAGS_STACK` in `compiler/src/Makefile`) and the documented example link commands all carry the flags. macOS links and board links are not affected.
- **Signals.** Every thread that runs emitted code (main, each carrier, each dangerous actor's thread) has
  an alternate signal stack, and the handlers for SIGSEGV, SIGBUS, SIGILL and SIGFPE are installed with
  `SA_ONSTACK`, so no signal frame is ever written to an actor chunk and R need not hold one. A fault on an
  actor chunk is not stack growth (there is no fault-driven growth): it is a memory fault of the actor
  (fault 70 path, `:memory_fault`). A fatal fault always prints its fault line, including when the faulting
  pc is 0 (the symbol lookup is skipped then).
- **Signal handlers of foreign code (decided 2026-12-04).** Foreign code that installs its own signal
  handler MUST install it with `SA_ONSTACK`. Foreign code runs on its own guarded chunk and emitted code runs
  on small chunks; the room kept below a chunk's limit is 2,048 bytes on AArch64 and 4,096 bytes on x86-64,
  which is less than a kernel signal frame, so a handler must run on the thread's alternate signal stack. The
  runtime installs one on every thread that runs actors and its own handlers use it. A foreign handler without
  `SA_ONSTACK` is outside the language's guarantees (undefined behaviour of the program, like any other
  misuse in dangerous foreign code).
- **Alternate stack clears.** An alternate stack is cleared on claim and on release (x86-64: the 64 KiB
  mapping of a carrier or dangerous-actor thread). Main's is 64 KiB of `.bss`, cleared once at handler
  install. On the AArch64 trees that `.bss` symbol is 16-byte aligned.

## 10. Other pieces

- **Main.** Main runs on the process stack. Its context is `{ top = ~0, span = ~0 }` (the check always
  passes) and today's page probes (`frame_spill_probe_asm`, `silica_rt_stack_room` probing) stay for it,
  so a main overflow still reaches the OS guard and reports fault 70. Deep recursion in `main` is bounded
  by the OS thread stack (8 MB by default on the Linux hosts); a trial that builds a very deep value
  builds it inside an actor.
- **Dangerous actors** run their behaviours on chunks like carrier actors; their thread stack is their
  native stack for the runtime's libc calls (§9).
- **Carriers and migration.** A carrier loads the dispatched actor's context; chunks belong to the actor,
  not the thread, so `migrate_actor` needs nothing new. The idle sweep returns chunks of idle
  `:release_when_idle` actors (the actor is not running). The carrier's idle-release budget counts the
  stack chunks kept (decision of 2026-12-04).
- **A parked caller** (a `call` awaiting its reply) keeps its chain; the replier's `silica_rt_reply_place`
  puts the reply under the caller's published SP in the caller's current chunk when it fits, else in the
  caller's next chunk (the caller is parked, so its chain is stable; the chain is changed under the
  caller's ACB lock), and the caller adopts it on waking as today.
- **Lowered reservation (as built 2026-12-04).** `stack_policy(reserve, ...)` is an optional cap on the
  bytes of all the actor's stack chunks, state segments and foreign chunk, rounded up to whole pages; `0`
  means no cap. The cap is counted in whole chunks: 262,144 holds two chunks (245,760 on 16 KiB pages) and
  one state page exactly. Passing it ends the actor with `(:explicit, :reservation_exceeded)`; a mapping the
  host refuses ends it with `(:explicit, :out_of_memory)`, on Linux with a separate standard-error line
  naming `vm.max_map_count`. `:stack_reserve_failed` stays a defined atom and is never raised. A cap
  smaller than the first chunk ends the actor at its first dispatch. The cap is tested when a stack chunk is
  mapped (stack chunks held + new chunk + state segments) and when a state segment is mapped (state
  segments + new segment + stack chunks held), so neither side can slip past it.
- **Detection aid.** The header's canary word is checked at the boundary (cheap); a mismatch is reported
  as a runtime fault of the actor. It is a check on the R accounting, not part of the model.
- **`get_actor_memory_usage`.** reserved = the cap in force (page-rounded), or 0 for none (D8);
  committed and high_water include stack chunks, state segments and the foreign chunk; retained = held after
  the last boundary (stack only). An actor spawned and never dispatched reads 0; under `:release_on_return`
  an idle actor holds no stack chunk; an ended actor reads all zeros once its memory is released, and the
  exit notice (DOWN) is sent before that release, so a reader may briefly see non-zero values. A trial
  that wants the zeros polls with a bound rather than reading once at the DOWN (2026-12-04).

## 11. Specification changes (§15.1.2.2, §22.4, ~15031)

- (Done.) Replace "Dedicated Allocation: one contiguous reservation made at spawn", the whole "Reservation"
  block and "Commitment and Growth" with: a stack is a chain of runtime chunks; nothing is taken at spawn;
  the first dispatch takes the first chunk; a function whose need does not fit moves to the next chunk;
  no frame ever moves. The spec now states the chunk sizes as built (16,384 / 8,192 first chunk, doubling to
  262,144, reserve 2,048 / 4,096) and the page rule, because they are observable through
  `get_actor_memory_usage`.
- `:stack_reserve_failed` can no longer happen at spawn (keep the atom reserved, or remove; D6).
- An actor that cannot get a chunk ends with `(:explicit, :out_of_memory)`; a lowered cap passed ends it
  with `(:explicit, :reservation_exceeded)`.
- The release algorithms keep or return whole chunks (wording of each policy).
- "A fault inside an actor's reservation is stack growth" goes; a foreign fault rule in §15.4 loses its
  precedence clause.
- (Done.) Stack-policy parameter text (~15031): `reserve` is an optional cap, `0` none.

## 12. Work, in order (after review)

1. Chunk map/unmap with both clears, the Linux map-count read, `silica_rt_native_call` (all 3 hosts).
2. Emitter: transient bound, NEED, the entry check, the leaf rule, X28 reservation (AArch64) / TLS (x86).
3. `L_dyn_alloc`, `L_adopt`, `L_ev_frame`, `silica_rt_stack_room`, frame clear across chunks.
4. Dispatch entry/exit on chunks; the state segment chain (§7, replacing "state at chunk 0's top").
5. Release policies on chunks, boundary clear, actor end; remove the reservation, the measure, the
   growth fault path and the per-actor alt-stack madvise.
6. libc through the native stack; FFI on its own guarded chunk.
7. Reply placement, idle sweep, `get_actor_memory_usage`, spec text, goldens.

Built 2026-12-04, in this order: the state chain (slices A and B); the foreign chunk and the retained
buffer in a segment (slice C); the removal of the reservation, so that there is one mode and no
`SILICA_STACK_CHUNKS` switch (slice D); the floor rule, the assembler-computed unit bound and the fault
line for pc 0 (slice 3c); bounded value walkers (B1); the reserve lowered to 2,048 / 4,096 and the first
chunk to a page; parameter homes for tail loops.

## 13. Trials

The suites that exist (2026-12-04), under `trials/`:

- `stack_chunks_addition`: deep recursion across chunks (scalars, adopted composites, evacuated composites),
  `alloc_buf` sizes around the room left and above the largest chunk, a frame larger than a chunk, the
  release policies, clear on release, the tail-loop trials (`keep_dynamic_tail_loop_many_args`,
  `tail_loop_float_and_record_params`), and the nested-value trials (`nested_value_sent_*`,
  `nested_value_call_reply_*`, `nested_value_spawn_state_*`, `nested_value_state_placement_*`,
  `nested_value_deeper_than_cap`).
- `state_segments_addition`: the state chain, compaction, the kept spare (`state_mixed_sizes_proven_path`),
  lowered caps (`state_lowered_reserve_*`), and idle usage under `:release_on_return`
  (`state_idle_usage_release_on_return`).
- `actor_stacks_addition`: the stack-policy trials, including `stack_cap_*` (a cap passed by stack or by
  state ends the actor with `:reservation_exceeded`) and `stack_huge_reserve_*` (a huge cap is only a cap).
- `ffi_addition/app_foreign_chunk_trials` and `ffi_addition/app_retained_in_segments_trials`: foreign calls on
  the guarded chunk from an actor deep in a chunk, the foreign chunk counted against the cap, and retained
  buffers in segments.
- `million_default_spawns_addition`: a million default spawns, each run once, with and without state.

Still wanted: a `call` whose reply is placed into a parked caller whose chunk is full; `migrate_actor` of an
actor holding several chunks under `:keep_high_water`; a measurement trial for the reserve (§17).

## 14. Decisions (Lee, 2026-12-03)

- D1: X28 is reserved on AArch64 for the stack context; x86-64 uses fs-relative static TLS.
- D2: left to the implementation, from the code (recorded in the stage notes).
- D3: first chunk 8 KiB or the page, doubling to 256 KiB, large chunks for big frames; R about 2 KiB
  after an audit of the runtime routines' depth. **As built, 2026-12-04:** first chunk 16,384 (16 KiB
  pages) or 8,192 (4 KiB pages); doubling to 262,144; R 2,048 on AArch64 and 4,096 on x86-64.
- D4: the state area at the top of chunk 0. **Superseded 2026-12-04** (Lee): state lives in its own
  chain of segments (§7); retained buffers in segments; segments double to 256 KiB.
- D5: clear exactly the chunks a message touched; `silica_rt_stack_measure` goes away.
- D6: a growth that cannot get a chunk ends the actor with `:out_of_memory`; `:stack_reserve_failed` stays
  in the atom tables (no index moves) and is never raised; a lowered reserve is an optional cap ending the
  actor with `(:explicit, :reservation_exceeded)`. 2026-12-04: the cap includes the foreign chunk and is
  counted in whole chunks.
- D7: the runtime's libc calls run on the native stack through `silica_rt_native_call`. Amended
  2026-12-04 (Lee): FFI calls run on their own chunk with a guard page (§9), default 262,144 bytes,
  `SILICA_FFI_STACK_BYTES`.
- 2026-12-04 (Lee): the carrier's idle-release budget counts kept stack chunks.
- D8: `get_actor_memory_usage` reports the cap as reserved, 0 with no cap.
- D9 and the pool: replaced by design A (§3.2): no pool; each actor maps and unmaps its own chunks.

## 15. Measured (2026-12-04)

A million default spawns, each actor run once (first spawn to last spawn returned; whole process; peak
resident set):

| Host | First spawn to last returned | Whole process | Peak resident |
| --- | --- | --- | --- |
| Apple M4, 16 GB, 16 KiB pages | 3.17 s | 3.70 s | 4,292 MB |
| Apple M4, with one record of state each | 6.16 s | 6.57 s | 4,184 MB |
| Ryzen 5 PRO 3400G, 13.9 GB, 4 KiB pages | 10.06 s | 10.99 s | 8,612 MB |
| Ryzen 5 PRO 3400G, with one record of state each | 16.63 s | 18.00 s | 12,334 MB |

A million 16 KiB chunks is about 16 GB; macOS appears to compress the idle zeroed chunks, which is why the
M4 figure is far below that. An actor that is spawned and never dispatched costs its 656-byte control block.

## 16. Decisions that changed after review (2026-12-04)

- No reservation and no bring-up switch. The first build kept the reservation behind `SILICA_STACK_CHUNKS`;
  once the reservation mapping was removed there was nothing for "off" to mean, so there is one mode and the
  variable is no longer read. Rejected: keeping both modes (the reservation is the address-space limit this
  design exists to remove).
- State in its own segments (§7), superseding D4. Rejected: the state at the top of chunk 0, and the
  inverted test.
- Foreign calls on their own guarded chunk (§9), superseding the D7 wording that put them on the native stack.
- The reserve is a cap over stack chunks, state segments and the foreign chunk, and it is tested from both
  sides (§10). Before this the stack side tested only the stack.
- R lowered from 65,536 to 2,048 / 4,096, after bounded value walkers (§7.1) removed the one recursion the
  reserve had to absorb. Rejected: keeping R large (every first chunk would be 80 KiB or more).
- A DOWN does not promise zero usage (§10): the notice is sent before the actor's memory is released.
  Rejected: delaying the DOWN until the release (a two-phase watch end, and the supervisor's exit notice
  would still precede it).
- Decided 2026-12-04 afternoon (Lee); implementation in progress, not yet built:
  - x86-64 clears use SSE2, one code path, no CPU test:
    - claim clear: `movdqa` (accepts any address and any count; byte and 8-byte stores to a 16 boundary,
      then 64 bytes a turn);
    - release clear: from 4,096 bytes up, `movntdq` (64 bytes a turn) followed by SFENCE; below 4,096
      bytes, the claim-style clear with no fence. The threshold was 256 and moved to 4,096. Measured on a
      Ryzen 5 PRO 3400G, release of 256 bytes: non-temporal 63.9 ns warm and 60.8 ns cold, claim-style
      4.4 ns warm and 31.6 ns cold. At 4,096 bytes: 152.7 ns and 151.9 ns non-temporal, 68.6 ns and
      423.1 ns claim-style, so 4,096 is the first measured size where non-temporal wins on cold memory.
      Sizes between 256 and 4,096 were not measured. Whole mappings are a page or more and stay
      non-temporal.
    - the claim clear is about 3.2 times faster than the old `rep stosq` at 256 bytes, 1.35 times at 4 KiB and
      1.1 times from 64 KiB; the release clear is about 1.25 times faster from 4 KiB. AVX2 and CLZERO
      measured no better than SSE2.
    - the inline frame clear on return is SSE2 as well (`movdqa` 16 bytes at a time, 8-byte stores at an
      unaligned end).
    - `xmm15` is a runtime scratch register for these clears.
  - Signal alternate stacks are cleared on claim (right after the 64 KiB mapping is made, before
    `sigaltstack`) and on release (before the unmap). Main's alternate stack is 64 KiB of the image's
    `.bss`; it is cleared once, at handler install. A carrier's alternate stack is never unmapped.
  - The kept state spare is cleared on free only: once, over the whole segment, when it is kept. It is not
    cleared again on reuse, like kept chunks and holes.
- Decided 2026-12-04 (Lee): foreign code that installs its own signal handler must use `SA_ONSTACK` (§9;
  specification §15.4.13.5).
- Decided 2026-12-04 (Lee): the x86-64 release clear keeps its 4,096-byte threshold for the non-temporal
  path, after the size sweep in `benchmarking/x86_zeroing_methods/README.md`.

## 17. Open

- Constant stack for tail loops whose parameters hold nested nodes. A general answer must move what the new
  arguments reach up to the new floor each iteration; that is a compaction policy and sits against the
  rule that reclamation is deterministic. Also open: a self tail-recursive function with a record or tuple
  result is not compiled as a loop at all.
- The transient bound is a sum, not a depth. A depth needs the depth at every label taken as the maximum
  over its branch sites; a unit's helpers therefore ask for the largest sum in the unit.
- The x86-64 reserve is 4,096 pending a run-time measurement of the deepest chain under a limit (the
  audit's x86-64 figure is approximate); the AArch64 value needs the same measurement before it is final.
- Written, not yet built: the SSE2 clears, the alternate-stack clears and the kept-spare rule decided in §16
  (2026-12-04 afternoon).
- The x86-64 release threshold is decided at 4,096 bytes (§16), from the size sweep in
  `benchmarking/x86_zeroing_methods/README.md`. A whole-program run of `claim_free_app` at 1 KiB, 4 KiB and
  64 KiB is optional.
- Compile time grows about with the square of the number of large record literals in one function and of
  their field count. Measured on linux_x86_64 with the new compiler: 2 x 125 fields 4 s; 8 x 125 28 s;
  16 x 125 126 s; 34 x 125 497 s; 8 x 500 831 s. The emitter takes about 70 % and the parser about 20 %.
  To be fixed on its own branch.
- On the two-core ESP32-S3, as on the hosted targets, an actor's end is announced (DOWN, exit notice)
  before its memory is returned, so a restart on the other core can meet a heap that is not yet free.
- Tail loops with nested-value parameters do not yet run in constant stack: a 50,000-element list built by
  a tail-call prepend needed 8-32 MiB.
- Returning a large list peaks at about 3.5-4 times the list. A function that builds 18,000 int64 elements
  (about 1 MB) and returns the list to its caller makes the stack high water reach 3.7-3.9 MB. The return
  copies the whole list out of the callee's chunk into the caller's, and the scratch for that copy grows by
  doubling. Candidate fixes: size the scratch from the list length up front, which should bring the peak
  near 2 times the list, or hand the callee's chunk or chunks to the caller without copying. The trial
  `stack_chunks_addition/list_returned_to_caller_peak_within_ceiling` records today's peak (ceiling
  4,200,000 bytes); lower its ceiling when a fix lands.
- An actor whose state is not proven unchanged recopies its whole state at the end of every dispatch.
- No proven-path updater exists for list or string state, so the large-hole reuse path of the state chain is
  not reachable from source.
