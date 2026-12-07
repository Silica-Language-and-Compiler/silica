# actor_end_slow_stderr_addition

Host trials that an ending actor never waits on standard error before it gives back its stack, arena and
thread. Each runs under a deliberately slow standard-error reader (`<trial>.slow_stderr`, `4096 0.2 5`: at
most 4096 bytes every 0.2 s for the first 5 s, then at full speed) and under a peak resident set size
ceiling (`<trial>.max_rss_mb`); see `trials/README.md`, "Slow standard-error reader" and "Peak
memory ceiling". The defect (`compiler/design_documents/defect_tcp_carrier_end_memory_mac_2026-11-20.md`):
an ending actor wrote its standard-error text, blocking and under one process-wide lock, before it released
its memory. With a slow reader the ended threads piled up (measured on the Mac with this reader: 2,191
threads and 412 MB; with the fix 71 threads and 10.5 MB).

| trial | what ends | standard error receives (per actor) | runtime path covered |
| --- | --- | --- | --- |
| `dangerous_root_actors_end_normally_slow_stderr` | 20,000 root actors, `stop_self(:normal)`, FailureReporter registered | the root-exit note | the note (fix of commit 994e4b97d4) |
| `dangerous_actors_fail_reports_to_stderr_slow_stderr` | 20,000 root actors, `fail_self(:badarg)`; the registered reporter has ended itself, so no live reporter | the failure report (about 320 bytes; 20,001 with the reporter's own end), and one note (the reporter's normal end; failures write no note) | reports written outside the exit path (this session's fix) |
| `dangerous_actors_fail_with_reporter_slow_stderr` | the same, FailureReporter registered | nothing (failures write no note; the reports go to the reporter) | the dangerous actor's alternate signal stack returned on a `fail_self` exit (stack-release fix); not slow stderr, and not the O(1) pending-report list change (no memory signature) |

Every trial keeps at most about 64 actors alive from the program's point of view: the owner starts 64,
starts one replacement per "I am ending" message (each ender casts it to the owner just before it ends) until 20,000 have been started. A correct runtime
therefore holds few threads; a defective one reaches the hosted thread cap (4,096) within the first second,
once the pipe (64 KB) is full: after about 1,500 notes, or about 200 reports.

## Dangerous actors

The ending actors are dangerous actors (`spawn_dangerous`; each runs an `external_danger` block that calls the
wrapped `add_raw(2, 3)`, then ends). Plain actors run on a small pool of carrier threads, where a writer blocked
on standard error only stalls the pool and nothing piles up: on the compiler before 994e4b97d4 the plain-actor
version of these trials measured 2.5-3.6 MB, the same as a fixed runtime. A dangerous actor has a thread of its
own, so ended-but-blocked ones accumulate, up to the hosted thread cap (4,096); a refused `spawn_dangerous`
leaves the owner short of 20,000 messages, so the output changes as well. The suite therefore follows
`dangerous_actor_end_memory_addition` (FFI app Makefile, `ffi_addition/common_app.mk`, `TRIAL_TARGETS` host).
Measured peaks on the Mac (old compiler / new): trial 1 205.5 MB (hard timeout at 600 s before 994e4b97d4;
HEAD 419c133e2f 2.9 MB passes) / 3.0 MB; trial 2 154.0 MB (hard timeout at 600 s, both old compilers) / 8.4 MB;
trial 3 314.6 MB (over the ceiling, no timeout, both old compilers; the figure the
`dangerous_actor_end_memory_addition` stack trials show on HEAD) / 2.6 MB.

## Numbers

- Measured (Mac): new peaks 3.0 / 8.4 / 2.6 MB (trials 1 / 2 / 3); old compilers 205.5 / 154.0 / 314.6 MB (see
  above for timeouts). The second trial's 8.4 MB is the report text owed to the slow reader.
- Measured (linux_x86_64, six runs each on an idle host): 25.3-31.8 / 26.8-28.9 / 24.4-27.7 MB (trials 1 / 2 / 3).
  The peak is a short burst while the slow reader drains (threads stay at 23-68, steady RSS about 4.5 MB); 4 KiB
  pages and glibc's per-thread arenas put it higher than on the Mac.
- Ceilings are 48 / 48 / 48 MB: about 50% above the highest x86-64 peak, and still far below the 150-315 MB the
  old compilers reach. Under heavy load of a full parallel run a correct runtime may hold a few hundred threads
  (about 100 KB each) beyond the baseline.
- A refused spawn or an early end changes the program's output (the `.scout` line is not printed, the
  count differs), so it fails the output comparison as well.
- A correct run takes about 5 s: the exit drain waits for the throttled reader until the window ends.

## What the `.sout` holds

The program's standard output, then the harness's counts of exact standard-error lines
(`stderr root actor exit notes`, `stderr failure report begin lines`, `stderr failure report end lines`), then
the exit status. The `.scout` carries the exact counts: 20,000 notes in the first trial; in the second 1 note (an actor ended by `fail_self`
writes no note, only the reporter's normal end does) and 20,001 reports (begin and end lines); in the third
no note and no report. The text of the reports is not compared
(its pointer fields vary); that no report or note is lost, duplicated or torn is.

## Run

`make -C actor_end_slow_stderr_addition integrate` (host), or
`make integrate TRIAL_SUITES=actor_end_slow_stderr_addition` from `trials/`. Skipped on the boards
(`targets/*.skip`): the boards have no threads and a polled console.
