# native_emitter_islands_addition

Trials of the native Thumb-2 emitter's slice 5a (native board emitter; design: compiler/design_documents/ports/native_board_emitter.md): runtime-call islands for strings and lists, 64-bit
arithmetic and shifts, buffers with a run-time count, unit values (a case or call whose result nobody reads), handle words
(`actor_ref_bits`, `atom_bits`) and the order in which the operands of a two-operand operation are evaluated.
Design record: `compiler/design_documents/ports/native_board_emitter.md`. The suite runs on the STM32 Nucleo only (its
`TRIAL_TARGETS`; `targets/ESP32-S3_raw.skip` skips it on the ESP32-S3 boards); outputs are compared with the `.scout` goldens
through `compare_scout_normalized.sh`. There are no `.ascomp` goldens. Every trial also runs on the Mac host, where the goldens
are meant to hold too. Each trial is one construct and prints one `println` per output line (hosted stdout and stderr interleave
otherwise). A trial whose `main` returns normally ends its golden with the exit status, 0.

Run: `make -C native_emitter_islands_addition integrate`, or `make integrate TRIAL_SUITES=native_emitter_islands_addition TRIAL_TARGET=STM32-L476RG_raw` from `trials/`.

## Trials

1. `println_stderr_string_param`: `println_stderr` of a string parameter in a behaviour with arithmetic, `length_bytes` and a case (a reporter-shaped behaviour).
2. `print_atom_and_char`: `print_atom` of a variable, a parameter and a constant; `print_char` of a literal, a variable and a parameter.
3. `string_contains_starts_with_case`: `contains` and `starts_with` of two parameters, results as case scrutinees.
4. `substring_computed_bounds`: `substring` with a computed start and end.
5. `concat_call_and_constant_returned`: `concat` of a call result and a constant, returned from a function.
6. `string_equal_and_less`: string `==` and `<` on parameters, as case scrutinee and as value.
7. `length_bytes_arithmetic`: `length_bytes` in arithmetic.
8. `list_recursive_param_and_result`: `empty`, `prepend`, `head`, `tail`, `is_nil`, `length` in one recursive function with a List parameter and result.
9. `record_with_list_field`: a record with a List field, built, read and matched.
10. `int64_div_mod_runtime`: `/` and `%` with run-time operands, negative ones included. `int64_divide_by_zero_main`: division by a run-time zero in `main` (`badarith`, status 1).
11. `int64_shift_rotate_runtime`: `shl`, `shr`, `rotl`, `rotr` of a uint64 and `sar` of an int64 by a run-time amount.
12. `alloc_buf_runtime_count`: `alloc_buf` with a run-time count, then reads and writes. `alloc_buf_runtime_count_bounds_fails`: the bounds failure (abort, status 71).
13. `unit_effects_case_and_function`: a function called for its effect and a case of type unit whose arms are a `write_buf`, a `cast` and a print.
14. `operand_live_across_user_call`: a string or list operation whose operand is a user call, with another value live across it.
15. `string_rotate_tail_loop`: `concat(substring, substring)` inside a self-tail-call loop.
16. `operand_order_right_first`: two-operand operations whose operands are calls that print; inside main, concat runs its right operand first and + - == run the left first (measured).
17. `handle_bits_actor_ref_and_atom`: `actor_ref_bits`, `actor_ref_of_word` and `atom_bits`, observed through comparisons.
18. Operand-order family `operand_order_<context>_<operation>`, one operation per trial, every operand a call that prints its own line.
    Operations: `add_int64`, `add_int32`, `lt`, `eq` (int64), `div`, `concat`, `string_eq`. Contexts: `fn_` (the operation is the whole
    function body; right operand first, measured on the Mac host), `binding_` (after a named binding `k: T <- p;` in the body; left first,
    measured), `discard_` (value of a `_: T <- ...` binding; right first, measured) and `arm_` (body of an `n: T ->` case arm; left
    first, measured). `fn_case_right`, `fn_case_left` and `fn_case_block_right` put a case (or a block arm) that prints in one
    operand (right first expected; `fn_case_block_right` measured). The int32 variants were measured as far as they compile; the
    int32 discard form is the open defect in `../compile_defects_discard_int32_binding_addition`. `operand_order_call_arguments`:
    `f(a(p), b(q))`, arguments evaluated left to right (spec, inline_fn section). There is no non-short-circuit `and`/`or` in the
    language (`and`/`or` short-circuit), so no trial covers one.

## Notes

- Builtin names used are the real ones: `contains` and `starts_with` (not `string_contains`), `prepend` for cons, `empty` for nil,
  the list fields `.is_nil`, `.head`, `.tail`. `unit` is not a function result type (E2006), so the
  "unit function" of trial 13 answers the atom `write_buf` returns and the caller discards it.
- Operand order (trial 16 and the family of trial 18): the order depends on position and is documented as the implemented rule, as measured
  on the Mac host, in silica-specification.md section 7.8 (Order of Evaluation of Operands). Contexts not yet measured are marked there.
- `int64_divide_by_zero_main` and the string `<` ordering (byte-wise lexicographic) rest on runtime behaviour that the
  specification does not spell out for the hosted targets; see the comments in the two trials.

## Slice 5b additions

19. `case_on_<predicate>_<kind>` with predicate `contains`, `starts_with`, `ends_with` and kind `bool`, `string`, `int`: a `case <predicate>(word, "ica") of { true -> ..; false -> .. }` whose arms are a boolean, a string or an int64, in three positions (whole function body, under a binding, inside a behaviour's reply tuple).
20. `const_2_pow_62`: the 19-digit constant 4611686018427387904 returned, printed, compared and used in arithmetic.

## Slice 5d additions

21. `print_statement_call_wide`: bare `print_int64(big());` (4294967296 + 7) and `print_boolean(yes());` inside a `trial_support_atom@run` lambda.
22. `print_statement_call_in_int_main`: the same two statements directly in `fn main() -> int64`.
