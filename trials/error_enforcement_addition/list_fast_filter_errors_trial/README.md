# list_fast_filter_errors_trial

Compile-failure trials for the list builtin `fast_filter` (spec §5.6.5). Each trial is rejected at compile time; the `.golden_fail` file should hold the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing `fast_filter` trials are `list_fast_filter_*` in `../../list_fast_filter_addition`.

**Golden status:** every `.golden_fail` here is the compiler output of a real run (the `.cur_fail` of the first trial run, copied unchanged after checking that the error code, message and location are the intended ones).

| Trial | Rule | Error |
| --- | --- | --- |
| `e4059_function_value_parameter` | a function value held in a parameter is not visible where fast_filter is called | E4059 |
| `e4059_print_in_predicate` | the predicate calls the builtin `print_int64` | E4059 |
| `e2003_returns_element_not_boolean` | the predicate returns the element instead of a boolean | E2003 |
| `e2022_string_elements` | fast_filter over `List[string, mem(normal)]` | E2022 |
| `e2005_one_argument` | `fast_filter` with one argument | E2005 |

Run alone: `make -C trials/error_enforcement_addition/list_fast_filter_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.

The `TRIAL_TARGETS` file limits this directory to the hosted targets.
