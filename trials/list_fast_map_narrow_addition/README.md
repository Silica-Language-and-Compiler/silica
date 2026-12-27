# list_fast_map_narrow_addition

`fast_map` over 8-, 16- and 32-bit integer lists, with the same expected output on the three hosted targets and
on `ESP32-S3_raw` (`TRIAL_TARGETS`: `host ESP32-S3_raw x86_64-pc_uefi`). Nothing here overflows a signed type, uses an int32
multiply, a 64-bit or floating-point lane, or a kernel more than four values deep, because the ESP32-S3
rejects those (E2220) and saturates signed overflow where the other targets wrap; the saturation is covered
in `list_fast_map_esp32s3_saturation_addition` (ESP32-S3 only). Unsigned arithmetic wraps on every target and
is covered here.

The trials build lists with a recursive function, apply `fast_map`, and check every element and the length in
the program against the same function applied to one element at a time (the unsigned-wrap trial uses literal
expected values). Lengths cross the 16-byte chunk (16 int8, 8 int16, 4 int32 per chunk). The output is the
exit status `0`.
