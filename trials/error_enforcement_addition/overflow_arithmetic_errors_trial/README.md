# overflow_arithmetic_errors_trial

Compile-failure trials for the saturating and down-on-overflow arithmetic built-ins (spec §7.3.3). Each trial is rejected at compile time; the
`.golden_fail` file is the expected compiler output. The directory is a `*_trial` sub-trial of `error_enforcement_addition` with its own
Makefile (run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing
trials are `../../saturating_arithmetic_addition` and `../../down_on_overflow_arithmetic_addition`.

**Golden status: guesses.** No compiler had these built-ins when the files were written, so every `.golden_fail` is a guess (message text,
line, column, offset and the stage lines are derived from the neighbouring suites) and must be re-derived from real compiler output
(copy `.cur_fail`) after the first run; the error code and the construct are what each trial checks.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2005_saturating_add_one_argument` | one argument for a two-argument built-in | E2005, `saturating_add_int8 expects 2 argument(s)` |
| `e2005_saturating_negate_two_arguments` | two arguments for a one-argument built-in | E2005, `saturating_negate_int8 expects 1 argument(s)` |
| `e2003_saturating_add_mixed_types` | an int8 and an int16 argument | E2003 |
| `e2003_saturating_add_float_argument` | a float64 argument | E2003 |
| `e2003_result_bound_wrong_type` | the int8 result bound to an int16 name | E2003, `saturating_add_int8 returns int8, got expected type int16` |
| `e2007_saturating_negate_uint8` | no negate for unsigned types | E2007, `unknown function: saturating_negate_uint8` |
| `e2007_down_on_overflow_negate_uint8` | no negate for unsigned types | E2007 |
| `e2007_saturating_add_float32` | the families are integer-only | E2007 |
| `e4059_down_on_overflow_in_fast_map` | the operation can fail, so it is not lane-pure | E4059 |
| `e4059_saturating_in_fast_map` | no vector form (`map` takes it) | E4059 |
| `e4058_saturating_in_con_time_fn` | not allowed in a `con_time_fn` | E4058 |
| `e4058_down_on_overflow_in_con_time_fn` | not allowed in a `con_time_fn` | E4058 |

`TRIAL_TARGETS` restricts the directory to host targets (the `e4059_*` goldens are the hosted compilers' answers; the raw targets reject `fast_map` with E2220 first).

Run alone: `make -C trials/error_enforcement_addition/overflow_arithmetic_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
