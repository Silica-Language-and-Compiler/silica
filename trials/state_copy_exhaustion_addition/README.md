# state_copy_exhaustion_addition

Board-only trial: an actor whose state copy runs out of memory ends with `(:explicit, :out_of_memory)` and
gives all of its memory back (the dispatch-end copy of a `:compact_on_request` behaviour that called
`compact_state()`). The trial drives that failure six times in a row; if memory were lost each time, a later
round would reach a much smaller depth or not start.

It must not run on a hosted target (the state would grow without limit there). The `TRIAL_TARGETS` file lists
only the two boards, so whole-tree host runs skip the suite.

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=state_copy_exhaustion_addition` from `trials/`
(or `STM32-L476RG_raw`).
