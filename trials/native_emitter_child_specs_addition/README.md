# native_emitter_child_specs_addition

Trials of the native Thumb-2 emitter's slice 5b (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): Supervisor child-spec record literals (`{ id, agent_type, initial_state, behavior, restart, shutdown, flavor, state_policy }`) built by init functions, by helper functions and by `main`.
Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the STM32 Nucleo only (its `TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Every trial also runs on the Mac host. Each `main` starts the failure reporter and a supervisor, does its calls, then `cast_exit(0)` and `wait_for_exit()` last. `lib/CsNestedInnerSup.silica` is the inner supervisor of trial 5 (linked into every entry point, like `traits/` in supervisors_addition).

Run: `make -C native_emitter_child_specs_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_child_specs_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `worker_int_state`: the plain case, int64 initial state.
2. `worker_record_state`, `worker_string_state`: record and string initial states (descriptor word at 80 not 0).
3. `two_children_one_list`: two specs in one list.
4. `nested_supervisor_child`: `agent_type: :supervisor` with the start function of another unit (trampoline word at 72 not 0).
5. `behaviour_from_parameter`: `spec_for(b, s)` builds the spec with `behavior: b`.
6. `spec_built_outside_init`: a spec bound in `main` and handed to `add_child` (frame-region form).
7. `restart_record_state_child`: a record-state child restarted twice with `:restart_child`; each restart starts again from the spec's initial state.
