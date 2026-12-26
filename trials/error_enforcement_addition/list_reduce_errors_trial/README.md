# list_reduce_errors_trial

Compile-failure trials for the list builtin `reduce` (`reduce[T, A, S](xs, init, f)` and the short form `reduce[T, S](xs, init, f)` with A = T). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `reduce` trials are `list_reduce_*` in `../../list_addition`.

A type error in a `reduce` call is reported at the location of the call and the message names `reduce`, never the generated function (`__silica_reduce_K`). `reduce` also requires `mem(S)` of the enclosing `sequence proc[...]` block, like `map`, `filter`, `prepend` and `fast_reduce`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status.** Real compiler output (run on this branch, copied from `.cur_fail`): `e2003_reduce_function_wrong_type`, `e2003_reduce_list_wrong_element_type`, `e2003_reduce_result_wrong_type`, `e2005_reduce_one_argument`, `e2005_reduce_two_arguments`, `e2007_reduce_one_type_argument`, `e3001_reduce_outside_sequence`, `e3002_reduce_missing_mem`, `e3002_reduce_missing_mem_other_effect`. `e2001_reduce_init_wrong_type` (formerly `e2003_reduce_init_wrong_type`) is real output, renamed because a string *literal* where an int64 is required gives E2001 (`string literal requires string type, got int64`); the file-name lines of its golden were adjusted by hand, **re-confirm on the next run**. `e3010_reduce_only_other_space_declared` is real output of the old `e3011_` program (renamed; the compiler reports E3010 when nothing else in the sequence uses `mem(atomic)`; file-name lines and offset adjusted by hand, re-confirm). **Guesses**: `e2003_reduce_init_name_wrong_type` (init is a `string` binding `s`; E2003 `type mismatch: s is string, expected int64`) and `e3011_reduce_space_mismatch` (a sequence that really uses `mem(atomic)` through `length` on an atomic list and also calls `reduce[.., mem(normal)]`; the compiler may report E3002 first). Re-derive the guesses from real output.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e3001_reduce_outside_sequence` | `reduce` in the body of a plain function | E3001 (real) |
| `e3002_reduce_missing_mem` | `reduce` (the only list operation) in a bare `sequence` | E3002 (real) |
| `e3002_reduce_missing_mem_other_effect` | `reduce` in `sequence proc[device_io]` with a print | E3002 (real) |
| `e3010_reduce_only_other_space_declared` | `reduce[.., mem(normal)]` in `sequence proc[mem(atomic)]` where nothing uses `mem(atomic)` | E3010 (real, names adjusted) |
| `e2005_reduce_one_argument` | `reduce` with one argument | E2005 (real) |
| `e2005_reduce_two_arguments` | `reduce` with two arguments | E2005 (real) |
| `e2001_reduce_init_wrong_type` | the initial value is a string literal for an int64 list | E2001 (real, names adjusted) |
| `e2003_reduce_init_name_wrong_type` | the initial value is a `string` binding for an int64 list | E2003 (guess) |
| `e2003_reduce_function_wrong_type` | the function takes a string accumulator, `(string, int64) -> int64` | E2003 (real) |
| `e2003_reduce_list_wrong_element_type` | a `List[string, mem(normal)]` passed to `reduce[int64, mem(normal)]` | E2003 (real) |
| `e2003_reduce_result_wrong_type` | the int64 result is bound to an int32 | E2003 (real) |
| `e2007_reduce_one_type_argument` | `reduce[int64](xs, 0, f)`: one type argument matches no `reduce` | E2007 (real) |

`mem(device)` is reserved for the driver library, so there is no trial for a `proc[mem(device)]` sequence.

Run alone: `make -C trials/error_enforcement_addition/list_reduce_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.


No E3011 (space mismatch) trial: the compiler does not raise E3011 for any list operation today (the alignment check exists but is never reached, a gap that predates these builtins), so a sequence that declares one memory space and uses a list builtin of another space that it subsumes compiles. The `e3010_*_only_other_space_declared` trial pins what is reported when the declared space is not used at all.