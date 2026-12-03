# call_with_timeout_addition

Trials of `call_with_timeout(actor, message, timeout_ms)` (spec §16.1.1.2). Every trial registers a
FailureReporter first (E2236). No trial prints a time; every limit has a wide margin (a slow target
busy-waits 100 or 500 ms against a 5 or 50 ms limit; a fast target is given 2000 ms), so a loaded
machine cannot turn a `:timeout` into a reply or the reverse. The language has no sleep, so a slow
target busy-waits on the monotonic clock.

| Trial | What it shows |
| --- | --- |
| `reply_within_timeout` | a fast target answers within 2000 ms: `(:reply, v)`, twice; plain calls afterwards get their own replies. |
| `timeout_late_reply_discarded` | 50 ms limit against a 500 ms target: `:timeout`; the request is still handled (count request); the next plain call gets its own reply, not the stale one. |
| `timeout_zero_returns_at_once` | `timeout_ms` 0 returns `:timeout` without waiting (slow target, measured), also for a fast target; the request is still handled; the next call is its own. |
| `target_ended_before_call` | a target removed before the call: the caller raises `actor_not_found` (reason `(:explicit, :actor_not_found)`), as `call()` does. |
| `target_fails_while_waiting` | the target ends (`fail_self`) while the caller waits: `actor_not_found` at once, not after the limit. |
| `many_timeouts_no_stale_delivery` | 200 zero-limit timeouts (counted by a recursion that splits the range in halves, about 8 frames deep) and 20 real 5 ms timeouts with late replies; counts of handled requests are exact and a final call answers its own value. |
| `call_from_actor_and_from_main` | the same builtin from main and from inside a call-only actor behaviour (uint64 limit converted from a field). |

The busy-wait batch is 500000 iterations, so a slow core (80 MHz) overshoots a deadline by tens of
milliseconds, not by a second. Spawn order puts the slow target on the other core from main on a
two-core board (round robin from core 0, with the reporter spawned first).

Rejections are in `error_enforcement_addition`: `call_with_timeout_to_self_direct` and
`call_with_timeout_to_self_alias` (E2240), `call_with_timeout_limit_not_uint64`,
`call_with_timeout_cast_only_direct` and `call_with_timeout_cast_only_param` (E2238).

`target_ended_before_call` and `target_fails_while_waiting` write failure reports, so they are compared
as multisets (`.scout.multiset`).

Run: `make -C call_with_timeout_addition integrate` (host), or `make integrate TRIAL_SUITES=call_with_timeout_addition` from `trials/`.
