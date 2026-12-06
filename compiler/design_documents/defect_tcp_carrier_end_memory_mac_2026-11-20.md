# Defect: ended (:tcp) carrier memory on a loaded Mac

Recorded 2026-11-20. Status: **fixed 2026-11-28**; the trial runs on the Mac again. The sections below are the record as
it stood while the defect was open.

Note 2026-12-05: the ESP32-S3 has no stack-chunk free list any more. A released stack chunk goes straight back to the
heap, cleared on release. The lines below that mention that list describe the board as it was on 2026-11-20.

## Resolution (2026-11-28)

An ending actor with no supervisor wrote its root-exit note under a process-wide lock before it gave back its stack and
thread, so ended actors waited on one another whenever the write to standard error was slow, as it is when the trial's
output file is on a busy disk. An ending actor now records that a note is owed and takes the lock only if it is free; the
holder writes every owed note. The same change is in the linux_aarch64 and linux_x86_64 runtimes. With standard error
read slowly, the trial program peaked at 71 threads and 10.5 MB; before the change the same run passed 2,000 threads and
400 MB.

## What fails

Trial `trials/transport_addition/app_transport_tcp_close_after_end/dangerous_tcp_carrier_end_memory`
(apple_silicon_mac only). The program runs 60,000 `(:tcp)` carriers whose dial is refused at once; each tells
its owner `(:link_down, :fault)` and ends itself. The harness measures the peak resident set against the
ceiling in `dangerous_tcp_carrier_end_memory.max_rss_mb` (60 MB).

| Run | Peak resident set |
| --- | --- |
| Full parallel trial run on the Mac, 2026-11-19 (run directory `20261119-235543`) | 261.4 MB (fails) |
| Earlier full parallel run the same day, older trial source (`20261119-180851`) | 77.1 MB (fails) |
| The same binary run alone on the Mac, twice | 10.8 MB, 11.0 MB |
| The same binary with 20 CPU-bound processes running (10 cores) | 13.8 MB, 16.4 MB |
| linux_aarch64 and linux_x86_64, full parallel run | under the ceiling (passes) |

The program's output is correct in every run (`60000 carriers ended`, exit code 0). Only the memory ceiling
fails, and only inside a full parallel trial run on the Mac.

## What is known

- The trial source bounds the carriers the program has started and not yet heard from: `main` starts 64, and
  the owner starts one replacement for each `:link_down` it receives. A carrier sends `:link_down` before its
  own thread has finished ending, so the number of threads that still exist can be higher than 64.
- 261 MB is close to 4,096 threads (the hosted thread cap) times a 64 KiB stack (262 MB). This suggests that
  ended carrier threads were not yet released and piled up to the cap. **This is an inference from the number;
  it has not been confirmed by measurement.**
- CPU load alone did not reproduce it. What in a full trial run causes it (memory pressure, many processes
  starting and ending, socket activity from the other tcp trials) is not known.

## What is not known

- Whether the cause is in the Silica runtime's thread exit path on the Mac (for example, an ended actor's
  thread waiting on something before its stack is released) or is the operating system releasing thread
  stacks late under load.
- Why the Linux hosts do not show it.
- Whether a long-running program on a busy Mac can reach the thread cap this way. If it can, the effect is a
  refused `spawn_dangerous`, not only a larger resident set.

## Next steps

1. Reproduce outside the full run: run the binary while the `transport_addition` and `ffi_addition` suites run
   in parallel, and sample the thread count (`ps -M` or `proc_pidinfo`) once a second.
2. If the thread count climbs, find what an ending carrier thread waits on in `actor_thread_main`'s exit path
   (`compiler/src/emitter/apple_silicon_mac/terms/prims/prims_actors_runtime_asm.silica`).
3. If the thread count stays near 64, the memory is held elsewhere; compare `vmmap` summaries of a passing and
   a failing run.
4. When fixed, remove the Mac filter on `APP_EXECUTABLES` in
   `trials/transport_addition/app_transport_tcp_close_after_end/Makefile` and refresh the trial's `.ascomp`.

## Where the skip is

`trials/transport_addition/app_transport_tcp_close_after_end/Makefile`: `APP_EXECUTABLES` leaves
`dangerous_tcp_carrier_end_memory` out when `SILICA_EMIT_TARGET` is `apple_silicon_mac`. The Linux hosts still
run it.

