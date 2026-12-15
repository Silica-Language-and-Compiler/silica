# compile_defects_discard_mixed_width_rejected_addition

`_: int32 <- a(p) + c(7)` with `a` returning int32 and `c` returning int64 must stay rejected with E2003. A typed discard checks its value against the declared type exactly as a named binding does
(see `../discard_binding_typed_arithmetic_addition`), so the error is reported at `c(7)` (line 22, column 28, offset 544):
`c returns int64, expected int32`. The `.golden_fail` was re-derived by hand for this rule, not taken from a run.
