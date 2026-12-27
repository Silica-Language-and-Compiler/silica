# fast_filter_unsupported_target_trial

Compile-failure trials for `fast_filter` on the raw targets `ESP32-S3_raw` and `STM32-L476RG_raw`, whose compilers reject these two programs with E2220 ("the prim 'fast_filter' cannot be compiled for <target>: ... use filter, which tests one element at a time") before emitting anything, each for its own reason. The STM32 Nucleo has no vector unit. (`x86_64-pc_uefi` lowers `fast_filter` like `linux_x86_64`, so it has no rejection trial here.) The ESP32-S3 lowers `fast_filter` for 8-, 16- and 32-bit integer element types but rejects 64-bit elements and float elements. The three hosted targets compile these programs, so the directory's `TRIAL_TARGETS` names only the raw targets and the parent `error_enforcement_addition` run skips it elsewhere.

| Trial | Program |
| --- | --- |
| `fast_filter_unsupported_target_int64_literal` | `fast_filter` with a function literal on `List[int64, mem(normal)]` |
| `fast_filter_unsupported_target_float64` | `fast_filter` on `List[float64, mem(normal)]` |

Each golden is `<stem>.<target>.golden_fail` (the harness takes `$(GOLDEN_FAIL_EXT)` from the compiler's file name, `silica-compiler-<target>`).

**Golden status: NOT yet confirmed by a real cross-compiler run.** The four goldens were derived from the `fast_map` goldens in `../fast_map_unsupported_target_trial` (`fast_map` replaced by `fast_filter`, the ending replaced by "use filter, which tests one element at a time", offsets recomputed for these sources). Re-derive each from the `.cur_fail` of a real run with the target's cross compiler before trusting it.

The board driver skips `*_trial` directories, so the compile check is run on any host with the cross compiler:

    make -C trials/error_enforcement_addition/fast_filter_unsupported_target_trial integrate SILICA_COMPILER=<path>/silica-compiler-<target> SILICA_NORMAL_COMPILER=<path>/silica-compiler-<target>
