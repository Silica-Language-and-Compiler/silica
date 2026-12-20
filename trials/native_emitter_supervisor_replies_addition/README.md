# native_emitter_supervisor_replies

Trials of the native Thumb-2 emitter's slice 5d (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): `call_supervisor` reply records (`{ tag, child, status, children, count, child_info, error }`) bound, read and passed on in code the native emitter compiles.
The suite runs on the STM32 Nucleo only (its `TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Every trial also runs on the Mac host. Each `main` starts the failure reporter and a supervisor, does its calls, then `cast_exit(0)` and `wait_for_exit()` last.

Run: `make -C native_emitter_supervisor_replies_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_supervisor_replies_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `count_in_main`: `:count_children` reply read in main (`.count`, `.tag`, `.error`).
2. `count_in_helper`: the reply built and read in a non-main function with a scalar result, before and after an `:add_child`.
3. `get_child_then_call`: `:get_child` reply, `.child` called, `.tag` tested.
4. `child_info_fields`: the embedded `child_info` record (`.child` into an `actor_ref`, `.id`, `.restart`).
5. `children_list`: `:which_children`, `length` of the `.children` list field.
6. `error_reply`: `:get_child` of an unknown id answers tag `:error`, error `:not_found`.
7. `two_replies_live`: two replies live in one function, both read after the second call.
8. `reply_in_loop`: a reply per turn of a 200-turn self-tail-call helper.
9. `reply_passed_on`: the reply passed as a parameter.
10. `negative_answer_tags`: `:terminate_child` / `:restart_child` / `:remove_child` sent by a row child naming its own row; each answers tag `:error`, error `:language_error` (six lines of 1).
