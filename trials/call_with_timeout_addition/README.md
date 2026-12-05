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
| `composite_reply_within_timeout` | a record reply (id, string, 3-item list) and a 100-element list reply, from main and from an actor, then 50 rounds of both: every reply whole, no timeout. All five targets. |
| `large_reply_next_chunk_under_timer` | a 40,000-element (about 320 KB) reply copied into the caller's stack, which grows by chunks while the call's timer is armed; 16 call depths 64 frames apart after a 300-frame warm-up, 8 callers on 2 targets. Hosts; `large_reply_next_chunk_under_timer_board` is the ESP32-S3 form (1,500 elements, 2 callers, depths 16 apart). |
| `large_reply_exceeds_lowered_reservation` | the same reply into callers with `stack_policy(262144, ...)`: every caller ends with `(:explicit, :reservation_exceeded)`, reported through a monitor. Hosts. |
| `timed_call_target_dead_before_enqueue` | 100 callers with a 1000 ms limit on a removed target all raise `actor_not_found`; 100 with limit 0 are all accounted for; 100 callers racing the removal of a slow target end with `actor_not_found` or `:timeout`, never a reply. Hosts; `_board` has 4 callers a phase for the boards. Multiset compare. |
| `many_timeouts_then_late_replies_memory_flat` | 10 rounds of 200 timed-out calls (1 ms limit, 20 ms target) with late composite replies; after each round the target has served them all and the caller's and target's usage stays flat after round 2; peak RSS ceiling in `.max_rss_mb` (to be calibrated). Hosts; `_board` is 5 rounds of 40 for the boards. |

The busy-wait batch is 500000 iterations, so a slow core (80 MHz) overshoots a deadline by tens of
milliseconds, not by a second. Spawn order puts the slow target on the other core from main on a
two-core board (round robin from core 0, with the reporter spawned first).

Rejections are in `error_enforcement_addition`: `call_with_timeout_to_self_direct` and
`call_with_timeout_to_self_alias` (E2240), `call_with_timeout_limit_not_uint64`,
`call_with_timeout_cast_only_direct` and `call_with_timeout_cast_only_param` (E2238).

`target_ended_before_call` and `target_fails_while_waiting` write failure reports, so they are compared
as multisets (`.scout.multiset`).

Run: `make -C call_with_timeout_addition integrate` (host), or `make integrate TRIAL_SUITES=call_with_timeout_addition` from `trials/`.
