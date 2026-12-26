# neon_vector_aggregate_addition

Trials for NEON vector values (`neon_` types) inside tuples, records, actor state and messages. Design: `compiler/design_documents/direct_vector_functions_design.md` (§13); specification §4.7 and §21.2.

**Status: these trials are expected to FAIL today.** The compiler rejects a vector inside a tuple, a record, actor state or a message with E2228 (the whole suite's batch is rejected). They are written before the compiler work so that the work is checked against them: each `.scout` is the output expected AFTER vectors are allowed in tuples and records (nested too), in actor state and in messages. A wrong memory layout would otherwise go unnoticed, so every trial uses distinct lane values (1 2 3 4 and 10 20 30 40) in which a swapped or shifted lane shows.

**Twin relationship.** Every trial `neon_<topic>` has a pair twin `pair_<topic>` in `../vector_aggregate_pair_twin_addition`: the same program with an ordinary pair `(int64, int64)` wherever the vector stands, which passes with today's compiler and proves that the program shape is valid Silica and its expected output right. A vector trial and its twin are identical in structure.

`TRIAL_TARGETS` names apple_silicon_mac and linux_aarch64 only. The suite has no `.ascomp` goldens yet (they come from the first real build after the compiler work).

A vector is never an element of a list (E2228 by design); there is no trial for it here, see `../error_enforcement_addition/neon_vector_errors_trial`.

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
