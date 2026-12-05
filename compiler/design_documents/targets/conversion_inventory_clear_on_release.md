# Conversion inventory re-measured on `clear-on-release`

Status: draft (2026-12-05), step 1 of the platform-pack conversion (design §14, plan §5.1 items 1.1 to 1.3).
Awaiting Lee's review.

**What this is.** The implementation plan measured the five emitters on `5ed271d7aa` (main before clear-on-release;
plan §2.2 and Appendix A). `clear-on-release` is not yet merged, and the design says the conversion starts after it
is. This document measures the same things on the tip of local branch `clear-on-release`
(`0da10e5e76`, whose merge base with `origin/main` is `origin/main` itself, `6d47b6142f`: the branch is a fast-forward
of `origin/main`), compares with the plan's numbers, and classifies every file of
`compiler/src/emitter/STM32-L476RG_raw/` (step 2's target) as ISA / chip / board / mixed.

**Method.** Git object database only. `git archive clear-on-release compiler/src/emitter` is piped to `tar -x`
into `programmer_tools/conversion_gate/inventory/ (scratch output in $INVENTORY_SCRATCH, default $TMPDIR/conversion_inventory) tip_clear-on-release/`; no branch was checked out, nothing under
`/Volumes/2T/silica` was touched, nothing was built. The measurement script reproduced the plan's numbers **exactly**
when run on `origin/main` (sizes, 13,102 / 3,497 / 37,023 / 6,643 changed lines, 18 files / 3,395 lines identical in all five,
1,265 lines in the 16 STM32-vs-ESP32 files), so the script is the plan's method.

## 1. Commands (re-runnable)

The scripts are in the scratch directory, not in the tree (step 1.1 of the plan commits proper versions under
`programmer_tools/conversion_gate/inventory/`; another agent owns that directory, so they are not there).

```sh
cd <any worktree of the repo>
S=/private/tmp/claude-501/inventory_scratch
$S/inventory.sh clear-on-release        # sizes, pair comparisons, helper exports, changed-file counts (about 5 s)
$S/inventory.sh origin/main             # the same on main: reproduces the plan's numbers
$S/x86.sh $S/tip_clear-on-release/compiler/src/emitter     # linux_x86_64 vs ESP32-S3_raw (plan A.3 last paragraph)
python3 -I $S/classify.py               # per-file classification of STM32-L476RG_raw -> $S/classified.tsv, $S/table.md
```

What each does, in plain git plumbing:

```sh
git ls-tree -r --name-only clear-on-release compiler/src/emitter | awk -F/ '{print $4}' | sort | uniq -c   # files per emitter dir
git archive clear-on-release compiler/src/emitter | tar -x -C "$S/tip_clear-on-release"                      # a read-only copy
git diff origin/main...clear-on-release --stat    -- compiler/src/emitter/STM32-L476RG_raw                  # what the branch changes
git diff origin/main...clear-on-release --numstat -- compiler/src/emitter/STM32-L476RG_raw                  # per-file +/-
# sizes, as the plan's A.1:
for d in apple_silicon_mac linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw; do
  echo "$d $(find $d -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' | wc -l)" \
       "$(find $d -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' -exec cat {} + | wc -l)"
done
# pairs, as the design's Appendix C: for each common compiler unit, cmp, then diff | grep -c '^[<>]'.
# STM32 vs ESP32-S3 normalisation (plan A.3): sed -E 's/arm_(isa|vr|mem|float|frame)/xt_\1/g' on the STM32 file,
# then drop Silica comment lines (grep -vE '^[[:space:]]*//') from both sides before cmp and diff.
```

Counting conventions (same as the plan): "compiler units" = `.silica` files outside `board/` and `ladder/` (these are what
`topo_silica_config.sh` makes units); "all" = every `.silica` file, including `board/` and `ladder/`; "runtime" = the
`board/runtime/*.S` and `*.ld` files (`rt_defs.h` is counted apart).

## 2. Results and comparison with the plan

### 2.1 Sizes (plan §2.2, Appendix A.1)

| Emitter | Units, plan | Units, tip | Lines, plan | Lines, tip | Change | All `.silica` (files / lines), tip | Runtime `.S`+`.ld`, plan to tip |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `apple_silicon_mac` | 122 | 122 | 54,164 | 57,484 | +3,320 | 122 / 57,484 | none |
| `linux_aarch64` | 123 | 123 | 54,727 | 58,094 | +3,367 | 123 / 58,094 | none |
| `linux_x86_64` | 129 | 129 | 58,646 | 62,003 | +3,357 | 144 / 62,556 | none |
| `ESP32-S3_raw` | 121 | 121 | 37,644 | 38,312 | +668 | 180 / 70,020 | 19,167 to 19,837 (+670) |
| `STM32-L476RG_raw` | 121 | 121 | 36,663 | 37,246 | +583 | 152 / 39,605 | 15,196 to 15,548 (+352) |
| **Total** | 616 | 616 | **241,844** | **253,139** | **+11,295** | | |

No file was added or removed among the compiler units of any emitter; only line counts moved. Files on the branch per
emitter directory (`git ls-tree -r`): `apple_silicon_mac` 125, `linux_aarch64` 124, `linux_x86_64` 166, `ESP32-S3_raw` 288,
`STM32-L476RG_raw` 216 (it had 217 on main: `board/runtime/rt_stubs.S` is deleted), plus `RP2350_raw/README.md` and
`emitter/Makefile`. `RP2350_raw` has no `.silica` file and is not a compiler.

Files and lines `clear-on-release` changes, per emitter (`git diff origin/main...clear-on-release -- compiler/src/emitter/<dir>`):

| Emitter | Files changed | Insertions | Deletions |
| --- | ---: | ---: | ---: |
| `apple_silicon_mac` | 27 | 5,091 | 1,771 |
| `linux_aarch64` | 29 | 4,937 | 1,570 |
| `linux_x86_64` | 31 | 5,190 | 1,829 |
| `ESP32-S3_raw` | 31 | 1,882 | 358 |
| `STM32-L476RG_raw` | 31 (30 modified, 1 deleted) | 1,316 | 239 |

### 2.2 Pairs (plan §2.2, A.2, A.3)

| Pair (compiler units) | Plan: identical / differ / changed lines | Tip: identical / differ / changed lines | Only in first / second (plan = tip) |
| --- | --- | --- | --- |
| `apple_silicon_mac` vs `linux_aarch64` | 37 / 85 / 13,102 | 37 / 85 / **14,989** | 0 / 1 |
| `STM32-L476RG_raw` vs `ESP32-S3_raw` | 44 / 72 / 3,497 | 44 / 72 / **3,724** | 5 / 5 |
| `linux_aarch64` vs `linux_x86_64` | 36 / 87 / 37,023 | **35** / 88 / **41,512** | 0 / 6 |
| `apple_silicon_mac` vs `STM32-L476RG_raw` | 19 / 93 / 6,643 | 19 / 93 / **7,406** | 10 / 9 |
| identical in all five emitters | 18 files, 3,395 lines | 18 files, 3,395 lines (the same files) | |
| `linux_x86_64` vs `ESP32-S3_raw`, raw | 24 / 88 / 7,210 | 24 / 88 / **7,957** | |

One more pair has become different: `linux_aarch64` and `linux_x86_64` now share 35 identical files instead of 36.

STM32 vs ESP32-S3 after the helper-module rename (`arm_*` to `xt_*`) and, in the last row, after dropping Silica comment lines
(plan A.3):

| Normalisation | Plan: identical / differ / lines | Tip: identical / differ / lines |
| --- | --- | --- |
| none | 44 / 72 / 3,497 | 44 / 72 / 3,724 |
| rename | 96 / 20 / 1,883 | 96 / 20 / 2,078 |
| rename + drop Silica comments | 100 / 16 / 1,265 | 100 / **16 / 1,374** |

The plan's "52 files become identical on rename, 4 more without comments" reproduces (96 and 100 identical). The same 16
files still differ; the lines per file moved:

| File | Plan | Tip | Why it moved |
| --- | ---: | ---: | --- |
| `board_pack.silica` | 865 | 865 | unchanged by the branch |
| `terms/ffi_foreign.silica` | 199 | 199 | unchanged |
| `control/control.silica` | 17 | **63** | branch edits it on both raw emitters, differently (+24/-8 lines on STM32) |
| `emitter_core.silica` | 43 | **61** | branch edits (+143/-12 lines on STM32) |
| `transport_pack.silica` | 59 | 59 | unchanged |
| `terms/prims/prims_memory.silica` | 10 | **55** | branch edits (+49/-13 lines on STM32) |
| `pack_descriptions.silica` | 17 | 17 | |
| `terms/term_emit_kind_call.silica` | 10 | 10 | |
| `terms/prims/prims_device.silica` | 8 | 8 | |
| `terms/file_io_inline.silica` | 8 | 8 | |
| `effects/emitter_effects.silica` | 8 | 8 | |
| `terms/print_atom_inline.silica` | 6 | 6 | |
| `terms/prims/prims_actors.silica` | 6 | 6 | |
| `terms/prims/prims_memory_spaces.silica` | 5 | 5 | |
| `terms/prims/prims.silica` | 2 | 2 | |
| `module_linkage.silica` | 2 | 2 | |
| **Sum** | **1,265** | **1,374** | |

**Consequence for step 3.** The raw body that the two raw emitters share is still about 100 files, but three ISA-code files
(`control.silica`, `emitter_core.silica`, `prims_memory.silica`) drifted further apart on the branch. They were identical
in kind before (ISA code, not pack tables); the plan's expectation that they differ only by pack tables and target labels
no longer holds for them. That is a plan finding, not something this document fixes.

Helper modules (plan A.3): the five Thumb-2 files total 2,464 lines (plan 2,432), the five Xtensa files 2,452 (plan 2,418).
Export lists (`grep '^export'`, sorted, `diff`): `isa` 2 differing lines (plan 2); `vr` 3 (plan 3); `mem` 0; `float` 0;
**`frame` 2 (plan 0)**: `arm_frame` has 18 exports (plan 15) and `xt_frame` 16 (plan 15); the branch added 3 exports to the
Thumb-2 side and 1 to the Xtensa side (the `arm_frame.silica` diff is +30/-0 lines). So the five generic helper modules no
longer have matching export lists in `frame`.

`linux_x86_64` vs `ESP32-S3_raw` after renaming `x86_` and `arm_` to `xt_` and dropping Silica comments (plan A.3 last
paragraph, plan: 13 more identical, 4,351 lines left): tip 13 more identical (37 total, 24 raw), **4,449** lines left.
**Not reproduced:** on `origin/main` my normaliser gives 4,086, not the plan's 4,351, so its exact rule differs from mine
(the plan does not give a command for this row). Use the tip value only as "about 360 lines more than main under the same
rule" (+363).

### 2.3 Not re-measured

- The staged `difflib` analysis of `apple_silicon_mac` vs `linux_aarch64` (plan A.2: 13,950 lines in stages 0 to 4; comments 22%,
  symbol decoration 34%, relocations 12%, asm comments 19%, residual 12%). It needs the plan's Python normaliser, which was a
  throwaway script that is not in the tree. The raw pairwise number moved from 13,102 to 14,989 changed lines (+1,887,
  +14%), and the branch changes 10 of the Mac's 12 and 11 of Linux's 13 runtime `*_asm*`/shim files (`git diff --name-only`), so the
  stage shares will have moved. Step 1.2 should re-run the stages on the merged tree.
- The per-file `board/runtime` counts of chip words and addresses are re-done below only for the Nucleo (section 4).
  The ESP32-S3 runtime table (plan A.4, right half) is not redone.
- The other 56 files that differ between STM32 and ESP32 differ only by the helper rename (52) or by Silica comments (4); not listed.

## 3. `STM32-L476RG_raw`: what the branch changes (31 files)

`git diff origin/main...clear-on-release --numstat -- compiler/src/emitter/STM32-L476RG_raw`, with this document's class
for each:

| Class | Files | Which |
| --- | ---: | --- |
| compiler units, ISA | 17 | `control/control.silica`, `module_linkage.silica`, `shared/arm_frame.silica`, `shared/arm_mem.silica`, `terms/call.silica`, `terms/const/const_dispatcher.silica`, `terms/prims/prims.silica`, `terms/prims/prims_memory.silica`, `terms/prims/prims_tuple.silica`, `terms/term_case_patterns.silica`, `terms/term_emit_kind_call.silica`, `terms/term_emit_kind_call_tail.silica`, `terms/term_emit_kind_compound_part1.silica`, `terms/term_emit_kind_compound_part2.silica`, `terms/term_message_copy.silica`, `terms/term_reg_spill.silica`, `terms/term_user_call_helpers.silica` |
| compiler units, mixed | 1 | `emitter_core.silica` (+143/-12) |
| runtime, mixed | 7 | `rt_actors.S` (+181), `rt_failure.S`, `rt_heap.S`, `rt_supervisors.S`, `rt_console.S` (-4), `rt_support.S` (1 line), `rt_defs.h` (`ROW_SIZE` 112 to 120, new `ROW_BUF`) |
| runtime, ISA | 2 | `rt_frame.S` (+107), `rt_state.S` (+96) |
| runtime, deleted | 1 | `rt_stubs.S` (54 lines; `build_image.sh` and `list_runtime_stubs.sh` change with it) |
| tools, mixed | 2 | `board/tools/build_image.sh` (`RUNTIME_SOURCES`), `board/tools/list_runtime_stubs.sh` (+134 lines) |
| docs | 1 | `board/README.md` |

**None of the pack files changes**: `board_pack.silica`, `pack_descriptions.silica`, `transport_pack.silica`, `rt_start.S`,
`rt_vectors.S`, and both linker scripts are untouched. So the pack-side facts in the target sheet do not move with the merge.
The files the branch touches are the ISA code and the ISA runtime, which are exactly what step 2.2 would `git mv`
(plan 2.2 to 2.5): a conversion started before the merge would conflict on 18 of the 121 compiler units, 8 of the 16 runtime `.S` files, `rt_defs.h`,
and the deleted `rt_stubs.S`, which is the design's stated reason for waiting.

## 4. Classification of every file in `STM32-L476RG_raw`

Class rules (the plan's: plan §5.1 items 1.2 and 1.3):

- **ISA** (`thumb2`): instruction selection, calling convention, frames, the shared raw emitter body, ISA runtime routines
  with no chip addresses.
- **chip** (`stm32l476`): STM32L476 facts: memory map, peripheral windows and register layouts, IRQ map, clock tree.
- **board** (`nucleo_l476rg`): what is wired on the Nucleo, the console choice, the loader and tests that need the board.
- **mixed**: one file holding facts of more than one class. It moves whole, to where most of its content belongs (plan 2.5),
  and splitting it is a later commit.

How the class was decided: for `.silica` files, by reading the non-comment lines that name the chip or the board
(`grep -ciE 'stm32|nucleo|l476|rcc|usart|gpio|nvic|0x4xxxxxxx|0xe000...|0x2000....|cortex|board_pack@|window_|sram'` on
lines that are not Silica comments) and by which files `use board_pack` (only `prims_device` and `prims_pin`; the front end
calls `board_pack`, `transport_pack` and `pack_descriptions` by generic name). For `.S` files by counting peripheral
addresses (`0x4xxxxxxx`, `0xE000xxxx`, `0x2000xxxx`, `0x1000xxxx`, `0x0800xxxx`) and chip words. **This is a grep classification
plus a read of the headers, not a line-by-line review.** The plan assigns the runtime's mixed files to Opus (plan 1.3); that
review is still to do. The `rt_actors.S`, `rt_supervisors.S` and `rt_failure.S` rows are therefore "mixed" by size and
touch-points (their chip lines are few; they could be ISA with a few chip hooks).

### 4.1 Summary

Files at the branch tip, by group (lines are `wc -l`; the unit total matches section 2.1):

| Group | ISA | chip | board | mixed | other |
| --- | --- | --- | --- | --- | --- |
| Compiler units (`.silica`, 121 files, 37,246 lines) | 113 files, 32,338 lines | 1 file, 46 lines (`pack_descriptions`) | 1 file, 79 lines (`transport_pack`) | 6 files, 4,783 lines (`board_pack`, `emitter_core`, `prims_pin`, `prims_device`, `file_io_inline`, `prims_memory_spaces`) | none |
| `board/pack/*.silica` (7 register descriptions; not compiler units) | | 7 files, 344 lines | | | |
| `board/tests/pins/*.silica` (24; not compiler units) | | | 24 files, 2,015 lines | | |
| `board/runtime` (19 files incl. `rt_defs.h`, 15,879 lines) | 7 files, 3,911 lines (`rt_state`, `rt_frame`, `rt_string`, `rt_list`, `rt_float`, `rt_ordering`, `rt_transport`) | | | 12 files, 11,968 lines (`rt_actors`, `rt_supervisors`, `rt_failure`, `rt_console`, `rt_start`, `rt_vectors`, `rt_support`, `rt_heap`, `rt_ffi`, `rt_defs.h`, two `.ld`) | |
| `board/tools` (6 files) | | | 4 files (`run_on_board.py`, `run_in_qemu.py`, `compare_sout.sh`, `run_pin_tests.sh`) | 2 files (`build_image.sh`, `list_runtime_stubs.sh`) | |
| `board/tests` non-`.silica` (31 files) | | | 31 files | | |
| docs and placeholders | | | `BOARD_DESCRIPTION.md`, `board/README.md`, `board/QEMU.md` | | 2 `.gitkeep`, 3 stray `*_bak` files |

Headlines:

- **The pack proper is small.** `board_pack`, `pack_descriptions`, `transport_pack` are 599 lines of 37,246 compiler-unit
  lines (1.6%). 113 of 121 compiler units (32,338 lines, 86.8%) are ISA with no chip or board content beyond a label. Only
  `prims_pin` and `prims_device` call `board_pack`.
- **The runtime is the large mixed mass.** 11,968 of 15,879 runtime lines (75%) are in mixed files; 3,911 (25%) are plain ISA.
  The mixed files are mixed mostly because they are big ISA files with a few chip touch-points (rt_actors has 6 address lines
  in 5,378), not because chip and board code are interleaved; `rt_start`, `rt_console`, `rt_vectors`, `rt_support` are the
  genuinely mixed ones (plan 1.3 agrees).
- **`board_pack.silica` (514 lines) mixes chip and board** (see the split in the target sheet); it is the one file that must be
  split to create a chip module.
- **Hidden twins confirmed:** `board_pack.silica:27` names `rt_device.S` (this target has none; the window table twin is in
  `rt_support.S`), and `:413,420` name `rt_pin.S` (exists on neither raw target); `terms/prims/prims_memory_spaces.silica:58`
  holds a second board-name string.
- **Stray files:** three tracked backups under `terms/`: `term_emit_kind_compound.silica.pre_chunk_bak`,
  `term_emitter.silica.pre_open_rec_bak`, `term_emitter.silica.pre_peel_case_call_prim_bak` (5,188 lines together). They are not
  compiler units (not `.silica`), but they are in the tree to move or delete (plan 2.2 says "pure move"; they should not be
  moved into the ISA directory). Also one built artifact is tracked: `board/tests/smoke_return42/out/smoke_return42.bin`.

### 4.2 Every file

"clear-on-release" shows `+insertions/-deletions` for the 31 files the branch changes. Lines are `wc -l` at the tip (0 for the
deleted `rt_stubs.S` and the binary).

| File | Lines | Class | clear-on-release | Note |
| --- | ---: | --- | --- | --- |
| `BOARD_DESCRIPTION.md` | 60 | board |  | doc |
| `atoms/atom_rodata.silica` | 223 | ISA |  |  |
| `atoms/atom_table.silica` | 648 | ISA |  |  |
| `atoms/boolean_rodata.silica` | 156 | ISA |  |  |
| `atoms/const_atoms.silica` | 79 | ISA |  |  |
| `atoms/float16_rodata.silica` | 122 | ISA |  |  |
| `atoms/float32_literal_pool.silica` | 325 | ISA |  |  |
| `atoms/float32_rodata.silica` | 129 | ISA |  |  |
| `atoms/float64_literal_pool.silica` | 319 | ISA |  |  |
| `atoms/float64_rodata.silica` | 129 | ISA |  |  |
| `atoms/int64_literal_pool.silica` | 346 | ISA |  |  |
| `atoms/int_rodata.silica` | 1032 | ISA |  |  |
| `atoms/record_shape.silica` | 394 | ISA |  |  |
| `atoms/string_literal_pool.silica` | 603 | ISA |  |  |
| `atoms/string_rodata.silica` | 672 | ISA |  |  |
| `board/QEMU.md` | 63 | board |  | doc |
| `board/README.md` | 294 | board | +41/-14 | doc |
| `board/apps/device_lib/.gitkeep` | 0 | n/a |  | placeholder |
| `board/pack/.gitkeep` | 0 | n/a |  | placeholder |
| `board/pack/device_stm32l4_gpioa_registers.silica` | 47 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_gpiob_registers.silica` | 46 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_gpioc_registers.silica` | 46 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_gpiod_registers.silica` | 47 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_gpioh_registers.silica` | 47 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_rcc_registers.silica` | 65 | chip |  | generated/hand-written RM0351 register description |
| `board/pack/device_stm32l4_usart2_registers.silica` | 46 | chip |  | generated/hand-written RM0351 register description |
| `board/runtime/rt_actors.S` | 5378 | mixed | +169/-12 | ISA scheduler/actors; 6 chip address lines (SysTick, SCB ICSR), wfi idle; largest file |
| `board/runtime/rt_console.S` | 666 | mixed | +0/-4 | USART2 on PA2/PA3 at 115200 (chip driver, board choice) + exit/abort protocol |
| `board/runtime/rt_defs.h` | 331 | mixed | +2/-1 | ISA ACB/message/chunk layouts + RCC/GPIO/USART/SCB addresses |
| `board/runtime/rt_failure.S` | 1697 | mixed | +9/-1 | ISA failure paths; fault registers CFSR/HFSR/MPU (chip/ISA system) |
| `board/runtime/rt_ffi.S` | 203 | mixed |  | AAPCS call (ISA) + MPU region 1 guard (4 chip addresses) |
| `board/runtime/rt_float.S` | 257 | ISA |  | soft/float helpers |
| `board/runtime/rt_frame.S` | 600 | ISA | +105/-2 | frame regions; 0 chip words |
| `board/runtime/rt_heap.S` | 434 | mixed | +30/-11 | ISA allocator + two arenas named by linker symbols (SRAM1/SRAM2 = chip map) |
| `board/runtime/rt_list.S` | 244 | ISA |  |  |
| `board/runtime/rt_ordering.S` | 96 | ISA |  |  |
| `board/runtime/rt_start.S` | 281 | mixed |  | ISA setup (VTOR, CPACR, MPU) + chip clock/zeroing + board console order |
| `board/runtime/rt_state.S` | 1948 | ISA | +89/-7 | state chains; 0 chip words |
| `board/runtime/rt_string.S` | 461 | ISA |  |  |
| `board/runtime/rt_stubs.S` | 0 | mixed | D (-54) | runtime stubs; deleted on clear-on-release |
| `board/runtime/rt_supervisors.S` | 1956 | mixed | +42/-1 | ISA supervisors; 0 chip addresses (3 chip-word lines) |
| `board/runtime/rt_support.S` | 599 | mixed | +1/-1 | ISA helpers (checked i64, memcpy) + board window table, pin table, LED GPIO |
| `board/runtime/rt_transport.S` | 305 | ISA |  | ETF/transport builtins; link driver would be board (none yet) |
| `board/runtime/rt_vectors.S` | 176 | mixed |  | Cortex-M exception vectors (ISA) + STM32L476 IRQ map (chip) |
| `board/runtime/silica_stm32l476rg.ld` | 125 | mixed |  | chip memory regions + board stack budgets |
| `board/runtime/silica_stm32l476rg_flash.ld` | 122 | mixed |  | chip memory regions + board stack budgets |
| `board/tests/pins/README.md` | 33 | board |  | doc |
| `board/tests/pins/compare_scout_normalized.sh` | 56 | board |  |  |
| `board/tests/pins/device_pin_client_declares_register_rwr.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_client_declares_register_rwr.silica` | 27 | board |  | board pin test program |
| `board/tests/pins/device_pin_in_main.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_in_main.silica` | 9 | board |  | board pin test program |
| `board/tests/pins/device_pin_in_spawn_behaviour.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_in_spawn_behaviour.silica` | 17 | board |  | board pin test program |
| `board/tests/pins/device_pin_literal.STM32-L476RG_raw.scout` | 3 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_literal.silica` | 63 | board |  | board pin test program |
| `board/tests/pins/device_pin_literal.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_mode_not_literal.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_mode_not_literal.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/device_pin_mode_unknown_atom.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_mode_unknown_atom.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/device_pin_not_on_board.STM32-L476RG_raw.golden_fail` | 36 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_not_on_board.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/device_pin_open_drain.STM32-L476RG_raw.scout` | 3 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_open_drain.silica` | 41 | board |  | board pin test program |
| `board/tests/pins/device_pin_open_drain.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_output_readback.STM32-L476RG_raw.scout` | 3 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_output_readback.silica` | 42 | board |  | board pin test program |
| `board/tests/pins/device_pin_output_readback.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_outside_register_rwr.STM32-L476RG_raw.golden_fail` | 35 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_outside_register_rwr.silica` | 8 | board |  | board pin test program |
| `board/tests/pins/device_pin_pull_unknown_atom.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_pull_unknown_atom.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/device_pin_pulls.STM32-L476RG_raw.scout` | 5 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_pulls.silica` | 44 | board |  | board pin test program |
| `board/tests/pins/device_pin_pulls.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_register_rwr_at_spawn_site.STM32-L476RG_raw.golden_fail` | 35 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_register_rwr_at_spawn_site.silica` | 21 | board |  | board pin test program |
| `board/tests/pins/device_pin_reserved.STM32-L476RG_raw.golden_fail` | 36 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_reserved.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/device_pin_runtime_bad_pin.STM32-L476RG_raw.scout` | 2 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_runtime_bad_pin.silica` | 31 | board |  | board pin test program |
| `board/tests/pins/device_pin_runtime_bad_pin.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_through_actor.STM32-L476RG_raw.scout` | 3 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_through_actor.silica` | 51 | board |  | board pin test program |
| `board/tests/pins/device_pin_through_actor.wait_for_exit` | 1 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_wrong_arity.STM32-L476RG_raw.golden_fail` | 31 | board |  | pin test golden / marker |
| `board/tests/pins/device_pin_wrong_arity.silica` | 11 | board |  | board pin test program |
| `board/tests/pins/hand/README.md` | 103 | board |  | doc |
| `board/tests/pins/hand/device_grounded_pa6.silica` | 389 | board |  | board pin test program |
| `board/tests/pins/hand/device_power_pa6.silica` | 271 | board |  | board pin test program |
| `board/tests/pins/hand/device_twopin_pa6_drives.silica` | 373 | board |  | board pin test program |
| `board/tests/pins/hand/device_twopin_pa7_drives.silica` | 303 | board |  | board pin test program |
| `board/tests/pins/hand/repro_state_record_case_arm.silica` | 95 | board |  | board pin test program |
| `board/tests/pins/hand/unbuilt/device_twopin_pa6_pa7.silica.combined` | 484 | board |  | pin test golden / marker |
| `board/tests/pins/lib/device_pin_sweep.silica` | 153 | board |  | board pin test program |
| `board/tests/pins/pin_outside_device_module.STM32-L476RG_raw.golden_fail` | 28 | board |  | pin test golden / marker |
| `board/tests/pins/pin_outside_device_module.silica` | 11 | board |  | board pin test program |
| `board/tests/smoke_actor/main.S` | 70 | board |  | hand-written smoke image |
| `board/tests/smoke_return42/main.S` | 94 | board |  | hand-written smoke image |
| `board/tests/smoke_return42/out/smoke_return42.bin` | 0 | board |  | built artifact tracked in git |
| `board/tools/build_image.sh` | 184 | mixed | +1/-1 | Arm toolchain (ISA) + L476 linker scripts (chip) + image rules (board) |
| `board/tools/compare_sout.sh` | 37 | board |  | output comparison helper |
| `board/tools/list_runtime_stubs.sh` | 129 | mixed | +124/-10 | lists runtime symbol stubs (ISA) |
| `board/tools/run_in_qemu.py` | 351 | board |  | QEMU b-l475e-iot01a runner |
| `board/tools/run_on_board.py` | 417 | board |  | OpenOCD / ST-LINK loader and console runner |
| `board/tools/run_pin_tests.sh` | 91 | board |  | pin test driver |
| `board_pack.silica` | 514 | mixed |  | chip + board facts in one file: 87 non-comment lines naming chip/board |
| `constraints/constraints.silica` | 73 | ISA |  |  |
| `control/control.silica` | 131 | ISA | +24/-8 |  |
| `effects/emitter_effects.silica` | 144 | ISA |  |  |
| `emitter_core.silica` | 3399 | mixed | +143/-12 | ISA emitter + target_name, unsupported_prim_reason strings (platform) |
| `module_linkage.silica` | 682 | ISA | +3/-3 |  |
| `pack_descriptions.silica` | 46 | chip |  | tag to register-description module map (RM0351 modules) |
| `recursion/recursion_support.silica` | 230 | ISA |  |  |
| `shared/arm_float.silica` | 385 | ISA |  |  |
| `shared/arm_frame.silica` | 231 | ISA | +30/-0 |  |
| `shared/arm_isa.silica` | 835 | ISA |  |  |
| `shared/arm_mem.silica` | 467 | ISA | +3/-1 |  |
| `shared/arm_vr.silica` | 546 | ISA |  | VR homes; `.cpu cortex-m4 / .fpu fpv4-sp-d16` header is a chip flag |
| `shared/reg_conventions.silica` | 351 | ISA |  |  |
| `terms/call.silica` | 426 | ISA | +38/-2 |  |
| `terms/checked_int64_runtime_asm.silica` | 10 | ISA |  |  |
| `terms/const/const_atom.silica` | 36 | ISA |  |  |
| `terms/const/const_bool.silica` | 90 | ISA |  |  |
| `terms/const/const_default.silica` | 105 | ISA |  |  |
| `terms/const/const_dispatcher.silica` | 185 | ISA | +32/-1 |  |
| `terms/const/const_float16.silica` | 109 | ISA |  |  |
| `terms/const/const_float32.silica` | 99 | ISA |  |  |
| `terms/const/const_float64.silica` | 92 | ISA |  |  |
| `terms/const/const_int64.silica` | 101 | ISA |  |  |
| `terms/const/const_uint64.silica` | 101 | ISA |  |  |
| `terms/const/const_unit.silica` | 39 | ISA |  |  |
| `terms/ffi_foreign.silica` | 821 | ISA |  | AAPCS call block; `.error` label names the target |
| `terms/file_io_inline.silica` | 97 | mixed |  | ISA structure + platform fact "no filesystem" in `.error` text |
| `terms/let/let_dispatcher.silica` | 262 | ISA |  |  |
| `terms/let/let_float16.silica` | 88 | ISA |  |  |
| `terms/let/let_float32.silica` | 89 | ISA |  |  |
| `terms/let/let_float64.silica` | 89 | ISA |  |  |
| `terms/let/let_int64.silica` | 137 | ISA |  |  |
| `terms/let/let_narrow.silica` | 137 | ISA |  |  |
| `terms/let/let_tuple.silica` | 38 | ISA |  |  |
| `terms/ordering_identity_runtime_asm.silica` | 85 | ISA |  |  |
| `terms/prims/arithmetic.silica` | 155 | ISA |  |  |
| `terms/prims/bitwise.silica` | 52 | ISA |  |  |
| `terms/prims/comparison.silica` | 129 | ISA |  |  |
| `terms/prims/logical.silica` | 38 | ISA |  |  |
| `terms/prims/prims.silica` | 257 | ISA | +50/-4 | one `.error` label string names the target |
| `terms/prims/prims_actors.silica` | 1307 | ISA |  |  |
| `terms/prims/prims_atom.silica` | 84 | ISA |  |  |
| `terms/prims/prims_bool.silica` | 83 | ISA |  |  |
| `terms/prims/prims_checked_int64.silica` | 97 | ISA |  |  |
| `terms/prims/prims_collection_result.silica` | 124 | ISA |  |  |
| `terms/prims/prims_device.silica` | 319 | mixed |  | ISA lowering + `use board_pack` window check, "Register32 only", target label |
| `terms/prims/prims_float16.silica` | 109 | ISA |  |  |
| `terms/prims/prims_float32.silica` | 115 | ISA |  |  |
| `terms/prims/prims_float64.silica` | 115 | ISA |  |  |
| `terms/prims/prims_int64.silica` | 123 | ISA |  |  |
| `terms/prims/prims_list.silica` | 619 | ISA |  |  |
| `terms/prims/prims_memory.silica` | 813 | ISA | +49/-13 |  |
| `terms/prims/prims_memory_spaces.silica` | 268 | mixed |  | ISA lowering + chip reason (no cache) + board name string |
| `terms/prims/prims_narrow.silica` | 137 | ISA |  |  |
| `terms/prims/prims_ordering_identity.silica` | 143 | ISA |  |  |
| `terms/prims/prims_pin.silica` | 186 | mixed |  | ISA call lowering + board pin table via `use board_pack` (board_name, pin_class) |
| `terms/prims/prims_record.silica` | 821 | ISA |  |  |
| `terms/prims/prims_string.silica` | 149 | ISA |  |  |
| `terms/prims/prims_transport.silica` | 201 | ISA |  |  |
| `terms/prims/prims_tuple.silica` | 605 | ISA | +9/-5 |  |
| `terms/prims/prims_uint64.silica` | 99 | ISA |  |  |
| `terms/print_atom_inline.silica` | 257 | ISA |  |  |
| `terms/print_bool_inline.silica` | 162 | ISA |  |  |
| `terms/print_char_inline.silica` | 149 | ISA |  |  |
| `terms/print_float16_inline.silica` | 102 | ISA |  |  |
| `terms/print_float32_inline.silica` | 106 | ISA |  |  |
| `terms/print_float64_inline.silica` | 106 | ISA |  |  |
| `terms/print_int16_inline.silica` | 186 | ISA |  |  |
| `terms/print_int32_inline.silica` | 186 | ISA |  |  |
| `terms/print_int64_inline.silica` | 193 | ISA |  |  |
| `terms/print_int8_inline.silica` | 186 | ISA |  |  |
| `terms/print_string_inline.silica` | 279 | ISA |  |  |
| `terms/string_concat_mmap_nomte.silica` | 48 | ISA |  |  |
| `terms/string_eq_mmap_nomte.silica` | 36 | ISA |  |  |
| `terms/string_length_mmap_nomte.silica` | 33 | ISA |  |  |
| `terms/string_predicates_mmap_nomte.silica` | 38 | ISA |  |  |
| `terms/string_substring_mmap_nomte.silica` | 72 | ISA |  |  |
| `terms/term_aggregate_helpers.silica` | 705 | ISA |  |  |
| `terms/term_call_helpers.silica` | 50 | ISA |  |  |
| `terms/term_case_patterns.silica` | 1108 | ISA | +3/-0 |  |
| `terms/term_child_spec.silica` | 310 | ISA |  |  |
| `terms/term_emit_const.silica` | 31 | ISA |  |  |
| `terms/term_emit_kind_call.silica` | 539 | ISA | +23/-4 |  |
| `terms/term_emit_kind_call_tail.silica` | 315 | ISA | +39/-5 |  |
| `terms/term_emit_kind_case.silica` | 178 | ISA |  |  |
| `terms/term_emit_kind_compound.silica` | 33 | ISA |  |  |
| `terms/term_emit_kind_compound.silica.pre_chunk_bak` | 1308 | n/a |  | stale backup file tracked in git |
| `terms/term_emit_kind_compound_compare.silica` | 691 | ISA |  |  |
| `terms/term_emit_kind_compound_part1.silica` | 671 | ISA | +24/-4 |  |
| `terms/term_emit_kind_compound_part2.silica` | 463 | ISA | +45/-6 |  |
| `terms/term_emit_kind_compound_part3.silica` | 99 | ISA |  |  |
| `terms/term_emit_kind_let.silica` | 37 | ISA |  |  |
| `terms/term_emit_kind_let_named.silica` | 153 | ISA |  |  |
| `terms/term_emit_kind_let_named_tail.silica` | 140 | ISA |  |  |
| `terms/term_emit_kind_let_top.silica` | 144 | ISA |  |  |
| `terms/term_emit_kind_prim.silica` | 374 | ISA |  |  |
| `terms/term_emit_var.silica` | 68 | ISA |  |  |
| `terms/term_emitter.silica` | 290 | ISA |  |  |
| `terms/term_emitter.silica.pre_open_rec_bak` | 2760 | n/a |  | stale backup file tracked in git |
| `terms/term_emitter.silica.pre_peel_case_call_prim_bak` | 1120 | n/a |  | stale backup file tracked in git |
| `terms/term_let_helpers.silica` | 41 | ISA |  |  |
| `terms/term_message_copy.silica` | 1786 | ISA | +3/-2 |  |
| `terms/term_record_layout.silica` | 75 | ISA |  |  |
| `terms/term_reg_spill.silica` | 1266 | ISA | +134/-16 |  |
| `terms/term_sir_helpers.silica` | 200 | ISA |  |  |
| `terms/term_user_call_abi.silica` | 164 | ISA |  |  |
| `terms/term_user_call_helpers.silica` | 338 | ISA | +51/-34 |  |
| `terms/var.silica` | 1164 | ISA |  |  |
| `transport_pack.silica` | 79 | board |  | transports the board release provides |

## 5. What I could not verify

- The plan's staged `difflib` shares for the AArch64 pair (not re-measured, section 2.3).
- The plan's `linux_x86_64` vs `ESP32-S3_raw` normalised number (4,351): my rule gives 4,086 on the same commit as the plan, so
  the tip's 4,449 is on my rule and is comparable to 4,086, not to 4,351.
- The classification of the runtime `.S` files is a grep-and-header classification, not a review (section 4). The plan hands
  that to Opus.
- Which of the 18 changed ISA compiler units change emitted assembly for a given trial: the diff is source-level only. The
  gate is the byte-identical-assembly comparison of design §14, and it can only be run once someone builds.
- Whether any tracked script, Makefile or workflow reads the three stray `*_bak` files, `emitter/Makefile` or `RP2350_raw`.
- The branch state: `clear-on-release` tip `0da10e5e76` was read as of 2026-12-05. If it moves before it merges, run
  `inventory.sh clear-on-release` again; the script and the classifier are written to be re-run unchanged.
- Whether `origin/main` on this machine is current: `git diff origin/main...clear-on-release` used the local
  `origin/main` ref (`6d47b6142f`) without a fetch.
