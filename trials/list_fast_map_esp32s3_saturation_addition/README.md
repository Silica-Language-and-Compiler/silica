# list_fast_map_esp32s3_saturation_addition

Trials of the one documented difference of the ESP32-S3 `fast_map` lowering: **signed add, subtract and negate
in a `fast_map` function saturate on this target and wrap around on every other target.** A result that does
not fit the element type is clamped to the type's largest or smallest value (int8 `100 + 100` is 127,
`-100 - 100` is -128, negating -128 gives 127), where the other targets give -56, 100 and -128. When the true
result fits the type, every target gives the same value. Unsigned add, subtract and negate wrap on all targets,
and multiplication keeps the low bits on all targets; those are checked in `list_fast_map_narrow_addition`,
which runs on the hosted targets and the ESP32-S3 with one expected output.

The chip only has signed saturating vector add and subtract, so the lowering uses them as they are for signed
lanes; the difference is stated in the specification, section 5.6.4 (List `fast_map`).

The expected values in these trials are what the ESP32-S3 gives and no other target, so the suite runs on
`ESP32-S3_raw` only (`TRIAL_TARGETS`). Each program has a comment saying so.

| Trial | What it pins down |
| --- | --- |
| `list_fast_map_sat_int8_add` | int8 `x + 100` clamps to 127, `x + (0 - 100)` clamps to -128 (20 elements) |
| `list_fast_map_sat_int8_sub` | int8 `x - 100` clamps to -128, `x - (0 - 100)` clamps to 127 |
| `list_fast_map_sat_int8_negate` | int8 `-x`: -128 gives 127 |
| `list_fast_map_sat_int16_add_sub` | int16 add and subtract at both ends (32767 / -32768, 12 elements) |
| `list_fast_map_sat_int16_negate` | int16 `-x`: -32768 gives 32767 |
| `list_fast_map_sat_int32_add_sub` | int32 add and subtract at both ends (2147483647 / -2147483648, 10 elements) |
| `list_fast_map_sat_int32_negate` | int32 `-x`: -2147483648 gives 2147483647 |
| `list_fast_map_sat_int8_mixed_lanes` | int8 `x + 60` over 24 elements in two chunks: overflowing lanes clamp, the others are exact |

Every element and the length are checked in the program; the output is the exit status `0`.
