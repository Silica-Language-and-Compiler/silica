# neon_vector_aggregate_addition

Trials for NEON vector values (`neon_` types) inside tuples, records, actor state and messages. Design: `compiler/design_documents/direct_vector_functions_design.md` (§13); specification §4.7 and §21.2.

**Status: these trials are expected to PASS.** The compiler allows a vector inside a tuple, a record (nested to any depth), actor state and a message between actors on the same machine; each `.scout` is the output expected, derived by hand. A wrong memory layout would otherwise go unnoticed, so every trial uses distinct lane values (1 2 3 4 and 10 20 30 40) in which a swapped or shifted lane shows. The goldens of the five trials added later (`vector_prim_in_tuple_literal` to `state_tuple_two_vectors`) are also derived by hand.

**Twin relationship.** Every trial `neon_<topic>` has a pair twin `pair_<topic>` in `../vector_aggregate_pair_twin_addition`: the same program with an ordinary pair `(int64, int64)` wherever the vector stands, which passes and proves that the program shape is valid Silica and its expected output right. A vector trial and its twin are identical in structure.

`TRIAL_TARGETS` names apple_silicon_mac and linux_aarch64 only. The suite has no `.ascomp` goldens yet (they come from the first real build after the compiler work).

A vector (or a tuple or record holding one) is never an element of a list (E2228 by design), a vector behind `ref` or `buf` is E2228, a vector in a message that can reach another machine is E2401 and `==` on vectors is E2003; there is no trial for them here, see `../error_enforcement_addition/neon_vector_errors_trial`.

| Trial | Topic |
| --- | --- |
| `neon_tuple_binding` | A tuple (vector, int64) bound to a name; the vector taken out by tuple decomposition and its lanes printed, then the int64. |
| `neon_tuple_two_vectors` | A tuple of two different vectors; decomposed and both printed (an element offset mistake shows as a swapped or shifted lane). |
| `neon_tuple_vector_last` | A vector after narrower and wider elements: (int64, int64, vector) and (int8, vector, int64); alignment and offset of the vector element. |
| `neon_tuple_returned` | A function returning (vector, int64); the caller decomposes the result and prints it. |
| `neon_tuple_argument` | A function taking an (int64, vector) tuple parameter, and one returning such a tuple that is passed on. |
| `neon_nested_tuple` | A nested tuple ((vector, int64), vector), decomposed in two steps. |
| `neon_record_field` | A record { v: vector, n: int64 } built as a literal; fields read with .v and .n, lanes printed, a vector add on the field. |
| `neon_record_two_vector_types` | A record holding two different vector types with an int64 between them. |
| `neon_record_nested` | A record with a field that is a tuple containing a vector, and a record inside a record. |
| `neon_record_returned_and_passed` | A function taking a record and returning a new record whose vector field is changed by a vector add; applied twice. |
| `neon_case_result_tuple` | A case whose arms produce (vector, int64) tuples, through a function result. |
| `neon_actor_state` | An actor whose state is a record { v: vector, count: int64 }; three call messages add vectors, a fourth makes the actor print the lanes. |
| `neon_message_with_vector` | A relay actor casts a message tuple (vector, int64) to a sink actor, which decomposes it and prints the lanes; main flushes the sink with a call. |
| `neon_message_record_with_vector` | The same with a record message { v: vector, n: int64 }. |
| `neon_vector_prim_in_tuple_literal` | A tuple literal whose element is written directly as a vector function call, `(neon_ram_add_int32x4(a, b), 7)`; decomposed and printed. |
| `neon_vector_prim_in_record_literal` | A record literal whose field is written directly as a vector function call; the fields are read and printed. |
| `neon_case_tuple_pattern` | A `case` over a tuple (vector, int64) with tuple patterns in the arms (literal 0, literal 9, binding both). |
| `neon_record_in_tuple_in_record` | Three levels: a record holding a vector inside a tuple inside a record. |
| `neon_state_tuple_two_vectors` | An actor whose state is a tuple of two vectors, updated by several call messages and printed by a last one. |
