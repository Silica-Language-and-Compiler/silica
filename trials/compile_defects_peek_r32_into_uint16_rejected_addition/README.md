# compile_defects_peek_r32_into_uint16_rejected_addition

A `peek(w, :status) impl Register32 {}` (a uint32 register) bound to a `uint16`, which cannot hold every uint32 value.

Expected: E2212 (sect9.2.2.3) at line 17, column 22: "peek ... impl Register32 {} reads a uint32, which uint16 cannot hold: a register read is produced in its register's type or in a wider integer type that holds every value of it, never a narrower one (Silica has no data type conversions; silica_device_actor_specification.md §4.8)". The register read is produced in its own type or in a wider integer type that holds every value of it (uint32 -> uint64 or int64), never a narrower one.

Golden hand-derived from the compiler source (type checker messages) and the source layout, never from a compiler run: re-derive it from real output after the next build (line, column, offset and the exact message text are the parts to confirm).

One trial per directory (a rejected unit aborts the batch). The description is the trial's own, as in `error_enforcement_addition/device_peek_marker_type_trial`, so the directory compiles on any target.
