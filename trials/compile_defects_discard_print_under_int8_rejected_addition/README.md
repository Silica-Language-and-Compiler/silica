# compile_defects_discard_print_under_int8_rejected_addition

`_: int8 <- println("x")` is rejected with E2003: println yields atom, and a typed discard checks its value against the declared type (write `_: atom <- println("x")`).

Expected: E2003 at line 5, column 20: "print_string expects atom result, got int8" (sect10.3.1). The offset in the golden was computed from the source, not taken from a compiler run.
