# compile_defects_child_spec_start_form_addition

A child spec names its initial state and its behaviour as the fields `initial_state` and `behavior`
(spec §15.4.13.2). A record handed to `add_child` that has the other child-spec fields but not both of
these is rejected with E2092, and the message names the missing field(s). Found 2026-12-16 (queue item
39): the `start: (state, behaviour)` form was accepted in an `add_child` message, the emitter stored a
pointer to the tuple at the runtime's initial-state offset (24) and nothing at its behaviour offset (32),
and the added child faulted on its first message (exit 70). The language never had that form; the
emitters' leftover `start:` layout code was removed with this check.

1. `add_child_start_form_rejected`: a literal `start:`-form child. E2092 naming initial_state and behavior.
2. `add_child_bound_start_form_rejected`: the same spec bound to a name first, `child: spec`. E2092 at `spec`.
3. `add_child_missing_behavior_rejected`: `initial_state` without `behavior`. E2092 naming behavior only.
4. `add_child_function_result_start_form_rejected`: the `start:`-form spec built by a function and given as `child: make_spec()`. E2092 at the call.

The `.golden_fail` files are the real compiler output.
