# Roadmap history

This file is the dated record that [ROADMAP.md](../../ROADMAP.md) used to carry inside its table cells: decisions
(Q1 to Q18, decisions 15 to 40), supersessions, per-date status notes, commit hashes and compiler numbers. It was moved
here on 2026-12-25, when the roadmap was restructured to show current state only.

The text is the roadmap's own wording, moved verbatim from the version of 2026-12-25 (including that day's write log
edits). Long table cells are split into paragraphs at their dated notes; within each section the paragraphs keep their
original order, which is mostly date order. Phrases such as "above", "below", "this row" and "row 15" refer to the old
layout: "row *n*" is chunk *n*, and "the stage status above" is the paragraph of that name earlier in the same
section. Links have been adjusted to this file's directory; nothing else was corrected. Where this file and
ROADMAP.md differ, ROADMAP.md states the current position.

## Contents

- [Paths, milestones and process](#general)
- [Peek and poke](#peek-and-poke)
- [Chunk 1: Actor stacks and data structures](#chunk-1)
- [Chunk 2: Actor placement, pinning and cooperative multitasking](#chunk-2)
- [Chunk 3: Immutable lists: map, filter, reduce](#chunk-3)
- [Chunk 4: Region memory safety](#chunk-4)
- [Chunk 5: Variants and advanced control](#chunk-5)
- [Chunk 6: Atomic operations](#chunk-6)
- [Chunk 7: Extended numerics](#chunk-7)
- [Chunk 8: Tooling and proof](#chunk-8)
- [Chunk 9: Networking through Fifi](#chunk-9)
- [Chunk 10: Actor identity and lifecycle](#chunk-10)
- [Chunk 11: Time and scheduling](#chunk-11)
- [Chunk 13: Foreign data: byte buffers and re-creation](#chunk-13)
- [Chunk 14: Raw paths: chip features](#chunk-14)
- [Chunk 15: Data structure redesign (stack memory model)](#chunk-15)
- [Transport and storage carriers](#transport-and-storage-carriers)
- [Later paths](#later-paths)
- [Runtime (Track 2)](#runtime-track-2)

<a id="general"></a>

## Paths, milestones and process

### Original introduction

Development is organised by **emitter path**. Each path is a backend under
[compiler/src/emitter/](../../compiler/src/emitter/), and each path advances through numbered **milestones**. What a
milestone is depends on whether the path's machine can run a compiler at all.

- **Hosted paths reach fixed points.** A fixed point is a build of the self-hosted compiler that passes the whole
  [trial tree](../../trials/) when built by itself (gen2) and reproduces itself byte for byte (gen3 = gen2; see
  [Build and test](../../README.md#building-the-compiler)).
- **Raw paths reach board releases.** A raw target has no operating system and cannot host a compiler, so it can never
  build itself and has no fixed point. Its compiler is a cross compiler built on a hosted machine, and its milestone is
  a **board release**: every trial suite green on the board, run from that cross compiler's output.

Between milestones the not-yet-implemented parts of the
[specification](silica-specification.md) are delivered in **chunks**;
a chunk is closed by a new milestone, never by a build that merely compiles. Dates are deliberately absent.

### The four paths (original table)

| Path | Emitter | Rule |
| --- | --- | --- |
| Apple Silicon (macOS, AArch64) | `emitter/apple_silicon_mac/` | Leads. The code as it is today is the content of its first fixed point (FP1). |
| Linux AArch64 | `emitter/linux_aarch64/` | **Lock-step** with Apple Silicon: fixed point *n* on Linux contains exactly the Silica behaviours of fixed point *n* on Apple Silicon. Apple leads inside a chunk; the chunk is not closed until Linux has caught up and both fixed points are re-established. Port notes: [linux_aarch64_port_checklist.md](completed_plans/linux_aarch64_port_checklist.md). |
| Linux x86-64 (AMD64, hosted) | `emitter/linux_x86_64/` | **Lock-step** with Linux AArch64, which it was copied from: the same Silica behaviours at each fixed point. It builds natively on its own machine (Ubuntu on x86-64, `nix`), has its own `.linux_x86_64.ascomp` goldens, and keeps its own fixed point; its first was reached 2026-09-19 and the build of 2026-10-16 reproduced it (355 units, gen3 byte-identical to gen2). Plan and status: [porting_to_linux_x86_64_hosted.md](porting_to_linux_x86_64_hosted.md). |
| ESP32-S3 (Xtensa LX7, OS-free) | `emitter/ESP32-S3_raw/` | **Not** in lock-step, and it has no fixed point: the board cannot host a compiler, so its milestone is a board release (above). Its first board release has all the behaviours of Apple Silicon FP1 **plus peek and poke** (device memory access, below). It then works through the same chunks at its own pace, skipping hosted-only items. Port notes: [esp32s3_xtensa_port.md](ports/esp32s3_xtensa_port.md), [porting_for_os_free_targets.md](porting_for_os_free_targets.md). Peripheral drivers written in Silica are tracked in [esp32s3_board_peripherals_plan.md](esp32s3_board_peripherals_plan.md). **Status 2026-11-18:** item G is done on the board except two outcomes: an I2C0 master controller driver and an MMA8452Q accelerometer driver (`device_lib/device_esp32s3_i2c0.silica`, `device_mma8452q.silica`, apps `silica_34` to `silica_37`, board-pack window 13, `de4a10e6c2`) ran on the board on 2026-11-16 (readings, `:nack` and `:stuck` outcomes), while `:timeout` and `:arbitration_lost` were not provoked and are logged there as not completed, as are the minibadge I2C and its GPIO lines. |

### First milestone (each path)

- **Apple Silicon FP1** — the current behaviour set: every trial suite green under the selfhost built by the selfhost, and `make fixpoint` passing. Progress and open items: [self-host plan](Phase1_TODOs/bootstrap_retirement_and_self_host_plan.md) (its opening status section records that self-hosting is reached and the bootstrap retired; the body below it is the 2026-09-08 plan, kept as history), [open defects](HIGH_PRIORITY_compiler_defects_and_diagnostic_gaps_2026-09-08.md). Reaching it retired the Rust bootstrap for this path: nothing in the build path is Rust any more.
- **Linux AArch64 FP1** — the same behaviours, same trials, on Linux.
- **Linux x86-64 FP1** — the Linux AArch64 behaviours, same trials, on x86-64. Reached 2026-09-19 (`nix`); fixed points on this path were re-established on 2026-10-07 and again on 2026-10-16 (build log `remote-linux_x86_64.log` of the 2026-10-16 build; fixed-point compilers were committed on 2026-10-21 and were removed from `binaries/` by #133 on 2026-12-18; they stay in git history; status 2026-11-18: fixed points were reached again on all three hosted paths on 2026-11-15 on the post-chunk-15 sources, 999910 on the Mac, 999937 on aarch64 and 999945 on x86-64, `bddbec327c` and `63645829fa`).
- **ESP32-S3 board release 1** — the same behaviours plus peek and poke (the hosted paths reject them with E2220; see above), with the hosted-only pieces (console and file `device_io` syscalls, sysctl CPU topology, Fifi against OS libraries) replaced by their board-pack equivalents. It is a board release, not a fixed point: the cross compiler is built on a hosted machine and the board runs its output.

### Release status, 2026-12-20

**Status 2026-12-20 (main at v0.1.7, `7bb3ad1220`).** Releases are now made automatically: the Compiler workflow builds all five targets on every push to main that touches `compiler/`, `trials/` or `binaries/`, and publishes a semantic-version release with its own compilers, bill of materials and CBOM (#120; v0.1.0 on 2026-12-14 to v0.1.7 on 2026-12-20). `binaries/` holds only the compilers in use (the link targets, the seeds, `silica-gen1` and `silica-gen2`) and `binaries/prune_compilers.bash` prunes on every publish (#133); on macOS and on both Linux paths the build compiler defaults to the latest built compiler, not the fixed-point seed (#130, #134). The last fixed points were reached on 2026-11-15; every compiler published since is a normal build with no fixed point, on request only. CI runs the trials on the three hosted targets and the Nucleo (in QEMU), builds the ESP32-S3 cross compiler but runs no ESP32-S3 trials (#131), and does not compare `.ascomp` goldens. The Linux `.ascomp` goldens of most suites are stale after #130 and #138 (#136 refreshed eight suites). Language and runtime additions since 2026-12-05: `program_args()` (§5.4.1, E2244, #114), a buffer parameter with a named length that takes a buffer of any length and `alloc_buf_checked` (E2327, E2328, #121, #122), the bitwise, constant-time, byte-order, bulk-buffer and buffer-view additions (#107 to #118, #120), E2021 for ambiguous float widths (#127), rejection of `start:` child specs (E2092, #129), a hosted list prepend across stack chunks (#138), and Linux dangerous-actor threads sized for static TLS (#136). Open from #136: the 64 KB `__thread` buffers of `silica_console.c` and `silica_sockets.c` are to become lazy heap buffers, and the specification (§15.4.13.5), [actor_memory_budget_plan.md](actor_memory_budget_plan.md) and [porting_to_linux_x86_64_hosted.md](porting_to_linux_x86_64_hosted.md) do not yet describe the sizing.

### The chunks after the first milestone: enhancement requests (original introduction)

The chunks are **enhancement requests, not an ordered list**. Their numbers are identifiers, not a sequence or a
priority: any of them can be taken up when a contributor, a dependency, or demand calls for it, and several can be in
progress at once. Two placements were decided explicitly and still hold: chunk 1 comes immediately after the first
milestone on every path, and chunk 2 (actor placement and pinning) follows it on every path.

However a chunk is picked up, it is done on Apple Silicon first, then Linux (lock-step), and picked up by ESP32-S3
when that path gets to it; each ends in a new milestone for the path, a fixed point on a hosted path and a board
release on a raw one. Milestones are numbered in the order they are actually reached, so a chunk has no number until
it lands.

<a id="peek-and-poke"></a>

## Peek and poke

**Peek and poke (first delivered in the ESP32-S3's first board release).** Every device has a programmer-supplied **device description**, an
implementation of the built-in `DeviceDescription` trait that lists its registers with offsets, widths, and access modes.
`map_device(device, base) -> device_window(R, D)` binds that device's registers at a board-legal address (a bind, not an
allocation); `peek(window, :register)` and `poke(window, :register, value)` are the volatile device load and store, dedicated
prims that name registers rather than offsets, with the width stated at every access by a required `Register8`…`Register64`
marker and checked against the description. Only a `spawn_device` worker in a `device_*` module may call them, and
`register_rwr` ordering follows the port table. The lexer through the SIR generator are the same on every path, so
the prims are part of every path's compiler: ESP32-S3 implements them in its emitter, and each hosted emitter rejects them with
a compile error naming the module, function, and prim. That rejection needs a diagnostic channel from the emitter, which it
did not have when this was written. **Status 2026-11-18: done.** Each emitter answers `unsupported_prim_reason` to the shared pre-emit pass, which reports E2220 naming the prim (`sir_target_verify.silica`; trial `error_enforcement_addition/device_hosted_rejection_trial`, with Apple Silicon, `linux_aarch64`, `linux_x86_64` and ESP32-S3 goldens, commit `146f34bf19`). **Status 2026-12-20: done.** The shared pre-emit pass has been in every compiler since `146f34bf19`, and the three hosted paths re-established their fixed points on it on 2026-11-15 (`bddbec327c`, `63645829fa`); nothing they already ran changed.
Details: [silica_device_actor_specification.md §4.7–§4.9, §10](silica_device_actor_specification.md) and
[porting_for_os_free_targets.md §5](porting_for_os_free_targets.md).

<a id="chunk-1"></a>

## Chunk 1: Actor stacks and data structures

### Chunk (description column)

**Growable and shrinkable actor stacks, and the remaining standard data structures.** Runtime-managed stacks as the specification now defines them (§15.1.2.2, revised 2026-12-04): each actor's stack is a chain of chunks the actor maps for itself, nothing is taken at spawn, the first dispatch maps a small first chunk, and growth chains a further chunk when a function's frame does not fit, with an optional cap (`0` means none) set in `stack_policy`; release at the message boundary is under one of five named algorithms (`:release_on_return`, `:keep_last_message`, `:track_recent_peak`, `:release_when_idle`, `:keep_high_water`) chosen by the `stack_policy` argument every spawn requires; `main` is not an actor. The whole-machine reservation of the 2026-09-17 text and the segmented design before it are withdrawn ([hosted_chained_stack_chunks.md](hosted_chained_stack_chunks.md), working on all three hosted paths since 2026-12-04; the boards already chained chunks). Alongside them, the remaining public data-structure traits and query backends (CSR and dense graph indexes, `BinaryTree`).

### Spec / design

spec §15.1.2.2, §15.4.11.2, §22.4; [actor_growable_stack_design.md](actor_growable_stack_design.md) §2, §4, §7; [actor_stack_growth_plan.md](Phase1_TODOs/actor_stack_growth_plan.md); [data_structure_designs](Phase1_TODOs/data_structure_designs/README.md)

### What closes it (acceptance and status column)

Deep recursion inside actors bounded only by machine memory, stacks that shrink after each message, idle actors holding no stack memory, and the compiler running as an actor, with trials; all ten traits with goldens under `ordered_data_structures`.

**Status 2026-10-16: delivered on the hosted paths** (at the time a reservation with chunked commit; chained chunks since 2026-12-04; five release algorithms, `stack_policy` on every spawn, `main` not an actor; specification §15.1.2.2) and **on the ESP32-S3 in its own form** (heap-chunk chains with the same five algorithms, a 1,000-actor trial; [actor_memory_budget_plan.md](actor_memory_budget_plan.md) item F). The data-structure designs are implemented in `compiler/stdlib/data_structures/` and covered by `trials/ordered_data_structures/`, with the exceptions listed in [data_structure_designs/README.md](Phase1_TODOs/data_structure_designs/README.md). The compiler's own `main` is the small shape (start the supervisor, `wait_for_exit()` last; budget plan item L) and ends the program with `cast_exit`.

<a id="chunk-2"></a>

## Chunk 2: Actor placement, pinning and cooperative multitasking

### Chunk (description column)

**Actor placement, pinning, and cooperative multitasking.** The surface as built: `spawn(..., stack_policy(...), core)` with a `uint64` core id or `core_id(n)`; `migrate_actor(ref, core)`; the `pin_actor_to_core` / `_to_performance_core` / `_to_efficiency_core` / `_realtime` / `_to_numa_node` and `unpin_actor` family; `set_actor_priority` and `set_scheduler_policy` with its four policies; `get_cpu_topology()`, `get_core_capabilities(id)`, `get_performance_cores()`, `get_efficiency_cores()` — identical on every path, listed under "Actor placement in chunk 2" above.

**ESP32-S3: delivered** (per-core cooperative schedulers, exclusive pinning from `spawn`, migration at the dispatch boundary, the policies and priorities).

**Hosted paths: delivered (item N, see the status below)** — one carrier thread per logical core, many actors per carrier, placement, `migrate_actor` and the scheduler policies on carriers. The design was the **BEAM pattern**: one carrier thread per logical core, many actors per carrier, cooperative switching at yield points (a behaviour's return, or a wait such as a call awaiting its reply), an actor bound to its core's carrier and `migrate_actor` moving it between carriers; whatever of chunk 11's scheduler this needs is **moved forward into this chunk**.

### Spec / design

§4.5.2, §4.6, §15.1.2, §22.10, §23.1.1, §23.1.3

### What closes it (acceptance and status column)

An actor spawned for a core runs there and stays there for its life unless the program moves it, as far as the target can guarantee it; `get_cpu_topology()` reports the real machine; `migrate_actor` moves a running actor; a hosted machine holds millions of actors, with no thread per actor and no starvation under load, which is the claim chunk 1 deliberately does not make; all with trials on every path. The ESP32-S3 meets its part of this gate today; the hosted gate is met by the carriers.

**Status 2026-10-20:** the hosted half (item N of [actor_memory_budget_plan.md](actor_memory_budget_plan.md)) is done on Apple Silicon, Linux AArch64 and Linux x86-64: hosted carriers are the only execution model, a dangerous actor is its own thread; the ESP32-S3 mirror of the last supervisor fixes is only partly written and was never built or run (see "Open item: the ESP32-S3 board gap" above). Follow-ups are listed in item N (compiler-on-carriers verification, the dangerous-actor thread cap, idle-sweep cost; specification §15.1.2.2 implementation status); **done 2026-11-14 (verified): compiler-on-carriers fixed points (below, and Linux 2026-11-04, Mac 2026-11-06), the thread cap option C (`ffafc09791`), the idle sweep (Apple `53c8ce38d6`, Linux `7a3c57db2c`, `67ac65ad4c`, `82bdfc6208`); only option A (a pooled FFI worker) is deliberately deferred.**

**Status 2026-10-21:** the core-id list builtins and `get_cpu_topology` now return real lists (`7b8260a0fe`, `42ec5a7c76`); the full gate ran on pix and nix, `cpu_discovery_and_spawn_pinning` is 14/14 on the Mac, pix and nix, and `carriers_addition` is 124/124 at 1, 2 and 4 carriers on pix and nix. The fixed points with the carrier runtime were reached and verified on 2026-10-21 (gen3 = gen2, 20 carrier symbols, 36 clean `make assembly` runs in `trials/actors_addition`). Still open: the **ESP32-S3 board gap** (see "Open item: the ESP32-S3 board gap" above; separate branch), and the held Linux `get_actor_memory_usage` and x86-64 timing measurements.

**Status 2026-11-18 (against actor_memory_budget_plan.md):** the board gap is partly done: the ESP32-S3 supervisor code of `1fb0357e30` is built and linked into the board compiler, and the board suites ran green on 2026-11-07 (`029447ad31`) and 2026-11-12 (`978f663e08`), so the 2026-10-20 sentence that the mirror was never built or run is superseded; still open are acquire mode 2 on the board (a design question), a dedicated ESP32-S3 board trial for the gap 3 self check, the Linux measurements above, and the pooled FFI worker (option A, deferred).

**Status 2026-12-20:** the 2026-11-18 ruling that ending an actor on the other core waits for its next dispatch boundary is the design, not an open item; the board gap items and the held Linux measurements are as listed above and in actor_memory_budget_plan.md item N.

### Actor placement in chunk 2 (original section)

**Chunk 2 is actor placement, pinning and cooperative multitasking, and it is on every path**, right after the actor
stacks and data structures. On hosted paths it follows the BEAM pattern, and it may pull forward whatever part of
chunk 11's scheduler it needs.
The program surface is the same everywhere, and it is the one the compiler implements today (type checker, SIR and
all four emitters):

- `spawn(initial_state, behaviour, stack_policy(...))` takes an optional last argument naming the core: a `uint64`
  logical core id or `core_id(n)` (§4.6, §15.1.1); `spawn_registered` and the supervisor spawns take it in the same
  position. A list of cores (a set of cores is a `List[uint64, mem(normal)]`) is not accepted as the core.
- `migrate_actor(ref, core) -> :ok | :invalid_target | :actor_not_found | :migration_blocked` (§15.1.2, §22.10); the
  older `move(ref, from, to)` builtin was removed on 2026-10-16 (an unknown function, E2007).
- `pin_actor_to_core(ref, core)`, `pin_actor_to_performance_core(ref)`, `pin_actor_to_efficiency_core(ref)`,
  `pin_actor_realtime(ref)`, `pin_actor_to_numa_node(ref, node)`, `unpin_actor(ref)` (§22.10).
- `set_actor_priority(ref, :high | :normal | :low)` and
  `set_scheduler_policy(:priority_fifo | :round_robin | :weighted_fair | :lottery) -> :ok | :invalid_policy`
  ([tutorial](../../compiler/tutorials_and_howtos/actor_scheduler_policy_tutorial.md)).
- `get_cpu_topology()` with the `cpu_topology` / `core_info` records, `get_core_capabilities(id)`,
  `get_performance_cores()`, `get_efficiency_cores()` (§22.10).

What "pinned" means differs by target, exactly as the specification already says (§15.1.2 Actor Pinning Policy,
§23.1.3):

| Path | What pinning means there |
| --- | --- |
| **OS-hosted** | The actor is bound to a **thread**: the runtime's carrier thread for that logical core, one carrier per core with many actors on it, switching cooperatively at yield points. The runtime never moves an actor to another carrier on its own. The runtime asks the OS for affinity for that thread where the OS allows it, but the OS still owns the cores, and Apple Silicon macOS offers no hard thread-to-core binding, so exclusive placement is **not** guaranteed. `migrate_actor` moves the actor between carrier threads, the way the BEAM moves processes between its scheduler threads. Hosted actors run on these carriers (delivered 2026-10-20, item N), which is what lets one machine hold millions of actors; only a `dangerous_` actor is its own operating-system thread. |
| **Raw (OS-free)** | The actor is bound to a **core**: the runtime pins it to the named core, exclusively and for its whole life, unless the program moves it or it terminates, and reports the real topology. **Delivered on the ESP32-S3 (2026-09-28/29, [esp32s3_xtensa_port.md](ports/esp32s3_xtensa_port.md) §8.5, §8.9, §8.10):** every actor is pinned from `spawn` (its core argument, else round robin over the running cores), one cooperative scheduler per core dispatches only that core's actors, nothing is preempted; `migrate_actor` moves the pin at the actor's next dispatch boundary (at once when it is parked) and its mailbox goes with it; `pin_actor_to_core` is a move, `pin_actor_to_performance_core` moves to core 0, the two LX7 cores are alike so `get_efficiency_cores()` is empty and `pin_actor_to_efficiency_core` is a no-op; `get_cpu_topology()` reports the two cores (capabilities empty, frequency 0, no NUMA or cache levels); the four dispatch-order policies and the three priority tiers are real. Trials: `actor_cross_core_call_reply`, `actor_cross_core_cast_stress`, `actor_migrate_and_move`, `migrate_actor_expression_core`, and the `scheduler_policy_addition` suite. Open: ending an actor that is running on the other core waits for its next dispatch boundary. **Status 2026-11-18: working as designed.** It was ruled that this wait is the intended design, not an open item. |

### Open item: the ESP32-S3 board gap (chunk 2, item N follow-up 3)

**Open, recorded 2026-10-21 so it is not lost.** The hosted carrier work of chunk 2 (item N of
[actor_memory_budget_plan.md](actor_memory_budget_plan.md)) was finished on Apple Silicon, Linux
AArch64 and Linux x86-64 and fixed points were re-established on them. The ESP32-S3 board has its own per-core schedulers
and was only partly brought along. What is missing, checked against the plan and the sources:

1. **Acquire mode 2 (row-child drain protection under a carrier-style supervisor) is not on the board.** On the hosted
   paths a row child that drains a sibling's exit notice waits for the restart token without draining. The board has no
   restart token and drains in the caller's context, so the protection does not exist there. This is the one
   behaviour-changing piece, and whether the board needs it, and in what form, is the open design question.
2. **Built, partly covered:** the gap 3 pieces of commit `1fb0357e30` (a row child asking its own supervisor to terminate or restart its own row, or a `:one_for_all` group containing it, now gets `:error` with `:language_error` instead of waiting for ever: the self check in `rt_supervisors.S`, the reply prims `silica_rt_sup_op_tag`, `silica_rt_sup_op_error`, `silica_rt_sup_op_child`, the two atom words in `rt_actors.S` and the registry words in `emitter_core.silica` and `prims_actors.silica`) are in every board compiler built since, and the ESP32-S3 board suites ran green (`029447ad31`, 2026-11-07; `978f663e08`, 2026-11-12). The gap trials (`carriers_addition/workers_zzzgap_row_asks_*`) have goldens on the Nucleo and hosted only; there is still no ESP32-S3 board trial for them (open).
3. **Does not apply to the board, so not listed as missing:** gap 7 (the hook node's restart token: the board has no restart
   token), gap 4 (drains installing the supervisor as the current actor, and `add_child` spinning at one carrier: the board
   has no thread-local current actor and no carriers), option C of the dangerous-actor thread cap (a refused
   `pthread_create` fails the spawner with `(:explicit, :thread_limit)`: the board has no OS threads and
   `spawn_dangerous_linked` is the same entry as `spawn_linked`), and the carrier thread-exit and carrier-adoption
   fixes.
4. **Board compilers (2026-12-20).** `binaries/silica-compiler-ESP32-S3_raw` links `silica-999921-ESP32_S3_raw-macos-applesilicon` and `binaries/silica-compiler-STM32-L476RG_raw` links `silica-999952-STM32_L476RG_raw-macos-applesilicon`; both postdate `1fb0357e30`, and earlier numbered board compilers were removed by #133. The full board runs of PR #93 (2026-12-02) and PR #111 (2026-12-09) had no failures. CI builds the ESP32-S3 cross compiler but runs no ESP32-S3 trials (#131; the Espressif QEMU does not support a CPU behaviour the runtime uses), so ESP32-S3 trials run locally on the boards. **Status 2026-12-25:** `binaries/silica-compiler-ESP32-S3_raw` now links `silica-999874-ESP32_S3_raw-macos-applesilicon` and `binaries/silica-compiler-STM32-L476RG_raw` links `silica-999874-STM32_L476RG_raw-macos-applesilicon` (branch `write-ref-young-escape`); `silica-999921-ESP32_S3_raw-macos-applesilicon` and `silica-999952-STM32_L476RG_raw-macos-applesilicon` were pruned. Full board runs of both board targets were started 2026-12-25; results to be recorded here. (The result is recorded in ROADMAP.md, not here.)

**How it will be done:** on a separate branch (modify, commit, push). Board runs are done by hand: nothing here is verified
on the board until the board compiler is built and the trials are run.

<a id="chunk-3"></a>

## Chunk 3: Immutable lists: map, filter, reduce

### Chunk (description column)

**Immutable lists: map, filter, reduce** with region-backed chunked storage and Collectable elements.

### Spec / design

[list_implementation_design.md](list_implementation_design.md), [TODO M1–M3](Phase1_TODOs/list_map_filter_reduce_and_hardening_todo.md)

### What closes it (acceptance and status column)

**Not delivered (corrected 2026-11-14; the earlier "M1–M3 delivered with trials" claim, from 2026-09-12, was wrong):** there are no `list_map`, `list_filter` or `list_reduce` builtins in the type checker and no such trial under `trials/list_addition`.

Element trials exist for records, sums and tuples (`list_of_record_sum_elements`, `list_of_tuple_literals`, `list_at_record_elem`; E3011 registered); negative trials for unsupported element shapes and the closing spec audit are still open.

<a id="chunk-4"></a>

## Chunk 4: Region memory safety

### Chunk (description column)

**Region memory safety.** Static region-lifetime analysis, buffer bounds checking, region isolation, an ownership-based release strategy that ends use-after-free, atomic references, lifetime polymorphism.

**Premise corrected (design §0, 2026-10-09).** The earlier plan made the 1,152 standard-library records with a region field linear under the aggregate move rule (§4.4.2). Measured, those records hold no owned regions: every standard structure takes its region from `canonical_arena_lookup`, one never-freed application-lifetime arena per family, which is the basis of persistence and constant-time meld. Linearity there would break that contract (149 trial updater calls reuse old versions) and buy no safety, since an arena that is never freed cannot dangle. That plan is withdrawn.

**Plan now:** (1) split the type into an **owned region** (`alloc_region`; linear, and so is every record or tuple embedding one) and a **structure-storage kind** (Q1 decided 2026-10-22: handle spelled `arena(L, S)`; Q2 decided 2026-10-22: the never-freed family arena, counted regions dropped; **both superseded 2026-10-24 by the chunk 15 direction: `arena(L, S)` is not introduced, `region(L, S)` is a lifetime-scoped stack area, standard structures carry no region field, and there is no family arena**); (2) a new **region checker** pass (lifetime polymorphism, isolation, linearity for owned regions, codes E2300 to E2318); (3) **drop-based ownership release**: the checker's ownership facts place `drop` nodes in SIR, with per-actor owner lists in the runtime (Q5, decided 2026-10-22; **since 2026-10-24 owner lists are dropped (decision 16: stack regions are not linear, an actor's end releases its stack; Q5 superseded; mailbox buffers pending at actor end are an open mechanism question; **Status 2026-11-18: resolved.** The question was ruled resolved: chunk 15 decisions 30 to 33 record the answer, one walk of the mailbox queue)**), replacing the emitters' heuristics; (4) **messages copy by default and move on request** (Q18, 2026-10-23, supersedes Q6's default; explicit move spelled `move`; §18, Q12 withdrawn as moot), with no counting (Q2 a, superseded 2026-10-24; the structure model is the standard of [data_structure_redesign_requirements.md](data_structure_redesign_requirements.md), chunk 15); (5) atomic references (Q7, Q8); (6) the bounds outcome (Q9). Messages that carry regions are copied into a fresh owned region that moves on send (an explicit `move` sends the original), dispatch-scoped in the receiver, and kept only by an explicit `copy_to` or by moving the whole region into the state (design §18.7, decided 2026-10-22).

**Amended 2026-10-24: the copy goes into a per-message mailbox buffer, an explicit `move` copies too, and a kept part is evacuated to the actor's stack base (design §18.7).** The hosted carriers of item N are now the execution model; owner lists belong to the actor, not the thread, so carriers do not change the design.

**Stages (design §13):** 0 silent hazards H1 to H10 (no decision needed); 1 lifetime polymorphism (Q10); 2 structure handle type `arena(L, S)` (Q1, Q2 decided 2026-10-22; **since 2026-10-24 stage 2 is the removal of the family-arena field from the stdlib records, no new type**); 3 report-only region checker; 4 drops and owner lists (Q5 decided) plus the Q18 language change (copy-on-send and the `move(x)` marker); 5 errors on (Q3, Q4, Q11; E2301 narrowed to explicit moves, Q18); there is no stage 6 (the counted-storage stage was removed, Q2 a, 2026-10-22); 7 atomics (Q7, Q8); 8 bounds outcome and static buffer checks (Q9). Stages 0, 1 and 8 need no open decision.

**Stage status 2026-11-14 (verified against code and trials):** stage 1 done (per-call lifetime substitution, E2311, trial `error_enforcement_addition/lifetime_conflict_at_call`); stage 2 done (chunk 15 phase 5, 2026-10-31: family-arena field removed); stage 3 done (`region_checker_core.silica`, phase 6, `bf2f8c4630`: report-only under `strict region_check;`, E2301, E2300 (a), E2302); stage 4 done as superseded (owner lists and `drop_owned` dropped by decisions 15 to 17; Q18 copy-on-send and the `move(x)` marker delivered in chunk 15 phase 4, 2026-10-31); stage 0 partly done (H1, H3, H4, H5 in `4d04565566`, H6 as E2311, H7 gone, H1/H2/H9 moot after chunk 15 phases 2 and 5; H10, atomics, remains open; the plan's 2026-11-18 audit states stage 0 as done except H8, which is not re-read, and H10, which is stage 7); stage 5 partly done (E2301, E2300 and E2302 are errors only when the unit declares `strict region_check;`, five trials; not on by default); stage 8 partly done (run-time bounds on four targets, E2313/E2314, Linux trials in phase 8 and the ESP32-S3 mirror in phase 9, 22,694 pass; static buffer checks E2315 to E2318 not emitted; **Status 2026-11-19:** E2318 is now emitted and registered, `b67521cd75` and `63dffc7fd2`, trials `compare_regions_e2318`, `compare_refs_e2318` and `compare_ref_opt_none_e2318`; E2315 to E2317 are still not).

**Status 2026-10-23:** buffer bounds checking is implemented at run time on all four targets (2026-09-19). Stage 0 (H1, H3, H4, H5) and stage 8 (the Q9 actor-failure outcome, the E2313/E2314 literal checks) are implemented and verified on the Mac and built on pix (linux_aarch64, compiler 999964) and nix (linux_x86_64) with no compile errors; the Linux trials and the ESP32-S3 mirror have since run (phases 8 and 9, see the stage status above).

The remainder of this paragraph is the 2026-10-23 record, **stale where the stage status above differs**: lifetime analysis was Phase A only, there were no `drop` nodes, no region checker and no E2300 to E2312 or E2315 to E2318 codes, and hazards H2 and H6 to H10 (design §1.3) were open. Decided 2026-10-22/23: every decision of design §15 (Q1 to Q11, Q13 to Q18; Q12 withdrawn).

**Stage 2 waited on chunk 15; done 2026-10-31 (see the stage status above)** (the data structure redesign, below; since 2026-10-24 `arena(L, S)` is not introduced (Q1 superseded): stage 2 is now the removal of the family-arena field from the stdlib records, allocating in the frame, with no new type and no rename script; it waits on the chunk 15 design, not on a new type): Q13 and Q14 are decided, but their open details (copy destination and spelling, type relation to `arena(L, S)` and Q16, who makes the copy, whether Q2 (a) gets an exception) are owned by chunk 15.

**[2026-10-24: closed by the direction: Q13 withdrawn, Q14 confirmed in stack form (a copy into the child's stack base), Q2 (a) superseded; the open matters are now requirements section 7.4.]**

**Decisions 15 to 17 (2026-10-24):** stack regions are not linear and safety is by lifetimes only, so the region checker enforces lifetimes and isolation (E2300, E2302, E2310, E2311 and the unchanged bounds and atomics codes; **Status 2026-11-18: isolation is not an outright rejection, a ref of one lifetime stored in a region of another is allowed as long as both regions move together when being passed or returned; this is believed to be current behavior, and the rule replaces the plan to reject such a store outright with E2310. Checked by reading 2026-11-18: the compiler checks this only in part (the Phase A return check E2100 requires region(L) in the return type for each ref(L) there, E2311 checks lifetime conflicts at a call, and E2301 and E2300 cover moves and foreign retention); nothing checks that the region holding a ref of another lifetime travels with it when the value is passed or sent.**); the linear-ownership checks (E2303 to E2307, and E2308 and E2309), `drop_owned` and owner lists are dropped; Q11 and E2307 are retired and Q3 and Q4 are superseded; E2301 stays as a lifetime error, E2308 and E2309 are retired, and `device_window` keeps one owner with a check that still needs its own code (decisions 22 to 24; design §10); a plain `spawn` state is copied into the new actor's stack base.

Later decisions 34 to 37 retire `copy_to`.

The linearity wording of this row (owned regions linear, stages 3 to 5, the gate) is the 2026-10-09/23 record.

**Aggregate move rule today:** the compiler checks only a parameter whose own declared type is a region, not returned and not passed on; a region carried in a record field moves nothing, which stays so for owned regions until stage 5.

Design: [region_memory_safety_design.md](region_memory_safety_design.md).

### Spec / design

[region_memory_safety_design.md](region_memory_safety_design.md); [region_memory_safety_todo.md](Phase1_TODOs/region_memory_safety_todo.md); spec §12, §30, §4.4.2, §7.4

### What closes it (acceptance and status column)

The §12 safety properties enforced at compile time or halted at run time, never silent, and the linearity rule holding for an owned region in a record or tuple as it does for a bare one, with trials for the misuse it is meant to catch; the standard library and the compiler build and reach their fixed points under it.

**Status 2026-12-20:** the run-time length checks grew: a buffer parameter with a named length takes a buffer of any length with a once-per-call check (`(:explicit, :buf_bounds)` in an actor, abort 71 in `main`; #121), a literal length in a buffer type is a guarantee (`alloc_buf` with a run-time count bound to it is E2327, `alloc_buf_checked` compares once, E2328 for a named-length type, a differing literal is E2313; #122). Stage 5 (errors on by default), stage 7 (atomics, H10, E2315 to E2317) and the rest of stage 8 are still open.

**Status 2026-12-25:** the `write_ref` hazard is closed at run time by the write log (row 15); stage 5 (errors on by default) is unchanged and still open.

<a id="chunk-5"></a>

## Chunk 5: Variants and advanced control

### Chunk (description column)

**Variants and advanced control.** Variant types and variant patterns (typed constructor variants are not planned), behaviour switching by returning a different behaviour, advanced effects.

### Spec / design

spec §4.2.5, §6.1.2, §6.3, §15

### What closes it (acceptance and status column)

Trials per construct.

**Partly delivered (2026-11-14):** sum record and atom variants (`:none | { ... }`, 2026-10-02; trials `sum_atom_arm_before_record_arm`, `compile_defects_sum_*`), effect declarations parse (`capability_effect_decl.silica`), and returning a different behaviour works in the seed.

**Not planned:** spec §4.2.5 constructor-with-type variants (no typed variant bindings was decided, 2026-10-02).

Open: spec §6.1.2 is not implemented, and no dedicated trial for effect composition exists.

<a id="chunk-6"></a>

## Chunk 6: Atomic operations

### Chunk (description column)

**Atomic operations and synchronization guarantees** audited against the spec and completed.

### Spec / design

spec §17, §18

### What closes it (acceptance and status column)

Every listed operation has a trial and a documented ordering.

<a id="chunk-7"></a>

## Chunk 7: Extended numerics

### Chunk (description column)

**Extended numerics.** Big integers, big floats, rationals, big rationals, and 128-bit integers, all as distinct explicit types with no implicit widening.

### Spec / design

spec §30; Phase 3 in the previous roadmap

### What closes it (acceptance and status column)

Each numeric type has literals, arithmetic, comparison, conversion rules, and printing, with trials; no implicit widening anywhere.

<a id="chunk-8"></a>

## Chunk 8: Tooling and proof

### Chunk (description column)

**Tooling and proof.** Formal-verification tooling, IDE and developer-experience surface, tighter emission. Cryptography is not part of the Silica language (2026-11-14): it is planned as part of Project BEES.

### Spec / design

spec §29; [formal verification](silica-formal-verification-specification.md)

### What closes it (acceptance and status column)

Each tool lands with its own trials or diagnostics.

**Status 2026-12-20:** the language items the BEES library asked for are delivered as ordinary language and compiler features, not as cryptography in the language: bitwise operators on narrow integers and `xor_buf`, `inline_fn`, `random_bytes`, `con_time_fn`, `con_time_eq`, `con_time_lt`, `con_time_select`, `zeroize`, byte-order and bulk-buffer prims, and buffer views (#107 to #118).

<a id="chunk-9"></a>

## Chunk 9: Networking through Fifi

### Chunk (description column)

**Networking through Fifi.** Networking is not part of the language (spec §20.4): a program reaches the host's sockets, TCP and UDP through the Foreign Function Interface (§26.3) like any other foreign library, inside guarded regions in dangerous actors. This chunk provides the Fifi wrapper library for the host socket interface and the trials for it on the hosted paths; no TCP/IP stack is written. **Prerequisites:** chunk 1 (one actor per connection needs growable stacks) and the buffer bounds checking from chunk 4 (every received byte is untrusted input).

### Spec / design

spec §20.4, §26.3, §15.4.13

### What closes it (acceptance and status column)

Loopback echo-server, client and many-connection trials through the wrappers on the hosted paths; malformed-packet trials that fail safely.

**Partly delivered (2026-11-14, branch E2-transport-work, commits 2026-11-10 to 13):** the Fifi socket wrapper library (`compiler/stdlib/net/silica_sockets.c`, `dangerous_sockets.silica`, `dangerous_tcp_carrier.silica`, `dangerous_udp_carrier.silica`) and loopback and listener trials (`transport_addition/app_transport_tcp_loopback_link`, `tcp_listener`, `udp_link_rules`, `ffi_addition/app_transport_tcp_loopback`).

**Status 2026-11-18:** `trials/transport_addition` also holds (`app_transport_tcp_peer_close`, `app_transport_tcp_close_after_end`, `app_transport_tcp_large_frame`, `app_transport_tcp_max_frame`, whose oversized frame is rejected with `(:rejected, :too_large)`, and `app_transport_tcp_both_sides`); `transport_etf_rejections` covers rejected encodings.

Open: many-connection trials (none exist) and malformed-packet trials beyond those two rejection cases. The hosted carriers, storage carriers and links are described under "Transport and storage carriers" below.

<a id="chunk-10"></a>

## Chunk 10: Actor identity and lifecycle

### Chunk (description column)

**Actor identity and lifecycle.** The 64-bit actor identity (a 32-bit spawner position and a 32-bit child number) with equality and order on every actor reference type, positions stable across restarts and numbering that continues across them; `self()` and `actor_id`. Ending actors: `stop_self`, `fail_self`, `kill_abnormal`, orderly shutdown by a supervisor, and removal of `:temporary` rows. Supervisor `:terminate_actor` and `:set_report_sink`, with exit reports cast to the report sink. The atom-keyed registry (`register`, `whereis`, `unregister`, removal when an actor ends, names carried across restarts). The run-time calling-convention check for references whose convention the compiler cannot see.

### Spec / design

spec §4.5.1, §7.4, §15.1.2.3, §15.1.4, §15.4.8.3, §15.4.8.6, §15.4.10.5, §15.4.11.2, §15.4.12, §15.4.13.4, §16.2.6.4, §20.3.1

### What closes it (acceptance and status column)

A stale reference never equals a live actor, and sending to one never reads freed memory; every ending path gives its documented `failure_reason`; a restarted named child is reachable by name under a new identity; report sinks see every exit in ingress order; all with trials.

**Status 2026-10-16: partly delivered.** Done, with trials: the 64-bit actor identity with equality, order and dead-reference behaviour (spawner positions are numbered at run time, build-time numbering is still design); `actor_not_found` for sends to ended or unheld names (**corrected 2026-11-18, PR #70, `fc1bc50b02`: `cast` and `cast_device` to an ended or unknown actor now return `false` and the sender goes on; `call`, `call_with_timeout`, the registered casts including `cast_registered`, and the legacy `send` still raise `actor_not_found`; trial `actors_addition/cast_to_ended_actor_returns_false`; built and run on Apple Silicon and, as the design records, run on the ESP32-S3 board on 2026-11-16; the Linux AArch64, Linux x86-64 and STM32 runtime changes were made by reading and not run, and the Linux goldens for the trial are assembly goldens only**); the run-time calling-convention check and the compile-time cast/call convention checks (E2237, E2238); cascading shutdown (a supervisor stops its live children, last row first, before it ends, and `:temporary` rows are removed); the failure-reporter start-order check (E2236); `register_failure_reporter`.

**Update 2026-10-24:** `stop_self` and `fail_self` (spec §15.1.2.3; `trials/actor_self_stop_addition`) and the supervisor `:set_report_sink` with exit reports cast to the sink (§15.4.10.5; `trials/supervisor_exit_reports_addition`) are in, on all four targets; hosted targets verified on the Mac, pix and nix; **ESP32-S3 board runs done (2026-11-14: `.ESP32-S3_raw.sout` goldens for `actor_self_stop_addition`, `supervisor_exit_reports_addition`, `failure_reason_line_addition` and `timers_addition`; the full board run 22,694 pass, 0 fail, `029447ad31`, 2026-11-07, regenerated `978f663e08`, 2026-11-12)**. The reason tags are split (2026-10-23): 0 `:normal`, 2 `:language_error`, 3 `:memory_fault`, 4 every `(:explicit, atom)` including `(:explicit, :killed)` (tag 1 is no longer written), 5 `:foreign_fault` (new failure reason, 2026-10-24). The actor failure banner has a readable `reason:` line above `reason_tag:` (`trials/failure_reason_line_addition`; all four targets implemented, verified on the Mac, Linux (phase 8) and the board).

Open (rechecked 2026-12-05): `panic`; `register`, `whereis` and `unregister` (names bind only at spawn); enforcement of the `shutdown` time limit.

**Done 2026-11-28:** supervisor `:terminate_actor` on all five targets (`d7ac2e508a`; E2243 for an unknown literal operation).

**Done 2026-11-29 and 2026-12-01:** watch limits, `set_actor_watch_limit` (`5571ff5564`), callable only by the actor itself, its supervisor, or `main` for an unsupervised actor (`e0a3d812b2`; `trials/watch_limit_addition`, `watch_limit_caller_addition`).

**Done (verified 2026-11-14):** rejection of `remove_actor(self())` at compile time (E2241, `type_checker_expressions_actors.silica`; trials `error_enforcement_addition/terminate_self_by_remove_actor` and `terminate_self_by_kill_abnormal`, `146f34bf19`, 2026-10-17).

**Open item 2026-10-27 (found in chunk 15 phase 2, not caused by it):** a race in the runtime's exit and failure-report ordering: when an actor is killed abnormally and its supervisor chain ends, the root can exit before the killed actor's `(:explicit, :killed)` report banner is printed, so one of the four expected banners is occasionally missing. Trial `trials/actors_addition/actor_call_after_abnormal_kill_returns_death` shows it about 1 run in 5 on linux_aarch64 (10 runs: 9 of 10 with the phase 2 compiler, 8 of 10 with the earlier assembly) and 10 of 10 clean on the Mac; the cause is report ordering, not a dangling actor reference. Needed: exit reports for every ending path reach the failure reporter before the root exits (this chunk's "report sinks see every exit in ingress order"), then the trial can be a reliable gate. Evidence: compiler/design_documents/Phase2_notes.md section 6.

**Related open item 2026-10-27:** under the full `ffi_addition` integrate on a 4-CPU linux_aarch64 host (pix), the supervisor guarded-fault trials (`trials/ffi_addition/app_supervisor_dangerous_guarded_fault_trials`: `sigbus_cast_registered`, `sigill_restart`, and intermittently the `sigfpe_*`, `arena_bounds_*` and `sigill_cast_registered` ones) fail their sorted output compare intermittently (`(:explicit, :killed)` or `actor_not_found` where `:foreign_fault` or `42` and `done` are expected), and `unguarded_null_deref_abort` once; the published phase-1 compiler shows the same failures (4 runs: 1, 2, 2 and 7 trials) so it is a pre-existing load-sensitive ordering race between a restarted or killed child, its supervisor and a cast, not a chunk 15 regression; the same directory run alone passes 16 of 16. Needed with the exit-report ordering above before these trials can be a reliable gate.

**Update 2026-11-28: actor monitors.** `monitor` and `demonitor` (spec §15.4.8.6) are implemented on all five targets (apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw, STM32-L476RG_raw), with trials in `trials/monitors_addition` (commit `c9a93afb91`).

**Update 2026-11-29: links, and per-actor storage.** `link` and `unlink` (§15.4.8.5) are implemented on the same five targets, with trials in `trials/links_addition`, `trials/monitor_values_addition` and `trials/failure_reason_values_addition`. Monitors and links are now stored per actor: each actor holds its own half of every monitor and link in its own state area, and every cross-actor change (watch, unwatch, link, unlink, an actor's end) is a runtime message handled at the other actor's dispatch boundary, with no shared records, no global lock and no fixed table; the board tables of 16 and 64 entries are gone. A `:down` reaches a call-only watcher, `monitor_ref` compares with `==` and `!=`, and `case` over a `failure_reason` works.

**Update 2026-12-17 (#129):** a child spec in the `start:` form is rejected at compile time (E2092 now also requires `initial_state` and `behavior`), and every child a supervisor operation or cascade stops is reported to the FailureReporter once per death (trials `supervisor_operation_reports_addition`).

Rechecked 2026-12-20: `panic`, `register`, `whereis`, `unregister` and the `shutdown` time limit are still not implemented.

<a id="chunk-11"></a>

## Chunk 11: Time and scheduling

### Chunk (description column)

**Time, and the scheduling chunk 2 did not take.** The monotonic and wall clocks, `send_after`, `cancel_timer` and `timer_ref`, and `call_with_timeout`. `priority_level` hints and the fairness work beyond what the carriers already do, and the raw paths' per-core schedulers. The hosted carrier model itself is chunk 2: whatever of this chunk that needed came forward with it, so what is left here is time and refinement.

### Spec / design

spec §15.1.2 (Actor Pinning Policy), §16.1.1.2, §22.10, §22.14, §23.1.1

### What closes it (acceptance and status column)

**Status 2026-10-24 (same facts as 2026-10-23; hosted targets verified on the Mac, pix and nix, ESP32-S3 board runs since done, 2026-11-14; the board's `current_time` is milliseconds since boot, not the Unix epoch): the clocks and timers exist** (`monotonic_time`, `current_time`, `send_after`, `cancel_timer`, `timer_ref`, on all four targets: hosted, one timer service thread per process with a deadline heap, started by the first `send_after`, feeding the mailboxes like any cross-thread cast; ESP32-S3, a deadline list the per-core scheduler loops drain at their dispatch boundaries; `trials/timers_addition`, 14 trials incl. a peak-RSS one; the four compile-time rejections in `error_enforcement_addition`). **`call_with_timeout` is done (2026-12-02, `5acf34150a`, PR #96)** on all five targets: `trials/call_with_timeout_addition` (7/7 on the Mac and Linux x86-64) and the `error_enforcement_addition/call_with_timeout_*` rejections; the Linux AArch64, ESP32-S3 and STM32 compilers build the suite with no unsupported prims, and it has not yet been run on the boards. (Until then the 2026-11-18 recheck read: still open.)

**Done (verified 2026-11-14):** the priority refinement (`set_actor_priority` and four policies, `priority_fifo`, `round_robin`, `weighted_fair`, `lottery`, on all targets; no level starves; trials `scheduler_policy_addition`; spec status 2026-10-21) and the raw paths' schedulers (ESP32-S3 per-core cooperative schedulers, exclusive pinning, four policies, three priority tiers, 2026-09-28/29; 1,000-actor board trial; the STM32 raw port has `rt_actors.S`). Timers fire no earlier than asked and never after cancellation; a timed-out call's late reply is discarded; priority hints change scheduling order without starving anyone; raw paths run many actors per core; with trials.

<a id="chunk-13"></a>

## Chunk 13: Foreign data: byte buffers and re-creation

### Chunk (description column)

**Foreign data: byte buffers and re-creation.** `buf(L, Space, uint8, N)` across the Fifi boundary, and the `Recreatable` trait: the compiler-derived `recreate` that checks declared limits and rebuilds a tainted value in a region the caller owns, so it may leave the handler that received it. Libraries that root their own `dangerous_` exposure source. On raw paths, Fifi through the board pack's C runtime. **Prerequisite:** the buffer bounds checking of chunk 4.

### Spec / design

[FFI wrapper spec](silica_ffi_wrapper_specification.md) §6, §7.7, §14; [porting_for_os_free_targets.md](porting_for_os_free_targets.md) §9.1

### What closes it (acceptance and status column)

Byte buffers round-trip through a foreign call; every rejection atom of §7.7 has a trial; re-created values pass the taint checks that raw foreign values fail.

**Partly delivered (2026-11-14):** FFI buffers in chunk 15 phase 7 (`retains:`, pinned buffers; trials `ffi_addition/app_frame_buf_nonretaining_wrapper`, `app_retained_buf_keep_state_area`) and Fifi on the ESP32-S3 board (`d036d03b43`, 2026-11-07, in the actor's stack chain, 30 FFI trials on the board; STM32 has `rt_ffi.S` too).

Open: `Recreatable` / `recreate` for composites (§7.7 is implemented for scalars only).

Status 2026-11-18 (against the FFI wrapper specification): scalar `recreate` exists, derived by `src/sir_generator/transport_derive.silica`, with E2406 emitted by `src/ffi/ffi_taint_checker.silica` and the carriers in `compiler/stdlib` calling it; the limit checks and the rebuild for composites are still not implemented.

Library-rooted `dangerous_exposure_source` directories are implemented (`module_checker_ffi.silica`, `ffi_link_manifest.silica`).

**Status 2026-12-20:** a string or buf argument now fills a raw foreign binding's pointer-plus-length pair anywhere in the argument list (spec §6.1-6.2 of the FFI wrapper specification, #111); `recreate` for composites is still open.

<a id="chunk-14"></a>

## Chunk 14: Raw paths: chip features

### Chunk (description column)

**Raw paths: chip features.** The memory spaces with their real attributes and the chip's §21 behaviours, as listed under "raw chip features in chunk 14" above. Raw paths only: on hosted paths the memory spaces are a discipline without guaranteed attribute differentiation (§12.1.1.0). **Prerequisite:** peek and poke, which define the `device` space.

### Spec / design

§4.4, §12.1.1, §21

### What closes it (acceptance and status column)

Each raw path's port notes list every item as delivered with trials or as not applicable.

**Status 2026-11-18 (memory spaces, `b9bdc0d547`):** the ESP32-S3 provides `normal`, `normal_writeback`, `normal_noncacheable` and `atomic`, and the NUCLEO-L476RG provides `normal`, `normal_writeback` and `atomic`; a program that uses another space gets an assembler error naming the board, and atomic reads and writes get a barrier (`memw` on the ESP32-S3, `dmb sy` on the Nucleo). Trials: `memory_space_esp32s3_addition` and `memory_space_nucleo_addition`.

### Raw chip features in chunk 14 (original section)

**Chunk 14 is the rest of the chip's capabilities, and it is raw paths only**, wherever the chip has them; a feature the
chip lacks is recorded in the port notes as not applicable rather than left open. Hosted paths are different by
specification: on an OS the memory spaces are a discipline without guaranteed attribute differentiation (§12.1.1.0).
Apple Silicon's side of the placement work is already planned in
[cpu_topology_implementation_plan.md](Phase1_TODOs/cpu_topology_implementation_plan.md).

| Feature (spec wording) | Where | What the raw path delivers |
| --- | --- | --- |
| **Memory spaces.** `region(L, Space)` with `normal`, `normal_writeback`, `normal_writethrough`, `normal_noncacheable`, `atomic`, and `device` (§4.4); OS-free runtimes give each space its real attributes, on AArch64 through `MAIR_EL1` (§12.1.1.0, §12.1.1.1). | §4.4, §12.1.1 | Every space the chip can distinguish maps to the matching cache policy, shareability, or device attribute; `device` is the peek-and-poke window. Spaces the chip cannot distinguish are documented as collapsed. |
| **Chip-specific behaviours.** Feature detection and capability queries (§21.0), then whatever the chip has: on AArch64 SVE (§21.1), NEON (§21.2), MTE (§21.3), PAC (§21.4) and the system-register access of §21.0.2; on ESP32-S3 the Xtensa LX7 equivalents (its vector and cache-control instructions) and none of the AArch64-only items. | §21 | Each raw path carries the §21 items its chip supports, with trials, and lists the rest as not applicable. |

<a id="chunk-15"></a>

## Chunk 15: Data structure redesign (stack memory model)

### Chunk (description column)

**Data structure redesign: ownership, copy and release of the standard structures.**

**Status 2026-12-05: delivered** as the stack memory model of [chunk15_stack_memory_design.md](chunk15_stack_memory_design.md): phases 0 to 8 on every hosted path, phase 9 on the ESP32-S3 (`029447ad31`, board green 2026-11-07), the NUCLEO-L476RG runtime moved to the same model, and phase 10, the fixed points on all three hosts, on 2026-11-15 (`bddbec327c`, `63645829fa`). The text below is the history of the decisions. The design of the standard data structures was judged unsatisfactory (2026-10-23), and the ~21 families in `compiler/stdlib/data_structures` are redesigned as a chunk. The decisions of 2026-10-22/23 (Q1, Q2, Q3, Q4, Q5, Q6 as superseded by Q18, Q7, Q8, Q10, Q11, Q13, Q14, Q15, Q16, Q17, Q18, Q9) are not provisional: they are the redesign's requirements. (a) Reading an inner structure out of a container returns a structural copy built as `copy_to` builds one (Q13). (b) A supervised child's spec may hold a structure; the child receives a copy at each start, released when the child dies (Q14). (c) A copy released at a child's death (Q14) cannot live in the never-freed family arena of Q2 (a), which the redesign must resolve (requirements R1.2: an exception to Q2 (a), or a different storage model); the redesign decides where a structure's memory lives and who releases it. (d) Structures are copied on send by default, with sharing inside one message preserved, and moved only on request (Q18, which supersedes Q6's default; R4, R4.1, R4.2); whether they follow the owned-region rules (owner list release by Q5, move into state by Q16) is for the redesign to say (requirements section 5 items 1 to 3); `copy_to` is Q15 (retired 2026-10-24, decision 34).

**[2026-10-24: (a) is withdrawn (Q13: a read returns the stored inner structure, no copy); (b) is confirmed in stack form (Q14); (c) is resolved (Q2 (a) superseded: no family arena); (d) is answered by the direction (messages copy into a mailbox buffer, an explicit `move` copies too, owner lists are a consequence to confirm); Q11 and Q15 are up for revisit (requirements 7.4 items 3, 4, 17). See the status below.]** (e) No generic code over linear items (Q11), the function rules of Q3 and Q4 **[2026-10-24: Q11 retired, Q3 and Q4 superseded: decisions 16 and 17]**, implicit lifetime quantification (Q10). It also takes over from chunk 4 the structure handle type and stdlib rename (stage 2, Q1; since 2026-10-24 no type and no rename, only the field removal), the returned-record leak (H9), and the stdlib change-result reshaping of design §3.14. **Prerequisite for chunk 4 stage 2.**

### Spec / design

[region_memory_safety_design.md](region_memory_safety_design.md) §3.1, §3.13, §3.14, §15 (Q1, Q2, Q13, Q14), §18.7; [data_structure_designs/README.md](Phase1_TODOs/data_structure_designs/README.md); requirements: [data_structure_redesign_requirements.md](data_structure_redesign_requirements.md) (the standard: where other documents disagree, it wins)

### What closes it (acceptance and status column)

A written design replacing the family-arena model, with the Q13 and Q14 open details (copy destination and spelling; type relation to `arena(L, S)` and Q16; who makes the copy; whether Q2 (a) gets an exception) decided; the stdlib structures rebuilt or adapted under it; trials for each rule above; fixed points hold.

**Status 2026-10-24: direction chosen: structures and all escaping values on the actors' stacks, state at the stack base, deterministic compiler-proven release; detailed design next.

Release mechanism decided (decisions 18 to 21, 2026-10-24): a per-behaviour use analysis proves the old state dead and each update logs the nodes it replaced for release at dispatch end; where unproven, the whole live state is copied at dispatch end and the compiler reports it (note, strict mode makes it an error); evacuation copies the new nodes via scratch below the dispatch's deepest point, then up to the state edge (two copies of the new nodes); the state area keeps exact-size free lists, compacted when the fallback copy runs.

Stack mechanics decided (decisions 26 to 29): state and structures count against the existing stack reservation, with `(:explicit, :stack_exhausted)` at the limit; `stack_policy` measures from a state-edge word in the actor control block and never decommits the state area; the fallback copy goes via scratch below the dispatch's deepest point and back (two copies of the state, about twice the state in peak); strings are ordinary escaping values allocated at exact length in the current frame, with literals kept in read-only data.

Messages and replies decided (decisions 30 to 33): lists are copied on send (the copier gains a List kind); pending mailbox buffers at actor end are freed by one walk of the mailbox queue; last-use elision only forwards a received buffer in O(1); a reply is copied straight into the blocked caller's stack below its parked SP, with no reply buffer.

Remaining items decided (decisions 34 to 37): an explicit region is an area in the current frame that is returned, kept and sent like any value, and `copy_to` (Q15) is retired; a ref cell takes only values of at least its lifetime (a compile-time check); FFI buffers a foreign function keeps are declared in the wrapper and live in the dangerous actor's FFI arena until the actor ends; H1 and H9 close with the family arenas, and the change-result reshaping stays in this chunk, done with the stdlib storage rewrite.

Failure reasons are split by cause (decision 39, which amends decision 26): `:reservation_exceeded` (a lowered reservation outgrown), `:out_of_memory` (default reservation or board budget), `:state_too_large` (a child's initial state exceeds its reservation), with `:stack_reserve_failed` keeping its name.

The detailed design is chunk15_stack_memory_design.md (its proposals were confirmed 2026-10-24; the single hosted fixed point comes after the ESP32-S3 phase).

The state area's return of memory is the programmer's choice (decision 40, amending decision 27): a required spawn argument `state_policy(:keep_state_area | :shrink_after_compaction | :compact_on_request)` after `stack_policy(...)` and a builtin `compact_state()` (spellings confirmed 2026-10-24). Every open question of requirements section 7.4 is answered; what is left is listed in section 7.5 (Left to the detailed design).** The decisions and the open questions are in [data_structure_redesign_requirements.md](data_structure_redesign_requirements.md) section 2A and 7.4; Q2 (a) is superseded, Q13 withdrawn, Q16 and Q18 amended, Q14 confirmed in stack form; Q1 superseded (no `arena(L, S)`, `region(L, S)` is a lifetime-scoped stack area, structures carry no region field). (2026-10-23: not started, design needed first.)

**Implementation status 2026-11-04: phases 0 to 8 done on all three hosted paths.** Apple Silicon (phases 0 to 7), Linux x86-64 and Linux AArch64 (phase 8) carry the whole stack memory model: frame allocation, the state area with dispatch-end retire, destination-block messages and replies, the region checker, FFI retention and pinned buffers, and no heap in compiled actor code (the FFI arena is out of compiled code; at the time only the ESP32-S3 emitter still kept it, since changed by phase 9). Each hosted compiler is a native fixed point with the full trial set green on its host (x86-64: 35,073 pass, 0 fail; AArch64: the same trial set, gen3 byte-identical to gen2).

**Phase 9 (ESP32-S3) done 2026-11-07 (`029447ad31`, "ESP32-S3_raw: port to the chunk 15 stack memory model", `make integrate TRIAL_TARGET=ESP32-S3_raw` 22,694 pass, 0 fail; FFI on the board in the actor's stack chain, `d036d03b43`; goldens regenerated `978f663e08`, 2026-11-12; no `state_chain_1000_actors` trial). Phase 8 (Linux AArch64) done 2026-11-04 (`f81d3e136e`, fixed point `df3357ce38`). Phase 10 (the single hosted fixed point) is partly done: hosted fixed points were reached on Linux x86-64 and AArch64 on 2026-11-04 (`b745b426eb`, `df3357ce38`) and on the Mac on 2026-11-06 (`5e61795ada`), all before phase 9 landed; no fixed point was recorded on the post-phase-9 sources as of 2026-11-14 (superseded: see the status note that follows), and the 2026-11-13 rule is fixed points only on request.**

**Status 2026-11-18: phase 10 is done.** Fixed points on the post-phase-9 sources (phase 9 landed 2026-11-07, `029447ad31`) are recorded on 2026-11-15 on the Mac (compiler 999910, commit `bddbec327c`), Linux aarch64 (999937) and Linux x86-64 (999945) (commit `63645829fa`); the Mac reached a fixed point (`bddbec327c` records no more), and gen3 byte-identical to gen2 is recorded only for the two Linux compilers (`63645829fa`; **Status 2026-11-18: it was confirmed on 2026-11-18 that the missing Mac byte-identity record is resolved, so this wording is superseded**); chunk15_stack_memory_plan.md and chunk15_stack_memory_design.md say the same. All ten phases of chunk 15 are therefore done on the hosted paths and the ESP32-S3.

**Status 2026-11-18: the STM32-L476RG board runtime was moved to the chunk 15 stack model; done.** Status detail in chunk15_stack_memory_design.md section 11.

**Status 2026-12-20: clear on release is done.** Runtime-owned memory is zeroed on release as well as on claim on all five targets (#102, #103, 2026-12-07), runtime frames and the foreign-call frame are cleared when released, and lowered reservations end with `:reservation_exceeded` on the boards (#106, 2026-12-08); copy cost has trials (`copy_cost_addition`). The hosted stack is now chained chunks (row 1).

**Status 2026-12-25:** the write log is in on all five targets (apple_silicon_mac, linux_aarch64, linux_x86_64, STM32-L476RG_raw, ESP32-S3_raw). It closes the decision 35 case: without `strict region_check;`, a young value written with `write_ref` into a cell of an older frame or an actor's state used to leave a dangling pointer, and is now kept, because each such write is logged and the caller's evacuation treats the logged cells as extra roots; what the caller does not copy is cleared on release. E2302 under `strict region_check;` is unchanged. The two hazard trials of `region_hazards_open_addition` (`write_ref_young_into_older_cell`, `write_ref_young_into_heap_shell_ref`) now pass in `trials/memory_region_addition`, with further `write_ref_log_*` trials there, including eight board-sized `write_ref_log_board_*` trials.

Verification 2026-12-25: the full trial tree on the Mac, pix (linux_aarch64) and nix (linux_x86_64) passed 24,411 trials with 0 failures on each, and the hosted assembly goldens were refreshed from those runs; the 20 `write_ref*` trials not skipped on the board passed on a real ESP32-S3 on 2026-12-24. Full board runs of both board targets were started 2026-12-25; results to be recorded here. (The result is recorded in ROADMAP.md, not here.) See [write_ref_write_log.md](write_ref_write_log.md).

## Transport and storage carriers

**Status 2026-11-18.** Transport is not a chunk of its own; its design and status live in
[transport_serialization_design.md](transport_serialization_design.md),
[transport_links_design.md](transport_links_design.md) and
[transport_hosted_status.md](transport_hosted_status.md), and this paragraph only records where it stands.
On the hosted paths the `(:tcp)`, `(:udp)` and `(:serial)` carriers end themselves (`stop_self`) on `:close`, on a peer's close and on a fault, a write to a gone peer no longer raises SIGPIPE, and a dial address carries a required connect timeout (`71009f96f8`, design §6.2). Storage carriers (design §6.8) add the `(:store)` kind with `(:memory, capacity, retention)` and, on hosted targets, `(:backing, "<name>.sildat", capacity, retention)` (`store_memory_carrier.silica`, `storelog.silica`, `dangerous_store.silica`, `dangerous_store_backing_carrier.silica`, `net/silica_store.c`). Phases S0 and S1 are verified on Apple Silicon (`d11c763a1d`, `ec0b611759`; trials `transport_addition/app_transport_store_memory` and `app_transport_store_backing`, and the `store_*` trials in `error_enforcement_addition`). Phase S2 (Linux) is written in the source of both Linux packs and is verified on Linux by the full hosted trial runs of `6e3f85e229` (2026-11-13: green on host, linux_aarch64 and linux_x86_64, 35296 / 35305 / 35305 passed, 0 failed; both store trials were already in `SUB_TRIALS` with Linux goldens), which is the full hosted run and not a separate S2 gate run (status 2026-11-18, agreeing with spec §16.4.11); phase S3 (a board medium) is not built. Since `fc1bc50b02` a `cast` to an ended carrier returns `false`; the store carriers end only on `:close` (decision of 2026-11-16). `c063517bd9` (2026-11-18) added the IPv6 tcp bind and dial forms (`C4`, `C5`) and other items from the BEES requests, and it records that the board runs were not completed and that one Mac trial, `app_transport_tcp_close_after_end/dangerous_tcp_carrier_end_memory`, still failed under the macOS thread cap (analysed there as a load artefact). The mutual-TLS example `examples/transport_pairs/ethernet_direct_mtls/` is an example, not language TLS.

**Status 2026-12-20.** Since 2026-11-18: standard input is a dangerous carrier on the new `(:stdin)` link (`stdin_carrier_design.md`, #75; the boards have no `(:stdin)`, an open decision there); `(:ble_gatt)` is a carrier on macOS (CoreBluetooth), on the ESP32-S3 (NimBLE) and on Linux AArch64 (BlueZ, #87, #94; Linux x86-64 provides none), and the ESP32-S3 has a `(:tcp)` carrier over lwIP and a two-radio image on route R1 ([transport_ble_plan.md](transport_ble_plan.md) stage 12); E2418 judges IPv6 listen literals (#77); three transit examples run supervised over ETF and `(:tcp)` (#85). Many-connection trials do not exist yet.

## Later paths

A new emitter's first milestone has the same behaviours as the **analogous pre-existing milestone**, not
Apple Silicon's: a hosted Linux path starts from Linux AArch64 (Linux x86-64 did exactly this and is now one of the four paths above), and a bare-metal path starts from the nearest bare-metal one (bare-metal AArch64
takes the current ESP32-S3 board release, peek and poke included). From there it works through the chunks.
Planned attention (updated 2026-11-14): the STM32-L476RG_raw path (Cortex-M4F, an MCU class) is delivered (emitter `e2fabdd3ef`, base trials green, first compiler linked 2026-11-14, `0fbc1f4c21`; the link now points at `silica-999952-STM32_L476RG_raw-macos-applesilicon`, 2026-12-20; on 2026-12-25 it points at `silica-999874-STM32_L476RG_raw-macos-applesilicon` and `silica-999952-...` was pruned; a native Thumb-2 emitter, linked only into the STM32 cross compiler, replaces the virtual-register path function by function, slices 1, 2 and 4 built and run on the physical Nucleo, 2026-12-12 to 2026-12-14; #127 made the whole Nucleo trial set pass on the board, [native_board_emitter.md](ports/native_board_emitter.md)) and `RP2350_raw` is started (a README only, no emitter); bare-metal AArch64 is not started (no emitter) and is no longer "next"; RISC-V after; Windows later (no Windows path exists).

**Bare-metal AArch64 (planned, not started as of 2026-11-14).** A new OS-free emitter. Its first board pack is QEMU's `virt` board, followed by
real AArch64 boards as further packs over the same `aarch64` ISA layer ([target_platform_packs_design.md](target_platform_packs_design.md), which also covers raw x86-64 PCs as one `pc_uefi` pack). It is a raw path, so its milestone is a board
release too: its first one has the behaviours of ESP32-S3's current board release, peek and poke included. Chunk 2 then brings actor pinning, and chunk 14 the AArch64 chip features (memory spaces
through `MAIR_EL1`, and SVE, NEON, MTE and PAC where the core has them), and chunk 13 brings Fifi through the board
pack's C runtime. The BEES project lists raw AArch64 as a 1.0 platform, which makes it a planned bare-metal path (STM32-L476RG_raw came before it, 2026-11). Bring-up order and image format:
[porting_for_os_free_targets.md](porting_for_os_free_targets.md) §8 and §11.

## Runtime (Track 2)

Fifi, calling C and C-ABI libraries, is in production on the hosted paths
([designing apps with foreign functions](../../compiler/tutorials_and_howtos/designing_apps_with_foreign_functions.md)).
Calls from other languages into Silica are not planned.
