# compile_defects_etf_float_scalar_rejected_addition

`encode((:etf), v)` of a `float32` or a `float16` scalar is rejected with E2419: the (:etf) protocol has no form for it.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
