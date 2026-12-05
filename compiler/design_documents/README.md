<h1 align="left">
  <img src="../../../silica_icon_tiny.png" alt="" width="40" height="40" style="vertical-align: middle; margin-right: 0.35em;" />
  Silica compiler — design documents
</h1>

These files are **working documents**: specifications, plans, and design notes for the Silica language and the self-hosted compiler. They are **revised as the implementation evolves**; where they disagree with each other or with the code, treat the situation as “docs catching up” unless a document explicitly marks itself as normative for a given area.

Use the entries below for **quick navigation**. Each item links to a file in this directory, followed by a short summary of what it contains.

---

## [APPLICATION_IS_ONE_COMPILATION_UNIT.md](./APPLICATION_IS_ONE_COMPILATION_UNIT.md)

**Read this before designing anything.** A Silica application, libraries included, is one compilation unit, with one atom table and whole-program checks. Today's one-unit-per-file build (`silica.config`, process-per-unit reclaim, `.iface` files) is a work-around for compiler memory; nothing may be designed around it.

---

## [HIGH_PRIORITY_compiler_defects_and_diagnostic_gaps_2026-09-08.md](./HIGH_PRIORITY_compiler_defects_and_diagnostic_gaps_2026-09-08.md)

**Record of the high-priority defect list** found while generating the `train_*` trial pairs: silent miscompilations (second float parameter lost, returned closure loses its capture, record actor state faults, tuple-after-scalar parameter clobber, provided trait methods unresolved after the exit-75 restart) and the mistakes the compiler accepted without a diagnostic. Each item has a minimal reproduction. As of 2026-10-16 every item is fixed and pinned by an installed `train_defect_*` trial except A2 closure environments (a returned capturing function literal is rejected with E1067; the closure representation is not implemented). The document has a per-item status table.

---

## [HIGH_PRIORITY_compiler_defects_addendum_2026-09-09.md](./HIGH_PRIORITY_compiler_defects_addendum_2026-09-09.md)

**Addendum to the defect list**: a parenthesised right operand reads the left operand's value in place of the first parameter (`20 + (x + 1)` returns 41 for x = 5), and `float32` comparisons with compound expressions on both sides compare the wrong registers. Both with probe tables; both fixed and pinned by `train_defect_a7_*` and `train_defect_a8_*` (status note at its top).

---

## [compiler_defects_resolution_plan.md](./compiler_defects_resolution_plan.md)

**Plan for resolving the defect list** (phases for operand staging, provided-method overloads across the exit-75 restart, returned closures, actor codegen, large units, and the diagnostic gaps). Executed; its implementation status says what remains (closure environments, the misleading-message wordings).

---

## [compiler_defects_execution_status_2026-09-10.md](./compiler_defects_execution_status_2026-09-10.md)

**Execution record of the 2026-09-10 scratch run** of the resolution plan: causes found and changes made per item, validation numbers, and the facts learned. Accepted into the repository; the open list it ends with is superseded by the status note at its top.

---

## [silica-specification.md](./silica-specification.md)

**Authoritative Silica language specification** (large document): syntax, types, effects, regions, actors, diagnostics, compiler interface, and normative semantics for the language as currently defined.

---

## [silica-specification-additional.md](./silica-specification-additional.md)

**Extra compile-time rules** that reject anti-patterns (dead bindings, duplicate computation, loop invariants, redundant algebra, etc.) and records the **actor execution contract** (runtime loop vs. user behavior) for tooling. Only the dead-binding rule exists today (`E1055`); the rest is intent, marked in its status table.

---

## [execution-environments-hosted-vs-bare-metal.md](./execution-environments-hosted-vs-bare-metal.md)

**Reader-oriented overview** of how **OS-hosted** processes vs **OS-free** / bare-metal targets affect **memory `Space` guarantees** and **actor core placement**, with pointers to normative spec sections and related plans.

---

## [porting_to_linux_x86_64_hosted.md](./porting_to_linux_x86_64_hosted.md)

**Porting plan** for the **Linux x86_64 hosted** target (Debian-family x86-64 hosts, DigitalOcean droplets), revised 2026-09-18: the backend was copied from `linux_aarch64` into `src/emitter/linux_x86_64/`, the Mac compiled and the x86-64 machine ran until the cross hand-off produced the first native selfhost, then fixpoint. Executed through the first fixed point (2026-09-19); the document records the port and its later status. The register and frame model (System V, five callee-saved registers, fixed `rbp` frame) is in `src/emitter/linux_x86_64/regs/README.md`.

