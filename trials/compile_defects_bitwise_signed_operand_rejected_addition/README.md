# compile_defects_bitwise_signed_operand_rejected_addition

`word band byte_mask` with two int64 operands is rejected with E2003 (spec 7.3.1: band, bor, bxor, bnot, shl,
shr, rotl and rotr take operands of one unsigned type, and there is no conversion). Found 2026-12-15 when the
ESP32-S3 UART1 driver's `read_byte` (a peek produced as int64, then `word band byte_mask`) failed with the bare
"type mismatch: word": the rule was right, the message said nothing about it. The message now names the
operator, the rule and the operand's type.

Expected: E2003 (sect7.3.1) at line 9, column 32 (`word`). `signed_band_operands_rejected.golden_fail` is
PROVISIONAL (hand-derived from the source and the new message text): re-derive it from the real compiler output.
