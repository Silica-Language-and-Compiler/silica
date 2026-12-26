# formal_verification_recursive_types_errors_addition

Compile-failure trials for §5 of the formal-verification specification (Stage 1 of `formal_verification_plan.md`). The first three `.golden_fail` files are the compiler's real output (Mac, 2026-12-21) from before Stage 3 and are re-derived. The Stage 3 trials listed with an expected code have empty placeholder `.golden_fail` files, to be written from the first real run (the harness compares a result only when a golden exists). Stage 3 gave each rule its own code (E2024 to E2027).

| Trial | Rule | Expected |
| --- | --- | --- |
| `rec_intro_child_slot_wrong_type` | §5.2 introduction: the `rec` slot given an int64 | compile failure |
| `rec_elim_projection_wrong_type` | §5.3 elimination: a projection read at the wrong type | compile failure |
| `rec_structural_inequality_different_shape` | §5.4 structural equality: two recursive types of different shape | compile failure |
| `rec_intro_alloc_rec_non_recursive_element` | §5.2 introduction: `alloc_rec` of a type with no `rec` | compile failure E2025 |
| `rec_elim_read_ref_wrong_type` | §5.3 elimination: `read_ref` annotated with another recursive tuple | compile failure E2026 |
| `rec_equality_return_wrong_shape` | §5.4 equality, reporter "f returns T, expected U" | compile failure E2027 |
| `rec_equality_case_pattern_other_shape` | §5.4 equality, reporter "case pattern does not match scrutinee type" | compile failure E2027 |
| `rec_equality_record_field_wrong_shape` | §5.4 equality, reporter "record field type" | compile failure E2027 |
| `rec_formation_bare_binding` | §5.1 formation: bare `rec` in a binding annotation | compile failure E2024 |
| `rec_formation_bare_parameter` | §5.1 formation: bare `rec` in a parameter type | compile failure E2024 |
| `rec_formation_bare_return_type` | §5.1 formation: bare `rec` in a return type | compile failure E2024 |
| `rec_formation_bare_record_field` | §5.1 formation: bare `rec` as a record field | compile failure E2024 |
| `rec_formation_bare_list_element` | §5.1 formation: bare `rec` as a `List` element | compile failure E2024 |
| `rec_formation_bare_case_pattern` | §5.1 formation: bare `rec` in a case pattern annotation | compile failure E2024 |
| `rec_formation_bare_tuple_pattern` | §5.1 formation: lone `rec` in a tuple pattern annotation (E2024, "unbound" text) | compile failure E2024 |
