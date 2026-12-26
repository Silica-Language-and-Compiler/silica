# list_filter_errors_trial

Compile-failure trials for the list builtin `filter` (spec §5.6.6). Each trial is rejected at compile time; the `.golden_fail` file should hold the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `filter` trials are `list_filter_*` in `../../list_addition`; the `fast_filter` rejections are in `../list_fast_filter_errors_trial`.

`filter` requires `mem(S)` of the enclosing `sequence proc[...]` block, like `prepend` and `fast_map`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status.** Real compiler output (run on the `list-reduce` branch): `e3001_filter_outside_sequence` (copied from `.cur_fail`), `e3002_filter_missing_mem` and `e3002_filter_missing_mem_other_effect` (already matching). `e3010_filter_only_other_space_declared` is real output too (the old `e3011_` program, renamed, because the compiler reports E3010 when nothing else in the sequence uses `mem(atomic)`; file-name lines and offset adjusted by hand, re-confirm on the next run). **`e3011_filter_space_mismatch` is a GUESS**: a new program whose sequence really uses `mem(atomic)` (`length` on an atomic list) and also calls `filter[.., mem(normal)]`; the compiler may report E3002 first, re-derive from real output.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e3001_filter_outside_sequence` | `filter` in the body of a plain function | E3001 (real) |
| `e3002_filter_missing_mem` | `filter` in a bare `sequence` | E3002 (real) |
| `e3002_filter_missing_mem_other_effect` | `filter` in `sequence proc[device_io]` with a print | E3002 (real) |
| `e3010_filter_only_other_space_declared` | `filter[.., mem(normal)]` in `sequence proc[mem(atomic)]` where nothing uses `mem(atomic)` | E3010 (real) |

Run alone: `make -C trials/error_enforcement_addition/list_filter_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.


No E3011 (space mismatch) trial: the compiler does not raise E3011 for any list operation today (the alignment check exists but is never reached, a gap that predates these builtins), so a sequence that declares one memory space and uses a list builtin of another space that it subsumes compiles. The `e3010_*_only_other_space_declared` trial pins what is reported when the declared space is not used at all.