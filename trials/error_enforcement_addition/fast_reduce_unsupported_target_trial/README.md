# fast_reduce_unsupported_target_trial

Compile-failure trials for `fast_reduce` on the raw targets `ESP32-S3_raw` and `STM32-L476RG_raw`, whose compilers reject these two programs with E2220 ("the prim 'fast_reduce' cannot be compiled for <target>: ... use reduce") before emitting anything. The STM32 Nucleo has no vector unit. (`x86_64-pc_uefi` lowers `fast_reduce` like `linux_x86_64`, so it has no rejection trial here.) The ESP32-S3 lowers `fast_reduce` for 8-, 16- and 32-bit integer element types but rejects 64-bit elements and a multiplication over 32-bit elements. The three hosted targets compile these programs, so the directory's `TRIAL_TARGETS` names only the raw targets.

| Trial | Program |
| --- | --- |
| `fast_reduce_unsupported_target_int64_literal` | `fast_reduce` with a function literal (sum) on `List[int64, mem(normal)]` |
| `fast_reduce_unsupported_target_int32_multiply` | `fast_reduce` with a named function `acc * x` on `List[int32, mem(normal)]` |

Each golden is `<stem>.<target>.golden_fail` (the harness takes `$(GOLDEN_FAIL_EXT)` from the compiler's file name, `silica-compiler-<target>`).

**Golden status: GUESSES.** All four goldens were written by hand before `fast_reduce` existed in the compiler, modelled on the `fast_map` ones (position of `fn main`, message texts adapted). The real texts end "use reduce, which combines one element at a time"; the four goldens are guesses to be re-derived from the `.cur_fail` of a real run with the cross compiler.

    make -C trials/error_enforcement_addition/fast_reduce_unsupported_target_trial integrate SILICA_COMPILER=<path>/silica-compiler-<target> SILICA_NORMAL_COMPILER=<path>/silica-compiler-<target>
