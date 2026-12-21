# formal_verification_regions_open_errors_addition

Compile-failure trials for §6 rules that are stated but not built (Stage 1 of `formal_verification_plan.md`; built in Stage 2/3). The suite runs in tree runs and CI and its trials fail as expected: each is accepted by today's compiler, so it fails until its rule exists. Each `.golden_fail` is written from real output once its rule is built.

| Trial | Rule | Expected |
| --- | --- | --- |
| `ref_in_record_outlives_region` | §6 reference usage (Phase B) and hazard H8: a ref inside a record outlives its region | compile failure once built; accepted today |
| `ref_param_returned_without_region_param` | §12.1.4 Phase C callee-side rule: a `ref(L)` parameter without a `region(L)` parameter is returned | compile failure once built; accepted today |
