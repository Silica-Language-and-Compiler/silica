# normal_build_trial_hook_rejected_trial

The trial hook `supervision_ingress_enqueue` is built only into a compiler made with `make build TRIAL_BUILD=1`.
The normal compilers do not have it. The two trials here are compiled by the NORMAL compiler
(`SILICA_NORMAL_COMPILER`, defined in `trials/silica_compiler.mk`: the unpublished
`compiler/build/<target>/silica-compiler` when it exists, else the published `binaries/silica-compiler`).
The parent Makefile passes it to each child as `SILICA_COMPILER`.

| directory | what it checks | golden |
|---|---|---|
| `hook_call_rejected/` | a behaviour that calls `supervision_ingress_enqueue` does not compile in a normal build: E2007 `unknown function: supervision_ingress_enqueue` (spec:sect6) | `hook_call_rejected.golden_fail` (from a real compile) |
| `own_function_same_name/` | a program that defines its own `fn supervision_ingress_enqueue` and calls it compiles and runs: the name is an ordinary function in a normal build | `own_function_same_name.scout` (`42`) |

| `own_functions_runtime_internal_names/` | the other names internal to the runtime (`supervision_wait_and_drain_one`, `failure_reason_tag`, `failure_reason_atom`, `failure_agent_type`, `failure_release`) are not part of the language either: a program that defines its own functions of those names and calls them compiles and runs | `own_functions_runtime_internal_names.scout` (`131`) |

A call to one of those five names with no such function defined is rejected with E2007 on every target; those
rejection trials are the single-file trials `../runtime_internal_name_<name>_rejected.silica`.

The trials are separate directories so a rejected unit cannot take the run trials down with it.
The run trials compare program output only (no `.ascomp`).
Hosted targets only; the board runs do not compile these trials.
