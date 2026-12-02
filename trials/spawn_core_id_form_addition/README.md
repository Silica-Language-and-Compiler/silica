# spawn_core_id_form_addition

Covers the `core_id(n)` form of spawn's core argument (spec §15: the core is a `uint64` value or `core_id(n)`,
and `core_id(n)` means exactly the uint64 `n`). The core is the last argument of `spawn`, after the stack policy and
the state policy. Every other trial passes a plain integer. Found 2026-11-29: the parser rejected `core_id(0)`
(E1069, "function 'fill' has no parsable body ..."). Fixed 2026-11-29: the parser's call-head list lacked the
`core_id` keyword, and the SIR generator now lowers `core_id(n)` to `n`.

| trial | shows |
| --- | --- |
| `spawn_with_core_id_form` | an actor spawned with `core_id(0)` receives a cast, prints `pinned actor ran` and ends the program with `cast_exit(0)` |
| `spawn_with_core_id_variable` | the same, with the core taken from a binding: `n: uint64 <- 0;` then `core_id(n)` |
| `spawn_with_core_id_in_case_arm` | `core_id(0)` heading case arms: a whole `spawn(..., core_id(0))` as one arm's value, and `c: uint64 <- case flag of { true -> core_id(0); false -> 0 }` used as a later spawn's core |

All three use only core 0, so the same output is expected on every target: the hosts, the two-core ESP32-S3 and the
one-core STM32 Nucleo (`TRIAL_TARGETS` lists `host`, `ESP32-S3_raw` and `STM32-L476RG_raw`).