---

## [porting_for_os_free_targets.md](./porting_for_os_free_targets.md)

**Porting plan** for **OS-free / raw-metal** boards: what “complete” means, present vs missing (including MMIO map and volatile load/store), device registers vs CPU GPRs vs system registers, board-pack contract, and phased bring-up. How targets are layered and created is now in [target_platform_packs_design.md](./target_platform_packs_design.md), which wins where the two differ.

---

## [target_platform_packs_design.md](./target_platform_packs_design.md)

**Single source of truth for how compiler targets are layered and how new ones are created** (design, 2026-12-05, not implemented). Every target, hosted or raw, is two layers: an **ISA layer** (code generation and runtime, once per instruction set) and a **platform pack** (an OS pack for hosted targets, a board pack for raw ones, same interface). Chip tuning is detected at startup on hosted targets; a chip that adds behaviours Silica uses begins a chip group with its own compiler and pack (amended 2026-12-05: the M4 compiler and pack, for M4 and later, provide the SVE types through SME). On raw targets chips are tables, shared chip modules and feature flags; one `pc_uefi` pack covers raw x86-64 PCs (a Ryzen with no OS). Built for AI creation: a reviewed target sheet, slots gated by conformance trials, facts generated from vendor files, coupling enforced by the build, emulator first. Starts with the measured case (mac vs linux AArch64 differ by 13,102 lines); the supported compilers are to become the reference packs, converted one target at a time under a byte-identical assembly gate (decided 2026-12-05); ends with that conversion plan, open decisions, the slot checklist and the target sheet template.

---

## [ports/esp32s3_port_status.md](./ports/esp32s3_port_status.md)

**ESP32-S3 port status** (native Xtensa, bare metal): the behaviours verified on the board (apps and trial suites, with dates), the behaviours that differ from Apple Silicon (console, exit statuses, faults, stacks, heap, numerics, printing), what the emitter refuses (`.error`), and the gaps ordered for the next addition. Status 2026-11-18: the actor runtime and peek and poke are delivered and the whole tree has been run on the board (22,694 pass, 0 fail, 19 skipped, `029447ad31`), so the gap list is shorter than its 2026-10-16 order suggests; its own status notes say which rows remain.

---

## [completed_plans/linux_aarch64_port_checklist.md](./completed_plans/linux_aarch64_port_checklist.md)

**Hosted port checklist** (now the record of how the port was made; it self-hosts and has fixed points) for **64-bit Raspberry Pi OS / Debian AArch64**: emit-target naming, the Darwin-ism inventory (syscall convention, `X8` hazard, symbol decoration, relocation syntax, sections, entry point and stack), the per-target golden-file split, Pi bootstrap steps, and verification gates through self-host.

---

## [completed_plans/](./completed_plans/)

Plans whose steps are all done, completed or superseded, kept as the record. Currently: [Phase4_prep.md](./completed_plans/Phase4_prep.md) (chunk 15 phase 4 preparation, superseded by Phase4_notes.md; phase 4 closed on the Mac tree 2026-10-31) and [linux_aarch64_port_checklist.md](./completed_plans/linux_aarch64_port_checklist.md) (done through G7).

---

## Plan parts split from design files (2026-11-15)

Each design file keeps its design; the work sequencing moved to a `_plan.md` file beside it (each still has a status line saying open work remains, so none is in completed_plans yet; status 2026-11-18: chunk 15 phase 10, the last phase of its plan, is done, 2026-11-15): [actor_growable_stack_plan.md](./actor_growable_stack_plan.md) (design section 11), [chunk15_stack_memory_plan.md](./chunk15_stack_memory_plan.md) (section 11), [direct_machine_object_emitter_plan.md](./direct_machine_object_emitter_plan.md) (section 13) and [region_memory_safety_plan.md](./region_memory_safety_plan.md) (sections 13 and 16).

---

## [actor_growable_stack_design.md](./actor_growable_stack_design.md)

Actor memory architecture: **growable per-actor stacks**, lazy page migration, isolation vs. the older per-actor heap sketch, NUMA-oriented behavior, and cleanup on actor termination.

---

## [Phase1_TODOs/actor_stack_growth_plan.md](./Phase1_TODOs/actor_stack_growth_plan.md)

