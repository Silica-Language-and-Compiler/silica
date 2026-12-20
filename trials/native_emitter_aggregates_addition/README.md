# native_emitter_aggregates_addition

Trials of the native Thumb-2 emitter's tuple and record code (native board emitter, slice 3; design: compiler/design_documents/ports/native_board_emitter.md): tuples and records as
parameters, bindings, arguments and results, and the layouts they take. The suite runs on the STM32 Nucleo only
(its `TRIAL_TARGETS`); outputs are compared against the `.scout` goldens.

## What fits on the Nucleo

- Self tail-call loops run in constant stack, and should run in constant memory. `tail_loop_tuple_param` rebuilds its
  tuple parameter on every iteration of a self tail-call loop (10,000 iterations). On the Mac it runs in constant memory.
  On the Nucleo it currently runs out of memory after about 120 iterations (it passes at 100, ends with
  `abort: out of memory` at 150), with both the native and the old emitter. That is a known Nucleo defect, to be fixed;
  the trial stays as written as its covering trial.
- Mutual recursion grows the stack on every call, because only a function's calls to itself become a loop.
  `tail_loop_tuple_result` calls `run` and `run_next` alternately, so its trials are sized for the Nucleo: 30 levels of
  the `run`/`run_next` pair fit in `main`'s stack and 100 do not (the program ends with `[silica] fault at <addr>` and
  status 70), so the trial runs 25.

Run: `make -C native_emitter_aggregates_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_aggregates_addition` from `trials/`.
