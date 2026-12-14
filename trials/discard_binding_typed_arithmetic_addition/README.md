# discard_binding_typed_arithmetic_addition

A discarded binding `_: T <- value` used to check `value` with no expected type, so the operands of `+ - * / %` defaulted to int64
and narrow-int or float arithmetic under `_: T <-` was rejected with E2003 (`a returns int32, expected int64`). The checker now checks
the value again against `T` when the lax check fails. One trial per type or operator:

- `+` with a(p) + b(q) under int8, int16, uint8, uint16, uint32, uint64, float16, float32, float64.
- `-`, `*`, `/`, `%` under int32 (`discard_int32_sub`, `_mul`, `_div`, `_mod`).
- `discard_float64_literal_add`: literal operands (guard). `discard_int16_parameter_add`: parameter operands, no calls.
- `discard_int32_nested_mul`: `(a(p) + b(q)) * a(q)`; its output order is derived from spec 7.8, not measured (PROVISIONAL).

Each trial's `a` and `b` print their own line and return their argument, `f` does the discarded binding and then prints `f`, `main`
prints `end`. Under a discarded binding the RIGHT operand runs first (spec 7.8), so the golden is `b a f end 0` (the last line is
the exit status). Spec 7.8 measured that order for int64 on the Mac host; the other types are expected to follow it.

The suite has no TRIAL_TARGETS file, so it runs on every target; the board runs of the narrow-int and float trials are unmeasured.
The rejection counterpart is `../compile_defects_discard_mixed_width_rejected_addition`.
