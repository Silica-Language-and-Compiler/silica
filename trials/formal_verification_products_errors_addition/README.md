# formal_verification_products_errors_addition

Compile-failure trials for §4.1 of the formal-verification specification (Stage 1 of `formal_verification_plan.md`). Each `.golden_fail` is the compiler's real output (Mac, 2026-12-21).

| Trial | Rule | Expected |
| --- | --- | --- |
| `product_intro_element_type_mismatch` | §4.1 introduction: `(1, 2)` is not `(int64, boolean)` | compile failure |
| `product_intro_arity_mismatch` | §4.1 introduction: a 3-element literal against a pair type | compile failure |
| `product_elim_arity_mismatch` | §4.1 elimination: a 3-name pattern against a pair | compile failure |
| `product_elim_element_type_mismatch` | §4.1 elimination: element read at the wrong type | compile failure |
| `product_intro_flattened_triple` | §4.1 introduction: `(1, 2, 3)` against `(int64, (int64, int64))`; tuples are not regrouped | compile failure E2005 |
| `product_elim_flattened_pattern_against_nested_literal` | §4.1 elimination (nested literals are not flattened): `(a, b, c) <- (1, (2, 3))`; the literal is a pair, not a triple | compile failure E2005 |
| `product_elim_nested_pattern_against_flat_literal` | §4.1 elimination (nested literals are not flattened): `(a, q: (int64, int64)) <- (1, 2, 3)`; no regrouping | compile failure E2005 |
| `product_call_two_args_for_tuple_param` | §4.1 introduction, no regrouping at a call: `sum(1, 2)` for `fn sum(p: (int64, int64))` | compile failure E2005 |
| `product_call_tuple_for_two_params` | §4.1 introduction, no regrouping at a call: `add((1, 2))` for `fn add(a: int64, b: int64)` | compile failure E2005 |
| `product_call_two_args_for_tuple_function_value` | §4.1 introduction, no regrouping at a call: `f(1, 2)` through `f: fn((int64, int64)) -> int64` | compile failure E2005 |
| `product_call_tuple_for_two_params_function_value` | §4.1 introduction, no regrouping at a call: `g((1, 2))` through `g: fn(int64, int64) -> int64` | compile failure E2005 |
| `product_call_arity_overload_duplicate` | same name, different parameter counts: `f/1`, `f/2` and a second `f/2`; only same name and same count is a duplicate | compile failure E4015, reported at the first `f/2` |
| `product_call_arity_overload_function_value` | same name, different parameter counts: `g: fn(int64, int64) -> int64 <- f` with `f/1` and `f/2`; a bare overloaded name as a value | compile failure E2002 |
| `product_call_arity_overload_wrong_count` | same name, different parameter counts: `f(1, 2, 3)` with `f/1` and `f/2` | compile failure E2007 |
| `product_call_arity_overload_tuple_for_two` | same name, different parameter counts: `f((1, 2))` with only `f/2` and `f/3`; one tuple argument is never regrouped | compile failure E2007 |
