# compile_defects_float_literal_untyped_default_rejected_addition

An untyped tuple pattern element bound from a float literal is a float64 (the default), so passing it to print_float32 is rejected with E2003. If untyped pattern elements are themselves rejected (E2006), re-derive and tell the coordinator.

Expected: E2003 (sect10.3.1); `untyped_literal_is_float64.golden_fail` is PROVISIONAL: line 6, column 9, offset 276 and the message text are guesses from the source and the nearest existing goldens. Re-derive it from the real compiler output after the float literal change is built (and check the rule is E2005/E2003 as intended).
