# Target sheet: thumb2-nucleo_l476rg

Status: draft (2026-12-05), written for step 1 of the platform-pack conversion; awaiting Lee's review.

**What this is.** The design's Appendix B template ([../target_platform_packs_design.md](../target_platform_packs_design.md))
filled in for the NUCLEO-L476RG as `compiler/src/emitter/STM32-L476RG_raw/` implements it today. It describes the
existing target; it adds no behaviour. Every fact names the file it comes from (paths relative to
`compiler/src/emitter/STM32-L476RG_raw/` unless they begin with `trials/` or `compiler/`).

**How to read the tags.**

- **[ISA]** belongs to the `thumb2` ISA layer, **[CHIP]** to the chip module `stm32l476`, **[BOARD]** to the
  board pack `nucleo_l476rg`. A fact that sits in one file but belongs to two layers is split in the row.
- **repo** = the repo records it and a source path is given. **vendor-unverified** = the fact is a vendor
  fact (ST RM0351 reference manual, ST UM1724 Nucleo-64 user manual, Arm Cortex-M4 / ARMv7-M documents) that
  the repo copies or relies on, and nobody has checked it against the vendor document for this sheet; the
  document was not available to the author. **probed** = measured on Lee's board (`st-info`, OpenOCD) and
  recorded in `BOARD_DESCRIPTION.md`. **ran** = exercised by every trial run, so a mistake would show.
- The source tree has `clear-on-release` changes pending (31 files in this emitter, listed in
  [conversion_inventory_clear_on_release.md](conversion_inventory_clear_on_release.md)). This sheet was
  written from the working tree of branch `platform-pack-conversion`. None of the files this sheet cites for
  addresses, clocks, memory map, boot, console or the pack tables is changed by `clear-on-release`
  (`board_pack.silica`, `rt_start.S`, `rt_vectors.S`, `rt_console.S` except 4 deleted lines, and both linker
  scripts). Where a cited file is changed there, the row says so.

---

## Identity

| Item | Value | Layer | Source |
| --- | --- | --- | --- |
| ISA layer | `thumb2` (Thumb-2, ARMv7E-M, 32-bit) | ISA | `shared/arm_isa.silica:18`; `shared/arm_vr.silica:18` |
| Platform kind | raw board, no OS, no HAL, no RTOS | BOARD | `board/runtime/rt_start.S:17` |
| Platform pack | `nucleo_l476rg` | BOARD | `board_pack.silica:106-125` (`board_name` "ST NUCLEO-L476RG", `emit_target` "STM32-L476RG_raw") |
| Chip module | `stm32l476` (today `chip_module_name()` answers `"stm32l4"`, the prefix of the register-description modules) | CHIP | `board_pack.silica:118-121`; `pack_descriptions.silica:37-43` |
| Target name kept by the conversion | `STM32-L476RG_raw` (directory, binary `silica-compiler-STM32-L476RG_raw`, golden name `st_nucleo`) | all | `emitter_core.silica` `target_name()` (`:3334` on `clear-on-release`); `trials/targets/STM32-L476RG_raw.conf` `TARGET_ASCOMP_PLATFORM="st_nucleo"` |
| Closest existing pack (registry) | `xtensa-esp32s3_ebadge` (ESP32-S3_raw): the Nucleo emitter is the ESP32-S3 emitter with its five `shared/xt_*` helpers replaced by `shared/arm_*`; 100 of the 116 common compiler files are identical once the helper modules share one name. Copied slots: everything above the helper layer (atoms, terms, constraints, recursion, effects skeleton). No hosted pack is a copy source. | ISA | `board/README.md:19-28` ("The port in one page"); implementation plan Appendix A.3 (measured on `5ed271d7aa`; re-measured on `clear-on-release` in the inventory document) |

Two vocabulary clashes the conversion must resolve (design/plan already note the first):

1. `board_pack@chip_module_name()` today means the *silicon family prefix* (`stm32l4`), not a module of the new
   design. No compiler unit calls it (plan §2.3 item 9).
2. `board_pack.silica` mixes chip and board facts in one file (see "Split" at the end).

## Instruction set

### Flags the chip module `stm32l476` declares

All values are for the STM32L476RG's Cortex-M4F. "Used by" names where the emitter or runtime depends on the
fact today; the design's flag names (§8) are used where the design has one, and a name is marked *proposed*
where it does not.

