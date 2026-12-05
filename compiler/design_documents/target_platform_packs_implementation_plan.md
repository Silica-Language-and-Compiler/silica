# Target platform packs: implementation plan

**Status:** Plan, 2026-12-05. Not started. Work starts after the `clear-on-release` branch merges into `main`.
Lee decided Q1-Q4, Q11, Q12 and Q14 the same day (§8); the steps below follow those answers.

**Implements:** [target_platform_packs_design.md](target_platform_packs_design.md) §14 (the conversion plan), step by
step. The design decides *what*; this plan says *how*, in which order, who does each piece, and how each step is
proved. Where this plan finds that the code does not fit the design as written, it says so and raises an open
question (§8). It does not decide those questions.

**Measured on:** branch `platform-pack-reference-examples` at `5ed271d7aa`. The emitter sizes match the design's
`4bd8e65545` numbers exactly (Appendix A.1). Step 1 measures again after `clear-on-release` merges, because that
branch changes the runtimes of all five emitters.

---

## 0. Summary

The five supported compilers are converted one at a time into an ISA layer plus a platform pack. Each conversion
step must leave the compiler's output unchanged: the same assembly, byte for byte, for every trial on that target,
compared with the compiler built from the commit before the step. Hosted targets also re-reach their fixed
points; raw targets also pass their full emulator and board runs.

Three findings from the code shape the plan:

1. **Selecting layers needs only a small build change.** Today `topo_silica_config.sh` makes every `.silica`
   file under `emitter/<TARGET>/` a compiler unit, and module names are flat file basenames. A short file,
   `emitter/<TARGET>/target.layers`, that lists the directories of the target's ISA layer, platform pack and
   shared modules is enough. Every current name stays (§3).
2. **The two raw emitters already share one emitter body.** `STM32-L476RG_raw` and `ESP32-S3_raw` were built as
   an AArch64-shaped emitter over virtual registers, with the instruction set in five helper modules
   (`shared/arm_*` and `shared/xt_*`). Of the 116 compiler files the two have in common, 100 are identical in code
   once the helper modules have one generic name (Appendix A.3). So steps 2 and 3 can remove real duplication
   with no change in output.
3. **The Mac and Linux AArch64 runtimes cannot be merged byte-identically as they stand.** Their runtime
   assembly is held in Silica strings, and the emitted text differs in more than OS facts. The comments inside
   the emitted assembly differ (2,697 changed lines). The actor control block layout differs by one word
   (`mov w1, #624` on the Mac, `#632` on Linux). One file has drifted in algorithm (Appendix A.2). Step 4
   therefore needs alignment commits first. They change the assembly but not the behaviour, which the design's
   gate does not allow inside a conversion (open question Q1).

Steps, in order: 1 inventory and gate tooling; 2 the Nucleo; 3 the ESP32-S3 (with the shared raw body); 4 the Mac
and Linux AArch64 (alignment, then conversion); 5 Linux x86-64; 6 to 8 the new targets. Vector types come after
step 5 (§6).

---

## 1. Preconditions and rules

| Rule | Source |
| --- | --- |
| Starts after `clear-on-release` merges. This plan does not touch that work. | design §14 "Conditions" |
| Every current name is kept: `emitter/<TARGET>` directory names, compiler binary names, golden names (`golden-name-for-target`), CI shards, release assets. | design §14; `project_makefiles/platform/platforms.mk:23-46`; `.github/scripts/trial_matrix.py:34-46` |
| One target at a time. Feature work on that target's emitter pauses during its step. | design §14 |
| A conversion commit changes no output. A change in output is its own commit with its own gate. | design §14 "The gate" |
| Compile memory is measured before and after each step. | design §14; §4.5 here |
| Fable (or Opus when Fable is out) writes compiler code: every `.silica` under `compiler/src` that is emitter, runtime or front end, and the board runtime `.S` files. Fable does not build. | `.claude/skills/silica_building/SKILL.md` "Who does what" 2 |
| Haiku runs every build, trial run, gate script, emulator run, board run, fixed point and RSS measurement. | SKILL.md 1 |
| Sonnet writes and changes scripts, Makefiles, the trial harness and docs, and judges every result. Opus does this when judgement beyond Sonnet is needed. | SKILL.md 3, 4 |
| Only one agent builds or compiles on a machine at a time. Board runs are console-only and announced. | SKILL.md "Rules every agent keeps" |
| Fixed points: Lee gave standing permission (2026-12-05, Q12) for the fixed point at each hosted step's gate in this conversion; outside those gates the rule stays "no fixed point unless Lee asks". | SKILL.md; design §14 |
| Profiler off for fixed-point builds (`SILICA_RAM_PROFILE=0`). | memory: no RAM profiler in final builds |

In the tables below, "Fable" means Fable or Opus. "Lee" marks a review or decision.

---

## 2. What the code looks like today

### 2.1 How a build selects its emitter

- `compiler/src/emit_target.mk:14` finds the allowed targets from the directory names under `emitter/`.
  `check-target` (`:66-90`) requires `emitter/<TARGET>/emitter_core.silica`. The build directory is
  `compiler/build/<TARGET>/` (`:57`).
- `compiler/src/topo_silica_config.sh:70-86` (`list_units`) makes the membership of the build: every `.silica`
  outside `emitter/`, `build/` and `build_flavor/`; the `.silica` files directly in `emitter/`; one
  `build_flavor/<flavor>/`; everything under `emitter/<TARGET>/` except its `board/` and `ladder/` subtrees
  (`:79`); and `lib/`.
- Module names are file basenames. Two units with the same basename fail the build
  (`topo_silica_config.sh:120-124`). This is why generic names such as `emitter_core`, `board_pack`,
  `reg_conventions` and `transport_pack` work: exactly one copy is in each build.
- `compiler/src/Makefile:286` refreshes the membership list at parse time. `:306-318` writes
  `silica.config.compiler`; `:314` checks that `emitter/<TARGET>/` holds `.silica` files. `:380-392` (`stage`)
  links each unit into the build directory under its relative path. `:477` (`FIND_UNIT_FILES`) prunes the other
  `emitter/<other>/` trees.
- `compiler/tools/unit_cache.sh` decides what to recompile by content. Its manifest is keyed by unit path, with
  the target and the host compiler's sha256 as context. A moved file is a new unit path, so it is recompiled once.
- Front-end code calls the emitter by generic module name: `sir_generator/sir_target_verify.silica` `use`s
  `emitter_core` and `transport_pack`.

### 2.2 Inventory in one table

Full method and numbers: Appendix A. "Compiler units" excludes `board/` and `ladder/`, which are not compiled
into the compiler.

| Emitter | Compiler units | Lines | All `.silica` (design §2) | Board runtime (`board/runtime/*.S`, `*.ld`) |
| --- | ---: | ---: | ---: | ---: |
| `apple_silicon_mac` | 122 | 54,164 | 122 / 54,164 | none |
| `linux_aarch64` | 123 | 54,727 | 123 / 54,727 | none |
| `linux_x86_64` | 129 | 58,646 | 144 / 59,199 | none |
| `ESP32-S3_raw` | 121 | 37,644 | 180 / 69,352 | 19,167 lines |
| `STM32-L476RG_raw` | 121 | 36,663 | 152 / 39,022 | 15,196 lines |

| Pair (compiler units) | Identical | Differ | Changed lines (`diff`) | Only in first / second |
| --- | ---: | ---: | ---: | --- |
| `apple_silicon_mac` vs `linux_aarch64` | 37 | 85 | 13,102 | 0 / 1 |
| `STM32-L476RG_raw` vs `ESP32-S3_raw` | 44 | 72 | 3,497 | 5 / 5 (the ISA helper modules) |
| `linux_aarch64` vs `linux_x86_64` | 36 | 87 | 37,023 | 0 / 6 |
| `apple_silicon_mac` vs `STM32-L476RG_raw` | 19 | 93 | 6,643 | 10 / 9 |

Only 18 files (3,395 lines) are identical in all five emitters (Appendix A.1).

### 2.3 Findings that shape the plan

1. **A shared raw body.** The raw emitters keep AArch64 meaning at every emit site and call five helper modules
   for instruction selection. `STM32-L476RG_raw/shared/arm_isa.silica:19-24` says so: "Every emitter site that
   used to build an AArch64 line calls one of these instead ... so the sites are the ESP32-S3_raw emitter's
   unchanged". The Thumb-2 helpers even export the Xtensa names (`xt_add`, `xt_movi`, ...). Their export lists
   match except for 5 extra exports on the Thumb-2 side (Appendix A.3). After renaming `arm_*` to `xt_*`, 52 more
   files become identical, and 4 more differ only in Silica comments. That leaves 16 files that really differ:
   pack tables (`board_pack`, `transport_pack`, `pack_descriptions`), ISA code (`ffi_foreign`, `control`, barrier
   and helper strings), target labels in diagnostics, and two cases of real drift. `linux_x86_64` is built the
   same way (`shared/x86_*`) but has drifted further: 4,351 lines still differ from the ESP32-S3 body after the
   same normalisation.
