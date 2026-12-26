# list_element_errors_trial

Compile-failure trials for the element type of a `List` (spec §8.2.4, `list_implementation_design.md`). A list holds values of one `Collectable` type: a number, boolean, atom, string, record, tuple, sum, function or list. `discard` and an effect (`mem(normal)`) written as the element type are not the type of a value, so they are rejected with **E2023** (`List element type discard is not the type of a value: ... (got List[discard, mem(normal)])`, spec ref sect8.2.4). The check is made at any list type annotation (a binding, a parameter, a return type), at that declaration, and at the bracket arguments of any list builtin (`empty`, `prepend`, `map`, `filter`, ...), at the call. Each trial is rejected at compile time; the `.golden_fail` file holds the compiler output. These trials live in their own directory of `error_enforcement_addition` (a `*_trial` sub-trial with its own Makefile, run by the parent as one of its `SUB_TRIALS`) because a rejected unit would abort the batch of a suite of passing trials. The passing element-shape trials are `list_of_*` and `list_map_function_value_elements` in `../../list_addition`.

**Golden status.** Every golden here is a **guess**, written by hand from the rules with the computed line, column and offset of the type annotation (or of the builtin's name for a call); re-derive all of them from real compiler output. `unknown_element_type_name` is a guess of an unknown-type error (E2002 with `unknown type: Vec128Int64`): it records whatever the compiler reports, and its code, message and phase lines are not known.

| Trial | Rule | Expected (guess) |
| --- | --- | --- |
| `e2023_discard_binding` | `xs: List[discard, mem(normal)] <- [];` | E2023 |
| `e2023_discard_fn_param` | `fn f(xs: List[discard, mem(normal)]) -> int64` | E2023 |
| `e2023_discard_prepend_call` | `prepend[discard, mem(normal)](1, e)` | E2023 |
| `e2023_discard_map_result` | `map[int64, discard, mem(normal)](xs, f)` | E2023 |
| `e2023_mem_effect_element` | `xs: List[mem(normal), mem(normal)] <- [];` | E2023 |
| `unknown_element_type_name` | `xs: List[Vec128Int64, mem(normal)] <- [];` | unknown-type error (E2002 guessed) |

Run alone: `make -C trials/error_enforcement_addition/list_element_errors_trial integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>`.