| Flag | Value | Used by (repo) | Status |
| --- | --- | --- | --- |
| `isa_level` | `armv7e-m` | `.cpu cortex-m4` in `shared/arm_vr.silica:532` (the assembly header) and in every `board/runtime/*.S`; reported by `get_core_capabilities` as `armv7e-m` (`board/README.md:173`); `board_pack.silica:115` | repo; ARM architecture fact vendor-unverified |
| `fpu` | `single` (FPv4-SP-D16): float32 in hardware, float64 and float16 in software | `.fpu fpv4-sp-d16` (`shared/arm_vr.silica:532`, `rt_start.S:53`); `shared/arm_float.silica:18-27` (float64 through libgcc `__aeabi_d*`, float16 through `silica_rt_h2f`/`_f2h`) | repo; vendor-unverified |
| `has_hw_divide` | `true` (SDIV/UDIV); a zero divisor gives 0 because `rt_start.S:107` clears CCR.DIV_0_TRP and `div32` makes it explicit; 64-bit division through libgcc `__aeabi_ldivmod`/`__aeabi_uldivmod` | `shared/arm_isa.silica:600-615`; `rt_start.S:107` | repo; vendor-unverified |
| `has_dsp` | `true` (reported capability `dsp`) | `board/README.md:173` (`get_core_capabilities`) | repo; vendor-unverified; no emitted code uses DSP instructions (not checked exhaustively) |
| `has_exclusive_atomics` (*proposed* name; design §8 lists `has_lse_atomics` for AArch64 only) | `true`: LDREX/STREX, DMB-ordered | `terms/prims/prims_memory_spaces.silica:21-22`; `terms/prims/prims_memory.silica`; `effects/emitter_effects.silica:76-86` | repo; vendor-unverified |
| `has_mpu` (*proposed*) | `true`; the runtime programs region 0 (null guard, 1 MiB at 0, no access) and region 1 (FFI chunk guard) | `rt_start.S:113-128`; `board/runtime/rt_failure.S:1045-1060` | repo; MPU region count vendor-unverified |
| `it_blocks` (*proposed*; not a flag the emitter tests) | Thumb-2 IT blocks are emitted for 64-bit compares and checked arithmetic | `board/README.md:37` (IT blocks for 64-bit compares); `board/runtime/rt_support.S` (`ite vs`) | repo |
| 128-bit SIMD (design §16.2: every vector flag) | **none**: the Cortex-M4F has no vector unit, so every vector type (`Vec128`, `Vec128Int64`, the SVE types) is E2220 on this target | design §16.1 row 5 | The code has **no** vector-type handling at all today (no `Vec128` token anywhere under `compiler/src`; checked with `grep -rl Vec128 compiler/src`). The E2220 is therefore a statement of intent, not current behaviour, and no trial covers it (see "Conformance slots", row V). |
| `red_zone` | not applicable (AArch64-style frames on a virtual register file; `sp` never moves inside a function body) | `shared/arm_vr.silica:45` ("The machine sp never moves inside a function body") | repo |

Reserved registers, a fact the ISA layer needs from the pack contract: r9 = `TP`, the base of the register
block `silica_rt_core_regs`, loaded once at boot and never written; r8, r10, r11, r12 are the emitter's scratch;
X0..X2 = r0:r1, r2:r3, r4:r5; X9 = r6:r7; X3..X8 and D0..D7 live in the register block (`shared/arm_vr.silica:18-45`;
`board/runtime/rt_defs.h:22-26`). The C wrappers are compiled with `-ffixed-r9` (`board/tools/build_image.sh:29,84`). **[ISA]** for the register map; the choice of r9 as TP is an ISA-layer convention, not a chip fact.

Baseline (hosted): not applicable.

## Cores

| Item | Value | Layer | Source |
| --- | --- | --- | --- |
| Count | 1 (one Cortex-M4F, no second core) | CHIP | `board_pack.silica:127-129`; `BOARD_DESCRIPTION.md` ("Core: Arm Cortex-M4 with FPU", probed CPUID `0x410fc241`) |
| Kinds | one `:performance` core, id 0; any other id answers the sentinel -1 | CHIP | `board/README.md:173` |
| How started | `_start` runs on the one core straight out of reset; no core start-up code exists. The core block (`silica_rt_core_regs`, 192 B, `VRG_BLOCK_SIZE`) is one static `.bss` object. | CHIP (reset) / ISA (block layout) | `board/runtime/rt_start.S:73,266-275`; `board/runtime/rt_defs.h:36` |
| Interrupt masking = scheduler lock | `cpsid i` / `cpsie i`; no locks needed on one core | ISA | `rt_start.S:75,240`; `board/runtime/rt_actors.S:597` |
| Idle | `wfi`, woken by every SysTick | CHIP | `board/runtime/rt_actors.S:868` |

Trials that tolerate one core: `trials/spawn_core_id_form_addition/TRIAL_TARGETS` lists `STM32-L476RG_raw`
("programs use only core 0"). `trials/stack_budget_board_addition/actor_heap_exhausted_on_core1_aborts` is skipped
on this target (`trials/targets/STM32-L476RG_raw.skip`).

## Memory

All addresses are from `board_pack.silica` and `board/runtime/silica_stm32l476rg.ld`; the two RAM bases and the
flash base are RM0351 facts, **vendor-unverified** against the manual, but SRAM1, SRAM2 and the boot ROM were
**probed** on Lee's board on 2026-11-07 (`BOARD_DESCRIPTION.md`).

### Map