**Actor stack growth plan** (ROADMAP chunk 1): segmented per-actor stacks managed by the runtime, with the insertion points in the emitters and runtimes. The earlier `actor_implementation_plan.md` was removed; actor status lives in the specification and the port status documents.

---

## [silica_actor_capabilities_specification.md](./silica_actor_capabilities_specification.md)

Draft extension for **mode- and protocol-typed actor capabilities**: `actor_ref call`, `actor_ref cast`, `dangerous_actor_ref cast`, protocol ordering, capability splitting, and how Silica's existing call-only/cast-only actors become reference-level authority.

---

## Supervision

The supervision roadmap document (`supervisors_implementation_development_plan.md`) was removed; supervision is specified in [silica-specification.md](./silica-specification.md) §15.4 (`Supervisor` trait, `supervisor_ref`, `spawn_registered_supervisor`, `call_supervisor`, runtime-owned child tables, restart strategies, `FailureReporter`, `link` / `monitor`) and taught in `../tutorials_and_howtos/supervisors_and_failure_reporter_tutorial.md`.

---

## [actor_spawn_core_affinity_os_semantics.md](./actor_spawn_core_affinity_os_semantics.md)

**OS semantics** for **`spawn`** with a **single core id** (`uint64`): how macOS, Linux, FreeBSD, Solaris/illumos, and Windows interpret affinity vs. hints, carrier threads vs. actors, and pointers to topology and emitter plans.

---

## [Phase1_TODOs/cpu_topology_implementation_plan.md](./Phase1_TODOs/cpu_topology_implementation_plan.md)

Apple Silicon + macOS **CPU topology implementation record**: sysctl-backed `get_cpu_topology`, `get_core_capabilities`, core lists, cache/NUMA layout caveats, and remaining portability/frequency-reporting work. Status 2026-11-18: phases D to F are done and phase H has its binary trials; what is left is the `INTEGRATE_PENDING` decision and the `frequency_mhz` follow-up.

---

## [atom_actor_registry_direct_index_design.md](./atom_actor_registry_direct_index_design.md)

**O(1) registry** mapping atom intern ids to **`actor_ref`**: contiguous **`0…N−1`** ids, contiguous slot buffer keyed by id, region-backed growth; contrast **`List`** scan, trees, no surface **`Map`**.

---

## [runtime_failure_reporting.md](./runtime_failure_reporting.md)

**Runtime failure reporting**, implemented 2026-09-19 on every target: one report format for a fault (exit 70) and an abort (exit 71), per-site abort entries, the banners, and what the supervisor and `FailureReporter` receive. Replaces the earlier BEAM-like crash-containment notes, which were removed.

---

## [brokered_ipc_isolation_architecture.md](./brokered_ipc_isolation_architecture.md)

**Process isolation** for using unsafe native libraries: safe application, **broker**, and untrusted worker; separate IPC channels, validation, no in-process FFI to the worker, policy and recovery.

---

## [crypto-proposal-introduction.md](./crypto-proposal-introduction.md)

High-level introduction to **language-level cryptographic guardrails**: secret vs. public labels, constant-time comparisons, control-flow and indexing rules, protected buffers, and `proc[secret]`-style constraints.

---

## [tls_quantum_safe_future.md](./tls_quantum_safe_future.md)

**Future development** (not implemented): first-class **TLS 1.3** with a **hybrid ML-KEM** default, one supervised `spawn_dangerous` actor per connection, Fifi taint/`external_danger` rules, and no application-visible engine types.

---

## [direct_machine_object_emitter_future.md](./direct_machine_object_emitter_future.md)

**Future compiler development** (not implemented; the four backends still emit assembly text): replacing assembly-text steps with Silica-owned **chip instruction encoders** and **object writers** for AArch64, x86-64, ESP32-S3 / Xtensa, and later documented targets, while keeping hardware behavior explicit in compiler data.

---

## [list_implementation_design.md](./list_implementation_design.md)

How **immutable, Erlang-style lists** are represented and lowered in the compiler: chunks, handles, early desugaring, and integration with memory spaces—implementation detail that refines the language spec where noted. Its implementation status records the shipped layout (24-byte handles, copy-on-write prepend, boxed elements) and that `map` / `filter` / `reduce` are not implemented.

---

## [Phase1_TODOs/list_map_filter_reduce_and_hardening_todo.md](./Phase1_TODOs/list_map_filter_reduce_and_hardening_todo.md)

