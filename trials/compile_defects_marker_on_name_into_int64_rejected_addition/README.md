# compile_defects_marker_on_name_into_int64_rejected_addition

`w32: uint32 <- peek(...) impl Register32 {}; x: int64 <- w32 impl Register32 {}`: the marker on a plain name still asserts its type exactly (check_marker_result is unchanged); only a marked `peek` is produced in a wider integer type.

Expected: E2212 (sect9.2.2.3) at line 18, column 21: "an expression marked impl Register32 {} has type uint32, expected int64 (silica_device_actor_specification.md §4.8)".

Golden hand-derived from the compiler source (type checker messages) and the source layout, never from a compiler run: re-derive it from real output after the next build (line, column, offset and the exact message text are the parts to confirm).
