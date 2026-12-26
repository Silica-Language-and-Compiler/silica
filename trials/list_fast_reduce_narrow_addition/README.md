# list_fast_reduce_narrow_addition

`fast_reduce` over 8-, 16- and 32-bit integer lists, with the same expected output on the three hosted targets, `ESP32-S3_raw` and `x86_64-pc_uefi` (`TRIAL_TARGETS`: `host ESP32-S3_raw x86_64-pc_uefi`). **Status: expected outputs are derived by reasoning and unverified until run.** Nothing here uses a 64-bit lane, an int32 multiply, a kernel more than four values deep, or overflows an 8- or 16-bit type, because the ESP32-S3 rejects the first three (E2220) and `reduce` may not cut 8- and 16-bit results to the type's width. The int32 sum that overflows (`list_fast_reduce_narrow_int32_sum_overflow_wraps`) must wrap on every target, which proves the ESP32-S3 does not saturate in a reduction.

Each trial prints the result of `fast_reduce`, then the result of `reduce` for the same list and function (two lines per case), then the exit status `0` (`1` if the two differ). Some lists cross the 16-byte chunk (17 int8, 20 int16, 33 uint8 elements).
