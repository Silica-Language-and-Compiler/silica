# device_reads_typed_esp32s3_addition

Board-only trials of typed device reads (spec section 9.2.2.3): a `peek(w, :r) impl Register32 {}` and a
board-pack fact (`board_pack@crystal_hz()`) are produced in the integer type the binding asks for when that type
holds every value of the hardware's unsigned type (uint32 -> uint64 or int64), with no sign extension and no
conversion builtin. Narrowing is E2212 (peek) or E2003 (board-pack fact); those, and the controls, are the
`compile_defects_*_rejected_addition` directories named below (host trials, self-contained).

The goldens are hand-derived from the source and the board facts, not from a run: re-derive from real output.
Neither board description has an 8-bit or 16-bit register, so the R8/R16 widenings have no board trial.

| Trial | Shows |
| --- | --- |
| `peek_r32_as_wide` | UART0's `:date` word (a plain 32-bit read/write register, restored afterwards) is written with 0x80000001 and read as an int64, a uint64 and a uint32: all print 2147483649 |
| `board_pack_fact_as_int64` | `sclk: int64 <- board_pack@crystal_hz()` (40000000), `sclk * 1000` in int64 (40000000000, which overflows uint32), and the function-body tail form: prints 40000000, 40000000000, 40000000 |

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=device_reads_typed_esp32s3_addition` from `trials/`.

Compile-failure trials (host, one per directory): `compile_defects_peek_r32_into_uint16_rejected_addition` and
`..._peek_r32_into_int32_rejected_addition` (E2212), `..._board_pack_fact_into_uint16_rejected_addition` (E2003),
`..._marker_on_name_into_int64_rejected_addition` (E2212: only a peek widens), `..._user_fn_uint32_into_int64_rejected_addition`
(E2003: an ordinary call never widens).
