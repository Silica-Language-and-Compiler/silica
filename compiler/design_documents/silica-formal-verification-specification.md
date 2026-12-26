# Silica Formal Verification Specification

**Status:** Initial document. Extends to cover recursive tuple types. Implementation status below.

**Related:** [recursive_tuple_specification.md](recursive_tuple_specification.md); plan for the formal verification addition: [formal_verification_plan.md](formal_verification_plan.md); guide to writing code with proofs: [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md)

---

## Implementation status (2026-10-16)

This document states proof-side rules; the compiler contains no mechanized proof checker or proof-term output. What the compiler implements of the judgments it names:

- Section 2.4: the 8-parameter limit is enforced at parse time as `E1070 FunctionTooManyParameters` for every target, not only AArch64 (the parser does not look at the emit target).
- Sections 5.1 to 5.4: `rec`, `ref?` and the occurs-checked structural equality are implemented in `src/type_checker/type_checker_recursive_tuples.silica` (see [recursive_tuple_specification.md](recursive_tuple_specification.md)).
- Section 6: region lifetime analysis is enforced by the type checker (`type_checker_memory_regions.silica`: E2311 per-call lifetime consistency, and the rule that a reference travels with its region: E2100 returned, E2319 passed, E2320 sent) and by the region checker (`compiler/src/region_checker/region_checker_core.silica`: E2300 case (a), E2301, E2302, E2242, under `strict region_check;` only). **Status 2026-11-18 (Lee): the Phase B and Phase C text of specification §12.1.4 is superseded by E2311 and the region checker. Stage 2 (2026-12-23) replaced the two unbuilt Phase B and C rules by the reference-with-region rule and built E2242; see the Stage 2 note below.**

---

## Rule audit (Stage 1, 2026-12-21)

Stage 1 of [formal_verification_plan.md](formal_verification_plan.md): each rule of sections 2.4, 4, 5 and 6 and the state release proof of `silica-specification.md` §15.1.1.2, the code that enforces it, and the trials that cover it. Paths are under `compiler/src`. Trial paths are under `trials/`. Statuses: *covered* = enforced and a trial covers it; *enforced, not covered* = enforced but no trial rejected the breaking case, so Stage 1 adds one; *not enforced*; *superseded*. Anything marked "not confirmed" was read from the source and a trial name, not from a run. The new trials have no goldens yet (error goldens are derived from real output); see the suites named in the last column.

