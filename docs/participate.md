---
title: Participate
layout: default
permalink: /participate/
---

The compiler is self-hosted: it is written in Silica, builds itself, and runs the trials. Work is organised by **emitter path** and delivered in **chunks between fixed points**; the authoritative checklist is the [roadmap](https://github.com/Silica-Language-and-Compiler/silica/blob/main/ROADMAP.md). How to open issues and PRs is in [CONTRIBUTING.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/CONTRIBUTING.md). The [code organization](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/silica-compiler-code-organization.md) document helps you navigate the tree, and [Build and test the compiler]({{ '/build-and-test/' | relative_url }}) explains how to build for every platform, for some of them, or for just the machine you are on, and covers the trials and the fixed-point check.

## Fixed points and chunks

A **fixed point** is a self-hosted compiler that passes the whole trial tree when built by itself and then reproduces itself byte for byte (`make fixpoint`). A **chunk** is a slice of the not-yet-implemented specification; it is closed by the next fixed point on that path, never by a build that merely compiles. Every chunk ships with trials.

## Paths still in progress

Apple Silicon, Linux AArch64 and Linux x86-64 are working hosted paths, each with its own fixed point, and the chunks below are taken up on them in lock-step (Apple Silicon leads inside a chunk). What is still being built is the bare-metal side:

- **ESP32-S3 (Xtensa LX7, OS-free)** is not in lock-step, and it has no fixed point: the board cannot host a compiler, so it can never build itself. Its milestone is a **board release**, every trial suite green on the board from a cross compiler built on a hosted machine. Its first board release has all the behaviours of the hosted first fixed point **plus peek and poke** — `map_device` binding a board-legal MMIO window, and the dedicated `peek` and `poke` prims for volatile device loads and stores, callable only from a `spawn_device` worker. They name registers, not offsets, and every access is checked against a device description the programmer supplies. The lexer through the SIR generator are shared by every path, so the hosted paths take the same change at that point, with their emitters rejecting the prims as a compile error, and re-establish their fixed points. After that first board release, ESP32-S3 works through the same chunks at its own pace, skipping hosted-only items. The board compiler is current: it is rebuilt with each change that touches the board runtimes (most recently for monitors, links, watch limits, `:terminate_actor`, `core_id(n)` and `call_with_timeout`), and the whole trial tree has run green on the board (22,694 pass, 2026-11-07, regenerated 2026-11-12). What remains of the "ESP32-S3 board gap" is listed under chunk 2 below and in the [roadmap](https://github.com/Silica-Language-and-Compiler/silica/blob/main/ROADMAP.md).

- **NUCLEO-L476RG (STM32, Arm Cortex-M4F, OS-free)** is a second raw path, `STM32-L476RG_raw`, delivered in 2026-11 on the same terms as the ESP32-S3: a cross compiler, a board release instead of a fixed point, and the trials run on the board over ST-LINK or, with `SILICA_BOARD_EMULATOR=qemu`, in QEMU with no board. `RP2350_raw` (Raspberry Pi Pico 2 W) is started as a README only. How new chips and boards are to be added is the [target platform packs](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/target_platform_packs_design.md) design. Port notes: [esp32s3_xtensa_port.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/ports/esp32s3_xtensa_port.md), [porting_for_os_free_targets.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/porting_for_os_free_targets.md), [device actor specification](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/silica_device_actor_specification.md).

## Raw chip features in chunk 14

**Chunk 14 is the rest of the chip's capabilities, and it is raw paths only**, wherever the chip has them; a feature the
chip lacks is recorded in the port notes as not applicable rather than left open. Hosted paths are different by
specification: on an OS the memory spaces are a discipline without guaranteed attribute differentiation (§12.1.1.0).

| Feature (spec wording) | Where | What the raw path delivers |
| --- | --- | --- |
| **Memory spaces.** `region(L, Space)` with `normal`, `normal_writeback`, `normal_writethrough`, `normal_noncacheable`, `atomic`, and `device` (§4.4); OS-free runtimes give each space its real attributes, on AArch64 through `MAIR_EL1` (§12.1.1.0, §12.1.1.1). | §4.4, §12.1.1 | Every space the chip can distinguish maps to the matching cache policy, shareability, or device attribute; `device` is the peek-and-poke window. Spaces the chip cannot distinguish are documented as collapsed. |
| **Chip-specific behaviours.** Feature detection and capability queries (§21.0), then whatever the chip has: on AArch64 SVE (§21.1), NEON (§21.2), MTE (§21.3), PAC (§21.4) and the system-register access of §21.0.2; on ESP32-S3 the Xtensa LX7 equivalents (its vector and cache-control instructions) and none of the AArch64-only items. | §21 | Each raw path carries the §21 items its chip supports, with trials, and lists the rest as not applicable. |

## Where you can help, by chunk

The chunks are **enhancement requests, not an ordered list**: the numbers are identifiers, not a sequence or a priority, and any of them can be taken up, alone or alongside others, when there is a contributor or a need. Chunks that were completed are not listed; their numbers are kept so references stay stable. Each chunk, whenever it is done, ends in the path's next fixed point.

1. **Remaining standard data structures** — the public traits and graph query backends not yet built (CSR and dense graph indexes, `BinaryTree` backends). The growable actor stacks of this chunk are delivered. [Designs](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/Phase1_TODOs/data_structure_designs/README.md).
2. **Actor placement: what remains** — the hosted carrier model is delivered on every hosted path, and the ESP32-S3 supervisor work is built and green on the board. Still open: acquire mode 2 (row-child drain protection) on the board, which is a design question; a dedicated ESP32-S3 board trial for the supervisor self check; the held Linux `get_actor_memory_usage` and x86-64 timing measurements; and a pooled FFI worker, deliberately deferred.
3. **Immutable lists: map, filter, reduce** with region-backed chunked storage. Not delivered: there are no `list_map`, `list_filter` or `list_reduce` builtins yet. [Design](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/list_implementation_design.md).
4. **Region memory safety**: implemented as amended by chunk 15 (structures and escaping values live on the actors' stacks, not in family arenas), except stage 7 (atomics) and parts of stages 5 and 8: E2300 to E2302 are errors only under `strict region_check;`, and E2315 to E2318 are not emitted yet. [Design](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/region_memory_safety_design.md) (its 2026-11-18 status note).
5. **Variants and advanced control**: sum record and atom variants and behaviour switching work. Open: the constructor-with-type variants of spec §4.2.5 and §6.1.2 (typed variant bindings were decided against) and a trial for effect composition.
6. **Atomic operations and synchronization guarantees** audited and completed (spec §17, §18).
7. **Extended numerics**: big integers, big floats, rationals, big rationals, and 128-bit integers as distinct explicit types with no implicit widening.
8. **Tooling and proof**: [formal verification](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/silica-formal-verification-specification.md), IDE and developer experience (spec §29), and tighter AArch64 emission without weakening the trials' contract with checked-in baselines. Cryptography is not part of the language; it is planned as part of Project BEES.
9. **Networking through Fifi**: partly delivered. The socket wrapper library and the `(:tcp)` and `(:udp)` carriers exist on the hosted paths, with loopback, listener, peer-close and frame-size trials. Open: many-connection trials and malformed-packet trials beyond the two rejection cases.
10. **Actor identity and lifecycle**: mostly delivered on all five targets: the 64-bit identity, `stop_self` and `fail_self`, supervisor `:set_report_sink` and `:terminate_actor`, monitors (`monitor`, `demonitor`), links (`link`, `unlink`), and watch limits (`set_actor_watch_limit`). Open: `panic`; the registry calls `register`, `whereis` and `unregister` (names bind only at spawn today); enforcement of the `shutdown` time limit.
11. **Time and scheduling**: delivered: the clocks, `send_after`, `cancel_timer`, `timer_ref`, `call_with_timeout` (2026-12-02, all five targets), and the priority and scheduler policies. Open: running the `call_with_timeout` trials on the two boards (their cross compilers build them; they have not been run there yet).
13. **Foreign data: byte buffers and re-creation**: FFI buffers and Fifi on the boards are delivered. Open: `Recreatable` / `recreate` for composite values (scalars work).
14. **Raw paths: chip features**: memory spaces are partly delivered (the ESP32-S3 provides `normal`, `normal_writeback`, `normal_noncacheable` and `atomic`; the Nucleo `normal`, `normal_writeback` and `atomic`; no per-space pools yet). The chip's §21 behaviours remain. Raw paths only.
15. **Data structure redesign: ownership, copy and release of the standard structures**: delivered as the stack memory model (phases 0 to 10; fixed points on all three hosts on 2026-11-15; the ESP32-S3 and the Nucleo ported). [Design](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/chunk15_stack_memory_design.md).

CI trial edge-case additions are welcome at any time: grow [trials/](https://github.com/Silica-Language-and-Compiler/silica/tree/main/trials) with scenarios that stress parsing, types, effects, and codegen so the trial tree keeps catching regressions.

## Region safety for Project BEES

The region-safety set decided on 2026-10-22 (the BEES defect repros SD-7, SD-20, SD-21 and SD-22, and hazards H1, H3, H4, H5 and the Q9 actor outcome) is done: the repros are trials (`trials/message_regions_addition`, `trials/region_hazards_open_addition`), the fixes run on every hosted path, and the arena-based items (H1, region release inside a living actor) were replaced by the chunk 15 stack memory model rather than built on family arenas. What is left of region safety is chunk 4 above. Record: [region memory safety design](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/region_memory_safety_design.md).

## Later paths

A new emitter's first milestone has the same behaviours as the **analogous pre-existing milestone**, not Apple Silicon's: a hosted path starts from the nearest existing hosted fixed point, and a bare-metal path starts from the nearest bare-metal one (bare-metal AArch64 takes the current ESP32-S3 board release, peek and poke included; a raw path has no fixed point). From there it works through the chunks. Hosted and bare metal stay parallel; smaller numbers mean sooner planned attention, not a guarantee. Among bare-metal rows in the same band, ESP32-S3 is listed first because a volunteer is driving it. If you enjoy ABIs, triples, link steps, CI on new hosts, or bringing up a small runtime on a board with no OS, pick a row and open a discussion or PR. See [porting for OS-free targets](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/porting_for_os_free_targets.md).

New targets are planned as two layers, an **ISA layer** (one per instruction set, shared by hosted and raw targets) and a **platform pack** (one per OS or board), so a new chip or board is usually one pack built slot by slot from a reviewed target sheet, in an emulator first. A raw x86-64 PC (for example a Ryzen board with no OS) is one `pc_uefi` pack on the existing x86-64 layer. The design, and how its process is set up for AI agents, is [target platform packs](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/target_platform_packs_design.md).

| Planned focus | Strand | Target | Why it helps |
| --- | --- | --- | --- |
| 1 | Bare metal (OS-free, by chip) | ESP32-S3 (Xtensa LX7) | Brought up and running on a real board: ROM/startup, linker, runtime, two-core actors and drivers written in Silica. A volunteer is driving it, so it is listed first among the bare-metal rows; see its [port status](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/ports/esp32s3_port_status.md). |
| 1 | Bare metal (OS-free, by chip) | AArch64 | Real cores without a full OS; see [memory effects on AArch64 / OS-free targets](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/memory-effects-aarch64-implementation-plan.md); ABI/runtime on a minimal environment. |
| 2 | Bare metal (OS-free, by chip) | RISC-V (application-profile cores) | Broad embedded/accelerator footprint; calling convention, linker/platform story, trials or hardware-in-the-loop. |
| 3 | Hosted (chip + OS) | Windows (x86_64; AArch64 when there is demand) | Lowers the barrier for contributors and teams on Windows workstations. |
| 3 | Bare metal (OS-free, by chip) | Common MCU classes (e.g. 32-bit embedded) | The NUCLEO-L476RG (Cortex-M4F) is delivered and the RP2350 is started; more boards and ISAs follow the [target platform packs](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/target_platform_packs_design.md) design: an ISA layer plus a platform pack per board. |

## Compiler-building tools

Tools for generating compiler code and coordinating work live under [compiler/compiler-building-tools/](https://github.com/Silica-Language-and-Compiler/silica/tree/main/compiler/compiler-building-tools/).

For JSON-LD agent graphs, which files to use, and how they fit AI-assisted workflows, see [compiler-building-tools/README.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/compiler-building-tools/README.md).
