# tail_loop_string_param_reclaim_addition

Trials of the tail-loop reclaim: a self-tail-call loop whose parameters are strings, Lists, or records, tuples and sums that hold
them. Before the reclaim such a loop kept every string and list cell it allocated until the function returned, so its memory
grew with the turn count (the string and list form of the older `tail_loop_tuple_param` defect, trials
`../native_emitter_aggregates_addition/tail_loop_tuple_param` and `../stack_chunks_addition/tail_loop_tuple_param`). The Nucleo
faulted: main's auxiliary stack is one fixed 2 KiB chunk, so 100 turns of three strings each ended with cause 1006, exit 70.

The fix, on the board targets (Nucleo STM32-L476RG_raw and ESP32-S3_raw): at the self tail call the loop evacuates the next
turn's arguments (and everything they reach) to the loop's frame floor and drops the rest of the frame's dynamic part. It runs
only once the dynamic part exceeds max(256 bytes, 2 x the bytes kept at the last reclaim), so the work is amortised and the
memory is bounded by a constant for a loop whose live data does not grow. Strings, lists and records or tuples of pointers are
evacuated through one root block, so sharing between arguments is kept. The hosted targets are unchanged (no reclaim; their stack
is large).

Design: `/private/tmp/claude-501/s/494204194395/scratchpad/item20/fable_reclaim_notes.md` (section 2).

Every trial runs on every target and expects the correct output. The small variant that tests the island construct itself, at 7
and 20 turns, is `../native_emitter_islands_addition/string_rotate_tail_loop`. Each trial is one construct and prints one
`println` per output line; the golden ends with the exit status, 0.

## Trials

Original two (100 turns, the defect that the fix removes):

- `string_param_100_turns`: `spin(s, k)` rotates a string 100 times; three strings a turn. Expected `efabcd`.
- `list_param_100_turns`: `bump(xs, k)` rebuilds a three-element List each turn, 100 turns. Expected 101, 102, 103, 306.

Reclaim constructs:

1. `string_unchanged_arg_200_turns`: an argument that is the incoming string unchanged, beside a string rebuilt each turn.
2. `string_two_args_same_200_turns`: two arguments naming one string (a, a), plus a rebuilt string.
3. `list_shared_tail_200_turns`: two Lists sharing a five-element tail; sharing, totals and lengths are printed.
4. `record_string_field_200_turns`: a record with a string field, rebuilt each turn.
5. `tuple_list_element_200_turns`: a tuple with a List element, rebuilt each turn.
6. `flat_record_and_string_200_turns`: a flat int64 record beside a string (not eligible for a loop home, so it reclaims).
7. `sum_string_field_15_turns`: a sum parameter `:none | { s: string, n: int64 }`. NOT covered: on the VR path a loop with a sum
   parameter keeps today's behaviour. Kept to 15 turns so it fits main's 2 KiB chunk without the reclaim.
8. `list_cons_accumulator_1000_turns`: a List built by cons over 1,000 turns (live data grows; the threshold doubles).
9. `string_concat_accumulator_300_turns`: a string built by concat over 300 turns; length and last ten characters.
10. `five_params_scalars_and_string_200_turns`: six parameters, scalars on both sides of a string.
11. `string_unchanged_arg_in_actor`: trial 1's loop inside an actor (spawn, call, reply).
12. `float_and_string_200_turns`: a float64 parameter beside a string.
13. `nested_reclaiming_loops_50_by_50`: a loop that calls another reclaiming loop each turn.
14. `mutual_recursion_string_15_turns`: ping/pong with strings. NOT covered (not a self tail call). 15 turns to fit.

Expected status: all green on the Mac, the Nucleo and the ESP32-S3 once the reclaim is in. There are no skip entries.
