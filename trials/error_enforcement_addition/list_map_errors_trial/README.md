# list_map_errors_trial

Compile-failure trials for the list builtin `map` (spec §5.6.4, `list_implementation_design.md`). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `map` trials are `list_map_*` in `../../list_addition`.

`map` is expanded by the compiler before parsing (`compiler/src/parser/list_map_expand.silica`): each `map[T, U, S]` call becomes a call to a generated function. A type error in a `map` call is reported at the location of the `map` call and the message names `map`, not the generated function. `map` also requires `mem(S)` of the enclosing `sequence proc[...]` block, like `prepend` and `fast_map`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status.** `e2003_function_wrong_type` and `e2003_list_wrong_element_type` are real compiler output. `e2003_result_wrong_list_type` and `e2005_one_argument` were captured when the message began with the generated name (`__silica_map_0`); the message now begins with `map`, so these two must be re-derived from real output. The four `e3001_`/`e3002_`/`e3011_` goldens are **guesses** (written by hand from the rules, with computed line, column and offset of the `map` call, and the E3001 text shortened); re-derive all of them from real output.

| Trial | Rule | Expected (guess) |
| --- | --- | --- |
| `e2003_function_wrong_type` | `fn(string) -> int64` passed to `map[int64, int64, mem(normal)]` | E2003 |
| `e2003_list_wrong_element_type` | a `List[string, mem(normal)]` passed to `map[int64, int64, mem(normal)]` | E2003 |
| `e2005_one_argument` | `map` with one argument (the function is missing) | E2005 |
| `e2003_result_wrong_list_type` | the result of `map[int64, int64, mem(normal)]` bound to `List[boolean, mem(normal)]` | E2003 |
| `e3001_map_outside_sequence` | `map` in the body of a plain function | E3001 |
| `e3002_map_missing_mem` | `map` in a bare `sequence` | E3002 |
| `e3002_map_missing_mem_other_effect` | `map` in `sequence proc[device_io]` with a print | E3002 |
| `e3011_map_space_mismatch` | `map[.., mem(normal)]` in `sequence proc[mem(atomic)]` | E3011 |

`mem(device)` is reserved for the driver library, so there is no trial for a `proc[mem(device)]` sequence.

Run alone: `make -C trials/error_enforcement_addition/list_map_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
