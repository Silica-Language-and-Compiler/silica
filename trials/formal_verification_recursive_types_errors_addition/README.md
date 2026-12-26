# formal_verification_recursive_types_errors_addition

Compile-failure trials for §5 of the formal-verification specification (Stage 1 of `formal_verification_plan.md`). Each `.golden_fail` is the compiler's real output (Mac, 2026-12-21).

| Trial | Rule | Expected |
| --- | --- | --- |
| `rec_intro_child_slot_wrong_type` | §5.2 introduction: the `rec` slot given an int64 | compile failure |
| `rec_elim_projection_wrong_type` | §5.3 elimination: a projection read at the wrong type | compile failure |
| `rec_structural_inequality_different_shape` | §5.4 structural equality: two recursive types of different shape | compile failure |
| `rec_formation_bare_tuple_pattern` | §5.1 formation: lone `rec` in a tuple pattern annotation (E2010, "unbound" text) | compile failure E2010 |
