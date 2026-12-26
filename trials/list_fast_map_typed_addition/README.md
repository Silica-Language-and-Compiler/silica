# list_fast_map_typed_addition

Passing trials for the typed form of the list builtin `fast_map[T, U, S](xs, f)`, where the result element type `U` may differ from the source element type `T` (spec §20.1.4, `list_implementation_design.md`). `T` is one of the ten lane types (`int8`/`16`/`32`/`64`, `uint8`/`16`/`32`/`64`, `float32`, `float64`); `U` is one of those or `boolean`. There are no conversions in Silica, so a `U` result is made by selecting between `U` constants with comparisons on the element (and arithmetic among values of one type), or is a `boolean` built from comparisons with `and`, `or` and `not`. A `List[boolean]` element occupies 8 bytes.

**Status: the `.silica` sources and `.scout` files were written ahead of the compiler form (unbuilt); the expected output of each is derived by reasoning (the generator that wrote them computed each expected element from the kernel), and the `.ascomp` goldens do not exist yet.** Copy them from a real run of each target once the form builds (`rebuild_refresh_verify.sh` / `update_goldens.sh`).

| Group | Trials |
| --- | --- |
| same width | `int32→float32`, `int32→uint32`, `float32→int32`, `int64→float64`, `float64→int64`, `uint64→int64`, `int16→uint16`, `int8→uint8`, `int64→boolean`, `float64→boolean`, `uint64→boolean`, `uint32→int32` with an unsigned comparison, a kernel with seven distinct constants in a nested case, a binding plus a call of a visible module function, and `fast_map[int32, int32, S]` against `fast_map[int32, S]` |
| wider result | factor 2: `int32→int64`, `int32→float64`, `float32→float64`, `int16→int32`, `int8→int16`, `int32→boolean`, `float32→boolean`; factor 4: `int16→int64`, `int8→int32`, `int16→boolean`; factor 8: `int8→int64`, `int8→boolean`, `uint8→float64` |
| narrower result | factor 2: `int64→int32`, `float64→float32`, `int32→int16`, `int16→int8`; factor 4: `int64→int16`, `float64→int16`, `int32→int8`; factor 8: `int64→int8`, `float64→uint8` |
| shapes | a float64 comparison in the body over an int32 element, a boolean mixing a comparison arm and a constant arm, the source made by `fast_filter` (same width, wider by 4, narrower by 2), two composition trials (wider `int32→int64`, narrower `int64→int32`: returned from a function, `prepend`, `.head`/`.tail`, `remove_head`, `filter`, `fast_filter`, `fast_reduce`, a second typed `fast_map`) and a float parameter live across the call |

Each program checks, for every length in the set L, the length (and `is_nil` for 0) and every element with `list_at`: L is 0, 1, one chunk of `T` (16 / sizeof(T) elements), one chunk plus one, and 37; the factor-8 pairs use 1, 15, 16, 17 and 37. The source is built with `prepend` in helper functions of six elements; the check is split into functions of eight elements. The exit status is `0` on success.

Not covered here: keeping a typed result in actor state or sending it in a message (the existing `fast_map` suites have no actor trial to copy), and a typed result on the ESP32-S3: its same-width integer pairs are in `../list_fast_map_typed_narrow_addition`; the other pairs are rejected there with E2220 (`../error_enforcement_addition/fast_map_unsupported_target_trial`). The compile-failure trials are in `../error_enforcement_addition/list_fast_map_typed_errors_trial`.

The `TRIAL_TARGETS` file (`host x86_64-pc_uefi`) makes ESP32-S3 and STM32 runs skip the suite: a rejected unit aborts the batch of a suite.

Run: `make integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>` in this directory.