| # | Rule | Enforced by (file@function) | Error code | Trials | Status |
| --- | --- | --- | --- | --- | --- |
| A1 | §2.4 at most 8 parameters | `parser/constraint_extract_validate.silica@validate_max_params` | E1070 | `error_enforcement_addition/fn_nine_params`, `fn_ten_params`, `fn_hundred_params` and `train_functions_params8_*` (57 goldens); accepted at the limit: `functions_addition/fn_eight_params` | covered |
| A2 | §4.1 product introduction (a literal has the tuple of its element types) | `type_checker/expressions/type_checker_expressions_tuples.silica@check_tuple_literal_inline_plain` with `type_checker_recursive_tuples.silica@product_intro_shape_error`, `product_intro_element_error` (sum targets: `check_tuple_literal_against_sum`) | E2022 for a literal that is not a tuple of the expected shape (`product introduction: tuple literal requires tuple type, got T`); an element that does not fit keeps its own code with the prefix `product introduction: ` (`recursive product introduction (§5.2): ` when the expected tuple names `rec`) | accepted: `tuples_addition`, `functions_addition/fn_tuple_*`, new `formal_verification_products_addition` (2); rejected: new `formal_verification_products_errors_addition/product_intro_element_type_mismatch`, `product_intro_arity_mismatch`; new `product_intro_flattened_triple` (`(1, 2, 3)` against `(int64, (int64, int64))`, E2022) and, accepted, `product_intro_nested_pair_accepted` | enforced, not covered |
| A3 | §4.1 product elimination (πᵢ(e) : Tᵢ, by tuple pattern) | `check_tuple_decompose`, `type_checker_tuple_decompose_helpers.silica@pattern_types_match_rhs`, `type_checker_recursive_tuples.silica@product_elim_shape_error`, `product_elim_mismatch_error` | E2023, one code; the message says `tuple decomposition RHS must have tuple type`, `element count mismatch` or `element type mismatch` | accepted: as A2; rejected: new `product_elim_arity_mismatch`, `product_elim_element_type_mismatch` in `formal_verification_products_errors_addition` | enforced, not covered |
| A4 | §5.1 formation: `rec` only as the last parameter of `ref?(...)` or `ref(...)`, inside a tuple type (Q7) | `type_checker/type_checker_recursive_tuples.silica@validate_rec_bound`, `rec_formation_fault_at` (a single walk over types that mention `rec`), `validate_recursive_type_declaration` | E2024; two texts: `rec is valid only inside tuple types` (unbound) and `rec is valid only as the element of ref?(...) or ref(...)` (bare) | `error_enforcement_addition/rec_unbound_*` (7), `rec_bare_ref_opt_binding_annotation`, `standard_data_structures/trial_compile_fail_unguarded_rec`; new in `formal_verification_recursive_types_errors_addition`: `rec_formation_bare_binding`, `_parameter`, `_return_type`, `_record_field`, `_list_element`, `_case_pattern`, `_tuple_pattern` | covered |
| A5 | §5.2 introduction: `alloc_rec` takes a recursive tuple and each `rec` slot gets the substituted type | `type_checker_recursive_tuples.silica@validate_alloc_rec_element_type`; slot typing in the expression checker | E2025 for a non-recursive element (`alloc_rec element type must be a recursive tuple`); a wrongly typed slot keeps the slot's own code with the prefix `recursive product introduction (§5.2): ` | accepted: `memory_region_addition/alloc_rec_*`, `ref_opt_*`, new `formal_verification_recursive_types_addition` (2); rejected non-recursive element: `error_enforcement_addition/alloc_rec_regionless_non_ref_binding`; wrong slot: new `formal_verification_recursive_types_errors_addition/rec_intro_child_slot_wrong_type`; new `rec_intro_alloc_rec_non_recursive_element` (E2025) | enforced, not covered (slot type) |
| A6 | §5.3 elimination: a projection has `Tᵢ[rec ↦ …]` | `read_ref` typing in `type_checker_expressions_region_builtins.silica@check_region_builtin_call` and tuple decomposition, both through `type_checker_recursive_tuples.silica@product_elim_mismatch_error`, `rec_elim_read_ref_error` | E2026 (`recursive product elimination: ...`): element count mismatch, element type mismatch, `read_ref: element type E does not match expected T` | accepted: `memory_region_addition/read_ref_*`, `ref_opt_*`, the two new recursive run trials; rejected: new `rec_elim_projection_wrong_type`; new `rec_elim_read_ref_wrong_type` | enforced, not covered |
| A7 | §5.4 occurs check: structural equality of recursive types, cycles treated as equal | `type_checker_recursive_tuples.silica@recursive_types_equal`, `equal_core` (depth and stack); every reporter of a mismatch calls `rec_equality_error` | E2027 (`recursive type equality (occurs check): ...`) when both compared types name `rec`; otherwise the reporter's own code | equal: `memory_region_addition/ref_opt_spelled_type`; unequal: new `rec_structural_inequality_different_shape`; new `rec_equality_return_wrong_shape`, `rec_equality_case_pattern_other_shape`, `rec_equality_record_field_wrong_shape` | enforced, not covered (inequality) |
| A8 | §5.5 well-foundedness: a recursive tuple needs a non-recursive base (`:none`) | none: the base-case check (`tuple_has_non_rec_base` and its helpers) was removed at Stage 3 | n/a | accepted: new `formal_verification_recursive_types_addition/rec_all_slots_optional_accepted`; `rec_chain_sum_ends_at_none` | superseded by A4 (formation makes every recursive position a reference, so well-foundedness follows from formation) |
| A9 | §6 region allocation (`alloc_region` adds Lᵢ) | `type_checker/type_checker_memory_regions.silica` (region type parse and check) | E2010 for a malformed region type | `memory_region_addition/alloc_region_*`; new `formal_verification_regions_errors_addition/region_alloc_space_mismatch` (E2010, space of `alloc_region` against the annotation) | covered |
| A10 | §6 reference allocation (`alloc_ref` in a region of the same lifetime) | `type_checker_memory_regions.silica` and `type_checker/expressions/type_checker_expressions_region_builtins.silica` | E2010 for a malformed ref type | `memory_region_addition/alloc_ref_*`; `error_enforcement_addition/alloc_ref_regionless_non_ref_binding` | covered |
| A11 | §6 per-call lifetime consistency (replaces the caller side of Phase B/C) | `type_checker_memory_regions.silica@lifetime_unify`, `lifetime_conflict_message` | E2311 | `error_enforcement_addition/lifetime_conflict_at_call`; accepted per call: new `formal_verification_regions_addition/region_calls_instantiate_lifetimes_per_call` | covered |
| A12 | §6 scope exit, Phase A: a returned ref has its region in the return type | `type_checker_memory_regions.silica@check_sequence_return_lifetime`, `check_ref_lifetimes_covered` | E2100, one text (`reference returned without its region: ...`, `returned_ref_message`) | none found; new `formal_verification_regions_errors_addition/region_return_ref_without_region_e2100`; accepted: new `region_scope_exit_returns_region_with_ref` | enforced, not covered |
| A13 | §6 region checker: no use after `move` (E2301), flow-sensitive through case arms; only under `strict region_check;` | `region_checker/region_checker_core.silica` (`rc_print_error`, the E2301 error list) | E2301 (`use after move: ... (formal verification spec §6; spec §12.1.4)`) | `error_enforcement_addition/region_use_after_move_trial`; new case-arm form `region_use_after_move_in_case_arm_e2301`; accepted: new `region_strict_move_not_reused` | covered (case arm new) |
| A14 | §6 E2300 case (a): a frame value passed to a foreign parameter declared `retains` | `region_checker_core.silica` (E2300 entries on the E2301 list) | E2300 (`frame value retained by foreign code: ...`) | `error_enforcement_addition/ffi_addition/error_app_sidecar_metadata/dangerous_frame_buf_to_retaining_wrapper` | covered |
| A15 | §6 E2302: `write_ref` of a frame value into an older cell | `region_checker_core.silica` (E2302 entries, arm -2) | E2302 (`write_ref into an older cell: ...`) | `error_enforcement_addition/write_ref_young_into_older_cell_e2302` | covered |
| A16 | §6 reference usage (was the Phase B reference-use rule): a reference is never moved away from its region | `type_checker_memory_regions.silica@uncovered_ref_lifetime` (the together check), `check_params_ref_regions`, `check_formals_ref_regions`, `check_sequence_return_lifetime`; sends and spawns: `type_checker_expressions_actor_concurrency.silica@check_sent_refs_carry_regions`; the rule is stated in §6 | E2319 passed, E2320 sent, E2100 returned (all always on) | (Stage 2 trials in `formal_verification_regions_errors_addition` and `formal_verification_regions_addition`); the Stage 1 `formal_verification_regions_open_errors_addition/ref_in_record_outlives_region` is the open-suite form | enforced (Stage 2) |
| A17 | §6 callee-side rule (was Phase C): a `ref(L)` parameter with no `region(L)` in the same parameter is rejected, so it can neither be returned nor sent | `check_params_ref_regions`, `check_formals_ref_regions` (a separate region parameter does not count), `check_declaration_ref_regions` | E2319 at the declaration (foreign declarations included) | (Stage 2 trials in `formal_verification_regions_errors_addition`); Stage 1 form `formal_verification_regions_open_errors_addition/ref_param_returned_without_region_param` | enforced (Stage 2) |
| A18 | §6 the return check looks inside records and lists (hazard H8) | `uncovered_ref_lifetime` traverses tuples, records, lists, unions and nested members; used by `check_sequence_return_lifetime` for E2100 | E2100 | (Stage 2 trials in `formal_verification_regions_errors_addition`) | enforced (Stage 2) |
| A19 | §6 E2300 cases (b) and (c) | (b) reserved: a `region(L, atomic)` cell holds word scalars only (E2316), so there is nothing to reject; (c) closed by the parser: E1072 (a function literal captures anything but a name bound to an integer literal) and E1067 (a capturing literal is returned from the function that owns the binding), `parser/constraint_extract_hof_wrap.silica`, `parser/constraint_extract_validate.silica` | E1072, E1067 | `actors_addition/actor_message_capturing_fn_literal` (accepted capture); (Stage 2 trials in `formal_verification_regions_errors_addition` for E1072 and E1067 where none exist) | (c) closed by E1072/E1067, (b) reserved |
| A20 | E2242 DeviceWindowMovedTwice (single-owner device window, `chunk15_stack_memory_design.md` §6.6) | `region_checker/region_checker_core.silica` (the E2242 section, `rc_type_holds_window`): a window given away (sent, spawned with, stored in a child spec, passed as a move; every spawn function counts) is in M, and any later use of it or of an aggregate holding it is E2242; `strict region_check;` only | E2242 (`device window moved twice: ...`, ends `spec §4.4.6`) | (Stage 2 trials in `formal_verification_regions_errors_addition`) | enforced (Stage 2) |
| A21 | §6 Phase B (nested scopes) and Phase C (cross-function) as first written | replaced by A11 and A13 to A15 (decision of Lee, 2026-11-18) | n/a | n/a | superseded |
| A22 | §15.1.1.2 W2300: unproven state release is reported with its reason | `main_compile_pipeline.silica@report_state_release` over `sir_generator/sir_state_release.silica@behaviour_release_reason` | W2300 | 31 goldens in `error_enforcement_addition` carry it | covered |
| A23 | §15.1.1.2 E2321: the same finding is an error in a unit with `strict state_release;` | `report_state_release` (strict mode) | E2321 | `error_enforcement_addition/strict_state_release_e2321`; accepted: new `formal_verification_state_release_addition/state_release_strict_proven_counter` | covered (only the "slot replaced without an update" reason; the other reasons are not confirmed covered) |
| A24 | §15.1.1.2 E4037: a behaviour holding a retained buffer needs a proven release | `sir_state_release.silica@behaviour_pin_error`, `report_state_release` | E4037 (cites §15.1.1.2) | `error_enforcement_addition/dangerous_retained_buf_fallback_behaviour_rejected` | covered |
| A25 | §15.1.1.2 E4039: such a behaviour does not call `compact_state()` | `behaviour_pin_error`, `report_state_release` | E4039 (cites §15.1.1.2) | `error_enforcement_addition/dangerous_retained_buf_compact_state_rejected` | covered |

