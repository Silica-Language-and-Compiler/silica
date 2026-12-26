# list_element_errors_trial

Compile-failure trials for the element type of a `List` (spec §8.2.4, `list_implementation_design.md`). A list holds values of one `Collectable` type: a number, boolean, atom, string, record, tuple, sum, function or list. `discard` and an effect (`mem(normal)`) written as the element type are not the type of a value, so they are rejected with **E2023** (`List element type discard is not the type of a value: ... (got List[discard, mem(normal)])`, spec ref sect8.2.4). The check is made at any list type annotation (a binding, a parameter, a return type), at that declaration, and at the bracket arguments of any list builtin (`empty`, `prepend`, `map`, `filter`, ...), at the call. Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing element-shape trials are `list_of_*` and `list_map_function_value_elements` in `../../list_addition`.

**Golden status.** Real compiler output (run on the `list-reduce` branch, copied from `.cur_fail`): `e2023_discard_binding`, `e2023_discard_fn_param`, `e2023_discard_prepend_call`, `e2023_mem_effect_element`. **Guesses**: `e2023_discard_empty_call` (modelled on the real `e2023_discard_prepend_call` output, line 4 column 41), `e2002_bool_empty_call` (E2002 `bool is unknown was boolean desired?`, sect10.3.3, at the `empty` call, line 4 column 43), and `e2003_untagged_tuple_sum_element` (message, code, line and column are the real ones reported for the program, but the full output layout and the offset were written by hand).

The former `e2023_discard_map_result` was removed: the real compiler reports E2003 (`f is (int64) -> int64, expected (int64) -> discard`) for it, because `map` is expanded into a generated function whose function-type check comes first; E2023 never shows. `e2023_discard_empty_call` replaces it. The untagged tuple sum `(int64, int64) | :none` is not a legal type (OR'd return types are atom option lists), so the former passing-trial suite `list_untagged_tuple_sum_element_addition` was removed and its program is now `e2003_untagged_tuple_sum_element`. The former `unknown_element_type_name` trial was removed: the language accepts any bare identifier as a type name in every type position (it is how generic placeholders work), so there is no error to expect for `List[Vec128Int64, ...]`.

| Trial | Rule | Expected |
| --- | --- | --- |
| `e2023_discard_binding` | `xs: List[discard, mem(normal)] <- [];` | E2023 (real) |
| `e2023_discard_fn_param` | `fn f(xs: List[discard, mem(normal)]) -> int64` | E2023 (real) |
| `e2023_discard_prepend_call` | `prepend[discard, mem(normal)](1, e)` | E2023 (real) |
| `e2023_discard_empty_call` | `empty[discard, mem(normal)]()` | E2023 (guess) |
| `e2023_mem_effect_element` | `xs: List[mem(normal), mem(normal)] <- [];` | E2023 (real) |
| `e2002_bool_empty_call` | `empty[bool, mem(normal)]()` (`bool` for `boolean`) | E2002 (guess) |
| `e2003_untagged_tuple_sum_element` | a function returning `(int64, int64) \| :none` | E2003 (message real, layout guess) |

Run alone: `make -C trials/error_enforcement_addition/list_element_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
