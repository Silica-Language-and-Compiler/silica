# nested_patterns_in_record_fields_addition

Spec 3.6.2 allows any pattern as a record field pattern. A typed binding inside a tuple sub-pattern nested in a record field pattern,
`(k: int64, { tag: (:found, v: int64), n: m }) -> ...`, was rejected with E2002 (`undefined identifier: v`). The workaround form
(bind the sum field whole, then an inner case) is in `../native_emitter_patterns_addition/record_in_tuple_and_record_in_record_sum_field_bound.silica`.
Each trial's header comment states what it checks and its expected output. Every .scout ends with the exit-status line.

- `sum_field_tuple_bindings`: tuple sub-pattern with bindings in a sum-typed record field, arms for both variants.
- `tuple_literals_and_bindings_in_record_field`: literal and binding elements mixed; arm order visible.
- `record_in_tuple_bindings_both`: record pattern inside a tuple pattern, bindings in both (and a literal tuple element).
- `record_in_record_in_tuple_three_levels`: bindings at each of three levels.
- `tuple_in_record_in_record`: tuple inside record inside record, literal and binding arms.
- `string_variant_in_nested_record_field`, `float_element_in_nested_record_field`: string-carrying variant, float64 element.
- `case_under_binding_nested_pattern`, `tail_loop_nested_pattern_counts` (200 turns), `actor_behaviour_nested_pattern`: the same forms in other contexts.
- `guard_reads_nested_binding`: `if` guard reading nested bindings, falling through.
- `unused_binding_typed_wildcard_nested` (`_: int64`), `unused_binding_bare_wildcard_record_field` (`n: _`, `tag: _`): unused bindings.

No TRIAL_TARGETS file, so the suite runs on every target. Goldens were derived by hand and have not been measured; there are no .ascomp files yet.
