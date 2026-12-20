# native_emitter_actors_addition

Trials of the native Thumb-2 emitter's slice 4 (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): actor primitives (islands), behaviour results in the
reply buffer, handles, function-pointer constants, flat message blocks, the 4,096-byte slot-area cap and `==` / `!=` on sums.
Design record: `compiler/design_documents/ports/native_board_emitter.md`, section 3.11. The suite runs on the STM32 Nucleo
only (its `TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the
`.scout` goldens. There are no `.ascomp` goldens. Every trial also runs on the Mac host, where the goldens hold too.

Run: `make -C native_emitter_actors_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_actors_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Notes

- `actor_unary_prims_link_monitor_kill_stop` kills two root actors and stops a third, and the runtime writes one
  `[silica] root actor exited (no supervisor)` note for each from the ending actor's own thread. Its place among the program's
  lines is not defined, so the trial is marked `.scout.multiset` and compared as a multiset (`compare_scout_multiset.sh`).
- `spawn_site_counts_40` has 40 spawn sites in one sequence (a slot area between 1,024 and 4,096 bytes; the cap was 1,024
  before slice 4) and runs ten of them (40 live actors ended with `:out_of_memory` on the Nucleo, so the sites are guarded by `n >= i`; the slot area is the same). `spawn_site_counts_many_arms` has 60 spawn sites in the arms of one case, only
  one of which runs per call. Fable named 150 sites for the case that falls back; the first version of the trial had
  40 sites in one function and 150 in another, and the Nucleo image did not link: `.text` overflowed `sram1` by 23,392 bytes
  (about 460 bytes of code and tables per site). With 100 sites in total it overflowed `.bss` by 192 bytes, and at 130 and
  100 sites the linker's 16 KiB heap reserve was not met, so the two functions are now two trials and the case function
  has 60 arms. The suite cannot show that the 60-arm function fell back; that needs the `native_report_fallbacks()` switch,
  and the 150-site case is not covered on the board.
- `actor_registered_cast_and_call` leaves out the second spawn under a held name (a language error that ends the program):
  `actor_registration_addition/spawn_registered_name_taken_fails` already covers it.
- `main_wait_for_exit_and_cast_exit` ends with exit status 7 (its last golden line).
- `compile_defects_tuple_equality_rejected_addition` (own directory) holds the compile errors for `==` on tuples and records.

## `==` on sums: identity (decided)

`==` and `!=` on tuples and records are type errors (E2003). On a sum value they compare identity, the one word the value is
held in (Lee, 2026-12-14; specification section 7.4, "Equality on sum values"). For an atom variant that word is the atom, so
`:none == :none` is true. For a variant with fields it is a reference to the payload, so a value is `==` to itself and two
separately built `(:some, 4)` values are `!=`. Contents are never compared; to compare them, match with `case` on the variant
and compare the fields. `sum_equality_atom_and_self` tests a sum against an atom and a value against itself;
`sum_equality_identity` pins the whole rule, including the separately built pair and the case-based content comparison.
