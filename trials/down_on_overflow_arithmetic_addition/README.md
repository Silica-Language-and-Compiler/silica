# down_on_overflow_arithmetic_addition

Trials of the down-on-overflow arithmetic built-ins (spec §7.3.3): for each of int8, int16, int32, int64, uint8, uint16, uint32, uint64,
`down_on_overflow_add_T`, `down_on_overflow_subtract_T`, `down_on_overflow_multiply_T` and, for the signed types only,
`down_on_overflow_negate_T`. Each returns the exact result when it fits `T`; otherwise the running actor ends with the reason
`(:explicit, :arithmetic_overflow)` (failure report `reason_tag` 4), which its supervisor, the FailureReporter and the report sink see and
which a supervisor can answer with a restart. In `main`, outside an actor, the process aborts with `[silica] abort: arithmetic overflow at
0x<pc>` and exit status 71. They need no effect.

| Trials | What they show |
| --- | --- |
| `no_overflow_<T>` (8) | every operation of the type, with results that fit: the exact value is returned, including the exact results at the largest and smallest values |
| `overflow_*_ends_actor` (8) | a supervised worker overflows: its failure report shows `(:explicit, :arithmetic_overflow)`, the supervisor restarts it, and it answers again with its initial state (shape of `region_hazards_open_addition/list_index_ends_actor`) |
| `overflow_*_in_main_aborts` (2) | the overflow in `main`: the abort line and exit status 71 |

The trials with failure reports or an abort line carry a `.scout.multiset` marker (`unordered`): reports are printed asynchronously, and the
abort address is folded to `<PTR>`.

Status: written from the specification, not yet verified by running on this branch; no `.ascomp` goldens exist yet. The `.scout` files are
derived by reasoning. The report test looks for the text `(:explicit, :arithmetic_overflow)` in the report's `reason:` line (format of
`failure_reason_line_addition`). Neither this suite nor `saturating_arithmetic_addition` has a skip entry for any board: the supervised
trials follow the board-capable supervisor trials of `supervisors_addition`; if a board run shows otherwise, add skip lines to
`trials/targets/<target>.skip`.
