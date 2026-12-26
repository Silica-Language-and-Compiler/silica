# direct_vector_errors_trial

Compile-failure trials for the type rules of the direct vector functions (`compiler/design_documents/direct_vector_functions_design.md` §4, §9; specification §4.7, §21.2). The type checker raises these errors before the target check, so every compiler rejects these programs the same way and the goldens are plain `<stem>.golden_fail` (no `TRIAL_TARGETS` file, like `list_map_errors_trial`; a hosted run of any host compares the plain golden, a cross compiler named `silica-compiler-<target>` compares it too because no `<stem>.<target>.golden_fail` exists).

**Golden status: the four goldens are apple_silicon_mac compiler output before the rename (the E2005 text is "expects 2 argument(s)"); they stay plain `<stem>.golden_fail` for every compiler. Originally written as guesses:** The programs and the error codes follow the design note; the message texts of E2003 and E2005 are modelled on the `map` goldens (`list_map_errors_trial`), the E2234 texts are the note's, and the positions (line, column, byte offset) were computed from the sources assuming the error is reported at the offending argument (E2003) or at the call name (E2005, E2234). Re-derive each golden from real compiler output after the first build, as `list_map_errors_trial/README.md` does.

**After the `ram_` rename (2026-12-26) every golden in this suite counts as a GUESS again, including those that were real compiler output before it: the function names in the messages and the file-name lines were renamed by hand, and the column and byte offset were recomputed from the renamed source (4 characters more per renamed name earlier on the line, 4 bytes more per renamed name earlier in the file). Re-derive each golden from the next run after the `ram_` rename; the stale `.cur_fail` files were deleted.**


| Trial | Rule | Expected |
| --- | --- | --- |
| `e2003_wrong_lane_type_operand` | a `neon_int16x8` given to `neon_ram_add_int32x4` | E2003 (guess) |
| `e2005_wrong_argument_count` | `neon_ram_add_int32x4` with one operand | E2005 (output before the rename) |
| `e2234_sse2_ram_multiply_int32x4` | SSE2 has no 32-bit multiply | E2234 (guess) |
| `e2234_pie_ram_add_int64x2` | PIE has no 64-bit lanes | E2234 (guess) |

The E2228 and E2229 trials are in `neon_vector_errors_trial`, `sse2_vector_errors_trial` and `pie_vector_errors_trial`, and the E2220 trials in `*_vector_unsupported_target_trial`: those errors are raised in the pre-emit pass, and which of them comes first on a compiler that lacks the set is not known.
