# formal_verification_products_addition

Run trials for the product rules of `compiler/design_documents/silica-formal-verification-specification.md` §4.1 (Stage 1 of `formal_verification_plan.md`). The matching rejection trials are in `formal_verification_products_errors_addition`. The 8-parameter limit of §2.4 (E1070) is already covered by `functions_addition/fn_eight_params` and `error_enforcement_addition/fn_nine_params`, `fn_ten_params`, `fn_hundred_params`.

| Trial | Rule | Expected |
| --- | --- | --- |
| `product_intro_swap_and_pick` | §4.1 introduction and elimination: pair and mixed-type tuple literals, tuple patterns | prints 38, exit 0 |
| `product_projection_each_position` | §4.1 elimination, each position of a triple read at its own type | prints 123, exit 0 |
| `product_intro_nested_pair_accepted` | §4.1 introduction and elimination: `(1, (2, 3))` against `(int64, (int64, int64))`; the rejected `(1, 2, 3)` is in the errors suite | prints 123, exit 0 |
| `product_nested_literal_generic_argument` | Stage 3 fix 2 (nested literals are not flattened), item 1: `(1, (2, 3))` and `(4, (5, 6))` passed to a generic parameter (`gtuple_keep@keep`, `@second`) bind ItemType to the nested type | prints 123, 456, 7, exit 0 |
| `product_nested_literal_list` | Stage 3 fix 2 (nested literals are not flattened), item 2: list literal of nested literals; head and second element taken apart in two steps | prints 123, 456, exit 0 |
| `product_nested_literal_message_cast` | Stage 3 fix 2 (nested literals are not flattened), item 3: `cast(a, (:put, (4, 2)))` to a behaviour typed `(:put, (int64, int64))` | prints 42, exit 0 |
| `product_nested_literal_message_call` | Stage 3 fix 2 (nested literals are not flattened), item 3: the same literal as a `call` message with a `(:reply, ...)` behaviour | prints 42, exit 0 |
| `product_nested_literal_message_send_after` | Stage 3 fix 2 (nested literals are not flattened), item 3: the same literal sent with `send_after` | prints 42, exit 0 |
| `product_nested_literal_message_three_elements` | Stage 3 fix 2 (nested literals are not flattened), item 3: `(:put, 7, (4, 2))`, a three-element message ending in a literal | prints 742, exit 0 |
| `product_nested_literal_initial_state` | Stage 3 fix 2 (nested literals are not flattened), item 4: `spawn((9, (5, 6)), ...)` with state `(int64, (int64, int64))` | prints 956, exit 0 |
| `product_nested_literal_initial_state_registered` | Stage 3 fix 2 (nested literals are not flattened), item 4: the same state through `spawn_registered` | prints 956, exit 0 |
| `product_nested_literal_inferred_forms` | Stage 3 fix 2 (nested literals are not flattened), item 5: literal as a case-arm result, and `(a, q: (int64, int64)) <- (1, (2, 3))` with no annotation on the literal (accepted since fix 2) | prints 123, 123, 456, exit 0 |
| `product_nested_literal_case_pattern` | Stage 3 fix 2 (nested literals are not flattened), item 6: tuple `==` is E2003, so the literal is compared by the case pattern `(1, (2, 3))` | prints 1, 0, exit 0 |
| `product_nested_literal_record_field_message` | Stage 3 fix 2 (nested literals are not flattened), item 7: record message `{ pos: (1, (2, 3)) }` to a behaviour typed `{ pos: (int64, (int64, int64)) }` | prints 123, exit 0 |
| `product_nested_literal_call_element_message` | Stage 3 fix 2 (nested literals are not flattened), item 9 (+ `nested_elem_lib`): `(:put, (nested_elem_lib@bump3(1), 2))`, a call-valued element in a nested message; probes the SIR inference gap | prints 42, exit 0 |
| `product_call_tuple_param_accepted` | Stage 3 fix 4 (no regrouping at a call): `sum((1, 2))` for `fn sum(p: (int64, int64))` | prints 3, exit 0 |
| `product_call_two_params_accepted` | Stage 3 fix 4: `add(1, 2)` for `fn add(a: int64, b: int64)` | prints 3, exit 0 |
| `product_call_function_value_accepted` | Stage 3 fix 4: `f((1, 2))` through `fn((int64, int64)) -> int64` and `g(3, 4)` through `fn(int64, int64) -> int64` | prints 46, exit 0 |
| `product_call_arity_overload_own_function` | Stage 3 fix 4: `f(p: (int64, int64))` and `f(a: int64, b: int64)` in one module; `f(1, 2)` and `f((1, 2))` each reach their own function | prints 42, exit 0 |
| `product_call_arity_overload_cross_module` | Stage 3 fix 5 (same name, different parameter counts; + `arity_overload_lib`): `arity_overload_lib@g(1, 2) * 10 + arity_overload_lib@g((1, 2))` = 3 * 10 + 12; library and caller compiled in one run, so the library is parsed; this trial does not exercise the interface path | prints 42, exit 0 |
| `product_call_arity_overload_private_other_arity` | Stage 3 fix 5 (+ `arity_overload_private_lib`): exported `h/1` calls the private `h/2` of the same name; `lib@h(21)` = 21 * 2 | prints 42, exit 0 |
| `product_call_arity_overload_accumulator` | Stage 3 fix 5: `sum/1` calls `sum/2`, which recurses; `sum(8) + 6` = 36 + 6 | prints 42, exit 0 |
| `product_call_arity_overload_self_qualified` | Stage 3 fix 5: the covering case with the calls written `<module>@f(1, 2)` and `<module>@f((1, 2))` | prints 42, exit 0 |
| `product_call_arity_overload_function_literal` | Stage 3 fix 5: an overloaded name used as a value through a function literal `fn(a, b) { f(a, b) }`; `g(1, 2) * 10 + f((1, 2))` | prints 42, exit 0 |
| `product_call_arity_overload_local_name` | Stage 3 fix 5: a parameter `f` hides the module's `f/1`, `f/2` inside `apply`; `apply(fn(x) { x + 41 }, 1)` calls the parameter | prints 42, exit 0 |

Helper modules for the Stage 3 fix 2 trials: `gtuple_keep` (generic `keep/2`, `second/3`) and `nested_elem_lib` (`bump3/1`); for the fix 5 trials, `arity_overload_lib` (`g/1`, `g/2`) and `arity_overload_private_lib` (exported `h/1`, private `h/2`). The expected `.scout` files were derived by hand and have not been run; each prints a value that is wrong, or faults, if the nested literal is flattened. The four `product_call_*` scouts were derived by hand and have not been run.
