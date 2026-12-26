# neon_vector_errors_trial

Compile-failure trials for the places a NEON vector value may not be (E2228) and for the lane index rule of `neon_extract_*` and `neon_insert_*` (E2229); `compiler/design_documents/direct_vector_functions_design.md` §7 and §9, specification §4.7 and §21.2. Both errors are raised in the pre-emit pass and reported at the function's declaration. They run on apple_silicon_mac and linux_aarch64 only (`TRIAL_TARGETS`): a compiler without the NEON set may report the E2220 for the neon_ function first, and which comes first there is not known.

**Golden status: every golden is a GUESS**, written from the design note's message formats with the positions computed from the sources (the declaration's name). Re-derive them from real compiler output after the first build. The same text is the golden of every listed compiler (`<stem>.golden_fail` for apple_silicon_mac, `<stem>.<target>.golden_fail` for the others), because the messages name no target.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2229_neon_lane_index_out_of_range` | a lane index outside 0..3 | E2229 (guess) |
| `e2229_neon_lane_index_not_literal` | a lane index that is not a literal | E2229 (guess) |
| `e2228_neon_vector_in_tuple` | a vector as a tuple element | E2228 (guess) |
| `e2228_neon_vector_in_record_field` | a vector as a record field | E2228 (guess) |
