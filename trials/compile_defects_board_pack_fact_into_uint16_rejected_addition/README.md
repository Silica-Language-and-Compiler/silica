# compile_defects_board_pack_fact_into_uint16_rejected_addition

`s: uint16 <- board_pack@crystal_hz()`: `crystal_hz` declares uint32, which a uint16 cannot hold. The directory carries a stub `board_pack.silica` (the rule is by module name: `board_pack` and `board_pack_*`), so the trial does not need a board target.

Expected: E2003 (sect10.3.1) at line 2, column 27: "board_pack@crystal_hz returns uint32, expected uint16: a board-pack fact is produced in its declared type or in a wider integer type that holds every value of it, never a narrower one (Silica has no data type conversions)".

Golden hand-derived from the compiler source (type checker messages) and the source layout, never from a compiler run: re-derive it from real output after the next build (line, column, offset and the exact message text are the parts to confirm).
