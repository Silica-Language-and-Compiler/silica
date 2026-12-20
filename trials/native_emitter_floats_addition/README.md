# native_emitter_floats_addition

Trials of the native Thumb-2 emitter's slice 5c (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): float32 and float64 values in native code. Floats are held as their bits in core registers and frame slots; every float operation is an island (libgcc for float64, the FPU for float32); arguments and results use the float registers of the call boundary (D0.. / S0..), counted apart from the other arguments.
Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the STM32 Nucleo only (its `TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Every trial also runs on the Mac host, where the goldens are meant to hold too. A trial whose `main` returns normally ends its golden with the exit status, 0. Values are checked as `print_boolean(expr == exact_binary_fraction)`, so the expected text does not depend on the float printer; only `print_native` prints floats.

Run: `make -C native_emitter_floats_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_floats_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

A golden whose first line is `TODO-FROM-MAC` has not been measured yet: replace the file with the Mac's output.

## Trials

1. `leaf_pick_f64`, `leaf_pick_f32`: a leaf function that picks one of two float parameters by a boolean (register homes, no operation).
2. `mixed_slots_f64`, `mixed_slots_f32`: argument lists that mix integers and floats (floats in D0.., integers in X0.., counted apart).
3. `eight_floats`: eight float64 parameters (D0 to D7).
4. `const_arg_and_result`, `result_across_call`, `computed_then_const_args`: float constants and call results as results, arguments and held across a call.
5. `tail_loop_acc`, `tail_loop_acc_long` (200,000 turns), `tail_loop_swap`, `tail_loop_float_and_tuple`, `tail_loop_string_and_float`: self tail calls with float parameters (accumulator, exchanged pair, beside a rebuilt tuple, beside a rotated string).
6. `record_fields`, `tuple_elems`: float fields and elements built, passed, projected, pattern-bound and returned.
7. `case_float_arms`, `compare_branch`: float values in case arms; float compares as case scrutinees.
8. `order_two_calls_f64`, `order_two_calls_f32`: order of evaluation of two printing float calls (the golden is the Mac's).
9. `fn_value_float`: function values with float parameters and results.
10. `neg_and_classify`, `f32_arith`, `f32_f64_transport`: negate, is_nan / is_inf / is_finite, float32 arithmetic and compares, float32 / float64 / bits conversions.
11. `print_native`: print_float64 and print_float32 in non-main functions.
12. `actor_float_message`: float, record and tuple messages sent by a native function to behaviours with float parameters.
13. `list_of_floats`: a float list built by prepend, head read back.
14. `discard_float`: a typed discard of a float result.
