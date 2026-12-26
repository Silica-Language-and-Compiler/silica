# Target platform packs: two layers, gated slots, built for AI creation

**Status:** Design, 2026-12-05. Nothing in it is implemented. Measurements are from `origin/main` at `4bd8e65545`.
Amended 2026-12-26: hosted chip groups (§4.3), which replace the "no compiler per hosted chip" rule of §4.1.

**Scope:** how a compiler target is put together, for hosted targets (an OS runs the program) and raw targets
(no OS), and how a new chip or board gets a compiler with the least work, most of it done by AI agents.

**Relationship to other documents:** this document is the single source of truth for **how targets are
layered and how new ones are created**. [porting_for_os_free_targets.md](porting_for_os_free_targets.md) stays
the source for what an OS-free port must deliver (device MMIO, `Space` guarantees, the device rules) and its §10
field list becomes the raw half of the platform pack interface in §6 here. Where the two disagree about
layering (its "chip layer" and "two AArch64 boards are two board packs, same `chip/arm64`"), this document wins.
The reader-facing summaries in `docs/` link here and do not repeat the rules.

---

## 1. Executive overview: why it is the way it is

**The goal.** When a new chip or board appears (an Apple M6, a new Ryzen, an Intel generation, a new
microcontroller board, or a Ryzen board with no OS at all), producing a Silica compiler for it should take the
least possible work, and that work should be something AI agents can do reliably with little human help.

**The problem today.** Each target is one directory under `compiler/src/emitter/` that combines four separate
things: the instruction set, the operating system, the chip and the board. So every new target is a copy of a
whole emitter. `linux_aarch64` was copied from `apple_silicon_mac`. Both are AArch64, yet 85 of their 122 files
now differ, by 13,102 changed lines, almost all of it runtime assembly. `RP2350_raw` is planned as a copy of the
40,000-line `STM32-L476RG_raw` emitter. Every codegen fix is made once per copy.

**The decision: two layers, for every target.**

- An **ISA layer**: code generation and the runtime, written once per instruction set (aarch64, x86_64,
  xtensa, thumb2, later riscv). Shared by hosted and raw targets alike.
- A **platform pack**: everything below the program that is not the CPU. For a hosted target it is an OS pack
  (macos, linux) that answers through syscalls. For a raw target it is a board pack (esp32s3_ebadge,
  nucleo_l476rg, pico2w, pc_uefi) that answers through hardware. Both kinds have the same interface.

A target is one ISA layer plus one platform pack: `aarch64 + macos`, `x86_64 + linux`, `x86_64 + pc_uefi`.

**Why only two.** The other two candidate layers disappear for good reasons:

- **Chip.** On a hosted target the runtime detects the chip when it starts, as it already does for the DC ZVA
  block size, so one compiler serves M4, M5 and M6, or every Zen and Intel generation (amended 2026-12-26: one compiler
  serves one chip group, §4.3; chips that add no instruction set Silica uses still share a compiler). On a raw target, chip
  facts are tables in the board pack, and code that several boards on one chip share is a module the board
  packs `use`. Differences that change generated code are feature flags the pack hands the ISA layer, not forks.
- **Board.** On a hosted target the OS hides the motherboard, so no compiler ever sees it. On a raw PC the
  firmware standards (UEFI, ACPI, PCIe) let the runtime discover the board at boot, so one `pc_uefi` pack
  covers every PC motherboard, AMD and Intel.

**Why not more divisions.** Divisions help when they are *leaves* and hurt when they are *levels*. A leaf is a
small, independent piece with one job, a stated interface, an existing example and its own test; an agent can
fill one reliably. A level is a layer whose behaviour only appears when combined with others; to understand a
failure an agent must load all of them, and the defects live in the boundaries between them (the emitter's
history of "address through the binding", X9/X10 clobbers and stale X8 is that kind). So composition stays two
levels deep, and each platform pack is split into about a dozen gated **slots** (§11, Appendix A).

