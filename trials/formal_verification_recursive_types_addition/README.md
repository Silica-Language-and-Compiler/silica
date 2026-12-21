# formal_verification_recursive_types_addition

Run trials for §5 (recursive product types) of the formal-verification specification (Stage 1 of `formal_verification_plan.md`). Already covered elsewhere: structural equality of two spellings of one recursive type (§5.4) by `memory_region_addition/ref_opt_spelled_type`; `rec` outside a tuple (§5.1) by `error_enforcement_addition/rec_unbound_*`; an unguarded recursive tuple without a base (§5.5) by `error_enforcement_addition/standard_data_structures/trial_compile_fail_unguarded_rec`; `alloc_rec` of a non-recursive type by `error_enforcement_addition/alloc_rec_regionless_non_ref_binding`. Rejection trials are in `formal_verification_recursive_types_errors_addition`.

| Trial | Rule | Expected |
| --- | --- | --- |
| `rec_chain_sum_ends_at_none` | §5.1-5.3, 5.5: `(int64, ref?(L, normal, rec))` nodes, introduction, elimination, walk to `:none` | prints 6, exit 0 |
| `rec_two_slots_tree_sum` | §5.2-5.3: `(T1, rec, rec)` with two recursive slots | prints 10, exit 0 |