**Remaining TODOs** for the list pipeline after core representation, literals, and list patterns: `map` / `filter` / `reduce` (not started), explicit non-primitive element coverage (partly covered), Collectable/region-authority checks, and final spec-alignment cleanup.

---

## [list_chunk_vector_alignment_todo.md](./list_chunk_vector_alignment_todo.md)

**Open work** (nothing done) for making list **chunk data** sizing and codegen **follow target SIMD width** (**§4.5** bridge from design **§2/§4.1** to the current fixed **16-byte** minimum in **`prims_list.silica`**).

---

## [Phase1_TODOs/data_structure_to_algorithms.md](./Phase1_TODOs/data_structure_to_algorithms.md)

**Locked algorithm authority** for standard collections: Adams weight-balanced trees, WBT live graphs + CSR freeze, Brodal–Okasaki heaps, Okasaki skew binary random-access lists. All other design docs defer here for insert/delete algorithms and persistence.

## [Phase1_TODOs/data_structures_as_traits.md](./Phase1_TODOs/data_structures_as_traits.md)

**Trait API specification (status 2026-11-18: the trait modules are implemented in `compiler/stdlib/data_structures/`, see `data_structure_designs/README.md` for the exceptions):** maps each trait module to WBT / WBT-graph / Brodal–Okasaki / random-access-list backends per `data_structure_to_algorithms.md`. Constructor function records, `provided` + `fold` surfaces, comparator contracts, views/adapters.

## [graph_representation_design.md](./graph_representation_design.md)

Graph families for code generation: **WBT live graphs** (vertex WBT + inner neighbor WBT set/map), **CSR snapshots** (freeze from live graph), **dense matrix** (random-access list). Dense bitset graphs are **out of scope**.

## [Phase1_TODOs/standard_data_structures_implementation_plan.md](./Phase1_TODOs/standard_data_structures_implementation_plan.md)

Step-by-step implementation plan for standard generated data structures. Defers to `data_structure_to_algorithms.md` for algorithms and to the representation design documents for Silica shapes and naming.

---

## [balanced_tree_and_heap_design.md](./balanced_tree_and_heap_design.md)

**WBT** ordered trees and **Brodal–Okasaki** heaps: inline shapes, path-copying immutability, trait wiring, module naming (`wbt_set`, `wbt_map`, `brodal_okasaki_*`), generator requirements.

---

## [btree_set_design.md](./btree_set_design.md)

Ordered **set and map** design (Adams WBT only): operations, bulk `from_sorted`, validation, and generator exports. Filename retained for navigation; content is WBT, not B-tree.

---

## [parser_design.md](./parser_design.md)

Silica **parser architecture** based on **constraint propagation** (not classic LL/LR/PEG): roles on tokens, local constraints, one file per capability, and how the design stays modular as features grow. Implemented in `src/parser/`; its status notes record where the shipped layout differs.

---

## [recursion_implementation.md](./recursion_implementation.md)

Design for **general recursion**: explicit frame stacks, tail and preemption (**fuel** / reductions), defunctionalized continuations, and tradeoffs vs. naive CPS. Mostly not implemented (recursion runs on the native actor stack; native tail calls exist; no fuel); the status note says what the compiler does.

---

## [recursive_tuple_specification.md](./recursive_tuple_specification.md)

**Recursive tuple types** (implemented): `rec`, `:none`, region-backed recursive slots, typing with occurs-check, construction/decomposition, and ties to formal verification (recursive products).

---

## [Phase1_TODOs/region_memory_safety_todo.md](./Phase1_TODOs/region_memory_safety_todo.md)

**Implementation gaps** for the region memory model vs. the full specification: lifetime analysis phases, what is already implemented in the compiler, and what remains for sound region safety.

---

## [silica-compiler-code-organization.md](./silica-compiler-code-organization.md)

**Directory and file layout** of the Silica-in-Silica compiler (`compiler/src`): driver, lexer, parser, module/type/trait/effect/FFI checkers, SIR generator, per-target emitters, naming conventions, and how to add a feature without churn.

---

## [silica-formal-verification-specification.md](./silica-formal-verification-specification.md)

**Formal verification** framing: Curry–Howard view, value calculus, recursive product rules, region lifetime judgments—extends toward proof terms and checkable reasoning over Silica programs. A statement of rules; the compiler has no proof checker (status note lists what it enforces).

---

## [../tutorials_and_howtos/silica_sequence_blocks_tutorial.md](../tutorials_and_howtos/silica_sequence_blocks_tutorial.md)

