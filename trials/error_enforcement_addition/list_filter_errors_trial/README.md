# list_filter_errors_trial

Compile-failure trials for the list builtin `filter` (spec §5.6.6). Each trial is rejected at compile time; the `.golden_fail` file should hold the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `filter` trials are `list_filter_*` in `../../list_addition`; the `fast_filter` rejections are in `../list_fast_filter_errors_trial`.

`filter` requires `mem(S)` of the enclosing `sequence proc[...]` block, like `prepend` and `fast_map`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status: every `.golden_fail` here is a guess**, written by hand from the rules (line, column and offset of the `filter` call computed from the source; the E3001 message text is shortened). Re-derive each one from real compiler output.

| Trial | Rule | Expected (guess) |
| --- | --- | --- |
| `e3001_filter_outside_sequence` | `filter` in the body of a plain function | E3001 |
| `e3002_filter_missing_mem` | `filter` in a bare `sequence` | E3002 |
| `e3002_filter_missing_mem_other_effect` | `filter` in `sequence proc[device_io]` with a print | E3002 |
| `e3011_filter_space_mismatch` | `filter[.., mem(normal)]` in `sequence proc[mem(atomic)]` | E3011 |

Run alone: `make -C trials/error_enforcement_addition/list_filter_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
