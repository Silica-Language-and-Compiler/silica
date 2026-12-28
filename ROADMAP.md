# Roadmap

This roadmap covers what the Silica compiler and runtimes deliver on each target, what is being worked on, and what is
left to do. What Silica is, and why, is described at [silicalang.org](https://silicalang.org).

Part 1 is a short overview. [Part 2](#part-2-detail-for-contributors) holds the detail for each piece of work. The dated
record of decisions and past status notes is in [roadmap_history.md](compiler/design_documents/roadmap_history.md).

This is the current, ongoing roadmap. It is kept up to date as chunks progress. Chunks, or their equivalents, have been
removed in the past as the language was developed, and the remaining chunks were renumbered after each removal, so the
numbers here are simply the current numbering. The record of earlier status and decisions is in
[roadmap_history.md](compiler/design_documents/roadmap_history.md). A chunk that is completed from now on stays listed
here: when it is removed is a decision made later, and it does not happen automatically when the chunk is done.

## Part 1: Overview

### Terms used here

- **Emitter path**: one compiler backend for one target, under [compiler/src/emitter/](compiler/src/emitter/).
- **Hosted path**: a target with an operating system (macOS, Linux). The compiler runs there and builds itself.
- **Raw path** (bare metal, OS-free): a board with no operating system. Its compiler is a **cross compiler** that runs
  on a hosted machine.
- **Trial**: a small Silica program with expected output, run by the test harness under [trials/](trials/).
- **Golden**: a trial's stored expected output. `.scout` holds expected program output; `.ascomp` holds expected
  assembly for one target.
- **Self-hosted**: the compiler for that path is written in Silica and is built by a Silica compiler on that path.
- **Fixed point**: a self-built compiler (gen2) that passes every trial and rebuilds itself byte for byte (gen3 = gen2;
  see [Building the compiler](README.md#building-the-compiler)). This is the milestone of a hosted path.
- **Board release**: every trial suite green on the board, from the cross compiler's output. This is the milestone of a
  raw path, which can never build itself.
- **Chunk**: one numbered piece of the [specification](compiler/design_documents/silica-specification.md) still to be
  delivered. The numbers are identifiers, not an order or a priority.
- **Actor**: a lightweight process with its own state and mailbox; programs are built from actors that pass messages.
- **Supervisor**: an actor that starts child actors and restarts or stops them when they fail.
- **Carrier**: on hosted paths, the runtime thread for one logical core, which runs many actors in turn. In the
  transport design, a carrier is also an actor that owns a link such as a TCP connection.
- **Region**: an area of memory with a lifetime; Silica's memory safety rules are stated in terms of regions.
- **Fifi**: the Foreign Function Interface, Silica's way to call C libraries, only from actors named `dangerous_*`.
- **Peek and poke**: reads and writes of device registers, only on raw paths.

### Where things stand

| Target path | Kind | Status (2026-12-25) |
| --- | --- | --- |
| Apple Silicon Mac | Hosted | Leads every chunk. Self-hosted; full trial tree green. |
| Linux AArch64 | Hosted | In lock-step with the Mac. Self-hosted; full trial tree green. |
| Linux x86-64 | Hosted | In lock-step with Linux AArch64. Self-hosted; full trial tree green. |
| ESP32-S3 | Raw | Follows at its own pace. Board release 1 reached (2026-11-18); full board run 2026-12-25: 23,684 passed, 3 failed (a harness defect, see [Board compilers](#board-compilers)). |
| STM32 NUCLEO-L476RG | Raw | Delivered; board release 1 reached; full run 2026-12-25: 12,588 passed, 4 failed (see [Board compilers](#board-compilers)). A native Thumb-2 emitter is being built. |
| Raw x86-64 (PC, UEFI) | Raw | Ported (emitter `x86_64-pc_uefi`, 2026-12-21). Runs as a UEFI application in QEMU/KVM on a Linux host. |
| Chip-group compilers: Linux x86-64 AVX2 and AVX-512, Apple Silicon M4 and later | Hosted | Planned, not started (see [Chip groups](#chip-groups)). |
| RP2350 | Raw | Started: a README only, no emitter. |
| Bare-metal AArch64 | Raw | Planned, not started. |
| RISC-V, Windows | — | Later. No path exists. |

### The chunks

Status words: **Done**, **Not started**, or a fraction such as **3 of 7 done** for a chunk that is under way. The fraction
counts the items listed in the chunk's detail section: the items under "Delivered", over the items under "Delivered"
plus the items under "Open work". It is a count of listed items, not a measure of effort.

| # | Chunk | What it delivers | Status |
| --- | --- | --- | --- |
| [1](#chunk-1) | Actor stacks and data structures | Actor stacks that grow and shrink as needed, and the remaining standard data structures. | Done |
| [2](#chunk-2) | Actor placement | Running actors on chosen cores, moving them, and scheduling many actors per core. | 5 of 8 done |
| [3](#chunk-3) | List map, filter, reduce | Map, filter and reduce over immutable lists. | Done |
| [4](#chunk-4) | Region memory safety | Compile-time and run-time checks that memory is never used after release or out of bounds. | Done |
| [5](#chunk-5) | Variants and advanced control | Variant types and patterns, behaviour switching, advanced effects. | 4 of 6 done |
| [6](#chunk-6) | Atomic operations | Atomic operations audited against the specification and completed. | 2 of 6 done |
| [7](#chunk-7) | Extended numerics | Big integers, big floats, rationals and sized integers. | Not started |
| [8](#chunk-8) | Tooling and proof | Formal verification tooling, the Silica CLI, editor support, tighter code. | 4 of 7 done |
| [9](#chunk-9) | Networking through Fifi | Sockets, TCP and UDP through a foreign-function wrapper library. | Done |
| [10](#chunk-10) | Actor identity and lifecycle | Actor identities, ways for actors to end, monitors, links and a name registry. | 14 of 20 done |
| [11](#chunk-11) | Time and scheduling | Clocks, timers, calls with timeouts, and scheduling priorities. | Done |
| [12](#chunk-12) | Foreign data | Byte buffers across the foreign boundary, and safe re-creation of foreign values. | 5 of 6 done |
| [13](#chunk-13) | Chip features | Real memory attributes on boards, and chip-specific instructions: on boards, and vector functions on hosted paths too. | 8 of 33 done |
| [14](#chunk-14) | Stack memory model | Standard data structures and all escaping values kept on actor stacks, released deterministically. | Done |

A chunk marked Done may still list follow-up items in Part 2; they do not hold the chunk open.

Renumbering note: the chunks now numbered 12, 13 and 14 were numbered 13, 14 and 15 until 2026-12-25. Older documents,
the history file and source comments use the earlier numbers, and so do the dated history statements in this roadmap:
"chunk 15 phase 4" and the like name the phases of the stack memory model, now chunk 14, as they were called when the
work was done.

### What is next

Chunks are not ranked; any can be taken up. The open work the roadmap records, most immediate first:

1. Fix the board harness so the three `ffi_addition` TLS apps compile on board targets, and give
   `defect_trait_typed_record_call_x8` a board-sized form or a skip line on the STM32.
2. Close the ESP32-S3 board gap from chunk 2: decide on acquire mode 2 and add the missing board trial.
3. Finish chunk 10: `panic`, `register` / `whereis` / `unregister`, the `shutdown` time limit, and the exit-report
   ordering race.
4. Chunk 12: re-creation of composite foreign values.
5. Chunks 5, 6, 8 and 13 remainders, then chunk 7.
6. New paths: the native STM32 emitter, a published raw x86-64 compiler, RP2350, bare-metal AArch64, and the chip-group
   compilers (see [Chip groups](#chip-groups)).

## Part 2: Detail for contributors

<a id="the-chunks-after-the-first-milestone-enhancement-requests"></a>

### How a chunk is delivered

A chunk is done on Apple Silicon first, then on both Linux paths in lock-step, and picked up by each raw path when that
path gets to it. On each path it ends in a new milestone: a fixed point on a hosted path, a board release on a raw path.
A chunk is closed by that milestone, never by a build that merely compiles. Milestones are numbered in the order they
are reached. Two placements were decided and still hold: chunk 1 comes first after the first milestone on every path,
and chunk 2 follows it. Hosted-only items are skipped on raw paths, and raw-only items on hosted paths.

<a id="chunk-1"></a>

### Chunk 1: Actor stacks and data structures

**Goal.** Runtime-managed actor stacks as specification §15.1.2.2 defines them (revised 2026-12-04). Each actor's stack
is a chain of chunks the actor maps for itself. Nothing is taken at spawn. The first dispatch maps a small first chunk,
and a further chunk is chained when a function's frame does not fit, up to an optional cap set in `stack_policy` (`0`
means no cap). At each message boundary, memory is released under one of five named algorithms. `main` is not an actor.
Alongside this, the remaining public data-structure traits and query backends: CSR and dense graph indexes, and
`BinaryTree`.

**Status (2026-12-25).** Done. Delivered on the three hosted paths and, in its own form, on the ESP32-S3 and the STM32
NUCLEO-L476RG. The Nucleo has chained stack chunks taken from its heap, release at message end, and a fixed machine
stack for `main`.

**Delivered.**
- Chained stack chunks on all three hosted paths since 2026-12-04
  ([hosted_chained_stack_chunks.md](compiler/design_documents/hosted_chained_stack_chunks.md)). The boards already
  chained chunks. The whole-machine reservation of the 2026-09-17 text and the segmented design before it are withdrawn.
- Five release algorithms: `:release_on_return`, `:keep_last_message`, `:track_recent_peak`, `:release_when_idle`,
  `:keep_high_water`. Every spawn requires a `stack_policy` argument.
- ESP32-S3: heap-chunk chains with the same five algorithms and a 1,000-actor trial
  ([actor_memory_budget_plan.md](compiler/design_documents/actor_memory_budget_plan.md) item F).
- Data structures in `compiler/stdlib/data_structures/`, covered by `trials/ordered_data_structures/`.
- The compiler's own `main` has the small shape (start the supervisor, `wait_for_exit()` last; budget plan item L) and
  ends the program with `cast_exit`.
- STM32 NUCLEO-L476RG: chained stack chunks taken from the board heap (SRAM2 first, then SRAM1), released at message end
  under the same release algorithms, and a fixed 6 KiB machine stack for `main`. Known board difference, not open work:
  a lowered `stack_policy(n, ...)` reservation is not enforced on the Nucleo, and the hosted `stack_chunks_addition`
  trials are skipped there because they recurse deeper than the board heap holds.

**Follow-up (does not hold the chunk open).**
- Follow-up verification: the constructor-record compile-fail trials for `BinaryTree`
  (`trial_compile_fail_binary_tree_*`, `StubBinaryTree`).
- Follow-up verification: the same kind of compile-fail trials for the graph, `Heap`, `PriorityQueue` and `Tree`
  families.
- Follow-up work: the weight-balanced tree operations `join`, `split` and `concat` (deferred).

**Done when.** Deep recursion inside actors is bounded only by machine memory; stacks shrink after each message; idle
actors hold no stack memory; the compiler runs as an actor; all with trials. All ten traits have goldens under
`ordered_data_structures`. Met: all ten traits have passing trials with goldens under `ordered_data_structures`.

**Documents.** Spec §15.1.2.2, §15.4.11.2, §22.4;
[actor_growable_stack_design.md](compiler/design_documents/actor_growable_stack_design.md) §2, §4, §7;
[actor_stack_growth_plan.md](compiler/design_documents/Phase1_TODOs/actor_stack_growth_plan.md);
[data_structure_designs](compiler/design_documents/Phase1_TODOs/data_structure_designs/README.md);
[history](compiler/design_documents/roadmap_history.md#chunk-1).

<a id="chunk-2"></a>

<a id="actor-placement-in-chunk-2-raw-chip-features-in-chunk-13"></a>

### Chunk 2: Actor placement, pinning and cooperative multitasking

**Goal.** One program surface on every path for placing actors on cores, moving them, pinning them, and choosing how
they are scheduled. On hosted paths it follows the BEAM pattern: one carrier thread per logical core, many actors per
carrier, cooperative switching at yield points (a behaviour's return, or a wait such as a call awaiting its reply). This
is what lets one hosted machine hold millions of actors. Whatever part of chunk 11's scheduler this needed was moved into
this chunk.

The surface, as the compiler implements it (type checker, SIR and all emitters):
- `spawn(initial_state, behaviour, stack_policy(...))` takes an optional last argument naming the core: a `uint64`
  logical core id or `core_id(n)` (§4.6, §15.1.1). `spawn_registered` and the supervisor spawns take it in the same
  position. A list of cores (`List[uint64, mem(normal)]`) is not accepted as the core.
- `migrate_actor(ref, core) -> :ok | :invalid_target | :actor_not_found | :migration_blocked` (§15.1.2, §22.10). The
  older `move(ref, from, to)` builtin was removed on 2026-10-16; it is now an unknown function (E2007).
- `pin_actor_to_core(ref, core)`, `pin_actor_to_performance_core(ref)`, `pin_actor_to_efficiency_core(ref)`,
  `pin_actor_realtime(ref)`, `pin_actor_to_numa_node(ref, node)`, `unpin_actor(ref)` (§22.10).
- `set_actor_priority(ref, :high | :normal | :low)` and
  `set_scheduler_policy(:priority_fifo | :round_robin | :weighted_fair | :lottery) -> :ok | :invalid_policy`
  ([tutorial](compiler/tutorials_and_howtos/actor_scheduler_policy_tutorial.md)).
- `get_cpu_topology()` with the `cpu_topology` and `core_info` records, `get_core_capabilities(id)`,
  `get_performance_cores()`, `get_efficiency_cores()` (§22.10).

What "pinned" means differs by target, as the specification says (§15.1.2 Actor Pinning Policy, §23.1.3):

| Path | What pinning means |
| --- | --- |
| Hosted | The actor is bound to its core's carrier thread. The runtime never moves it to another carrier on its own. The runtime asks the OS for thread affinity where the OS allows it, but the OS owns the cores, and macOS on Apple Silicon offers no hard thread-to-core binding, so exclusive placement is not guaranteed. `migrate_actor` moves the actor between carriers. Only a `dangerous_` actor is its own OS thread. |
| Raw | The actor is bound to a core, exclusively and for its whole life, unless the program moves it or it ends. The runtime reports the real topology. |

**Status (2026-12-25).** Delivered on the three hosted paths and the ESP32-S3. The ESP32-S3 board gap below and two
held Linux measurements are open.

**Delivered.**
- The Apple Silicon side of the placement work
  ([cpu_topology_implementation_plan.md](compiler/design_documents/Phase1_TODOs/cpu_topology_implementation_plan.md)) is
  closed: phases D, E, F and the emitter phase are done. The suite `trials/cpu_discovery_and_spawn_pinning` passed 8 of 8
  on the Mac, Linux AArch64 and Linux x86-64 on 2026-12-25, and its `INTEGRATE_PENDING` marker was removed that day, so
  it now runs with the full trial tree. Known limit, not open work: `frequency_mhz` in `core_info` is 0 on macOS because
  the OS does not report it through the interface used.
- Hosted carriers (item N of [actor_memory_budget_plan.md](compiler/design_documents/actor_memory_budget_plan.md)),
  done 2026-10-20 on Apple Silicon, Linux AArch64 and Linux x86-64. Carriers are the only hosted execution model; a
  dangerous actor is its own thread.
- Fixed points with the carrier runtime, verified 2026-10-21. The core-id list builtins and `get_cpu_topology` return
  real lists. `cpu_discovery_and_spawn_pinning` is 14/14 on the Mac, pix and nix; `carriers_addition` is 124/124 at 1, 2
  and 4 carriers on pix and nix. (pix is the Linux AArch64 build host, nix the Linux x86-64 one.)
- Item N follow-ups, done and verified 2026-11-14: compiler-on-carriers fixed points (Linux 2026-11-04, Mac
  2026-11-06), the dangerous-actor thread cap (option C), and the idle sweep.
- ESP32-S3 (2026-09-28/29, [esp32s3_xtensa_port.md](compiler/design_documents/ports/esp32s3_xtensa_port.md) §8.5,
  §8.9, §8.10):
  - Every actor is pinned from `spawn`: its core argument, else round robin over the running cores. One cooperative
    scheduler per core dispatches only that core's actors. Nothing is preempted.
  - `migrate_actor` moves the pin at the actor's next dispatch boundary (at once when it is parked), and its mailbox
    goes with it. `pin_actor_to_core` is a move; `pin_actor_to_performance_core` moves to core 0.
  - The two LX7 cores are alike, so `get_efficiency_cores()` is empty and `pin_actor_to_efficiency_core` is a no-op.
    `get_cpu_topology()` reports the two cores (capabilities empty, frequency 0, no NUMA or cache levels).
  - The four dispatch-order policies and the three priority tiers are real.
  - Trials: `actor_cross_core_call_reply`, `actor_cross_core_cast_stress`, `actor_migrate_and_move`,
    `migrate_actor_expression_core`, and the `scheduler_policy_addition` suite.
  - Ending an actor that is running on the other core waits for its next dispatch boundary. It was ruled on 2026-11-18
    that this is the intended design, not an open item.

**Open work.**
- The ESP32-S3 board gap, below.
- The held Linux `get_actor_memory_usage` measurements and the Linux x86-64 timing measurements.
- A pooled FFI worker (option A of the thread cap) is deliberately deferred.

<a id="open-item-the-esp32-s3-board-gap-chunk-2-item-n-follow-up-3"></a>

#### Open item: the ESP32-S3 board gap

Item N was finished on the hosted paths. The ESP32-S3 has its own per-core schedulers and was only partly brought along.
State as of 2026-12-20:

1. **Acquire mode 2 is not on the board.** On hosted paths, a row child that drains a sibling's exit notice under a
   carrier-style supervisor waits for the restart token without draining. The board has no restart token and drains in
   the caller's context, so this protection does not exist there. Whether the board needs it, and in what form, is an
   open design question. It is the one behaviour-changing piece.
2. **Gap 3 is built but has no board trial.** A row child that asks its own supervisor to terminate or restart its own
   row, or a `:one_for_all` group containing it, gets `:error` with `:language_error` instead of waiting for ever. The
   code is in every board compiler built since commit `1fb0357e30`, and the board suites ran green with it (2026-11-07,
   2026-11-12). The gap trials (`carriers_addition/workers_zzzgap_row_asks_*`) have goldens on the Nucleo and hosted
   paths only; an ESP32-S3 board trial is still to be added.
3. **Not applicable to the board:** gap 7 (the hook node's restart token; the board has none), gap 4 (drains installing
   the supervisor as the current actor, and `add_child` spinning at one carrier; the board has no thread-local current
   actor and no carriers), option C of the thread cap (the board has no OS threads, and `spawn_dangerous_linked` is the
   same entry as `spawn_linked`), and the carrier thread-exit and carrier-adoption fixes.

The board compilers are listed under [Board compilers](#board-compilers). This work is done on a separate branch.
Board runs are done by hand: nothing here is verified on the board until the board compiler is built and the trials are run.

**Done when.** An actor spawned for a core runs there and stays there for its life unless the program moves it, as far
as the target can guarantee it. `get_cpu_topology()` reports the real machine. `migrate_actor` moves a running actor. A
hosted machine holds millions of actors, with no thread per actor and no starvation under load. All with trials on every
path. The ESP32-S3 and the hosted paths meet this; the board gap items remain.

**Documents.** Spec §4.5.2, §4.6, §15.1.2, §22.10, §23.1.1, §23.1.3;
[actor_memory_budget_plan.md](compiler/design_documents/actor_memory_budget_plan.md) item N;
[history](compiler/design_documents/roadmap_history.md#chunk-2).

<a id="chunk-3"></a>

### Chunk 3: Immutable lists: map, filter, reduce

**Goal.** `map`, `filter` and `reduce` over immutable lists, with region-backed chunked storage and
Collectable elements. `map` is delivered, together with `fast_map`, its vector-unit form, and so are `filter`, with `fast_filter`,
and `reduce`, with `fast_reduce`. `fast_map`, `fast_filter` and `fast_reduce` choose the vector instructions themselves, from one function that
is the same on every target. Calling the vector instructions directly, by functions named for their instruction set, is
[chunk 13](#chunk-13); `fast_map`, `fast_filter` and `fast_reduce` sit on the same instructions.

**Status (2026-12-27).** Done. `map`, `fast_map`, `filter`, `fast_filter`, `reduce` and `fast_reduce` are delivered and available to programs, and the chunk is closed (2026-12-27).
An earlier claim (2026-09-12) that milestones M1 to M3 were delivered was wrong when it was made: the builtins are called `map`,
`filter` and `reduce`, not `list_map`, `list_filter` and `list_reduce`; `map` was delivered 2026-12-25, `filter` and `reduce` since.

**Delivered.**
- `map[T, U, S](xs, f)`, and `map[T, S](xs, f)` when the result element type is T. It applies any function to one
  element at a time, first element first, on every target. It builds its result filled first element to last: in one block on the hosts, and on the raw board targets (ESP32-S3_raw,
  STM32-L476RG_raw) from several frame blocks, so a `map` or `filter` result no longer has to fit in one contiguous block of the
  actor's memory.
- `fast_map[T, S](xs, f)`, which runs a visible, straight-line arithmetic, compare and select function on the
  processor's vector unit, on four targets: NEON on Apple Silicon and Linux AArch64, SSE2 on Linux x86-64, and the
  ESP32-S3's vector instructions for 8-, 16- and 32-bit integer elements. It handles a 16-byte chunk of elements per
  vector instruction. On the ESP32-S3 it is rejected with E2220 for 64-bit and floating-point elements, for a
  multiplication over 32-bit elements and for a kernel that needs more than four values at once, and `map` is the one to
  use there. One difference to know: on the ESP32-S3, add, subtract and negate over a signed element type clamp a result
  that does not fit instead of wrapping as on every other target and in `map` (int8 `100 + 100` is 127 there, -56
  elsewhere); the specification states it in §5.6.4, "Overflow on the ESP32-S3". The ESP32-S3 `fast_map` passes its trials on the physical ESP32-S3 boards (2026-12-25). The STM32 Nucleo is **not
  applicable**: its processor has no vector unit, so its rejecting `fast_map` is correct and does not count against
  closing this chunk. The UEFI PC target lowers `fast_map` too (below).
- `filter[T, S](xs, f)`, which keeps, in order, the elements for which `f` returns true, for any element type and any
  function value, on every target (an in-place scalar loop, like `map`); and `fast_filter[T, S](xs, f)`, its
  vector-unit form: the test runs for a whole 16-byte chunk at a time and the kept lanes are copied to the result.
  `fast_filter` is delivered on the same four targets as `fast_map` (NEON, SSE2, and the ESP32-S3 for 8-, 16- and 32-bit
  integer elements) with the same limits, and the STM32 Nucleo is **not applicable** (no vector unit), as for `fast_map`.
  The UEFI PC target lowers it as well (below). Measurements are not yet recorded.
- `reduce`, which folds a list to one value, first element first, with a function of the accumulator and the element; the
  element and accumulator shapes its trials cover (integers, floats, strings, records, tuples, lists, function values) work on every target. `fast_reduce`,
  its vector-unit form, is for integer elements only: it recognises a combining operation and runs it on the processor's vector unit, on the same
  targets as `fast_map` (NEON, SSE2, the ESP32-S3's vector instructions); the STM32 Nucleo rejects it with E2220 (no vector unit; not counted against closing the chunk). The trials are `list_reduce_*` in `trials/list_addition`, `trials/list_fast_reduce_addition`
  and `trials/list_fast_reduce_narrow_addition`; the compile-failure trials are `list_reduce_errors_trial`, `list_fast_reduce_errors_trial` and
  `fast_reduce_unsupported_target_trial` in `trials/error_enforcement_addition`. A function passed to `fast_map`, `fast_filter` or
  `fast_reduce` may not call a `saturating_` or `down_on_overflow_` arithmetic function (see [Overflow arithmetic](#overflow-arithmetic)) or a direct vector function (E4059); `map`, `filter` and `reduce` take them.
- The UEFI target (`x86_64-pc_uefi`) lowers `fast_map`, `fast_filter` and `fast_reduce` with SSE2; they were rejected with E2220 there before. Proven in QEMU
  (2026-12-27): all the `fast_` list suites, the scalar `map`, `filter` and `reduce` suites and the overflow arithmetic suites pass on the UEFI target.
- Trials: the `map` trials are `list_map_*` in `trials/list_addition`; the `fast_map` trials are in
  `trials/list_fast_map_addition` (the hosts), `trials/list_fast_map_narrow_addition` (the hosts and the ESP32-S3) and
  `trials/list_fast_map_esp32s3_saturation_addition` (the ESP32-S3 only); the compile-failure trials are
  `list_map_errors_trial`, `list_fast_map_errors_trial` and `fast_map_unsupported_target_trial` in
  `trials/error_enforcement_addition`. The `filter` trials are `list_filter_*` in `trials/list_addition`; the `fast_filter`
  trials are `trials/list_fast_filter_addition` and `trials/list_fast_filter_narrow_addition`, and the compile-failure
  trials are `list_fast_filter_errors_trial` and `fast_filter_unsupported_target_trial` in `trials/error_enforcement_addition`. They pass on the Mac, Linux AArch64 and Linux x86-64. The `map` trials also pass
  on the ESP32-S3 and Nucleo boards (apart from a few too large for the boards' memory, which are skipped there) and on the UEFI target in QEMU.
- `map` and `filter` follow the rule of `prepend` and `fast_map`: a call needs `mem(S)` of the enclosing
  `sequence proc[...]` block. A call in a sequence without it is E3002, a call outside any sequence is E3001, a call
  whose space differs from the sequence's first declared `mem` space is E3011, and a sequence that declares `mem(S)` only
  for a `map` or `filter` call is accepted. A type error in a `map` call names `map`, not a generated helper function.
- A benchmark of `map` and `fast_map`, with its method and results, in `benchmarking/list_map/`.
- Element trials for records, sums and tuples: `list_of_record_sum_elements`, `list_of_tuple_literals`,
  `list_at_record_elem`. E3011 is registered.
- Boards: the result of a scalar `map` or `filter` on ESP32-S3_raw and STM32-L476RG_raw is built from several frame blocks
  and no longer has to fit in one block of the actor's memory (STM32: pieces of 896 bytes; ESP32-S3: 1920 bytes). `fast_map` and
  `fast_filter` on the ESP32-S3 still need one block. Trials: `list_map_multi_block_int64`, `list_map_multi_block_int8`,
  `list_map_block_boundary_sizes`, `list_map_multi_block_record_result` and `list_filter_multi_block` in `trials/list_addition`.
- Element-type rejection: a `List` whose element type is not the type of a value (`discard`, an effect) is E2023 at the
  declaration or the builtin call. Negative trials: `list_element_errors_trial` in `trials/error_enforcement_addition`; accepted
  element shapes: `list_of_function_values`, `list_map_function_value_elements`, `list_of_actor_refs`, `list_of_float16`,
  `list_of_char` and `list_of_unit`. A sum written tuple first, `(int64, int64) | :none`, is not a type (E2003).

**Open work.** None. The closing audit against the specification is done and the chunk is closed (2026-12-27).

**Decided against (2026-12-26).** `fast_map` to a different element type. `fast_map[T, S]` returns the element type it
is given: with no type conversions in the language, a function that runs on the vector unit could only pick between
constants of the other type, and a list is to be given the right element type to begin with. `map[T, U, S]`, which
applies any function, is the one to use for a result of another type.

**Done when.** Map, filter and reduce work with trials, as set out in the TODO's M1 to M3, and the closing audit against the specification is done. All of this is met (2026-12-27).

**Documents.** [list_implementation_design.md](compiler/design_documents/list_implementation_design.md);
[TODO M1–M3](compiler/design_documents/Phase1_TODOs/list_map_filter_reduce_and_hardening_todo.md);
[history](compiler/design_documents/roadmap_history.md#chunk-3).

<a id="chunk-4"></a>

### Chunk 4: Region memory safety

**Goal.** The safety properties of spec §12, enforced at compile time or halted at run time, never silent: static
region-lifetime analysis, buffer bounds checking, region isolation, release without use-after-free, atomic references,
and lifetime polymorphism.

The current model, as the code does it (checked in the source on 2026-12-25):
- A region is not linear. `alloc_region` for an ordinary memory space allocates nothing: it returns a lifetime witness
  (a marker of the creating frame, never dereferenced), and allocations into the region go in the frame of the function
  that runs them. For the `atomic` and `device` spaces the region has a 4,128-byte block that is itself a frame
  allocation of the function that called `alloc_region`. The memory goes when the frame is released (at the latest when
  the actor ends), so there is nothing to release twice or leak.
- No `arena(L, S)` type is introduced, standard structures carry no region field, and there is no never-freed family
  arena (chunk 15 direction of 2026-10-24).
- Safety is by lifetimes. On by default, a reference stays with its region: E2100 when a returned reference's region is
  not in the return type, E2319 when a reference is passed without its region, E2311 for a lifetime conflict at a call.
- Under `strict region_check;`: E2301 (use after an explicit `move(x)`), E2300 case (a) (a frame value passed to a
  foreign parameter that retains it), E2302 (a `write_ref` of a value built in this frame into an older cell), and E2242
  (a device window used after it was moved).
- At run time: buffer bounds checks on every target with the actor-failure outcome; the write log keeps a young value
  written with `write_ref` into an older cell ([chunk 14](#chunk-14)); memory is cleared on release.
- The linear-ownership design is withdrawn: E2303 to E2309 and E2312 are retired and never emitted, and there are no
  owner lists and no `drop_owned`. Nothing in the compiler rejects using a region after passing it to a function. E2310
  (rejecting a reference stored in a region of another lifetime) is not emitted: the 2026-11-18 isolation rule (both
  regions move together when passed or returned) replaced it.
- Messages are copied by default into a per-message mailbox buffer; an explicit `move` copies too. A part the receiver
  keeps is evacuated to its stack base (design §18.7). A plain `spawn` state is copied into the new actor's stack base.
  `copy_to` is retired (decisions 34 to 37).

**Status (2026-12-25).** Done. The lifetime rules, the bounds checks and the write log meet the §12 properties. The
follow-up items below do not hold the chunk open.

**Delivered.** Grouped by what the code does. The old design §13 stage numbers map as follows: stages 0 to 4 and 8 are
delivered as listed here, stage 5 (errors on by default) is follow-up, stage 7 (atomic references) moved to chunk 6, and there is no
stage 6.
- Lifetimes: per-call lifetime substitution, E2311, trial `error_enforcement_addition/lifetime_conflict_at_call`; E2100
  and E2319 as above. Silent hazards are closed per the plan's 2026-11-18 audit, except H8 (not re-read) and H10
  (atomics).
- The family-arena field removed from the stdlib records (chunk 15 phase 5, 2026-10-31).
- A region checker (`region_checker_core.silica`) under `strict region_check;`, with E2301, E2300 (a), E2302 and E2242
  as errors, with five trials. Copy-on-send and the `move(x)` marker came in chunk 15 phase 4 (2026-10-31).
- Bounds:
  - Run-time buffer bounds checks on every target since 2026-09-19, with the actor-failure outcome (Q9) and the
    E2313/E2314 literal checks.
  - E2318 is emitted and registered (2026-11-19), with trials `compare_regions_e2318`, `compare_refs_e2318` and
    `compare_ref_opt_none_e2318`.
  - A buffer parameter with a named length takes a buffer of any length, with a once-per-call check: `(:explicit,
    :buf_bounds)` in an actor, abort 71 in `main` (#121).
  - A literal length in a buffer type is a guarantee: `alloc_buf` with a run-time count bound to it is E2327,
    `alloc_buf_checked` compares once, E2328 covers a named-length type, and a differing literal is E2313 (#122).
- The write log: a young value written with `write_ref` into an older cell is kept rather than left dangling
  (2026-12-25; see chunk 14).

**Follow-up (does not hold the chunk open).**
- Make the `strict region_check;` errors (E2301, E2300, E2302) apply by default, not only under `strict`.
- Atomic references, hazard H10 and E2315 to E2317: see [chunk 6](#chunk-6).
- E2300 cases (b) and (c).
- Re-read hazard H8.
- Bring the specification text and the emitter and trial comments that still call region handles "move-only" (the text
  trials cite as §3.247) into line with the non-linear model.

**Done when.** The §12 safety properties are enforced at compile time or halted at run time, never silently, with trials
for the misuse each is meant to catch. Met: by the lifetime rules, the bounds checks and the write log. The standard
library and the compiler build and reach their fixed points under it.

**Documents.** [region_memory_safety_design.md](compiler/design_documents/region_memory_safety_design.md);
[region_memory_safety_todo.md](compiler/design_documents/Phase1_TODOs/region_memory_safety_todo.md); spec §12, §30,
§4.4.2, §7.4; [history](compiler/design_documents/roadmap_history.md#chunk-4).

<a id="chunk-5"></a>

### Chunk 5: Variants and advanced control

**Goal.** Variant types and variant patterns, behaviour switching by returning a different behaviour, and advanced
effects.

**Status (2026-11-14).** Partly delivered.

**Delivered.**
- Sum record and atom variants (`:none | { ... }`, 2026-10-02); trials `sum_atom_arm_before_record_arm` and
  `compile_defects_sum_*`.
- Effect declarations parse (`capability_effect_decl.silica`).
- Returning a different behaviour works.
- Not planned: the spec §4.2.5 constructor-with-type variants (no typed variant bindings was decided, 2026-10-02).

**Open work.**
- Spec §6.1.2 is not implemented.
- A dedicated trial for effect composition.

**Done when.** Each construct has trials.

**Documents.** Spec §4.2.5, §6.1.2, §6.3, §15; [history](compiler/design_documents/roadmap_history.md#chunk-5).

<a id="chunk-6"></a>

### Chunk 6: Atomic operations and synchronization guarantees

**Goal.** Atomic operations and synchronization guarantees audited against the specification and completed.

**Status (2026-12-25).** Partly done.

**Delivered.**
- Regions and cells in the `atomic` memory space, with trials: 47 trials with "atomic" in the name in
  `memory_region_addition` and 44 rejection trials in `error_enforcement_addition`.
- The `atomic` space is real on both boards, with a barrier on each atomic read and write (see
  [chunk 13](#chunk-13)).

**Open work.**
- The audit of every operation in specification §17 and §18 against a trial and a documented ordering.
- Compare-and-swap style operations; no trial exists.
- Atomic references and hazard H10.
- The static checks E2315 to E2317.

**Done when.** Every listed operation has a trial and a documented ordering.

**Documents.** Spec §17, §18; [history](compiler/design_documents/roadmap_history.md#chunk-6).

<a id="chunk-7"></a>

### Chunk 7: Extended numerics

**Goal.** Big integers, big floats, rationals, big rationals and sized integers, all as distinct explicit types with
no implicit widening.

A sized integer has a size the program declares. The types are `<instruction set>_<placement>_int[n]` and
`<instruction set>_<placement>_uint[n]`, where `n` is a compile-time constant number of bytes larger than 8, the
placement is `register_` or `ram_`, and the instruction set is `a64_`, `x64_`, `thumb2_` or `xtensa_` (for example
`a64_register_uint[32]` or `xtensa_ram_uint[32]`). Each chip's compiler accepts only its own instruction set's types,
and only the sizes that chip handles in one natural way, so one declaration lowers one way. Sized integers have no
operators: every operation is a named function. Values come in from literals and buffers, and leave through buffers and
printing. The full model is in specification §4.1.3.1.

**Status.** Not started (2026-12-28). Sized integers are designed (specification §4.1.3.1) and not implemented. No trial
for sized integers, big integers or rationals exists.

**Delivered.** Nothing.

**Open work.**
- Sized integers, as specification §4.1.3.1 describes them.
- Big integers.
- Big floats.
- Rationals.
- Big rationals.

**Decided (2026-12-28).** Detail is in specification §4.1.3.1.
- Values: from a literal or a buffer in, to a buffer or printing out. No conversions of any kind, including between
  `register_` and `ram_`.
- Constant time: the `down_on_overflow` forms, divide and remainder, buffer reads and writes, and printing are rejected
  in a `con_time_fn`. Every other operation, including the saturating forms, is constant time and legal there.
- Overflow: plain (wraps), saturating and down-on-overflow forms. Divide or remainder by zero takes the actor down in
  every form.
- Operations: add, subtract, multiply, signed negate, integral divide and remainder, the six comparisons, bitwise
  operations, shifts with a public count, buffer read and write, and hexadecimal and decimal printing.
- Spelling: no operators; named functions `<instruction set>_<placement>_<operation>_<int or uint>[n]`.
- Holding: `ram_` values in bindings, parameters, results, tuples, records, actor state and messages within one
  instruction set; `register_` values in bindings, parameters and results only, with no silent spill to memory. Neither
  in lists, atomic memory, `ref` or `buf`.
- Sizes: whole machine words above 8 bytes. `register_`: `a64_` 16, 24, 32; `x64_` 16; `thumb2_` 12; `xtensa_` 12.
  `ram_`: no upper limit.
- The x86-64 indicator is `x64_`.

**Not yet decided for sized integers.**
- Confirmation of the `register_` sizes against the emitters.
- The complete list of operation words.
- The error numbers.
- The form of literals larger than 64 bits.
- The reason an actor reports when a sized divide or remainder by zero takes it down. To be decided before
  implementation.
- The sign of the result of remainder for signed sized integers. To be decided before implementation.

**Decided against (2026-12-28).** A 128-bit integer type. Sized integers, whose size the program declares, take its
place.

**Done when.** Each numeric type has literals, arithmetic, comparison, reading from and writing to buffers, and
printing, with trials. There are no conversions between types and no implicit widening anywhere.

**Documents.** Spec §4.1.3.1; Phase 3 of the previous roadmap; [history](compiler/design_documents/roadmap_history.md#chunk-7).

<a id="chunk-8"></a>

### Chunk 8: Tooling and proof

**Goal.** Formal verification tooling, the IDE and developer-experience surface, and tighter emission. Cryptography is
not part of the Silica language (2026-11-14); it is planned as part of Project BEES.

**Status (2026-12-25).** Partly done. The Silica CLI, editor support and proof-symbol input are delivered, formal verification Part A is
under way, and the language items the BEES library asked for are delivered.

**Delivered.**
- As ordinary language and compiler features, not as cryptography in the language: bitwise operators on narrow integers
  and `xor_buf`, `inline_fn`, `random_bytes`, `con_time_fn`, `con_time_eq`, `con_time_lt`, `con_time_select`,
  `zeroize`, byte-order and bulk-buffer prims, and buffer views (#107 to #118).
- Code colouring (syntax highlighting) for VS Code and Vim in `editor_support/`.
- Input methods for the proof symbols in `proof_symbol_input/`.
- The Silica command-line tool (`silica` CLI), shipped in its own repository:
  [silica-cli](https://github.com/Silica-Language-and-Compiler/silica-cli).

**Under way.**
- Formal verification Part A (the compiler enforces the specification's existing rules): trial suites
  `formal_verification_products_addition`, `formal_verification_recursive_types_addition`,
  `formal_verification_regions_addition`, `formal_verification_state_release_addition` and their `_errors_` suites.
  `formal_verification_regions_open_errors_addition` is open. The last merges to main (#145, #146) made every reference
  stay with its region.
- Tighter emitted code is ongoing.

**Open work.**
- Finish Part A.
- Part B (propositions written by the programmer and proved by the compiler) is designed in
  [formal_verification_plan.md](compiler/design_documents/formal_verification_plan.md) and
  [how_to_write_code_with_proofs.md](compiler/design_documents/how_to_write_code_with_proofs.md), and not built.
- Tighter emission continues.

**Done when.** Each tool lands with its own trials or diagnostics.

**Documents.** Spec §29;
[formal verification](compiler/design_documents/silica-formal-verification-specification.md);
[history](compiler/design_documents/roadmap_history.md#chunk-8).

<a id="chunk-9"></a>

### Chunk 9: Networking through Fifi

**Goal.** Networking is not part of the language (spec §20.4). A program reaches the host's sockets, TCP and UDP through
Fifi (§26.3), like any other foreign library, inside guarded regions in dangerous actors. This chunk provides the Fifi
wrapper library for the host socket interface and its trials on the hosted paths. No TCP/IP stack is written.
Prerequisites: chunk 1 (one actor per connection needs growable stacks) and chunk 4's buffer bounds checks (every
received byte is untrusted).

**Status (2026-12-28).** Done. The wrapper library and its trials, including many connections and malformed input, are
delivered on the three hosted paths, and the chunk is closed (2026-12-28).

**Delivered.**
- The Fifi socket wrapper library: `compiler/stdlib/net/silica_sockets.c`, `dangerous_sockets.silica`,
  `dangerous_tcp_carrier.silica`, `dangerous_udp_carrier.silica` (2026-11-10 to 13).
- Loopback and listener trials: `transport_addition/app_transport_tcp_loopback_link`, `tcp_listener`,
  `udp_link_rules`, `ffi_addition/app_transport_tcp_loopback`.
- More in `trials/transport_addition`: `app_transport_tcp_peer_close`, `app_transport_tcp_close_after_end`,
  `app_transport_tcp_large_frame`, `app_transport_tcp_max_frame` (an oversized frame is rejected with `(:rejected,
  :too_large)`), `app_transport_tcp_both_sides`. `transport_etf_rejections` covers rejected encodings.
- Carriers and links: see [Transport and storage carriers](#transport-and-storage-carriers).
- Many-connection trials, for many sequential, concurrent and burst TCP connections:
  `transport_addition/app_transport_tcp_many_connections` and `app_transport_tcp_many_burst`.
- Malformed-input trials over TCP and UDP: `transport_addition/app_transport_tcp_malformed` and
  `app_transport_udp_malformed`.
- Datagram and recovery trials: `transport_datagram_modes`, `transport_datagram_recovery` and
  `transport_storage_recovery` in `trials/transport_addition`.
- The TCP listener's queue of unaccepted connections is the operating system's maximum.
- `wireframe@fresh` takes the carrier's boundaries and delivery. Unreliable datagram carriers have a non-segmenting
  mode (`:datagram_bare`).
- A rejection from `wireframe@unframe` returns a cleared state, and the receiver continues with the next frame.
- The `transport_addition`, `ffi_addition` and `stdin_addition` suites pass on the Mac, Linux AArch64 and Linux x86-64.

**Open work.** None.

**Done when.** Loopback echo-server, client and many-connection trials pass through the wrappers on the hosted paths,
and malformed-packet trials fail safely. All of this is met (2026-12-28).

**Documents.** Spec §20.4, §26.3, §15.4.13; [history](compiler/design_documents/roadmap_history.md#chunk-9).

<a id="chunk-10"></a>

### Chunk 10: Actor identity and lifecycle

**Goal.**
- A 64-bit actor identity (a 32-bit spawner position and a 32-bit child number), with equality and order on every actor
  reference type. Positions are stable across restarts, and numbering continues across them. `self()` and `actor_id`.
- Ways for actors to end: `stop_self`, `fail_self`, `kill_abnormal`, orderly shutdown by a supervisor, and removal of
  `:temporary` rows.
- Supervisor `:terminate_actor` and `:set_report_sink`, with exit reports cast to the report sink.
- An atom-keyed registry: `register`, `whereis`, `unregister`, removal when an actor ends, and names carried across
  restarts.
- A run-time calling-convention check for references whose convention the compiler cannot see.

**Status (2026-12-20).** Partly delivered. `panic`, `register`, `whereis`, `unregister` and the `shutdown` time limit
are not implemented.

**Delivered.**
- The 64-bit identity with equality, order and dead-reference behaviour. Spawner positions are numbered at run time.
- Sends to ended actors: `cast` and `cast_device` to an ended or unknown actor return `false` and the sender goes on.
  `call`, `call_with_timeout`, the registered casts (including `cast_registered`) and the legacy `send` raise
  `actor_not_found`. Trial `actors_addition/cast_to_ended_actor_returns_false` (PR #70). As recorded on 2026-11-18, it was
  run on Apple Silicon and the ESP32-S3 board. It passed on 2026-12-24 on the Mac, Linux AArch64 and Linux x86-64 and on
  the STM32 in QEMU; it passed on the ESP32-S3 boards on 2026-12-25 (see [Board compilers](#board-compilers)).
- The run-time calling-convention check, and the compile-time cast/call convention checks (E2237, E2238).
- Cascading shutdown: a supervisor stops its live children, last row first, before it ends; `:temporary` rows are
  removed.
- `register_failure_reporter` and the start-order check (E2236).
- `stop_self` and `fail_self` (`trials/actor_self_stop_addition`) and `:set_report_sink` with exit reports
  (`trials/supervisor_exit_reports_addition`) on all targets, including ESP32-S3 board runs.
- Failure reason tags: 0 `:normal`, 2 `:language_error`, 3 `:memory_fault`, 4 every `(:explicit, atom)` including
  `(:explicit, :killed)` (tag 1 is no longer written), 5 `:foreign_fault`. The failure banner has a readable `reason:`
  line above `reason_tag:` (`trials/failure_reason_line_addition`).
- Rejection of `remove_actor(self())` at compile time (E2241); trials
  `error_enforcement_addition/terminate_self_by_remove_actor` and `terminate_self_by_kill_abnormal`.
- Supervisor `:terminate_actor` on all five targets (2026-11-28; E2243 for an unknown literal operation).
- Watch limits: `set_actor_watch_limit`, callable only by the actor itself, its supervisor, or `main` for an unsupervised
  actor (2026-11-29 and 2026-12-01; `trials/watch_limit_addition`, `watch_limit_caller_addition`).
- `monitor` and `demonitor` (§15.4.8.6) on all five targets (`trials/monitors_addition`).
- `link` and `unlink` (§15.4.8.5) on all five targets (`trials/links_addition`, `monitor_values_addition`,
  `failure_reason_values_addition`).
- Monitors and links are stored per actor. Each actor holds its own half of every monitor and link in its own state
  area. Every cross-actor change is a runtime message handled at the other actor's dispatch boundary: no shared records,
  no global lock, no fixed table. A `:down` reaches a call-only watcher, `monitor_ref` compares with `==` and `!=`, and
  `case` over a `failure_reason` works.
- A child spec in the `start:` form is rejected (E2092 also requires `initial_state` and `behavior`), and every child a
  supervisor operation or cascade stops is reported to the FailureReporter once per death
  (`supervisor_operation_reports_addition`; #129).

**Open work.**
- `panic`.
- `register`, `whereis` and `unregister`. Names bind only at spawn today.
- Enforcement of the `shutdown` time limit.
- Exit-report ordering (found 2026-10-27): when an actor is killed abnormally and its supervisor chain ends, the root
  can exit before the `(:explicit, :killed)` banner is printed.
  `trials/actors_addition/actor_call_after_abnormal_kill_returns_death` shows it about 1 run in 5 on Linux AArch64 and
  never on the Mac. Exit reports for every ending path must reach the failure reporter before the root exits. Evidence:
  `compiler/design_documents/Phase2_notes.md` section 6.
- A related load-sensitive race (2026-10-27): under the full `ffi_addition` run on a 4-CPU Linux AArch64 host, the
  supervisor guarded-fault trials in `trials/ffi_addition/app_supervisor_dangerous_guarded_fault_trials` and
  `unguarded_null_deref_abort` intermittently fail their sorted output compare. The directory run alone passes 16 of
  16. To be fixed with the exit-report ordering, so these trials can be a reliable gate.
- Build-time numbering of spawner positions is still design only.

**Done when.** A stale reference never equals a live actor, and sending to one never reads freed memory. Every ending
path gives its documented `failure_reason`. A restarted named child is reachable by name under a new identity. Report
sinks see every exit in ingress order. All with trials.

**Documents.** Spec §4.5.1, §7.4, §15.1.2.3, §15.1.4, §15.4.8.3, §15.4.8.6, §15.4.10.5, §15.4.11.2, §15.4.12,
§15.4.13.4, §16.2.6.4, §20.3.1; [history](compiler/design_documents/roadmap_history.md#chunk-10).

<a id="chunk-11"></a>

### Chunk 11: Time, and the scheduling chunk 2 did not take

**Goal.** The monotonic and wall clocks, `send_after`, `cancel_timer`, `timer_ref` and `call_with_timeout`.
`priority_level` hints and fairness beyond what the carriers do, and the raw paths' per-core schedulers. The hosted
carrier model itself is chunk 2.

**Status (2026-12-25).** Done. Delivered on every target. The `call_with_timeout` trials passed on the Nucleo, and the
ESP32-S3 trials passed on the boards on 2026-12-25.

**Delivered.**
- `monotonic_time`, `current_time`, `send_after`, `cancel_timer`, `timer_ref` on all targets. Hosted: one timer service
  thread per process with a deadline heap, started by the first `send_after`. ESP32-S3: a deadline list drained by the
  per-core schedulers at their dispatch boundaries; the board's `current_time` is milliseconds since boot, not the Unix
  epoch. Trials: `trials/timers_addition` (14 trials, one measuring peak RSS) and four compile-time rejections in
  `error_enforcement_addition`.
- `call_with_timeout` on all five targets (2026-12-02, PR #96): `trials/call_with_timeout_addition` (7/7 on the Mac and
  Linux x86-64) and the `error_enforcement_addition/call_with_timeout_*` rejections. The Linux AArch64, ESP32-S3 and
  STM32 compilers build the suite with no unsupported prims.
- Priorities: `set_actor_priority` and the four policies on all targets; no level starves (`scheduler_policy_addition`).
- Raw schedulers: the ESP32-S3 per-core cooperative schedulers (see chunk 2) with a 1,000-actor board trial; the STM32
  raw port has `rt_actors.S`.

- `call_with_timeout_addition` ran 10 of its 19 trials on the real NUCLEO-L476RG on 2026-12-24 and 2026-12-25, and they
  passed; the other 9 are skipped there as too large for its heap. On the ESP32-S3 the trials not skipped on the board
  passed on 2026-12-25.

**Done when.** Timers fire no earlier than asked and never after cancellation. A timed-out call's late reply is
discarded. Priority hints change scheduling order without starving anyone. Raw paths run many actors per core. All with
trials.

**Documents.** Spec §15.1.2 (Actor Pinning Policy), §16.1.1.2, §22.10, §22.14, §23.1.1;
[history](compiler/design_documents/roadmap_history.md#chunk-11).

<a id="chunk-12"></a>

### Chunk 12: Foreign data: byte buffers and re-creation

**Goal.** `buf(L, Space, uint8, N)` across the Fifi boundary, and the `Recreatable` trait: a compiler-derived `recreate`
that checks declared limits and rebuilds a tainted value in a region the caller owns, so it may leave the handler that
received it. Libraries that root their own `dangerous_` exposure source. On raw paths, Fifi through the board pack's C
runtime. Prerequisite: chunk 4's buffer bounds checks.

**Status (2026-12-20).** Partly delivered (numbered 13 until 2026-12-25). `recreate` for composite values is open.

**Delivered.**
- FFI buffers (chunk 15 phase 7): `retains:` and pinned buffers; trials `ffi_addition/app_frame_buf_nonretaining_wrapper`
  and `app_retained_buf_keep_state_area`.
- Fifi on the ESP32-S3 board, in the actor's stack chain, with 30 FFI trials on the board. The STM32 port has `rt_ffi.S`.
- Scalar `recreate`, derived by `src/sir_generator/transport_derive.silica`, with E2406 from
  `src/ffi/ffi_taint_checker.silica`; the carriers in `compiler/stdlib` call it.
- Library-rooted `dangerous_exposure_source` directories (`module_checker_ffi.silica`, `ffi_link_manifest.silica`).
- A string or buf argument fills a raw foreign binding's pointer-plus-length pair anywhere in the argument list (FFI
  wrapper spec §6.1 to §6.2; #111).

**Open work.**
- `Recreatable` / `recreate` for composites: the limit checks and the rebuild. §7.7 is implemented for scalars only.

**Done when.** Byte buffers round-trip through a foreign call; every rejection atom of §7.7 has a trial; re-created
values pass the taint checks that raw foreign values fail.

**Documents.** [FFI wrapper spec](compiler/design_documents/silica_ffi_wrapper_specification.md) §6, §7.7, §14;
[porting_for_os_free_targets.md](compiler/design_documents/porting_for_os_free_targets.md) §9.1;
[history](compiler/design_documents/roadmap_history.md#chunk-13).

<a id="chunk-13"></a>

### Chunk 13: Chip features

**Goal.** The rest of each chip's capabilities. The memory spaces, MTE, PAC and system-register access are for raw
paths only: on hosted paths the memory spaces are a discipline without guaranteed attribute differentiation
(§12.1.1.0). The vector functions are for every path whose chip has a vector unit, hosted paths included. A feature the
chip lacks is recorded in the port notes as not applicable rather than left open. Prerequisite: peek and poke, which
define the `device` space.

Direct vector functions (decided 2026-12-26; the first slice is delivered, as the status below says). A program may call a chip's vector
instructions directly, through vector value types and functions that each stand for one instruction. The functions
differ from chip to chip, and that is expected: each function's name carries the indicator of its instruction set
(NEON, SSE2, AVX2, AVX-512, SVE, and the ESP32-S3's set). No function is lowered to scalar code. Using a function whose
instruction set the compiler's chip group does not have is a compile error raised by the emitter (E2220, through the
same pre-emit pass that rejects `peek` and `poke` on hosted paths). Which compiler accepts which instruction set is
set by its chip group (see [Chip groups](#chip-groups)). The names are `<set>_ram_<operation>_<lane type>x<lane count>` (`ram_`: the vector value lives in memory; `register_`: the work stays in the vector registers, in kernels, fused functions and whole-loop functions) with
the indicators `neon_`, `sse2_` and `pie_` (the ESP32-S3's Processor Instruction Extensions) for the first slice, for example
`neon_ram_add_int32x4` and `pie_ram_add_int16x8`; the vector types are `<set>_<lane type>x<lane count>`. Design:
[direct_vector_functions_design.md](compiler/design_documents/direct_vector_functions_design.md).

| Feature | Spec | What the path delivers |
| --- | --- | --- |
| Memory spaces: `region(L, Space)` with `normal`, `normal_writeback`, `normal_writethrough`, `normal_noncacheable`, `atomic` and `device` (§4.4). OS-free runtimes give each space its real attributes, on AArch64 through `MAIR_EL1` (§12.1.1.0, §12.1.1.1). | §4.4, §12.1.1 | Every space the chip can distinguish maps to the matching cache policy, shareability or device attribute; `device` is the peek-and-poke window. Spaces the chip cannot distinguish are documented as collapsed. |
| Chip-specific behaviours: feature detection and capability queries (§21.0), then whatever the chip has. On AArch64: SVE (§21.1), NEON (§21.2), MTE (§21.3), PAC (§21.4) and the system-register access of §21.0.2. On ESP32-S3: the Xtensa LX7 equivalents (vector and cache-control instructions), and none of the AArch64-only items. | §21 | Each raw path carries the §21 items its chip supports, with trials, and lists the rest as not applicable. Each hosted path carries the vector functions of its chip group's instruction sets, with trials, and rejects the rest. |

**Status (2026-12-25).** Partly done (numbered 14 until 2026-12-25). Memory spaces are delivered on both boards. Of the
§21 behaviours, feature detection exists and vector instructions are used by `fast_map` on the ESP32-S3 (see [chunk 3](#chunk-3)); the rest is
not started (checked in the code on 2026-12-25). `fast_map`, `fast_filter` and `fast_reduce` are lowered on the raw x86-64 UEFI path (proven in QEMU, 2026-12-27); its direct vector functions are still open, and the
Nucleo has no vector unit. Direct vector functions named by instruction set: the first slice (NEON, SSE2 and the ESP32-S3's
PIE), with the memory functions and the `register_` forms (kernel operations, fused functions, whole-loop functions), is delivered on Apple silicon and Linux ARM64 (NEON), Linux x86-64 (SSE2) and the ESP32-S3 (PIE); the other targets, UEFI and the Nucleo included, reject every one with E2220. They apply to hosted paths too.

**Delivered.**
- ESP32-S3: `normal`, `normal_writeback`, `normal_noncacheable` and `atomic`.
- NUCLEO-L476RG: `normal`, `normal_writeback` and `atomic`.
- Another space is an assembler error naming the board. Atomic reads and writes get a barrier (`memw` on the ESP32-S3,
  `dmb sy` on the Nucleo).
- Trials: `memory_space_esp32s3_addition`, `memory_space_nucleo_addition`.
- Vector instructions: on the ESP32-S3 they are used by `fast_map` and `fast_filter` for 8-, 16- and 32-bit integer elements
  ([chunk 3](#chunk-3)), which passes its trials on the physical ESP32-S3 boards (2026-12-25); the Nucleo's Cortex-M4 has no vector unit, so the item is not applicable there.
- Vector instructions on the raw x86-64 UEFI path: `fast_map`, `fast_filter` and `fast_reduce` are lowered with SSE2 ([chunk 3](#chunk-3)); the trials pass in QEMU (2026-12-27). Its direct vector functions are open (below).
- §21 feature detection through `get_core_capabilities`: real capability flags on the Mac and Linux, an empty list on the
  ESP32-S3.
- Direct vector functions, first slice (delivered 2026-12-27): vector types and functions named
  `<set>_ram_<operation>_<lane type>x<lane count>` (marker `ram_`: the vector is a value in memory), one function for one instruction, for NEON (`apple_silicon_mac`,
  `linux_aarch64`), SSE2 (`linux_x86_64`) and the ESP32-S3's PIE (`ESP32-S3_raw`): add, subtract, multiply, the bitwise
  operations, equal, greater, min, max, saturating add and subtract (NEON and SSE2), select (NEON), broadcast, insert and
  extract on integer lanes; `pie_ram_add` and `pie_ram_subtract` saturate. A function of an instruction set the compiler lacks is
  E2220 through the emitter (`STM32-L476RG_raw` and `x86_64-pc_uefi` reject all of them), and E2228, E2229 and E2234 cover
  vectors where they may not be, bad lane indexes and names the set has no instruction for. A vector may be bound,
  passed, returned and be a `case` result, and may be an element of a tuple or a field of a record, nested to any depth
  and so may be kept in actor state and sent in a message to another
  actor on the same machine; a vector in a message that can reach another machine is E2401 at the `encode` or `decode`
  call (a vector belongs to one instruction set), and `==` on a vector, or on a tuple or record holding one, is E2003;
  a vector as a list element, in a sum variant, in a function type or behind `ref` or `buf` stays E2228. Memory functions, for every lane type of each set: `<set>_load_buffer_<lanes>` and
  `<set>_store_buffer_<lanes>` on a buffer or a buffer view (bounds-checked: an out-of-range access ends the actor with
  `:buf_bounds`, and aborts in `main`), `<set>_load_list_<lanes>` and `<set>_drop_list_<lanes>` to walk a list a vector at
  a time (the lanes past the list's end are 0), and `<set>_to_list_<lanes>` to make a list from a buffer of results. A
  vector as a list element is refused by design: a list stores a tuple or record element as one pointer per element, so
  it would not be packed lanes (the packed form is a list of the lane type). Every vector function name carries one
  marker: `ram_` (the vector value is in memory) or `register_` (the work stays in the vector registers); a bare unmarked
  name is E2234. The `register_` forms: a whole-loop function over
  buffers, `<set>_register_map_buffer_<lanes>(out, src, n, f)` and `<set>_register_map2_buffer_<lanes>(out, a, b, n, f)`,
  which runs a kernel `f` (built only from `<set>_register_<operation>_<lanes>` kernel operations, constants and
  bindings, with values of the enclosing function given after the function) on every whole vector in the vector
  registers, with no call and no allocation in the loop, and returns the number of elements processed (the tail is
  left to the caller); in-place use, bounds and overlap rules; a kernel that does not follow the rules is E4059, and one
  that needs more registers than the set has (NEON 16, SSE2 8, PIE 7) is E2220; and the fused functions
  `<set>_register_<operation>_buffers_<lanes>(out, oi, a, ai, b, bi)` for one operation between buffers at chosen
  positions (all three ranges checked before anything is written). Trials written:
  `neon_vector_addition`, `sse2_vector_addition`, `pie_vector_addition`, `neon_vector_memory_addition`,
  `sse2_vector_memory_addition`, `pie_vector_memory_addition`, `neon_vector_register_addition`,
  `sse2_vector_register_addition`, `pie_vector_register_addition`, `neon_vector_aggregate_addition`, `sse2_vector_aggregate_addition`, `pie_vector_aggregate_addition` (with the pair twins in `vector_aggregate_pair_twin_addition`) and the vector rejection trials of
  `error_enforcement_addition` (including `<set>_vector_register_errors_trial`). Design: `compiler/design_documents/direct_vector_functions_design.md`; guide:
  `docs/direct-vector-functions.md`.

**Open work.**
- Direct vector functions, not yet implemented: AVX2 functions and 256-bit types (waits on the Linux x86-64 AVX2
  [chip-group](#chip-groups) compiler).
- Direct vector functions, not yet implemented: AVX-512 functions, 512-bit types and mask registers (waits on the AVX-512
  chip-group compiler).
- Direct vector functions, not yet implemented: SVE (waits on the Apple Silicon M4-and-later chip-group compiler).
- Direct vector functions, not yet implemented: the SSE2 functions on `x86_64-pc_uefi` (rejected with E2220 today).
- Direct vector functions, not yet implemented: floating-point lanes (`float32x4`, `float64x2`) on NEON and SSE2.
- Direct vector functions, not yet implemented: PIE unsigned lanes.
- Direct vector functions, not yet implemented: vector literals, a constructor from all lanes.
- Direct vector functions, not yet implemented: a tuple or record that holds a vector as the element type of a list or of
  another collection (E2228; the lanes stay in a `List[<lane>, mem(S)]`, loaded a vector at a time).
- Direct vector functions, not yet implemented: a vector behind `ref`, `ref?` or `buf` (E2228).
- Direct vector functions, not yet implemented: vectors in trait method signatures, in FFI signatures and in a
  Supervisor's state.
- Direct vector functions, not yet implemented: on the ESP32-S3, the aligned 128-bit load and store forms in the memory
  functions for a buffer or list position found to be 16-byte aligned (the memory functions move the data in units of
  the lane width today; the `register_` forms use the aligned access when their addresses are aligned).
- Direct vector functions, not yet implemented: the result of `to_list` in several memory blocks on the boards (one block
  today).
- Direct vector functions, not yet implemented: a list builder filled a vector at a time, and a function that maps a list
  through a function from vector to vector.
- Direct vector functions, not yet implemented: the memory functions on a buffer of the `atomic` or `device` space (E2003
  today).
- Direct vector functions, not yet implemented: a memory operand that is not a name with a declared type (bind it to a
  name first).
- Direct vector functions, not yet implemented: vector values held in vector registers outside kernels (a vector register
  class, vector arguments in registers; today each `ram_` value is a 16-byte block in the frame).
- Direct vector functions, not yet implemented: a reducing whole-loop function, `<set>_register_reduce_buffer_<lanes>`
  (designed; not a name today).
- Direct vector functions, not yet implemented: whole-loop functions over lists (the `register_` forms take buffers).
- Direct vector functions, not yet implemented: kernel operations that change the lane type (widening, narrowing).
- Direct vector functions, not yet implemented: further instructions (shifts, widening and narrowing, pairwise and
  across-lane adds, shuffles, table lookups, absolute value and negate, and others).
- Direct vector functions, not yet implemented: the startup check that stops a program on a chip lacking an instruction
  set its image uses (not needed for the three baseline sets; needed with the first chip-group compiler).
- MTE: not started. There is no tag instruction anywhere; the string helpers use software bounds checking in its place
  (§21.3).
- PAC: not started. There is no PAC instruction anywhere.
- System-register access: not offered to programs; the runtimes use system registers internally only.
- For each raw path, the §21 items listed as delivered with trials or as not applicable in its port notes.

**Done when.** Each raw path's port notes list every item as delivered with trials or as not applicable. Every path
with a vector unit, hosted or raw, has the vector functions of its instruction sets with trials, and each compiler
rejects the functions of the instruction sets its chip group lacks, with a trial.

**Documents.** Spec §4.4, §4.7, §12.1.1, §21;
[target_platform_packs_design.md](compiler/design_documents/target_platform_packs_design.md) §4.3 (chip groups);
[history](compiler/design_documents/roadmap_history.md#chunk-14).

<a id="chunk-14"></a>

### Chunk 14: Data structure redesign: the stack memory model

**Goal.** Redesign the ownership, copying and release of the standard data structures (about 21 families in
`compiler/stdlib/data_structures`), replacing the never-freed family-arena model. Release must be deterministic and
proven by the compiler.

**Status (2026-12-25).** Delivered on every target (numbered 15 until 2026-12-25). The write log is in on all five
targets. Full board runs of both boards were started on 2026-12-25.

**Delivered.**
- The design: [chunk15_stack_memory_design.md](compiler/design_documents/chunk15_stack_memory_design.md). Structures and
  all escaping values live on the actors' stacks, with the state at the stack base.
  - Each behaviour's use analysis proves the old state dead, and each update logs the nodes it replaced for release at
    dispatch end. Where that is unproven, the whole live state is copied at dispatch end and the compiler reports it (a
    note; strict mode makes it an error).
  - Strings are ordinary escaping values allocated at exact length in the current frame; literals stay in read-only
    data.
  - Lists are copied on send. Pending mailbox buffers at actor end are freed by one walk of the mailbox queue. A reply
    is copied straight into the blocked caller's stack, with no reply buffer.
  - A ref cell takes only values of at least its lifetime (a compile-time check). FFI buffers a foreign function keeps
    are declared in the wrapper and live in the dangerous actor's FFI arena until it ends.
  - A required spawn argument `state_policy(:keep_state_area | :shrink_after_compaction | :compact_on_request)` after
    `stack_policy(...)`, and a builtin `compact_state()`.
  - Failure reasons by cause: `:reservation_exceeded` (a lowered reservation outgrown), `:out_of_memory` (the default
    reservation or the board budget), `:state_too_large` (a child's initial state exceeds its reservation),
    `:stack_reserve_failed`.
- Phases 0 to 8 on the three hosted paths (2026-11-04), phase 9 on the ESP32-S3 (2026-11-07; board run 22,694 pass, 0
  fail), the NUCLEO-L476RG runtime moved to the same model (2026-11-18), and phase 10, fixed points on all three hosted
  paths (2026-11-15).
- The stdlib change-result reshaping (design §3.14) is done (chunk 15 plan phase 5c): change results are result sums, in
  179 updaters and their callers.
- 1,000 idle actors on the ESP32-S3 are covered by `stack_budget_board_addition/thousand_actors_at_rest`; a separate
  `state_chain_1000_actors` trial is not wanted.
- Clear on release: runtime-owned memory is zeroed on release as well as on claim on all five targets (#102, #103), and
  runtime frames and the foreign-call frame are cleared when released. Lowered reservations end with
  `:reservation_exceeded` on the boards (#106). Copy cost has trials (`copy_cost_addition`).
- The write log, on all five targets (2026-12-25;
  [write_ref_write_log.md](compiler/design_documents/write_ref_write_log.md)). It closes the decision 35 case: without
  `strict region_check;`, a young value written with `write_ref` into a cell of an older frame or an actor's state used
  to leave a dangling pointer. Each such write is now logged, and the caller's evacuation treats the logged cells as
  extra roots; what the caller does not copy is cleared on release. E2302 under `strict region_check;` is unchanged.
  The two hazard trials of `region_hazards_open_addition` (`write_ref_young_into_older_cell`,
  `write_ref_young_into_heap_shell_ref`) now pass in `trials/memory_region_addition`, with further `write_ref_log_*`
  trials, including eight board-sized `write_ref_log_board_*` trials. On 2026-12-25 the full trial tree passed 24,411
  trials with 0 failures on each of the Mac, pix and nix, and the hosted assembly goldens were refreshed from those
  runs. The 20 `write_ref*` trials not skipped on the board passed on a real ESP32-S3 on 2026-12-24.

- Full board runs of the write log on 2026-12-25: 12,588 passed and 4 failed on the STM32, 23,684 passed and 3 failed on
  the ESP32-S3. No failure is caused by the write log. It adds 48 bytes (0.1%) to 1,904 bytes (6.3%) of `.text` on the
  STM32, measured on four images. See [Board compilers](#board-compilers).

**Done when.** A written design replaces the family-arena model; the stdlib structures are rebuilt or adapted under it;
each rule has trials; fixed points hold. All met on the hosted paths and the ESP32-S3.

**Documents.** [chunk15_stack_memory_design.md](compiler/design_documents/chunk15_stack_memory_design.md) (status in
section 11); [data_structure_redesign_requirements.md](compiler/design_documents/data_structure_redesign_requirements.md)
(the standard: where other documents disagree, it wins);
[region_memory_safety_design.md](compiler/design_documents/region_memory_safety_design.md) §3.1, §3.13, §3.14, §15,
§18.7; [data_structure_designs/README.md](compiler/design_documents/Phase1_TODOs/data_structure_designs/README.md);
[history](compiler/design_documents/roadmap_history.md#chunk-15).

<a id="the-four-paths"></a>

### The target paths

| Path | Emitter | Rule |
| --- | --- | --- |
| Apple Silicon (macOS, AArch64) | `emitter/apple_silicon_mac/` | Leads. |
| Linux AArch64 | `emitter/linux_aarch64/` | Lock-step with Apple Silicon: fixed point *n* on Linux has exactly the behaviours of fixed point *n* on Apple Silicon. A chunk is not closed until Linux has caught up and both fixed points are re-established. Port notes: [linux_aarch64_port_checklist.md](compiler/design_documents/completed_plans/linux_aarch64_port_checklist.md). |
| Linux x86-64 (hosted) | `emitter/linux_x86_64/` | Lock-step with Linux AArch64, which it was copied from. Builds natively on its own machine (Ubuntu on x86-64, nix), has its own `.linux_x86_64.ascomp` goldens and its own fixed point. Plan: [porting_to_linux_x86_64_hosted.md](compiler/design_documents/porting_to_linux_x86_64_hosted.md). |
| ESP32-S3 (Xtensa LX7, OS-free) | `emitter/ESP32-S3_raw/` | Not in lock-step; no fixed point. Its first board release has the behaviours of Apple Silicon's first fixed point plus peek and poke. It then works through the chunks at its own pace, skipping hosted-only items. Port notes: [esp32s3_xtensa_port.md](compiler/design_documents/ports/esp32s3_xtensa_port.md), [porting_for_os_free_targets.md](compiler/design_documents/porting_for_os_free_targets.md). |
| STM32 NUCLEO-L476RG (Cortex-M4F, OS-free) | `STM32-L476RG_raw` | A raw path like the ESP32-S3. See [Later paths](#later-paths). |
| Raw x86-64 (PC, UEFI) | `x86_64-pc_uefi` | Ported 2026-12-21. A raw path that runs as a UEFI application in QEMU/KVM on a Linux host. A compiler for it is not yet published in `binaries/` (open). |

<a id="chip-groups"></a>

**Chip groups (decided 2026-12-05 and 2026-12-26; design only).** A hosted compiler serves one chip group: the chips
that share the instruction sets Silica uses. The three hosted paths above are the baseline groups: NEON on both AArch64
paths, SSE2 on Linux x86-64. A chip group with further instruction sets gets its own compiler, with its own name,
platform pack, goldens and fixed point, beside the baseline compiler and never in place of it. The planned ones:

| Chip group | Adds | Runs on | State |
| --- | --- | --- | --- |
| Linux x86-64, AVX2 | SSE4.2, AVX, AVX2, FMA | Chips with AVX2 (Intel from 2013, AMD from 2015). The Linux x86-64 build host has it. | Planned, not started. |
| Linux x86-64, AVX-512 | The AVX-512 core sets | Chips with AVX-512. Not a "this chip and later" group: Intel's desktop chips dropped it. The Linux x86-64 build host lacks it, so its trials need another machine. | Planned, not started; after AVX2, when something needs it. |
| Apple Silicon, M4 and later | SVE types, through SME streaming mode | M4 and later. The ordinary macOS compiler rejects them. | Planned, not started. |

A program checks at startup for the instruction sets its image uses and stops with abort 71 on a chip that lacks one;
the abort message names the missing instruction set.
The check is emitted only for what the image uses, so a program with no such function runs wherever the baseline
compiler's programs run. The rule, the open questions (compiler names, the AES, SHA and carry-less multiply functions)
and the reasoning are in
[target_platform_packs_design.md](compiler/design_documents/target_platform_packs_design.md) §4.3. The functions
themselves are [chunk 13](#chunk-13).

**ESP32-S3 peripherals (2026-11-18).** Peripheral drivers written in Silica are tracked in
[esp32s3_board_peripherals_plan.md](compiler/design_documents/esp32s3_board_peripherals_plan.md). Item G is done on the
board except two outcomes. An I2C0 master driver and an MMA8452Q accelerometer driver
(`device_lib/device_esp32s3_i2c0.silica`, `device_mma8452q.silica`, apps `silica_34` to `silica_37`, board-pack window
13) ran on the board on 2026-11-16, with readings and the `:nack` and `:stuck` outcomes. `:timeout` and
`:arbitration_lost` were not provoked and are logged there as not completed, as are the minibadge I2C and its GPIO
lines.

<a id="first-milestone-each-path"></a>

### Milestones and fixed points

- **First milestone on each path.** Apple Silicon, Linux AArch64 and Linux x86-64 each reached a first fixed point (FP1)
  with every trial suite green under the self-built compiler and `make fixpoint` passing. Reaching it retired the Rust
  bootstrap: nothing in the build is Rust any more. Linux x86-64 reached its first on 2026-09-19 (on nix). See the
  [self-host plan](compiler/design_documents/Phase1_TODOs/bootstrap_retirement_and_self_host_plan.md) (its opening
  section records that self-hosting is reached; the body is the 2026-09-08 plan, kept as history) and the
  [open defects](compiler/design_documents/HIGH_PRIORITY_compiler_defects_and_diagnostic_gaps_2026-09-08.md).
- **ESP32-S3 board release 1** is the same behaviours plus peek and poke, with the hosted-only pieces (console and file
  `device_io` syscalls, sysctl CPU topology, Fifi against OS libraries) replaced by board-pack equivalents. Reached
  2026-11-18: the whole trial tree ran green on the board on 2026-11-07 (22,694 pass), goldens were regenerated
  2026-11-12, and peek and poke were done on every path on 2026-11-18.
- **NUCLEO-L476RG board release 1:** reached; the date of the first full green run is not recorded here.
- **Latest fixed points:** 2026-11-15, on the post-chunk-15 sources: compilers 999910 (Mac), 999937 (Linux AArch64) and
  999945 (Linux x86-64), commits `bddbec327c` and `63645829fa`. Fixed points are made only on request; every compiler
  published since is a normal build.
- Fixed-point compilers committed on 2026-10-21 were removed from `binaries/` by #133 on 2026-12-18; they stay in git
  history.

### Peek and poke

Done on every path (2026-11-18).

- Every device has a programmer-supplied device description, an implementation of the built-in `DeviceDescription`
  trait listing its registers with offsets, widths and access modes.
- `map_device(device, base) -> device_window(R, D)` binds the device's registers at a board-legal address. It is a
  bind, not an allocation.
- `peek(window, :register)` and `poke(window, :register, value)` are the volatile device load and store. They name
  registers, not offsets. The width is stated at every access by a required `Register8` to `Register64` marker and
  checked against the description.
- Only a `spawn_device` worker in a `device_*` module may call them. `register_rwr` ordering follows the port table.
- The lexer through the SIR generator are shared, so the prims are in every compiler. The ESP32-S3 implements them. Each
  hosted emitter answers `unsupported_prim_reason` to the shared pre-emit pass, which reports E2220 naming the prim
  (`sir_target_verify.silica`; trial `error_enforcement_addition/device_hosted_rejection_trial` with Apple Silicon,
  Linux AArch64, Linux x86-64 and ESP32-S3 goldens; commit `146f34bf19`). The hosted paths re-established their fixed
  points on it on 2026-11-15, and nothing they already ran changed.

Details: [silica_device_actor_specification.md §4.7–§4.9, §10](compiler/design_documents/silica_device_actor_specification.md)
and [porting_for_os_free_targets.md §5](compiler/design_documents/porting_for_os_free_targets.md);
[history](compiler/design_documents/roadmap_history.md#peek-and-poke).

<a id="overflow-arithmetic"></a>

### Overflow arithmetic

Done on every target (2026-12-27). Not a chunk: it is delivered work, recorded here like peek and poke.

`+`, `-` and `*` wrap at the width of the type. Two families of built-in functions give a program the other two answers
when a result does not fit, for overflow and for underflow alike (`subtract_uint8(0, 1)` is underflow):

- `saturating_<op>_<T>`: the result stops at the type's lowest or highest value instead of wrapping.
- `down_on_overflow_<op>_<T>`: the running actor is taken down with `(:explicit, :arithmetic_overflow)`, so its
  supervisor can restart it. In `main` the process aborts with exit status 71.

Both exist for each of the eight integer types, `int8` to `int64` and `uint8` to `uint64`. `<op>` is `add`, `subtract`
or `multiply`, and `negate` for the signed types only (56 built-ins in each family, as the specification counts them). Neither needs an
effect. Neither may be called in a function passed to `fast_map`, `fast_filter` or `fast_reduce` (E4059) or in a
`con_time_fn` (E4058); `map`, `filter` and `reduce` take them.

- Trials: `trials/saturating_arithmetic_addition`, `trials/down_on_overflow_arithmetic_addition`, and the rejections in
  `overflow_arithmetic_errors_trial` in `trials/error_enforcement_addition`. The specification records them as passing on
  Apple Silicon, Linux AArch64, Linux x86-64, the UEFI target (in QEMU), the ESP32-S3 and the Nucleo.

Details: [specification §7.3.3](compiler/design_documents/silica-specification.md);
[Learn Silica](docs/learn-silica.md) and [design principles](docs/design-principles.md).

### Releases and CI

State as of 2026-12-20, main at v0.1.7.

- Releases are automatic. The Compiler workflow builds all five targets on every push to main that touches
  `compiler/`, `trials/` or `binaries/`, and publishes a semantic-version release with its compilers, a bill of
  materials and a CBOM (#120; v0.1.0 on 2026-12-14 to v0.1.7 on 2026-12-20).
- `binaries/` holds only the compilers in use: the link targets, the seeds, `silica-gen1` and `silica-gen2`.
  `binaries/prune_compilers.bash` prunes on every publish (#133).
- On macOS and both Linux paths the build compiler defaults to the latest built compiler, not the fixed-point seed
  (#130, #134).
- CI runs the trials on the three hosted targets and on the Nucleo (in QEMU). It builds the ESP32-S3 cross compiler but
  runs no ESP32-S3 trials (#131): the Espressif QEMU does not support a CPU behaviour the runtime uses. CI does not
  compare `.ascomp` goldens.
- Language and runtime additions since 2026-12-05: `program_args()` (§5.4.1, E2244, #114); a buffer parameter with a
  named length that takes a buffer of any length, and `alloc_buf_checked` (E2327, E2328, #121, #122); the bitwise,
  constant-time, byte-order, bulk-buffer and buffer-view additions (#107 to #118, #120); E2021 for ambiguous float widths
  (#127); rejection of `start:` child specs (E2092, #129); a hosted list prepend across stack chunks (#138); Linux
  dangerous-actor threads sized for static TLS (#136).

Open work:
- The 64 KB `__thread` buffers of `silica_console.c` and `silica_sockets.c` are to become lazy heap buffers (from #136).
- The specification (§15.4.13.5), [actor_memory_budget_plan.md](compiler/design_documents/actor_memory_budget_plan.md)
  and [porting_to_linux_x86_64_hosted.md](compiler/design_documents/porting_to_linux_x86_64_hosted.md) do not yet
  describe the dangerous-actor thread sizing.
- The hosted assembly goldens of all three hosted paths were refreshed on 2026-12-24 from full trial runs (24,411
  passed, 0 failed on each); the stale Linux `.ascomp` goldens of 2026-12-20 are closed.

<a id="board-compilers"></a>

### Board compilers

- `binaries/silica-compiler-ESP32-S3_raw` links `silica-999874-ESP32_S3_raw-macos-applesilicon`, and
  `binaries/silica-compiler-STM32-L476RG_raw` links `silica-999874-STM32_L476RG_raw-macos-applesilicon` (2026-12-25,
  branch `write-ref-young-escape`). The previous links, `silica-999921-ESP32_S3_raw-macos-applesilicon` and
  `silica-999952-STM32_L476RG_raw-macos-applesilicon`, were pruned; earlier numbered board compilers were removed by #133.
  All of these postdate `1fb0357e30`.
- The full board runs of PR #93 (2026-12-02) and PR #111 (2026-12-09) had no failures.
- CI builds the ESP32-S3 cross compiler but runs no ESP32-S3 trials (#131), so ESP32-S3 trials run locally on the
  boards. Board runs are done by hand.
- Full board runs, 2026-12-24 to 2026-12-25, with these compilers and the write log:
  - STM32-L476RG_raw, full trial tree, on a mixed pool (QEMU for emulator-capable suites; the real NUCLEO-L476RG for the
    hardware-only suites and for reruns of QEMU failures): 12,588 passed, 4 failed. Six trials that failed in QEMU (one
    in `buffer_view_addition`, five `random_bytes_*` in `entropy_addition`) passed on the Nucleo, so they are emulator
    differences, not failures.
  - ESP32-S3_raw, full trial tree on the real boards: 23,684 passed, 3 failed. 155 suites ran; 58 are skipped by the
    target's skip list. One of the two boards dropped its serial link twice, so most of the tree ran on one board.
  - No failure is caused by the write log; each was reproduced with the previous published cross compilers, which fail
    the same way.
  - Open, both boards: the apps `ffi_addition/app_dangerous_tls_small`, `_medium` and `_large` do not compile on a board
    target (E1009 unknown module in use: `Supervisor`). The board trial harness (`trials/targets/board_suite.sh`) does
    not stage the `Supervisor` module for an app whose Makefile only sets `APP_USES_SUPERVISOR`. The apps pass on the
    three hosted paths.
  - Open, STM32 only: `compile_defects_trait_typed_record_call_x8_addition/defect_trait_typed_record_call_x8` does not
    link. Its image is about 34 KiB larger than the Nucleo's 96 KiB SRAM1 allows with the required 16 KiB heap (it links
    the `wbt_map` library); the write log adds 928 bytes (0.87%) to it. It needs a board-sized form or a skip line with
    the measured reason.
  - Code size cost of the write log on the STM32, measured on four images: +48 bytes (0.1%) to +1,904 bytes (6.3%) of
    `.text`; the largest is a small program written to exercise the write log.
  - Board assembly goldens were regenerated from these runs: `st_nucleo` 11,840 changed and 693 new; `esp32_s3` 11,834
    changed and 493 new. Goldens of trials that are skipped or did not pass on the board were left as they were (122 and
    238).

### Transport and storage carriers

Transport is not a chunk of its own. Its design and status live in
[transport_serialization_design.md](compiler/design_documents/transport_serialization_design.md),
[transport_links_design.md](compiler/design_documents/transport_links_design.md) and
[transport_hosted_status.md](compiler/design_documents/transport_hosted_status.md). State as of 2026-12-20:

- Hosted `(:tcp)`, `(:udp)` and `(:serial)` carriers end themselves (`stop_self`) on `:close`, on a peer's close and on a
  fault. A write to a gone peer no longer raises SIGPIPE. A dial address carries a required connect timeout (design
  §6.2). IPv6 tcp bind and dial forms exist; E2418 judges IPv6 listen literals (#77).
- Storage carriers (design §6.8): the `(:store)` kind with `(:memory, capacity, retention)` and, on hosted targets,
  `(:backing, "<name>.sildat", capacity, retention)`. Phases S0 and S1 are verified on Apple Silicon
  (`transport_addition/app_transport_store_memory`, `app_transport_store_backing`, and the `store_*` trials in
  `error_enforcement_addition`). Phase S2 (Linux) is verified by the full hosted trial runs of 2026-11-13, not by a
  separate S2 gate run. Store carriers end only on `:close`.
- A `cast` to an ended carrier returns `false`.
- Standard input is a dangerous carrier on the `(:stdin)` link
  ([stdin_carrier_design.md](compiler/design_documents/stdin_carrier_design.md), #75).
- `(:ble_gatt)` is a carrier on macOS (CoreBluetooth), the ESP32-S3 (NimBLE) and Linux AArch64 (BlueZ; #87, #94). Linux
  x86-64 provides none. The ESP32-S3 also has a `(:tcp)` carrier over lwIP and a two-radio image on route R1
  ([transport_ble_plan.md](compiler/design_documents/transport_ble_plan.md) stage 12).
- Three transit examples run supervised over ETF and `(:tcp)` (#85). The mutual-TLS example
  `examples/transport_pairs/ethernet_direct_mtls/` is an example, not language TLS.

Open work:
- Phase S3, a board storage medium, is not built.
- The boards have no `(:stdin)`; this is an open decision.
- `transport_addition/dangerous_tcp_carrier_end_memory` passed in the 2026-12-24 Mac full run, so the 2026-11-18 Mac
  failure no longer stands. The board runs of 2026-12-25 had no transport failures (see
  [Board compilers](#board-compilers)).

### Later paths

A new emitter's first milestone has the behaviours of the analogous existing milestone, not Apple Silicon's. A hosted
Linux path starts from Linux AArch64 (as Linux x86-64 did). A bare-metal path starts from the nearest bare-metal one:
bare-metal AArch64 takes the current ESP32-S3 board release, peek and poke included. From there it works through the
chunks.

Order of attention (updated 2026-11-14):
- **STM32-L476RG_raw** (Cortex-M4F, an MCU class): delivered. Emitter `e2fabdd3ef`, base trials green, first compiler
  linked 2026-11-14 (`0fbc1f4c21`). #127 made the whole Nucleo trial set pass on the board. A native Thumb-2 emitter,
  linked only into the STM32 cross compiler, is replacing the virtual-register path function by function; slices 1, 2
  and 4 were built and run on the physical Nucleo from 2026-12-12 to 2026-12-14
  ([native_board_emitter.md](compiler/design_documents/ports/native_board_emitter.md)). The current link is under
  [Board compilers](#board-compilers).
- **Chip-group compilers** (Linux x86-64 AVX2, then AVX-512; Apple Silicon M4 and later): planned, not started. Each
  starts from its baseline path's current fixed point and adds only its instruction sets
  (see [Chip groups](#chip-groups)).
- **RP2350_raw**: started, a README only, no emitter.
- **Bare-metal AArch64**: planned, not started (no emitter), and no longer "next". A new OS-free emitter. Its first
  board pack is QEMU's `virt` board, followed by real AArch64 boards as further packs over the same `aarch64` ISA layer
  ([target_platform_packs_design.md](compiler/design_documents/target_platform_packs_design.md), whose `pc_uefi` pack for raw
  x86-64 PCs is ported, see [The target paths](#the-four-paths)). Its first board release has the behaviours of the ESP32-S3's current board release.
  Chunk 2 then brings actor pinning, chunk 13 the AArch64 chip features (memory spaces through `MAIR_EL1`; SVE, NEON,
  MTE and PAC where the core has them), and chunk 12 Fifi through the board pack's C runtime. Project BEES lists raw
  AArch64 as a 1.0 platform. Bring-up order and image format:
  [porting_for_os_free_targets.md](compiler/design_documents/porting_for_os_free_targets.md) §8 and §11.
- **RISC-V** after that.
- **Windows** later; no Windows path exists.

### Runtime (Track 2)

Fifi, calling C and C-ABI libraries, is in production on the hosted paths
([designing apps with foreign functions](compiler/tutorials_and_howtos/designing_apps_with_foreign_functions.md)).
Calls from other languages into Silica are not planned.