Tutorial for **`sequence` blocks** (`sequence` / `produces` / `pure` / monadic steps): where they appear vs. function bodies, effect declarations, and binding patterns—updated from older `do`-style tutorials.

---

## [utf8_support.md](./utf8_support.md)

**UTF-8 in char literals** and helpers such as `substring_until_char` (implemented): lexer, SIR and emitter changes, and correct handling of multi-byte characters in pure Silica.

---

## [Phase2_TODO/use_tree_first_pass.md](./Phase2_TODO/use_tree_first_pass.md)

**Phase 2 compiler driver (design; not implemented as of 2026-10-16):** the first process of a multi-unit batch builds the **module use-tree** only — lex and parse declarations through the **first `fn`**, Kahn-sort, then exit 75. Function bodies wait for the resume-process full parse. Progress must say a use-tree is being built.

---

## [Phase1_TODOs/bootstrap_retirement_and_self_host_plan.md](./Phase1_TODOs/bootstrap_retirement_and_self_host_plan.md)

**Self-host migration plan and record.** Self-hosting is reached (first fixed point 2026-09-12; fixed points on Apple Silicon, Linux AArch64 and Linux x86-64; the Rust bootstrap crate was removed 2026-09-17). Its status section lists what is done and what is left (the `string_literal_pool` linear scan, two orphan files); the body is the original plan. (Status 2026-11-19: the scan is replaced by a `wbt_map` on the Mac, `e532958edb`; the other emitters remain.)

---

## [module_interface_cache_and_bottom_up_typecheck_plan.md](./module_interface_cache_and_bottom_up_typecheck_plan.md)

**Module interface (`.iface`) cache** and bottom-up type checking: dependents type-check against published interfaces rather than dependency ASTs. Implemented (format 2 with a persisted type DAG, stamp and hash invalidation, parse skip); the status note maps each plan item to its code.

---

## [memory-effects-aarch64-implementation-plan.md](./memory-effects-aarch64-implementation-plan.md)

**Plan for per-space hardware behaviour** (`mem(Space)`) on OS-free targets (AArch64 `MAIR`, ESP32-S3). The static discipline is implemented. Status 2026-11-18: the ESP32-S3 and NUCLEO-L476RG emitters now check each space against the board's table and bracket atomic ref accesses with `memw` or `dmb sy`; per-space pools, `alloc_region` space routing on the hosted emitters and atomic `LDAR`/`STLR` access on AArch64 are not implemented (status table at its top).

---

## [transport_serialization_design.md](./transport_serialization_design.md)

