# saturating_arithmetic_addition

Trials of the saturating arithmetic built-ins (spec §7.3.3): for each of int8, int16, int32, int64, uint8, uint16, uint32, uint64,
`saturating_add_T`, `saturating_subtract_T`, `saturating_multiply_T` and, for the signed types only, `saturating_negate_T`. Each returns
the exact result when it fits `T` and otherwise `T`'s largest value (too large) or smallest value (too small; 0 for unsigned). They need
no effect.

| Trial | What it shows |
| --- | --- |
| `saturating_<T>` (8 trials) | every operation of the type at both sides of each boundary, operands in both orders, and in-range values |
| `saturating_compare_unstored` | the call compared with `==` without being stored |
| `saturating_whole_body` | the call as the whole body of a function |
| `saturating_as_operand` | the call as an operand of `+` and `*` (the ordinary operator still wraps) |
| `saturating_bound_typed_name` | the call bound to a typed name |
| `saturating_literal_args` | literal arguments for every width |
| `saturating_nested` | saturating calls as arguments of saturating calls |
| `saturating_in_map` | calls inside a function literal and a named function passed to `map` |
| `saturating_in_inline_fn` | calls inside `inline_fn` functions |
| `saturating_narrow_operand_cut` | an out-of-range narrow operand is cut to its type first (`saturating_add_int8(100 + 100, 0)` is -56) |
| `saturating_args_live_across_call` | other arguments of an enclosing call stay intact across the call |

There is no `reduce` trial: this worktree has no list `reduce` (`list_addition` has `list_fold` trials only). Neither family may appear in a
function passed to `fast_map`, `fast_filter` or `fast_reduce` (E4059) or in a `con_time_fn` (E4058); those rejections are in
`../error_enforcement_addition/overflow_arithmetic_errors_trial`.

Status: written from the specification, not yet verified by running on this branch; no `.ascomp` goldens exist yet. The `.scout` files are
derived by reasoning from the rules above.
