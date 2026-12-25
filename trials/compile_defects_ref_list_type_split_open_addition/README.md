# compile_defects_ref_list_type_split_open_addition (INTEGRATE_PENDING)

Failing-before trials for one front-end defect: the type `ref(L, normal, List[int64, mem(normal)])` is split at the comma
inside the brackets of `List[...]`, so legal programs are rejected with E2010 (`ref(R, Space, T) requires 3 parameters`) or
E2003 (`type mismatch: l is List [ int64 , mem ( normal ) ], expected List [ int64`). Each `.scout` states the CORRECT
behaviour (the program compiles and prints a value), so the trials fail with today's compiler. `INTEGRATE_PENDING`
keeps the directory out of tree-wide runs (`SKIPPED (INTEGRATE_PENDING)`); a run that names the suite
(`TRIAL_SUITES=compile_defects_ref_list_type_split_open_addition`) does run it. Run it by hand, from `trials/`:

```
make -C compile_defects_ref_list_type_split_open_addition integrate TRIAL_TARGET=host SILICA_COMPILER=<compiler> SILICA_NORMAL_COMPILER=<compiler>
```

**The `.scout` values are derived by reasoning and are unconfirmed**: the programs cannot compile today, so none has ever
run. Each prints the length (2) and sum (30) of the list `[20, 10]` read back through the cell, or (the big list) the sum
12502500 of 5000..1; each `.scout` ends with the exit status `0`, which the harness appends as the last line.

"Today" is the Mac build of branch write-ref-young-escape, 2026-12-24.

| trial | defect | today | what fixes it |
|---|---|---|---|
| `ref_to_list_as_param_type` | the type as a function parameter type | **fails**: compile error E2010 `ref(R, Space, T) requires 3 parameters` at the parameter (line 13, column 8) | cause not investigated |
| `ref_to_list_in_tuple_pattern` | the type in a tuple pattern / pair parameter type | **fails**: compile error E2003 `type mismatch: l is List [ int64 , mem ( normal ) ], expected List [ int64` (line 17, column 36) | cause not investigated |
| `ref_to_list_as_binding` | the type as the declared type of a binding in `main` | **fails**: compile error E2010 at the binding (line 31, column 9) | cause not investigated |
| `ref_to_list_log_chunks_big_list` | the pair form in a larger actor program (write log with a copy bigger than the caller's 16 KB stack chunk) | **fails**: compile error E2003 at line 56, column 36 | cause not investigated |

The work brief said the type "works as a binding in `main`". On this build it does not: the same binding is rejected (E2010),
as `ref_to_list_as_binding` records. The compiler reports only the first rejection in a unit, so the parameter and pattern
trials do not by themselves show that those sites are rejected independently of the binding in their own `main`.

`ref_to_list_log_chunks_big_list` is the reduced-from program `write_ref_log_chunks_big_list` (found-defects directory).
Its expected output (12502500, then 0) is stated in its own header and `.scout`; the header sentence that was garbled is
repaired. It also exercises the write log, so after the type defect is fixed it can still fail for a different reason.

Why all four are in one directory: the suite's integrate recipe compiles through `compile_isolating.sh`, which takes a unit
the compiler rejects out of the batch, records it, and compiles the rest; each rejected unit is reported as that trial's own
failure and does not hide the others. (The older note "a rejected unit aborts the whole suite's batch" holds for the plain
`make` path, and it is why the E2313/E2314 trials live apart; they also use `.golden_fail`, which is wrong here: these
programs must compile and run.) Observed 2026-12-24: four rejected units in this suite gave four separate failure lines.

No trial has an `.ascomp`. When the defect is fixed, run the trials, check the outputs against the derived `.scout` values,
correct any that were wrong, record the goldens, and move the trials to a gated suite.
