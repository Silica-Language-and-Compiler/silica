# Conversion gate

Byte-identical gate for the platform-pack conversion (`compiler/design_documents/target_platform_packs_implementation_plan.md`
section 4, design section 14). A conversion commit may change where files live and how the compiler is put together,
but not one byte of the assembly it emits, not one byte of its diagnostics, and not the output of any trial run.

The gate compares an OLD compiler (built from the base commit) with a NEW compiler (built from the commit under test)
on the same trial tree. All golden substitution happens in a scratch git worktree the scripts create and remove. The
real tree's goldens, `binaries/` and links are never touched. No script builds a compiler: you give it two binaries.

## The scripts

| Script | What it does |
| --- | --- |
| `gate_run.sh` | The whole gate in one command: scratch worktree, baseline with OLD, golden substitution, new run with NEW and `TRIAL_CHECK_ASCOMP=1`, comparison, worktree removal (`--keep` keeps it). Holds the target's trial lock for the whole gate. |
| `gate_tree.sh create/reset/remove` | The scratch worktree (`git worktree add --detach`). Marks it so no script will modify an unmarked tree. |
| `gate_baseline.sh` | Runs the trial tree with OLD in the scratch tree and captures `asm/` (every `.sams`), `diag/` (every `.cur_fail`), `out/` (every `<trial>.<key>.sout`), `img/` (board images, `.bin`), `report/` (the integrate report), `meta.txt` (compiler path and sha256, tree commit). |
| `gate_install_expected.sh` | In the scratch tree only: writes each baseline `.sams` as that trial's assembly golden (`.ascomp` on the Mac, `.<name>.ascomp` elsewhere: `st_nucleo`, `esp32_s3`, `linux_aarch64`, `linux_x86_64`). |
| `gate_compare.sh` | Cleans the scratch tree (keeping `*.ascomp`), runs NEW with `TRIAL_CHECK_ASCOMP=1`, captures, and compares with the baseline. Writes `gate_report.<target>.txt`. `--compare-only` compares two existing captures. `--ignore-comments` is for the alignment steps (plan 5.4, 5.5) only. |
| `gate_compile_only.sh` | Fast development loop: both compilers compile the tree, no images, no runs; `.sams` (and for raw targets the compile-failure diagnostics) are compared. |
| `gate_images.sh` | Compares the board images (`.bin`) of two captures. `gate_compare.sh` already includes this; the script runs it alone. |
| `gate_topo.sh record/compare` | Membership check, no build: for all five targets records each unit's basename, path and sha256 and the topological order, and compares two recordings (`--moves` allows paths to change for a pure `git mv`). |
| `compare_ram_profiles.py` | Joins two `benchmarking/memory_use_reports/data/*.tsv` by module basename; prints largest units, maximum peak, unit count, total seconds and per-unit differences; exit 3 on any peak growth (`--tolerance-mb`). |
| `gate_selftest.sh` | Proves the gate can fail (see Self-test). |
| `lib.sh` | Shared functions (sourced). |

Every script prints a usage message with `-h`. All are bash 3.2 compatible (macOS) and run on Linux (pix, nix);
`compare_ram_profiles.py` is Python 3 standard library only (run it as `python3 -I`).

## Rules the scripts enforce

- One run per target: each script that runs trials checks and takes the lock (`trials/targets/trial_target.sh check` and
  `lock`) in this repository AND in the main checkout, and refuses to start when the target is locked (hosted targets
  use the host lock; raw targets their own name). Another session running trials on this Mac therefore blocks a
  gate for `apple_silicon_mac`, but not one for a board target. The scratch worktree's own harness takes its own lock inside the scratch tree.
- A hosted target must be this machine's own (`apple_silicon_mac` on the Mac, `linux_aarch64` on pix, `linux_x86_64`
  on nix). Sync first (`programmer_tools/sync_to_hosts.sh --apply --targets <T>`), then run the script on that machine.
- Destructive operations (`git clean`, golden installation) refuse any tree that is not a marked scratch worktree, and
  refuse the main checkout and this repository.
- The scratch worktree contains committed files only. Commit before gating; the commit under test is `--commit`.
- A real-board run needs `--board-confirmed`: announce each board run to Lee first and run one at a time. The default for raw targets is QEMU.
- Run one gate at a time on a machine: only one agent builds or runs trials at a time.
- No `binaries/` link is changed. Give the compilers by path. Keep the file names `silica-compiler-<target>` (cross
  compilers) or `silica-compiler` (host), each pair in separate directories: the harness derives the emit target from the compiler name.

