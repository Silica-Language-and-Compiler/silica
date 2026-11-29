# links_addition

Trials of actor links (spec §15.4.8.5): `link`, `unlink`, and how the end of a linked actor reaches its peer.
They are a suite of their own so that their atoms do not renumber the assembly goldens of `supervisors_addition`
or `monitors_addition` (a suite shares one atom table).

What the trials rely on: a link is symmetric and idempotent (one link per pair, so one `unlink` removes it); a
`:normal` end only removes the link; any other reason ends the peer with the SAME reason at its next dispatch
boundary, and the peer then ends like any actor that failed with that reason (its supervisor restarts it, monitors
on it fire, its own links are followed); `link` to an actor that has already ended ends the caller with
`(:explicit, :noproc)`; `unlink` of an unlinked actor and `link` to oneself are no-ops answering `:ok`. `link` is
behaviour-only: `link` or `unlink` in `main` or in a plain function is E2091 (see
`error_enforcement_addition/link_in_main_trial` and the other `*_trial` directories next to it).

Every trial observes a peer's end through an observer actor that monitors it and prints the `:down` reason, so the
output is only program lines plus the runtime's note `[silica] root actor exited (no supervisor)` for each peer ended
through a link (and for a root actor that ends with `:normal`). The note is written from the ending actor's own
thread, so those trials carry a `.scout.multiset` marker (compare_scout_multiset.sh). `link_supervised_child_restarted`
and `link_unlink_never_linked_and_link_self_are_noops` end nothing that writes a note and are compared in order.

Links have no fixed bound: each actor keeps its half of every link in its own state area, and the limit is that
actor's memory. `link_many_links_20` runs on every target; `link_many_links_80` is skipped on the Nucleo
(targets/*.skip).
`link_release_loop_rss` (2,000 rounds, `.max_rss_mb`, an estimate to calibrate) is host only (targets/*.skip);
`link_release_loop` is the 60-round copy that runs on the boards.

Not expressible: a supervisor is never ended by a link, but `link` takes an `actor_ref` and a `supervisor_ref` is a
different type (rejected, see `error_enforcement_addition/link_supervisor_ref_trial`).

Run: `make -C links_addition integrate` (host), or `make integrate TRIAL_SUITES=links_addition` from `trials/`.
