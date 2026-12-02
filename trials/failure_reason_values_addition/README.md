# failure_reason_values_addition

Trials of a `failure_reason` value that leaves the dispatch that received it (spec §15.4.11.2). Each trial uses
explicit reasons (`fail_self(:boom)`, `fail_self(:bang)`), which carry an atom, and reads the value only by
`==` and `!=` against another `failure_reason`. Between the moment the value leaves its original dispatch and the
moment it is compared, the actors exchange a few hundred other messages (a pump actor casts 200 integer messages
to a summing actor and to the holder), so the memory of the original message has been released and reused.

- `reason_forwarded_in_message`: the value is sent on inside a message to a second actor, which keeps it in state.
- `reason_kept_in_state_across_dispatches`: the receiving actor keeps the value in its own state.
- `reason_returned_in_reply`: a call-only actor holds the value and returns it as the result of a `call`.

Every step starts from the handler of the previous event, so the output order is fixed. No root actor ends with
`:normal`, so there are no runtime notes and the goldens are compared in order.

Run: `make -C failure_reason_values_addition integrate` (host), or `make integrate TRIAL_SUITES=failure_reason_values_addition` from `trials/`.
