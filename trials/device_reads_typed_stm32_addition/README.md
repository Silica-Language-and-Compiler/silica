# device_reads_typed_stm32_addition

Board-only trials of typed device reads (spec section 9.2.2.3): a `peek(w, :r) impl Register32 {}` and a
board-pack fact (`board_pack@crystal_hz()`) are produced in the integer type the binding asks for when that type
holds every value of the hardware's unsigned type (uint32 -> uint64 or int64), with no sign extension and no
conversion builtin. Narrowing is E2212 (peek) or E2003 (board-pack fact); those, and the controls, are the
`compile_defects_*_rejected_addition` directories named below (host trials, self-contained).

The goldens are hand-derived from the source and the board facts, not from a run: re-derive from real output.
Neither board description has an 8-bit or 16-bit register, so the R8/R16 widenings have no board trial.

| Trial | Shows |
| --- | --- |
| `peek_r32_as_wide` | GPIOA's `:moder` (reset 0xABFFFFFF, bit 31 set by PA15's alternate function, which the runtime never changes) is read as an int64, a uint64 and a uint32; a flag per read says the value lies in [2^31, 2^32): prints 1, 1, 1 |
| `board_pack_fact_as_int64` | `crystal_hz()` (0: no HSE crystal on the NUCLEO) and `flash_base()` (0x08000000) into int64, `flash_base * 32` in int64 (4294967296, overflows uint32) and the function-body tail form: prints 0, 4294967296, 134217728 |

Run: `make integrate TRIAL_TARGET=STM32-L476RG_raw TRIAL_SUITES=device_reads_typed_stm32_addition` from `trials/`.
