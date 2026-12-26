# fast_map_unsupported_target_trial

Compile-failure trials for `fast_map` on the raw targets `ESP32-S3_raw` and `STM32-L476RG_raw`, whose compilers reject these programs with E2220 ("the prim 'fast_map' cannot be compiled for <target>: ... use map") before emitting anything, each for its own reason. The STM32 Nucleo has no vector unit. (`x86_64-pc_uefi` lowers `fast_map` like `linux_x86_64`, so it has no rejection trial here.) The ESP32-S3 lowers `fast_map` for 8-, 16- and 32-bit integer element types but rejects the first four programs (64-bit elements, float elements, a multiplication over 32-bit elements) and, for the typed form `fast_map[T, U, S]`, every pair that is not a same-width integer pair (the last four programs). The three hosted targets compile these programs, so the directory's `TRIAL_TARGETS` names only the raw targets and the parent `error_enforcement_addition` run skips it elsewhere.

| Trial | Program |
| --- | --- |
| `fast_map_unsupported_target_int64_literal` | `fast_map` with a function literal on `List[int64, mem(normal)]` |
| `fast_map_unsupported_target_int32_named_function` | `fast_map` with a named function of the module on `List[int32, mem(normal)]` |
| `fast_map_unsupported_target_float64` | `fast_map` on `List[float64, mem(normal)]` |
| `fast_map_unsupported_target_with_map` | uses both `map` and `fast_map`; rejected for the `fast_map` |
| `fast_map_unsupported_target_typed_int32_to_int64` | typed `fast_map[int32, int64, S]` (a wider result) |
| `fast_map_unsupported_target_typed_int32_to_float32` | typed `fast_map[int32, float32, S]` (a float result of the same width) |
| `fast_map_unsupported_target_typed_int32_to_boolean` | typed `fast_map[int32, boolean, S]` |
| `fast_map_unsupported_target_typed_int64_to_boolean` | typed `fast_map[int64, boolean, S]` |

Each golden is `<stem>.<target>.golden_fail` (the harness takes `$(GOLDEN_FAIL_EXT)` from the compiler's file name, `silica-compiler-<target>`). Each golden is the compiler's own output for that target, copied from the `.cur_fail` of a real run; after a change to a message, re-derive it the same way.

The board driver skips `*_trial` directories, so the compile check is run on any host with the cross compiler:

    make -C trials/error_enforcement_addition/fast_map_unsupported_target_trial integrate SILICA_COMPILER=<path>/silica-compiler-<target> SILICA_NORMAL_COMPILER=<path>/silica-compiler-<target>

**Golden status of the four `fast_map_unsupported_target_typed_*` programs: GUESSES.** Their `ESP32-S3_raw` and `STM32-L476RG_raw` goldens were derived from the `int64_literal` ones before the typed form was built (the ESP32 reason is `ESP32-S3: fast_map from <T> elements to <U> elements: this chip's vector instructions work on 8-, 16- and 32-bit integers only, and on this chip the result's element type must be an integer type as wide as the source's: use map, ...`; whether an `int64` source reports this or the 64-bit reason is not known). Re-derive them from a real run. The UEFI target lowers `fast_map`, so there are no UEFI goldens.
