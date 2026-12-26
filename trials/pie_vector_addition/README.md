# pie_vector_addition

Passing trials for the direct vector functions of the PIE (the ESP32-S3's vector instructions) instruction set (pie_ names), run on the ESP32-S3 boards. Design: `compiler/design_documents/direct_vector_functions_design.md`; how to use them: `docs/direct-vector-functions.md`; specification §4.7 and §21.2.

Each program builds vectors with `pie_ram_broadcast_*` and `pie_ram_insert_*`, applies one or more `pie_ram_*` functions, and prints every lane through `pie_ram_extract_*` (one line of lanes per vector, separated by a space, then the exit status line 0). The expected `.scout` files were derived by hand from the lane rules (lane 0 is the lowest lane; wrapping or saturating arithmetic per the design note's inventory), by one script that writes each program and its expected output from the same description.

`TRIAL_TARGETS` names ESP32-S3_raw only. The suite has no `.ascomp` goldens yet: they are generated from the first real build's `.sams` (one per trial, per target, in the naming of the neighbouring suites) and are not part of this change.

The `pie_doc_example_*` trials are the code shown in `docs/direct-vector-functions.md`; change one only together with that page.

On the ESP32-S3 `pie_ram_add` and `pie_ram_subtract` saturate (the chip's only add and subtract), so the add and subtract trials expect 127 and -128 where the NEON and SSE2 suites expect wrapped values.

| Trial |
| --- |
| `pie_lane_order_int32x4` |
| `pie_lane_order_int8x16` |
| `pie_int8_add_subtract` |
| `pie_multiply_low_bits` |
| `pie_bitwise_int16` |
| `pie_compare_signed` |
| `pie_compare_equal` |
| `pie_min_max` |
| `pie_vector_arguments_and_result` |
| `pie_vector_survives_print` |
| `pie_vector_case_result` |
| `pie_vector_loop` |
| `pie_doc_example_audio_mix` |
| `pie_doc_example_clamp` |
| `pie_doc_example_block_compare` |
| `pie_doc_example_select_by_mask` |
| `pie_doc_example_xor_fold` |
