# list_fast_filter_addition

Passing trials for the list builtin `fast_filter` (spec §5.6.5): `list_fast_filter_*`. Each trial has a `.scout` (expected program output); the `.ascomp` assembly goldens are not written yet (they are produced from the first real compiler output).

These trials live in their own suite because `fast_filter` exists on the hosted targets (`apple_silicon_mac`, `linux_aarch64`, `linux_x86_64`) and on `x86_64-pc_uefi` (lowered like `linux_x86_64`). `STM32-L476RG_raw` rejects it with E2220, `ESP32-S3_raw` rejects 64-bit and float elements with E2220, and a rejected unit aborts the batch of a suite, so the `TRIAL_TARGETS` file here (`host x86_64-pc_uefi`) makes ESP32-S3 and STM32 runs skip the suite. The 8-, 16- and 32-bit integer cases for `ESP32-S3_raw` are in `../list_fast_filter_narrow_addition`. The trials of `filter` are `list_filter_*` in `../list_addition`; the compile-failure trials are in `../error_enforcement_addition/list_fast_filter_errors_trial`.

The predicates avoid `/` and `%` (integer division and remainder are not lane-pure, E4059).

Run: `make integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>` in this directory.