| Region | [base, size) | Layer | Source / status |
| --- | --- | --- | --- |
| SRAM1 | [0x2000_0000, 0x18000 = 96 KiB), end 0x2001_8000 | CHIP | `board_pack.silica:173-187`; probed |
| SRAM2 | [0x1000_0000, 0x8000 = 32 KiB), end 0x1000_8000; **a separate region**: a write to 0x2001_8000 bus-faults on this board (CFSR 0x9600, BFAR 0x2001ffec), so the RM0351 note that SRAM2 may also appear above SRAM1 does not hold as configured | CHIP | `board_pack.silica:163-171,193-199`; `BOARD_DESCRIPTION.md` SRAM row; probed. The SRAM2_PE option byte is at its default (not recorded what that value is). |
| Flash | [0x0800_0000, 1 MiB = 0x10_0000), 2 KiB pages | CHIP | `board_pack.silica:151-157`; `BOARD_DESCRIPTION.md` (size register 0x1fff75e0); probed |
| Boot ROM (system memory) | base 0x1fff_0000, size 0x7000 | CHIP | `BOARD_DESCRIPTION.md`; probed (`st-info`) |
| Option bytes | base 0x1fff_7800, size 4 | CHIP | `BOARD_DESCRIPTION.md`; probed |
| Peripheral bus base | 0x4000_0000 (APB1/APB2/AHB2 blocks) | CHIP | `board_pack.silica:227-229`; RM0351 §2.2.2, vendor-unverified |
| Core peripherals | SysTick 0xE000_E010 (0x10 B), SCB 0xE000_ED00 (0x90 B) | ISA (ARMv7-M architectural addresses) | `board_pack.silica:266-267,277-278` |
| Null guard | 0x0000_0000-0x000F_FFFF (boot alias of flash) made no-access by MPU region 0 | ISA runtime, CHIP address | `rt_start.S:113-128` |
| Instruction/data offset | 0 (one address space) | ISA | `board_pack.silica:189-191` |

`board_pack` today answers: `sram_data_base/end`, `sram_inst_base/end` (both SRAM1), `sram2_base/end`,
`flash_base`, `flash_bytes`, `psram_bytes` = 0, `is_sram_address` (`board_pack.silica:173-217`).

### Image layout (RAM image, the only layout the trial harness builds)

Source: `board/runtime/silica_stm32l476rg.ld` (header comment and `SECTIONS`).

- SRAM1: vector table first (VTOR points at it), `.text`, function-name records, `.rodata`, `.data`, `.bss`, then
  the heap as the leftover below main's machine stack, which ends at the top of SRAM1.
- SRAM2: fault stack (1 KiB), main's auxiliary stack (2 KiB default), then the second heap arena for actor stack
  chunks only (29,696 B with the default aux stack).
- Budgets (defaults, override by `--defsym`/`BOARD_MAIN_STACK`/`BOARD_MAIN_AUX` in `board/tools/build_image.sh`):
  main machine stack 0x1800 = 6 KiB (`board_pack.silica:203`), main aux 0x800 = 2 KiB, fault stack 0x400, FFI
  stack 0x800, runtime depth reserve 0x200. ASSERTs: at least 16 KiB of heap left; SRAM2 not overflowed.
- Flash image (hand-run only, never built by the harness): `silica_stm32l476rg_flash.ld`; `.data` copied by
  `_start` under `BOARD_EXEC_FLASH` (`rt_start.S:76-89`); design `compiler/design_documents/stm32_flash_execution_design.md`
  (not read for this sheet).
- Two heap arenas: SRAM1 arena 0 for every runtime block, SRAM2 arena 1 tried first for stack chunks
  (`board/runtime/rt_heap.S:18-29`).

### Space realization (spec §4.4.1)

| Space | Realization | Layer | Source |
| --- | --- | --- | --- |
| `normal` | exact | ISA | `terms/prims/prims_memory_spaces.silica:44-52` |
| `normal_writeback` (the default) | exact (no data cache exists, so identical to `normal`) | ISA | same file, header `:21-26` |
| `atomic` | exact: LDREX/STREX with DMB ordering | ISA | same file; `terms/prims/prims_memory.silica` |
| `normal_writethrough`, `normal_noncacheable` | **unsupported**: "STM32L476 has no data cache and no setting for one" | CHIP (the reason is a chip fact) | same file `:21-26` |
| `device` | **unsupported**: "device memory is not provided" | CHIP | same file |

A refusal is a `.error` line in the emitted assembly (`space_error_line`, same file). The board name in that
message is `"NUCLEO-L476RG"` from `prims_memory_spaces.silica:58`, a **second** copy of `board_pack@board_name`
(which answers "ST NUCLEO-L476RG"): the two strings differ, and goldens carry the first. A hidden twin the
conversion must keep byte-identical.

## Boot / start

Raw. Source: `board/runtime/rt_start.S` (header `:17-47`), unchanged by `clear-on-release`.

