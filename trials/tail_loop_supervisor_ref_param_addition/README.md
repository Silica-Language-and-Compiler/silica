# tail_loop_supervisor_ref_param_addition

Trials for the frame-free rule of the register conventions (`is_frame_free_scalar_type`, each emitter's `reg_conventions.silica`):
`supervisor_ref` was not listed beside `actor_ref`, so a self tail loop with a `supervisor_ref` parameter was judged able to carry a
frame pointer and kept every turn's dynamic part (a `call_supervisor` reply, message buffers) across the jump. Hosts have large
stacks and may pass anyway; the boards (ESP32-S3, Nucleo) are the proof. Every trial runs on every target and expects the correct
output; the golden ends with the exit status, 0.

## Trials

1. `poll_count_children_2000_turns`: `poll(sup: supervisor_ref, i, acc)` does one `:count_children` call per turn, 2 children, 2,000 turns. Expected 4000.
2. `cast_through_get_child_2000_turns`: each turn a `:get_child` call and a cast of the turn number to `.child` (a cast-only worker sums them and prints at message 0). Expected 2001000.
3. `supervisor_ref_result_loop_2000_turns`: a function whose result is a `supervisor_ref`, called once a turn in a 2,000-turn loop; then `:count_children` on the last answer. Expected 2.
4. `supervisor_ref_loop_in_actor_2000_turns`: the poll loop run inside an actor behaviour (an actor stack, not main's), result returned by call. Expected 4000.
