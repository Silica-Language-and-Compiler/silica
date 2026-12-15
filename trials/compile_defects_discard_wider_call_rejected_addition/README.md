# compile_defects_discard_wider_call_rejected_addition

`_: int32 <- c(7)` with c returning int64 is rejected with E2003: the call result is checked against the declared int32.

Expected: E2003 at line 13, column 21: "c returns int64, expected int32" (sect10.3.1). The offset in the golden was computed from the source, not taken from a compiler run.
