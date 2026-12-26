# direct_vector_memory_errors_trial

Compile-failure trials for the type rules of the vector memory functions (`compiler/design_documents/direct_vector_functions_design.md` §12; specification §4.7 and §21.2): `neon_load_buffer_<lanes>`, `neon_store_buffer_<lanes>`, `neon_load_list_<lanes>`, `neon_drop_list_<lanes>` and `neon_to_list_<lanes>`. The type checker raises these errors before the target check, so every compiler rejects these programs the same way and the goldens are plain `<stem>.golden_fail` (no `TRIAL_TARGETS` file, like `direct_vector_errors_trial`; a cross compiler named `silica-compiler-<target>` compares the plain golden too because no `<stem>.<target>.golden_fail` exists). The programs use the `neon_` names; the other sets share the rule.

**Golden status: every golden is a GUESS**, written in the layout of the real compiler output of `direct_vector_errors_trial/e2005_wrong_argument_count.golden_fail` (an E2005 golden produced by the compiler: the file name, line, column and offset fields were rewritten and nothing else). The message texts are those of the design note and specification (`<name> takes a buf or a buf_view of <lane> elements: the element type is the lane type, exactly; got <type>`, `<name> takes a List[<lane>, mem(S)]: ...`, E2005 `<name> expects N argument(s)`); the type text after `got` is a guess (the lifetime of a parameter is written `LM`, and a list as `List[int64, mem(normal)]`); the positions were computed from the sources, assuming the E2003 is reported at the offending argument and the E2005 at the call name, as in the real goldens. The wrong result type of `to_list` is modelled on `list_map_errors_trial/e2003_result_wrong_list_type.golden_fail`. The code and text for a memory operand that is not a typed name are not in the note and are the least certain. Re-derive each golden from the `.cur_fail` of a real run, as `direct_vector_errors_trial/README.md` does.

**After the `ram_` rename (2026-12-26) every golden in this suite counts as a GUESS again, including those that were real compiler output before it: the function names in the messages and the file-name lines were renamed by hand, and the column and byte offset were recomputed from the renamed source (4 characters more per renamed name earlier on the line, 4 bytes more per renamed name earlier in the file). Re-derive each golden from the next run after the `ram_` rename; the stale `.cur_fail` files were deleted.**


Not covered: a buffer of the `atomic` or `device` space (E2003, "is not offered on a buffer of the atomic|device space in this version"): no existing trial shows how to make a buffer of those spaces, so there is no program yet.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2003_load_buffer_uint32_buffer` | `neon_load_buffer_int32x4` on a `uint32` buffer (same width, other signedness) | E2003 (guess) |
| `e2003_load_buffer_int16_buffer` | `neon_load_buffer_int32x4` on an `int16` buffer | E2003 (guess) |
| `e2003_load_buffer_float32_buffer` | `neon_load_buffer_int32x4` on a `float32` buffer (same width, other kind) | E2003 (guess) |
| `e2003_store_buffer_int16_buffer` | `neon_store_buffer_int32x4` on an `int16` buffer | E2003 (guess) |
| `e2003_to_list_uint32_buffer` | `neon_to_list_int32x4` on a `uint32` buffer | E2003 (guess) |
| `e2003_load_list_int64_list` | `neon_load_list_int32x4` on a `List[int64, mem(normal)]` | E2003 (guess) |
| `e2003_drop_list_int64_list` | `neon_drop_list_int32x4` on a `List[int64, mem(normal)]` | E2003 (guess) |
| `e2003_load_buffer_given_list` | a list given to `neon_load_buffer_int32x4` | E2003 (guess) |
| `e2003_load_list_given_buffer` | a buffer given to `neon_load_list_int32x4` | E2003 (guess) |
| `e2003_to_list_result_wrong_list_type` | the `neon_to_list_int32x4` result bound to a `List[int64, mem(normal)]` | E2003 (guess) |
| `e2003_memory_operand_not_a_name` | `neon_load_list_int32x4(neon_drop_list_int32x4(xs))`: the memory operand is not a typed name | E2003 (guess; the code and the text of this one are the least certain) |
| `e2005_load_buffer_one_argument` | `neon_load_buffer_int32x4` with one argument | E2005 (guess) |
| `e2005_store_buffer_two_arguments` | `neon_store_buffer_int32x4` with two arguments | E2005 (guess) |
| `e2005_load_list_two_arguments` | `neon_load_list_int32x4` with two arguments | E2005 (guess) |
| `e2005_drop_list_no_arguments` | `neon_drop_list_int32x4` with no argument | E2005 (guess) |
| `e2005_to_list_one_argument` | `neon_to_list_int32x4` with one argument | E2005 (guess) |
