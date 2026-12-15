# compile_defects_discard_wider_operands_rejected_addition

`_: int32 <- x64 + y64` with int64 operands is rejected with E2003 exactly as the named binding `r: int32 <- x64 + y64` is (see compile_defects_named_wider_operands_rejected_addition): a typed discard checks its value against its declared type.

Expected: E2003 at line 5, column 21: "type mismatch: x64" (sect10.3.1). The offset in the golden was computed from the source, not taken from a compiler run.
