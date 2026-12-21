# formal_verification_regions_addition

Run trials for §6 (region lifetime analysis) and `silica-specification.md` §12.1.4 (Stage 1 of `formal_verification_plan.md`). Rejection trials are in `formal_verification_regions_errors_addition` (rules enforced) and `formal_verification_regions_open_errors_addition` (rules not built).

| Trial | Rule | Expected |
| --- | --- | --- |
| `region_calls_instantiate_lifetimes_per_call` | §6 allocation and use; E2311 accepts one lifetime instance per call | prints 12, exit 0 |
| `region_scope_exit_returns_region_with_ref` | §6 scope exit: a ref leaves with its region (§12.1.4 Phase A) | prints 21, exit 0 |
| `region_strict_move_not_reused` | region checker under `strict region_check;`: a moved name is not used again (E2301 not raised) | prints 7, then 0 |
