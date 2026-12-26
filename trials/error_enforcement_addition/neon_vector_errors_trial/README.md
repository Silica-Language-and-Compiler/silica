# neon_vector_errors_trial

Compile-failure trials for the places a NEON vector value may not be (E2228) and for the lane index rule of `neon_ram_extract_*` and `neon_ram_insert_*` (E2229); `compiler/design_documents/direct_vector_functions_design.md` §7 and §9, specification §4.7 and §21.2. Both errors are raised in the pre-emit pass and reported at the function's declaration. They run on apple_silicon_mac and linux_aarch64 only (`TRIAL_TARGETS`): a compiler without the NEON set may report the E2220 for the neon_ function first, and which comes first there is not known.

**Golden status: every golden is a GUESS**, written from the design note's message formats with the positions computed from the sources (the declaration's name). Re-derive them from real compiler output after the first build. The same text is the golden of every listed compiler (`<stem>.golden_fail` for apple_silicon_mac, `<stem>.<target>.golden_fail` for the others), because the messages name no target.

**After the `ram_` rename (2026-12-26) every golden in this suite counts as a GUESS again, including those that were real compiler output before it: the function names in the messages and the file-name lines were renamed by hand, and the column and byte offset were recomputed from the renamed source (4 characters more per renamed name earlier on the line, 4 bytes more per renamed name earlier in the file). Re-derive each golden from the next run after the `ram_` rename; the stale `.cur_fail` files were deleted.**


| Trial | Rule | Expected |
| --- | --- | --- |
| `e2229_neon_lane_index_out_of_range` | a lane index outside 0..3 | E2229 (guess) |
| `e2229_neon_lane_index_not_literal` | a lane index that is not a literal | E2229 (guess) |
| `e2228_neon_vector_in_tuple` | a vector as a tuple element | E2228 (guess) |
| `e2228_neon_vector_in_record_field` | a vector as a record field | E2228 (guess) |
| `e2228_neon_vector_as_list_element` | a vector as the element type of a list: refused by design, the message says why and names `neon_load_list_int32x4` | E2228 (guess) |
| `e2228_neon_vector_in_sum_variant` | a vector as a variant of a sum type: stays refused after vectors are allowed in tuples and records | E2228 (guess) |
| `e2228_neon_vector_in_function_type` | a vector in a function type: stays refused | E2228 (guess) |

`e_neon_vector_in_transport_message` has a `.no_golden_fail` marker: a vector in a message that can cross a transport (design note §13, not written yet), error code and position unknown; it needs the `wire_etf` module, which a single-file isolated compile may not find. Re-derive when the check is written.

The `e2228_neon_vector_in_tuple` and `e2228_neon_vector_in_record_field` trials are to be deleted or converted when tuples and records may hold vectors (see `../../neon_vector_aggregate_addition`).
