# list_reduce_errors_trial

Compile-failure trials for the list builtin `reduce` (`reduce[T, A, S](xs, init, f)` and the short form `reduce[T, S](xs, init, f)` with A = T). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `reduce` trials are `list_reduce_*` in `../../list_addition`.

A type error in a `reduce` call is reported at the location of the call and the message names `reduce`, never the generated function (`__silica_reduce_K`). `reduce` also requires `mem(S)` of the enclosing `sequence proc[...]` block, like `map`, `filter`, `prepend` and `fast_reduce`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status: GUESSES.** Every `.golden_fail` here was written by hand from the rules (line, column and offset computed from the source, message texts modelled on `../list_map_errors_trial` and `../list_fast_reduce_errors_trial`). Re-derive every one from real compiler output (copy `.cur_fail`) after checking that the error code and the construct match the trial.

| Trial | Rule | Expected (guess) |
| --- | --- | --- |
| `e3001_reduce_outside_sequence` | `reduce` in the body of a plain function | E3001 |
| `e3002_reduce_missing_mem` | `reduce` (the only list operation) in a bare `sequence` | E3002 |
| `e3002_reduce_missing_mem_other_effect` | `reduce` in `sequence proc[device_io]` with a print | E3002 |
| `e3011_reduce_space_mismatch` | `reduce[.., mem(normal)]` in `sequence proc[mem(atomic)]` | E3011 |
| `e2005_reduce_one_argument` | `reduce` with one argument | E2005 |
| `e2005_reduce_two_arguments` | `reduce` with two arguments | E2005 |
| `e2003_reduce_init_wrong_type` | the initial value is a string for an int64 list | E2003 |
| `e2003_reduce_function_wrong_type` | the function takes a string accumulator, `(string, int64) -> int64` | E2003 |
| `e2003_reduce_list_wrong_element_type` | a `List[string, mem(normal)]` passed to `reduce[int64, mem(normal)]` | E2003 |
| `e2003_reduce_result_wrong_type` | the int64 result is bound to an int32 | E2003 |
| `e2007_reduce_one_type_argument` | `reduce[int64](xs, 0, f)`: one type argument matches no `reduce` | E2007 (`unknown function: reduce`) |

`mem(device)` is reserved for the driver library, so there is no trial for a `proc[mem(device)]` sequence.

Run alone: `make -C trials/error_enforcement_addition/list_reduce_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
