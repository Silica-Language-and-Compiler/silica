# tail_loop_sum_param_addition

Trials for a suspected miscompile: `tco_params_frame_free` (each emitter's emitter_core.silica) decides whether a self tail loop
may drop the previous turn's dynamic memory at the restart. It splits the parameter-type string at every `|`, which also
separates the variants of a sum type, so for `spin(n: int64, acc: :none | (:some, int64))` it sees only `int64` and `:none`,
concludes the loop holds no pointers, and drops the memory each turn while `acc` (the tuple variant) may point into it.

Each trial is a self tail-recursive loop with a sum-typed parameter whose variant carries pointer data (a tuple, a string, a
record, a List) built fresh each turn, interleaved with throwaway allocations, and a result that depends on the carried value
being intact. Every trial runs on every target and expects the correct output; the golden ends with the exit status, 0.

## Trials

1. `option_int_first_param_scalar_result_1000_turns`: `:none | (:some, int64)` first, scalar result. Expected 500500.
2. `option_int_last_param_returns_sum_600_turns`: same sum last, returns the sum. Expected 179700.
3. `option_string_among_scalars_300_turns`: `:none | (:some, string)` between two scalars, returns the string. Expected gabcdef.
4. `option_string_in_actor_200_turns`: string variant inside an actor behaviour. Expected efgabcd, 107.
5. `record_variant_first_param_returns_sum_200_turns`: `:none | { s: string, n: int64 }`, returns the sum. Expected eabcd, 199.
6. `node_variant_among_scalars_1000_turns`: `:empty | (:node, int64, int64)` among scalars, scalar result. Expected 502500.
7. `two_sum_params_scalar_result_500_turns`: two sum parameters (first and last), scalar result. Expected 126250.
8. `list_variant_first_param_100_turns`: `:a | :b | (:c, List[int64, mem(normal)])`, scalar result. Expected 108118128.
9. `option_int_returns_sum_in_actor_1000_turns`: tuple variant inside an actor, returns the sum. Expected 1001100.
10. `record_variant_in_actor_200_turns`: record variant inside an actor. Expected eabcd, 199105.
