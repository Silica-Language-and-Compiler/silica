# neon_vector_errors_trial

Compile-failure trials for the places a NEON vector value may not be (E2228) and for the lane index rule of `neon_ram_extract_*` and `neon_ram_insert_*` (E2229); `compiler/design_documents/direct_vector_functions_design.md` §7 and §9, specification §4.7 and §21.2. Both errors are raised in the pre-emit pass and reported at the function's declaration. They run on apple_silicon_mac and linux_aarch64 only (`TRIAL_TARGETS`): a compiler without the NEON set may report the E2220 for the neon_ function first, and which comes first there is not known.

**Golden status (2026-12-26): the goldens of `e2229_*`, `e2228_neon_vector_as_list_element`, `e2228_neon_vector_in_sum_variant` and `e2228_neon_vector_in_function_type` are real compiler output; the five trials added after vectors became legal in tuples and records (`e2228_neon_tuple_with_vector_as_list_element`, `e2228_neon_vector_behind_ref`, `e2003_*` and the E2401 transport trial) have GUESSED goldens, written from the planned message texts.** A real run on apple_silicon_mac gave the intended code on the intended construct (the declaration's name) for those, and each `<stem>.golden_fail` is an exact copy of the `.cur_fail` (the `linux_aarch64` goldens carry the same text and are not yet confirmed on that target). The text begins `module '<module>', function '<function>': the vector type ...` for E2228 and E2229. Two things to look at later, not defects of the trial: the compiler prints a type in its own spacing (`List [ int32 , mem ( normal ) ]`, `fn(x : neon_int32x4) -> ...`, `{lanes : ...}`), so the goldens pin that spacing. `e_neon_vector_in_transport_message` has no golden (see below) and was not run.


| Trial | Rule | Expected |
| --- | --- | --- |
| `e2229_neon_lane_index_out_of_range` | a lane index outside 0..3 | E2229 (real Mac output, 2026-12-26) |
| `e2229_neon_lane_index_not_literal` | a lane index that is not a literal | E2229 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_as_list_element` | a vector as the element type of a list: refused by design, the message says why and names `neon_load_list_int32x4` | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_sum_variant` | a vector as a variant of a sum type: stays refused after vectors are allowed in tuples and records | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_vector_in_function_type` | a vector in a function type: stays refused | E2228 (real Mac output, 2026-12-26) |
| `e2228_neon_tuple_with_vector_as_list_element` | a tuple holding a vector as the element type of a list: refused, as the vector itself is; the message says to keep the lanes in a `List[int32, mem(S)]` | E2228 (guess) |
| `e2228_neon_vector_behind_ref` | a vector as the value type of a `ref(..)` (also `ref?` and `buf`): a vector may be the whole type, a tuple element or a record field, and nothing else | E2228 (guess; the `ref(L, normal, T)` parameter form is copied from `compile_defects_ref_list_type_split_open_addition`) |
| `e2003_neon_vector_equality` | `a == b` on two vectors: no instruction compares two vectors to one boolean | E2003 from the type checker (guess) |
| `e2003_neon_record_with_vector_equality` | `a != b` on two records holding a vector: a record or tuple holding a vector is not compared as a whole | E2003 from the type checker (guess) |
| `e_neon_vector_in_transport_message` | a tuple holding a vector encoded with `encode((:etf), ..)`: a vector belongs to one instruction set, so a message that can reach another machine cannot carry it | E2401 at the `encode` call, from the type checker (guess) |

`e_neon_vector_in_transport_message` compiles with the `wire_etf` module, which the compiler finds by itself (the stage list in its golden shows `wire_etf.silica` compiled first, as for `compile_defects_etf_float_scalar_rejected_addition`), so it needs no file of its own beyond the source; the compiler reports the vector at the `encode` call as E2401, with the text `encode of (neon_int32x4, int64): component neon_int32x4 at () is ...`. The golden is a guess: the stage list of `wire_etf` is copied from that suite and the column is the `encode` call.

A vector inside a tuple or a record is accepted now (`../../neon_vector_aggregate_addition`), so the trials `e2228_neon_vector_in_tuple` and `e2228_neon_vector_in_record_field` are gone. The E2003 goldens have no `module ..., function ...` prefix (an expression-level error of the type checker) and the position is the left operand of the comparison: both are guesses.
