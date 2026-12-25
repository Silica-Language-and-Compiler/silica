# list_fast_map_addition

Passing trials for the list builtin `fast_map` (spec §20.1.4, `list_implementation_design.md`): `list_fast_map_*`, and `list_map_chained_with_fast_map`, which chains `map` and `fast_map`. Each trial has a `.scout` (expected program output) and an `.ascomp` (expected assembly).

These trials live in their own suite because `fast_map` exists only on the hosted targets (`apple_silicon_mac`, `linux_aarch64`, `linux_x86_64`). The raw targets (`ESP32-S3_raw`, `STM32-L476RG_raw`, `x86_64-pc_uefi`) reject it with E2220, and a rejected unit aborts the batch of a suite, so the `TRIAL_TARGETS` file here (`host`) makes board and UEFI runs skip the suite. The trials of `map` and of the other list builtins are in `../list_addition`; the compile-failure trials of `fast_map` are in `../error_enforcement_addition/list_fast_map_errors_trial`.

Run: `make integrate SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>` in this directory.