**Why it is built for AI creation.** Agents are good at filling a well-specified piece next to a close example
with a fast pass/fail check, and bad at unstated invariants, hidden coupling between files, facts recalled from
memory, and long runs with no feedback. So the plan gives each new target: a reviewed **target sheet** first
(cheapest place for a human to correct course), **slots in a fixed order each gated by a conformance trial**,
**facts generated from vendor files** (SVD, ACPI, device trees) with provenance, **coupling enforced by the
build** (no comment-only "twins"), an **emulator first** with the board confirming last, and a **registry** of
existing packs to pick the closest starting point slot by slot. The ISA layer, where the subtle invariants live
and which is rarely created, stays human-led.

**What it costs.** A shared layer widens the reach of each change: a fix in the aarch64 ISA layer must be
verified on every aarch64 target. Today the same fix is made by hand in each copy, so the trade is positive,
but each change needs more trial runs, not fewer. The pack interface will change several times during the first
pilots; defaults for new hooks keep old packs untouched.

---

## 2. The problem, measured

Measured on `origin/main` at `4bd8e65545`; method in Appendix C.

| Emitter | `.silica` files | Lines |
| --- | ---: | ---: |
| `apple_silicon_mac` | 122 | 54,164 |
| `linux_aarch64` | 123 | 54,727 |
| `linux_x86_64` | 144 | 59,199 |
| `ESP32-S3_raw` | 180 | 69,352 |
| `STM32-L476RG_raw` | 152 | 39,022 |
| `RP2350_raw` | 0 | 0 (README only; planned as a port of `STM32-L476RG_raw`) |

**Same instruction set, different OS.** `apple_silicon_mac` vs `linux_aarch64`: 37 files identical, 85 differ,
13,102 changed lines. The largest differences are runtime assembly held as strings:
`terms/prims/prims_actors_runtime_asm.silica`, `_stack_asm`, `_carrier_asm`, `_child_table_asm`, `_state_asm`,
`terms/ffi_fault_runtime_asm.silica`. They differ in relocation syntax (`@PAGE`/`@PAGEOFF` vs `:lo12:`), symbol
decoration, sections, syscall convention and signal context layout: OS facts, copied into a second emitter.

**Different instruction set, both raw.** `STM32-L476RG_raw` vs `ESP32-S3_raw`: of the files present in both,
54 identical and 81 different. Each also carries a full `board/runtime/` of `.S` files (start, vectors, heap,
actors, frame, state, supervisors, console, FFI, transport, linker script).

**What is already separated.** Only the raw targets have a board pack, `emitter/<TARGET>/board_pack.silica`:
flat `case` tables for windows, register facts, memory and pins, with generated per-peripheral descriptions
under `board/pack/` and a hand-maintained runtime twin `board/runtime/rt_device.S`. Both raw targets already
run in an emulator (`SILICA_BOARD_EMULATOR=qemu` for the Nucleo, Espressif QEMU for the ESP32-S3).

---

## 3. The two layers

### 3.1 ISA layer

One per instruction set. Contains instruction selection per SIR node, the register file and conventions
(`shared/reg_conventions.silica` pattern), frame layout, the calling convention for Silica code, literal pools,
and the **runtime written once**, in the ISA's assembly, calling the platform pack for everything that depends
on the OS or the board.

Planned ISA layers: `aarch64`, `x86_64`, `xtensa`, `thumb2` (ARMv7-M and ARMv8-M through a flag), and later
`riscv`.

### 3.2 Platform pack

One per OS (hosted) or per board (raw). Same interface for both kinds (§6). It contains:

- **tables**: flat indexed `case` functions, compiled into the compiler, as `board_pack.silica` is today;
- **code hooks**: the small pieces of runtime that differ by platform, behind fixed symbol names
  (`silica_plat_*`), linked into every program for that target;
- **vendor-derived descriptions** (raw only): generated device descriptions under the pack's `pack/`.

### 3.3 Target names

A target is named by its two layers: `aarch64-macos`, `aarch64-linux`, `x86_64-linux`, `x86_64-pc_uefi`,
`xtensa-esp32s3_ebadge`, `thumb2-nucleo_l476rg`, `thumb2-pico2w`. One compiler binary per target name, as today
(`SILICA_COMPILER` names its target). Whether the existing directory names (`apple_silicon_mac`,
`ESP32-S3_raw`, ...) are renamed is open (§15, D1).

