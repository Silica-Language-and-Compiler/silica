# supervisor_operation_reports

Every actor death reaches the FailureReporter (spec 15.4.13.4), including the `:normal` stop of a live child by a supervisor operation (spec 15.4.8.3) and the stop of a sibling by a `:one_for_all` or `:rest_for_one` cascade (Lee 2026-12-16, "Both report"). The report sink of spec 15.4.10.5 is a different channel and is not tested here: an operation's own exit is not reported to a sink.

Each `main` registers a FailureReporter that prints every message it receives to standard error and ends the program with `cast_exit(0)` after a fixed number of messages: the expected reports plus the line `main done`, which `main` casts to it last. A missing report therefore leaves the program waiting until the harness ends it. Outputs are compared with the `.scout` goldens as multisets (`compare_scout_multiset.sh`, a `.scout.multiset` marker per trial), since the reporter's lines and `main`'s lines interleave. There are no `.ascomp` goldens. The suite runs on all five targets.

Run: `make -C supervisor_operation_reports_addition integrate`, or `make integrate TRIAL_SUITES=supervisor_operation_reports_addition TRIAL_TARGET=<target>` from `trials/`.

## Trials

1. `terminate_child_live_child_reported`: `:terminate_child` of a live worker; one `:normal` report naming that worker's behaviour; the other worker still answers.
2. `terminate_actor_live_child_reported`: the same through `:terminate_actor` with the child's reference (reply status `:terminated`).
3. `remove_child_live_child_reported`: the same through `:remove_child`.
4. `restart_child_live_child_reported`: the same through `:restart_child` (the old child's report).
5. `one_for_all_restart_child_reported`: `:restart_child` under `:one_for_all` stops and restarts both children; two `:normal` reports.
6. `one_for_all_cascade_reported`: a child fails with `:language_error` (division by zero) under `:one_for_all`; the failing child's report and the stopped sibling's `:normal` report.
7. `rest_for_one_cascade_reported`: the same under `:rest_for_one`: the failing child and the child started after it are reported; the child started before it is untouched.

Supervisor teardown (an ending supervisor shutting its children down) is covered by `failure_reason_line_addition/reason_shutdown_and_killed_children`: each child's report (`(:explicit, :killed)` or `(:explicit, :shutdown)`) and the supervisor's own `:normal` report.
