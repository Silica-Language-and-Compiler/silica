# compile_defects_etf_float_decode_target_rejected_addition

`decode((:etf), f)` bound to `(:ok, float32) | (:rejected, atom)` (or float16) is rejected with E2419.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
