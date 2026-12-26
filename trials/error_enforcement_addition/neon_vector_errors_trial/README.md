# neon_vector_errors_trial

Compile-failure trials for the places a NEON vector value may not be (E2228) and for the lane index rule of `neon_ram_extract_*` and `neon_ram_insert_*` (E2229); `compiler/design_documents/direct_vector_functions_design.md` §7 and §9, specification §4.7 and §21.2. Both errors are raised in the pre-emit pass and reported at the function's declaration. They run on apple_silicon_mac and linux_aarch64 only (`TRIAL_TARGETS`): a compiler without the NEON set may report the E2220 for the neon_ function first, and which comes first there is not known.

**Golden status (2026-12-26): the seven goldens are real compiler output.** A real run on apple_silicon_mac gave the intended code on the intended construct (the declaration's name) for all seven, and each `<stem>.golden_fail` is an exact copy of the `.cur_fail` (the `linux_aarch64` goldens carry the same text and are not yet confirmed on that target). The text begins `module '<module>', function '<function>': the vector type ...` for E2228 and E2229. Two things to look at later, not defects of the trial: the compiler prints a type in its own spacing (`List [ int32 , mem ( normal ) ]`, `fn(x : neon_int32x4) -> ...`, `{lanes : ...}`), so the goldens pin that spacing. `e_neon_vector_in_transport_message` has no golden (see below) and was not run.


| Trial | Rule | Expected |
| --- | --- | --- |
| `e2229_neon_lane_index_out_of_range` | a lane index outside 0..3 | E2229 (real Mac output, 2026-12-26) |
| `e2229_neon_lane_index_not_literal` | a lane index that is not a literal | E2229 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_tuple` | a vector as a tuple element | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_record_field` | a vector as a record field | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_as_list_element` | a vector as the element type of a list: refused by design, the message says why and names `neon_load_list_int32x4` | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_sum_variant` | a vector as a variant of a sum type: stays refused after vectors are allowed in tuples and records | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_function_type` | a vector in a function type: stays refused | E2228 (real Mac output, 2026-12-26) |

`e_neon_vector_in_transport_message` has a `.no_golden_fail` marker: a vector in a message that can cross a transport (design note §13, not written yet), error code and position unknown; it needs the `wire_etf` module, which a single-file isolated compile may not find. Re-derive when the check is written.

The `e2228_neon_vector_in_tuple` and `e2228_neon_vector_in_record_field` trials are to be deleted or converted when tuples and records may hold vectors (see `../../neon_vector_aggregate_addition`).