## Follow-up defects fixed (2026-11-29)

Looking for more places where an ending actor waits or keeps memory found the defects below. Each is fixed in the
compiler sources; the numbers are peak resident set sizes measured on the Mac with the trial's ceiling in force.

### 1. Hosts: failure report text written inside the exit path

An ending actor with no reporter (or a reporter that had ended) wrote its failure report with a blocking write to
standard error inside its exit path, before it gave back its stack, arena and thread. With a slow standard error
every failing actor therefore waited in the kernel while holding all three. With a registered reporter the list of
pending reports was walked from the start under one lock, so adding a report cost O(n). Now the text is written
outside the exit path: an actor that finds the note lock held leaves its text on an owed-text list, and whoever
holds the lock flushes it. Adding to the pending-report list is O(1). The same change is in the linux_aarch64 and
linux_x86_64 runtimes.

Proof on the Mac, 20,000 dangerous actors and a slow standard error (suite `actor_end_slow_stderr_addition`):

| Trial | New compiler | Older compilers |
| --- | --- | --- |
| reports to standard error | 8.4 MB | hard timeout at 600 s; 154.0 MB (both older compilers) |
| root notes | 3.0 MB | timeout; 205.5 MB before commit 994e4b97d4 |

The root-notes trial is the proof for commit 994e4b97d4. The with-reporter trial shows nothing about standard error
(it writes no text there); the peak it measures is the stack-release fix in section 2 (314.6 MB on HEAD, 2.6 MB new).
The O(1) list has no trial that shows in memory.

### 2. Mac: dangerous actors that ended by failure kept their stack

A dangerous (thread) actor on the Mac that ended by division by zero, by no matching case arm, by a language error
(name taken, actor not found), by `fail_self` or by a guarded foreign fault kept its stack reservation and/or its
alternate signal stack. On all three hosts, `fail_self` of a thread actor that had no alternate stack freed the
reservation it was standing on. All of these now end through the one thread-actor end path that the linux hosts
already used for most of them.

Proof, suite `dangerous_actor_end_memory_addition` (5 trials, 20,000 actors each): HEAD 533.3 MB (division by zero,
no matching case, language error) and 314.6 MB (`fail_self`, guarded fault); new compiler 2.1 to 2.6 MB.

### 3. Boards: allocation failures aborted the program

On the ESP32-S3 and the Nucleo a spawner that ran out of memory while installing a child's state left the half-built
child allocated, and several runtime allocation sites aborted the program (status 71) instead of ending the actor
that asked. The running actor now ends with `(:explicit, :out_of_memory)` at: child control block, supervision
block, spawn usage ring, first state chunk, cast or call node, timer record, release log, child-table row, and
(ESP32-S3) identity-table growth. A failure to allocate the first stack chunks ends the actor that was about to run.

Still a program abort (no actor can be ended safely there): allocations inside an exit path (the exit notice, a
failure report to a reporter, a supervisor exit report), a timer that fires, and the registry tables at start.

### 4. Boards: an ending actor gives memory back before it allocates

