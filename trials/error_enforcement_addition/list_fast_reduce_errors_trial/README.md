# list_fast_reduce_errors_trial

Compile-failure trials for the list builtin `fast_reduce`. Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing trials are `list_fast_reduce_*` in `../../list_fast_reduce_addition`.

**Golden status: GUESSES.** Every `.golden_fail` here was written by hand before `fast_reduce` existed in the compiler: the line, column and offset follow the `fast_map` goldens (call position for E2005, E2022, E2003; the name of the enclosing function for E4059), and the message texts and reasons are invented. Re-derive every one from real compiler output (copy `.cur_fail`) after checking that the error code and the construct match the trial.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2005_two_arguments` | fast_reduce with two arguments (the function is missing) | E2005 |
| `e2005_one_argument` | fast_reduce with one argument | E2005 |
| `e2022_float32_elements` | fast_reduce over `List[float32, mem(normal)]` | E2022 |
| `e2022_float64_elements` | fast_reduce over `List[float64, mem(normal)]` | E2022 |
| `e2022_string_elements` | fast_reduce over `List[string, mem(normal)]` | E2022 |
| `e2003_result_type_mismatch` | the int64 result is bound to an int32 | E2003 |
| `e2003_init_type_mismatch` | the initial value is a string for an int64 list | E2003 |
| `e4059_acc_on_right_of_minus` | `x - acc` | E4059 |
| `e4059_acc_plus_acc` | `acc + acc` | E4059 |
| `e4059_acc_times_x_plus_one` | `acc * x + 1` | E4059 |
| `e4059_returns_element` | the function returns `x` | E4059 |
| `e4059_accumulator_in_condition` | the accumulator is inside the condition of the case | E4059 |
| `e4059_different_operations_in_arms` | the two arms of the case use different operations | E4059 |
| `e4059_function_value_in_binding` | a function value held in a binding is not visible | E4059 |
| `e4059_wrong_parameter_count` | the function takes one parameter, not two (the compiler may report another code first) | E4059 |

Run alone: `make -C trials/error_enforcement_addition/list_fast_reduce_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.

The `TRIAL_TARGETS` file limits this directory to the hosted targets: the raw targets reject `fast_reduce` with E2220 first, so the goldens would not match there.
