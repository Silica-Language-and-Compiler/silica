# found_defects_open_addition (INTEGRATE_PENDING)

Failing-before trial for a miscompile found while reducing a larger program, plus three guards. The `.scout` of
the failing trial states the correct behaviour, so it fails with today's compiler. The `INTEGRATE_PENDING` file
keeps this directory out of tree-wide runs (`SKIPPED (INTEGRATE_PENDING)`), so the gate stays green while the defect is
open. A run that names the suite (`TRIAL_SUITES=found_defects_open_addition`) does run it. Run it by hand, from `trials/`:

```
make -C found_defects_open_addition integrate TRIAL_TARGET=host SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>
```

"Today" is the Mac build of branch write-ref-young-escape, 2026-12-24 (the published Mac compiler behaves the same for A).

| trial | defect | today | what fixes it |
|---|---|---|---|
| `nested_region_pair_with_ref_returned_unchanged` | A: a function takes and returns, unchanged, `(region(L, normal), (int64, ref?(L, normal, rec)))`; the caller's destructuring of the result reads through a bad pointer | **fails**: compiles, and the run prints `[silica] fault ... in nested_region_pair_with_ref_returned_unchanged_first+0x44  addr=0x0000000000000005`, status 70 (correct: `5`, status 0) | cause not investigated |
| `nested_pair_int64_elements_returned_unchanged` | guard: same shape, int64 elements | passes (`5`, 0) | nothing; it narrows the defect |
| `region_pair_scalar_element_returned_unchanged` | guard: `(region, int64)` pair | passes (`5`, 0) | nothing |
| `fresh_nested_pair_returned` | guard: the same type, built fresh in the function | passes (`5`, 0) | nothing |

The guards are kept because they delimit the defect (all three differ from the failing trial in one respect) and
they would catch a fix that breaks a neighbouring case. They pass today and must keep passing.

Goldens: the run's last line is the exit status, so each `.scout` is the printed value then `0`. No trial has an
`.ascomp`: today's assembly for the failing trial is the defective codegen. When the defect is fixed and the trial passes on
every host, record the `.ascomp` goldens and move the trials to a gated suite.
