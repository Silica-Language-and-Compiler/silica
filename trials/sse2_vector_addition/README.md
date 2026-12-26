# sse2_vector_addition

Passing trials for the direct vector functions of the SSE2 instruction set (sse2_ names), run on the x86-64 Linux machine (nix). Design: `compiler/design_documents/direct_vector_functions_design.md`; how to use them: `docs/direct-vector-functions.md`; specification §4.7 and §21.2.

Each program builds vectors with `sse2_ram_broadcast_*` and `sse2_ram_insert_*`, applies one or more `sse2_ram_*` functions, and prints every lane through `sse2_ram_extract_*` (one line of lanes per vector, separated by a space, then the exit status line 0). The expected `.scout` files were derived by hand from the lane rules (lane 0 is the lowest lane; wrapping or saturating arithmetic per the design note's inventory), by one script that writes each program and its expected output from the same description.

`TRIAL_TARGETS` names linux_x86_64 only. The suite has no `.ascomp` goldens yet: they are generated from the first real build's `.sams` (one per trial, per target, in the naming of the neighbouring suites) and are not part of this change.

The `sse2_doc_example_*` trials are the code shown in `docs/direct-vector-functions.md`; change one only together with that page.

`sse2_ram_add` and `sse2_ram_subtract` wrap; the `saturating_` functions stop at the lane type's limits.

| Trial |
| --- |
| `sse2_lane_order_int32x4` |
| `sse2_lane_order_int8x16` |
| `sse2_lane_order_int64x2` |
| `sse2_int8_add_subtract` |
| `sse2_uint8_add_subtract` |
| `sse2_int64_add` |
| `sse2_multiply_low_bits` |
| `sse2_bitwise_int16` |
| `sse2_compare_signed` |
| `sse2_compare_equal` |
| `sse2_min_max` |
| `sse2_vector_arguments_and_result` |
| `sse2_vector_survives_print` |
| `sse2_vector_case_result` |
| `sse2_vector_loop` |
| `sse2_doc_example_audio_mix` |
| `sse2_doc_example_pixels` |
| `sse2_doc_example_clamp` |
| `sse2_doc_example_block_compare` |
| `sse2_doc_example_select_by_mask` |
| `sse2_doc_example_xor_fold` |
