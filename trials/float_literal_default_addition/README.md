# float_literal_default_addition

A float literal has no width of its own (spec 7.3, 10.1.2): the type its position expects, else the type of the other operand of an arithmetic or comparison operator, else float64. 16777216.0 is 2^24, so adding 1.0 is lost in float32 and kept in float64: each line shows which width the operation ran at. Every trial runs on every target and ends with exit status 0.

1. `float_literal_default_float64`: literal-only operations are float64.
2. `float_literal_takes_float32_context`: a float32 (and float16) operand fixes the literal's width, literal on either side.
3. `float_literal_in_tuple_pattern`: a typed tuple pattern fixes the width of a literal in the tuple.
4. `float_literal_in_composite_argument`: tuple, record and literal-arithmetic arguments in non-first positions take the formal's width.
5. `float_literal_beside_builtin_call`: a built-in call result (`float64_to_float32`, `float32_inf`, `float32_to_float64`) fixes the literal's width.
6. `hex_literal_is_integer`: `0xff`, `0x1f`, `0xfe` are integers where nothing expects a type.

Error trials: `compile_defects_float_literal_pattern_width_rejected_addition`, `compile_defects_float_literal_untyped_default_rejected_addition`, `compile_defects_float_literal_mixed_bindings_rejected_addition`. Negative message literal trials: `compile_defects_float_temp_registers_addition/float_literal_message_{call,cast}_float64_neg_2_25`.

Written before the compiler change was built: the .scout files come from the expected lines in each trial's header, not from a run.
