# compile_defects_float_temp_registers_addition

Valid programs whose float values the hosted emitters corrupt (found 2026-12-04, trial
`stack_chunks_addition/tail_loop_float_and_record_params`). Each trial has one shape and a mathematically
correct `.scout`; the header comment of each `.silica` states the arithmetic and the value the compiler printed
before the fix. Unlike the rejection defects, none of these stops the compile, so the suite shares one directory.

- Float temporary clobbers a live float value: the element temp of a tuple or record literal with a float
  element was D9/S9/H9 (the second float home), and a float prim asked into X8-X15 (spawn state, actor message)
  was computed in D8-D15. Trials `float_record_*`, `float_tuple_*`, `float32_record_*`, `float16_record_*`,
  `float_actor_message_and_state_keep_float_values`.
- Defect A: float arguments are built in place in D0-D7 and a later argument's evaluation overwrites an
  earlier one. Trials `float_args_*`, `float32_args_computed`.
- Defect B: a list literal with computed float elements stores zeros. Trials `float_list_*`,
  `float32_list_literal_computed_elements`.
- Float left operand not saved across a user call on the right (found 2026-12-12): in a function with any binding, a
  float sum, difference, product or comparison whose left side is a prim and whose right side is a user call lost the
  left value, because the callee used D1/S1/H1. Trials `float_sum_kept_across_call_*` (`_int_guard` pins the integer
  equivalents, which were already right).
- Float literal in a message position (found 2026-12-04, trial_fix12 reproducers). An `actor_ref` carries no message
  type, so a bare float literal sent to a behaviour had no receiving type and was lexed as an integer; it is now a
  float64 value. Trials `float_literal_message_call_float64_*`, `float_literal_message_cast_float64_*` pin the
  float64 receiver (the cast trials end the run from the printing behaviour with `cast_exit(0)`, so main returns the
  exit code), and `float_literal_spawn_state_float{64,32,16}` pin a literal spawn state, which takes the behaviour's
  state type and is right for all three widths. All of them print the right value on the compiler of 2026-12-04 and
  must stay right.

## Open

Language questions with no trial yet (a trial would pin an answer nobody has chosen). Today's values are from the
compiler of 2026-12-04 (`beh(msg, state) -> (:reply, msg + state, state)`, state 1.5, mathematically right value in brackets):

- A bare float literal sent to a float32 or float16 behaviour: `call` with 2.25 gives 1.5 [3.75], with 2.0 gives 1.5
  [3.5]; `cast` of either to a printing float32 or float16 behaviour prints 0.0. The literal is a float64 value on the
  untyped channel and the receiver reads its bits at the narrower width. Choices: typed actor refs, reject a literal
  with no width in a message position, or leave it.
- An integer literal sent to a float behaviour: `call(w, 2 ...)` to a float64 or float32 behaviour is accepted and
  gives 1.5 (the word 2 read as float bits). Neither rejected nor converted (no data type conversions in Silica).
- A float literal inside a record or tuple message: `{ v: 2.25 }` to `msg: { v: float64 }` gives 1.5 [3.75] but to
  `{ v: float32 }` gives 3.75; `(:t, 2.25)` to `(:t, float64)` gives 3.75 but to `(:t, float32)` gives 1.5 [3.75].
  The two default widths for an untyped float literal (float64 for bare and tuple forms, float32 for record fields)
  disagree.
