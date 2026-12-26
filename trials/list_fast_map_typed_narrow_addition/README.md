# list_fast_map_typed_narrow_addition

Typed `fast_map[T, U, S]` between same-width integer types (`int32`↔`uint32`, `int16`↔`uint16`, `int8`↔`uint8`), the only typed pairs the ESP32-S3 lowers, with the same expected output on the three hosted targets, `ESP32-S3_raw` and `x86_64-pc_uefi` (`TRIAL_TARGETS`: `host ESP32-S3_raw x86_64-pc_uefi`). Both directions are covered over the length set L (0, 1, one chunk of `T`, one chunk plus one, 37), unsigned comparisons selecting signed values, signed comparisons selecting unsigned values, and add and subtract among `U` constants. Nothing here multiplies, uses a 64-bit or floating-point lane, or overflows, because the ESP32-S3 rejects those with E2220 (or saturates signed overflow).

**Status: unbuilt; the `.silica` sources and `.scout` files were written ahead of the compiler form and the expected output is derived by reasoning; the `.ascomp` goldens (including `.esp32_s3.ascomp`) do not exist yet.**

The wider suite of typed pairs is `../list_fast_map_typed_addition` (hosts and UEFI only). The output is the exit status `0`.

Run: `make integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>` in this directory.
