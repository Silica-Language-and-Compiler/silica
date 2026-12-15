# compile_defects_named_wider_operands_rejected_addition

`r: int32 <- x64 + y64` with int64 operands is rejected with E2003. Parity proof for compile_defects_discard_wider_operands_rejected_addition: the discarded form reports the same line, column and message. r is read afterwards so E1055 cannot fire.

Expected: E2003 at line 5, column 21: "type mismatch: x64" (sect10.3.1). The offset in the golden was computed from the source, not taken from a compiler run.
