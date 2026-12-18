# supervisor_unknown_id

Trials of `call_supervisor` operations that name an id which is not a child of the supervisor (spec 15.4.8.3): the reply carries error `:not_found`, and nothing is stopped or started. The suite runs on all five targets (no `TRIAL_TARGETS` file, not in any `targets/*.skip`); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Each `main` starts the failure reporter and a supervisor, does its calls, then `cast_exit(0)` and `wait_for_exit()` last.

Run: `make -C supervisor_unknown_id_addition integrate`, or `make integrate TRIAL_SUITES=supervisor_unknown_id_addition TRIAL_TARGET=<target>` from `trials/`.

## Trials

1. `get_child_unknown_id`: `:get_child` of an id that is not a child answers tag `:child_info`, error `:not_found`; of a child's id, error `:ok` and `.child` answers a call (expected 1, 1, 1, 1, 15, 0).
2. `restart_child_unknown_id`: `:restart_child` of an id that is not a child answers tag `:child_started`, status `:ok`, error `:not_found`, and the children are untouched (`:count_children` 2, a child still answers 15); of a child's id, tag `:child_started`, error `:ok`, and the new child answers a call (expected 1, 1, 1, 2, 15, 1, 1, 15, 0, plus one :normal failure report for the old child that the restart of a live child stops; compared through compare_scout_multiset.sh).
3. `restart_child_unknown_id_in_helper`: the same unknown-id `:restart_child` inside a non-main helper function that returns the tested error (expected 1, 0).
4. `terminate_child_unknown_id`: `:terminate_child` of an id that is not a child answers tag `:ok`, status `:terminated`, error `:not_found`, and nothing is stopped; of a child's id, error `:ok` and the child is stopped (expected 1, 1, 1, 2, 15, 1, 1, 1, 0, plus one :normal failure report for the child that the terminate of a live child stops; compared through compare_scout_multiset.sh).
5. `remove_child_unknown_id`: the same for `:remove_child`, status `:removed` (expected 1, 1, 1, 2, 15, 1, 1, 1, 0, plus one :normal failure report for the child that the remove of a live child stops; compared through compare_scout_multiset.sh).
6. `terminate_child_twice_not_found`: a second `:terminate_child` of a stopped child, and `:remove_child` after `:terminate_child`, answer error `:not_found` (expected 1, 1, 1, 0, plus one :normal failure report for the child the first `:terminate_child` stops).