| Step | What `_start` does | Layer | Lines |
| --- | --- | --- | --- |
| Hand-off state | The image is loaded into SRAM by the debug probe (OpenOCD `reset halt`, `load_image`, set PC = `_start`, resume) or, under QEMU, by the generic loader plus an 8-byte vector table at 0x0800_0000. Reset state assumed: MSI 4 MHz, PLL off, range 1, 0 flash wait states. No bootloader, no flash write. | BOARD (loader), CHIP (reset state) | `rt_start.S:19-20,130-131`; `board/QEMU.md` |
| 1 | `cpsid i`; `VTOR = silica_rt_vectors`; `sp` = `_silica_stack_top`; CPACR CP10/CP11 = full (FPU on); FPCCR ASPEN=LSPEN=0 (no lazy FP stacking); CCR STKALIGN set, DIV_0_TRP cleared; SHCSR enables MemManage/BusFault/UsageFault vectors | ISA (Cortex-M system control) | `:75-112` |
| 1b | MPU region 0 null guard, `MPU_CTRL = PRIVDEFENA \| ENABLE` | ISA runtime, CHIP address | `:113-128` |
| 2 | Clock to 80 MHz (see "Clock") | CHIP | `:130-191` |
| 3 | `silica_rt_console_init` (see "Console") | BOARD | `:193-194` |
| 4 | Zero `.bss`..stack top and the SRAM2 used range | CHIP (memory map) | `:196-204` |
| 5 | Register block (r9), aux stack top, limits (`VRG_MLIMIT`, `VRG_ALIMIT`), `silica_rt_heap_init`, `silica_rt_actors_init`, SysTick | ISA / CHIP | `:206-240` |
| 6 | `cpsie i`; drain the UART; wall-clock start; print `\x02SILICA:START\x03`; `bl main`; `silica_rt_report_drain_at_exit`; `silica_rt_exit` with the low byte of the result; halt | BOARD (console protocol) | `:242-253` |

Vector table: `board/runtime/rt_vectors.S:30-55`: initial sp, reset, NMI, HardFault, MemManage, BusFault, UsageFault,
SVC, DebugMon, PendSV, SysTick, 38 unused IRQ slots, then IRQ 38 = USART2 (table slot 54), then IRQs 39-81 unused
(82 external IRQ slots). The number of external IRQs is a chip fact, vendor-unverified.

Object format: ELF; GNU `as` syntax `.syntax unified`, `.thumb`, `.thumb_func`, `.type %function`
(`board/runtime/rt_defs.h:317-330`, `FUNC` macro; `shared/arm_vr.silica:532`). Toolchain: Arm GNU `arm-none-eabi-gcc`
(assembler, linker, libgcc), found through `ARM_BIN` (`board/tools/build_image.sh`, header). **[ISA]** for the
dialect; the `.cpu` and `.fpu` lines are written by the ISA layer from the chip's flags.

## Clock and timers

| Item | Value | Layer | Source |
| --- | --- | --- | --- |
| Reset clock | MSI 4 MHz (`cpu_hz_at_boot` 4,000,000) | CHIP | `board_pack.silica:131-140`; `rt_start.S:130-131`; RM0351, vendor-unverified |
| Runtime clock | SYSCLK 80 MHz from the PLL on HSI16 (/1 x10 /2); `RCC_PLLCFGR = 0x01000A02` (PLLSRC HSI16, PLLM /1, PLLN 10, PLLR /2, PLLREN); flash latency 4 wait states set **first**, then SW = PLL, wait for SWS; AHB/APB1/APB2 undivided so PCLK1 = 80 MHz | CHIP | `rt_start.S:56-70,130-184`; `board_pack.silica:134-144` (`cpu_hz_rated`, `cpu_hz_runtime` 80,000,000). Register field values vendor-unverified; the clock is **ran** (the console baud depends on it). |
| Crystal | none fitted (`crystal_hz` 0); HSI16 is the source; the ST-LINK MCO could feed 8 MHz, unused | BOARD | `board_pack.silica:146-149`; UM1724, vendor-unverified |
| Timer peripheral | SysTick, 1 ms: `RVR = 79999`, `CVR = 0`, `CSR = 7` (processor clock, interrupt on). `silica_rt_ticks_ms` is a 64-bit count read with a retry loop. | ISA (ARMv7-M architectural), CHIP (reload for 80 MHz) | `rt_start.S:230-239`; `rt_vectors.S:55-70` |
| `monotonic_time` | nanoseconds = ms count x 10^6 + the SysTick counter (12.5 ns per count) | CHIP | `board/README.md:173` |
| Timers (`send_after`, `cancel_timer`) | one list ordered by deadline in SysTick ms (deadline = now + delay + 1 ms, never early), fired by the scheduler before every pop | ISA runtime over the CHIP tick | `board/README.md:173`; `board/runtime/rt_actors.S:3116` |
| Wall clock | the loader writes the host's Unix time with `mww` (board) or into a copy of the ELF (QEMU); `silica_rt_wall_clock_start` | BOARD (loader) | `rt_start.S:244`; `board/QEMU.md` table row "Load" |
| QEMU difference | `FLASH_ACR` read-back is replaced by 6 NOPs under `BOARD_QEMU` (the model has no flash interface); addresses and heap size stay the board's | BOARD (emulator) | `rt_start.S:152-165`; `board/QEMU.md` |

## Console

