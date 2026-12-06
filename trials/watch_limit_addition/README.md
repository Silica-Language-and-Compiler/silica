# watch_limit_addition

Trials of `set_actor_watch_limit(target: actor_ref, limit: int64) -> :ok` (spec §15.4.8.7): a user-settable limit on the
monitors and links other actors may place on an actor. Runs on all five targets; one `.scout` per trial serves them all
(only counts and relations are printed).

Method. `main` drives each scenario with calls, so the order of events is fixed: a call-only target (0 pings, 1 ends it with
`fail_self(:done)`, 2 answers `state_area_bytes()`), a call-only watcher that takes one monitor per call and pings the target
after it (so the target has taken the WATCH before the call returns), and counters it answers on request. A setting made by `main`
or by the watcher is followed by a call to the target from the same sender, so the target has taken the setting when it answers.
"Fired" is awaited by polling the watcher's counter, never by sleeping. Absence (`limit_zero_refuses_all`) is shown by yielding
(fifty calls) and is the one weaker check.

| trial | shows |
| --- | --- |
| `limit_refuses_next_monitor` | limit 3 set by an actor: three monitors kept, the fourth gets `:limit_reached`, the kept ones fire with the target's reason |
| `limit_refuses_next_link` | limit 3: the fourth linker gets `(:link_refused, actor_ref, :limit_reached)`, is not ended, the three linked ones end with the target (multiset golden: three root-exit notes) |
| `raising_limit_admits_more` | raising the limit admits more |
| `lowering_limit_removes_nothing` | lowering below the count removes nothing, refuses new ones |
| `no_limit_by_default` | 80 monitors, none refused |
| `no_limit_by_default_sixty_nucleo` | the Nucleo variant: 60 monitors (80 needs a second 4,128-byte state chunk the board heap cannot give); Nucleo only |
| `refused_requester_retries_after_demonitor` | a place freed by demonitor admits a retry |
| `negative_limit_removes_limit` | -1 removes the limit |
| `limit_zero_refuses_all` | 0 refuses everything |
| `flood_does_not_grow_state_area` | `state_area_bytes()` of a limited target is unchanged by 40 refused monitors and a refused link; it grows without the limit |
| `limit_on_ended_actor_is_ok` | the call on an ended actor answers `:ok` |
| `limit_set_from_main` | the call from `main` |

Rejected programs are in `watch_limit_error_arity_addition`, `watch_limit_error_first_arg_addition`,
`watch_limit_error_second_arg_addition` and `watch_limit_error_effect_addition` (one directory each, hosts only).

Run: `make -C watch_limit_addition integrate` (host), or `make integrate TRIAL_SUITES=watch_limit_addition` from `trials/`.
