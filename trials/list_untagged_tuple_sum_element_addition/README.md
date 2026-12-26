# list_untagged_tuple_sum_element_addition

One trial, in its own directory because it may fault or be rejected and must not disturb `list_addition`:
`list_of_untagged_tuple_sum`, a `List[(int64, int64) | :none, mem(normal)]` with one `:none` element and one
tuple element, summed by a `case` over the head (`:none` counts 0, a pair counts `a + b`). The shape is an
untagged tuple variant (no leading atom tag) beside an atom variant as a list element; the neighbouring list
element shapes (a sum of two records, a tuple, a function value) are in `../list_addition`.
Expected output: 7, then exit status 0. The `.scout` was derived by reasoning; the trial has not been run.
