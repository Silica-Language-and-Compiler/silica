# param_types_after_sum_addition

Suspected defect (found by reading, not reproduced): the emitters' `param_type_at_index` splits the parameter-type string at every `|`,
and a sum type such as `:none | (:some, string)` contains `|` itself. A parameter that follows a sum-typed parameter would then be looked up at
the wrong index, so a float parameter could be passed or read in a general register instead of D0/S0, a narrow int could lose its
sign or zero extension, and so on. Each trial prints values that are wrong if a parameter after a sum is mis-typed. The expected outputs
are derived by hand and have not been run.

- `float64_second_after_sum`: float64 as the 2nd parameter after `:none | (:some, string)`, `:none | (:some, int64)`, `:a | :b | :c`, `:none | { n: int64 }`.
- `float64_third_and_last_after_sum`: float64 as 3rd and 4th (last) parameter after a sum, with int64 parameters between.
- `two_sums_then_float_and_int`: two sum parameters followed by a float64 and an int64, in both orders.
- `float32_after_sum`: float32 after a sum; float32 then float64.
- `narrow_ints_after_sum`: int8, uint16, uint8, int16 after a sum (sign and zero extension are visible in the output).
- `pointer_types_after_sum`: string, record and tuple parameters after a sum.
- `tail_loop_after_sum`: self tail loops of 100 turns carrying a sum and a float64 / float32.
- `actor_behaviour_sum_message_float_state`: a behaviour whose message is a sum and whose state is a float64.
- `call_chain_after_sum`: sum and float passed through two levels of calls.
- `function_returns_float_sum_and_float_only`: a float64-returning function whose only parameters are a sum and a float64.

Float lines use print_float64 / print_float32, so exactly representable values are used (x.25, x.5, x.125). The format "4.0" for a whole
float follows trials/actors_addition/behaviour_string_message_call_reply_values.scout.
No TRIAL_TARGETS file, so every target runs the suite.
