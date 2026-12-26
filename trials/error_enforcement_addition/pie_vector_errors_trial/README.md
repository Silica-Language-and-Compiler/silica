# pie_vector_errors_trial

Compile-failure trials for the places a PIE vector value may not be (E2228) and for the lane index rule of `pie_ram_extract_*` and `pie_ram_insert_*` (E2229); `compiler/design_documents/direct_vector_functions_design.md` §7 and §9, specification §4.7 and §21.2. Both errors are raised in the pre-emit pass and reported at the function's declaration. They run on ESP32-S3_raw only (`TRIAL_TARGETS`): a compiler without the PIE set may report the E2220 for the pie_ function first, and which comes first there is not known.

**Golden status: every golden is a GUESS (not yet run on ESP32-S3_raw).** On 2026-12-26 they were re-derived from the real output of `neon_vector_errors_trial` on apple_silicon_mac: the message text begins `module '<module>', function '<function>': the vector type ...` as the real output does, with the pie names substituted, the position at the declaration's name, the byte offset recomputed from each source. The same text is the golden of every listed compiler (`<stem>.ESP32-S3_raw.golden_fail`).


| Trial | Rule | Expected |
| --- | --- | --- |
| `e2229_pie_lane_index_out_of_range` | a lane index outside 0..3 | E2229 (guess) |
| `e2229_pie_lane_index_not_literal` | a lane index that is not a literal | E2229 (guess) |
| `e2228_pie_vector_in_tuple` | a vector as a tuple element | E2228 (guess) |
| `e2228_pie_vector_in_record_field` | a vector as a record field | E2228 (guess) |
| `e2228_pie_vector_as_list_element` | a vector as the element type of a list: refused by design, the message says why and names `pie_load_list_int32x4` | E2228 (guess) |
| `e2228_pie_vector_in_sum_variant` | a vector as a variant of a sum type: stays refused after vectors are allowed in tuples and records | E2228 (guess) |
| `e2228_pie_vector_in_function_type` | a vector in a function type: stays refused | E2228 (guess) |

`e_pie_vector_in_transport_message` has a `.no_golden_fail` marker: a vector in a message that can cross a transport (design note §13, not written yet), error code and position unknown; it needs the `wire_etf` module, which a single-file isolated compile may not find. Re-derive when the check is written.

The `e2228_pie_vector_in_tuple` and `e2228_pie_vector_in_record_field` trials are to be deleted or converted when tuples and records may hold vectors (see `../../pie_vector_aggregate_addition`).
