# compile_defects_user_fn_uint32_into_int64_rejected_addition

`x: int64 <- g()` with `fn g() -> uint32`: an ordinary call never widens (the widening applies to a marked peek and to board-pack facts only).

Expected: E2003 (sect10.3.1) at line 9, column 21: "g returns uint32, expected int64".

Golden hand-derived from the compiler source (type checker messages) and the source layout, never from a compiler run: re-derive it from real output after the next build (line, column, offset and the exact message text are the parts to confirm).
