# compile_defects_float_literal_pattern_width_rejected_addition

A float64 name in a tuple literal bound to a float32 typed pattern is rejected with E2005: only a width-less literal adapts to the pattern, a typed name never does.

Expected: E2005 (sect4.2.2); `pattern_wider_name.golden_fail` is PROVISIONAL: line 6, column 9, offset 304 and the message text are guesses from the source and the nearest existing goldens. Re-derive it from the real compiler output after the float literal change is built (and check the rule is E2005/E2003 as intended).
