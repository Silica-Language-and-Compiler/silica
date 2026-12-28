# Programmer-written propositions: design

Status: the owner decisions (a) to (h) were made on 2026-12-24 and (i) to (p) on 2026-12-25, and the actor design was reset on 2026-12-26; all are recorded in section 8. The body of this document follows them. The rules for actors (role rules, typed references, site rules and spawn rules) are in [formal_verification_actor_rules.md](formal_verification_actor_rules.md); they are planned after Stage 5b. This is the Stage 4 document of [formal_verification_plan.md](formal_verification_plan.md). The syntax below is the agreed shape; details that no decision fixed are marked "open detail" where they occur and are listed at the end of section 8. No trials are written yet (section 7 only plans them).

The notation and workflow are shown in [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md). The rules the compiler already enforces are in [silica-formal-verification-specification.md](silica-formal-verification-specification.md).

## 1. Goal and scope

**What Part B adds.** Part A makes the compiler enforce the rules of the formal-verification specification (products, recursive types, regions, state release). Part B lets the programmer state their own propositions about a function, an actor behaviour, a message, a supervisor or a trait, and makes the compiler prove them on every compile. The compiler proves; there is no proof file, no external solver and no proof checker to run.

**Intent.** The engineer oversees the writing of the rules, working with their LLM. The engineer may write any rule; the LLM drafts the rest; the engineer reviews. Typically the engineer writes the role rules and the rules for computation that matters, and the LLM drafts the rules for helper functions together with the code. Rules are logic, not a programming language: nothing is generated from a rule. The compiler proves the code meets every rule, whoever wrote it. This is a description of oversight, not a compiler or process boundary (decision (i)): the compiler treats all rules alike, nothing marks a rule as engineer-written, and no mechanism protects one except review. So the notation must be exact enough for an LLM to read and write, and every failure must say which premise or conclusion failed and why (section 4.4).

**Long-term target (adopted 2026-12-24).** Every rule is a full functional specification: for a function, the result in terms of the inputs; for a behaviour, the change of state and the reply. The logic that states and proves such rules grows in decidable layers (section 3.2): integers, then records, tuples and sums, then lists and strings as sequences, then region and reference facts. Named predicates and lemmas (section 3.3) let a rule be written once and reused, and give induction without any `assume`. Modules stay independent through the `.iface` (section 5.5). The layers and the predicates come before the large conversion of existing code, so each rule is written once; until the layers exist, the floor rule of section 3.4 applies to new code.

**Every function has a rule.** Every function, including every function literal (lambda), carries one rule (decision (a); decision (i) does not change this). It does not matter who wrote it. A recursive function carries a termination measure in its rule, so a proof is total correctness. There is no `assume` and no "trust me". Enforcement is switched on only after all existing code has rules (decision (f), scope).

**In scope.**
- A declaration form for inference rules (section 2).
- A logic made of decidable layers and a decision procedure inside the compiler (sections 3 and 4).
- Rules on functions and function literals, actor behaviours and messages, supervisors and child specs, traits and their implementations, and across modules through `.iface` (section 5).
- The rules for actors ([formal_verification_actor_rules.md](formal_verification_actor_rules.md)): role rules, typed references, site rules and spawn rules, planned after Stage 5b. Stage 5a builds the rule syntax so that they can be added without a rewrite (decision (k)).
- Errors, spec and document changes, and a trials plan (sections 6 and 7).

**Out of scope.**
- Any change to the emitter or the runtime. Proofs are made in the front end, so a program is proved the same way for every target (the five targets of the plan).
- Run-time checks generated from a rule. An unproved rule is a compile error, never a check.
- An external solver, proof files, tactics, and user-supplied proof hints. (Induction is reached through lemmas, section 3.3, not through tactics.)
- Non-linear arithmetic, for now (section 3.5).
- Proofs about time, scheduling, message ordering or memory use. Lifetimes stay the region rules of Part A: a rule does not restate them.
- An escape (axiom, assume, unchecked rule): none, by decision (f).

**Cost rule.** There is no longer a "code with no rule pays nothing" case once enforcement is on, because every function has a rule. The cost is bounded instead by the budgets of section 4.3: a hard limit per proof, and a measured compile-time and memory target per layer for a whole build of the compiler with its own rules.

## 2. Surface

### 2.1 Shape of a declaration

A rule is written in the inference-rule notation of the documents: premises above a line, the judgment below. It is introduced by `rule`, closed by `end`, and placed directly before the function, behaviour or message it describes. Site rules and spawn rules are nested inside the rule of the function that contains them, after its conclusions (see the actor rules, section 4.4).

```
rule
  Γ ⊢ lo ≤ hi
──────────────── clamp
  Γ ⊢ lo ≤ clamp(x, lo, hi) ≤ hi
end

fn clamp(x: int64, lo: int64, hi: int64) -> int64 {
    ...
}
```

Decision (a) fixes these points:

