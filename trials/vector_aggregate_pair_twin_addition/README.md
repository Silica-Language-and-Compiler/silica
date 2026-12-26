# vector_aggregate_pair_twin_addition

Pair twins of the `neon_`, `sse2_` and `pie_` `vector_aggregate_addition` suites. Each trial `pair_<topic>` is the program of the vector trials `neon_<topic>`, `sse2_<topic>` and `pie_<topic>` with an ordinary pair `(int64, int64)` wherever the vector stands: a pair of lanes `(a, b)` is printed as `a b` and the vector add is an elementwise add of two pairs.

The twins pass with the compiler of the day the suites were written. They prove that every program shape of the vector trials is valid Silica and that the expected outputs are right; a vector trial that fails while its twin passes points at the compiler work, not at the program. The vector trials are expected to PASS now that a vector may be a tuple element, a record field, actor state and a message between actors on one machine.

`TRIAL_TARGETS` names the hosted targets and ESP32-S3_raw (the hosts run the neon and sse2 suites, the board the pie suite). The `.scout` files were derived by hand.

| Trial | Topic |
| --- | --- |
| `pair_tuple_binding` | A tuple (vector, int64) bound to a name; the vector taken out by tuple decomposition and its lanes printed, then the int64. |
| `pair_tuple_two_vectors` | A tuple of two different vectors; decomposed and both printed (an element offset mistake shows as a swapped or shifted lane). |
| `pair_tuple_vector_last` | A vector after narrower and wider elements: (int64, int64, vector) and (int8, vector, int64); alignment and offset of the vector element. |
| `pair_tuple_returned` | A function returning (vector, int64); the caller decomposes the result and prints it. |
| `pair_tuple_argument` | A function taking an (int64, vector) tuple parameter, and one returning such a tuple that is passed on. |
| `pair_nested_tuple` | A nested tuple ((vector, int64), vector), decomposed in two steps. |
| `pair_record_field` | A record { v: vector, n: int64 } built as a literal; fields read with .v and .n, lanes printed, a vector add on the field. |
| `pair_record_two_vector_types` | A record holding two different vector types with an int64 between them. |
| `pair_record_nested` | A record with a field that is a tuple containing a vector, and a record inside a record. |
| `pair_record_returned_and_passed` | A function taking a record and returning a new record whose vector field is changed by a vector add; applied twice. |
| `pair_case_result_tuple` | A case whose arms produce (vector, int64) tuples, through a function result. |
| `pair_actor_state` | An actor whose state is a record { v: vector, count: int64 }; three call messages add vectors, a fourth makes the actor print the lanes. |
| `pair_message_with_vector` | A relay actor casts a message tuple (vector, int64) to a sink actor, which decomposes it and prints the lanes; main flushes the sink with a call. |
| `pair_message_record_with_vector` | The same with a record message { v: vector, n: int64 }. |
| `pair_vector_prim_in_tuple_literal` | The twin of `<set>_vector_prim_in_tuple_literal`: a tuple literal whose element is a call that adds two pairs, `(vadd(a, b), 7)`. |
| `pair_vector_prim_in_record_literal` | The twin of `<set>_vector_prim_in_record_literal`: a record literal whose field is a call that adds two pairs. |
| `pair_case_tuple_pattern` | The twin of `<set>_case_tuple_pattern`: a `case` over a tuple (pair, int64) with tuple patterns in the arms. |
| `pair_record_in_tuple_in_record` | The twin of `<set>_record_in_tuple_in_record`: three levels: a record holding a pair inside a tuple inside a record. |
| `pair_state_tuple_two_vectors` | The twin of `<set>_state_tuple_two_vectors`: an actor whose state is a tuple of two pairs. |
