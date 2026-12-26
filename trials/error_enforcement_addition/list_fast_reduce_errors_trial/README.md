# list_fast_reduce_errors_trial

Compile-failure trials for the list builtin `fast_reduce`. Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing trials are `list_fast_reduce_*` in `../../list_fast_reduce_addition`.

**Golden status: GUESSES.** Every `.golden_fail` here was written by hand before `fast_reduce` existed in the compiler: the line, column and offset follow the `fast_map` goldens (call position for E2005, E2022, E2003; the name of the enclosing function for E4059), and the message texts and reasons are invented. Re-derive every one from real compiler output (copy `.cur_fail`) after checking that the error code and the construct match the trial.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2005_two_arguments` | fast_reduce with two arguments (the function is missing) | E2005: `fast_reduce expects 3 arguments (list, initial value, function)` |
| `e2005_one_argument` | fast_reduce with one argument | E2005, same message |
| `e2022_float32_elements` | fast_reduce over `List[float32, mem(normal)]` | E2022: `fast_reduce over a List whose elements are float32: fast_reduce combines the elements in a different order than first to last, and float addition and multiplication cannot be reordered without changing the result, so use reduce` |
| `e2022_float64_elements` | fast_reduce over `List[float64, mem(normal)]` | E2022, the float message with `float64` |
| `e2022_string_elements` | fast_reduce over `List[string, mem(normal)]` | E2022: `fast_reduce over a List whose elements are string: fast_reduce combines the elements on the processor's vector unit, and only the integer types can be combined there in any order, so use reduce` |
| `e2022_boolean_elements` | fast_reduce over `List[boolean, mem(normal)]` | E2022, the same message with `boolean` |
| `e2022_record_elements` | fast_reduce over a list of records `{ a: int64, b: int64 }` | E2022, the same message with the record type |
| `e2022_tuple_elements` | fast_reduce over a list of tuples `(int64, int64)` | E2022, the same message with `(int64, int64)` |
| `e2003_result_type_mismatch` | the int64 result is bound to an int32 | E2003: `fast_reduce returns int64, expected int32` |
| `e2003_init_type_mismatch` | the initial value is a string for an int64 list | E2003 |
| `e2003_function_wrong_parameter_count` | the function `k` takes one parameter, not two | E2003 at the function argument: `type mismatch: k is (int64) -> int64, expected (int64, int64) -> int64` |
| `e3001_fast_reduce_outside_sequence` | fast_reduce in the body of a plain function | E3001 |
| `e4059_acc_on_right_of_minus` | `x - acc` | E4059 |
| `e4059_acc_plus_acc` | `acc + acc` | E4059 |
| `e4059_acc_times_x_plus_one` | `acc * x + 1` | E4059 |
| `e4059_returns_element` | the function returns `x` | E4059 |
| `e4059_accumulator_in_condition` | the accumulator is inside the condition of the case | E4059 |
| `e4059_different_operations_in_arms` | the two arms of the case use different operations | E4059 |
| `e4059_function_value_in_binding` | a function value held in a binding is not visible | E4059 |

All the unsupported-shape E4059 trials share one reason, located at the enclosing function's declaration: `uses the accumulator other than as one operand of +, -, *, band, bor, bxor or a minimum or maximum selection: ...`. The `fast_reduce` call must sit in a `sequence proc[mem(normal)]` (E3001 outside any sequence, E3002 without `mem(normal)`, E3011 for another space; the same rule for `reduce` is tested in `../list_reduce_errors_trial`).

Run alone: `make -C trials/error_enforcement_addition/list_fast_reduce_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.

The `TRIAL_TARGETS` file limits this directory to the hosted targets: the raw targets reject `fast_reduce` with E2220 first, so the goldens would not match there.
