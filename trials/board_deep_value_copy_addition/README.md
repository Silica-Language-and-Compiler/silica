# board_deep_value_copy_addition

Board trials for the message/state copier on a deep `rec`-linked value (the recursive tuple form
`(int64, ref?(L, normal, rec))`, built with `alloc_rec`). On both boards the copier recurses once per cell on the
running context's stack and is bounded for a value of any depth: an actor copying one grows through its own stack
chunks, or ends with `(:explicit, :out_of_memory)` when none can be had (`:reservation_exceeded` on the ESP32-S3 under a
lowered reservation); a copy made from `main` runs in place on main's fixed stack and, when the value is too deep for the
room, ends with the board's fatal stack-overflow report (status 70, cause 1006) instead of writing below the stack
(reachable on the ESP32-S3 only: on the Nucleo main's 2,048-byte auxiliary stack, where every value main holds lives,
fills first and the program ends with the out-of-memory abort, status 71).
Console output only (sums, counts, booleans); nothing to watch or press.

The suite is board-only (`INTEGRATE_PENDING`; the exhaustion and main-overflow trials depend on a board's heap and stack
sizes, and the hosts' stacks are chunked or OS-sized). On a host the same sources compile and run to the end (the
exhaustion trials stop at their 100,000-cell CAP and print `false`; the main-overflow trials print their sums).
Every `main` returns the value of `wait_for_exit`, so a reporter's `cast_exit(1)` shows as status 1. Every trial except the two exhaustion trials registers a FailureReporter that prints the report and ends the program
with status 1, so an actor that ends abnormally (for example `:out_of_memory`) shows as output and an exit and never
as a wait for ever.

| Trial | Runs on | Shows |
| --- | --- | --- |
| `copy_chain_actor_8` | both | an 8-cell chain built in an actor, kept as state, read back and sent as a message: the copies fit the first chunk (in place) |
| `copy_chain_actor_200` | both | the same with 200 cells: the copies grow through the actor's chunks and the received chain sums correctly (20100, 200) |
| `copy_chain_actor_500` | ESP32-S3 | 500 cells (125250, 500); peak about 186 KB of the 345,024-byte heap, a wide margin; skipped on the Nucleo (about 186 KB against its ~88 KB) |
| `copy_chain_actor_1000` | ESP32-S3 | 1,000 cells (500500, 1000); peak live about 260 KB of the 345,024-byte heap (source chain about 77 KB, copier frames 112 bytes a level in 129,024 bytes of machine chunks, three whole-state copies); about 209 KB of released growth chunks sit on the stack free list after `:build`, so it passes only because released growth chunks go back to the heap when the heap cannot serve a request (2,000 cells need about twice as much and end the holder with `:out_of_memory`); skipped on the Nucleo |
| `copy_chain_actor_exhausts_message` | both | an actor casts itself a chain one cell longer each turn until the message copy runs out of memory; the DOWN reason is `:out_of_memory` (`true`), the program continues (a fresh 8-cell chain is summed: 36, 8) and ends 0. No per-board N: the chain grows until the board runs out (CAP 100,000 only stops a target that never does) |
| `copy_chain_actor_exhausts_state` | both | the same for the state copy at dispatch end |
| `copy_chain_main_8` | both | `main` casts an 8-cell chain: the copy runs in place on main's fixed stack (36, 8) |
| `copy_chain_main_build_exhausts_aux_nucleo` | Nucleo | `main` builds 500 cells; its fixed 2,048-byte auxiliary stack (about 40 cells of 48 bytes) fills before any copy, so the program ends with `[silica] abort: out of memory at <PTR>`, status 71. The copier cannot reach main's 6,144-byte machine stack from a value main holds (it needs about 64 levels), and that stack is not enlarged |
| `copy_chain_main_overflow_esp32s3` | ESP32-S3 | `main` calls a function that binds 64 cells with straight-line `alloc_rec` and casts the last one; main stays bounded (machine 7,488 bytes), the copier overruns it: the fatal stack-overflow report, status 70, cause 1006 |

Goldens: the six runnable trials have a shared `<stem>.scout` (derived on the Mac host and by hand for the exhaustion
trials; no board run yet, except the overflow trial below). `copy_chain_main_build_exhausts_aux_nucleo` has the Nucleo golden
`<stem>.STM32-L476RG_raw.scout` (the abort line and 71, the address folded to `<PTR>` by the suite's
`compare_scout_normalized.sh`). `copy_chain_main_overflow_esp32s3` ends in the fatal stack-overflow report: measured 2026-12-04 on the real ESP32-S3
(`[silica] fault at 0x4037c9ce`, then `70`; stderr `fault: exccause=1006`), golden `<stem>.ESP32-S3_raw.scout` with the
address folded to `<PTR>`. The assembly goldens (`<stem>.esp32_s3.ascomp`, `<stem>.st_nucleo.ascomp`;
`trials/targets/gen_board_ascomp.sh`) are also still to be generated.

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=board_deep_value_copy_addition` (or `STM32-L476RG_raw`) from `trials/`.
