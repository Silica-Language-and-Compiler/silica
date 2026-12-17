# compile_defects_record_field_tuple_pattern_addition

One valid Silica program that today's compiler rejects (see `compile_defects_addition`'s README for
why a compile-time defect gets a directory of its own).

- `record_in_tuple_and_record_in_record_over_sums`: a record field pattern whose sub-pattern is a
  tuple pattern with a binding, `{ tag: (:found, v: int64), n: m }`, inside a tuple pattern and
  inside another record pattern. Spec §3.6.2 (Record Pattern) matches each field `fᵢ: pᵢ` with any
  pattern `pᵢ`. The type checker binds only two kinds of record field sub-pattern, a name and a
  nested record (`case_parse_record_field_subpat` returns pattern kind 2 or 8), and skips any other,
  so `v` is never bound: E2002 `undefined identifier: v`. Found 2026-12-12 while writing
  `native_emitter_patterns_addition`.

Move the trial to `native_emitter_patterns_addition` (or `case_addition`) once the compiler accepts
it and its behaviour matches the golden, then delete this directory.
