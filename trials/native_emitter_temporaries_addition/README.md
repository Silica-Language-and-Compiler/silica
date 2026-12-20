# native_emitter_temporaries_addition

Trials of the native Thumb-2 emitter's slice 5g (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): a let whose bound value has another register class
than the let's own destination. The walker computes such a right side in registers of its own class; before slice 5g it
looked for them only among the free temporaries, not among the registers of the let's destination (which the let's body
writes, so they are free while the right side runs). With four temporaries (r0-r3) and the result pair r0:r1 taken, a
register pair bound inside a let whose value is one word (or a one-word value whose int64 operands live in frame slots)
found no registers and the whole function fell back to the VR path ("walk: out of temporaries"). The commonest case is
`call_supervisor` with `:get_child` or `:restart_child`: the lowering binds the child's `actor_ref` (a pair) inside the
reply record's let (one word, the record's address).
Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the STM32 Nucleo only (its
`TRIAL_TARGETS`); outputs are compared with the `.scout` goldens through `compare_scout_normalized.sh`. There are no
`.ascomp` goldens. Every trial also runs on the Mac host, where the goldens are meant to hold too. A trial whose `main`
returns normally ends its golden with the exit status, 0. The actor trials end with `cast_exit(0)` and `wait_for_exit()`
last; their failure reporter prints only the root supervisor's report.

Run: `make -C native_emitter_temporaries_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_temporaries_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `get_child_reply_in_main`: `:get_child` reply in an int64 `main`; `.child` called twice, `.tag`, `.error`.
2. `get_child_reply_in_helper`: `:get_child` reply in a helper with an int64 result and a call after the binding.
3. `get_child_info_child_call`: `.child_info.child` called, `.child_info.id` / `.restart` tested, in `main`.
4. `restart_child_reply_in_main`: `:restart_child` reply in `main`: `.tag`, `.error`, the new child differs from the old one and starts from its initial state.
5. `restart_child_reply_in_helper`: `:restart_child` reply in a helper with an int64 result, the new child called in a case arm.
6. `pair_compare_bound_in_pair_function`: a boolean bound to an int64 compare of two frame-slot parameters in an int64 function with a call after it (compares across the 32-bit boundary).
7. `pair_bound_in_word_let`: an int64 bound (with a call in its scope) inside a case arm block that is the right side of a boolean binding.
8. `float64_function_int_compare_binding`: a boolean bound to an int64 compare in a float64 function whose float addition (an island) follows.

## Goldens

No `.scout` is written by hand: each one is the real Mac output of the trial, checked against the expected values in the
trial's header comment before it is copied. Trial 8's float spelling is print_float64's, so its golden is taken from the
real output only.
