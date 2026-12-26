# formal_verification_regions_addition

Run trials for §6 (region lifetime analysis) and `silica-specification.md` §12.1.4 (Stages 1 and 2 of `formal_verification_plan.md`). Rejection trials are in `formal_verification_regions_errors_addition` (rules enforced) (rules enforced); `formal_verification_regions_open_errors_addition` holds rules not built (currently empty).

| Trial | Rule | Expected |
| --- | --- | --- |
| `region_calls_instantiate_lifetimes_per_call` | §6 allocation and use; E2311 accepts one lifetime instance per call | prints 12, exit 0 |
| `region_scope_exit_returns_region_with_ref` | §6 scope exit: a ref leaves with its region (§12.1.4 Phase A) | prints 21, exit 0 |
| `region_strict_move_not_reused` | region checker under `strict region_check;`: a moved name is not used again (E2301 not raised) | prints 7, then 0 |
| `region_pair_param_accepted` | Stage 2 (E2319 accepted form): region and ref passed as one tuple parameter | 42 (exit status) |
| `region_sent_pair_accepted` | Stage 2 (E2320 accepted form): region and ref sent in one tuple message | prints 5, then 0 |
| `region_return_record_with_region_accepted` | Stage 2 (E2100 accepted form): a record holding region and ref returned and passed back | 5 (exit status) |
| `region_pair_literal_argument_shapes` | regression: tuple literal, record literal and nested tuple literal passed to paired parameters | 27 (exit status) |
| `region_case_argument_beside_pair` | regression: a case as the last call argument beside a (region, buf) pair keeps the earlier argument registers | 3 (exit status) |
| `region_named_length_buf_in_pair` | regression: a buf with a named length inside a (region, buf) pair keeps its length name and check | 13 (exit status) |
| `region_spawn_pair_initial_state` | regression: a (region, ref) tuple literal as a spawn's initial state (E2320 accepted form) | prints 9, then 0 |
