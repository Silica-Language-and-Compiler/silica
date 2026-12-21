# formal_verification_regions_errors_addition

Compile-failure trials for §6 rules the compiler enforces (Stage 1 of `formal_verification_plan.md`). Already covered elsewhere: E2311 by `error_enforcement_addition/lifetime_conflict_at_call`, E2302 by `error_enforcement_addition/write_ref_young_into_older_cell_e2302`, E2301 by `error_enforcement_addition/region_use_after_move_trial`, E2300 case (a) by `error_enforcement_addition/ffi_addition/error_app_sidecar_metadata/dangerous_frame_buf_to_retaining_wrapper`. Each `.golden_fail` is the compiler's real output (Mac, 2026-12-21).

| Trial | Rule | Expected |
| --- | --- | --- |
| `region_return_ref_without_region_e2100` | §6 scope exit, Phase A: a returned ref needs its region (E2100; whether it still fires is not confirmed) | compile failure |
| `region_use_after_move_in_case_arm_e2301` | region checker: a move in a case arm makes the name moved after the case (E2301) | compile failure |
