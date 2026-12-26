# direct_vector_memory_errors_trial

Compile-failure trials for the type rules of the vector memory functions (`compiler/design_documents/direct_vector_functions_design.md` §12; specification §4.7 and §21.2): `neon_load_buffer_<lanes>`, `neon_store_buffer_<lanes>`, `neon_load_list_<lanes>`, `neon_drop_list_<lanes>` and `neon_to_list_<lanes>`. The type checker raises these errors before the target check, so every compiler rejects these programs the same way and the goldens are plain `<stem>.golden_fail` (no `TRIAL_TARGETS` file, like `direct_vector_errors_trial`; a cross compiler named `silica-compiler-<target>` compares the plain golden too because no `<stem>.<target>.golden_fail` exists). The programs use the `neon_` names; the other sets share the rule.

**Golden status (2026-12-26): all 16 goldens are real compiler output.** A real run on apple_silicon_mac (the type checker is the same for every target) gave the intended code on the intended construct for all 16, and each `<stem>.golden_fail` is an exact copy of the `.cur_fail`. What the run taught: an E2003 is reported at the call's name (not at the offending argument); a type is printed in the compiler's own token spacing (`got List [ int64 , mem ( normal ) ]`); a memory operand that is not a name gives an E2003 with the text `... the element type is the lane type, exactly; got an expression whose type is not inferred (bind it to a typed name)`; the wrong result type of `to_list` gives `neon_to_list_int32x4 returns List[int32, mem(normal)], got expected type List[int64, normal]` with the spec section `sect4.7` (the wording "got expected type" and the dropped `mem(...)` in the expected type are odd, and are pinned as they are).


Not covered: a buffer of the `atomic` or `device` space (E2003, "is not offered on a buffer of the atomic|device space in this version"): no existing trial shows how to make a buffer of those spaces, so there is no program yet.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2003_load_buffer_uint32_buffer` | `neon_load_buffer_int32x4` on a `uint32` buffer (same width, other signedness) | E2003 (real Mac output, 2026-12-26) |
| `e2003_load_buffer_int16_buffer` | `neon_load_buffer_int32x4` on an `int16` buffer | E2003 (real Mac output, 2026-12-26) |
| `e2003_load_buffer_float32_buffer` | `neon_load_buffer_int32x4` on a `float32` buffer (same width, other kind) | E2003 (real Mac output, 2026-12-26) |
| `e2003_store_buffer_int16_buffer` | `neon_store_buffer_int32x4` on an `int16` buffer | E2003 (real Mac output, 2026-12-26) |
| `e2003_to_list_uint32_buffer` | `neon_to_list_int32x4` on a `uint32` buffer | E2003 (real Mac output, 2026-12-26) |
| `e2003_load_list_int64_list` | `neon_load_list_int32x4` on a `List[int64, mem(normal)]` | E2003 (real Mac output, 2026-12-26) |
| `e2003_drop_list_int64_list` | `neon_drop_list_int32x4` on a `List[int64, mem(normal)]` | E2003 (real Mac output, 2026-12-26) |
| `e2003_load_buffer_given_list` | a list given to `neon_load_buffer_int32x4` | E2003 (real Mac output, 2026-12-26) |
| `e2003_load_list_given_buffer` | a buffer given to `neon_load_list_int32x4` | E2003 (real Mac output, 2026-12-26) |
| `e2003_to_list_result_wrong_list_type` | the `neon_to_list_int32x4` result bound to a `List[int64, mem(normal)]` | E2003 (real Mac output, 2026-12-26) |
| `e2003_memory_operand_not_a_name` | `neon_load_list_int32x4(neon_drop_list_int32x4(xs))`: the memory operand is not a typed name | E2003 (real Mac output, 2026-12-26) |
| `e2005_load_buffer_one_argument` | `neon_load_buffer_int32x4` with one argument | E2005 (real Mac output, 2026-12-26) |
| `e2005_store_buffer_two_arguments` | `neon_store_buffer_int32x4` with two arguments | E2005 (real Mac output, 2026-12-26) |
| `e2005_load_list_two_arguments` | `neon_load_list_int32x4` with two arguments | E2005 (real Mac output, 2026-12-26) |
| `e2005_drop_list_no_arguments` | `neon_drop_list_int32x4` with no argument | E2005 (real Mac output, 2026-12-26) |
| `e2005_to_list_one_argument` | `neon_to_list_int32x4` with one argument | E2005 (real Mac output, 2026-12-26) |
