# actor_end_memory_addition

Host trials of the memory an actor gives back when it ends, each under a peak resident set size ceiling
(`<trial>.max_rss_mb`, see `trials/README.md`, "Peak memory ceiling"):

- `release_log_returned_when_actor_ends`: an actor whose proven behaviour retired state buffers during its
  life gives back all its runtime memory when it ends (50,000 rounds of spawn, monitor, end).
- `state_growth_past_reservation_returns_memory`: an actor whose state outgrows its lowered reservation ends
  with `(:explicit, :reservation_exceeded)` at the step that places the new state, and gives its memory back
  (20,000 victims; the first one's outcome is printed).

The first is compared as a multiset (`.scout.multiset`): the runtime's root-exit notes are written from the
ending actors' own threads. Both are skipped on the boards (`targets/*.skip`).

Run: `make -C actor_end_memory_addition integrate` (host), or `make integrate TRIAL_SUITES=actor_end_memory_addition` from `trials/`.