1. **Premises above the line, conclusion below, the name after the line.** Not function-like clauses or calls.
2. **Unicode as in the documents, no ASCII spelling.** The rules are written by LLMs, so a second spelling would only give two ways to write the same rule and a second parser path to test.
3. **A leading ASCII keyword (`rule`) and a closing `end`.** They tell the lexer where the Unicode region begins and ends (section 2.3), and give the parser a declaration boundary that does not depend on layout. `end` is already a keyword.
4. **The rule name must equal the name of the function, behaviour or message it binds** (for a function literal, see section 2.2). A rule with no such target is an error (P5), and so is a second rule for one target (P6). Rule variables are the target's parameter names (`x`, `lo`, `hi` above); a name that is neither a parameter nor bound inside the rule is an error (P7).
5. **Every judgment, above and below the line, begins with `Γ`.** Inside a rule a judgment is `Γ ⊢ P`, where `Γ` may be extended with facts, as in `Γ, x < 0, x ≥ 0 ⊢ ⊥`. A parser does not depend on runs of spaces. (The guide's Example 1 had a second conclusion without `Γ ⊢`; it is fixed in the guide.)
6. **The type judgments for parameters are optional.** `Γ ⊢ lo : int64` repeats the function's signature. The compiler checks it against the signature (a mismatch is P8) and accepts the rule without it.
7. **The symbols are the guide's set minus `rec` and `[x ↦ e]`.** Those two belong to the compiler's own specification, not to program rules.

### 2.2 Placement

A rule is a separate declaration, not part of the function body, so that the specification can be read and written before the code (spec first). **A rule sits only directly before the function, behaviour or message it describes**: not after it, not elsewhere. The pairing is still by name, so a rule that does not match the declaration that follows it is P5, and a rule followed by no declaration is P14.

For a function literal the rule sits directly before the literal, inside the expression, and ends with `end` like any rule. A literal has no declared name, so its rule name is the name of the binding when the literal is bound (`triple: fn(int64) -> int64 <- rule … triple … end fn(x: int64) -> int64 { … };`), and an author's label, unique among the rule names in the enclosing function, when the literal is inline (decision (l)). An error about it prints `enclosing_function/name`, for example `scaled/triple`.

What a rule binds:

| Target | The rule is about | Section |
|---|---|---|
| `fn f`, a function literal | the function's parameters and result, and the termination measure if it recurses | 5.1 |
| an actor behaviour (a function passed to `spawn`) | the old state and the reply and new state | 5.2 |
| a message (`impl` of a message tuple) | what a sender must establish before `cast`, `call`, `send_after` | 5.2 |
| a supervisor `init` and its child specs | flags and each child | 5.3 |
| a trait `required` or `provided` method, and each `impl fn` of a `required` method | the trait's rule; each implementation's own full rule | 5.4 |

### 2.3 The §2.2 exception and the lexer

`silica-specification.md` §2.1 says Silica source is UTF-8, with ASCII for keywords, operators and punctuation, and Unicode allowed only in strings, characters, atoms and comments. §2.2 repeats the token rules. Proof metadata needs an exception.

**Proposed wording.** "Inside a `rule` declaration, from the `rule` keyword to the `end` that closes it, the symbols of the proposition set (section 8, decision (a)) are also allowed. Everywhere else the rule above applies." The exception is by region, not by file, so a stray `⊢` in ordinary code is still a lexical error of the E0001 class.

**Lexer impact.**
- A new keyword, `rule`, added to §2.2.1 (and to the keyword table the lexer uses). Any existing identifier called `rule` is then rejected as a reserved word (E1058). This must be measured on the compiler's own source and the trials before the keyword is final: a grep for `rule` as a binding, parameter, field or function name is part of Stage 5a. If there are many, pick another word (decision (a) allows this).
- A lexer mode entered at `rule` and left at the matching `end`. In the mode the lexer reads UTF-8 code points and emits one token per symbol of the set (`Γ`, `⊢`, `≤`, `∀`, ...), a rule-line token (a run of `─` of length 3 or more, U+2500), and subscript digits (`₁`...`₉`, `₀`) as part of an identifier (`e₁`).
- Atoms (`:ok`), integer literals, identifiers, `.`, `,`, `:`, `=`, `+`, `<`, `>`, brackets and braces keep their ordinary tokens. The mode adds tokens; it does not change any existing one. Only `−` (U+2212 minus) and `·` (U+00B7) replace the ASCII `-` and `*` inside a rule, as in the guide; ASCII `-` and `*` in a rule are an error (P2).
- Any code point outside the set, inside a rule, is a lexical error naming the code point (P1). Invalid UTF-8 stays E0007.
- `end` inside a rule always closes it. The set has no symbol spelled `end`, so there is no ambiguity.
- Stage 5a builds the lexer and parser table-driven (decision (k)): the introducer keywords (`rule` now), the symbol set, the attachment kinds (the kinds of declaration a rule may bind) and the region-local words are tables, not code. Decision (a) as written (the closed set of about 30 symbols, a rule only before its target, `rule` as the one introducer) governs Stage 5a. If the rules for actors need a new word (such as `accepts`) or a new attachment kind, the owner approves amending decision (a) then.
- The compiler is built by an earlier compiler. The compiler's own source must not contain a `rule` declaration until the compiler that builds it reads them. This is the same bootstrap boundary as for any new syntax; it matters for the conversion stage of the plan, which writes rules for the compiler's own functions only after the compiler that builds it reads them.

The lexer change is the only change outside the type checker and the new prover. The set of symbols is small and closed (about 30 code points), so a table lookup is enough.

## 3. The logic and its layers

The compiler decides propositions in a logic that is built in layers. Each layer is decidable on its own, each is added with its own solver and its own trials, and a proposition that needs a layer that does not exist yet is rejected with P10. Every proposition reduces to quantifier-free constraints over the layers' theories, solved by one search core with one solver per theory (section 4.3).

### 3.1 The first layer: integers, booleans, atoms and calls

| Part | Included | How it is decided |
|---|---|---|
| Integers | `int8`..`int64`, `uint8`..`uint64` variables and literals; `+`, `−`, `·` by a literal constant; `<`, `≤`, `>`, `≥`, `=`, `≠` | linear constraints; each variable carries the range of its width |
| Booleans | `boolean` variables; `∧`, `∨`, `¬`, `⇒`, `⇔`, `⊤`, `⊥` | propositional structure; the search core splits on it with conflict learning |
| Atoms | `=`, `≠`, `∈ { :a, :b }` | each atom of the program is a distinct integer constant; a set is a disjunction of equalities |
| Function calls | a call of a function (every function has a rule) | an uninterpreted result; the callee's conclusion is assumed (section 4.2); two calls with equal arguments give equal results (congruence) |

### 3.2 The later layers

| Layer | Adds | Decided by |
|---|---|---|
| 2. Records, tuples and sums (algebraic data types) | field access `s.count`; equality of two records or tuples of one type; a pattern with `=` that names the parts, `r = (:reply, v, t)`, `r = :none`; the tag of a sum | congruence closure: a record is its fields, a constructor is injective, a tag test is a tag equality |
| 3. Lists and strings as sequences | `length(xs)`; index `list_at(xs, i)`; concatenation; slice; `∀ y ∈ xs . P` and `∃ y ∈ xs . P` over the elements; the same for strings, with their length and bytes | a sequence solver, in the style of the array property fragment (lengths and indices as integers, elements as an uninterpreted function with guarded quantifiers) |
| 4. Region and reference facts | `read_ref(c)`, `buffer_length(b)`, the identity of references and buffers | congruence closure for identities, the integer solver for sizes; lifetimes stay the region checker's job |

**Lists are never nil in Silica.** There is no `is_nil` in rules. A list is empty or not by its length: `length(xs) = 0` and `length(xs) > 0`, or by the `[]` pattern in code. The facts the compiler knows about a list: `length(xs) ≥ 0`, and when `length(xs) > 0`, `length(xs.tail) = length(xs) − 1`.

Until layer 3 exists, a list in a rule is only `length(xs)` with those facts, and `list_at` and `∀ y ∈ xs` are accepted only over a list literal of known length (the elements are then listed out; this is the part of decision (b) on lists that stays). From layer 3 on, they are accepted over any list. Induction over a list is not built into the layers; it comes through lemmas (section 3.3).

### 3.3 Named predicates and lemmas

**Named predicates.** A named predicate is a pure function that has a rule, used inside other rules. A rule can then say `Γ ⊢ sorted(xs) = true` instead of repeating a quantified formula, and a predicate is written and proved once. **Decided by Lee on 2026-12-27:** a named predicate or constant is a **module-level `≜` definition written outside any rule**, for example `positive(n) ≜ n > 0`, `max_balance ≜ 1000000`, and `sorted(xs) ≜ ∀ i ∈ [0, length(xs) − 1) . list_at(xs, i) ≤ list_at(xs, i + 1)`. It is pure logic: no code and no run-time cost. It is usable in every rule of the module. It is carried in the `.iface` with the rules (decision (d)), so importing modules can use it. It is not a rule, so decision (a)'s placement is untouched. The set of registered names `ℛ` and each name's accepted set `⟦:n⟧` are definitions of the same kind, but application-wide: written once anywhere in the application and checked over the whole program ([formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 4.6). **Recursive definitions are not allowed.** Recursion needs a function with a termination measure, or a lemma. A pure function with a rule may still be used inside other rules as a call (section 4.2).

**Lemmas.** A lemma is a function that returns a proof of a proposition (the Curry–Howard reading): its type is the proposition, its body is the proof, and the compiler checks the body like any other function. A lemma about all lists is proved by a recursive function over the list, which is induction, with the recursive call as the induction hypothesis and the termination measure making it sound. A caller that needs the fact calls the lemma, and the call brings the fact into the context. There is no `assume`: a lemma that is not proved is a compile error. (Open detail: the surface syntax of a lemma and of the proposition-as-type is not yet designed; it is a Stage-level design task before the lemma stage of the plan.)

### 3.4 Every function has a rule, termination, and the floor

**Every function has a rule.** A function that has no rule is a compile error (P17 below), including a function literal, a `provided` trait method and an `impl fn`. Pure builtins and imported function declarations are given their rules by the compiler's own library of rules, not by the programmer (open detail, narrowed by decision (p): the decisions do not say how a pure builtin or a foreign (FFI) declaration gets its rule). Effectful builtins such as `wait_for_exit` get no rules and cannot occur in a rule (section 3.5). The delivery operations (`call`, `cast`, `send_after`, `call_supervisor`, casts to carriers and to registered names) and `spawn` have site rules and spawn rules instead ([formal_verification_actor_rules.md](formal_verification_actor_rules.md)). Because every callee has a rule, a call always yields the callee's conclusion; there is no case of a call that gives only its type.

**Termination.** A recursive function (directly, or through a group of functions that call each other) states a termination measure in its rule: an integer term over its parameters, written as the judgment `Γ ⊢ decreases e` among the conclusions (provisional spelling). The compiler proves two things: under the premises, `e ≥ 0`; and at every recursive call, the measure of the actual arguments is smaller than the measure of the current parameters, on the path that leads to the call. A recursive function without a measure is P18; a measure that does not decrease is P19. The proof is then total correctness: the rule holds and the function returns. Open detail: for a group of mutually recursive functions the measures are compared across the group; the exact form is not designed.

**The floor rule, until the layers exist.** Before the layers of section 3.2 and the predicates exist, a rule cannot yet be a full functional specification of most functions. For new code written in that period the floor is: the rule must contain at least one real provable claim, one that is not provable from the types alone (a range of the result, a relation between the result and an input, a property of a new state). A rule whose only conclusion is `⊤`, or a claim valid from the parameter types, is rejected (P20). The floor applies to every rule, including the rules the LLM drafts for helper functions (decision (n)); full specifications for list and record code wait for layers 5.1 and 5.2. The floor is not a goal: as each layer lands, rules written for new code should grow toward the full functional specification of the long-term target. (Open detail: how "real" is tested mechanically, and what the real claim is for a function whose result is the unit value, is not fixed; the check proposed is that the conclusion is not valid under the types of the parameters alone.)

### 3.5 What is rejected

Rejected with error P10 (not provable, outside the logic as built so far), whose message names the construct and the layer it needs:

- multiplication or division of two non-constant terms, `%` by a non-constant, and the bitwise operators (`band`, `shl` and so on). Decision (b): multiplication by constants only for now; a built-in rule that a product of two non-negative values is non-negative is a later addition;
- floating-point values and operations;
- `list_at(xs, i)` and `∀ y ∈ xs . P` over a list whose length is not known, until layer 3;
- quantifiers whose bounds are not constants, until layer 3 for sequences;
- the contents of regions and buffers, and `actor_ref` identity beyond equality (layer 4 adds references and sizes);
- any builtin that needs an effect (`monotonic_time`, `cast`, and so on) inside a rule. Effects are declared only on sequences, and a rule only calls pure functions. These builtins have no rules (decision (p)).

The rejection is the safe side: a proposition is never accepted unchecked.

### 3.6 Overflow

Silica arithmetic does not trap on overflow (`silica-specification.md` §3.4.1.3 says so for `con_time_fn`; whether every context wraps in two's complement is to be confirmed against the emitter before this section is final). A rule that reads `t.count = s.count + 1` is false for `s.count = 2⁶³ − 1` if `+` wraps. Decision (b) chose option 1 of the three ways to give a rule a meaning:

1. **Chosen.** Rules talk about mathematical integers, and the compiler adds an obligation: every `+`, `−` and `·` in a function that has a rule must be proved not to leave its width. Code that overflows is a compile error (P11) unless a premise rules it out. Since every function has a rule, this applies to every function.
2. Rules and code both use wrap-around arithmetic modulo 2ⁿ. Every statement is then true of the real machine, but the decision procedure becomes bit-vector reasoning, which is much harder.
3. Rules use mathematical integers and the compiler does not check overflow. Simple, and unsound at the edges.

Option 1 keeps the procedure on plain integers, and every rule is sound for the machine. It costs the programmer premises such as `s.count < s.limit`, which the guide's examples already contain. Decision N4 (2026-12-26) settles the details: `+ − ·` in a rule are exact integer maths, and the code's wrapping `+ - *` must be proved not to wrap, from the message premise, the role invariant or an earlier guard arm; otherwise the error names the line. As restated by Lee on 2026-12-27, a type name denotes its range as a set of integers, so "does not overflow" is `a + b ∈ int64` and "overflows" is `a + b ∉ int64`; `min T` and `max T` are the ends of the range. Wrapping stated in a rule is `t.x ∈ int64 ∧ t.x ≡ s.x + n (mod 2⁶⁴)`. Saturating is `t.x = min(s.x + n, max int64)`, or one arm per case. Down on overflow is one arm with `∈ int64` and one with `∉ int64 ⇒ f(…)↑`. Failure is `t↑` (undefined) and `t↓` (defined); no reason appears in a rule, because the guard says why. The names `saturating_*_T` and `down_on_overflow_*_T` are Silica builtins and stay in code, not in rules. A domain bound tighter than the type is an explicit arm (a refusal reply with `↓`, or `↑`); every arm states `↑` or `↓`. Guards join with `∧`; there is no chained `⇒`. Code that wraps on purpose is therefore written with the builtins, or proved not to wrap.

## 4. Checking

### 4.1 Always on, and what an unproved proposition is

Every compile checks every rule it contains. A proposition that is not proved is a compile error, in all modes, with no flag to turn it off and no run-time fallback. A proposition outside the logic is also an error (P10), not a warning. A rule that is checked and proved leaves no trace in the generated code.

Enforcement of "every function has a rule" is a switch that is turned on only after all existing code has rules (decision (f), scope). Until the switch, a rule that is written is checked exactly as above, and a function without one is accepted; the floor rule of section 3.4 applies to the rules that are written.

### 4.2 Verification conditions over the SIR

The generator works on the SIR of a function (lexically nested lets and case arms), after type checking and before region and effect analysis, in the type checker's phase. One verification condition (VC) is made per obligation, and the obligations are:

For a function `f` with rule `R` (premises `P₁..Pₙ`, conclusions `C₁..Cₘ`, and a measure `μ` if `f` recurses):

1. Start with the facts of the parameter types (integer ranges, `length ≥ 0`, and the list facts of section 3.2) and the premises `P₁..Pₙ`.
2. Walk the body. Each binding gives a fresh variable and an equality with its value. Each `case` splits into one branch per arm; the arm's pattern or guard is added to the facts of that branch (the path condition). Each arithmetic operation adds its overflow obligation (section 3.6).
3. At each call `g(a₁..aₖ)`: **generate** an obligation that each premise of `g`'s rule holds for the actual arguments (error P3 names `g`, the premise and the call site); **assume** the conclusions of `g`'s rule for the result variable. The result is otherwise uninterpreted, with congruence: two calls with equal arguments give equal results.
4. At a call that is recursive (the callee is `f` itself or in `f`'s recursion group): also **generate** the obligation that the measure of the actual arguments is smaller than the current measure (P19), and that the measure is `≥ 0` on entry under the premises (P19).
5. At each branch result (the value of the function), generate one obligation per conclusion `Cⱼ`: the facts of the branch imply `Cⱼ` (error P4 names `f`, the conclusion and the branch).

A function literal is a function: it is checked once, for its own rule, with its captured values as facts.

Each obligation is a closed implication: facts imply goal. The goal is negated and given to the decision procedure; unsatisfiable means proved. A satisfiable negation is a failure.

A function is checked once, for its own rule. A call site uses only the callee's rule, never the callee's body, so the cost of a program is the sum of the cost of its functions, not a product. A recursive call uses the function's own rule as the assumption, which is sound because the termination obligation of step 4 makes the proof total.

### 4.3 The decision procedure and its budget

Decision (g) fixes the design. It has three parts.

**A search core for the boolean structure.** A DPLL(T)-style search: the propositional structure of the VC (the disjunctions of `case` paths, `∨`, `⇒`) is searched by a core with conflict learning, not by splitting exhaustively into conjunctions. The core asks the theory solvers whether a set of literals is consistent, and learns a clause from each conflict.

**Theory solvers, all modules of the compiler.**
- The **Omega test** for integers: exact elimination of equalities, unit-coefficient elimination, dark and grey shadows added when a trial needs them. It works on integers with no rational arithmetic, is exact on the bounded integers, has no external dependency, and fits one module. The compiler has 64-bit integers only; an overflow-checked integer routine is needed under it for intermediate sums.
- **Congruence closure** for uninterpreted calls, records and sums: equal arguments give equal results, a constructor is injective, a field of a constructed record is the argument.
- A **sequence solver** for lists and strings, added with layer 3.

The solvers cooperate by **Nelson–Oppen-style equality exchange**: each solver reports the equalities between shared terms that it can derive, and the others take them as facts.

**Build order.** The core with the Omega test and congruence closure first (stage 5 of the plan); the record and sequence solvers as their layers land.

**A hard budget per proof.** Each VC has a limit on search steps, constraints and variables. Over the limit the VC fails with its own error (P12, "too complex to decide; split the rule or the function"), never with a guess. Every VC is solved in a region that is freed afterwards, so the peak memory is the largest single VC, not the sum.

**Whole-build targets per layer.** Each layer has a compile-time and a memory target for a whole build, measured on the compiler's own build with its rules (on the Mac). The targets are set when each layer is built, from the measurement of the layer before it, and a layer is finished only when its targets are met. There is no "rule-free program" baseline: once the conversion is done every function has a rule, so the baseline is the compiler with its rules. The numeric targets are not decided here. The Raspberry Pi 5 limit on whole-compile memory is the outer bound.

**What the failure shows.** The first version reports the failing facts and the goal; concrete counter-example values come later, once the solvers can rebuild a model.

### 4.4 Errors the LLM can act on

Every proof error names: the rule, the target (function, function literal, behaviour, message), whether a premise, a conclusion or the measure failed, which one (its number and its text as written), the source position of the call site or branch, the facts known there (path condition), and the goal. Counter-example values in program values are added later (section 4.3). The text for a failed premise at a call site is the one shown in the guide ("rule `clamp`, premise 3 `lo ≤ hi`, values `max`, `min`"). A rule that cannot be parsed or is outside the logic says which symbol or construct and why.

## 5. What a rule can be about

### 5.1 Functions and function literals (step 5b)

As section 4.2. A function body is checked against its rule; a call is checked against the callee's rule. Every function has a rule and a recursive one has a termination measure (section 3.4). A function literal is a function and carries its own rule, placed directly before it (section 2.2).

A call through a function value (a parameter of type `fn(int64) -> int64`) calls a function the compiler may not be able to name. Its rule is the rule carried by the value; how a function type carries a rule is an open detail that no decision fixes. Where the called literal is known at the call (a literal bound to a name and called there), its own rule is used.

### 5.2 Actor behaviours (step 5c)

A behaviour is a function from a message and the old state to a reply and a new state, so its rule is a function rule (as in guide Examples 2 and 3), plus the checks that use the actor structure. Decision (c) fixes when the state invariant holds. The full design for actors is in [formal_verification_actor_rules.md](formal_verification_actor_rules.md): a role rule (invariant, `accepts` clause, and per message a premise and a conclusion; a call behaviour states its reply as `ρ⟨r⟩` on the reply channel `ρ`, with the new state `t`), typed references, a rule for every site that delivers a message, and a rule for every spawn.

- **Spawn.** Every `spawn` (and `spawn_registered`, `spawn_device` and the other spawn forms) of a behaviour that has a rule has a spawn rule. The initial state must meet the invariant. The accepted set of the resulting reference must be covered by the behaviour's `accepts`. A registered spawn must cover the name's application-wide set `⟦:n⟧` and uses `ν` once.
- **End of every behaviour.** The conclusion about the new state is proved for every branch of the behaviour. The pair (state premise at spawn, state conclusion at each step) is an inductive invariant, with the start of the induction at spawn. The compiler checks both halves and states no induction itself.
- **Sites.** Every `call`, `cast`, `send_after`, `call_supervisor` and cast to a carrier or a registered name has a site rule. It owes the receiver's message premise at the site. After a `call`, the receiver's reply conclusion is assumed at the sender, on the value received on the private reply channel (`ν ρ . a⟨m, ρ⟩ ∧ ρ(r)`); the behaviour's rule states that reply as `ρ⟨r⟩`. A send by registered name has the premise `m ∈ ⟦:n⟧` and no `ν`; a `call` by name still uses the fresh reply channel `ν ρ`. A `send_after` site concludes only `□<d ¬ a⟨m⟩`.

The invariant holds over the state at every dispatch boundary: at spawn, between dispatches, and after a restart (checked through the child spec). Nothing is claimed within a dispatch. State release (§15.1.1.2), evacuation and compaction move or copy state without changing any value, so invariants over values are unaffected by them. A `hot_swap` keeps the state and replaces the behaviour, so the new behaviour's state premises must follow from the old behaviour's conclusions. The semantics of the state across a swap are to be checked against the `hot_swap` specification before step 5c.

**Plan placement.** Step 5c is "typed actor references, site rules and spawn rules", merged with the state invariant and spawn part of 5c. It comes after 5b.

`actor_ref` is untyped today, and nothing in the compiler ties a `cast` target to the behaviour that runs there. The new design types the reference (`actor_ref call accepts M end` or `actor_ref cast accepts M end`), so the accepted set is a type fact at every site.

### 5.3 Supervisors and child specs (step 5d)

A supervisor's `init` returns the flags and the child list. The rule on `init` (guide Example 4) is checked as a function rule, and in addition:

- For each child spec in the returned list whose `behavior` field names a function that has a rule, the `initial_state` must meet that rule's state premises. Because a restart starts the child from its `initial_state`, this makes every restart start valid.
- A child spec whose `behavior` is not a named function (a computed function value) cannot be resolved; if the child's behaviour has a rule that requires a premise, this is an error (P9) and the programmer names the function. Since every behaviour has a rule, a premise-free rule is the only case that is not an error.
- The same applies to `add_child` and the dynamic spawn forms: the premises are obligations at the call.

### 5.4 Traits (step 5d)

Decision (h), option C. Every `impl fn` states its own full rule.

- A rule on a `required` method is the trait's rule. Each `impl fn` of it carries its own full rule, directly before it. The implementation's rule **may not add premises** (a caller that holds only the trait cannot know which implementation runs; a premise added is P15), and its **conclusion must imply the trait's** conclusion; it may be stronger (a conclusion that does not imply the trait's is P16).
- Each `impl fn` body is checked against its own rule like any function.
- A caller that knows the concrete type sees the implementation's rule. A caller that sees only the trait (`shape@area(s)`) sees the trait's rule.
- A rule on a `provided` method is proved once, from the rules of the `required` methods it calls, and holds for every implementing type. Inside the proof the `required` method is an uninterpreted function with the trait's conclusion assumed.

### 5.5 Across modules, through the `.iface` (step 5e)

Decision (d), option A. Each module has an `.iface` file; for `inline_fn` and `con_time_fn` it already carries a record of the body or the kind. Every exported function, message and trait method carries its rule, premises and conclusion, in the `.iface`, as a record the importing module reads. The importing module assumes the conclusion and owes the premises at its call sites, without seeing the body. The termination measure is not exported (an importer needs only that the function returns, which the proof gives). A changed rule changes the `.iface`, which the build already treats as a change of the module's interface, so dependents are rebuilt. The record format is extensible from the start, so a later record kind can be added without changing the records of rules.

A stale or unreadable record gives the same style of error as an `inline_fn` whose record is missing (P13). The `.iface` is written by the compiler after the module is proved, so what an importer reads has been proved; a hand-edited `.iface` is outside the guarantee, as it is today for types.

## 6. Error codes and the Stage 6 changes

### 6.1 Error codes (provisional)

Numbers are not chosen: they are assigned in Stage 5a from the free codes in the error list, and the codes below stay provisional until then. The labels are for this document only. Each error names the rule, per section 4.4.

| Label | When |
|---|---|
| P1 | a code point outside the proposition set inside a `rule` (lexical) |
| P2 | an ASCII spelling (`-`, `*`, `<=`, `->`) where the set requires the symbol |
| P3 | a premise of a callee's rule is not proved at a call, a spawn, a cast, a call, a send_after or a child spec |
| P4 | a conclusion of the function's own rule is not proved on some branch |
| P5 | a rule names no function, behaviour or message of the module, or does not match the declaration that follows it |
| P6 | two rules for one target |
| P7 | a name in a rule that is not a parameter and not bound in the rule |
| P8 | a type judgment in a rule disagrees with the signature |
| P9 | a child spec's behaviour cannot be resolved and its rule has premises |
| P10 | the proposition is outside the logic built so far (names the construct and the layer it needs) |
| P11 | an arithmetic operation may leave its width |
| P12 | the VC is over the decision budget |
| P13 | the `.iface` of an imported module has no usable rule record for a function that has one |
| P14 | a malformed rule (a missing line, name, `end`, or judgment; or a rule followed by no declaration) |
| P15 | an `impl fn` rule adds a premise the trait's rule does not have |
| P16 | an `impl fn` rule's conclusion does not imply the trait's conclusion |
| P17 | a function or function literal has no rule (once enforcement is on) |
| P18 | a recursive function has no termination measure |
| P19 | a termination measure is not provably non-negative on entry, or does not decrease at a recursive call |
| P20 | a rule has no real provable claim (only `⊤` or a claim valid from the types alone): the floor rule |

### 6.2 Documents for Stage 6

- `silica-specification.md`: §2.1 and §2.2 exception text (section 2.3 above); `rule` in §2.2.1; a new chapter for propositions (syntax, the layers of the logic, the checking rules, termination, the errors) placed after the last numbered chapter; a pointer from the function declaration chapter (§3.4), the function literal section (§3.3.6), the actor chapters (§15.1, §15.4), the trait chapter and the module chapter (§19) to it; the `.iface` record format in §19.
- `silica-formal-verification-specification.md`: a "Layer 2: propositions" section with the judgment forms and the VC rules of section 4.2 written in the same inference-rule notation.
- The error list (the `error_codes.md` the plan names; its location is to be found at Stage 6) gets the final codes.
- `how_to_write_code_with_proofs.md`: updated to the final syntax and symbol set.
- `proof_symbol_input/`: the README table and the editor files follow the final symbol set (minus `rec` and `↦` for program rules).
- `docs/learn-silica.md`: a section on writing rules.
- `docs/` pages name no compiler version numbers (standing rule).

## 7. Trials plan (not written until the stages are reached)

Suites are `formal_verification_propositions_*_addition`, grouped by the stage structure of Part B of the plan, with the compile-failure trials in their own directories. Each trial has its expected output or error golden; goldens come from real output. All fail until the stage that builds them. Each group is finished when it passes on the Mac; the rest of the targets follow the rollout stage (the owner's instruction for now: build and test only on the Mac).

| Stage | Group | Accepted trials | Breaking trials |
|---|---|---|---|
| 5a | syntax | a rule directly before a function parses and has no effect on the program; a rule before a function literal parses; each symbol group parses | missing rule line, missing name, missing `end`, ASCII spelling of a symbol, unknown code point, a rule for no target, a rule placed after its function, two rules for one target, a name that is not a parameter |
| 5b | core: functions, `clamp` | the guide's `clamp` and a call with `0, 100`; a recursive function with a measure | a call with `max, min`; an arm that returns a value out of range; a missing arm; a recursive function without a measure (P18); a measure that does not decrease (P19); a function without a rule once the switch is on (P17); a rule with only `⊤` (P20) |
| 5b | core: one per symbol group | comparison and chained `≤`; arithmetic with constants; each logic symbol; `∈` with ranges and atom sets; list length and the list facts; atom equality; a rule on a function literal | the same property with a wrong constant; a non-linear product (P10); a bitwise operator (P10); an unbounded quantifier (P10); an overflowing `+` (P11); a VC over the budget (P12) |
| 5c | actors: counter | spawn with a valid state; `:increment` guarded by the limit; `cast` of `:reset` | `:increment` without the guard; `spawn` with `{ count: 5, limit: 3 }`; a `cast` of an atom outside the set |
| 5c | actors: account | `call` with `(:withdraw, 50)` against the message rule; a `case r of` with the two arms and no catch-all | `(:withdraw, n)` with `n > 0` unproved; a `:refused` arm that changes the balance |
| 5d | supervisor | the guide's `bank_supervisor` | `opening_balance: -5`; `allowed_restart_count: 4`; a child whose `initial_state.balance` can be negative; an unresolved child behaviour (P9) |
| 5d | traits: `Shape` | an `impl fn area` with its own rule that implies the trait's; a stronger conclusion; `is_larger_than` proved once | an `impl` that adds a premise (P15); an `impl` whose conclusion does not imply the trait's (P16); the rectangle product before the product rule exists (P10) |
| 5e | modules | a rule proved in one module, relied on in another (call with the premise proved; use of the conclusion); a changed rule rebuilds the dependent | the importer fails to prove the premise; an `.iface` without the rule record (P13) |
| records layer | records, tuples, sums | equality of records, a pattern naming parts, a sum tag test, injectivity of a constructor | a conclusion that needs a field the record does not set |
| sequences layer | lists and strings | `length` after `tail`, index within bounds, `∀` over the elements of any list, concatenation and slice lengths | an index not proved in bounds; a `∀` that one element violates |
| predicates and lemmas | named predicates and lemmas | a rule using a predicate; a lemma proved by recursion over a list and used by a caller | a lemma without proof; a lemma whose recursion does not terminate (P19) |
| conversion | a sample of converted code | the compiler's own functions with rules, built by the compiler that reads them | a converted function whose rule the body does not meet |
| enforcement | the switch | every suite with rules passes with the switch on | a function with no rule (P17) |

The 5c rows about message premises (the `cast` of an atom outside the set, the `call` with `(:withdraw, 50)`, `(:withdraw, n)`) turn green with the typed references and site rules, which are merged with 5c. The trials for the site rules and spawn rules are planned with the final `accepts` syntax; none are listed here.

Counts are fixed when the trials are written. Each stage is a PLAN_TRACKER row with its trial count and the number passing.

## 8. Owner decisions

Entries (a) to (h) were decided by Lee on 2026-12-24 and entries (i) to (p) on 2026-12-25. The options are kept for the record. On 2026-12-26 Lee reset the design for actors: see [formal_verification_actor_rules.md](formal_verification_actor_rules.md). It replaces decision (e), reverses decision (p) for the delivery operations and spawn, and folds decision (c) into the spawn rule.

### (a) The exact symbol set, the keyword and where the rule sits relative to its function — decided (Lee, 2026-12-24)

**Decision.** The symbols are the guide's set minus `rec` and `[x ↦ e]`. A rule is introduced by `rule` and closed by `end`. A rule sits only directly before the function, behaviour or message it describes: not after it, not on either side. Every judgment begins with `Γ`, so the guide's Example 1 is fixed. The type judgments for parameters are optional and are checked against the signature.

**Amendment (Lee, 2026-12-27).** `ν` added for creation in spawn rules; `⟦a⟧` (the accepted set), `a⟨m⟩` (message delivered) and `⊆` (subset) added for the rules for actors. `∅` (the empty set) added the same day; non-empty is written `S ≠ ∅`. Booleans are unchanged: `⊤` and `⊥` are propositions, `true` and `false` are values compared with `= true` or `= false`, and a boolean term does not stand as a proposition by itself. `ν` is a binder in the same form as `∀` and `∃`, and its meaning includes freshness (see [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 5).

**Amendment (Lee, 2026-12-27, send_after and call replies).** `□` (always) with a time-window subscript added, as `□<d ¬ a⟨m⟩` (metric temporal logic: `m` is not delivered to `a` before `d`). The input form `x(y)` added (the π-calculus input prefix, "receive `y` on `x`", binding `y`); `ν` and `⟨ ⟩` are reused. A call site rule concludes `ν ρ . a⟨m, ρ⟩ ∧ ρ(r) ∧ …`. The reply is written `ρ⟨r⟩` in the behaviour's role rule (Lee, 2026-12-27): `ρ` names the reply channel that arrived with `msg`. Rejected: `◇≥d` (false when the timer is cancelled), the code's binding name for the reply, and a `reply(a, m)` term. An old untyped `actor_ref` has an unknown `⟦a⟧`, so its site rules fail; they are allowed only behind the conversion switch, as with decision (f) and answer 10 (no universe set, no `:dynamic`). See [formal_verification_actor_rules.md](formal_verification_actor_rules.md).

**Amendment (Lee, 2026-12-27, named definitions).** Named predicates and constants are module-level `≜` definitions written outside any rule (section 3.3). They are not rules, so the placement rule of this decision does not apply to them. They are not recursive. `≜` is the same symbol as in a role rule's accepted set.

**Amendment (Lee, 2026-12-27, placement, definedness, typing and units).** Site rules and spawn rules sit inside the rule of the enclosing function, after its conclusions, as nested `rule … end`; a nested rule has no key and is written `rule` … `end`; the checker matches it to a site by the term its conclusion states; an error names the function and the term (`pay: a⟨:deposit⟩ has no rule`). This does not change "a rule sits directly before its function". Every arm of a role rule states `↑` or `↓` for the behaviour term; there is no strictness convention, and an arm with neither is a compile error. For every integer type `T`, `x : T` implies `x ∈ T` as a built-in fact; `e ∈ T` on an exact expression is only a range claim, and the converse does not hold as typing. Time bounds carry their SI unit with the number: `□<500ms` (also `s`, `µs`); the prover converts to one base unit.

**Amendment (Lee, 2026-12-27, products).** `×` (Cartesian product) added. An accepted set holds the messages themselves: `⟦account⟧ ≜ ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance}`. A bare atom is a one-element set, so `(:deposit, 50) ∈ ⟦account⟧` and `:balance ∈ ⟦account⟧` are literal membership, and a site premise for a message with a payload is `(:deposit, n) ∈ ⟦a⟧`. A record message with the same field types in the same order is in the same product set. See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 2.

**Amendment (owner, 2026-12-28, supervisors).** Supervisors only manage their children (start, stop, restart, through the runtime); they never send data to them. (1) `call_supervisor(sup, m)` is an ordinary call: premise `m ∈ ⟦supervisor⟧` plus any message premise, conclusion `ν ρ . sup⟨m, ρ⟩ ∧ ρ(r)`, matched by that conclusion. (2) A child spec in `init` gets an ordinary spawn rule nested in `init`'s rule, matched by `ν a . a : actor_ref call accepts ⟦worker⟧ end`; the premises are that the child's `initial_state` meets the worker's invariant and that the behaviour covers its set. Every restart starts from the same `initial_state`, so this one proof covers every restart. (3) `:get_child` returns a reference of type `actor_ref cast accepts ∅ end`: it names the child (it can be compared, monitored or passed to `:terminate_actor`) but every send site through it fails, because `m ∈ ∅` is false. Senders reach a child only by a registered name or a reference handed out from a spawn rule. See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), sections 3, 4.4 and 5.

**Amendment (Lee, 2026-12-27, integers and failure).** `↑` (undefined), `↓` (defined), `≡` with `(mod m)` (congruence), and the words `min` and `max` added. `≜` ("is defined as") added the same day: the accepted set is a definition, the first line inside a role rule, with no `Γ ⊢`, as `⟦account⟧ ≜ { … }`. A type name denotes its range as a set of integers (`int64 = [−2⁶³, 2⁶³)`). `↑` and `↓` are Kleene's partial-term arrows and replace `fails(reason)` in rules. `∪` (union) added the same day, with the decision that the language-provided actors (carriers, storage carriers, the supervisor) get their accepted sets as one `≜` definition per kind in the standard library, message premises written once, checked like user actors (see [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 4.5).

**Options for the record.** Symbols: A the guide's set; B the guide's set minus `rec` and `[x ↦ e]` (chosen); C plus symbols such as `≡` or `⊆`. Introducer: A `rule … end` (chosen); B none, the lexer entering at the first rule-line glyph; C `rule name … end`. Placement: A before (chosen, and only before); B after; C either side. The grep for existing identifiers called `rule` stays part of Stage 5a (choose another word if there are many).

### (b) The boundaries of the decidable fragment, including overflow — decided (Lee, 2026-12-24), reopened in part by the long-term target

**Decision.** Overflow, option 1: mathematical integers, and an overflow obligation on every `+`, `−` and `·` in a function that has a rule, error P11 unless a premise rules it out. Multiplication: by constants only for now; a built-in rule that a product of non-negative values is non-negative is a later addition, and the `Shape` trial uses a form without a product until it exists. Lists: `length`, `list_at` as an uninterpreted function with congruence, bounded quantifiers only over constant-length (literal) lists, no induction. Calls: uninterpreted results with congruence, the callee's conclusion assumed.

**Reopened by the long-term target.** The list part is superseded from layer 3 on: lists and strings become sequences with index, concatenation, slice and `∀`-element over any list, and induction comes later through lemmas (section 3.3). Lists are never nil, so `is_nil` is not part of the logic.

**Options for the record.** Overflow: 1 mathematical integers with an obligation (chosen); 2 modular arithmetic; 3 mathematical integers without a check. Multiplication: (i) constants only (chosen); (ii) a product of two non-negative values is non-negative as a built-in rule (later); (iii) full non-linear, out. Lists: (i) length only; (ii) `list_at` uninterpreted and literal-list quantifiers (chosen for now); (iii) induction over lists (now through lemmas).

### (c) Actor invariants against state release and restarts — decided (Lee, 2026-12-24)

**Decision.** Option A: the invariant holds over the state at every dispatch boundary: at spawn, between dispatches, and after a restart (checked through the child spec). Nothing is claimed within a dispatch. `hot_swap` requires that the new behaviour's rule premises follow from the old behaviour's conclusions; the `hot_swap` specification is checked before step 5c. Plus B's documentation sentence: release, evacuation and compaction preserve values. Option C is out until the inspection chapter settles what is exposed.

**Options for the record.** A dispatch boundaries (chosen); B as A plus a documentation statement about release and compaction (its sentence added); C also on the state a supervisor reports or inspection exposes (out for now).

### (d) Whether other modules see a proved conclusion through the `.iface` — decided (Lee, 2026-12-24)

**Decision.** Option A: every exported function, message and trait method that has a rule carries it, premises and conclusion, in the `.iface`. Importers assume the conclusion and owe the premises. A changed rule changes the interface.

**Options for the record.** A always (chosen); B opt-in with an `export` marker; C never.

### (e) Where a message precondition binds — decided (Lee, 2026-12-24), replaced (Lee, 2026-12-26)

**Replaced.** The message premise now belongs to the receiver's role rule and is owed at each site by a site rule matched by the term its conclusion states ([formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 4). The record of the earlier decision follows.


**Decision.** Option (i): a message rule is bound to the message type and is checked at every `cast`, `call` and `send_after` of that message, whatever the receiver. The behaviour's rule covers the state and the reply. Revisit with typed `actor_ref` later.

**Options for the record.** (i) the message type (chosen); (ii) the receiving behaviour, where the receiver is statically known; (iii) a typed `actor_ref`, a language change.

### (f) Functions without rules, recursion, and the trust escape — decided (Lee, 2026-12-24)

**Decision.**
1. Every function must have a rule, including lambdas and function literals. This replaces the earlier text that a callee without a rule gives only its type.
2. Recursion: a termination measure (a decreasing integer) is required in the rule, so a proof is total correctness.
3. There is no `assume` and no trust escape.

**Scope (Lee, 2026-12-24).** Option A: the requirement is everywhere, not opt-in and not by a pragma. Enforcement lands only after all existing code has rules: the compiler (about 27,000 functions), the standard library (about 2,200) and the trials (about 46,000). Option C (a mechanical `⊤`-only rule written for every function) is rejected.

**Options for the record.** Calls: A only the type is known (replaced); B the compiler infers a conclusion (rejected earlier). Recursion: A partial correctness; B a measure (chosen). Escape: A none (chosen); B an `assume` form. Scope: A required everywhere, enforcement after conversion (chosen); a pragma; C `⊤`-only mechanical rules (rejected).

### The long-term target — adopted (Lee, 2026-12-24)

**Decision.** Every rule is a full functional specification: for a function, the result against the inputs; for a behaviour, the state change. The logic grows in decidable layers: integers (done), then records, tuples and sums (algebraic data types), then lists and strings as sequences (length, index, concatenation, slice, `∀`-element, in the style of the array property fragment), then region and reference facts. Named predicates (pure functions with rules, usable in rules) and lemmas (functions returning proofs, Curry–Howard) give induction with no `assume`. Modules stay independent through the `.iface`. The sequence and record layers and the predicates are built before the large conversion, so each rule is written once; until they exist, the floor is option 2: a rule needs at least one real provable claim. Each layer has a compile-time and memory budget in the design (section 4.3).

**What this reopens.** The list part of decision (b) (sequence reasoning), and induction (later, through lemmas).

### (g) The decision procedure and its budget — decided (Lee, 2026-12-24)

**Decision.** A DPLL(T)-style search core for the boolean structure (conflict learning, not exhaustive splitting), with theory solvers: the Omega test (integers), congruence closure (uninterpreted calls, records, sums), and a sequence solver later (lists and strings). The solvers exchange equalities in the Nelson–Oppen style. All are modules inside the compiler. A hard per-VC budget (search, constraints, variables) with its own error P12, never a guess. A whole-build compile-time and memory target per layer, measured on the compiler's own build with its rules, on the Mac. The per-VC region is freed, so the peak is the largest VC. A failure reports the failing facts and the goal first; counter-example values come later. Build order: core, Omega test and congruence closure first; the record and sequence solvers as their layers land.

**Options for the record.** Fourier–Motzkin with tightening; the Omega test; simplex with branch-and-bound (a pure option B draft; the decision builds the Omega test into a larger search design).

### (h) What a trait implementation may change — decided (Lee, 2026-12-24)

**Decision.** Option C: each `impl fn` states its own full rule. It may not add premises. Its conclusion must imply the trait's (it may be stronger). A caller with the concrete type sees the implementation's rule; through the trait, the trait's rule. A provided method is proved once, from the trait's `required` method rules.

**Options for the record.** A no change to premises, conclusions may be strengthened; B an `impl` has no rule of its own; C an `impl` states its own rule that implies the trait's (chosen).

### (i) Who writes the rules: oversight, one rule per function — decided (Lee, 2026-12-25)

**Decision.** Two tiers, as clarified by the owner: the engineer oversees rule writing; it is not a strict separation of roles. The engineer may write any rule; the LLM drafts the rest; the engineer reviews. There is one rule per function, so decision (a) is unchanged. No mechanism protects engineer-written rules: the compiler treats all rules alike, nothing marks a tier, and the tiers are a description of oversight, not a compiler or process boundary. Every rule is proved, so decision (f) is unchanged. Typically the engineer writes role rules and the rules for computation that matters, and the LLM drafts the rules for helper functions. "Specification first" holds for the rules the engineer writes; a helper's rule may be drafted with its code.

**Options for the record.** A two tiers with the engineer writing only specification rules and the LLM the function rules (taken as an oversight description, not a boundary); B one tier, the engineer and the LLM write all rules (the nearest to the outcome, with the engineer overseeing); C two tiers for actor code only. Rules per target: (1) one rule per target, the tier decides only the author (chosen); (2) two rules per target, an abstract one and a concrete one, with an implication proof (rejected); (3) the engineer's rules in a separate file; (4) a tier marker on each rule. The record of authorship: (1) authorship is a process rule, not a compiler rule, and the engineer decides what matters per project (chosen); (2) a compiler marker for the engineer's rules; (3) "matters" defined by a list such as every exported function.

### (j) When the actor rules come — decided (Lee, 2026-12-25), restated (Lee, 2026-12-26)

**Decision.** The rules for actors are adopted after Stage 5b. The order is 5a (table-driven syntax), 5b (the core prover), 5c (the state invariant and spawn, merged with typed actor references, site rules and spawn rules), then 5d, 5e, 5.1 and the rest as planned.

**Options for the record.** A adopt before 5a starts; B adopt after 5b (chosen); C do not adopt.

### (k) Stage 5a builds the syntax table-driven; decision (a) is amended later — decided (Lee, 2026-12-25)

**Decision.** Stage 5a keeps decision (a) as it stands for now but builds the rule syntax table-driven: introducer keywords, the symbol set, attachment kinds and region-local words are tables. The owner approves amending decision (a) if the rules for actors need a new word or attachment kind.

**Options for the record.** (1) Table-driven now, amend (a) later (chosen); (2) hard-code the closed set and redo it later.

### (l) The rule name of a function literal — decided (Lee, 2026-12-25)

**Decision.** The name of the binding when the literal is bound; an author's label, unique in the enclosing function, when the literal is inline. An error prints `enclosing_function/name`. This closes the open detail on how a lambda's rule is named.

**Options for the record.** A the binding's name when bound, a label when inline (chosen); B always an author's label; C a name made by the compiler from the source position.

### (m) Integers under oversight — decided (Lee, 2026-12-25)

**Decision.** Decision (b) stands: mathematical integers, ranges from the signature, and an overflow obligation on every `+`, `−` and `·`. The rule is the function's rule, so it already has the ranges of the signature in Γ. Restated as N4 on 2026-12-26 and again on 2026-12-27 (plain-logic notation): see section 3.6.

**Options for the record.** (1) Keep (b) (chosen); (2) rules over unbounded integers with a separate refinement proof (needs two rules per target, rejected in (i)); (3) the engineer states widths.

### (n) The floor rule applies to every rule — decided (Lee, 2026-12-25)

**Decision.** The floor rule (P20) applies to every rule, including those the LLM drafts for helper functions. Full specifications for list and record code wait for layers 5.1 and 5.2.

**Options for the record.** (1) Every rule alike (chosen); (2) the floor for the engineer's rules only, so helper rules could be `⊤` (this is the mechanical `⊤` rule that decision (f) rejected); (3) every rule, with an exemption for helpers that only forward to a function that has a rule.

### (o) Plan order and the `.iface` format — decided (Lee, 2026-12-25)

**Decision.** Stage 5c keeps the state invariant, the spawn obligation and the child-spec check, and is merged with typed references, site rules and spawn rules right after 5b (decision (j)). The format of the `.iface` rule records (Stage 5e) is extensible, so a record kind can be added later.

### (p) Effectful builtins get no rules — decided (Lee, 2026-12-25), reversed in part (Lee, 2026-12-26)

**Decision.** The effectful builtins (`spawn`, `call`, `cast`, `wait_for_exit`) got no rules. **Decision B4 is reversed** for `call`, `cast`, `send_after`, `call_supervisor`, casts to carriers and to registered names, and for `spawn`: each such site has its own rule (site rules and spawn rules, [formal_verification_actor_rules.md](formal_verification_actor_rules.md)). Other effectful builtins, such as `wait_for_exit`, still get no rules and cannot occur in a rule. The open detail on builtin rules covers pure builtins and FFI declarations.

### Open details no decision fixes

These are left for the owner and are marked in the text. Decision (l) closed one (the name of a function literal's rule), decision (p) narrowed one (builtin rules), and decision N4 closed one (overflow on purpose). These remain:

- How a function type carries a rule, for a call through a function value (section 5.1).
- How a pure builtin or a foreign declaration gets its rule (section 3.4). Effectful builtins have no rules (decision (p)).
- The surface syntax of a lemma and of a proposition as a type (section 3.3).
- The spelling and form of the termination measure for a group of mutually recursive functions (section 3.4).
- How a message type is named for a rule, and the rule for a message that is a bare atom (section 5.2).
- The mechanical test for the floor rule and the real claim for a unit-returning function (section 3.4).
- The numeric compile-time and memory targets per layer (section 4.3).

The open details of the rules for actors are in [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 11.

**Amendment (Lee, 2026-12-28, private sets).** `ₛ` (subscript s) added: `⟦b⟧ₛ` is the private set of a behaviour, `⟦b⟧` plus the messages its actor sends only to itself, defined on the second line of the rule, as `⟦store⟧ₛ ≜ ⟦store⟧ ∪ {:drain} ∪ {:step}`. References created by spawn carry `⟦b⟧`; sends made directly through `self()` owe `m ∈ ⟦b⟧ₛ`; `self()` passed in a message or stored has the public type. The cover check runs over `⟦b⟧ₛ`. With no `ₛ` definition, `⟦b⟧ₛ = ⟦b⟧`. See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), sections 2 and 4.1.
