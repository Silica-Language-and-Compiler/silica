# list_fast_map_typed_errors_trial

Compile-failure trials for the typed list builtin `fast_map[T, U, S](xs, f)` (spec §20.1.4, `list_implementation_design.md`). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing typed trials are in `../../list_fast_map_typed_addition` and `../../list_fast_map_typed_narrow_addition`.

**Golden status: ALL `.golden_fail` FILES ARE GUESSES.** They were written before the typed form was built, by copying the layout of `../list_fast_map_errors_trial` goldens (real compiler output) and substituting the message, the line, the column and the offset. The message shapes of E2005, E2022 and the E4059 tail are modelled on the existing goldens (E2005 `fast_map expects 2 arguments (list, function)`; E2022 source `fast_map over a List whose elements are <T>: ... only the integer types, float32 and float64 have vector lanes`; E2022 result `fast_map to a List whose elements are <U>: ... only the integer types, float32, float64 and boolean have vector lanes for a result, so use map`); the E2003 messages, the E4059 wording for the selection and the line and column of the type errors are plain guesses. E4059 is reported at the enclosing function's declaration (`fn bad`, column 4). Re-derive every golden from the `.cur_fail` of a real run before trusting it.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2005_one_argument` | typed `fast_map` with one argument | E2005 |
| `e2022_string_source` | `fast_map[string, int64, S]`: the source element type has no vector lane | E2022 |
| `e2022_string_result` | `fast_map[int64, string, S]`: the result element type has no vector lane | E2022 |
| `e2022_record_result` | `fast_map[int64, { k: int64, v: int64 }, S]` | E2022 |
| `e2003_function_wrong_result_type` | a `fn(int32) -> int32` passed to `fast_map[int32, float32, S]` | E2003 |
| `e2003_result_bound_wrong_type` | the `List[float32, S]` result bound as a `List[int32, S]` | E2003 |
| `e4059_selects_t_by_u_comparison_different_width` | the kernel selects an element-type (int32) value by a comparison of a float64 value (a different lane width) | E4059 |
| `e4059_print_in_body` | the kernel calls the builtin `print_int64` | E4059 |
| `e4059_function_value_parameter` | the function is a parameter of the enclosing function, not visible where `fast_map` is called | E4059 |
| `e4059_integer_division_among_u_constants` | integer `/` among the U constants of a selection can fail | E4059 |

Run alone: `make -C trials/error_enforcement_addition/list_fast_map_typed_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.

The `TRIAL_TARGETS` file limits this directory (the parent run skips it on any other target, see `INTEGRATE_CHILD` in `trials/silica_compiler.mk`) to the hosted targets.