---

## 4. Where the chip and board layers went

### 4.1 Hosted targets

- **Board: gone.** The OS hides chipset, RAM layout and PCIe from a user-space program.
- **Chip: detected at startup.** The ISA layer's runtime reads the chip's features once, through the OS pack:
  `sysctl` (`hw.optional.arm.*`) on macOS, `getauxval(AT_HWCAP)` / ID-register reads on Linux AArch64,
  `cpuid` on x86-64. The precedent exists: `_silica_rt_zva_block_bytes` is read at startup and the zeroing code
  branches on it.
- **Using a newer chip's instructions** (SME, AVX2, AVX-512) means a compiler for that chip group (§4.3). This
  amends the 2026-12-05 text, which offered a run-time branch on the detected feature or a baseline that ignores
  the instructions, and provided no compiler per hosted chip. A compiler per chip is still not provided: M4, M5
  and M6, or Zen 4 and Zen 5, share a compiler unless one adds an instruction set Silica uses.

### 4.3 Hosted chip groups

Decided 2026-12-05 (the groups and the startup check) and 2026-12-26 (the function names, and the x86-64
groups). Design only.

- **A chip group** is the set of chips that share the instruction sets Silica uses. A hosted compiler serves one
  chip group. The baseline groups are today's three hosted targets: NEON on `aarch64-macos` and `aarch64-linux`,
  SSE2 on `x86_64-linux`.
- **A group with further instruction sets gets its own compiler**, with its own target name, platform pack,
  goldens and fixed point. It stands beside the baseline compiler; it is not the baseline pack plus a flag, and
  chips outside the group never use it. When a later chip adds behaviours Silica uses, that chip and the others
  that have them form a new group, and the earlier group's compiler stays as it is.
