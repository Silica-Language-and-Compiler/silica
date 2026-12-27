# neon_vector_addition

Passing trials for the direct vector functions of the NEON instruction set (neon_ names), run on the Mac and the Raspberry Pi (pix). Design: `compiler/design_documents/direct_vector_functions_design.md`; how to use them: `docs/direct-vector-functions.md`; specification §4.7 and §21.2.

Each program builds vectors with `neon_ram_broadcast_*` and `neon_ram_insert_*`, applies one or more `neon_ram_*` functions, and prints every lane through `neon_ram_extract_*` (one line of lanes per vector, separated by a space, then the exit status line 0). The expected `.scout` files were derived by hand from the lane rules (lane 0 is the lowest lane; wrapping or saturating arithmetic per the design note's inventory), by one script that writes each program and its expected output from the same description.

`TRIAL_TARGETS` names apple_silicon_mac and linux_aarch64 only. The suite has no `.ascomp` goldens yet: they are generated from the first real build's `.sams` (one per trial, per target, in the naming of the neighbouring suites) and are not part of this change.

The `neon_doc_example_*` trials are the code shown in `docs/direct-vector-functions.md`; change one only together with that page.

`neon_ram_add` and `neon_ram_subtract` wrap; the `saturating_` functions stop at the lane type's limits.

| Trial |
| --- |
| `neon_lane_order_int32x4` |
| `neon_lane_order_int8x16` |
| `neon_lane_order_int64x2` |
| `neon_int8_add_subtract` |
| `neon_uint8_add_subtract` |
| `neon_int64_add` |
| `neon_multiply_low_bits` |
| `neon_bitwise_int16` |
| `neon_compare_signed_unsigned` |
| `neon_compare_equal` |
| `neon_min_max` |
| `neon_select_by_mask` |
| `neon_vector_arguments_and_result` |
| `neon_vector_survives_print` |
| `neon_vector_case_result` |
| `neon_vector_loop` |
| `neon_doc_example_audio_mix` |
| `neon_doc_example_pixels` |
| `neon_doc_example_clamp` |
| `neon_doc_example_block_compare` |
| `neon_doc_example_select_by_mask` |
| `neon_doc_example_xor_fold` |
