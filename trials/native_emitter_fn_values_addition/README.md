# native_emitter_fn_values_addition

Trials of the native Thumb-2 emitter's slice 5b (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): function values (`fn(..) -> R`) as parameters, bindings, results and record fields, calls through them, and behaviours passed as function-typed parameters.
Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the STM32 Nucleo only (its `TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Every trial also runs on the Mac host, where the goldens are meant to hold too. A trial whose `main` returns normally ends its golden with the exit status, 0.

Run: `make -C native_emitter_fn_values_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_fn_values_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `apply_param`: a function-typed parameter called in the body, given two module functions.
2. `pass_along`: a function-typed parameter handed on to a second function that calls it.
3. `let_bound_call`: `g: fn(int64) -> int64 <- dbl; g(3) + g(4)` and a chain of two bound function values.
4. `five_args`: a call through a value with five int64 arguments.
5. `string_result`, `record_result`, `tuple_result`: a call through a value whose result is a string, a record, a tuple; the first result is used after a second call.
6. `returns_fn`: a function whose result is a function value chosen by a case, then called.
7. `tail_loop_swap`: a self tail call that exchanges two function-typed parameters (seven turns).
8. `order_two_calls`: `f(noisy(1)) + g(noisy(2))` at the top of a body (right operand first) and under a binding (left first). The goldens are provisional until measured on the Mac.
9. `fn_in_record`: a record `{ op: fn(int64, int64) -> int64, seed: int64 }` built, passed, its field read into a binding and called.
10. `actor_behaviour_param`: a behaviour passed as a function-typed parameter to a function that spawns it, then `call`.
