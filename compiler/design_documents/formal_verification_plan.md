# Formal verification addition: implementation and schedule (draft)

Goal: the compiler itself enforces every rule of silica-formal-verification-specification.md and proves the propositions programmers write. No separate proof checker, no external solver, no proof files. Always on: every compile checks every rule and every proposition. Every compiler gets it: the Mac (Apple Silicon), Linux x86-64 and Linux AArch64 host compilers, and the ESP32-S3 and NUCLEO-L476RG board compilers (the macOS-hosted and Linux-hosted cross compilers alike). It is front-end work only (no emitter or runtime change), so a program is proved the same way whichever target it is compiled for.

Intent: an engineer oversees the writing of the verification (the inference rules), working with their LLM: the engineer may write any rule, the LLM drafts the rest, and the engineer reviews (decision (i) of the design document; not a strict separation of roles, and the compiler treats all rules alike). Rules are logic, not a programming language: nothing is generated from a rule. The compiler proves that the code meets every rule. The notation has to be precise for an LLM to read and write, and every compile error about a rule has to tell the LLM which premise or conclusion failed and why.

Progress is tracked by trials. Every stage adds its own trials and is finished only when they pass on all five targets (Mac, Linux x86-64, Linux AArch64, ESP32-S3, NUCLEO-L476RG). The trials are spread over several `formal_verification_*_addition` suites, grouped by rule area, with compile-failure trials in their own directories. Each stage is a PLAN_TRACKER row whose note gives its trial count and how many pass, so the state of the work can be read from the trial results at any time.

## Part A: the existing rules (suites `formal_verification_*_addition`, one per rule area)

### Stage 1: audit (formalverif/section6-audit), about 2 sessions
- Map every rule of spec sections 4-6 and §15.1.1.2 to the checker code that enforces it and to a trial; output a rule table and a gap list.
- Trials: for every rule already enforced, a program that satisfies it and one that breaks it (error golden), where no trial exists yet. A rule the audit finds not enforced gets its trial now, written to fail as expected until Stage 2 or 3 fixes it.

### Stage 2: close the region-lifetime gaps, about 3-4 sessions (Fable)
- Finish chunk15-p6/e2302 (E2242) and its E2302 error trial first.
- Restate section 6 in terms of the region checker and E2311 (2026-11-18 decision); drop the superseded Phase B/C rules.
- Trials: the region-lifetime trials from Stage 1 pass; one error trial per newly enforced rule.
- Status 2026-12-23: E2242 is built (region checker, strict `region_check;`); section 6 is restated (`silica-formal-verification-specification.md`, `silica-specification.md` §12.1.4) and the Phase B/C rules are replaced by the reference-with-region rule (E2100 returned, E2319 passed, E2320 sent) plus E2311; A19(c) is closed by E1072/E1067. Remaining: the Stage 2 trials need their goldens derived from real output; the `write_ref` young-into-older hazard is open and awaits the owner's decision.

### Stage 3: one named check per rule, about 4-5 sessions (Fable)
- Product intro/elim, rec substitution, occurs-check fold, well-foundedness, region add/use/exit; each diagnostic names the rule and spec section.
- Status 2026-12-24: the compiler change is written and not yet built. Decisions: each rule has its own code (E2022 product introduction, E2023 elimination, E2024 `rec` formation, E2025 `alloc_rec`, E2026 recursive elimination, E2027 recursive type equality); messages read `rule name: text (formal verification spec §N; spec §M)`, and `specSection` stays the language-spec anchor; `rec` is legal only directly inside `ref?(...)`/`ref(...)`, so the base-case check is removed and well-foundedness follows from formation; the taint rule is E2104 and E2100 is the region return rule only; the region checker messages use the same form; lifetime mismatches cite §12.1.4 and E4037/E4039 cite §15.1.1.2. The trials and the spec text are written; the goldens are derived from real output after the first build.
- Because it is always on, compile time and memory are measured on the compiler's own build; no noticeable growth allowed.
- Trials: every Part A trial passes, with the error goldens naming the rule; a compile-time and memory check on the compiler's own build is recorded.
- Part A is done when all its suites pass on all five targets.

## Part B: user-written propositions (suites `formal_verification_*_addition`, one per proposition area)

