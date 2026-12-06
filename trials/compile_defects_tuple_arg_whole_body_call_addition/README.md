# compile_defects_tuple_arg_whole_body_call_addition

Valid programs whose values the hosted emitters compute wrongly (found 2026-12-04). A function whose whole body is
one call, with a tuple-typed argument and arguments that permute or reuse the caller's own parameters, built its
arguments in place in X0.. and overwrote parameters before reading them. Each trial has one shape and a
mathematically correct `.scout`; the header of each `.silica` has the arithmetic and the value the compiler printed
before the fix. None of these stops the compile, so the suite shares one directory.

- Defect shapes (14, wrong today): `whole_body_call_*` without the `_guard` suffix.
- Guards (7, right today, must stay right): the `*_guard` trials (a two-tuple swap, a repeated tuple, a bound call,
  two self tail loops, a record swap, an int/float mix).
- `whole_body_call_in_behaviour_passes_tuple_state_first` also compiles with two W2300 warnings (state release not
  proven); those are expected.
- Today two trials print no value: `..._moves_tuple_param_to_first_place` and `..._in_behaviour_passes_tuple_state_first`
  fault (exit 70). Two print an address-dependent number that differs per run.
- No `.ascomp` goldens yet: the compiler with the fix has not been built.
