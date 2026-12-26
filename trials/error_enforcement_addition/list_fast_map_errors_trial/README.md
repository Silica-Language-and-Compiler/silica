# list_fast_map_errors_trial

Compile-failure trials for the list builtin `fast_map` (spec §20.1.4, `list_implementation_design.md`). Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `fast_map` trials are `list_fast_map_*` in `../../list_fast_map_addition`.

**Golden status: derived from real compiler output** (copied from `.cur_fail`); the error code and the construct were checked against each trial.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e4059_print_in_body` | the function passed to fast_map calls the builtin `print_int64` | E4059 |
| `e4059_integer_division` | integer `/` can fail, no vector form | E4059 |
| `e4059_integer_remainder` | integer `%` can fail, no vector form | E4059 |
| `e4059_recursion` | the function passed to fast_map is recursive | E4059 |
| `e4059_function_value_parameter` | a function value held in a parameter is not visible where fast_map is called | E4059 |
| `e4059_case_on_integer_patterns` | `case` on an integer value with integer patterns (only boolean conditions with true/false are lane-pure) | E4059 |
| `e4059_allocation` | `prepend` inside the function passed to fast_map | E4059 |
| `cross_module_not_inline_trial` | calls a plain `fn` of another module (not an `inline_fn`); own directory because it needs two modules | E4059 |
| `e2022_boolean_elements` | fast_map over `List[boolean, mem(normal)]` | E2022 |
| `e2022_record_elements` | fast_map over a list of records | E2022 |
| `e2022_string_elements` | fast_map over `List[string, mem(normal)]` | E2022 |
| `e2005_one_argument` | `fast_map` with one argument | E2005 |

Run alone: `make -C trials/error_enforcement_addition/list_fast_map_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.

The `TRIAL_TARGETS` file limits this directory (the parent run skips it on any other target, see `INTEGRATE_CHILD` in `trials/silica_compiler.mk`) to the hosted targets: the raw targets reject `fast_map` with E2220, so the goldens would not match there.
