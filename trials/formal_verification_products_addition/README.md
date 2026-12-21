# formal_verification_products_addition

Run trials for the product rules of `compiler/design_documents/silica-formal-verification-specification.md` §4.1 (Stage 1 of `formal_verification_plan.md`). The matching rejection trials are in `formal_verification_products_errors_addition`. The 8-parameter limit of §2.4 (E1070) is already covered by `functions_addition/fn_eight_params` and `error_enforcement_addition/fn_nine_params`, `fn_ten_params`, `fn_hundred_params`.

| Trial | Rule | Expected |
| --- | --- | --- |
| `product_intro_swap_and_pick` | §4.1 introduction and elimination: pair and mixed-type tuple literals, tuple patterns | prints 38, exit 0 |
| `product_projection_each_position` | §4.1 elimination, each position of a triple read at its own type | prints 123, exit 0 |
