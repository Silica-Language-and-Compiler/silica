# native_emitter_subslices_addition

Trials of the native Thumb-2 emitter's slice 5h (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): the sub-slices that were still falling back
to the VR path after slice 5g. Each trial holds functions that fell back before 5h and should now be emitted
natively on the Nucleo:

- region references: `ref(L, normal, T)` / `ref?(L, normal, T)` values (one word), the `:none` constant (type
  `ref_none`, the word 0), a case with a `:none` arm and a `c: ref(..)` arm (the present check), `alloc_rec` and
  `read_ref` (islands), a call whose result is a reference (adopted by the site's post code), a record field of an
  optional reference read in a behaviour whose message carries a region;
- behaviour-shaped calls through a function value (a reply-form function bound to a name, or a parameter, called in
  result position: the reply buffer is handed on through an indirect call);
- function values bound by a tuple or record case pattern and then called or passed on;
- supervisor reply records as a parameter, as a function result, and as a hand-built literal whose `child_info` comes
  from a call or a projection (copied word for word into the inline layout);
- float literal case patterns (float64 tuple elements and record fields, a float32 tuple element).

Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the hosts and on the STM32
Nucleo (its `TRIAL_TARGETS`); the ESP32-S3 boards skip it. Outputs are compared with the `.scout` goldens through
`compare_scout_normalized.sh`. A trial whose `main` returns normally ends its golden with the exit status, 0; the
actor trials end with `cast_exit(0)` and `wait_for_exit()` last.

Run: `make -C native_emitter_subslices_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_subslices_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `ref_chain_sum`: a three-record chain in a region (alloc_rec), summed by a recursive case over `ref?` (`:none` arm,
   `ref(..)` arm with read_ref); a case whose `ref(..)` arm comes first; a `ref?` that is `:none` from the start.
2. `ref_message_to_actor`: a behaviour whose message is `{ r: region, root: ref?(..) }` reads `msg.root` and sums the
   chain (the shape of timers_addition/cancelled_timers_release_messages).
3. `fn_value_behaviour_call`: reply-form functions bound to names and called in a case arm in result position; a
   reply-form helper that calls a function-valued parameter in result position.
4. `fn_value_bound_by_pattern`: `(f, x) -> f(f(x))` and `{ op: g, seed: s } -> apply(g, s) + 1`.
5. `reply_records_follow_ups`: a reply returned by a helper, passed to helpers and rebuilt as literals with
   `child_info` from a call and from a projection; a call through `child_info.child` of the copy.
6. `float_literal_patterns`: float64 tuple-element and record-field literal patterns, with -0.0 and a NaN.
7. `float32_literal_patterns`: a float32 tuple-element literal pattern (kept apart: a front-end refusal shows here).

## Not covered

The `start: (state, behaviour)` child-spec form stays on the VR path (see the slice notes): the Supervisor trait's
`init` takes only the `initial_state` / `behavior` form, so no trial can start a child from a `start:` spec; the form
is compiled by trials/tuples_addition (built inside a lambda and never started).

## Goldens

No `.scout` is written by hand: each one is the real Mac output of the trial, checked against the expected values in the
trial's header comment before it is copied. If a trial does not compile on the Mac, the whole suite's batch stops
(one compilation unit): move that trial out and report the compiler's message.