**Design for wire transport as part of the language (2026-11-05; phases 0 and 1, the builtins and the ETF derivation, implemented on Apple Silicon, see its §14)**: a compiler-derived `encode` / `decode` pair that walks the static type at each call as the message copier does, with the limits of a `decode` given as a call argument (no marker trait: decided 2026-11-05, in step with the FFI wrapper specification's `recreate`), and two closed built-in traits (`WireFormat`, one built-in implementation per wire protocol starting with BEAM ETF; `Carrier`, one per carrier kind with an actor message contract and credit-based flow control). Frames are `string`s; `decode` is a validator in the `recreate` sense. Transport and every new protocol are language, specified and shipped with the compiler, never a program library; which carriers and protocols a compiler build provides is decided per target, board or hosted, in a per-target transport pack, with a compile-time rejection for the rest (Lee, 2026-11-05). Covers the ESP32-S3 board's USB-UART, USB-Serial-JTAG, USB CDC dual-role, UART1, SPI, I2C and SD paths, Bluetooth LE on every target, the hooks the BEAM distribution protocol will need, and how CBOR, MessagePack, JSON, Protocol Buffers and a native format are added as further protocols. Status 2026-11-18: beyond phases 0 and 1 the hosted `(:tcp)`, `(:udp)` and `(:serial)` carriers, the ESP32-S3 `(:uart1)` and `(:usb_serial_jtag)` carriers and the `carried_on` links are implemented, and storage carriers (§6.8) are built through S2 (S0 and S1 on Apple Silicon, S2 verified on Linux by the full hosted run of `6e3f85e229`); S3 is not built.

---

## [transport_ble_plan.md](./transport_ble_plan.md)

**Bluetooth LE as a carrier** (`(:ble_gatt)` on the `(:bluetooth, 0)` link): stages 1 to 9 closed on the Mac and the ESP32-S3 (2026-11-15); stage 11 opened on Linux AArch64 on 2026-12-02 through a libc-only BlueZ wrapper (central and peripheral work on pix); stage 12 studies Silica owning the radio.

---

## [call_with_timeout_notes.md](./call_with_timeout_notes.md)

**Implementation record of `call_with_timeout`** (spec §16.1.1.2): the front end, SIR prims and the hosted and board runtime designs. Implemented on all five targets on 2026-12-02 (`5acf34150a`); trials `call_with_timeout_addition` and `error_enforcement_addition/call_with_timeout_*`.

---

## [transport_links_design.md](./transport_links_design.md)

**Design for the hardware under a carrier (2026-11-08). Status 2026-11-18: the `carried_on` grammar, E2412 to E2415 and E2417, `spawn_dangerous_carrier` and the pack `provides_link` rows are implemented (`parser/carried_on_expand.silica`, `type_checker/type_checker_links.silica`, each hosted pack and the board packs; see the design's own status).** Original summary: the link (`(:uart, 1, 115200)`, `(:interface, "en0")`, `(:loopback)`) named in a new top-level declaration `carried_on name: (:kind) (:link, params...);` (with `spawn_dangerous_carrier(<name>)`), a `provides_link` table in each target's transport pack, planned diagnostics E2412 to E2417, a supervised bring-up actor and link failure model, and the phases hosted naming, UART on the ESP32-S3, UART on the Nucleo, then network links on boards. Extends transport_serialization_design.md §6 (see its §6.7); planned specification text is §16.4.9.

---

## Further documents in this directory

- [actor_memory_budget_plan.md](./actor_memory_budget_plan.md): what one actor, supervisor and `main` cost in memory on the ESP32-S3 board and on hosted targets, how the cost is cut, and what bounds the number of actors (formerly `esp32s3_memory_budget_plan.md`).
- [esp32s3_board_peripherals_plan.md](./esp32s3_board_peripherals_plan.md): supporting the test board's peripherals through device workers (`peek` / `poke` over board-pack descriptions) and the efficient Silica versions of the board apps. Status 2026-11-18: items A to C are in the tree, D is done on the board except two open points, F is done, item G is partly done (I2C0 master and the MMA8452Q worker), E was closed as not needed, and H to M and O to R have no code.
- [ports/esp32s3_xtensa_port.md](./ports/esp32s3_xtensa_port.md): the native Xtensa LX7 port (emitter conversion, board pack, runtime on both cores).
- [ports/esp32s3_peek_poke_implementation_plan.md](./ports/esp32s3_peek_poke_implementation_plan.md) and [ports/esp32s3_peek_poke_implementation_details.md](./ports/esp32s3_peek_poke_implementation_details.md): the peek/poke programme and its design record.
- [silica_device_actor_specification.md](./silica_device_actor_specification.md): device actors, `map_device` / `peek` / `poke`, and device descriptions.
- [silica_ffi_wrapper_specification.md](./silica_ffi_wrapper_specification.md) and [dangerous_ffi_security_model.md](./dangerous_ffi_security_model.md): the Fifi foreign-call wrapper rules and the security model of `dangerous_*` actors.
- [region_memory_safety_design.md](./region_memory_safety_design.md): region memory safety design (ROADMAP chunk 4).
- [pid_registry_process_global_actor_gate.md](./pid_registry_process_global_actor_gate.md): the process-global PID registry reached only through its gate actor.
- [macos_crash_handling_for_silica.md](./macos_crash_handling_for_silica.md): what a macOS runtime may safely do in the crash path.
- [IPC_Bare.md](./IPC_Bare.md), [IPC_OS.md](./IPC_OS.md), [IPC_RTOS.md](./IPC_RTOS.md): actor runtime and messaging architectures for bare metal, operating systems and RTOS targets (each has an implementation status note).
- [Phase2_TODO/actor_monitor_demonitor_todo.md](./Phase2_TODO/actor_monitor_demonitor_todo.md) and [Phase2_TODO/stateful_and_sharded_data_structures.md](./Phase2_TODO/stateful_and_sharded_data_structures.md): Phase 2 plans.
- [Phase1_TODOs/data_structure_designs/](./Phase1_TODOs/data_structure_designs/README.md) and [Phase1_TODOs/standard_data_structures_baseline/](./Phase1_TODOs/standard_data_structures_baseline/normative_inputs.md): per-structure designs and the baseline inputs and ledger for the standard collections.