| Item | Value | Layer | Source |
| --- | --- | --- | --- |
| UART | USART2 at 0x4000_4400, `window_base(0)`, `console_window()` = 0 | CHIP (peripheral), BOARD (it is the one on the ST-LINK VCP) | `board_pack.silica:255-259,499-502`; `board/runtime/rt_defs.h:267` |
| Pins | PA2 = TX, PA3 = RX, alternate function 7 (`AFRL` bits 15:8); pin numbers 2 and 3 | BOARD | `board_pack.silica:498-514`; `board/runtime/rt_console.S:85-88`; UM1724 (virtual COM port wiring), vendor-unverified |
| Baud | 115200 8N1; `BRR = 694` from 80 MHz (0.06% fast) | BOARD (baud), CHIP (BRR for the clock) | `board_pack.silica:504-506`; `rt_console.S:47` |
| Host side | ST-LINK virtual COM port, `/dev/cu.usbmodem*` on the Mac (conf default `/dev/cu.usbmodem1303`; `BOARD_DESCRIPTION.md` recorded `/dev/cu.usbmodem21103`) | BOARD | `trials/targets/STM32-L476RG_raw.conf` `TARGET_PORT_DEFAULT`; `BOARD_DESCRIPTION.md` |
| Receive | USART2 receive interrupt (IRQ 38, `NVIC_ISER1 = 0xE000E104`) fills a ring; the ring is the program's standard input; a line `exit` ends `wait_for_exit` | CHIP | `rt_console.S:49,96`; `rt_start.S:46-47` |
| Protocol | `\x02SILICA:START\x03` before `main`; `\x02SILICA:EXIT:<status>\x03` at the end; any diagnostic follows the exit marker | BOARD (the harness reads it) | `rt_start.S:43-45`; `rt_console.S:332-360`; `board/tools/run_on_board.py` |
| Failure reports | fault: `[silica] fault at 0x<pc>`, status **70**; runtime abort: reason line, status **71**, then board-only details | ISA runtime over CHIP fault registers | `rt_console.S:475-612`; `rt_vectors.S:100` |

## Interrupts and faults

| Item | Value | Layer | Source |
| --- | --- | --- | --- |
| Controller | NVIC (Cortex-M); only IRQ 38 (USART2) and SysTick are enabled; nothing preempts (the scheduler switches actors only where spec §15.1.2 allows) | ISA (NVIC architectural) / CHIP (IRQ numbers) | `rt_vectors.S:17-30`; `rt_console.S:96` |
| Fault entry | HardFault, MemManage, BusFault and UsageFault all land in `silica_rt_fault_common` on the **fault stack**. In an actor in thread mode: the actor ends (`silica_rt_actor_fault_hook`, `:foreign_fault` while a foreign call runs, `VRG_FFI`). Otherwise `silica_rt_fatal_report`, status 70. | ISA runtime | `rt_vectors.S:100`; `board/runtime/rt_failure.S:40-45,1045-1115`; `rt_console.S:538-577` |
| Fault status registers read | CFSR 0xE000ED28, HFSR 0xE000ED2C, MMFAR, BFAR | ISA (ARMv7-M) | `board/runtime/rt_defs.h:277-283`; `rt_failure.S:1078-1081` |
| Null dereference | MemManage via the MPU null guard, as the hosts' SIGSEGV and the ESP32-S3's LoadProhibited | ISA runtime | `rt_start.S:113-128` |
| Barriers | `device_io`: none; `register_rwr`: DMB before, DSB + ISB after; `mem(atomic)`: DMB; `mem(normal)`, pure: none | ISA | `effects/emitter_effects.silica:76-110` |

## Devices (raw)

- **Vendor file used for generation:** none. The seven register descriptions are hand-written from RM0351
  (2026-11-10) and carry no SVD revision (`pack_descriptions.silica:23-30`). **vendor-unverified**; no SVD file is
  in the repo. This is the one place the design's rule "facts from vendor sources, never model memory" (§11.3) is
  not yet met: the sheet has no revision to name.
- **Windows (14), legal width 32 only** (`board_pack.silica:219-335`; "Verified" = the three the runtime drives,
  `window_base_verified`: indices 0, 1, 4):