- **Vector functions are named for their instruction set.** A program calls a chip's vector instructions through
  functions that each stand for one instruction, and each name carries its instruction set's indicator (NEON,
  SSE2, AVX2, AVX-512, SVE, the ESP32-S3's set). That the functions differ from chip to chip is expected. A lane
  overflow gives what the chip's instruction gives (wrapping on NEON and SSE2, saturating on the ESP32-S3).
  **The spelling is decided (2026-12-26):** `<set>_ram_<operation>_<lane type>x<lane count>` (the marker `ram_` says the vector value lives in memory; the forms whose work stays in the vector registers will carry `register_` and are being added), with the indicators `neon_`,
  `sse2_` and `pie_` (Espressif's Processor Instruction Extensions) written for the first slice; the chip-group
  compilers will follow the same rule with `avx2_`, `avx512_` and `sve_`, which are not yet implemented and have no
  registered names (`neon_ram_add_int32x4`, `pie_ram_add_int16x8`); the vector types are
  `<set>_<lane type>x<lane count>`. The first slice, its inventory and what is not yet implemented are in
  `direct_vector_functions_design.md`; the specification text is §4.7 and §21.2.
- **No scalar fallback, and no run-time choice between instruction sets for a named function.** A function whose instruction set the compiler's chip group
  lacks is a compile error from the emitter: E2220 through `unsupported_prim_reason` and the shared pre-emit pass
  (`sir_target_verify`), the channel that rejects `peek` and `poke` on hosted targets.
- **A startup check.** A program checks at startup for the instruction sets of its group that its image uses,
  and stops with abort 71 on a chip that lacks one. The abort message names the missing instruction set
  (decided 2026-12-26). Because an application is one compilation unit, the compiler
  knows which functions are in the image, so the check is emitted only for what the image uses. A program with no
  such function, and no vector lowering the compiler chose for it, needs nothing beyond the baseline and runs
  wherever the baseline compiler's programs run. The compiler emits a group's instructions on its own account
  (in `fast_map`, or in the runtime) only together with the same check.

The planned groups:

| Group | Adds to its baseline | Notes |
| --- | --- | --- |
| x86-64 Linux, AVX2 | SSE4.2, AVX, AVX2, FMA (the x86-64 level v3 vector sets) | Intel from 2013, AMD from 2015. The Linux x86-64 build host has it. Safe on cloud machines. |
| x86-64 Linux, AVX-512 | The AVX-512 core sets (level v4) | Not a ladder: Intel removed AVX-512 from its desktop chips in 2021, so the group is "chips that have it". The build host lacks it, so trials need another machine. Not promised by cloud plans that do not name the chip. After AVX2, when something needs it. |
| AArch64 macOS, M4 and later | The SVE types, through SME streaming mode | M1 to M3 have no SME: the ordinary macOS compiler rejects the SVE types. |

A group between SSE2 and AVX2 (level v2, SSE4.2 without AVX) is not planned: few chips worth a compiler sit in
that gap. The raw x86-64 target (`pc_uefi`) takes its level statically as a feature flag (§8), as raw targets do.

**Cost.** Each group is one more compiler to build, one more trial run and one more fixed point. That is the cost
§4.1 first declined; it is accepted for the groups above, and bounded by making a group only where an
instruction set Silica uses is added.

### 4.2 Raw targets

- **Chip facts are tables in the board pack**: core count, clocks, memory map, interrupt controller kind.
- **Chip code shared by boards is a chip module** (§7) that each board pack on that chip `use`s. It is reuse of
  a file, not a third layer: the compiler never names it.
- **Chip differences that change generated code are feature flags** (§8).

---

## 5. Why not more layers: leaves, not levels

| | Leaf (helps) | Level (hurts) |
| --- | --- | --- |
| What it is | A slot inside a pack: console, clock, second core, fault report | A layer stacked on others: ISA × chip × board × OS |
| To understand a failure | Load the slot, its interface and its test | Load every layer that combines into the behaviour |
| Where defects hide | Inside the slot, where its test sees them | In the boundaries between layers |
| Effect of an interface change | That slot's implementations | Every pack on both sides of the boundary |
| Fit for an AI agent | Good: small context, close example, pass/fail | Poor: large context, unstated invariants |

So the design has two levels and many leaves. Adding a third compiler-known level would need a measured case
where a slot cannot express the difference; none is known.

---

## 6. Platform pack interface

Every pack answers every hook. A hosted pack answers the raw-only hooks with "none" (no devices, no pins),
which is how hosted targets behave today: they accept device descriptions, E2239 is raw-only.

| Hook | Kind | Hosted answer | Raw answer |
| --- | --- | --- | --- |
| Identity | table | OS name, object format | board name, chip name, sheet reference |
| ISA flags | table | baseline level | feature flags (§8) |
| Assembly dialect | table | relocation syntax, symbol decoration, section names | same |
| Start | code | process entry, argv, stack from the OS | reset/boot, stacks, `.bss`/`.data`, clocks |
| Memory | code + table | `mmap`/`munmap` | memory map, heap range, `Space` realization |
| Cores | code + table | threads (`pthread`/`clone`), core count from the OS | core start-up, core count |
| Clock and timers | code | OS monotonic clock, timer wait | timer peripheral |
| Console | code | `write` to fd 1/2 | UART or framebuffer |
| Fault delivery | code | signal handler, context offsets | trap vectors |
| Exit | code | `exit` syscall, status | exit notice, status 70/71 report |
| Feature detection | code | `sysctl` / `hwcap` / `cpuid` | none (flags are static) |
| Event wait | code | kqueue / epoll | interrupt wait |
| Device windows | table | none | windows, legal widths, runtime-shared windows |
| Device descriptions | generated | none | `pack/device_*_registers.silica` |
| Pins | table | none | pin table |
| Transport links | table + code | sockets | UART, radio |
| FFI | table + code | OS C library | the board's C runtime, or none |

Rules:

1. **Tables are flat indexed `case` functions** (no nested tables, no lists or records in packs).
2. **Code hooks have fixed `silica_plat_*` symbols**, with each hook's register use, stack alignment and
   preconditions written in its interface comment (§11.7).
3. **A hook added later gets a default** that keeps every existing pack building unchanged. A pack opts in.
4. **The ISA layer never tests which platform it is on.** If it needs to, a hook is missing.

---

## 7. Chip modules (raw)

A chip module holds what every board with that chip shares: boot sequence, interrupt controller, core start-up,
clock tree defaults, the chip's peripheral descriptions. A board pack `use`s its chip module and adds the board:
which pins are wired to what, the console, external memory, the board's oscillator.

Without chip modules a second board on the STM32L476 would copy the Nucleo pack, and the copying problem would
return one level down. With them, a new board on a known chip is tables only.

Chip modules are not a compiler layer: the compiler sees one platform pack per target.

---

## 8. Feature flags

Chip differences that change generated code are values the pack hands the ISA layer:

| Flag (examples) | Why it changes code |
| --- | --- |
| `has_hw_divide` | Cortex-M0 has none; division becomes a call |
| `fpu` = none / single / double | Cortex-M4F is single-precision only |
| `isa_level` = armv7m / armv8m_main | ARMv8-M adds instructions and TrustZone |
| `has_lse_atomics` | AArch64 atomics without exclusive loops |
| `x86_level` = v1 / v2 / v3 / v4 | the x86-64 microarchitecture levels |
| `red_zone` | off on raw x86-64 (interrupts write below the stack pointer) |

Each new flag is one change in the ISA layer, after which every later chip with that difference is free. Raw
targets take flags statically (no detection without an OS). Hosted targets take their chip group's instruction
sets statically (§4.3). The startup check of §4.3 is the only detection that decides whether a program runs. A
run-time branch inside the runtime's own routines, as the zeroing code already has, stays possible (§15, D3).

---

## 9. Raw x86-64 PC (`pc_uefi`): Ryzen with no OS

This case is the strongest argument for the design: it needs no new ISA layer, only one platform pack.

- **ISA layer:** the existing `x86_64` layer from `linux_x86_64`, with `red_zone` off and no OS ABI for FFI.
- **Platform pack `pc_uefi`:** one pack for every UEFI PC motherboard, AMD or Intel:

| Hook | `pc_uefi` answer |
| --- | --- |
| Start | a UEFI application; UEFI hands over in long mode with identity-mapped paging, so there is no real-mode or protected-mode code; leave boot services, keep the memory map |
| Memory | the UEFI memory map, read at boot |
| `Space` realization | the pack's own page tables over the identity map, memory types from PAT/MTRR |
| Cores | listed in the ACPI MADT; started through the local APIC (INIT, SIPI, SIPI) |
| Clock and timers | TSC (calibrated) or HPET; local APIC timer |
| Console | the UEFI framebuffer (GOP); COM1 only where the board has one |
| Fault delivery | the pack's IDT |
| Device windows | **discovered at boot**: PCIe through ECAM (ACPI MCFG), BARs per device |

The raw contract assumed boards described at compile time. `pc_uefi` breaks that in three places, each recorded
as an interface change for the pilot (§14 step 3):

1. **Windows found at run time.** The compile-time `map_device` window check becomes a run-time check against
   the discovered windows. `rt_device.S` already does this for computed bases on the ESP32-S3.
2. **Port I/O.** x86 has `in`/`out` as well as MMIO. Either `peek`/`poke` get a port-I/O access kind, or port
   I/O stays inside the pack's runtime. Open (§15, D4).
3. **Memory types** come from PAT/MTRR rather than a static memory map.

Intel and AMD differ in this pack only in details the pack can branch on at boot (vendor MSRs); motherboards do
not differ at all from the pack's point of view, because the firmware describes them.

---

## 10. Cost per new addition

| New addition | Today | Two-layer design |
| --- | --- | --- |
| Hosted chip (M5 after M4, a new Zen) | Nothing | Nothing, unless it adds an instruction set Silica uses: then a chip-group compiler (§4.3) |
| PC motherboard, raw | n/a | Nothing (firmware discovery) |
| Raw board, known chip | Copy a whole emitter (40,000-70,000 lines) | Board tables plus `use` of the chip module |
| Raw chip, known instruction set | Copy a whole emitter | Chip module plus board tables |
| OS | Copy a whole emitter (mac to linux: 13,102 changed lines) | One OS pack |
| Instruction set | A new emitter | A new ISA layer (unavoidable) |

These numbers hold only under three conditions:

1. **Chip modules are real and shared** (§7).
2. **Chip variants are flags, not forks** (§8).
3. **The interface settles early**, through two very different pilots built together (§14 step 3) and defaults
   for new hooks (§6 rule 3).

---

## 11. Built for AI creation

### 11.1 The target sheet comes first

Before any code, the agent fills in one structured file, `target_sheet.md` in the pack's directory
(Appendix B): instruction set and flags, cores, memory map, boot method, clock, console, interrupt controller,
emulator, and the source of every fact. Lee reviews it. The slots and their order are derived from it. The
informal precedent is `ESP32-S3_raw/board/PORT_TEST_BOARD_byu_idaho_v4.0_feb26.md` and
`STM32-L476RG_raw/BOARD_DESCRIPTION.md`.

### 11.2 Slots in a fixed order, each gated by a trial

A platform pack is built as a checklist (Appendix A). Each slot has a conformance trial that must pass before
the next slot starts, so a failure points at one slot. The pattern is the chunk 15 phase gates; the trials go in
a new suite, `trials/platform_conformance_addition`, runnable per slot on any target.

### 11.3 Facts from vendor sources, never from model memory

Made-up register addresses are the largest risk when an agent writes a pack.

- Tables are **generated** from machine-readable vendor files: SVD for Arm microcontrollers, the vendor's
  register headers where there is no SVD, ACPI and the UEFI memory map for PCs (discovered, so nothing to
  generate), device trees where a board has one. `ESP32-S3_raw/board/tools/gen_board_pack.py` is the precedent.
- Agents write and extend **generators**, not tables.
- Every hand-written entry carries its **source**: document, revision, section.
- A **validator** checks the tables against the vendor file and the device-description rules (device spec
  §4.9.1), and runs as part of the pack's build.

### 11.4 No hidden twins

Today `board_pack.silica` and `board/runtime/rt_device.S` "must change together", and only a comment says so.
An agent changing one will miss the other. Each such pair is either **generated from one source** (the
assembly window table emitted from the Silica tables) or **checked by the build** (a comparison that fails the
build when they disagree). No coupling between files may rest on a comment.

### 11.5 Emulator first, board last

Each new raw target gets an emulator before its board: `qemu-system-arm` for Cortex-M (the Nucleo precedent,
`STM32-L476RG_raw/board/QEMU.md`), Espressif QEMU for the ESP32-S3, QEMU `q35` with OVMF firmware for
`pc_uefi`. Agents iterate through the gated slots there, unattended and in parallel. The physical board
confirms at the end, one announced run at a time (the board-run rule). The target sheet names the emulator; a
target with no emulator says so and its slots are gated on the board.

### 11.6 A registry of existing packs

A registry file (`compiler/src/platforms/REGISTRY.md` if D2 is taken as recommended) lists every ISA layer, platform pack and chip module by trait: ISA,
flags, boot style, interrupt controller, static or discovered board, emulator, status. An agent starting a new
pack picks the closest existing one and copies **slot by slot**, never a whole pack. Example: `pico2w` takes
`nucleo_l476rg`'s console and heap slots and rewrites boot, cores and clock.

### 11.7 Invariants written into each slot's interface

Each code hook's interface comment states what it must preserve: which registers it may clobber, stack
alignment on entry and exit, what must hold before it returns, what it may assume. `reg_conventions.silica` is
the pattern. An agent follows what it is told; unstated invariants are where it fails.

### 11.8 The ISA layer stays human-led

The ISA layer holds the invariants that have produced the hardest defects, and a new one is rare. It is split
into slots too (one per SIR prim group, the register file, frame layout, the runtime by function), with the
existing per-construct trials as its conformance suite, but it is reviewed closely. Nearly unattended creation
is the goal for platform packs and chip modules, not for ISA layers.

### 11.9 Model routing per slot

When the checklist is drawn up for a target, each slot is assigned under the `silica_building` rules: compiler
code (ISA layer, code hooks compiled into the compiler) to Fable; the target sheet, generators, emulator setup,
conformance trials, registry and docs to lesser models; generated tables need no model.

---

## 12. Costs and risks

| Risk | Effect | Mitigation |
| --- | --- | --- |
| Wider reach of each change | An ISA-layer fix must be verified on every target using it, with golden refreshes for each | The same fix is already made by hand per copy; CI runs every affected target; per-slot conformance trials localize failures |
| Interface churn during pilots | Each interface change touches every pack | Defaults for new hooks; two very different pilots first; freeze after them |
| Compile memory | Shared layers could make units larger | Packs stay small separate modules with `.iface` files; measure per the Pi 5 memory goal before and after |
| Chip-group compilers on hosted (§4.3) | One more compiler, trial run and fixed point per group | A group only where an instruction set Silica uses is added; the startup check is emitted only for what the image uses |
| Discovered boards (`pc_uefi`) | Compile-time window checks become run-time checks | Precedent in `rt_device.S`; fault 70 / abort 71 reporting unchanged |
| Renames | Directory and binary renames touch makefiles, goldens, CI | Open decision D1; can be deferred indefinitely |

---

## 13. Constraints this design keeps

- One compiler binary per target; the compiler file name sets the target. A hosted chip group (§4.3) is a target
  of its own.
- An application is one compilation unit; nothing here depends on the one-unit-per-file build.
- Pack tables are flat `case` tables; no type aliases; no nested lookup tables.
- Runtime I/O stays in assembly (the IO-in-`.s` rule); code hooks are assembly.
- Fault 70 and abort 71 mean the same on every target.
- Hosted targets keep fixed points; raw targets have board releases.

---

## 14. Migration plan

Each step ends with a gate; no step starts before the previous gate passes.

1. **Inventory.** Classify every file of every emitter as ISA, platform, or mixed, with line counts (method in
   Appendix C). Output: an appendix to this document. Gate: Lee's review.
2. **Extract the OS pack on AArch64.** Turn `apple_silicon_mac` and `linux_aarch64` into one `aarch64` ISA
   layer plus `macos` and `linux` packs. Gate: both hosted targets reach fixed points with unchanged trial
   results; the 13,102-line difference is gone from the ISA layer.
3. **Two pilots built together.** `thumb2 + pico2w` (static microcontroller, replacing the planned copy of the
   Nucleo emitter) and `x86_64 + pc_uefi` (discovered board, in QEMU q35/OVMF). Both through the full slot
   checklist from a target sheet. Gate: both pass the conformance suite in their emulators; interface changes
   recorded; interface frozen.
4. **Re-express the existing raw targets.** `ESP32-S3_raw` as `xtensa + esp32s3_ebadge`, `STM32-L476RG_raw` as
   `thumb2 + nucleo_l476rg` sharing the thumb2 layer with `pico2w`. Gate: board releases unchanged.
5. **Re-express `linux_x86_64`** as `x86_64 + linux`, sharing the layer with `pc_uefi`. Gate: fixed point.
6. **Measure** compile memory and the cost of a new target against §2 and §10, and record the numbers here.

---

## 15. Open decisions

| # | Question | Recommendation |
| --- | --- | --- |
| D1 | Rename targets to `<isa>-<platform>`? | Defer; keep current names until step 4 shows the cost |
| D2 | Where do ISA layers and packs live: `compiler/src/isa/<isa>/` and `compiler/src/platforms/<pack>/`, or stay under `emitter/`? | The two new directories, with `emitter/<TARGET>` reduced to a short file naming its pair |
| D3 | Hosted run-time dispatch for optional instructions: allowed from the start, or baseline only? | For the vector functions a program names, settled 2026-12-26: chip-group compilers (§4.3), no dispatch. For the runtime's own routines, still open: baseline only until a measurement justifies a specific use |
| D4 | Port I/O on x86: a `peek`/`poke` access kind, or kept inside the pack's runtime? | Inside the pack until a program needs it |
| D5 | Which pilot first if not built together? | Together; if not possible, `pico2w` first (smaller), `pc_uefi` immediately after |
| D6 | Target names of the chip-group compilers, and the spelling of the instruction-set indicator in function names? | The indicator and the function names are decided (§4.3, `direct_vector_functions_design.md` §2). The target names of the chip-group compilers are open: the name must tell the group from its baseline (§3.3) |
| D7 | The x86-64 instructions outside the levels (AES, carry-less multiply, SHA): their own groups, or accepted by the AVX2 compiler? | Accepted by the AVX2 compiler, with the startup check testing exactly the features the image uses; no further compilers |

---

## Appendix A: slot checklist and gates

Slots are built in this order. "Gate" is the conformance trial that must pass before the next slot.
Hosted packs skip rows marked raw; raw packs skip rows marked hosted.

| # | Slot | Contents | Gate trial (proposed names, in `platform_conformance_addition`) |
| ---: | --- | --- | --- |
| 0 | Target sheet | Appendix B, reviewed | Lee's review |
| 1 | Assembly dialect | relocation syntax, symbols, sections | an empty `main` assembles and links |
| 2 | Start | entry, stacks, `.bss`/`.data` (raw: reset, clocks) | `main` returns 0 and the exit status is seen |
| 3 | Console | one character, then a line | `print_hello` matches its `.sout` |
| 4 | Memory | heap or `mmap`, memory map, `Space` table | allocate and release in a loop, no growth |
| 5 | Clock | monotonic clock | two readings increase; `send_after` fires |
| 6 | One actor | spawn, cast, reply on one core | `actor_ping` |
| 7 | Many actors | mailboxes, scheduling | `actor_ring_1000` |
| 8 | Second core | core start-up, per-core scheduler | `actor_ring_two_cores` |
| 9 | Faults | trap or signal to fault 70 / abort 71 | `fault_70`, `abort_71` |
| 10 | Timers | timer wheel on the platform clock | the timer suite |
| 11 | Feature detection (hosted) | `sysctl` / `hwcap` / `cpuid` | detected flags printed and checked against the sheet |
| 12 | Devices (raw) | windows, generated descriptions, `map_device`, `peek`/`poke` | a device trial per window kind |
| 13 | Pins (raw) | pin table | the pin trials, on the board |
| 14 | Transport | the platform's links | the transport suite |
| 15 | FFI (optional) | C runtime, fault mapping to `:foreign_fault` | the FFI suite |
| 16 | Whole tree | every suite | full run in the emulator, then on the board (raw) or fixed point (hosted) |

---

## Appendix B: target sheet template

```markdown
# Target sheet: <isa>-<platform>

Status: draft | reviewed (date, reviewer)

## Identity
- ISA layer: aarch64 | x86_64 | xtensa | thumb2 | riscv
- Platform kind: hosted OS | raw board
- Platform pack: <name>        Chip module (raw): <name>
- Closest existing pack (registry): <name>, and which slots are copied from it

## Instruction set
- Feature flags: <flag = value>, each with source
- Baseline (hosted): <level>

## Cores
- Count, kinds (P/E, Arm/RISC-V), how they are started — source

## Memory
- Map: RAM, flash, ROM, peripheral windows, each [base, size) — source
- Space realization: exact | emulated | unsupported per Space — source

## Boot / start
- Raw: reset vector, boot ROM or firmware hand-off state — source
- Hosted: entry point, object format

## Clock and timers
- Source clock, frequency, timer peripheral or OS clock — source

## Console
- UART (base, pins, baud) | framebuffer | fd 1 — source

## Interrupts and faults
- Controller (NVIC, APIC, Xtensa levels, signals), fault entry — source

## Devices (raw)
- Vendor file used for generation (SVD, header, ACPI): name, revision
- On-board devices the pack will describe

## Emulator
- Name, version, machine type, firmware; or "none: gated on the board"

## Open questions
```

---

## Appendix C: inventory method

The §2 numbers come from a clean `origin/main` checkout:

```sh
cd compiler/src/emitter
# size per emitter
for d in apple_silicon_mac linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw; do
  echo "$d $(find $d -name '*.silica' | wc -l) $(find $d -name '*.silica' -exec cat {} + | wc -l)"
done
# same ISA, different OS: identical files, differing files, changed lines
for f in $(cd apple_silicon_mac && find . -name '*.silica'); do
  [ -f linux_aarch64/$f ] || continue
  cmp -s apple_silicon_mac/$f linux_aarch64/$f || diff apple_silicon_mac/$f linux_aarch64/$f | grep -c '^[<>]'
done
```

Step 1 of §14 extends this to classify each differing hunk as OS, board, chip or ISA.
