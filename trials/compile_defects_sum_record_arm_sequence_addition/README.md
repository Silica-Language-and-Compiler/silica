# compile_defects_sum_record_arm_sequence_addition (INTEGRATE_PENDING)

One valid Silica program that today is rejected at compile time; see `../compile_defects_addition/README.md`
for why such a trial gets a directory of its own.

- `sum_record_arm_sequence`: `show/1` matches the record variant of `(:a, int64) | { x: int64, y: string } | :none`
  with the arm `{ x: wx, y: wy } -> { sequence proc[device_io] ... println(wy) ... end }`. The value is
  built by `mk/1` (a record bound into the sum type, returned). The same arm written as
  `{ x: wx, y: wy } -> show_xy(wx, wy)`, with a helper function holding the sequence, prints `3` and `yy`
  (`transport_addition/transport_etf_list_sum`). Found 2026-11-05 while deriving record variants of a sum
  for transport.
- Today (2026-12-04) both the published compiler and the working-tree compiler reject the source with
  E3001 "Function 'show' uses effect device_io but the effectful code is not inside a sequence block",
  reported at line 7 column 5. The effect checker does not accept a `sequence` block inside a sum-record-variant
  case arm. On 2026-11-05 the source compiled and faulted at run time reading `wy` (`addr=0x1`); that is no
  longer what happens. It remains a pending known defect.

| today (2026-12-04, published and working-tree compilers) | `.scout` (correct behaviour) |
|---|---|
| compile error E3001 at line 7 col 5 | `3yy`, `0` |

`INTEGRATE_PENDING` keeps this directory out of tree-wide runs. Run it by hand:

```
make -C compile_defects_sum_record_arm_sequence_addition integrate TRIAL_TARGET=host SILICA_COMPILER=/Users/yenrab/silica/compiler/build/apple_silicon_mac/silica-compiler   # from trials/
```

When the arm prints `yy`, move the trial to `case_addition` with `.ascomp` goldens and delete this directory.
