# formal_verification_regions_errors_addition

Compile-failure trials for §6 rules the compiler enforces (Stages 1 and 2 of `formal_verification_plan.md`). Already covered elsewhere: E2311 by `error_enforcement_addition/lifetime_conflict_at_call`, E2302 by `error_enforcement_addition/write_ref_young_into_older_cell_e2302`, E2301 by `error_enforcement_addition/region_use_after_move_trial`, E2300 case (a) by `error_enforcement_addition/ffi_addition/error_app_sidecar_metadata/dangerous_frame_buf_to_retaining_wrapper`. Each `.golden_fail` is the compiler's real output. The Stage 2 trials and the two moved ones are listed with their expected code; their `.golden_fail` files are written from the first real run.

| Trial | Rule | Expected |
| --- | --- | --- |
| `region_return_ref_without_region_e2100` | §6 scope exit, Phase A: a returned ref needs its region (E2100; whether it still fires is not confirmed) | compile failure |
| `region_use_after_move_in_case_arm_e2301` | region checker: a move in a case arm makes the name moved after the case (E2301) | compile failure |
| `region_param_beside_ref_e2319` | Stage 2: a ref passed as an argument travels with its region in the same parameter value; a separate region parameter is not enough (E2319) | compile failure E2319 |
| `region_sent_ref_without_region_e2320` | Stage 2: the same rule for a message sent to an actor (E2320) | compile failure E2320 |
| `device_region_window_used_after_send_e2242` | Stage 2, strict `region_check;`: a device_window is not used or moved again after it is sent (E2242) | compile failure E2242 |
| `ref_in_record_outlives_region` | §6 reference usage and hazard H8: a record result holding a ref without its region (moved from the open suite, now enforced) | compile failure E2100 |
| `ref_param_returned_without_region_param` | §12.1.4 callee-side rule: a bare ref parameter returned (moved from the open suite, now enforced) | compile failure E2100 |
| `region_alloc_space_mismatch` | §6 region allocation (A9): `alloc_region(atomic)` bound to `region(L1, normal)` | compile failure E2010 (code unchanged by Stage 3; empty placeholder golden) |

Stage 3 changed the texts and the section of four of the trials above (E2100 one text, E2301/E2242 in the rule-name format) and gave the FFI taint rule E2104; E2100 is the region return rule only.
