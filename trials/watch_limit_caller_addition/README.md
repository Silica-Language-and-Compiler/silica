# watch_limit_caller_addition

Trials of who may call `set_actor_watch_limit(target: actor_ref, limit: int64)` (spec §15.4.8.7). The call is checked at the call:
the target itself may set its limit; the target's supervisor (the actor named as its parent by `add_child(parent, child)`) may;
`main` may only for a target that has no supervisor. A call by anyone else ends the caller with `:language_error` and leaves the
target's limit unchanged; when the caller is `main`, the program writes `language_error` to standard error and exits with status 1.
Runs on all five targets; one `.scout` per trial serves them all (only counts are printed).

Method. `main` drives each scenario with calls, so the order of events is fixed: a call-only target, a call-only watcher that takes
one monitor per call and pings the target after it, and counters the watcher answers on request. A setting is followed by a call to
the target from the setter, so the target has taken the setting before the next step. "Ended" and "fired" are awaited by polling a
counter through calls (bounded tries), never by sleeping.

| trial | shows |
| --- | --- |
| `own_limit_is_accepted` | the target sets its own limit with `set_actor_watch_limit(self(), 2)`: two monitors kept, the third refused, the kept ones fire when the target ends |
| `parent_sets_adopted_child_limit` | the parent named by `add_child(p, t)` sets the limit of `t` from its behaviour: the third monitor is refused |
| `stranger_set_is_refused` | an unrelated actor's call ends that actor with `:language_error`; the limit stays 2 and the third monitor is still refused |
| `main_sets_unsupervised_actor_limit` | `main` sets the limit of an actor that has no supervisor |
| `main_refused_for_supervised_actor` | `main` calls the builtin on an actor that has a supervisor: `language_error` on standard error, exit status 1 |

Run: `make -C watch_limit_caller_addition integrate` (host), or `make integrate TRIAL_SUITES=watch_limit_caller_addition` from `trials/`.