The ending actor now gives back its queued plain casts, and its stack chunks where the exit path does not stand on
them, before its `:down`, notice and report are allocated. The root cause was found with trial
`cast_out_of_memory_ends_sender`: freed message nodes went to the runtime's node free list, which never returned
memory to the heap. Before this fix (same day's intermediate runtime) that trial hung on the Nucleo and aborted with
status 71 on the ESP32-S3. When the heap has no block, the message-node free list is now emptied into the heap and
the search repeats. The stack-chunk free list is not emptied into the heap on the ESP32-S3 (only the message-node
list is), and the control-block free list is left as it is.

Old-runtime proof on the ESP32-S3 (runtime of HEAD 419c133e2f, current trial sources and board compiler):
`cast_out_of_memory_ends_sender` and `spawn_out_of_memory_returns_memory` end with "[silica] abort: heap exhausted",
status 71. `send_after_out_of_memory_ends_caller` and `spawn_out_of_memory_ends_spawner` PASS on the HEAD runtime on
the ESP32-S3, so on that board they are not proven by an old-runtime failure (the identity-table abort that
`spawn_out_of_memory_ends_spawner` met was in an intermediate runtime of this work). The Nucleo old-runtime run is
outstanding (board silent, see Results).

The spawn trial needed three things to be deterministic on the ESP32-S3, all trial-side and all explained in its
header: every actor on core 0; the driver keeps its high-water stack and warms up its printing path (an actor that
needs a new stack chunk while the heap is full ends with out_of_memory, by rule); and the spawner holds memory (its
state and 24 queued self-casts) that its end gives back.

Nucleo image cost of the board changes, for a program that triggers none of them
(actors_addition/behaviour_reply_frame_built_string): .text 35,424 to 35,872 bytes, heap 53,440 to 52,992 bytes:
448 bytes, of which 432 in the runtime and 16 in emitted code; .data and .bss unchanged.

### Results

Regression suites run after these changes (passed/failed):

| Suite | Mac | pix | nix | ESP32-S3 | Nucleo |
| --- | --- | --- | --- | --- | --- |
| actors | 785/0 | 785/0 | 785/0 | 781/0 | 785/0 |
| supervisors | 312/0 | 312/0 | 312/0 | 296/0 | 290/0 |
| exit reports | 25/0 | 24/1 (item e below) | 25/0 | 25/0 | 25/0 |
| links | 40/0 | 40/0 | 40/0 | 38/0 | 36/0 |
| monitors | 38/0 | 38/0 | 38/0 | 36/0 | 36/0 |
| monitor_values | 14/0 | 14/0 | 14/0 | 14/0 | 14/0 |
| failure_reason_values | 8/0 | 8/0 | 8/0 | 8/0 | 8/0 |
| state_copy_exhaustion | - | - | - | 2/0 | 2/0 |
| actor_end_memory | 4/0 | 4/0 | 4/0 | - | - |

All the Nucleo regression results above completed before about 19:15 on 2026-11-29.

New suites, final state (counts include the assembly-golden comparison, now recorded for these targets):

| Suite | Mac | pix | nix | ESP32-S3 |
| --- | --- | --- | --- | --- |
| watch_limit_addition | 22/0 | 22/0 | 22/0 | 22/0 |
| dangerous_actor_end_memory_addition | 10/0 | 10/0 | 10/0 | - |
| actor_end_slow_stderr_addition | 6/0 | 6/0 | 6/0 | - |
| allocation_failure_ends_actor_addition | - | - | - | 6/0 |
| spawn_exhaustion_addition | - | - | - | 2/0 |

The four `watch_limit_error_*` suites are 1/0 each on the Mac. The effect one was also re-run 1/0 on pix and nix;
the other three passed there earlier.

Nucleo, outstanding: `allocation_failure_ends_actor_addition` (3 trials) and `watch_limit_addition` (11 trials)
outputs matched on the Nucleo and their assembly goldens were recorded, but the confirming rerun is outstanding. The
final version of `spawn_out_of_memory_returns_memory` has not run on the Nucleo (an earlier version passed there; the
next one was too large to link, because the Nucleo needs 16 KiB left for the heap, so the trial's diagnostic
watchdogs were removed) and it has no Nucleo assembly golden. Reason: from about 19:15 on 2026-11-29 the Nucleo gave
no serial output at all, even for a known-good suite, after an evening of USB dropouts ("board became
unavailable"). It needs to be re-plugged or reset by hand.

### Open, for the owner

a. A `:down` can still be lost on the boards when the ending actor has nothing to give back and the heap is full of
   other actors' memory. A reserved `:down`, paid for when the monitor is placed, would close it; the design is pending.
b. On the two-core ESP32-S3, by code reading, a watcher on the other core can act on a `:down` before the ended
   actor's memory is back; not demonstrated.
c. The control-block free list and (ESP32-S3) the stack-chunk free list never return memory to the heap.
d. `core_id(n)` as spawn's core argument does not parse (E1069), although the specification accepts it. Trial
   `trials/spawn_core_id_form_addition` covers it and fails until the parser is fixed.
e. On pix (linux_aarch64) `supervisor_exit_reports_addition/report_hundred_thousand_reports_rss` peaks at 8.2 MB,
   over its 5 MB ceiling, with the previously published compiler too: not from this work.
