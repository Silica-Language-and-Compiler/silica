# compile_defects_removed_float_conversions_rejected_addition

Calls to `float32_to_float64`, `float64_to_float32`, `float16_to_float32` and `float32_to_float16` are rejected with E2007 (unknown function): Silica has no data type conversions (2026-12-15). Each file is compiled alone.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
