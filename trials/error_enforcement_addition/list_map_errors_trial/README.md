# list_map_errors_trial

Compile-failure trials for the list builtin `map` (spec §5.6.4, `list_implementation_design.md`). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `map` trials are `list_map_*` in `../../list_addition`.

`map` is expanded by the compiler before parsing (`compiler/src/parser/list_map_expand.silica`): each `map[T, U, S]` call becomes a call to a generated function. A type error in a `map` call is reported at the location of the `map` call and the message names `map`, not the generated function. `map` also requires `mem(S)` of the enclosing `sequence proc[...]` block, like `prepend` and `fast_map`: E3001 outside any sequence, E3002 when the sequence does not declare `mem(S)`, E3011 when the call's space differs from the sequence's first declared `mem` space.

**Golden status.** Real compiler output (run on the `list-reduce` branch): `e2003_function_wrong_type`, `e2003_list_wrong_element_type`, `e2003_result_wrong_list_type` (message now `map returns List [ int64 , mem ( normal ) ], expected List[boolean, normal]`), `e2005_one_argument` (`map argument count mismatch`), `e3001_map_outside_sequence`, `e3002_map_missing_mem`, `e3002_map_missing_mem_other_effect`. `e3010_map_only_other_space_declared` is real output too (the old `e3011_` program, renamed, because the compiler reports E3010 when nothing else in the sequence uses `mem(atomic)`; file-name lines and offset adjusted by hand, re-confirm on the next run). **`e3011_map_space_mismatch` is a GUESS**: a new program whose sequence really uses `mem(atomic)` (`length` on an atomic list) and also calls `map[.., mem(normal)]`; the compiler may report E3002 first, re-derive from real output.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2003_function_wrong_type` | `fn(string) -> int64` passed to `map[int64, int64, mem(normal)]` | E2003 (real) |
| `e2003_list_wrong_element_type` | a `List[string, mem(normal)]` passed to `map[int64, int64, mem(normal)]` | E2003 (real) |
| `e2005_one_argument` | `map` with one argument (the function is missing) | E2005 (real) |
| `e2003_result_wrong_list_type` | the result of `map[int64, int64, mem(normal)]` bound to `List[boolean, mem(normal)]` | E2003 (real) |
| `e3001_map_outside_sequence` | `map` in the body of a plain function | E3001 (real) |
| `e3002_map_missing_mem` | `map` in a bare `sequence` | E3002 (real) |
| `e3002_map_missing_mem_other_effect` | `map` in `sequence proc[device_io]` with a print | E3002 (real) |
| `e3010_map_only_other_space_declared` | `map[.., mem(normal)]` in `sequence proc[mem(atomic)]` where nothing uses `mem(atomic)` | E3010 (real) |

`mem(device)` is reserved for the driver library, so there is no trial for a `proc[mem(device)]` sequence.

Run alone: `make -C trials/error_enforcement_addition/list_map_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.


No E3011 (space mismatch) trial: the compiler does not raise E3011 for any list operation today (the alignment check exists but is never reached, a gap that predates these builtins), so a sequence that declares one memory space and uses a list builtin of another space that it subsumes compiles. The `e3010_*_only_other_space_declared` trial pins what is reported when the declared space is not used at all.