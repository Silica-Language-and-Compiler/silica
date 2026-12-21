# formal_verification_products_errors_addition

Compile-failure trials for §4.1 of the formal-verification specification (Stage 1 of `formal_verification_plan.md`). Each `.golden_fail` is the compiler's real output (Mac, 2026-12-21).

| Trial | Rule | Expected |
| --- | --- | --- |
| `product_intro_element_type_mismatch` | §4.1 introduction: `(1, 2)` is not `(int64, boolean)` | compile failure |
| `product_intro_arity_mismatch` | §4.1 introduction: a 3-element literal against a pair type | compile failure |
| `product_elim_arity_mismatch` | §4.1 elimination: a 3-name pattern against a pair | compile failure |
| `product_elim_element_type_mismatch` | §4.1 elimination: element read at the wrong type | compile failure |
