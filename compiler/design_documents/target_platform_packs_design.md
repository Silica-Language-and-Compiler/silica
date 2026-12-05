# Target platform packs: two layers, gated slots, built for AI creation

**Status:** Design, 2026-12-05, amended the same day with chip groups (§4.1, Lee) and with the decision that the
reference packs are the supported compilers, converted under a byte-identical gate (§14, §16, Lee). Nothing in it
is implemented. Measurements are from `origin/main` at `4bd8e65545`.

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

A target is one ISA layer plus one platform pack: `aarch64 + macos_m1`, `x86_64 + linux`, `x86_64 + pc_uefi`.

**Why only two.** The other two candidate layers disappear for good reasons:

- **Chip.** On a hosted target the runtime detects the chip when it starts for tuning, as it already does for the
  DC ZVA block size. A chip that adds a behaviour Silica uses (for example the SVE types through SME on the M4)
  begins a **chip group** with its own compiler and its own platform pack (§4.1); a group covers its first chip
  and the later ones until another chip adds behaviours of its own. So compilers are per chip group even within a
  family, and a group's pack is still one platform pack: the layer count stays two. On a raw target, chip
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
conversions; defaults for new hooks keep old packs untouched.

**How it is reached (decided 2026-12-05, Lee).** The reference packs are not built beside the current compilers:
they *are* the next versions of the current compilers. Each supported target is converted in turn into an ISA
layer plus its platform pack, under one gate: the converted compiler emits byte-identical assembly for every trial
on that target, and hosted targets re-reach their fixed points. A conversion changes no behaviour; any change of
behaviour is a separate later commit (§14).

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

A target is named by its two layers: `aarch64-macos_m1`, `aarch64-macos_m4`, `aarch64-linux`, `x86_64-linux`, `x86_64-pc_uefi`,
`xtensa-esp32s3_ebadge`, `thumb2-nucleo_l476rg`, `thumb2-pico2w`. One compiler binary per target name, as today
(`SILICA_COMPILER` names its target). Whether the existing directory names (`apple_silicon_mac`,
`ESP32-S3_raw`, ...) are renamed is open (§15, D1).

### 3.4 Naming chip groups (decided 2026-12-05, Lee)

- **The hyphen separates the layers; an underscore joins words inside a pack name.** A target is
  `<isa>-<platform pack>`, so `aarch64-macos_m1`, never `aarch64-macos-m1`, which would read as three parts. Release
  binary names already use hyphens between their own fields (`silica-NNNNNN-macos-applesilicon`), so a pack name
  with no hyphen keeps them parseable too.
- **A chip group is named after the first chip or level it starts at, and covers what comes after it.** Adding a
  group never renames an existing one.
- **Apple Silicon: by chip.** `aarch64-macos_m1` is the baseline group, M1 and later: its programs run on every
  Apple Silicon chip, M4 and later included. `aarch64-macos_m4` is M4 and later, and adds the SVE types through
  SME (§4.1). A later group would be named after its first chip, for example `aarch64-macos_m7`. The suffix
  means "this chip and later", never "the chips before the next group".
