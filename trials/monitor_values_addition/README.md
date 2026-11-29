# monitor_values_addition

Trials of the values a monitor delivers (spec §15.4.8.6, §15.4.11.2): `monitor_ref` compared with `==` and `!=`,
and the keyword type `failure_reason` matched with `case` (atom arms plus the typed catch-all
`_: failure_reason -> ...`) and compared with `==` and `!=` against an atom or another `failure_reason`. They are a
suite of their own so that their atoms do not renumber the goldens of `monitors_addition`.

A `failure_reason` value is used only inside the dispatch that received it, except in
`value_failure_reason_equals_reason`, which keeps plain atom reasons in actor state. The trials marked
`.scout.multiset` end a root actor with `stop_self(:normal)`, whose runtime note is written from another thread
(see `monitors_addition/README.md`); the others are compared in order.

The rejected programs (`<` on a monitor_ref, a case over a failure_reason without or with a misplaced catch-all,
and the mixed-type comparisons) are in `error_enforcement_addition/value_*_trial`.

Run: `make -C monitor_values_addition integrate` (host), or `make integrate TRIAL_SUITES=monitor_values_addition` from `trials/`.
