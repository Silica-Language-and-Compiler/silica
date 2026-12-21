# Silica Formal Verification Specification

**Status:** Initial document. Extends to cover recursive tuple types. Implementation status below.

**Related:** [recursive_tuple_specification.md](recursive_tuple_specification.md); plan for the formal verification addition: [formal_verification_plan.md](formal_verification_plan.md); guide to writing code with proofs: [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md)

---

## Implementation status (2026-10-16)

This document states proof-side rules; the compiler contains no mechanized proof checker or proof-term output. What the compiler implements of the judgments it names:

- Section 2.4: the 8-parameter limit is enforced at parse time as `E1070 FunctionTooManyParameters` for every target, not only AArch64 (the parser does not look at the emit target).
- Sections 5.1 to 5.4: `rec`, `ref?` and the occurs-checked structural equality are implemented in `src/type_checker/type_checker_recursive_tuples.silica` (see [recursive_tuple_specification.md](recursive_tuple_specification.md)).
- Section 6: region lifetime analysis is partly implemented in the type checker (`type_checker_memory_regions.silica`) and the scope rules of `silica-specification.md` section 12.1.4; the remaining gaps are tracked in [region_memory_safety_design.md](region_memory_safety_design.md) and `Phase1_TODOs/region_memory_safety_todo.md`. Not verified here: whether every extended-judgment rule in section 6 is enforced. **Status 2026-11-18 (Lee): the Phase B and Phase C text of specification §12.1.4 is superseded by the per-call lifetime check (E2311) and the region checker; the reference-use rule of Phase B and the callee-side rule of Phase C are not built.**

---

## Rule audit (Stage 1, 2026-12-21)

Stage 1 of [formal_verification_plan.md](formal_verification_plan.md): each rule of sections 2.4, 4, 5 and 6 and the state release proof of `silica-specification.md` §15.1.1.2, the code that enforces it, and the trials that cover it. Paths are under `compiler/src`. Trial paths are under `trials/`. Statuses: *covered* = enforced and a trial covers it; *enforced, not covered* = enforced but no trial rejected the breaking case, so Stage 1 adds one; *not enforced*; *superseded*. Anything marked "not confirmed" was read from the source and a trial name, not from a run. The new trials have no goldens yet (error goldens are derived from real output); see the suites named in the last column.