- **x86-64: by feature level, not by vendor.** The features a group would add cut across AMD and Intel: SSE2
  (x86-64-v1) is on every x86-64 chip; AVX2 (x86-64-v3) on AMD from Zen 1 and Intel from Haswell; AVX-512
  (x86-64-v4) on AMD from Zen 4 and on Intel server Xeons but not on current Intel client Core chips. A vendor
  split would give two compilers with nearly the same output and still not separate AVX-512, which divides Intel's
  own chips. So the hosted groups are `x86_64-linux` (the SSE2 baseline, today's compiler), and later, if vector
  types that need them are added, `x86_64-linux_v3` (AVX2) and `x86_64-linux_v4` (AVX-512); each covers both
  vendors, and the startup check (§4.1) ends a program with abort 71 on a chip below its group.
- **A feature only one vendor has is still named after the feature.** If Silica exposes AMX (Intel server Xeons
  since Sapphire Rapids), that group is `x86_64-linux_amx`: its chips happen to be Intel, but the name says what it
  needs.
- **Vendor matters at the system level on raw x86-64.** On `x86_64-pc_uefi` the vendors differ in virtualization
  (VMX and SVM), model-specific registers, the IOMMU (VT-d and AMD-Vi), performance counters and errata. These go
  in an `intel` and an `amd` chip module under the one `pc_uefi` board pack, chosen at boot from the CPU the
  firmware tables and `cpuid` report (§9). It stays one compiler unless a vendor difference reaches what a program
  can say.
- **Linux AArch64: by architecture level when a second group exists**, for example `aarch64-linux_v8_2` (the
  Raspberry Pi 5's Cortex-A76). Until then the single group is `aarch64-linux`.
- **Raw board packs** already name one board (`nucleo_l476rg`, `esp32s3_ebadge`) and need no group suffix.
- **Tuning is not a reason to split.** An instruction that is fast on one vendor and slow on another (`PDEP` and
  `PEXT` on AMD before Zen 3) is handled by startup detection, like the DC ZVA block size.

---

## 4. Where the chip and board layers went

### 4.1 Hosted targets

- **Board: gone.** The OS hides chipset, RAM layout and PCIe from a user-space program.
- **Tuning: detected at startup.** Differences that do not change what a program may say (cache line size, the
  DC ZVA block size, core layout) are read once through the OS pack: `sysctl` (`hw.optional.arm.*`) on macOS,
  `getauxval(AT_HWCAP)` / ID-register reads on Linux AArch64, `cpuid` on x86-64. The precedent exists:
  `_silica_rt_zva_block_bytes` is read at startup and the zeroing code branches on it.
- **Behaviours: chip groups (decided 2026-12-05, Lee).** A chip that adds a behaviour Silica uses, such as a type
  or an operation the language exposes, begins a chip group. The group gets its own compiler and its own platform
  pack; the chips before it never use that pack, and their compiler does not change. The group covers its first
  chip and every later one until another chip adds behaviours of its own and begins the next group. Compilers
  are therefore always per chip group, even within one chip family.
  - **Example.** Apple Silicon has two groups today: every Apple Silicon chip (`aarch64-macos_m1`, today's
    `apple_silicon_mac`) and M4 and later (`aarch64-macos_m4`), whose pack provides the SVE types through SME
    streaming mode (specification §4.7.5). An M1, M2 or M3 never uses the M4 pack. A later chip that adds
    behaviours Silica uses begins a third group with its own compiler.
  - **Startup check.** A program built by a group's compiler checks the group's required features at startup,
    before its own code runs, and on an older chip stops with abort 71 naming the feature and the group (`this
    program needs SME (Apple M4 or later)`), never with an illegal-instruction fault.
  - **No fallback.** A behaviour a target's chip group lacks is rejected at compile time with E2220, not lowered
    to slower code (specification §4.7.5).
  - **Sharing between groups.** Packs of one OS share their OS code the way raw board packs share a chip module
    (§7): the M4 pack `use`s the macOS pack's modules and adds what the group needs. The compiler still sees one
    platform pack per target.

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
targets take flags statically (no detection without an OS). Hosted targets take a baseline statically and may
branch at run time on detected features.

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
as an interface change when `pc_uefi` is built (§14 step 8):

1. **Windows found at run time.** The compile-time `map_device` window check becomes a run-time check against
   the discovered windows. `rt_device.S` already does this for computed bases on the ESP32-S3.
2. **Port I/O.** x86 has `in`/`out` as well as MMIO. Either `peek`/`poke` get a port-I/O access kind, or port
   I/O stays inside the pack's runtime. Open (§15, D4).
3. **Memory types** come from PAT/MTRR rather than a static memory map.

Intel and AMD differ in this pack only at the system level (virtualization, model-specific registers, the IOMMU,
performance counters, errata). Those differences live in an `intel` and an `amd` chip module under the one
`pc_uefi` pack, chosen at boot (§3.4); motherboards do not differ at all from the pack's point of view, because
the firmware describes them.

---

## 10. Cost per new addition

| New addition | Today | Two-layer design |
| --- | --- | --- |
| Hosted chip (M5 after M4, a new Zen) | Nothing | Nothing, unless it adds behaviours Silica uses: then a new chip-group pack, built from the previous group's pack slot by slot, and its compiler (§4.1) |
| PC motherboard, raw | n/a | Nothing (firmware discovery) |
| Raw board, known chip | Copy a whole emitter (40,000-70,000 lines) | Board tables plus `use` of the chip module |
| Raw chip, known instruction set | Copy a whole emitter | Chip module plus board tables |
| OS | Copy a whole emitter (mac to linux: 13,102 changed lines) | One OS pack |
| Instruction set | A new emitter | A new ISA layer (unavoidable) |

These numbers hold only under three conditions:

1. **Chip modules are real and shared** (§7).
2. **Chip variants are flags, not forks** (§8).
3. **The interface settles early**, through the conversion of the five existing targets, which between them cover a
   static microcontroller, a chip with a vector unit, two hosted OSes and a second instruction set (§14), and defaults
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
`pc_uefi`. Agents iterate through the gated slots there, unattended and in parallel. Where no emulator models the chip (the RP2350), the board is the gate, and a generic emulator of the same
core (QEMU `mps2-an505` for the Cortex-M33) can cover only the ISA-level trials. The physical board
confirms at the end, one announced run at a time (the board-run rule). The target sheet names the emulator; a
target with no emulator says so and its slots are gated on the board.

### 11.6 A registry of existing packs

A registry file (`compiler/src/platforms/REGISTRY.md` if D2 is taken as recommended; the reference packs of §16 are its first rows) lists every ISA layer, platform pack and chip module by trait: ISA,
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
| Interface churn during the conversions | Each interface change touches every converted pack | Defaults for new hooks; the most different targets are converted early; freeze after step 4 of §14 |
| Converting working compilers | A conversion bug changes generated code on a target that has a fixed point or a board release | The byte-identical assembly gate on every trial (§14), one target at a time, current names kept |
| Compile memory | Shared layers could make units larger | Packs stay small separate modules with `.iface` files; measure per the Pi 5 memory goal before and after |
| Run-time dispatch on hosted | A branch per use of an optional instruction | Use only where measured to pay; baseline otherwise |
| Discovered boards (`pc_uefi`) | Compile-time window checks become run-time checks | Precedent in `rt_device.S`; fault 70 / abort 71 reporting unchanged |
| Renames | Directory and binary renames touch makefiles, goldens, CI | Open decision D1; can be deferred indefinitely |

---

## 13. Constraints this design keeps

- One compiler binary per target; the compiler file name sets the target.
- An application is one compilation unit; nothing here depends on the one-unit-per-file build.
- Pack tables are flat `case` tables; no type aliases; no nested lookup tables.
- Runtime I/O stays in assembly (the IO-in-`.s` rule); code hooks are assembly.
- Fault 70 and abort 71 mean the same on every target.
- Hosted targets keep fixed points; raw targets have board releases.

---

## 14. Conversion plan: the supported compilers become the reference packs

**Decided 2026-12-05 (Lee):** the next versions of the current compilers are built this way. Each supported target
is converted into an ISA layer plus a platform pack, and the converted targets are the reference packs of §16.
There is no separate set of example packs.

**The gate, for every conversion step.** The converted compiler emits **byte-identical assembly** for every trial
in the tree on that target, compared with the compiler it replaces (`make integrate TRIAL_CHECK_ASCOMP=1` against
`.sams` from the old compiler, not against possibly stale `.ascomp` goldens). Run output is unchanged, a hosted
target re-reaches its fixed point, and a raw target's full trial run (in its emulator in CI, and on the board) is
unchanged. A conversion changes no behaviour; a difference is either a conversion defect or a deliberate change,
and a deliberate change is its own later commit.

**Conditions.**

- **After clear-on-release is merged.** That branch changes the runtimes of all five emitters; converting the same
  files at the same time would produce conflicts.
- **Every current name is kept:** emitter directory names, compiler binary names, golden names
  (`golden-name-for-target`), CI shards and release assets, so releases, `silica-cli` and the trial harness see no
  change. `emitter/<TARGET>` becomes the short file that names the target's ISA layer and pack (D2). Renaming is
  D1 and can wait indefinitely.
- **One target at a time.** Feature work on a target's emitter pauses while that target is converted.
- **Compile memory is measured** before and after each step, against the goal of whole-compile memory that fits a
  Raspberry Pi 5; a shared layer must not make units larger.

**Steps.**

| Step | Conversion | Why here | Gate in addition to byte-identical assembly |
| ---: | --- | --- | --- |
| 1 | Inventory: classify every emitter file as ISA, platform or mixed (Appendix C) | Shows the split before code moves | Lee's review |
| 2 | `STM32-L476RG_raw` into `thumb2` + `nucleo_l476rg` (chip module `stm32l476`) | Smallest emitter (39,022 lines), runs in QEMU in CI, no fixed point: the lowest-risk place to settle the mechanics (how the ISA layer calls the pack, how the build selects an ISA directory and a pack directory) | Full run in QEMU and on the Nucleo unchanged |
| 3 | `ESP32-S3_raw` into `xtensa` + `esp32s3_ebadge` (chip module `esp32s3`) | Adds a chip module that declares a feature (PIE) and a reserved register (`q0`) | Full run in Espressif QEMU and on the board unchanged |
| 4 | `apple_silicon_mac` and `linux_aarch64` into `aarch64` + `macos_m1` / `linux` | The largest duplication (13,102 changed lines) goes | Fixed points on the Mac and on pix; interface frozen after this step |
| 5 | `linux_x86_64` into `x86_64` + `linux` | Shares the `linux` pack's OS code with step 4 | Fixed point on nix |
| 6 | New: `aarch64-macos_m4` | The first compiler created the new way: a chip-group pack (§4.1) carrying the SVE types through SME | Its conformance slots (Appendix A), including the abort 71 startup check on an M1 to M3 |
| 7 | New: `thumb2-pico2w` | The copy test: built by an agent from step 2's pack and this document alone | Its conformance slots on Lee's Pico 2 W (RP2350 A2, on hand since 2026-12-05; there is no RP2350 emulator; an optional later CI shard on QEMU `mps2-an505` runs the ISA-level trials only) |
| 8 | New: `x86_64-pc_uefi` | The discovered-board case (§9) | Its conformance slots in QEMU `q35` with OVMF |

Step 7 is done before step 6, because step 6 needs the vector work first (decided 2026-12-05, Lee).

After step 5 every supported compiler is a reference pack. From then on every new behaviour, the vector types of
specification §4.7.5 and §21.2.2 included, is written once per ISA layer, and each pack's feature flags decide
whether its target accepts it.

**Measure** compile memory and the cost of each new target (steps 6 to 8) against §2 and §10, and record the
numbers here.

---

## 15. Open decisions

| # | Question | Recommendation |
| --- | --- | --- |
| D1 | Rename targets to `<isa>-<platform>`? | Defer; keep current names until step 4 shows the cost. The names the design uses follow §3.4 (decided 2026-12-05): `aarch64-macos_m1` is the future name of today's `apple_silicon_mac`, `x86_64-linux` of `linux_x86_64` |
| D2 | Where do ISA layers and packs live: `compiler/src/isa/<isa>/` and `compiler/src/platforms/<pack>/`, or stay under `emitter/`? | The two new directories, with `emitter/<TARGET>` reduced to a short file naming its pair |
| D3 | Hosted run-time dispatch for optional instructions: allowed from the start, or baseline only? | Baseline only until a measurement justifies a specific use |
| D4 | Port I/O on x86: a `peek`/`poke` access kind, or kept inside the pack's runtime? | Inside the pack until a program needs it |
| D5 | ~~Which pilot first?~~ | Superseded 2026-12-05: there are no separate pilots; the conversion order is §14 |
| D6 | **Decided 2026-12-05 (Lee):** do chips within a family share a compiler when a later chip adds behaviours? | No. Compilers are per chip group (§4.1): the M4 compiler and pack are for M4 and later, and a later chip that adds behaviours Silica uses gets its own. A group's programs stop with abort 71 on an older chip. A vector type or operation a target lacks is E2220, with no fallback (specification §4.7.5) |

---

## 16. Reference packs

New packs are made by copying the nearest existing pack slot by slot (§11.6), so the first packs are
**reference packs**: each is the template for one kind of future pack, and each is written to be copied. They are
not examples kept beside the real compilers: the reference packs **are the supported compilers**, produced by the
conversion of §14 (decided 2026-12-05, Lee). Every trial run and fixed point therefore exercises them. Four come
from converting the five existing targets (the Mac and Linux AArch64 compilers become one ISA layer with two
packs); the M4 pack and the Pico 2 W pack are the first new packs made from them.

### 16.1 The set

| # | Reference pack | Template for | What it shows with the vector types (specification §4.7.5, §21.2.2) |
| ---: | --- | --- | --- |
| 1 | `aarch64-macos_m1` | A hosted OS pack | The NEON baseline: `Vec128` accepted except `Vec128Int64` multiply and int64 `min`/`max`; the SVE types E2220 |
| 2 | `aarch64-macos_m4` | A chip-group pack that extends another pack (§4.1) | It `use`s the macOS pack's modules and adds two things only: the SME flag, which makes the SVE types accepted, and the startup check that ends with abort 71 on M1 to M3 |
| 3 | `aarch64-linux` | The same instruction set on a different OS | The same vector flags as #1: the ISA layer is shared and the pack holds only OS differences |
| 4 | `xtensa-esp32s3_ebadge` with chip module `esp32s3` | A raw board pack whose chip adds a vector unit | The chip module declares PIE and its limits (no 64-bit lanes, no floating point, shifts on 32-bit lanes only, arithmetic right shift only, saturating add and subtract) and reserves `q0`, which the runtime's frame clear uses (`ee.zero.q q0` and 128-bit stores); the board part adds pins and peripherals |
| 5 | `thumb2-nucleo_l476rg` with chip module `stm32l476` | A raw board pack whose chip has no vector unit | Every vector flag absent, so every vector type is E2220; also the emulator gate (`SILICA_BOARD_EMULATOR=qemu`) |
| 6 | `thumb2-pico2w` with chip module `rp2350` | The copy test | Built by an agent from #5 and this document alone, with its own chip module (Cortex-M33, no 128-bit SIMD). Board on hand: a Raspberry Pi Pico 2 W (RP2350 revision A2, QFN60 package), attached to the Mac and detected 2026-12-05 |

`x86_64-linux` (the SSE2 baseline) and `x86_64-pc_uefi` (a board found at boot, §9) join the set with the x86-64
work; they are not needed to establish the pattern.

### 16.2 Why the vector types are the worked example

One feature exercises every element a pack can have:

| Pack element | Vector example |
| --- | --- |
| Feature table (§6, §8) | `:neon`, `:pie`, `:sme_streaming_sve` |
| Code hook (§6) | The M4 group's SME check at startup |
| Register convention (§11.7) | `q0` reserved on the ESP32-S3 |
| Context save (ISA layer runtime, fed by the pack's flags) | Vector registers saved when an actor parks, only where the flag is present |
| Conformance trial with both outcomes (Appendix A) | An accepted vector program with its `.scout`, and a rejected one with its E2220 `.golden_fail` |

### 16.3 What each reference pack contains

1. A reviewed **target sheet** (Appendix B), including the vector row with its sources (for PIE the ESP32-S3
   Technical Reference Manual v1.8 §1.8 and the toolchain's instruction table; for NEON and SME Arm's
   architecture documentation).
2. A **feature table** in the flat-case style of `board_pack.silica`. Sketch for the M4 pack, where a feature the
   pack does not name falls through to the pack it extends:

   ```
   fn has_feature(f: atom) -> boolean {
       case f of {
           :neon -> true;
           :sme_streaming_sve -> true;
           _ -> pack_macos_m1@has_feature(f);
       }
   }
   ```

3. **Code hooks**, each with its invariants in its interface comment (§11.7): registers it may clobber, stack
   alignment on entry and exit, what holds when it returns.
4. A **conformance record** per slot from `trials/platform_conformance_addition`, with a `vector_*` trial pair per
   pack (accepted and rejected).
5. A **registry row** (§11.6) saying which future packs should start from it: a new Apple chip group from #2, a
   new Espressif chip from #4, a microcontroller with no SIMD from #5, another hosted OS from #1 or #3.
6. **Comments that say why**, so an agent copying the pack can tell a board fact it must replace from an
   invariant it must keep.

### 16.4 Order

The order is the conversion plan of §14: the Nucleo (#5), the ESP32-S3 (#4), the Mac and Linux AArch64 together
(#1, #3), Linux x86-64, then the new M4 pack (#2) and the Pico 2 W copy test (#6). Every place the Pico 2 W agent
stalls is a gap in the reference packs or in this document, and is fixed there before the pack is accepted.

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
| 11 | Feature detection (hosted) | `sysctl` / `hwcap` / `cpuid`; for a chip-group pack, the startup check that ends with abort 71 on an older chip | detected flags printed and checked against the sheet; the group's program run on a pre-group chip (or with the check forced) ends with abort 71 |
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
