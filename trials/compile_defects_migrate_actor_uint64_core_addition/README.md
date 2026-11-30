# compile_defects_migrate_actor_uint64_core_addition

One valid Silica program that the compiler rejected until 2026-11-30, staged from the project BEES triage
(2026-10-23); see `../bees_gaps_open_addition/README.md` for the whole set and
`../compile_defects_addition/README.md` for why a compile-time defect gets a directory of its own.

- `migrate_actor_uint64_core`: `migrate_actor(a, core)` with `core: uint64`. Spec §15.1.2 and §15.1.2.4 declare `migrate_actor(actor_ref, target_core: uint64)`; the type checker accepted only an int64 core and reported E2003 "type mismatch: core". Fixed 2026-11-30: a core id is a `uint64` everywhere (`migrate_actor`, `pin_actor_to_core`, `get_core_capabilities`, the core lists and the core records), and the program prints `ok`, `done`, `0`.

- `pin_actor_to_core_uint64_core`: `pin_actor_to_core(a, core)` with a `core: uint64` binding (core 0, present on every target); the result is ignored, the actor prints `done` and the program ends with `cast_exit(0)`, so the `.scout` is `done`, `0`.

| repro (triage scratch `bees_triage/`) | `.scout` (correct behaviour) |
|---|---|
| sd19u | `ok`, `done`, `0` |

The trial migrates an actor to core 1, so `TRIAL_TARGETS` lists `host` and `ESP32-S3_raw` (the one-core STM32 Nucleo has no core 1).
The directory is a normal suite: it is no longer `INTEGRATE_PENDING`. It needs its `.ascomp` goldens, created by a passing
integrate run and then refreshed with the golden update script (`update_goldens.sh`). The trial moves to `actors_addition`
when the next tidy-up of the staged compile-defect directories happens.