Counts at Stage 1: 25 rows: 13 covered (A1, A4, A8 to A11, A13 to A15, A22 to A25; A8 is superseded at Stage 3), 6 enforced but not covered (A2, A3, A5, A6, A7, A12), 5 not enforced (A16 to A20), 1 superseded (A21). After Stage 2 (2026-12-23) A16 to A18 and A20 are enforced and A19 is closed (see the Stage 2 note); their covering trials are the Stage 2 trials named in the rows, and the counts are to be taken again when those trials have goldens.

### New suites (Stage 1)

Eight suites, `formal_verification_*_addition`, grouped by rule area; the compile-failure trials are in their own directories (a rejected unit aborts a suite's batch). The four rejection suites are staged with `INTEGRATE_PENDING` until their goldens are derived.

| Suite | Kind | Trials |
| --- | --- | --- |
| `formal_verification_products_addition` | run | 3 |
| `formal_verification_products_errors_addition` | compile failure, rules enforced | 5 |
| `formal_verification_recursive_types_addition` | run | 3 |
| `formal_verification_recursive_types_errors_addition` | compile failure, rules enforced | 15 |
| `formal_verification_regions_addition` | run | 3 |
| `formal_verification_regions_errors_addition` | compile failure, rules enforced | 3 |
| `formal_verification_regions_open_errors_addition` | compile failure, rules not built (expected to fail until Stage 2/3) | 2 |
| `formal_verification_state_release_addition` | run | 1 |

### Gaps

- Stage 1 listed A16 to A20 as not enforced; Stage 2 built them (see the Stage 2 note). Still open: the `write_ref` young-into-older-cell hazard beyond the E2302 case (A15), awaiting the owner's decision; E2300 case (b) is reserved.
- The region checker (A13 to A15) reports errors only under `strict region_check;`; without it nothing is reported (PLAN_TRACKER `roadmap/c4-stage5`).
- Stage 3 (2026-12-24) gave each rule of sections 4 and 5 its own code and a message that names the rule and both sections (see the Stage 3 note). Open at Stage 3: the rule-naming reporters are not routed through every type comparison (trait impl matching, overload resolution, if/else branch inference and built-ins with a fixed result type report their own codes), and the goldens of the changed trials are derived from real output when they run.
- Section 5.5's runtime clause ("all recursive positions are `:none` or a region-allocated ref") is a property of construction, not a check. The type-level base-case check (A8) no longer exists; formation (A4) is what makes the clause hold.
- The error codes and messages of the Stage 3 trials are the expected ones, read from the checker; they are confirmed when the goldens are derived from real output.
- E2321 is covered for one reason only; the other W2300 reasons have no strict-mode trial.

### Stage 2 note (2026-12-23)

Stage 2 of the plan closed the region gaps of the Stage 1 audit; the Stage 1 rows above keep their original reading except where updated in place.

- A20: E2242 is built in the region checker, strict `region_check;` only, like E2300 to E2302; every spawn function counts as a move of a window.
- A16, A17, A18: the two unbuilt Phase B and C rules were replaced (not implemented as written) by one rule, the reference travels with its region. E2100 for a result, E2319 for a parameter (function and foreign declarations), E2320 for a message, initial state or child spec. "Together" is defined in section 6.
- A19: case (c) is closed by E1072/E1067; case (b) is reserved.
- Open: the `write_ref` young-into-older hazard, awaiting the owner's decision. The new region rules are always on except the region checker's, which needs `strict region_check;`.
- Trials: Stage 2 trials in `formal_verification_regions_errors_addition` (one error trial per newly enforced code) and `formal_verification_regions_addition` (accepted forms). Goldens are derived from real output when they run.

### Stage 3 note (2026-12-24)

Stage 3 gave every rule a named check: a code of its own, and a message of the form `rule name: text (formal verification spec §N; spec §M)`. `specSection` stays the language-specification anchor; the section of this document is named in the message only. The spec is the only reference for codes (silica-specification.md §1.6.4 and each rule's section); there is no separate list.

| Rule | Code | Name |
| --- | --- | --- |
| §4.1 introduction | E2022 | ProductIntroduction |
| §4.1 elimination | E2023 | ProductElimination |
| §5.1 formation | E2024 | RecFormation |
| §5.2 introduction | E2025 | RecIntroduction |
| §5.3 elimination | E2026 | RecElimination |
| §5.4 occurs check | E2027 | RecTypeEquality |
| §6 returned reference without region | E2100 | (region return rule only) |
| §6 produced external-danger value (silica-specification.md §26.3.7) | E2104 | was E2100 |
| §6 region checker | E2300, E2301, E2302, E2242 | texts in the rule-name form |

- An element error inside a tuple literal keeps the element's own code and gets the prefix `product introduction: ` (`recursive product introduction (§5.2): ` when the expected tuple names `rec`); the prefixes are not stacked.
- Every reporter of a recursive-type mismatch names §5.4 through one shared helper, `rec_equality_error`, when both compared types name `rec`.
- `rec` is legal only directly inside `ref?(...)` or `ref(...)`; the base-case check is removed (A8 superseded by A4).
- A lifetime mismatch of a region or reference cites silica-specification.md §12.1.4 (was §10.3.1); E4037 and E4039 cite §15.1.1.2.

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

A recursive tuple type has the form `(T₁, ..., Tₙ)` where `rec` occurs only as the last parameter of a `ref?(L, S, rec)` or `ref(L, S, rec)` that is an element position of the tuple, for example `(T₁, ref?(L, S, rec), ref?(L, S, rec))`. `rec` refers to the innermost enclosing tuple type; written anywhere else it is a formation error (E2024). Because every recursive position is a reference, the recursive tuple type is finite, and the type checker resolves `rec` by structural equality with occurs check.

### 5.2 Introduction Rule

Let `T = (T₁, ref?(L, S, rec), ref?(L, S, rec))`.

```
Γ ⊢ e₁ : T₁
Γ ⊢ e₂ : ref?(L, S, T)
Γ ⊢ e₃ : ref?(L, S, T)
────────────────────────────────────────────────────────
Γ ⊢ alloc_rec((e₁, e₂, e₃)) : ref(L, S, T)
```

Each recursive slot is a `ref?(L, S, rec)` with `rec` substituted by the enclosing tuple type `T`: the slot holds `:none` or a `ref(L, S, T)`. `alloc_rec` of a type that is not a recursive tuple is E2025.

### 5.3 Elimination Rule

```
Γ ⊢ e : ref(L, S, T)
──────────────────────────────────────────────
Γ ⊢ read_ref(e) : T        T = (T₁, ref?(L, S, rec), ref?(L, S, rec))
Γ ⊢ πᵢ(read_ref(e)) : Tᵢ[rec ↦ T]
```

A projection that is a recursive slot has the type `ref?(L, S, T)`. A decomposition or `read_ref` at another type is E2026.

### 5.4 Occurs Check

When comparing recursive types, the type checker:
1. Maintains a mapping: `rec` → enclosing tuple type.
2. On encountering `rec`, substitutes and continues.
3. On cycle (rec encountered again during expansion), treats as equal when structures match.
4. Ensures decidability.

### 5.5 Well-Foundedness

Recursive structures are finite. This follows from formation (§5.1): every recursive position is a `ref?(L, S, rec)`, which holds `:none` or a ref to a region-allocated node, and a value is built from the leaves up by `alloc_rec`, so there is no infinite unfolding at runtime. There is no separate base-case check: a tuple whose recursive slots are all `ref?` is well formed (every slot may be `:none`), and a tuple with a `ref(L, S, rec)` slot and no `ref?` is a legal type that has no value.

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
- **Reference Usage**: At `read_ref`/`write_ref`, verify Lᵢ ∈ L (the lifetime of the reference names the region it is used with).
- **Scope Exit**: Remove regions/refs from current scope; verify ∀ ref(Lᵢ, ...) ∈ ScopDep'. Lᵢ ∈ L'.

A normal-space region is a lifetime witness (one word) and is never dereferenced; the rules below are about lifetimes, not about a region's contents.

**Per-call consistency (E2311, always on).** Lifetime names in a signature are quantified per signature and instantiated at each call. All arguments and the result must agree on one binding of each name; a name bound to two caller lifetimes is E2311. This replaces the caller side of the Phase B and Phase C rules of earlier drafts.

**A reference travels with its region.** A ref is never moved away from the region it belongs to. A value that leaves a function as a result, a parameter or a message must hold, with each `ref(L, ...)`, `buf(L, ...)` or `atomic_ref(L, ...)` in it, the region `region(L, ...)`:

```
returned     result type holds ref(L) without region(L)        E2100
passed       parameter type holds ref(L) without region(L)     E2319 (at the declaration, foreign declarations included)
sent         message, spawn initial state or child spec        E2320 (send, cast, call, spawn)
```

*Together* means that a tuple or record enclosing the reference holds `region(L, ...)` as a member, directly or through members that are themselves tuples or records. Accepted: `(region(L, normal), ref(L, normal, T))`; a record holding a region field beside the structure whose cells have lifetime L (the collection records carry `region: region(L, normal)` as their last field, so passing the structure passes its region). Rejected: a separate region parameter beside a reference parameter (two values, not one); `(region(M), ref(L))` with M ≠ L; `(List[region(L)], ref(L))`; `(:none | region(L), ref(L))` (a region that is only sometimes there covers only its own element or alternative). Not checked: `ref?` (an option reference travels with the structure that holds it), function types, and `buf_view` (its own rules, `silica-specification.md` §22.3.8). Implemented in `type_checker_memory_regions.silica` (`uncovered_ref_lifetime`, `check_params_ref_regions`, `check_formals_ref_regions`, `check_sequence_return_lifetime`) and, for messages, in `type_checker_expressions_actor_concurrency.silica`.

**Region checker (`strict region_check;` only).** `compiler/src/region_checker/region_checker_core.silica` reports, flow-sensitively over nested bindings and case arms: E2301 use after `move`; E2300 case (a), a frame value passed to a foreign parameter declared `retains` (case (b) is reserved, case (c) is closed by E1072/E1067); E2302 `write_ref` of a frame value into an older cell; E2242 a `device_window` used or moved after it is given away (sent, spawned with, stored in a child spec or passed as a move; every spawn function counts).

The Phase B (nested scopes) and Phase C (cross-function) rules as first written were superseded on 2026-11-18 by E2311 and the region checker, and replaced on 2026-12-23 (Stage 2) by the reference-with-region rule above.

See silica-specification.md §12.1.4 for the statement of the rules and the error codes.

---

## 7. Reference

- [recursive_tuple_specification.md](recursive_tuple_specification.md) — Full design, syntax, and examples.
- [silica-specification.md](silica-specification.md) §12 — Memory Model, lifetime analysis.
