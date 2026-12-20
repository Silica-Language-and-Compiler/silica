# native_emitter_patterns_addition

Trials of the native Thumb-2 emitter's pattern and sum code (native board emitter, slice 3b; design: compiler/design_documents/ports/native_board_emitter.md): `case` on tuple and
record scrutinees (nested sub-patterns, literal elements, bindings, wildcards, narrow integer reads, guards), sums
with pointer variants (`:none | (:found, int64)`, `:none | { ... }`) as one-word parameters, bindings, arguments and
results, atom-only sums as scalars, and unread pattern bindings. The suite runs on the STM32 Nucleo only (its
`TRIAL_TARGETS`); outputs are compared against the `.scout` goldens. There are no `.ascomp` goldens.

The self tail-call loop trial runs 25 iterations, sized for the Nucleo's 128 KB RAM (see "What fits on the Nucleo" in
`../native_emitter_aggregates_addition/README.md`).

Run: `make -C native_emitter_patterns_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_patterns_addition` from `trials/`.
