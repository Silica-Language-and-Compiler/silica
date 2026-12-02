# monitors_addition

Trials of actor monitors (spec §15.4.8.6): `monitor`, `demonitor` and the
`(:down, monitor_ref, actor_ref, failure_reason)` message. They are a suite of their own so that their atoms do
not renumber the assembly goldens of `supervisors_addition` (a suite shares one atom table).

Each message type in these trials spells the inline sum of the `:down` message. The comparison of `monitor_ref`
values and `case` over a `failure_reason` are covered in `monitor_values_addition`.

Output order. Every trial that ends a root actor gets the runtime's note `[silica] root actor exited (no
supervisor)`, which is written from the ending actor's thread, so its place among the program's lines is not
defined: those trials carry a `.scout.multiset` marker (compare_scout_multiset.sh). The program's own lines are
deterministic by construction: one actor prints them in sequence, or a later line follows a message or an armed
timer that comes after the earlier one (`monitor_watcher_ends_first`), or the printer waits for both reports and
prints them in a fixed order (`monitor_two_watchers_one_target`). The trials without a note
(`monitor_down_terminate_*`, `monitor_not_followed_across_restart`) are compared in order.

`monitor_down_delivered` (moved here from `bees_gaps_open_addition` once monitors were implemented) is the end-to-end case: a watcher monitors a peer that divides by zero and receives `:down`. Its `failure report: peer` line (from the reporter actor) and its `down` line (from the watcher actor) have no defined order, so it carries a `.scout.multiset` marker; it prints no root-exit note because the reporter handles the peer's failure, as in `monitor_down_division_by_zero`.

`monitor_release_loop_rss` (2,000 iterations, `.max_rss_mb`) is host only (targets/*.skip);
`monitor_release_loop` is the 60-iteration copy that runs on the boards.

Run: `make -C monitors_addition integrate` (host), or `make integrate TRIAL_SUITES=monitors_addition` from `trials/`.

Added with links (names `monitor_z_*` sort after every trial above in the suite's sorted silica.config, so the atoms of the
existing trials keep their numbers):

- `monitor_z_eighty_monitors_one_target`: monitors have no fixed bound on any target (each actor holds its halves in its own state area, so the
  limit is that actor's memory); one watcher holds 80 monitors on one target and counts
  80 `:down`. Runs on every target.
- `monitor_z_call_only_watcher_receives_down`: a call-only watcher (every dispatch answers `(:reply, ...)`) receives
  `:down`; the runtime runs its behaviour with the message and discards the reply.
- `monitor_z_call_only_watcher_pending_call_dies`: the call-only watcher is inside a `call` to the target when the
  target fails; the watcher fails with `(:explicit, :actor_not_found)` and the observer prints that reason.