| Index | Tag | Base | Size | Runtime-shared | Description module |
| ---: | --- | --- | --- | --- | --- |
| 0 | `:stm32l4_usart2` | 0x4000_4400 | 0x400 | yes | `device_stm32l4_usart2_registers` |
| 1 | `:stm32l4_gpioa` | 0x4800_0000 | 0x400 | yes | `device_stm32l4_gpioa_registers` |
| 2 | `:stm32l4_gpiob` | 0x4800_0400 | 0x400 | no | `..._gpiob_registers` |
| 3 | `:stm32l4_gpioc` | 0x4800_0800 | 0x400 | no | `..._gpioc_registers` |
| 4 | `:stm32l4_rcc` | 0x4002_1000 | 0x400 | yes | `..._rcc_registers` |
| 5 | `:stm32l4_usart1` | 0x4001_3800 | 0x400 | no | none (programmer-described) |
| 6 | `:stm32l4_usart3` | 0x4000_4800 | 0x400 | no | none |
| 7 | `:stm32l4_tim2` | 0x4000_0000 | 0x400 | no | none |
| 8 | `:stm32l4_tim3` | 0x4000_0400 | 0x400 | no | none |
| 9 | `:stm32l4_systick` | 0xE000_E010 | 0x10 | yes | none |
| 10 | `:stm32l4_scb` | 0xE000_ED00 | 0x90 | no | none |
| 11 | `:stm32l4_pwr` | 0x4000_7000 | 0x400 | no | none |
| 12 | `:stm32l4_gpiod` | 0x4800_0C00 | 0x400 | no | `..._gpiod_registers` |
| 13 | `:stm32l4_gpioh` | 0x4800_1C00 | 0x400 | no | `..._gpioh_registers` |

  Descriptions are files `board/pack/device_stm32l4_{gpioa,gpiob,gpioc,gpiod,gpioh,rcc,usart2}_registers.silica`
  (46-65 lines each). **Layer: CHIP** for every window row, its tag, base, size and description (all are
  properties of the STM32L476, not of the Nucleo). **BOARD**: only `window_shared_with_runtime` (which windows
  the board's runtime drives: 0, 1, 4, 9; `board_pack.silica:309-313`) is board-specific.
- **Registers the runtime drives** (22 rows, window/name/offset; `register_runtime_use`): USART2 cr1, cr2, cr3, brr,
  isr, rdr, tdr; GPIOA moder, otyper, ospeedr, pupdr, idr, odr, afrl, afrh; RCC cr, cfgr, ahb2enr, apb1enr1;
  SysTick csr, rvr, cvr (`board_pack.silica:337-400`). **CHIP**. Offsets duplicate `board/runtime/rt_defs.h:252-285`
  (a **twin** in the runtime, no check ties them).
- **Pins** (`board_pack.silica:402-494`): numbering 16 x port + bit (A=0, B=1, C=2, D=3, H=7); `pin_count` 48,
  `pin_number_limit` 114; class table: reserved 2, 3 (USART2), 13, 14 (SWD), 19 (SWO), 46, 47 (LSE crystal), 112,
  113 (HSE pins), usable 0-47 otherwise and PD2 (50); LED LD2 = PA5 active high; button B1 = PC13 idle high.
  **Split:** the numbering scheme, the package's bonded-out pins (LQFP64) and the SWD/LSE/HSE pin uses are
  **CHIP**; LD2, B1, "reserved because the ST-LINK uses it" and the console pins are **BOARD**. UM1724
  facts, vendor-unverified.
  The runtime holds a **twin** of the pin table that the comments (`board_pack.silica:413,420`) call `board/runtime/rt_pin.S`;
  no such file exists. The pin builtins are in `board/runtime/rt_support.S` (`silica_rt_pin_*`, header
  `:17-33`). The plan lists this as still to be found (plan Appendix B).
- **Transport** (`transport_pack.silica:23-70`): wire format `etf` only; no carrier, no link (`provides_link` false,
  every `carried_on` is E2412, carrier tags E2410). **BOARD** (decided per board release; the design gives this
  board no carrier table yet).
- **On-board devices the pack will describe:** user LED LD2, user button B1, the ST-LINK virtual COM port.
  Nothing else on the Nucleo is described.

## Emulator

| Item | Value | Source |
| --- | --- | --- |
| Name, machine | `qemu-system-arm -machine b-l475e-iot01a` (STM32L475VG: same L4x5/L4x6 die family, Cortex-M4F, SRAM1 96 KiB at 0x2000_0000, SRAM2 32 KiB at 0x1000_0000, same RCC/GPIO/USART blocks). **Not the L476RG itself.** | `board/QEMU.md` table; `trials/targets/STM32-L476RG_raw.conf` (`TARGET_EMULATOR_*`) |
| Version | QEMU 9.1 or later needed for the STM32L4x5 USARTs; the doc says "checked with 11.1.3"; CI caches QEMU 10.2.2 (the key `silica-stm32-emulator-v1-qemu-10.2.2-...`) and builds it because apt's is too old | `board/QEMU.md`; `.github/workflows/trials.yml:45-49,178`; `.github/scripts/install_stm32_emulator.sh` |
| Firmware | none; QEMU's generic loader takes the ELF plus a hand-made 8-byte vector table at 0x0800_0000 (sp = top of SRAM1, reset = `_start`) | `board/QEMU.md`; `board/tools/run_in_qemu.py` |
| Console | USART2 as the second `-serial`, a TCP socket on 127.0.0.1 with `wait=on` | `board/QEMU.md` |
| Concurrency | `TARGET_EMULATOR_RUN_SLOTS=4` QEMUs at once | `trials/targets/STM32-L476RG_raw.conf` |
| Differences | no timing fidelity (SysTick follows host time); no flash interface; maps more than the part has, so bus faults the silicon raises may not occur; GPIO alternate function and speed ignored | `board/QEMU.md` "What the model does not give you" |
| Board runs | ST-LINK, OpenOCD, `/dev/cu.usbmodem*`; one program at a time (`.board.lock`); announced and console-only | `board/QEMU.md`; `trials/targets/README.md` |

## Open questions

1. **Stale prose.** `BOARD_DESCRIPTION.md` still says "Port notes (not started)" and `board/README.md:9` says
   "Status (2026-11-07): stage 1, nothing has run on the board yet". Both are stale (the board runs full suites).
   Not changed here; the sheet in the pack should replace `BOARD_DESCRIPTION.md`'s role.
2. **No SVD.** The seven register-description modules have no vendor file revision (see Devices). Question for
   Lee: record the RM0351 revision they were written from, or regenerate from an ST SVD in a later commit.
3. **`chip_module_name()` meaning** (see Identity): rename or retire it in the conversion?
4. **Name clash of the two board names** (`"ST NUCLEO-L476RG"` in `board_pack.silica:107`, `"NUCLEO-L476RG"` in
   `terms/prims/prims_memory_spaces.silica:58`, and `"STM32-L476RG"` / `"STM32-L476RG_raw"` in `.error` texts in
   `emitter_core.silica`, `terms/file_io_inline.silica`, `terms/ffi_foreign.silica`, `terms/prims/prims_device.silica`,
   `terms/prims/prims.silica`). Goldens (`.golden_fail`, assembly `.error` lines) carry these strings, so the
   conversion keeps each byte for byte; a single `platform_pack` name accessor needs one string per use.
5. **Vector types.** No code or trial for E2220 on a vector type exists on any target in this tree (the work is on
   branch `vector-types-chip-groups`, plan §6). The flag row above is the design's answer, not an implemented one.
6. **Rated vs verified windows.** Only windows 0, 1, 4 are verified (the console works or nothing does). The other
   eleven rows are RM0351 values, vendor-unverified; `device_actor_stm32_addition` trials map GPIOA, USART2 and
   others (below), but a base error in an untouched window would not show.
7. **The `pack` path conflict.** The two non-trivial runtime twins are `rt_support.S`'s window table
   (`silica_rt_map_device_check`; the comment in `board_pack.silica:27` wrongly names `rt_device.S`, which this
   target lacks) and its pin table (comment names `rt_pin.S`, which does not exist). Plan item 1.4 finds them.
8. **MPU and NVIC register facts** (`MPU_RNR` 0xE000ED98 etc.) are ARMv7-M architectural values copied into
   `rt_start.S` as literals, not into `rt_defs.h`. Vendor-unverified.
9. **`clear-on-release`.** Changes `rt_defs.h` (`ROW_SIZE` 112 to 120, new `ROW_BUF`), `rt_actors.S`, `rt_frame.S`,
   `rt_heap.S`, `rt_state.S`, `rt_supervisors.S`, `rt_failure.S`, `rt_console.S` (4 lines), `rt_support.S` (1 line),
   deletes `rt_stubs.S`, and edits `build_image.sh`/`list_runtime_stubs.sh`. None of those changes alter a fact
   in this sheet. The sheet must be re-checked against `build_image.sh`'s `RUNTIME_SOURCES` when the branch merges.

---

## Conformance slots (design Appendix A) and the existing trials that cover each

The design's gate trials (`platform_conformance_addition`: `print_hello`, `actor_ping`, `actor_ring_1000`,
`fault_70`, `abort_71`, ...) are **proposed names; that suite does not exist** (`trials/platform_conformance_addition`
is absent). "Existing trial" below is what the tree runs on this target today. Every suite named is in the
Nucleo trial set unless the skip file says otherwise (`trials/targets/STM32-L476RG_raw.skip`, 241 lines; a trial
the skip file does not list runs on the board and in QEMU). A cell reading **gap** is a slot the tree has no
single-purpose trial for.

