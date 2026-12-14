# compile_defects_discard_mixed_width_rejected_addition

`_: int32 <- a(p) + c(7)` with `a` returning int32 and `c` returning int64 must stay rejected with E2003 after the discarded-binding
typed re-check (see `../discard_binding_typed_arithmetic_addition`). The `.golden_fail` text is PROVISIONAL: it names the message
`a returns int32, expected int64` and the position of `a(p)`; the exact text, specification section and offset are to be taken from a real run.
