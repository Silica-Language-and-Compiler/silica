# compile_defects_removed_integer_conversions_rejected_addition

Calls to `to_int8`, `to_int16`, `to_int32`, `to_int64`, `to_uint8`, `to_uint16`, `to_uint32` and `to_uint64` are rejected with E2007 (unknown function): Silica has no data type conversions (2026-12-15). Each file is compiled alone.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