| # | Slot | Layer | Existing trials on this target | Notes |
| ---: | --- | --- | --- | --- |
| 0 | Target sheet | - | this document | Lee's review |
| 1 | Assembly dialect | ISA | `trials/base/*` (84 `.silica`, each compiled, assembled, linked): `base/test`, `base/train_base_min_0001`; `.st_nucleo.ascomp` goldens | an empty `main` is `base/test`-shaped; there is no literally empty program |
| 2 | Start | BOARD (CHIP reset) | `trials/base/test` (returns 42, exit marker seen) | exit status travels in the `SILICA:EXIT` marker |
| 3 | Console | BOARD | every trial's `.STM32-L476RG_raw.scout`; `trials/device_actor_stm32_addition/device_uart_hello` (direct USART2 writes through `map_device`); `trials/failure_reason_values_addition` | **gap:** no "one character, then a line" trial; the console is exercised by every trial |
| 4 | Memory | CHIP map, ISA allocation | `trials/memory_region_addition` (55 skipped for the 64 KB heap, the rest run), `trials/size_check_board_addition`, `trials/stack_budget_board_addition`, `trials/memory_space_nucleo_addition` (`mem_space_normal`, `_normal_writeback`, `_atomic_load_store`, `_union_not_refused`, `refusals/`), `trials/allocation_failure_ends_actor_addition` | `memory_space_nucleo_addition` is board-only (`BOARD_ONLY`, `TRIAL_TARGETS`) |
| 5 | Clock | CHIP | `trials/timers_addition/monotonic_never_decreases`, `current_time_plausible`, `send_after_fires_once_not_early`, `send_after_zero_enqueues_now` | one timers trial skipped (the skip file) |
| 6 | One actor | ISA runtime | `trials/actors_addition/actor_ping_pong_two_actors`, `actor_cast_ping_pong_roundtrip`, `actor_spawn_send_returns_atom`, `actor_state_outlives_spawner_frame` | |
| 7 | Many actors | ISA runtime | `trials/actors_addition` (395 `.silica`), `trials/scheduler_policy_addition`, `trials/spawn_exhaustion_addition/spawn_out_of_memory_returns_memory` | **gap:** no 1,000-actor ring trial runs here: `actor_stacks_addition/stack_many_idle_actors_hold_nothing` is skipped ("1,000 live actors need 224 KB of ACBs alone"; 208-byte ACB, 96 + 32 KiB RAM). A conformance `actor_ring_1000` would need a smaller count on this pack. |
| 8 | Second core | - | not applicable: `core_count` = 1. `trials/spawn_core_id_form_addition` (core 0 only) and `trials/cpu_discovery_and_spawn_pinning` confirm the one-core answers | |
| 9 | Faults (fault 70 / abort 71) | ISA runtime, CHIP vectors | abort 71: `trials/list_addition/list_at_out_of_range_aborts`, `trials/memory_region_addition/buf_read_out_of_bounds_aborts` (and `buf_write_`, `buf_negative_index_`), `alloc_buf_size_check_main_aborts`, `board/tests/pins/device_pin_runtime_bad_pin`; fault 70 and actor fault end: `trials/device_actor_stm32_addition/device_fault_lines`, `device_fault_lines_registered`, `device_map_computed_outside_window`; foreign fault: `trials/ffi_addition` (9 sub-trials skipped as hosted-only) | **gap:** no trial named for a null-dereference process-fatal fault 70 on this target (the null guard is untested by a dedicated trial; not verified whether a `list_addition` trial reaches it) |
| 10 | Timers | CHIP tick | `trials/timers_addition` (14 programs; 1 skipped) | |
| 11 | Feature detection (hosted) | - | not applicable (raw: flags are static) | |
| 12 | Devices (raw) | CHIP | `trials/device_actor_stm32_addition` (9 programs: `device_cast_registered`, `device_client_result`, `device_discarded_peek`, `device_fault_lines`, `device_fault_lines_registered`, `device_gpio_button`, `device_map_computed_outside_window`, `device_uart_hello`, `device_window_param_survives_let`; board-only run) | `device_actor_addition` is skipped here (it maps ESP32-S3 windows) |
| 13 | Pins (raw) | BOARD | `board/tests/pins/*` (18 programs and compile-failure cases, run by `board/tools/run_pin_tests.sh`, **not** by `make integrate`) | board-only; needs the board for the tests that read pins back |
| 14 | Transport | BOARD | none runs: `trials/transport_addition` is skipped "by decision" (ETF only provided); `trials/links_addition` has 2 skipped sub-trials | **gap:** the transport suite is not run on this target at all |
| 15 | FFI (optional) | ISA (AAPCS), BOARD runtime | `trials/ffi_addition` with `fixtures_board_STM32-L476RG_raw.mk` (9 skipped hosted-only or over six argument words) | `terms/ffi_foreign.silica:18-50` documents what is refused |
| 16 | Whole tree | all | `make integrate TRIAL_TARGET=STM32-L476RG_raw` with `SILICA_BOARD_EMULATOR=qemu` (CI shards) and on the board | the conversion gate (design §14) |
| V | Vector types (design §16.2) | ISA flags | **none** (all vector types E2220; nothing implemented; see Open question 5) | gap by construction until the vector work lands |