### Stage 4: design document, about 3 sessions (Sonnet writes, the owner decides)
- Status 2026-12-26: the owner decisions (a) to (h) and the scope of "every function has a rule" and the long-term target (2026-12-24), decisions (i) to (p) (2026-12-25), and the reset of the actor design (2026-12-26) are recorded in [formal_verification_propositions_design.md](formal_verification_propositions_design.md) section 8. The design document, [formal_verification_actor_rules.md](formal_verification_actor_rules.md) (role rules, typed references, site rules, spawn rules, integers) and [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md) describe the design. Decision B4 is reversed for `call`, `cast`, `send_after`, `call_supervisor`, casts to carriers and to registered names, and for `spawn`: each has its own rule. Remaining: the trials for the guide's examples.
- Surface: proof metadata follows the inference-rule notation of the formal-verification specification, introduced by `rule` and closed by `end`, placed only directly before the function, function literal, actor behaviour or message it is about; one rule per function. A function literal's rule is named by its binding, or by a label when inline. Every judgment begins with `Γ`. Symbols: the guide's set minus `rec` and `[x ↦ e]`.
- Written in source exactly as in the documents, Unicode included, with no ASCII spelling: the rules are written by LLMs, not typed by people. §2.2 gets an exception for the region of a rule, and the lexer reads those symbols.
- Every function has a rule, including lambdas. A recursive function states a termination measure, so the proof is total correctness. There is no `assume`. The requirement applies to all code, and enforcement is switched on only after all existing code has rules (compiler about 27,000 functions, standard library about 2,200, trials about 46,000).
- Logic: a layered logic. Integers (with an overflow obligation on every `+`, `−`, `·`: exact integer maths in rules, and code's wrapping operators proved not to wrap; decision N4), booleans, atoms and calls first; then records, tuples and sums; then lists and strings as sequences; then region and reference facts. Named predicates and lemmas (functions returning proofs) give induction. Anything not yet in a built layer is rejected as not provable. Until the layers exist, new code follows the floor rule: a rule needs at least one real provable claim.
- Prover design: a DPLL(T)-style search core, the Omega test, congruence closure, and a sequence solver later, with equality exchange; a hard per-proof budget with its own error; a compile-time and memory target per layer, measured on the compiler's own build with its rules.
- Unproved proposition: a compile error (always on); no run-time fallback check.
- The rules for actors ([formal_verification_actor_rules.md](formal_verification_actor_rules.md)) are a later layer after 5b, not part of the first syntax. Examples of the notation and of the workflow are in [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md).
- Trials: the guide's examples, plus a breaking version of each, written as trials with their expected output and error goldens. They fail as expected until the stage that builds what each needs; the stages below turn them green one group at a time.

### Stage 5: the prover, built in layers (Fable), about 14-18 sessions for 5a to 5e (rough: the earlier estimate was for a fixed fragment; this is the largest piece of new compiler code and the estimate is revised when 5a is done)
Each step turns a group of trials green. The prover is front-end work in the type checker and new compiler modules. Order (decisions (j) and (o)): 5a, then 5b, then 5c (with typed references, site rules and spawn rules), then 5d and 5e.
- 5a. Lexer and parser for the rule declarations (the keyword `rule`, placement only directly before the target, function literals included, named by binding or label), after a grep for existing identifiers called `rule`. Built table-driven (decision (k)): introducer keywords, the symbol set, attachment kinds and region-local words are tables, so the rules for actors can be added without a rewrite. Decision (a) governs 5a as written; the owner approves amending it if they need a new word or attachment kind. Provisional error codes assigned. Trials: rules parse; malformed rules give parser errors.
- 5b. The core: the verification-condition generator over the SIR, the search core, the Omega test and congruence closure, function rules for every function and function literal (the floor rule applies to every rule), termination measures for recursion, the overflow obligation, the per-proof budget and its error. Effectful builtins get no rules; the pure-builtin and FFI rules are settled here. Trials: the `clamp` example and its breaking calls, a recursive function with its measure, one trial per symbol group. Measure compile time and memory on the compiler's own build.
- 5c. Typed actor references, site rules and spawn rules, built together after 5b ([formal_verification_actor_rules.md](formal_verification_actor_rules.md)):
  - State invariants and spawn: the state invariant at every dispatch boundary (spawn, between dispatches, restart through the child spec), a rule for every spawn site (initial state meets the invariant; the accepted set of the new reference is covered by the behaviour's `accepts`), and the same rule for child specs in `init`. Check the `hot_swap` specification first. Trials: the counter example.
  - Typed references: `actor_ref call accepts M end` and `actor_ref cast accepts M end`, fixed at spawn, followed through bindings, parameters, results, fields, list elements, actor state and message fields (as E2237 and E2238 follow the mode). The language declares the accepted sets of carriers and supervisors once in the standard library; a registered name carries its set where it is registered. An old untyped `actor_ref` has an unknown accepted set, so every site rule through it fails; such sites are allowed only behind the conversion switch (no universe set, no `:dynamic`).
  - Site rules: a rule for every `call`, `cast`, `send_after`, `call_supervisor` and cast to a carrier or registered name, each matched to its site by the term its conclusion states. Premises: the reference accepts the message, and the receiver's message premise is discharged at the site; a call also gets the receiver's reply conclusion. Trials: the bank-account example (role rule, a cast site rule, a call site rule, a spawn rule).
- 5d. Supervisors and traits: child specs checked against their children's rules; rules on required and provided trait methods; every `impl fn` with its own rule, no added premise, conclusion implying the trait's. Trials: the supervisor and `Shape` examples.
- 5e. `.iface`: every exported function, message and trait method carries its rule; importers assume the conclusion and owe the premises. The record format is extensible (decision (o)). Trials: a rule proved in one module and relied on in another.

### Stage 5.1: records, tuples and sums layer (Fable), about 3 sessions (rough)
- Congruence-closure theory for records, tuples and sums: field access, equality, patterns that name parts, tags. Trials: the record, tuple and sum group of the design document. Measure compile time and memory.

### Stage 5.2: sequences layer, lists and strings (Fable), about 5-7 sessions (rough)
- A sequence solver: length, index, concatenation, slice, `∀` and `∃` over the elements, in the style of the array property fragment; lists are never nil, so emptiness is a length fact. Equality exchange with the integer and congruence solvers. Trials: the sequence group. Measure compile time and memory.

### Stage 5.3: named predicates and lemmas (Fable), about 3-4 sessions (rough, and the lemma syntax has to be designed first)
- Pure functions with rules usable inside rules; lemmas as functions that return proofs, giving induction with no `assume`. Trials: a rule using a predicate; a lemma proved by recursion and used by a caller; a lemma that does not terminate is an error. Region and reference facts (layer 4) are added when the first rules need them.

### Stage 5.4: conversion, rules for all existing code, the largest stage (rough: tens of sessions; the counts below are approximate, and the estimate is revised after a measured sample)
- Write a rule, with a termination measure where the function recurses, for every function of the compiler (about 27,000), the standard library (about 2,200) and the trials (about 46,000). One rule per function, so the number of rules does not change under oversight; only who writes them differs. This comes after the layers, the predicates and the rules for actors, so each rule is written once, as a full functional specification where the layers allow it, and at least a real provable claim where they do not yet.
- The compiler's own functions can carry rules only once the compiler that builds it reads them (the bootstrap boundary): the order is fixed when this stage starts.
- Method: rules drafted by the LLM in batches by module and reviewed by the engineer, each batch proved before the next. Role rules, site rules and spawn rules for existing actor code are part of the conversion once typed references exist. Enforcement is off for the whole stage, so a batch that is not finished does not break the build.
- Trials: a sample of converted code per module group; the compiler's own build with all its rules, measured for compile time and memory against the per-layer targets.

### Stage 5.5: enforcement switch, about 1-2 sessions
- Turn on "every function has a rule" everywhere, only after Stage 5.4 is complete. Enforcement is unchanged by oversight: it applies to every rule alike, drafted by the LLM or written by the engineer. A function or function literal without a rule is a compile error; a recursive function without a measure is a compile error. Trials: every suite passes with the switch on; the breaking trials for a missing rule and a missing measure.
- Parts A and B are done when all their suites pass. The owner's instruction for now: build and test only on the Mac; the other targets follow in the rollout.

## Part C: spec and rollout

### Stage 6: spec and documents, about 2 sessions (Sonnet)
- Spec chapter for propositions; the error codes stay in the specification (§1.6.4 and each rule's section), which is the only reference for codes (there is no separate error_codes.md); docs and a learn-silica section.
- Trials: every example in the spec chapter and the docs is a trial (or names one) that passes.

### Stage 7: rollout, about 2 sessions
- Mac first, then Linux x86-64 and Linux AArch64 in lock-step, then the ESP32-S3 and NUCLEO-L476RG cross compilers (macOS-hosted and Linux-hosted).
- All formal-verification suites and the other affected suites run on all three hosts and on both boards; the compile-failure trials give the same errors on every target.
- Compilers published for all five targets; CI full run. Fixed point only on request.

## Schedule
- Roadmap chunk 8 has no date; these stages become PLAN_TRACKER rows in Orders 1 → 4, each with its trial count.
- Part A can run in parallel with the design; Stage 5 waits on Part A. Its order is 5a, 5b, 5c with typed references, site rules and spawn rules, 5d, 5e. Stages 5.1, 5.2 and 5.3 follow, then the conversion (5.4) and the enforcement switch (5.5); 6 and 7 follow.
- Estimates: Part A and Stage 4 about 12-14 sessions as before; Stage 5 about 14-18 (rough); Stages 5.1 to 5.3 about 11-14 (rough); Stage 5.4 is the largest by far and is not estimated until a sample is converted; 5.5, 6 and 7 about 5-6. The new estimates are rough, and the total is open until the conversion sample is measured.
