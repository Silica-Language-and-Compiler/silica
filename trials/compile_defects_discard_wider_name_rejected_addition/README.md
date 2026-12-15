# compile_defects_discard_wider_name_rejected_addition

`_: int32 <- x64` with an int64 parameter is rejected with E2003: a bare identifier is checked against the declared int32.

Expected: E2003 at line 5, column 21: "type mismatch: x64" (sect10.3.1). The offset in the golden was computed from the source, not taken from a compiler run.