2. **The AArch64 pair, classified by what would remove each changed line** (Appendix A.2; staged `difflib`
   count of 13,950 lines):

   | Kind of difference | Lines | Share | Becomes |
   | --- | ---: | ---: | --- |
   | Silica `//` comments in the emitter source | 3,100 | 22% | nothing (no output) |
   | Symbol decoration (`_silica_rt_x` vs `silica_rt_x`, `_malloc` vs `malloc`) | 4,734 | 34% | pack table (object format) |
   | Relocation syntax (`sym@PAGE` / `@PAGEOFF` vs `sym` / `:lo12:sym`) | 1,696 | 12% | ISA layer, from the pack's object format |
   | Comments and `.loh` hints *inside the emitted assembly* | 2,697 | 19% | alignment needed (Q1, Q3) |
   | Sections, directives, OS API names, syscalls, struct offsets, TLS register, drift | 1,723 | 12% | tables, text hooks, alignment |

   Of the last row: sections 193, OS API names and calls 443 (`os_unfair_lock_lock` vs `silica_rt_lock_lock`, ...),
   immediates and offsets 227 (control block size, `sigaction` and `ucontext` offsets), syscalls 28, TLS 2 (`tpidrro_el0`
   vs `tpidr_el0`), and 817 other. "Other" includes 265 lines in two drifted files: `atoms/string_literal_pool.silica`
   (a `wbt_map` index on the Mac, a list on Linux, with a record-type ripple into about ten files) and
   `atoms/float32_literal_pool.silica` (Linux emits bit patterns because GNU as rejects an out-of-range
   `.single`; Apple's assembler does not). `emitter/linux_aarch64/README.md` already tabulates the Darwin-to-ELF
   differences; it is the first draft of the macOS and Linux pack interface.
3. **The hosted runtime is assembly in Silica strings.** The Mac's twelve `*_asm*.silica` files hold 20,798
   lines. `terms/prims/prims_actors_runtime_asm.silica` alone is 9,291 lines in 37 functions of large string
   literals (`actor_rt_asm_chunk_0` at line 147, and so on). The emitted text carries many comments: the Mac's
   use `;`, column-aligned; Linux's use `//`, with different spacing and fewer lines. No table can reproduce
   these byte for byte without carrying the comments themselves.
4. **`board_pack.silica` is also a user module.** Three trial suites compile
   `emitter/ESP32-S3_raw/board_pack.silica` and the generated descriptions under `board/pack/` as program
   sources: `trials/device_actor_addition/Makefile:40-48`,
   `trials/error_enforcement_addition/device_led_row_constant_heap_trial/Makefile` and
   `trials/transport_board_addition/Makefile`. Any edit to that file changes those trials' `.sams`. Its path also
   appears in three `.golden_fail` files, including the two Linux ones.
5. **Board paths are in error goldens.** 27 `.golden_fail` files embed `emitter/ESP32-S3_raw/board/pack/...` (108
   occurrences) or `board/apps` (24). Outside `.md` files, 61 files hold 231 references to
   `emitter/<raw target>/board` (scripts, Makefiles, `trials/targets/*.conf` `TARGET_BOARD_DIR`,
   `.github/scripts/install_stm32_emulator.sh:102`). Moving `board/` changes diagnostics and many scripts.
6. **Hidden twins, and stale twin comments.** `ESP32-S3_raw/board/runtime/rt_device.S:18-21` says its window
   table is "the run-time twin of the emitter's board pack ... When one table changes, the other changes". On
   the Nucleo the same check lives in `board/runtime/rt_support.S` (it defines `silica_rt_map_device_check`), yet
   `STM32-L476RG_raw/board_pack.silica:27` names `rt_device.S`, which that target lacks. Both board packs name a
   pin-table twin `board/runtime/rt_pin.S` (`ESP32-S3_raw/board_pack.silica:711`, `STM32-L476RG_raw/board_pack.silica:413`)
   that exists on neither target. The twin inventory must come from the code, not the comments.
7. **The E2220 channel is one emitter function.** `sir_generator/sir_target_verify.silica:57-82` asks
   `emitter_core@unsupported_prim_reason` for each call and prim, and reports E2220 (or E2410 for a wire-protocol
   reason) with `emitter_core@target_name()`. Each emitter hard-codes both: for example
   `apple_silicon_mac/emitter_core.silica:3001-3028` (devices and pins refused) and
   `STM32-L476RG_raw/emitter_core.silica:3179-3204` (file io refused, with the text
   "STM32-L476RG: file io is not supported ...").
8. **ESP32-S3 PIE use is on `clear-on-release`, not here.** On that branch `rt_start.S` sets CPENABLE bit 3 and runs
   `ee.zero.q q0` on each core (lines 143-146, 430-431), and says q0 "only ever holds zero" (lines 56-60). The
   frame clear in `rt_actors.S` (1245-1257), `rt_heap.S` and the emitted code in `terms/prims/prims_memory.silica:399`
   use `ee.vst.128.ip q0`. None of this is on `main` or on this branch.
9. **"Chip module" already means something else.** `board_pack@chip_module_name()` returns the physical module
   ("ESP32-S3-MINI-1-N4R2"; on the Nucleo "stm32l4"). No compiler unit calls it.

---

## 3. The selection mechanism

### 3.1 `emitter/<TARGET>/target.layers`

D2 says `emitter/<TARGET>` becomes "the short file that names the target's ISA layer and pack". The plan keeps
`emitter/<TARGET>/` as a **directory** and adds one short file in it, because the directory carries the
allowed-target list (`emit_target.mk:14`), the CI shard names and `board/` (§2.3 items 4-5). Q8 asks Lee to confirm.

Format, one directive per line, `#` comments, paths relative to `compiler/src/`:

```
# emitter/STM32-L476RG_raw/target.layers
isa     isa/thumb2
pack    platforms/nucleo_l476rg
shared  isa/vreg_common
shared  platforms/chip_stm32l476
```

- `isa`: exactly one. `pack`: exactly one. `shared`: zero or more directories of modules that more than one
  target uses: the raw body shared by two ISA layers, a chip module, OS modules shared by two hosted packs.
- The layer directories live under `compiler/src/isa/` and `compiler/src/platforms/` if D2 is taken as
  recommended. If Lee keeps everything under `emitter/`, only the paths in these files change. The mechanism does
  not depend on D2.
- Units still left in `emitter/<TARGET>/` (for example `board_pack.silica`, which stays put during the
  conversion; Q4) stay members, as today.
- A target with no `target.layers` builds exactly as today. Targets are converted one at a time.

### 3.2 Build changes (Sonnet; Makefiles and bash)

| File | Change |
| --- | --- |
| `compiler/src/topo_silica_config.sh` `list_units` (`:70-86`) | If `emitter/$TARGET/target.layers` exists, add every `.silica` under each listed directory. Prune the non-compiler subtrees (`board/`, `ladder/`, `runtime/`, `pack/`, `tools/`, `apps/`, `tests/`) in every listed directory, as `:79` does for `emitter/$TARGET`. Fail on an unknown directive, a missing directory, or a directory listed twice. The basename-duplicate check (`:120-124`) is unchanged and catches any collision. |
| `compiler/src/emit_target.mk` `check-target` (`:87-90`) | Require `emitter_core.silica` in the membership, not in `emitter/$TARGET/`. Validate `target.layers` when present. |
| `compiler/src/Makefile:286`, `:302-318` | Make the membership list depend on `target.layers` and on the listed directories, so adding a file there regenerates the config. The check at `:314` accepts units under the listed directories. |
| `compiler/src/Makefile:477` `FIND_UNIT_FILES` | Prune unselected `isa/*` and `platforms/*` directories as well as other `emitter/*` trees. |
| `compiler/tools/unit_cache.sh` | No change. Moved units recompile once (new paths); orphan `.sams` and `.iface` files are already removed (`Makefile:366`). |
| `programmer_tools/sync_excludes.sh` | No change: sync is exclude-based, so new directories reach pix and nix. |

### 3.3 Module naming rules

All module names share one flat namespace (§2.1), so the names follow fixed rules:

| Role | Name | Example |
| --- | --- | --- |
| Entry module of a platform pack: tables the ISA layer asks | generic, one per build | `platform_pack` |
| Object-format and assembler facts of the pack | generic | `asm_dialect` |
| Raw board facts already used by the emitters | generic, unchanged | `board_pack`, `transport_pack`, `pack_descriptions` |
| ISA instruction-selection helpers used by the shared raw body | generic | `isa_ops`, `isa_vr`, `isa_mem`, `isa_float`, `isa_frame` (today `arm_*` / `xt_*`) |
| A module another pack may reuse: chip module, OS module | specific | `stm32l476_chip`, `esp32s3_chip`, `macos_os`, `linux_os` |
| Per-ISA hook bodies of a multi-ISA OS pack | specific | `linux_aarch64_hooks`, `linux_x86_64_hooks` (Q6) |

This is what the design's M4 sketch needs (§16.3: `_ -> pack_macos_m1@has_feature(f)`). The M4 pack has its own
generic `platform_pack` and calls the macOS pack's specifically named modules, listed as `shared` in its
`target.layers`.

### 3.4 How the ISA layer asks the pack

- **Tables** are flat `case` functions in `platform_pack` or `asm_dialect` (design §6 rule 1). For example:
  `target_name()`, `diag_label()`, `has_feature(atom)`, `feature_absent_reason(atom)`, `object_format()`
  (`:macho` or `:elf`), `c_symbol(name)`, `section(atom)`, `comment_prefix()`, `arch_directive()`.
- **The ISA layer turns pack facts into ISA syntax.** Relocation syntax is ISA-specific (`:lo12:` exists only on
  AArch64 ELF; x86-64 uses `[rip + sym]`), so the aarch64 layer builds `sym@PAGEOFF` or `:lo12:sym` from
  `asm_dialect@object_format()`. Asking for a fact of the pack is allowed; asking which platform it is on is not
  (design §6 rule 4).
- **Code hooks are text during the conversion.** A hook that is a `bl silica_plat_*` call where inline code was
  before changes the assembly, so the conversion cannot introduce one. During the conversion a code hook is a
  pack function that returns the exact assembly text spliced in where it was. Symbol hooks (`silica_plat_*`) come
  later, as deliberate changes (Q7). Board runtimes are `.S` files whose functions are already called by
  symbol; their symbols keep their names during the conversion, and the pack's interface comment maps each
  design hook to the current symbol.
- **E2220 through flags.** `unsupported_prim_reason` moves into the ISA layer's `emitter_core` and reads
  `platform_pack@has_feature(:devices)`, `(:pins)` and `(:filesystem)`. The text comes from
  `platform_pack@feature_absent_reason(...)`, so every current diagnostic stays byte-identical (the `.golden_fail`
  files hold these texts). `target_name()` (`emitter_core.silica:3026` and its copies) answers from
  `platform_pack@target_name()`. Vector types later add flags to the same function (§6).

### 3.5 Twins made build-enforced (design §11.4)

Board pack tables are flat `case` functions with literal arms, so a script can read them without the compiler.

- `platforms/<pack>/tools/check_twins.sh` (Sonnet) reads `window_base(i)` and `window_size(i)` from
  `board_pack.silica` and the `.word` rows of the runtime window table (`rt_device.S` on the ESP32-S3,
  `rt_support.S` on the Nucleo), and fails on any difference. It does the same for the pin table and its runtime
  copy, once step 1 has found where that copy really is (§2.3 item 6).
- It runs from `board/tools/build_image.sh --prepare` and as a CI step. It reads no compiler output, so the
  board shards' runners need no host compiler.
- Generating the `.S` table from the Silica table is the stronger form. It can follow later (an `#include`d
  `rt_windows.inc`); the check alone already meets "checked by the build".

---

## 4. The gate tooling

All scripts are bash or Python, written by Sonnet, run by Haiku, in a new directory
`programmer_tools/conversion_gate/`, with a README.

### 4.1 Why a scratch worktree

The gate compares the old and new compilers on the same trial tree. A hosted run writes `.sams`, `.iface` and
`.<key>.sout` files beside the trial sources. A board run writes its `.sams` into
`trials/.target/<target>/<suite>/src/`. Two runs in one tree would mix outputs and share `.iface` caches. So each
gate run uses its own `git worktree add --detach` of the commit under test, outside the main checkout, and
cleans it between the old and new runs.

### 4.2 Scripts

| Script | What it does |
| --- | --- |
| `gate_baseline.sh --target T --compiler OLD --tree W --out B` | In worktree `W`, runs the whole tree with compiler `OLD`. Hosted: `make -C trials integrate TRIAL_TARGET=host SILICA_TARGET_PROMPT=0 SILICA_COMPILER=OLD`. Raw: `SILICA_BOARD_EMULATOR=qemu make -C trials integrate TRIAL_TARGET=T BOARD_SILICA_COMPILER=OLD`. Then it copies every `.sams`, every `.cur_fail` and every `<trial>.<key>.sout` into `B/asm/`, `B/diag/` and `B/out/` with their relative paths, plus the integrate report and the compiler's sha256 and source commit. |
| `gate_install_expected.sh --target T --from B --tree W` | In the scratch worktree only: writes each baseline `.sams` as that trial's assembly golden (`.ascomp` on the Mac, `.<golden name>.ascomp` elsewhere, the name from `make -s -f project_makefiles/platform/platforms.mk golden-name-for-target TARGET=T`). The harness's own `TRIAL_CHECK_ASCOMP=1` comparison then checks the new compiler against the old one, which is the form design §14 names. |
| `gate_compare.sh --target T --compiler NEW --tree W --base B --out N` | Cleans `W` (`make -C trials clean`, which also drops `.iface` files), runs the whole tree with `NEW` and `TRIAL_CHECK_ASCOMP=1`, harvests into `N`, then compares `B` with `N`: assembly byte for byte, diagnostics byte for byte, run output byte for byte except trials marked `.scout.multiset` or using a normalising compare script (those are judged by the harness's pass or fail). It writes `gate_report.<target>.txt` with identical, differing (first lines of each diff), missing and extra counts, and exits non-zero on any difference. |
| `gate_compare.sh --ignore-comments` | Only for the alignment steps of §5.4 and §5.5, never for a conversion commit. It strips assembly comments and `.loh` lines with the target's comment syntax before comparing, so the report shows only non-comment differences. |
| `gate_compile_only.sh` | The fast loop for development. Raw: runs `trials/targets/board_suite.sh` in its existing compile-only mode (`BOARD_ASCOMP_GEN=dry`, `board_suite.sh:193-197`, as `gen_board_ascomp.sh` does) for the old and new compilers into two work directories, then diffs the `.sams`. That mode skips compile-failure trials (`board_suite.sh:761`), so Sonnet adds a `BOARD_COMPILE_ONLY=1` mode that compiles failure trials too and writes `.cur_fail` into the work directory only. Hosted: needs a compile-only switch in `trials/silica_compiler.mk` (proposed `TRIAL_COMPILE_ONLY=1`). Whether every suite's makefile supports it is unverified. |
| `gate_images.sh --target T` | For steps that move or split board runtime `.S` files. Builds every program trial's image with the old and the new runtime layout and compares `objcopy -O binary` output, so paths and debug data cannot hide a difference. Keeps the link order of `build_image.sh` (`STM32-L476RG_raw/board/tools/build_image.sh:119`). |
| `gate_topo.sh` | No build. For all five targets, runs `topo_silica_config.sh --list-units` and the ordered list, and records basename, path and sha256 per unit. Before and after a build-system change: identical. Before and after a pure move: the same basenames with the same content hashes. |
| `compare_ram_profiles.py OLD.tsv NEW.tsv` | Joins two `benchmarking/memory_use_reports/data/*.tsv` files by module basename (paths change when files move), and prints the largest units, the maximum peak, total units and total seconds, with the differences (§4.5). |

Self-test, part of step 1: `gate_compare.sh` with OLD = NEW must report zero differences. Run with a known
different compiler (the previous published one), it must report differences.

### 4.3 Per target

| Target | Where it runs | Old compiler | Run output gate |
| --- | --- | --- | --- |
| `apple_silicon_mac` | the Mac | fresh normal build of the step's base commit, copied to `$GATE/apple_silicon_mac/old/` | host run |
| `linux_aarch64` | pix, over ssh after `sync_to_hosts.sh --apply --targets linux_aarch64` | fresh build on pix | host run on pix |
| `linux_x86_64` | nix | fresh build on nix | host run on nix (default `JOBS`; `-j8` hits the pid limit) |
| `STM32-L476RG_raw` | the Mac (macOS cross compiler) | fresh cross build | `qemu-system-arm`, then the Nucleo (announced, console-only) |
| `ESP32-S3_raw` | the Mac | fresh cross build | Espressif QEMU, then both boards (announced, console-only) |

After the local gate passes, the published compilers and the CI Trials workflow follow the skill's fix flow
(SKILL.md "How a compiler fix flows" 4-6). CI checks run output only; the assembly gate is local.

### 4.4 Expected run times

The repository records these. Total gate time per step is unknown until step 1 measures it.

| Item | Recorded | Source |
| --- | --- | --- |
| A compiler build | "takes twenty minutes" | `docs/build-and-test.md:126-127` |
| A whole-tree trial run | "takes hours" | `docs/build-and-test.md:127` |
| A fixed-point chain | "hours per machine" | `docs/build-and-test.md:206` |
| `ESP32-S3_raw`, last local run | 11,248 checks, `elapsed: 11m 38s` (2026-12-05). The report does not say whether QEMU or the boards ran it: unverified. | `trials/.integrate_report.ESP32-S3_raw` in the main checkout (gitignored) |
| `ESP32-S3_raw`, board time per suite | 88 suites, 39,352 s in total (about 10.9 board-hours; two boards share them) | `trials/.target/ESP32-S3_raw.suite_times` in the main checkout (gitignored) |
| Board trial | "about 1 to 3 seconds on the board"; a whole-tree board run "takes hours" | `trials/targets/README.md` "What a board run does" |

Each step's gate is at least two whole-tree runs per affected target (old and new) and one build of each
compiler. The baseline run can be reused for every commit of a step, because the trial tree does not change.

### 4.5 Compile memory

- Every compiler build writes a per-unit profile through `programmer_tools/ram_profile_unit.sh` into
  `benchmarking/memory_use_reports/data/<UTC>_<compiler>.tsv` (columns: unit, lines, bytes, exit, seconds,
  `peak_footprint_MB`), unless `SILICA_RAM_PROFILE=0` (`compiler/src/Makefile:77`, `:431`;
  `benchmarking/memory_use_reports/README.md`). `make -C compiler/src ram-compare` (`Makefile:167`) prints the
  largest units.
- Lee's measure is the physical footprint of the compiler building itself: under 4 GB, with no more than 30
  seconds of swapping (memory note "Compiler memory for Pi 5", 2026-10-28). Per-unit peaks alone do not show
  whole-compile growth.
- Per step: one profiled clean build of each affected compiler before (base commit) and after (step end), in a
  fresh build directory rather than a `make clean` of a shared one. Record the whole-build peak footprint, the
  wall time, and `compare_ram_profiles.py` output. Any growth of the largest unit or of the whole-build peak
  blocks the step until Lee rules on it.
- Recorded today, as a reference: the largest emitter unit in `20261028T1927Z_silica-compiler-4a63c6254fb6.tsv`
  is `emitter/apple_silicon_mac/terms/term_emit_kind_compound_part3.silica` at 791.4 MB; in
  `20261120T162315Z_seed-compiler.tsv` it is `term_emit_kind_compound_compare.silica` at 842.9 MB.
- The runtime-string work of step 4 (§5.4, sub-step 4.4) is the main memory risk: splitting giant literals into
  `concat` chains with dialect calls can enlarge those units. Measure after each chunk.

---

## 5. The steps

Each step lists its work items in commit order. Every intermediate commit builds and passes the gate named on its
line. Rollback for every step: each step is one branch merged as one pull request. Reverting it restores the old
tree. Because no name changes, rollback of a published compiler is re-pointing its link to the previous numbered
binary with `binaries/install_compiler.bash` (the old binaries stay in `binaries/`).

Sizes are measured. Time per step is unknown.

### 5.1 Step 1: inventory and gate tooling

**Size:** five emitters, 616 compiler units, 241,844 lines (§2.2).

| # | Work item | Files | Model |
| --- | --- | --- | --- |
| 1.1 | Re-measure Appendix A on `main` after `clear-on-release` merges. Commit the measurement scripts so anyone can re-run them. | `programmer_tools/conversion_gate/inventory/` (from Appendix A.5) | Sonnet; Haiku runs |
| 1.2 | Classify every compiler unit of every emitter: ISA, platform, chip, shared raw body, mixed, drift. For the aarch64 pair, classify every hunk of the 12 runtime files: dialect table, ISA syntax from a pack fact, OS text hook, layout (control block, struct offsets), emitted comment, drift. | a new Appendix C table in the design document, or `compiler/design_documents/target_platform_packs_inventory.md` (Lee's choice) | Sonnet; Opus for the runtime hunks |
| 1.3 | Classify the board runtimes `.S` by file: thumb2 or xtensa ISA runtime, chip, board, mixed. Starting data: Appendix A.4. | same document | Sonnet; Opus for mixed files |
| 1.4 | Find every real twin (window tables, pin tables, `rt_defs.h` constants versus board pack constants) from the code. | same document | Sonnet |
| 1.5 | Write the gate scripts of §4.2 and their README. | `programmer_tools/conversion_gate/` | Sonnet |
| 1.6 | Self-test the gate scripts (OLD = NEW gives zero differences; a different compiler gives differences) on the Mac and on one raw target in QEMU. | none | Haiku runs; Sonnet judges |
| 1.7 | Baseline compile-memory profiles for all five compilers. | `benchmarking/memory_use_reports/data/` | Haiku |
| 1.8 | Lee answers the questions of §8 that block steps 2 to 4 (Q1-Q8). | none | Lee |

**Gate:** Lee's review of the inventory; the self-test of 1.6.

### 5.2 Step 2: `STM32-L476RG_raw` into `thumb2` + `nucleo_l476rg`, chip module `stm32l476`

**Size:** 121 compiler units, 36,663 lines; board runtime 15,196 lines in 17 `.S`, 2 `.ld` and `rt_defs.h`. No
trial compiles the Nucleo's `board_pack.silica` (checked: `git grep 'STM32-L476RG_raw/board_pack'` over trials,
examples and programmer_tools finds nothing), so it can move.

**Interface pieces introduced:** `target.layers`; `platform_pack` (identity, feature flags, absent-feature reasons);
`asm_dialect` (the raw ELF facts: sections, `.thumb_func`, `%function`); the chip-module pattern; the twin check.

| # | Work item | Files | Model | Gate for this commit |
| --- | --- | --- | --- | --- |
| 2.0 | Baseline: fresh cross build from the base commit; `gate_baseline.sh` in QEMU; memory profile. | `$GATE/STM32-L476RG_raw/` | Haiku | none |
| 2.1 | `target.layers` support (§3.2). No target uses it yet. | `topo_silica_config.sh`, `emit_target.mk`, `Makefile` | Sonnet | `gate_topo.sh`: all five targets unchanged. One incremental Mac build (Haiku) to prove the makefiles parse. |
| 2.2 | Pure move with `git mv`, no content edits: the Nucleo's compiler units into `isa/thumb2/`; `board_pack.silica`, `pack_descriptions.silica`, `transport_pack.silica` into `platforms/nucleo_l476rg/`; new `emitter/STM32-L476RG_raw/target.layers`. `board/` and `BOARD_DESCRIPTION.md` stay. | as listed | Fable (mechanical; Opus is enough) | `git diff -M100% --stat` shows renames only; `gate_topo.sh` same basenames and hashes; cross build; `gate_compile_only.sh` identical |
| 2.3 | `platform_pack.silica` for the Nucleo. Re-wire `emitter_core@target_name`, `unsupported_prim_reason`, the `.error` labels in `terms/file_io_inline.silica` and `terms/prims/prims.silica`, to ask it. | `isa/thumb2/emitter_core.silica` and the two files; `platforms/nucleo_l476rg/platform_pack.silica` | Fable | compile-only identical, including `.cur_fail` |
| 2.4 | Chip module: `platforms/chip_stm32l476/stm32l476_chip.silica` holds the chip facts (core count, clocks, SRAM map, peripheral windows, registers). `board_pack` keeps every export and answers chip rows by calling it. Board facts (pins wired, console UART, crystal) stay in `board_pack`. | as listed | Fable | compile-only identical |
| 2.5 | Board runtime split by whole file: ISA runtime to `isa/thumb2/runtime/`, chip runtime (vector table, clock and flash set-up) to `platforms/chip_stm32l476/runtime/`, board runtime (console, window and pin checks, transport, linker scripts) to `platforms/nucleo_l476rg/runtime/`. `build_image.sh` takes a list of runtime directories instead of `RT="$HERE/../runtime"` (`:55`) and keeps the `RUNTIME_SOURCES` order (`:119`). Mixed files move whole, to where most of their content belongs. Splitting a mixed file is a later commit, and only if `gate_images.sh` stays identical. | `.S` moves (Fable); `build_image.sh`, `list_runtime_stubs.sh` (Sonnet) | Fable, Sonnet | `gate_images.sh` identical for every program trial |
| 2.6 | Twin check (§3.5) for the window table in `rt_support.S`, and for the pin table once 1.4 has found its runtime copy. Correct the stale twin comments in `board_pack.silica` (comment-only edits). | `platforms/nucleo_l476rg/tools/check_twins.sh`, `build_image.sh`, `.github/workflows/trials.yml` | Sonnet (comments in `board_pack.silica`: Fable) | the check passes; a deliberately broken copy fails it; compile-only identical |
| 2.7 | Target sheet (design Appendix B) from `BOARD_DESCRIPTION.md`; first `REGISTRY.md` rows; README updates. | `platforms/nucleo_l476rg/target_sheet.md`, `compiler/src/platforms/REGISTRY.md` | Sonnet; Lee reviews the sheet | none |
| 2.8 | Full gate: `gate_compare.sh` in QEMU (assembly, diagnostics, output identical); the Nucleo board run (announced, console-only); memory compared; publish the cross compilers (macOS, and the linux-aarch64 cross compiler built on pix); CI Trials workflow on the branch. | none | Haiku runs; Sonnet judges | design §14 gate for step 2 |

### 5.3 Step 3: `ESP32-S3_raw` into `xtensa` + `esp32s3_ebadge`, chip module `esp32s3`

**Size:** 121 compiler units, 37,644 lines; board runtime 19,167 lines. About 100 files become shared with the
Thumb-2 layer (Appendix A.3).

**Interface pieces introduced:** the shared raw body (`isa/vreg_common/`, name open: Q5); generic ISA helper
names; a chip module that declares a feature (`:pie`) and a reserved register (q0); the first flag the ISA layer
reads to choose instructions.

| # | Work item | Files | Model | Gate for this commit |
| --- | --- | --- | --- | --- |
| 3.0 | Baseline for the ESP32-S3 in Espressif QEMU. The STM32 baseline from 2.8 is reused. | `$GATE/ESP32-S3_raw/` | Haiku | none |
| 3.1 | Generic helper names: rename `arm_isa`, `arm_vr`, `arm_mem`, `arm_float`, `arm_frame` (Thumb-2) and `xt_isa` ... `xt_frame` (Xtensa) to `isa_ops`, `isa_vr`, `isa_mem`, `isa_float`, `isa_frame`, and every `use` line and qualifier. The function names (`xt_*`) stay. | both trees | Fable | compile-only identical on both raw targets |
| 3.2 | Shared body: every file identical between `isa/thumb2/` and `emitter/ESP32-S3_raw/` after 3.1 moves to `isa/vreg_common/`. For the 4 files that differ only in Silica comments, keep one comment text. Both `target.layers` list `shared isa/vreg_common`. | as listed | Fable | compile-only identical on both |
| 3.3 | ESP32-S3 move: the remaining compiler units to `isa/xtensa/` (helpers, `ffi_foreign`, `control`, barrier and helper strings) and `platforms/esp32s3_ebadge/` (`platform_pack`, `transport_pack`, `pack_descriptions`). `board_pack.silica` **stays** at `emitter/ESP32-S3_raw/board_pack.silica`, unedited (§2.3 item 4; Q4). Files that differ by real drift (`terms/prims/prims_actors.silica` reply path; `terms/term_emit_kind_call.silica` FFI record shape, ESP32-S3 only) stay as separate per-ISA copies (Q13). | as listed | Fable | compile-only identical on both |
| 3.4 | ISA-layer barriers and helper strings that are literal assembly in the body (`effects/emitter_effects.silica`: `dmb sy` vs `memw`; `terms/prims/prims_memory.silica`; `terms/print_atom_inline.silica`; `module_linkage.silica` `SFRAME`) become `isa_ops` functions, so those body files can join `vreg_common`. Target labels in `.error` text come from `platform_pack@diag_label()`. | as listed | Fable | compile-only identical on both |
| 3.5 | Chip module `platforms/chip_esp32s3/esp32s3_chip.silica`: chip facts; `has_feature(:pie) -> true`; `reserved_vector_registers` naming q0. After `clear-on-release`, the PIE frame clear in the xtensa layer (`prims_memory.silica:399` on that branch) is emitted only when `platform_pack@has_feature(:pie)` is true: the same output for this pack. `board_pack` keeps its content (it is a trial input), so in this step the chip module adds facts and `board_pack` does not delegate to it. Delegation is a later deliberate change with refreshed goldens. | as listed | Fable | compile-only identical on both |
| 3.6 | Board runtime split by whole file, as 2.5, with `rt_board.S`, `rt_start.S` and `rt_vectors.S` classified per 1.3. `board/` stays. | `.S` (Fable), `build_image.sh` (Sonnet) | Fable, Sonnet | `gate_images.sh` identical |
| 3.7 | Twin check for `rt_device.S` and the pin table. | `platforms/esp32s3_ebadge/tools/check_twins.sh` | Sonnet | check passes; a broken copy fails |
| 3.8 | Target sheet from `board/PORT_TEST_BOARD_byu_idaho_v4.0_feb26.md`; registry rows. The sheet marks every conformance slot as **QEMU** or **board-only** (see "What QEMU cannot test on the eBadge" below). | `platforms/esp32s3_ebadge/target_sheet.md`, `REGISTRY.md` | Sonnet; Lee reviews | none |
| 3.9 | Full gate on **both** raw targets, because the shared body changed: `gate_compare.sh` in both emulators; both boards; memory; publish; CI. Then the board-only items below, as announced eBadge runs. | none | Haiku; Sonnet judges | design §14 gate for step 3, plus a repeat of step 2's |

**What QEMU cannot test on the eBadge (Lee, 2026-12-05).** The whole trial tree runs in Espressif QEMU (the CI
ESP32-S3 shards do so today, `SILICA_BOARD_EMULATOR=qemu`), and the board and QEMU share one skip list
(`trials/targets/ESP32-S3_raw.skip`, whose entries are heap limits, none emulator-only). The byte-identical
assembly comparison needs no execution, so it covers every program the compiler emits. What QEMU does not
exercise is the eBadge hardware, so these are **board-only conformance slots**, confirmed on the board after the
QEMU gate and never counted as covered by it:

| Board-only item | Where it lives | Run |
| --- | --- | --- |
| Pin builtins and the pin table | `board/tests/pins`, the pin twin of 3.7 | announced, console only |
| Device actors (`register_rwr` in the device worker) | `board/apps/device_lib` | announced, console only |
| Display, buttons, LEDs, buzzer | the sample apps (moved to silica-examples, `esp32-s3/`) | only while Lee watches |
| Wi-Fi, BLE and USB-serial-JTAG transports | `programmer_tools/transport_*` | announced; Lee's devices as the peers |
| Timing (timers, `monotonic_time`) | timer trials | the board run of 3.9 (QEMU follows the host clock) |
| Both LX7 cores and the PIE instructions the runtime uses | the whole board run of 3.9 | unverified in QEMU: confirm on the first QEMU run of 3.0 that both cores run and every `ee.*` the runtime emits is implemented; any gap becomes a board-only slot |

### 5.4 Step 4: `apple_silicon_mac` and `linux_aarch64` into `aarch64` + `macos_m1` / `linux`

**Size:** 122 + 123 compiler units; 85 differing files, 13,102 changed lines (`diff` count); runtime strings
20,798 lines per target.

**Interface pieces introduced:** `asm_dialect` for hosted packs; OS text hooks; per-ISA hook bodies of a
multi-ISA pack; the interface freeze (design §12).

Steps 4A and 4B depend on Q1. If Lee does not allow alignment commits, step 4 does only 4.1, 4.2, 4.5 and 4.7, and
the runtime strings move into each pack unmerged (§8, Q1 alternative).

| # | Work item | Files | Model | Gate for this commit |
| --- | --- | --- | --- | --- |
| 4.0 | Baselines: fresh builds on the Mac and on pix; `gate_baseline.sh` on both; memory profiles. | `$GATE/apple_silicon_mac/`, `$GATE/linux_aarch64/` | Haiku | none |
| 4.1 | `asm_dialect.silica` in each tree (still two copies): comment prefix, C-symbol decoration (replacing `ffi_foreign.silica:234` `mach_o_c_symbol`), section names, `.align` vs `.p2align`, the `.comm` form, the `.arch armv8.2-a+fp16` header, `.loh` (Mac only), and the assembler fact "rejects out-of-range `.single`". Re-write the non-runtime emitter code to call it, and add the inline `write` syscall text hook (`print_*_inline.silica`). Goal: the 73 non-runtime differing files become identical except drift. | both trees | Fable | `gate_compile_only.sh` identical on both |
| 4.2 | Output-neutral drift: take the Mac's `string_literal_pool` (with its record type in about ten files) into Linux; `float32_literal_pool` chooses decimal or bit pattern from the assembler fact of 4.1. | both trees | Fable | compile-only identical on both |
| **4A** | **Alignment (deliberate; needs Q1, Q2, Q3).** (a) Emitted runtime comments: removed from the emitted text on both targets, with the explanation kept as Silica comments (Q3, decided). (b) Control block layout: a pack table entry (Q2, decided): each OS pack gives its control block size and the offsets that differ, and the runtime text takes them from the table. The Mac keeps 624 and Linux 632, so this part emits the same bytes and needs no golden refresh. (c) Trailing-comment spacing. One commit per class. | runtime `*_asm*.silica` in both trees | Fable | run output identical (whole tree, both); `gate_compare.sh --ignore-comments` shows only the declared class; `.ascomp` refreshed under the golden rules (SKILL.md "Goldens"); fixed points on the Mac and pix (standing permission, Q12) |
| 4.3 | Re-baseline: the 4A compilers become the "old" compilers for 4B. | `$GATE/...` | Haiku | none |
| **4B** 4.4 | Runtime chunks, one commit per chunk function (37 in `prims_actors_runtime_asm`, then the others): each becomes one aarch64-layer function made of literal pieces, `asm_dialect` calls and OS text hooks from the pack: lock and unlock calls (`os_unfair_lock_*` vs futex shims), wait and wake (`__ulock_*` vs futex), topology (`sysctlbyname` vs the sysconf/HWCAP table), the TLS register name, syscall numbers, `mmap` flags, `sigaction` and `ucontext` layout, the `setjmp` names, the `select` timeval layout (the list in `emitter/linux_aarch64/README.md`). | `isa/aarch64/` (new), both packs | Fable | compile-only identical on both; memory profile of the chunk's unit |
| 4.5 | Move: `isa/aarch64/` (body and runtime), `platforms/macos_m1/` (`platform_pack`, `asm_dialect`, `macos_os`), `platforms/linux/` (`platform_pack`, `asm_dialect`, `linux_os`, and `linux_aarch64_hooks`, Q6). The hosted compiler's own shim `runtime_asm/<target>/` stays where it is. Two `target.layers` files. | as listed | Fable | `gate_topo.sh`; compile-only identical on both |
| 4.6 | Record the frozen interface: every table and hook, with register use, stack alignment and preconditions in each hook's interface comment (design §11.7). Registry rows; target sheets for both packs. | `platforms/*/platform_pack.silica` comments (Fable); `REGISTRY.md`, sheets (Sonnet) | Fable, Sonnet; Lee reviews | none |
| 4.7 | Full gate on the Mac and pix against the 4.3 compilers; whole-tree runs; fixed points (standing permission, Q12); memory; publish; CI. | none | Haiku; Sonnet judges | design §14 gate for step 4 |

### 5.5 Step 5: `linux_x86_64` into `x86_64` + `linux`

**Size:** 129 compiler units, 58,646 lines. Against `linux_aarch64`: 36 identical, 87 differing, 37,023 changed
lines, almost all instruction-set differences.

What the `linux` pack can share across two instruction sets is facts: the ELF object format, undecorated symbols,
section names, signal numbers, and other OS constants that do not vary by architecture. Its code hooks cannot be
shared: they are assembly, and the syscall numbers and the `ucontext` layout differ by architecture (x86-64
`write` is syscall 1, `linux_x86_64/terms/print_atom_inline.silica:35-39`; AArch64 `write` is 64). So the pack gets
a second hook module, `linux_x86_64_hooks` (Q6). The comment character also depends on the assembler syntax (`#` in
Intel syntax, `//` in GNU AArch64), so it is an ISA-layer choice made from the pack's facts.

| # | Work item | Model | Gate |
| --- | --- | --- | --- |
| 5.0 | Baseline on nix; memory profile. | Haiku | none |
| 5.1 | Make the x86-64 emitter ask the existing `linux` pack for the facts it shares; add `linux_x86_64_hooks` with the x86-64 text hooks. | Fable | compile-only identical on nix |
| 5.2 | If step 1 finds emitted-text differences between the two Linux targets in shared facts, align them as in 4A (Q1). Expected to be small, because the two share no assembly. Unverified. | Fable | as 4A |
| 5.3 | Move into `isa/x86_64/`; `target.layers`. `ladder/` stays (pruned, `topo_silica_config.sh:79`). | Fable | `gate_topo.sh`; compile-only identical |
| 5.4 | Full gate on nix, and a repeat on pix (the shared `linux` pack changed); fixed point on nix (standing permission, Q12); memory; publish; CI. | Haiku; Sonnet judges | design §14 gate for step 5 |

After step 5 every supported compiler is a reference pack (design §14).

### 5.6 Steps 6 to 8: new targets

These follow the design's slot checklist (Appendix A of the design) and model routing (design §11.9): code hooks and
ISA-layer changes to Fable; target sheet, generators, emulator set-up, conformance trials
(`trials/platform_conformance_addition`), registry and docs to Sonnet; runs to Haiku. Each slot's conformance
trial must pass before the next slot starts.

| Step | Target | Depends on | Notes from the code |
| --- | --- | --- | --- |
| 6 | `aarch64-macos_m4` | step 4; the vector work V1, V2 and V6 (§6) | Its only behaviour beyond `macos_m1` is the SVE types through SME, which do not exist yet. Its `target.layers` lists `shared platforms/macos_m1`; its `platform_pack` falls through to `macos_os` for everything else (design §16.3). The startup check that ends with abort 71 on an M1 to M3 is a new text hook in the start sequence. |
| 7 | `thumb2-pico2w`, chip module `rp2350` | steps 2-3 | The Thumb-2 layer targets ARMv7E-M only today (`isa/thumb2/isa_ops.silica` header, now `arm_isa.silica:18`), so it needs the `isa_level = armv8m_main` flag (design §8). The empty `emitter/RP2350_raw/` (README only) becomes this target's directory. Gated on Lee's Pico 2 W (Q14, decided): a Raspberry Pi Pico 2 W (RP2350 revision A2, QFN60 package), attached to the Mac and detected 2026-12-05; an optional later CI shard on QEMU `mps2-an505` runs the ISA-level trials only. |
| 8 | `x86_64-pc_uefi` | step 5 | Needs `red_zone` off in the x86-64 layer, run-time window checks (the `rt_device.S` precedent), and D4. QEMU `q35` with OVMF. |

---

## 6. After the conversion: vector types and the M4 pack

The vector types (specification §4.7.5 and §21.2.2, on branch `vector-types-chip-groups`) are decided but not
implemented, and are not part of the conversion. After step 5 each piece is written once per ISA layer, and each
pack's flags decide whether its target accepts it (design §14, last paragraph).

| # | Work | Model | Precondition |
| --- | --- | --- | --- |
| V0 | Merge the specification changes. | Lee | none |
| V1 | Front end: vector types in the parser and type checker. | Fable | V0 |
| V2 | E2220 through flags: `unsupported_prim_reason` in every ISA layer checks vector prims against `platform_pack@has_feature(:neon)`, `(:pie)`, `(:sme_streaming_sve)`, `(:sse2)`. Every pack answers "absent" at first, so every vector program is E2220. Trials: one accepted and one rejected program per pack (design §16.2), each rejected one with its `.golden_fail`. | Fable; trials by Sonnet | V1, step 5 |
| V3 | aarch64 NEON code generation; vector registers saved when an actor parks, only where the flag is present. `macos_m1` and `linux` turn `:neon` on. | Fable | V2 |
| V4 | xtensa PIE code generation. **Precondition: the q0 reservation.** q0 is used by the runtime and emitted code as a register that always holds zero (on `clear-on-release`: `rt_start.S:56-60`, `prims_memory.silica:399`). Vector code must never allocate q0, and the chip module's `reserved_vector_registers` must say so (step 3.5). The runtime saves no PIE registers on an actor switch today, because q0 only holds zero, so q1-q7 need a context save for actors that use vectors. CPENABLE bit 3 is already set at boot (`rt_start.S:143-146` on that branch). | Fable | V2, step 3 |
| V5 | thumb2: nothing. Every vector flag is absent, so every vector type is E2220. | none | V2 |
| V6 | aarch64 SME streaming SVE, with the M4 pack (step 6) and its abort 71 startup check. | Fable | V3 |
| V7 | x86-64 SSE2 baseline. | Fable | V2 |

Step 6 cannot be gated until V6 exists, so step 7 (Pico 2 W) comes before step 6 (Q11, decided).

---

## 7. Risks

| # | Risk, as found in the code | Effect | Mitigation |
| ---: | --- | --- | --- |
| 1 | Module names are flat basenames; duplicates fail the build (`topo_silica_config.sh:120-124`). | A shared module or a second pack with the same name as an existing unit stops the build. | The naming rules of §3.3; `gate_topo.sh` before every move commit. |
| 2 | `topo_silica_config.sh:79` prunes only `board/` and `ladder/`. | `.silica` files under a pack's `runtime/`, `pack/`, `tools/` or `apps/` would become compiler units, or collide by name. | §3.2 prunes those names in every listed directory. |
| 3 | The unit-cache manifest is keyed by unit path (`compiler/tools/unit_cache.sh`); trial directories keep `.iface` caches. | The first build after a move recompiles the moved units. A gate run that reuses the old compiler's `.iface` files could hide a difference. | Expected one-time cost. The gate cleans its scratch worktree between runs (§4.2). |
| 4 | `FIND_UNIT_FILES` (`Makefile:477`) knows only `emitter/`. | Stray objects from another layer directory could reach the link. | §3.2. Build directories are per target, so the risk is small. |
| 5 | `emitter/ESP32-S3_raw/board_pack.silica` is compiled by three trial suites as a user module, and its path is in three `.golden_fail` files. | Any edit or move changes trial output or diagnostics, breaking the gate. | It stays in place, unedited, during the conversion (Q4). Its chip-module delegation is a later deliberate change. |
| 6 | 27 `.golden_fail` files and 61 other files reference `emitter/<raw>/board/...`. | Moving `board/` changes diagnostics and breaks scripts and CI. | `board/` stays during the conversion (Q4); a later path-only commit refreshes the error goldens from real output. |
| 7 | The Mac and Linux runtime strings differ in their emitted comments, in the control block layout, and in drift (§2.3 item 2). | The design's byte-identical gate cannot hold for a merged runtime. | Alignment commits 4A before conversion 4B (Q1-Q3); or runtimes stay per pack. |
| 8 | Splitting the 9,291-line runtime literal file into `concat` chains with dialect calls. | Compile memory and time of the largest emitter units grow, against the Pi 5 goal. | Measure per chunk (§4.5); keep literal pieces large; deleting emitted comments (Q3) also shrinks them. |
| 9 | A shared layer widens each change's reach: the shared raw body serves both boards, the aarch64 layer serves the Mac and pix. | A fix verified on one target breaks another. | Every gate covers every target that uses the changed directory (3.9, 5.4). |
| 10 | CI shard names, golden names and release assets come from `platforms.mk` and `trial_matrix.py`. | A rename would break CI and releases. | Neither file changes. Check that `make -s -f project_makefiles/platform/platforms.mk emit-targets` prints the same before and after. |
| 11 | `board_pack@chip_module_name()` means the physical module, not the design's chip module (§2.3 item 9). | Agents copying a pack confuse the two. | Say so in the registry and the pack comments; rename later if Lee wants. |
| 12 | Twin comments name files that do not exist (`rt_pin.S`; `rt_device.S` on the Nucleo). | A twin check built from the comments checks nothing. | Step 1.4 finds the twins from the code. |
| 13 | Drift between the two raw bodies changes output on one target (`prims_actors.silica` reply path; `term_emit_kind_call.silica` FFI record shape). | Merging those files changes one target's output. | Keep per-ISA copies during the conversion; reconcile later as deliberate changes (Q13). |
| 14 | Mixed `.S` files (for example the Nucleo's `rt_actors.S` holds SysTick and PendSV code next to the scheduler). | Splitting them can reorder sections and change images. | Whole-file moves only during the conversion; a split only when `gate_images.sh` stays identical. |
| 15 | Gate runs are long (two whole-tree runs per target per step) and only one agent may build at a time. | Steps take calendar time; the boards are a bottleneck. | Reuse one baseline per step; use `gate_compile_only.sh` while developing; run boards last, one announced run at a time. |
| 16 | Tracked leftovers in `compiler/src/` (`silica.config.compiler`, `silica.config.p23`, `silica.target` reading `emit_target: ESP32-S3_raw`) list old emitter paths. The per-target build writes its own copies under `compiler/build/<TARGET>/`. | Confusion during moves. Whether anything still reads these files is unverified. | Leave them; Lee may delete them in a separate commit. |
| 17 | The nix pid limit breaks `-j8` integrate runs (memory note). | Spurious link failures on nix. | Default `JOBS` from `run_trials_all_platforms.sh`. |
| 18 | `clear-on-release` merges late or keeps changing runtimes. | Inventory numbers go stale; conflicts. | Step 1 starts only after the merge and re-measures. |

---

## 8. Open questions for Lee

Lee decided Q1-Q4, Q11, Q12 and Q14 on 2026-12-05; the Decision column records it. The rest are recommendations.

| # | Question | Blocks | Recommendation | Decision |
| --- | --- | --- | --- | --- |
| Q1 | May alignment commits come *before* a conversion? They change the emitted assembly but not behaviour, with their own gate (run output identical, a comment-insensitive assembly diff limited to the declared class, golden refresh, fixed points). The design's text allows a deliberate change only as a later commit. | step 4 (and maybe 5) | Yes. The alternative, runtimes moved into each pack unmerged, keeps the 13,102-line duplication that step 4 is meant to remove. | **Yes** (Lee 2026-12-05) |
| Q2 | Control block layout: one layout on both OSes (the Mac reserves Linux's extra word, so its size goes from 624 to 632 bytes and later offsets move), or a pack table entry from which the ISA layer computes every later offset? | 4A | One layout. A table makes every offset an expression in the runtime text. | **Pack table** (Lee 2026-12-05): the Mac keeps 624, Linux 632; no assembly change |
| Q3 | Emitted assembly comments in the runtime: delete them from the emitted text (keeping the explanations as Silica comments), or keep them, made identical? | 4A | Delete. It also makes `.sams` smaller and may lower compile memory; measure first. | **Yes, delete** (Lee 2026-12-05) |
| Q4 | During the conversion, do `board/` and the ESP32-S3 `board_pack.silica` stay at `emitter/<TARGET>/`, to move later in a path-only commit that refreshes the error goldens and updates the scripts? | steps 2-3 | Stay. | **Stay** (Lee 2026-12-05) |
| Q5 | A shared directory used by two ISA layers (the raw body, about 100 files): is that consistent with "reuse of a file, not a layer"? What is its name? | step 3 | Yes, as a `shared` entry like a chip module. Name: `isa/vreg_common`. | open |
| Q6 | Where do the per-ISA code hooks of an OS pack used by two ISAs live? | steps 4-5 | Inside the pack: `platforms/linux/` holds the shared facts and one hook module per ISA (`linux_aarch64_hooks`, `linux_x86_64_hooks`). This adds to design §6. | open |
| Q7 | Text hooks during the conversion, `silica_plat_*` symbol hooks later as deliberate changes? | steps 2-5 | Yes. A symbol hook changes the assembly at every call site. | open |
| Q8 | D2: is `emitter/<TARGET>` a directory holding `target.layers`, or literally a file? | step 2 | A directory with one file. A plain file breaks `emit_target.mk:14`, `board/` and the CI layout. | open |
| Q9 | D1 (renames). | none | Unchanged: defer. | open |
| Q10 | May Mac-hosted cross compilers for the Linux targets be built for a fast assembly pre-check? Today a hosted target is cross-built only for bootstrap (`docs/build-and-test.md:258-268`). Whether their output equals the native compilers' is unverified. | none (speed only) | Only as a pre-check; the gate stays on pix and nix. | open |
| Q11 | Step order: step 6 (M4) needs vector work that does not exist. Do step 7 (Pico 2 W) first, or the vector work V1-V3 and V6 before step 6? | steps 6-7 | Step 7 first; it is the copy test and needs no new language feature. | **Step 7 first** (Lee 2026-12-05) |
| Q12 | Fixed points: the skill says "no fixed point unless Lee asks", while the design's gate includes fixed points. Is the fixed point at each hosted step's gate standing permission, or asked for each time? | steps 4-5 | Ask each time, at the step's final gate. | **Standing permission** (Lee 2026-12-05) for the fixed point at each hosted step's gate |
| Q13 | Drift that changes output on one target: keep per-ISA copies during the conversion and reconcile afterwards? | steps 3-5 | Yes. | open |
| Q14 | Step 7's emulator: is there a QEMU machine for the RP2350? If not, its slots are gated on the board (design §11.5). | step 7 | Check during step 6; unverified now. | **Device is the gate** (Lee 2026-12-05): step 7 is gated on Lee's Pico 2 W. Optionally, later, a CI shard on QEMU `mps2-an505` (a generic Cortex-M33 machine) runs the ISA-level trials only, so `thumb2` layer changes cannot silently break the Pico build between board runs; it does not cover the RP2350's boot, clocks or peripherals. Upstream QEMU has no RP2350 machine as far as known (unverified for current releases). |

---

## Appendix A: inventory method and results

### A.1 Sizes

Commands, from `compiler/src/emitter` on `5ed271d7aa`:

```sh
for d in apple_silicon_mac linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw; do
  echo "$d $(find $d -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' | wc -l)" \
       "$(find $d -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' -exec cat {} + | wc -l)" \
       "all: $(find $d -name '*.silica' | wc -l) $(find $d -name '*.silica' -exec cat {} + | wc -l)"
done
```

Results: §2.2. The "all" column equals design §2. Files identical in all five emitters: 18, 3,395 lines (the
`let/` family, `record_shape`, `string_rodata`, `prims_record`, `term_*_helpers`, and others).
`shared/reg_conventions.silica` differs by 14 changed lines between the Mac and each other emitter.

### A.2 `apple_silicon_mac` vs `linux_aarch64`

**Pairwise count** (the design's method): for each common file, `cmp`, then `diff | grep -c '^[<>]'`. Result: 37
identical, 85 differing, 13,102 changed lines; `terms/linux_rt_shims_asm.silica` only on Linux.

**Staged classification** (Python `difflib.unified_diff`, `n=0`, counting `+` and `-` lines; this alignment counts
13,950 lines rather than 13,102). Each stage normalises both sides further and recounts:

| Stage | Normalisation added | Changed lines left | Removed by this stage |
| ---: | --- | ---: | ---: |
| 0 | none | 13,950 | |
| 1 | drop Silica comment lines (`//` at line start) | 10,850 | 3,100 |
| 2 | strip a leading `_` from identifiers (Mach-O decoration) | 6,116 | 4,734 |
| 3 | `sym@PAGEOFF` to `:lo12:sym`, `sym@PAGE` to `sym`, and the GOT forms | 4,420 | 1,696 |
| 4 | drop assembly comments (`;` or `//`) on tab-indented and label lines, `;` comment lines, and `.loh` lines | 1,723 | 2,697 |

The 1,723 residual lines by pattern: other 817, OS API names and calls 443, immediates and offsets 227, sections
193, syscalls 28, directives 11, `use` lines 2, TLS 2. The residual splits into 998 lines in the 12 runtime
`*_asm*` files and 653 in the 73 other files, after also mapping the emitted comment prefix (`"    ; "` to
`"    // "`) and the Mach-O text section name. 13 of those 73 files are then identical. The largest non-runtime
residuals: `atoms/string_literal_pool.silica` 167 (drift), `atoms/float32_literal_pool.silica` 98 (assembler
fact), `terms/print_string_inline.silica` 38 (syscall), `terms/term_emit_kind_compound_compare.silica` 34 and
`terms/term_case_patterns.silica` 28 (both the string-pool record type), `emitter_core.silica` 23.

Per file, stages 1 to 4 make few files fully identical: 5 after stage 1, 6 more after stage 2, none more after
stages 3 and 4. 74 still differ, mostly by a handful of lines of section names, emitted comment prefixes and syscall
text: the dialect table of 4.1.

Largest files, changed lines at stages 0 / 1 / 2 / 3:

| File | 0 | 1 | 2 | 3 | After stage 4 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `terms/prims/prims_actors_runtime_asm.silica` | 6,196 | 4,863 | 2,825 | 1,979 | 431 |
| `terms/prims/prims_actors_carrier_asm.silica` | 1,516 | 1,087 | 641 | 473 | 177 |
| `terms/prims/prims_actors_child_table_asm.silica` | 1,394 | 1,071 | 425 | 341 | 58 |
| `terms/prims/prims_actors_stack_asm.silica` | 1,046 | 834 | 450 | 294 | 138 |
| `terms/ffi_fault_runtime_asm.silica` | 966 | 864 | 506 | 192 | 94 |
| `terms/prims/prims_actors_state_asm.silica` | 724 | 437 | 245 | 233 | 20 |
| `terms/prims/prims_actors_timer_asm.silica` | 496 | 390 | 184 | 132 | 64 |

Kinds of OS difference seen in the samples: relocation syntax; symbol decoration; section names (`__TEXT,__text,regular,pure_instructions`
vs `.text`, `__TEXT,__rodata` vs `.rodata`, `__DATA,__silica_modpfx,cstring_literals` vs
`.rodata.silica_modpfx,"a",%progbits`); the assembler (`.loh`, `.subsections_via_symbols`, `.align` vs
`.p2align`, `.arch armv8.2-a+fp16`); syscalls (`MOV X16, #4; SVC #0x80` vs `MOV X8, #64; SVC #0`); Darwin-only
APIs replaced by Linux shims (`os_unfair_lock_lock` to `silica_rt_lock_lock`); the TLS register (`tpidrro_el0` vs
`tpidr_el0`); signal context offsets and `sigaction` size (`emitter/linux_aarch64/README.md` table); the control
block size (`prims_actors_runtime_asm.silica:195` `mov w1, #624` on the Mac, `:200` `#632` on Linux).

**Estimate of the split** (from the stages, not exact): tables and ISA syntax from pack facts cover stages 2 and 3
plus the sections, about 6,600 lines (47%); OS text hooks cover the OS API, syscall and part of the "other" lines,
about 1,300 lines (9%); emitted comments, about 2,700 lines (19%), need alignment; Silica comments, 3,100 lines
(22%), need nothing. Step 1.2 replaces this estimate with a hunk-by-hunk count.

### A.3 `STM32-L476RG_raw` vs `ESP32-S3_raw`

Pairwise count: 44 identical, 72 differing, 3,497 changed lines. Only on the Nucleo: `shared/arm_float`, `arm_frame`,
`arm_isa`, `arm_mem`, `arm_vr`. Only on the ESP32-S3: the five `shared/xt_*` files. Helper sizes: Thumb-2 2,432
lines, Xtensa 2,418 lines.

Normalising the 72 differing files:

| Normalisation | Files then identical |
| --- | ---: |
| `sed -E 's/arm_(isa\|vr\|mem\|float\|frame)/xt_\1/g'` | 52 |
| and dropping Silica comment lines | 4 more |
| still differing | 16 files, 1,265 lines |

The 16: `board_pack.silica` 865, `terms/ffi_foreign.silica` 199, `transport_pack.silica` 59, `emitter_core.silica`
43, `pack_descriptions.silica` 17, `control/control.silica` 17, `terms/term_emit_kind_call.silica` 10,
`terms/prims/prims_memory.silica` 10, `terms/prims/prims_device.silica` 8, `terms/file_io_inline.silica` 8,
`effects/emitter_effects.silica` 8, `terms/print_atom_inline.silica` 6, `terms/prims/prims_actors.silica` 6,
`terms/prims/prims_memory_spaces.silica` 5, `terms/prims/prims.silica` 2, `module_linkage.silica` 2. Kinds: pack
tables; ISA code (FFI calling convention, prologue, barriers `dmb sy` vs `memw`, atomic sequences
`ldrex/strex` vs `s32c1i`, `SFRAME` 48 vs 64); target labels in `.error` text ("STM32-L476RG_raw:" vs
"ESP32-S3:"); drift (`prims_actors.silica` reply path, `term_emit_kind_call.silica` FFI record shape).

Helper export lists (`grep '^export'`, sorted): `isa` 35 Xtensa exports, 2 more on Thumb-2; `vr` 23, 3 more on
Thumb-2; `mem` 12, `float` 12, `frame` 15, identical.

`linux_x86_64` vs `ESP32-S3_raw`: 24 identical, 88 differing, 7,210 changed lines; after renaming `x86_` and `arm_`
to `xt_` and dropping Silica comments, 13 more identical and 4,351 changed lines left.

### A.4 Board runtimes

Lines per file, with counts of lines matching a peripheral address (`0x4xxxxxxx` and `0xE000xxxx` on the Nucleo;
`0x60xxxxxx` on the ESP32-S3) and chip or board words (`rcc`, `usart`, `gpio`, `nvic`, `systick`, `flash`, `uart`,
`timg`, `rtc`, `esp32`, ...). This is a starting point for step 1.3, not a classification.

| File | Nucleo lines | addr / words | ESP32-S3 lines | addr / words |
| --- | ---: | --- | ---: | --- |
| `rt_actors.S` | 5,221 | 1 / 60 | 9,425 | 4 / 22 |
| `rt_supervisors.S` | 1,915 | 0 / 13 | 2,091 | 4 / 25 |
| `rt_state.S` | 1,866 | 0 / 8 | 2,050 | 0 / 1 |
| `rt_failure.S` | 1,689 | 1 / 14 | none | |
| `rt_console.S` | 670 | 1 / 55 | 900 | 2 / 18 |
| `rt_support.S` | 599 | 14 / 41 | none | |
| `rt_frame.S` | 497 | 0 / 3 | 648 | 0 / 1 |
| `rt_string.S` | 461 | 0 / 2 | 482 | 0 / 1 |
| `rt_heap.S` | 415 | 0 / 3 | 486 | 0 / 1 |
| `rt_transport.S` | 305 | 0 / 1 | 271 | 0 / 1 |
| `rt_start.S` | 281 | 2 / 79 | 477 | 11 / 56 |
| `rt_float.S` | 257 | 0 / 2 | 364 | 0 / 1 |
| `rt_list.S` | 244 | 0 / 1 | 253 | 0 / 1 |
| `rt_ffi.S` | 203 | 3 / 2 | 291 | 0 / 2 |
| `rt_vectors.S` | 176 | 0 / 19 | 498 | 0 / 2 |
| `rt_ordering.S` | 96 | 0 / 1 | 231 | 0 / 1 |
| `rt_stubs.S` | 54 | 0 / 2 | none | |
| `rt_board.S` | none | | 457 | 14 / 87 |
| `rt_device.S` | none | | 77 | 14 / 15 |
| linker scripts | 125 + 122 (RAM, flash) | | 166 | |
| `rt_defs.h` | 330 | 15 / 34 | none | |

Likely ISA runtime (few chip words): `rt_state`, `rt_frame`, `rt_string`, `rt_heap`, `rt_list`, `rt_float`,
`rt_ordering`, `rt_transport` (its link driver is board-level: to be checked). Chip or board: `rt_start`,
`rt_vectors`, `rt_console`, `rt_board`, `rt_device`, `rt_support`, the linker scripts. Mixed: `rt_actors`,
`rt_supervisors`, `rt_failure`.

### A.5 Reproducing

The comparisons were made with three throwaway scripts in a scratch directory, not in the tree: a bash loop
(`cmp`, then `diff | grep -c '^[<>]'` per common file, as design Appendix C); a bash normaliser for A.3 (the `sed`
above, then `grep -v` of Silica comment lines); and a Python 3 normaliser for A.2 (the stages of the table, with
`difflib.unified_diff`). Step 1.1 rewrites them as committed scripts. Trial golden counts used in §4 came from
`find trials -name '*.scout'` (12,738), `'*.golden_fail'` (11,241) and the `.ascomp` files per golden name
(Mac 17,113; `linux_aarch64` 13,143; `linux_x86_64` 13,149; `st_nucleo` 11,962; `esp32_s3` 12,072).

## Appendix B: what could not be verified

- How long a full gate run takes per target (§4.4). The recorded ESP32-S3 run does not say whether QEMU or the boards ran it.
- Whether every hosted suite supports a compile-only switch (`gate_compile_only.sh`, hosted half).
- Whether Mac-hosted cross compilers for the Linux targets emit exactly what the native compilers emit (Q10).
- Where the runtime copy of each board's pin table lives (the comments name a non-existent `rt_pin.S`).
- Whether the tracked `compiler/src/silica.config.compiler`, `silica.config.p23` and `silica.target` are still read by anything.
- Whether `trials/.iface` caches written by one compiler are rejected by another; the gate cleans them regardless.
- Whether any current QEMU release has an RP2350 machine (Q14 is decided either way: the board is the gate).
- All `clear-on-release` facts (§2.3 item 8) were read from that branch with `git grep`, not from a checkout. The inventory must be re-measured after the merge.
