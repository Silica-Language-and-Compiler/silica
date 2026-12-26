# compile_defects_list_op_in_tuple_case_arm_addition (INTEGRATE_PENDING)

A code generator (2026-12-25, protocol `stack_size`) hit `E9003` ("the compiler crashed while compiling one
unit") on a `stack` behaviour whose `case` arms build the reply tuple with list operations inside it:
`(:reply, length[..](prepend[..](m, l)), prepend[..](m, l))`. The crash did NOT reproduce deterministically
(one crash, E9002 listing `main.silica`, then ~40 clean compiles of the same text on the same binary), so the
trial is the program in its accepted form, with its correct output.

- `list_op_in_tuple_case_arm`: `stack` binds the `case` (list ops nested in the reply tuple of both arms)
  inside `sequence proc[mem(normal)]`; `main` spawns it and calls it with 0, 5, 6, 0.
  `.scout`: `0` (empty list length), `2` (after pushing 5 and 6), then the final `0` is main's exit status.

See `../compile_defects_case_512_arms_addition/README.md` for the INTEGRATE_PENDING convention. Brief for the
fix: `/private/tmp/claude-501/s/494204194395/scratchpad/e9003/report.md`.
