# formal_verification_state_release_addition

Run trial for the state release proof of `silica-specification.md` §15.1.1.2 (Stage 1 of `formal_verification_plan.md`). The rejections are already covered by `error_enforcement_addition`: E2321 `strict_state_release_e2321`, E4037 `dangerous_retained_buf_fallback_behaviour_rejected`, E4039 `dangerous_retained_buf_compact_state_rejected`, and W2300 by the 31 goldens that carry it.

| Trial | Rule | Expected |
| --- | --- | --- |
| `state_release_strict_proven_counter` | a proven behaviour is accepted under `strict state_release;` (no E2321, no W2300) | prints 13, then 0 |
