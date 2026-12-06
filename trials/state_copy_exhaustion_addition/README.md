# state_copy_exhaustion_addition

Board-only trial: an actor whose state copy runs out of memory ends with `(:explicit, :out_of_memory)` and
gives all of its memory back (the dispatch-end copy of a `:compact_on_request` behaviour that called
`compact_state()`). The trial drives that failure six times in a row; if memory were lost each time, a later
round would reach a much smaller depth or not start.

The depth test is `2 * k >= k1` (k the round's depth, k1 round 1's), a bound only a real leak crosses. It is not "within
N of round 1": on the two-core ESP32-S3 a victim that ends on the other core can still hold its memory (about 230 KB of the
345 KB heap) when the next round starts, which shifts block placement and can cost several steps of depth in that one
round (68 of 77 was measured, the next round back to normal). A victim whose memory is truly lost would cut the next
depth to about a third. The printed text (`depth ok` / `depth short ...`) and the golden are unchanged.

It must not run on a hosted target (the state would grow without limit there). The `TRIAL_TARGETS` file lists
only the two boards, so whole-tree host runs skip the suite.

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=state_copy_exhaustion_addition` from `trials/`
(or `STM32-L476RG_raw`).