| # | Rule | Enforced by (file@function) | Error code | Trials | Status |
| --- | --- | --- | --- | --- | --- |
| A1 | §2.4 at most 8 parameters | `parser/constraint_extract_validate.silica@validate_max_params` | E1070 | `error_enforcement_addition/fn_nine_params`, `fn_ten_params`, `fn_hundred_params` and `train_functions_params8_*` (57 goldens); accepted at the limit: `functions_addition/fn_eight_params` | covered |
| A2 | §4.1 product introduction (a literal has the tuple of its element types) | `type_checker/expressions/type_checker_expressions_tuples.silica@check_tuple_literal_inline` (sum targets: `check_tuple_literal_against_sum`) | E2005, E2003 (the code for an element type or arity mismatch is not confirmed) | accepted: `tuples_addition`, `functions_addition/fn_tuple_*`, new `formal_verification_products_addition` (2); rejected: new `formal_verification_products_errors_addition/product_intro_element_type_mismatch`, `product_intro_arity_mismatch` | enforced, not covered |
| A3 | §4.1 product elimination (πᵢ(e) : Tᵢ, by tuple pattern) | `type_checker/expressions/type_checker_expressions_tuples.silica@check_tuple_decompose` | E2005 for a right side that is not a tuple; the code for arity or element type mismatch is not confirmed | accepted: as A2; rejected: new `product_elim_arity_mismatch`, `product_elim_element_type_mismatch` in `formal_verification_products_errors_addition` | enforced, not covered |
| A4 | §5.1 formation: `rec` only inside a tuple type | `type_checker/type_checker_recursive_tuples.silica@validate_recursive_type_declaration`, Q19 check (unbound `rec` in every position) | E2010 | `error_enforcement_addition/rec_unbound_*` (7), `rec_bare_ref_opt_binding_annotation` | covered |
| A5 | §5.2 introduction: `alloc_rec` takes a recursive tuple and each `rec` slot gets the substituted type | `type_checker_recursive_tuples.silica@validate_alloc_rec_element_type`; slot typing in the expression checker (function not located) | E2010 for a non-recursive element; the code for a wrongly typed slot is not confirmed | accepted: `memory_region_addition/alloc_rec_*`, `ref_opt_*`, new `formal_verification_recursive_types_addition` (2); rejected non-recursive element: `error_enforcement_addition/alloc_rec_regionless_non_ref_binding`; wrong slot: new `formal_verification_recursive_types_errors_addition/rec_intro_child_slot_wrong_type` | enforced, not covered (slot type) |
| A6 | §5.3 elimination: a projection has `Tᵢ[rec ↦ …]` | `read_ref` typing and tuple decomposition (function not located) | not confirmed | accepted: `memory_region_addition/read_ref_*`, `ref_opt_*`, the two new recursive run trials; rejected: new `rec_elim_projection_wrong_type` | enforced, not covered |
| A7 | §5.4 occurs check: structural equality of recursive types, cycles treated as equal | `type_checker_recursive_tuples.silica@recursive_types_equal`, `equal_core` (depth and stack) | E2003 on a mismatch (not confirmed) | equal: `memory_region_addition/ref_opt_spelled_type`; unequal: new `rec_structural_inequality_different_shape` | enforced, not covered (inequality) |
| A8 | §5.5 well-foundedness: a recursive tuple needs a non-recursive base (`:none`) | `type_checker_recursive_tuples.silica@validate_recursive_type_declaration`, `tuple_has_non_rec_base` | E2010 | `error_enforcement_addition/standard_data_structures/trial_compile_fail_unguarded_rec`; chain ending at `:none`: new `rec_chain_sum_ends_at_none` | covered |
| A9 | §6 region allocation (`alloc_region` adds Lᵢ) | `type_checker/type_checker_memory_regions.silica` (region type parse and check) | E2010 for a malformed region type | `memory_region_addition/alloc_region_*` | covered |
| A10 | §6 reference allocation (`alloc_ref` in a region of the same lifetime) | `type_checker_memory_regions.silica` and `type_checker/expressions/type_checker_expressions_region_builtins.silica` | E2010 for a malformed ref type | `memory_region_addition/alloc_ref_*`; `error_enforcement_addition/alloc_ref_regionless_non_ref_binding` | covered |
| A11 | §6 per-call lifetime consistency (replaces the caller side of Phase B/C) | `type_checker_memory_regions.silica@lifetime_unify`, `lifetime_conflict_message` | E2311 | `error_enforcement_addition/lifetime_conflict_at_call`; accepted per call: new `formal_verification_regions_addition/region_calls_instantiate_lifetimes_per_call` | covered |
| A12 | §6 scope exit, Phase A: a returned ref has its region in the return type | `type_checker_memory_regions.silica@check_sequence_return_lifetime`, `check_ref_lifetimes_covered` | E2100 (the chunk 15 plan says E2100's region meaning was removed; whether it still fires is not confirmed) | none found; new `formal_verification_regions_errors_addition/region_return_ref_without_region_e2100`; accepted: new `region_scope_exit_returns_region_with_ref` | enforced, not covered |
| A13 | §6 region checker: no use after `move` (E2301), flow-sensitive through case arms; only under `strict region_check;` | `region_checker/region_checker_core.silica` (`rc_print_error`, the E2301 error list) | E2301 | `error_enforcement_addition/region_use_after_move_trial`; new case-arm form `region_use_after_move_in_case_arm_e2301`; accepted: new `region_strict_move_not_reused` | covered (case arm new) |
| A14 | §6 E2300 case (a): a frame value passed to a foreign parameter declared `retains` | `region_checker_core.silica` (E2300 entries on the E2301 list) | E2300 | `error_enforcement_addition/ffi_addition/error_app_sidecar_metadata/dangerous_frame_buf_to_retaining_wrapper` | covered |
| A15 | §6 E2302: `write_ref` of a frame value into an older cell | `region_checker_core.silica` (E2302 entries, arm -2) | E2302 | `error_enforcement_addition/write_ref_young_into_older_cell_e2302` | covered |
| A16 | §6 reference usage (Phase B reference-use rule): the region behind a ref is live where the ref is used | not built | none | new `formal_verification_regions_open_errors_addition/ref_in_record_outlives_region` (expected to fail until Stage 2/3) | not enforced |
| A17 | §6 callee-side rule (Phase C): a `ref(L)` parameter with no `region(L)` parameter is not returned or sent | not built | none | new `ref_param_returned_without_region_param` (expected to fail until Stage 2/3) | not enforced |
| A18 | §6 Phase A check looks inside records and lists (hazard H8) | not built (the check reads only a sequence's return type) | none | the record form is `ref_in_record_outlives_region` (A16) | not enforced |
| A19 | §6 E2300 cases (b) and (c) | not built (`region_checker_core.silica` header: later stages) | none | none (what the cases require is not confirmed) | not enforced |
| A20 | E2242 DeviceWindowMovedTwice (single-owner device window, `chunk15_stack_memory_design.md` §6.6) | not implemented (named only in a comment of `region_checker_core.silica`; PLAN_TRACKER `chunk15-p6/e2302`) | E2242 | none (needs the `device_window` syntax; not written in Stage 1) | not enforced |
| A21 | §6 Phase B (nested scopes) and Phase C (cross-function) as first written | replaced by A11 and A13 to A15 (decision of Lee, 2026-11-18) | n/a | n/a | superseded |
| A22 | §15.1.1.2 W2300: unproven state release is reported with its reason | `main_compile_pipeline.silica@report_state_release` over `sir_generator/sir_state_release.silica@behaviour_release_reason` | W2300 | 31 goldens in `error_enforcement_addition` carry it | covered |
| A23 | §15.1.1.2 E2321: the same finding is an error in a unit with `strict state_release;` | `report_state_release` (strict mode) | E2321 | `error_enforcement_addition/strict_state_release_e2321`; accepted: new `formal_verification_state_release_addition/state_release_strict_proven_counter` | covered (only the "slot replaced without an update" reason; the other reasons are not confirmed covered) |
| A24 | §15.1.1.2 E4037: a behaviour holding a retained buffer needs a proven release | `sir_state_release.silica@behaviour_pin_error`, `report_state_release` | E4037 | `error_enforcement_addition/dangerous_retained_buf_fallback_behaviour_rejected` | covered |
| A25 | §15.1.1.2 E4039: such a behaviour does not call `compact_state()` | `behaviour_pin_error`, `report_state_release` | E4039 | `error_enforcement_addition/dangerous_retained_buf_compact_state_rejected` | covered |

Counts: 25 rows: 13 covered (A1, A4, A8 to A11, A13 to A15, A22 to A25), 6 enforced but not covered (A2, A3, A5, A6, A7, A12), 5 not enforced (A16 to A20), 1 superseded (A21).

### New suites (Stage 1)

Eight suites, `formal_verification_*_addition`, grouped by rule area; the compile-failure trials are in their own directories (a rejected unit aborts a suite's batch). The four rejection suites are staged with `INTEGRATE_PENDING` until their goldens are derived.

| Suite | Kind | Trials |
| --- | --- | --- |
| `formal_verification_products_addition` | run | 2 |
| `formal_verification_products_errors_addition` | compile failure, rules enforced | 4 |
| `formal_verification_recursive_types_addition` | run | 2 |
| `formal_verification_recursive_types_errors_addition` | compile failure, rules enforced | 3 |
| `formal_verification_regions_addition` | run | 3 |
| `formal_verification_regions_errors_addition` | compile failure, rules enforced | 2 |
| `formal_verification_regions_open_errors_addition` | compile failure, rules not built (expected to fail until Stage 2/3) | 2 |
| `formal_verification_state_release_addition` | run | 1 |

### Gaps

- Not enforced: the reference-use rule of Phase B (A16), the callee-side rule of Phase C (A17), records and lists in the Phase A check (A18), E2300 cases (b) and (c) (A19), E2242 (A20). Stage 2 builds the region ones (chunk15-p6/e2302 first).
- The region checker (A13 to A15) reports errors only under `strict region_check;`; without it nothing is reported (PLAN_TRACKER `roadmap/c4-stage5`).
- No rule has a diagnostic that names the rule and the section of this specification; the error codes are shared with other checks (E2010, E2003, E2005). Stage 3.
- Section 5.5's runtime clause ("all recursive positions are `:none` or a region-allocated ref") is a property of construction, not a check; only the type-level base-case check (A8) is enforced.
- The error codes and messages for A2, A3, A5, A6, A7 and A12 are not confirmed until the goldens of the new trials are derived from real output.
- E2321 is covered for one reason only; the other W2300 reasons have no strict-mode trial.

---

## 1. Overview

This document specifies the formal verification framework for Silica, including type-theoretic foundations and proof terms. The value calculus (Layer 1) handles product types and is extended to support recursive product types.

The rules hold for every target: every Silica compiler enforces them, the Apple Silicon, Linux x86-64 and Linux AArch64 host compilers and the ESP32-S3 and NUCLEO-L476RG board compilers. They are checked in the front end, before any target's code is generated, so a program is accepted or rejected the same way on every target. The planned addition of programmer-written propositions ([formal_verification_plan.md](formal_verification_plan.md)) covers the same five targets.

---

## 2. Language Semantics (Relevant to Verification)

### 2.1 Function Return Semantics

User-defined functions return the result of the last expression in the function body. There is no `return` keyword; the value of the final expression is implicitly the return value. No semicolon is required for the final expression. For example, `fn main() -> int64 { 42 }` returns 42.

### 2.2 Module-Qualified Function Calls

The `@` operator discriminates between the module name and the function name for any function that exists in a different module: `ModuleName@function_name(args)`.

### 2.3 Atom Literals

The `@` character is never used as an indicator of the end of an atom name; it is reserved for module@function qualified calls.

### 2.4 Parameter Limit (AArch64)

A function may have at most 8 parameters. The AArch64 architecture provides 8 argument registers (X0–X7) per procedure call. Arguments beyond the first 8 must be passed on the stack, which is less efficient than register passing. Silica enforces this limit at parse time (error E1070). Functions requiring more than 8 arguments should be refactored to use tuples or records to group related parameters. See silica-specification.md §3.4.1.

---

## 3. Curry–Howard Foundation

Silica's type system corresponds to a logical calculus via the Curry–Howard isomorphism:

- **Types** ↔ **Propositions**
- **Terms** ↔ **Proofs**
- **Type checking** ↔ **Proof verification**

---

## 4. Layer 1: Value Calculus (λΠ + Sums and Products)

### 4.1 Product Types (Existing)

Product type A × B corresponds to conjunction A ∧ B.

**Introduction:**
```
Γ ⊢ e₁ : T₁    Γ ⊢ e₂ : T₂
────────────────────────────
Γ ⊢ (e₁, e₂) : (T₁, T₂)
```

**Elimination:**
```
Γ ⊢ e : (T₁, T₂)
─────────────────
Γ ⊢ πᵢ(e) : Tᵢ
```

---

## 5. Recursive Product Types (Extension)

### 5.1 Formation

A recursive tuple type `(T₁, rec, rec)` has `rec` referring to the enclosing tuple type. The type checker resolves `rec` via structural equality with occurs check.

### 5.2 Introduction Rule

```
Γ ⊢ e₁ : T₁
Γ ⊢ e₂ : T₂[rec ↦ (T₁, rec, rec)]
Γ ⊢ e₃ : T₃[rec ↦ (T₁, rec, rec)]
────────────────────────────────────────────────────────
Γ ⊢ (e₁, e₂, e₃) : (T₁, rec, rec)
```

Where `T₂[rec ↦ (T₁, rec, rec)]` denotes substitution of `rec` by the enclosing tuple type.

### 5.3 Elimination Rule

```
Γ ⊢ e : (T₁, rec, rec)
─────────────────────
Γ ⊢ πᵢ(e) : Tᵢ[rec ↦ (T₁, rec, rec)]
```

### 5.4 Occurs Check

When comparing recursive types, the type checker:
1. Maintains a mapping: `rec` → enclosing tuple type.
2. On encountering `rec`, substitutes and continues.
3. On cycle (rec encountered again during expansion), treats as equal when structures match.
4. Ensures decidability.

### 5.5 Well-Foundedness

Recursive structures are finite: the base case `:none` ensures termination. All recursive positions are either `:none` or a ref to a region-allocated node; no infinite unfoldings at runtime.

---

## 6. Region Lifetime Analysis (Extension)

The typing judgment is extended with a lifetime environment L and scope dependency set ScopDep for region-based memory:

**Lifetime Environment:**
```
L ::= ∅ | L, Lᵢ:scope
```

**Scope Dependency Set:**
```
ScopDep ::= ∅ | ScopDep, ref(Lᵢ, Space, T):scope
```

**Extended Typing Judgment:**
```
Γ; L; ScopDep ⊢ e : T; L'; ScopDep'
```

**Key Rules:**
- **Region Allocation**: At `alloc_region`, add Lᵢ to L with current scope.
- **Reference Allocation**: At `alloc_ref`, verify Lᵢ ∈ L, add ref(Lᵢ, Space, T) to ScopDep.
- **Reference Usage**: At `read_ref`/`write_ref`, verify Lᵢ ∈ L, ref ∈ ScopDep, scope constraints hold.
- **Scope Exit**: Remove regions/refs from current scope; verify ∀ ref(Lᵢ, ...) ∈ ScopDep'. Lᵢ ∈ L'.

See silica-specification.md §12.1.4 for the full algorithm and rules.

---

## 7. Reference

- [recursive_tuple_specification.md](recursive_tuple_specification.md) — Full design, syntax, and examples.
- [silica-specification.md](silica-specification.md) §12 — Memory Model, lifetime analysis.