## Verdict

PASS (exit 0, last report line `RESULT: PASS`): assembly, diagnostics and images byte-identical, run outputs byte-identical
or accepted by the suite's own comparison (`compare_scout_normalized.sh`, `.scout.multiset`, `.scout.sorted`; those files
are listed under "differing bytes but equal under the harness comparison"), and the harness failure count equals the baseline's.

FAIL (exit 1, `RESULT: FAIL`): anything else. Setup errors exit 2 (unknown target, missing compiler, target locked,
not a scratch tree).

## How to read a failure

Open `<work>/new/gate_report.<target>.txt`. Each section starts `== <what>: identical N, differing N, missing in new N, extra in new N`.

- Assembly differing: the first 12 diff lines of the first 10 files follow (`<` is the baseline, `>` the new run). The
  path is relative to the trials tree (`suite/.../stem.sams`). Iterate on one suite with
  `gate_compile_only.sh ... --suites suite`.
- Assembly missing in new: the new compiler produced no `.sams` for that trial (it failed or crashed). Read `new/run.log`.
  Extra in new: it produced one the old did not.
- Diagnostics differ: a compile-failure message changed (text, line, column or code). Compare the two `.cur_fail`.
- Run output differs: read the diff; if the trial is timing- or order-dependent and has no suite normaliser, run it again before blaming the compiler.
- Images differ (board): a runtime `.S` file moved or changed in a way that changes the link. Compare
  `baseline/img/<suite>/<stem>.bin` and `new/img/...` with `cmp -l | head`, and the link maps in the scratch tree
  (`trials/.target/<T>/<suite>/build/<stem>/<stem>.map`, only with `--keep`).
- `harness reports` line: the new run's pass/fail counts from `.integrate_report.<key>`. The harness also checked the
  new `.sams` against the installed goldens with `diff -Bw`; the byte comparison above is stricter and is the verdict.
- `WARNING: the two runs used different suite lists`: the runs are not comparable. Re-run both with the same `--suites`.

## Commands for step 2 (STM32-L476RG_raw into thumb2 + nucleo_l476rg)

Prerequisite (not done by these scripts): two fresh normal builds of the cross compiler, one from the base commit and one
from the commit under test, each in its own directory as `silica-compiler-STM32-L476RG_raw`. Set once:

```
cd /Volumes/2T/silica/.claude/worktrees/pp-conversion        # or the checkout holding the branch
G=programmer_tools/conversion_gate
T=STM32-L476RG_raw
GATE=/Volumes/2T/silica_gate/$T                               # any empty directory on a roomy volume
OLD=<dir of the base-commit build>/silica-compiler-STM32-L476RG_raw
NEW=<dir of the commit-under-test build>/silica-compiler-STM32-L476RG_raw
BASE=<base commit sha>
```

2.0 baseline in QEMU (once; reusable for every commit of the step while the trial tree and board runtime do not change):

```
bash $G/gate_tree.sh create $GATE/tree --commit $BASE
bash $G/gate_baseline.sh --target $T --compiler $OLD --tree $GATE/tree --out $GATE/baseline --emulator qemu
bash $G/gate_topo.sh record --out $GATE/topo_before --tree $GATE/tree
```

2.1 and 2.2, no build needed:

```
bash $G/gate_topo.sh record --out $GATE/topo_after
bash $G/gate_topo.sh compare --before $GATE/topo_before --after $GATE/topo_after            # 2.1: identical, paths too
bash $G/gate_topo.sh compare --before $GATE/topo_before --after $GATE/topo_after --moves    # 2.2: pure move
git diff -M100% --stat $BASE..HEAD                                                           # 2.2: renames only
```

2.2, 2.3, 2.4 per commit (compile-only, on the scratch tree reset to the commit under test):

```
bash $G/gate_tree.sh reset $GATE/tree --commit <commit under test>
bash $G/gate_compile_only.sh --target $T --old $OLD --new $NEW --tree $GATE/tree --out $GATE/compile_only_<n>
```

(`gate_baseline.sh` and `gate_compile_only.sh` both use `$GATE/tree`; run `gate_tree.sh reset` between them.
The "after" `gate_topo.sh record` reads the checkout holding the commit under test unless `--tree` is given.)

2.5 and 2.8 full gate in QEMU (the board runtime is part of the tree, so the baseline must come from the BASE commit tree and
the new run from the commit under test; `gate_run.sh` does both):

