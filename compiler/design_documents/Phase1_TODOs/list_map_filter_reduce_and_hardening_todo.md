# List Map / Filter / Reduce and Hardening TODO

This TODO tracks the remaining list implementation work for `silica-compiler` after the completed representation, literal, and list-pattern work described in [list_implementation_design.md](../list_implementation_design.md).

It applies only to `silica-compiler` and `compiler/trials/list_addition/`. It does not schedule work on `silica-bootstrap-compiler` or `AArch64/Apple_Silicon/experiments/`.

## Implementation status (2026-10-16)

- TODO 1 (`map`, `filter`, `reduce`): there are two map builtins. `map[T, U, S](xs, f)` (and `map[T, S](xs, f)` with `U = T`) applies any function value to one element at a time on every target; it is a token-level expansion before parsing (`parser/list_map_expand.silica`, hooked from `parser/parser_runner.silica`) and is verified by its trials; trials `trials/list_addition/list_map_*` and `trials/error_enforcement_addition/list_map_errors_trial/` (rules in `silica-specification.md` §5.6.5). `fast_map` is done on macOS Apple Silicon and Linux AArch64 with NEON and on Linux x86-64 with SSE2: `fast_map[T, S](xs, f)` with `f: fn(T) -> T`, element types the integer types, `float32` and `float64` (E2022), a visible lane-pure function (E4059), the result element type equal to the source element type, trials `trials/list_fast_map_addition/list_fast_map_*` and `trials/error_enforcement_addition/list_fast_map_errors_trial/` (rules in `silica-specification.md` §5.6.4, mechanism in `list_implementation_design.md`). `fast_map` is also lowered on x86_64-pc_uefi (SSE2) and on ESP32-S3_raw (8-, 16- and 32-bit integers); STM32-L476RG_raw (no vector unit) and the ESP32-S3 cases its vector instructions cannot do are rejected with E2220 before any assembly is written (`trials/error_enforcement_addition/fast_map_unsupported_target_trial`). `filter` (one element at a time, every target) and `fast_filter` (vector unit, the targets of `fast_map`) are done, with trials `trials/list_addition/list_filter_*`, `trials/list_fast_filter_addition`, `trials/list_fast_filter_narrow_addition` and the two compile-failure trials `list_fast_filter_errors_trial` and `fast_filter_unsupported_target_trial` in `trials/error_enforcement_addition` (rules in `silica-specification.md` §5.6.6). `reduce[T, A, S](xs, init, f)` and `reduce[T, S](xs, init, f)` (any function `fn(A, T) -> A`, first element first, every target, expanded in `parser/list_map_expand.silica`) and `fast_reduce[T, S](xs, init, f)` (integer elements, one order-independent operation, vector unit) are done, with trials `trials/list_addition/list_reduce_*`, `trials/list_fast_reduce_addition`, `trials/list_fast_reduce_narrow_addition`, `trials/error_enforcement_addition/list_reduce_errors_trial`, `list_fast_reduce_errors_trial` and `fast_reduce_unsupported_target_trial` (rules in `silica-specification.md` §5.6.7). List iteration is by `case` on `.is_nil` / `.head` / `.tail`, by `list_at[T, S](xs, i)`, and by the fold-style functions in `stdlib/data_structures`.
- TODO 2 (non-primitive elements): partly done. Record and tuple elements are exercised by `list_of_record_sum_elements`, `list_of_tuple_literals`, `list_of_tuple_literals_length`, `list_at_record_elem` and `list_record_actor_ref_nested_case_repro`, and elements are stored boxed (one pointer per cell) since the uniform boxed record layout. Element shapes: accepted are numbers, `boolean`, atoms, `string`, records, tuples, sums, function values and lists (a nested list needs its memory space); rejected are `buf_view` (E2324), an unbound `rec` (E2010), a nested list without its space (E2015), an unresolved `Collectable` (E2016) and `discard` or an effect as the element (E2023). The E2023 rejections are `trials/error_enforcement_addition/list_element_errors_trial/` (goldens still to be re-derived from real output); the new accepted shapes are `list_of_function_values`, `list_map_function_value_elements`, `list_of_actor_refs`, `list_of_float16`, `list_of_char` and `list_of_unit` in `trials/list_addition`, and `list_of_untagged_tuple_sum` in `trials/list_untagged_tuple_sum_element_addition` (kept apart because it may fault or be rejected). The list-space mismatch diagnostic is `E3011`.
- TODO 3 (spec alignment audit): not done as a closing audit; the implementation differences are recorded in the implementation status of [list_implementation_design.md](../list_implementation_design.md). The "temporary SIR list nodes" no longer exist (lists lower to `list_*` prims).