**Counts.** 128 entries under `trials/` (suites plus `lib_trial_support`, `platform`, `targets`); 30 suites skipped
whole on this target (the skip file's 30 un-slashed names, counted once each; they include
`memory_space_esp32s3_addition` and four `watch_limit_error_*` suites); 241 lines in the skip file. These were counted from the files, not from a run.

---

## Split: where each existing source file's facts go

| Today's file | ISA (`thumb2`) | Chip (`stm32l476`) | Board (`nucleo_l476rg`) |
| --- | --- | --- | --- |
| `board_pack.silica` (514 lines) | none | core count, clocks 4/80 MHz, flash, SRAM1/SRAM2 map, `is_sram_address`, windows 0-13 (`window_*`), `window_allows_width`, runtime register rows, pin numbering and the reserved-pin classes of SWD/LSE/HSE, `pin_number_limit`, `pin_count` | `board_name`, `board_sheet`, `chip_name` (a chip fact, kept with it), `crystal_hz`, `window_shared_with_runtime`, `pin_led`, `led_active_high`, buttons, `pin_use` texts, console window/baud/pins, stack-size defaults |
| `pack_descriptions.silica` (46) | none | the tag to module map | none |
| `transport_pack.silica` (39) | none | none | the whole file |
| `emitter_core.silica` (`target_name`, `unsupported_prim_reason`) | the code | none | the strings ("STM32-L476RG ...") and the "no filesystem on bare metal" reason: a platform fact |
| `terms/prims/prims_memory_spaces.silica` | the lowering of normal/atomic | the reason for refusing writethrough/noncacheable/device | `"NUCLEO-L476RG"` name |
| `board/runtime/rt_start.S` | ISA setup (VTOR, CPACR, CCR, MPU) | clock, memory zeroing ranges, SysTick reload | console init order, markers |
| `board/runtime/silica_stm32l476rg*.ld` | none | the two RAM regions, flash | stack-size defaults, image budget |

(The full per-file classification of all 216 files is in the inventory document.)