```
bash $G/gate_run.sh --target $T --old $OLD --new $NEW --commit <commit under test> --base-commit $BASE --emulator qemu
# or reuse the 2.0 baseline (its target and emulator must match):
bash $G/gate_run.sh --target $T --old $OLD --new $NEW --commit <commit under test> --base $GATE/baseline --emulator qemu
```

2.8 on the Nucleo (announce to Lee first; one board run at a time; both the OLD and the NEW whole-tree runs use the board):

```
bash $G/gate_run.sh --target $T --old $OLD --new $NEW --commit <commit under test> --base-commit $BASE --emulator board --board-confirmed
```

2.8 memory: `python3 -I $G/compare_ram_profiles.py <old>.tsv <new>.tsv` on the two profiles of the clean builds in
`benchmarking/memory_use_reports/data/`.

Each gate ends with `RESULT: PASS` or `RESULT: FAIL` and the report path. Haiku copies the final `RESULT:` line and the
report to the step's record and stops at the first FAIL.

## Expected run times

The repository records only these (none is a measurement of this gate):

- A compiler build: "takes twenty minutes" (`docs/build-and-test.md`).
- A whole-tree trial run: "takes hours" (`docs/build-and-test.md`; `trials/targets/README.md` says a whole-tree board run takes hours and a board trial 1 to 3 seconds).
- `ESP32-S3_raw`, last local report in the main checkout: 11,248 checks, `elapsed: 11m 38s`; it does not record whether QEMU or boards ran it.
- A whole-tree gate is at least two whole-tree runs (OLD and NEW). Whole-tree QEMU time for `STM32-L476RG_raw`, the topo
  check, the compile-only loop, the offline self-test and the comparison itself: unknown. The Nucleo and host reports in
  the main checkout come from partial runs (11 and 137 checks). Step 1 of the plan measures them; record them here.

## Self-test

The comparison must be shown to fail before its PASS means anything.

Offline (no compiler, no trial run, no lock; a few seconds):

```
bash programmer_tools/conversion_gate/gate_selftest.sh --offline
```

It builds synthetic captures and checks that `gate_compare.sh --compare-only` passes identical captures and fails a
one-byte assembly change, a missing file, an extra file, a changed diagnostic, changed run output, a changed image, a
different harness failure count, and a comment-only change (which only `--ignore-comments` accepts), and that
`compare_ram_profiles.py`, `gate_topo.sh compare` and `gate_images.sh` pass and fail correctly. It ends
`SELF-TEST (offline): PASS`.

Live (Haiku runs it after the clear-on-release work merges, for the Nucleo in QEMU; once per host if wanted):

```
bash programmer_tools/conversion_gate/gate_selftest.sh --live --target STM32-L476RG_raw \
    --compiler $NEW --suites "<one or two small suites>" --emulator qemu
# optional third check, with a different compiler (e.g. the previous published cross compiler):
bash programmer_tools/conversion_gate/gate_selftest.sh --live --target STM32-L476RG_raw \
    --compiler $NEW --other-compiler <previous compiler> --suites "<suites>" --emulator qemu
```

It runs `gate_run.sh` with OLD = NEW (must pass), flips one byte of one captured `.sams` in a copy of the baseline and
compares again (must fail and name the file), and with `--other-compiler` reports whether a different compiler
produces differences (informational: identical output on the chosen suites proves nothing). It ends
`SELF-TEST (live): PASS`. Choose suites that exist for the target and are not in `trials/targets/<T>.skip`.

## Unverified (none of these scripts has been run)

Building, trials and QEMU were forbidden while another session used the machine, so only `bash -n` was run. Check on the first run:

- Passing `SILICA_COMPILER=<path>` together with `BOARD_SILICA_COMPILER=<path>` to a raw-target `make integrate`: both are given so the integrate wrapper's compiler check passes in a scratch tree that has no `binaries/` links.
- Whether the compilers find their stdlib relative to the binary or to the tree; the scratch tree is a plain worktree.
- `gate_compile_only.sh` for hosted targets (uses each suite's `assembly` make target; the plan's proposed `TRIAL_COMPILE_ONLY` switch does not exist). For raw targets it uses `gen_board_ascomp.sh --dry-run` and `board_suite.sh --fail-one` as they are.
- Whether the ESP32-S3 `.bin` images are deterministic; the Nucleo's `objcopy -O binary` output should be.
- The comment-stripping patterns of `--ignore-comments` assume whole-line comments and, for the AArch64 and x86-64 text, trailing `//` and ` #` comments; a marker inside a string literal is not protected. Alignment steps only.
