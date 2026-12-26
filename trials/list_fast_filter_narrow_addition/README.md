# list_fast_filter_narrow_addition

`fast_filter` over 8-, 16- and 32-bit integer lists, with the same expected output on the three hosted targets and on `ESP32-S3_raw` (`TRIAL_TARGETS`: `host ESP32-S3_raw`). The predicates are comparisons only (and, or and a case on the element), so nothing overflows and there is no multiply, no 64-bit or floating-point lane.

Every trial builds a list with a recursive function, runs `fast_filter` and `filter` with the same predicate, checks that the two results are equal element by element, and prints the kept elements (or their count). Lengths cross the 16-byte chunk. The output is the printed values followed by the exit status `0`.
