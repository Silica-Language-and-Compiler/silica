# list_map_errors_trial

Compile-failure trials for the list builtin `map` (spec §5.6.4, `list_implementation_design.md`). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `map` trials are `list_map_*` in `../../list_addition`.

`map` is expanded by the compiler before parsing (`compiler/src/parser/list_map_expand.silica`): each `map[T, U, S]` call becomes a call to a generated function `__silica_map_K`. So a type error in a `map` call is an ordinary call error, reported at the location of the `map` call, and it names `__silica_map_K` (the first instance in the unit is `__silica_map_0`), not `map`.

**Golden status: derived from real compiler output** (copied from `.cur_fail`); the error code and the construct were checked against each trial.

| Trial | Rule | Expected (guess) |
| --- | --- | --- |
| `e2003_function_wrong_type` | `fn(string) -> int64` passed to `map[int64, int64, mem(normal)]` | E2003 |
| `e2003_list_wrong_element_type` | a `List[string, mem(normal)]` passed to `map[int64, int64, mem(normal)]` | E2003 |
| `e2005_one_argument` | `map` with one argument (the function is missing) | E2005 |
| `e2003_result_wrong_list_type` | the result of `map[int64, int64, mem(normal)]` bound to `List[boolean, mem(normal)]` | E2003 |

Run alone: `make -C trials/error_enforcement_addition/list_map_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