Paths in this file: `silica-compiler` means the compiler tree (`compiler/`), trials are under `trials/list_addition/`.

## Current Implemented Baseline

The source already contains the core list surface and lowering for:

- `empty`
- `prepend`
- `head`
- `remove_head`
- `length`
- list literals
- list case patterns with `[]`, cons, and `_`
- multi-chunk scalar list trials
- at least one inline-record list trial

This file therefore tracks only the remaining work.

## TODO 1 — Materialized `map`, `filter`, and `reduce`

**Goal:** implement materialized `map`, `filter`, and `reduce` over `List[T, S]` for at least one scalar element type, with correct memory-space behavior and no user-facing view types.

**Tasks**

1. Add compiler-known primitives or lowered loops for `map`, `filter`, and `reduce`.
2. Allocate new result lists or values according to `list_implementation_design.md` §2 and §7.
3. Ensure `sequence proc[mem(S)]` checking aligns the operation with the list memory space.
4. Document that chained `map` / `filter` may allocate intermediate lists unless a later optimizer fuses them.

**Trials**

Add `trials/list_addition/` cases for small finite inputs:

- `map` over a scalar list
- `filter` over a scalar list
- `reduce` over a scalar list
- empty `map`
- empty `filter`
- empty `reduce` behavior, either accepted with a specified identity/initial value or rejected with a golden diagnostic if the surface requires one

**Exit:** trials pass and behavior matches immutable functional semantics.

## TODO 2 — Collectable and Non-Primitive Element Hardening

**Goal:** finish and verify non-primitive element behavior for lists, including Collectable checks and region authority constraints.

**Current status:** the compiler has meaningful support for inline records and tuples in list chunks, and `trials/list_addition/list_record_actor_ref_nested_case_repro.silica` covers a record element shape. Accepted element shapes: numbers, `boolean`, atoms, `string`, records, tuples, sums, function values, lists. Rejected: `buf_view` (E2324), unbound `rec` (E2010), a nested list without its space (E2015), an unresolved `Collectable` (E2016), `discard` or an effect as the element (E2023); the E2023 trials are in `trials/error_enforcement_addition/list_element_errors_trial/`. This TODO remains open until the behavior is intentionally covered rather than only incidentally supported.

**Tasks**

1. Add explicit trials for tuple elements and record elements.
2. Add negative trials for non-Collectable or unsupported element shapes if any remain possible.
3. Verify that list chunks never expose invalid pointers without the owning list/region authority.
4. Confirm that list operations preserve the `List[T, S]` memory-space contract for non-scalar elements.

**Exit:** positive and negative trials demonstrate the intended Collectable and region-authority behavior.

## TODO 3 — Final Spec Alignment and Regression Cleanup

**Goal:** close remaining divergence between the implementation, [list_implementation_design.md](../list_implementation_design.md), and [silica-specification.md](../silica-specification.md).

**Tasks**

1. Audit the implementation against `list_implementation_design.md` §9, especially primary cursor behavior in `case` and the scope of secondary cursors.
2. Update diagnostics for list edge cases so errors point to the list-specific rule being violated.
3. Remove or document any temporary SIR list nodes introduced during staging.
4. Keep the open SIMD chunk-width work in [list_chunk_vector_alignment_todo.md](../list_chunk_vector_alignment_todo.md) separate unless it becomes required for correctness.

**Exit:** no undocumented divergence remains for the completed list feature set.

## Milestone Summary

| Milestone | Deliverable |
|-----------|-------------|
| M1 | `map` / `filter` / `reduce` implementation and trials |
| M2 | explicit non-primitive and Collectable trials |
| M3 | final spec-alignment audit and diagnostic cleanup |

## Document History

| Version | Summary |
|---------|---------|
| 2.0 | Moved into `Phase1_TODOs`; removed completed representation, literal, and pattern phases; retitled around the remaining list work. |
