# compile_defects_float_literal_mixed_bindings_rejected_addition

Two typed bindings of different float widths still do not compare: only literals adapt, so x32 < y64 is E2003.

Expected: E2003 (sect10.3.1); `mixed_bindings_still_rejected.golden_fail` is PROVISIONAL: line 7, column 9, offset 320 and the message text are guesses from the source and the nearest existing goldens. Re-derive it from the real compiler output after the float literal change is built (and check the rule is E2005/E2003 as intended).
