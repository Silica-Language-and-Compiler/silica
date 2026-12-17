# compile_defects_etf_float_sum_payload_rejected_addition

A sum type with a `float32` or `float16` variant payload passed to `encode((:etf), ...)` is rejected with E2419.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
