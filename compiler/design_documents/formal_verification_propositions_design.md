# Programmer-written propositions: design

Status: the owner decisions (a) to (h) were made on 2026-12-24 and (i) to (p) on 2026-12-25; all are recorded in section 8. The body of this document follows them. Section 9 describes the protocol layer, which is planned after Stage 5b and merges the protocols and role rules proposal into this design. This is the Stage 4 document of [formal_verification_plan.md](formal_verification_plan.md). The syntax below is the agreed shape; details that no decision fixed are marked "open detail" where they occur and are listed at the end of section 8. No trials are written yet (section 7 only plans them).

The notation and workflow are shown in [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md). The rules the compiler already enforces are in [silica-formal-verification-specification.md](silica-formal-verification-specification.md).

## 1. Goal and scope

**What Part B adds.** Part A makes the compiler enforce the rules of the formal-verification specification (products, recursive types, regions, state release). Part B lets the programmer state their own propositions about a function, an actor behaviour, a message, a supervisor or a trait, and makes the compiler prove them on every compile. The compiler proves; there is no proof file, no external solver and no proof checker to run.

**Intent.** The engineer oversees the writing of the rules, working with their LLM, and the rules come before the code. The engineer may write any rule; the LLM drafts the rest; the engineer reviews. Typically the engineer writes the protocols and role rules (section 9) and the rules for computation that matters, and the LLM drafts the rules for helper functions together with the code. The LLM generates the code from the rules. The compiler proves the code meets every rule, whoever wrote it. This is a description of oversight, not a compiler or process boundary (decision (i)): the compiler treats all rules alike, nothing marks a rule as engineer-written, and no mechanism protects one except review. So the notation must be exact enough for an LLM to read and write, and every failure must say which premise or conclusion failed and why (section 4.4).

**Long-term target (adopted 2026-12-24).** Every rule is a full functional specification: for a function, the result in terms of the inputs; for a behaviour, the change of state and the reply. The logic that states and proves such rules grows in decidable layers (section 3.2): integers, then records, tuples and sums, then lists and strings as sequences, then region and reference facts. Named predicates and lemmas (section 3.3) let a rule be written once and reused, and give induction without any `assume`. Modules stay independent through the `.iface` (section 5.5). The layers and the predicates come before the large conversion of existing code, so each rule is written once; until the layers exist, the floor rule of section 3.4 applies to new code.

**Every function has a rule.** Every function, including every function literal (lambda), carries one rule (decision (a); decision (i) does not change this). It does not matter who wrote it. A recursive function carries a termination measure in its rule, so a proof is total correctness. There is no `assume` and no "trust me". Enforcement is switched on only after all existing code has rules (decision (f), scope).

**In scope.**
- A declaration form for inference rules (section 2).
- A logic made of decidable layers and a decision procedure inside the compiler (sections 3 and 4).
- Rules on functions and function literals, actor behaviours and messages, supervisors and child specs, traits and their implementations, and across modules through `.iface` (section 5).
- The protocol layer (section 9): protocols and role rules, planned after Stage 5b. Stage 5a builds the rule syntax so that this layer can be added without a rewrite (decision (k)).
- Errors, spec and document changes, and a trials plan (sections 6 and 7).

**Out of scope.**
- Any change to the emitter or the runtime. Proofs are made in the front end, so a program is proved the same way for every target (the five targets of the plan).
- Run-time checks generated from a rule. An unproved rule is a compile error, never a check.
- An external solver, proof files, tactics, and user-supplied proof hints. (Induction is reached through lemmas, section 3.3, not through tactics.)
- Non-linear arithmetic, for now (section 3.5).
- Proofs about time, scheduling, message ordering or memory use. Lifetimes stay the region rules of Part A: a rule does not restate them. (The protocol layer may amend the message-ordering part of this line; that is open, section 9.9, item 6.)
- An escape (axiom, assume, unchecked rule): none, by decision (f).

**Cost rule.** There is no longer a "code with no rule pays nothing" case once enforcement is on, because every function has a rule. The cost is bounded instead by the budgets of section 4.3: a hard limit per proof, and a measured compile-time and memory target per layer for a whole build of the compiler with its own rules.

## 2. Surface

### 2.1 Shape of a declaration

A rule is written in the inference-rule notation of the documents: premises above a line, the judgment below. It is introduced by `rule`, closed by `end`, and placed directly before the function, behaviour or message it describes.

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
2. **Unicode as in the documents, no ASCII spelling.** The rules are generated by LLMs, so a second spelling would only give two ways to write the same rule and a second parser path to test.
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
- Stage 5a builds the lexer and parser table-driven (decision (k)): the introducer keywords (`rule` now), the symbol set, the attachment kinds (the kinds of declaration a rule may bind) and the region-local words are tables, not code. Decision (a) as written (the closed set of about 30 symbols, a rule only before its target, `rule` as the one introducer) governs Stage 5a. When the protocol layer arrives the owner approves amending decision (a): new symbols (`⇝ ′ ∥`), new keywords, and a second `… end` declaration that is not attached to a function (section 9).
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

**Named predicates.** A named predicate is a pure function that has a rule, used inside other rules. A rule can then say `Γ ⊢ sorted(xs)` instead of repeating a quantified formula, and a predicate is written and proved once. The predicate is an uninterpreted function whose rule gives its meaning to the solver, so using one is a call (section 4.2). A predicate that is recursive carries a termination measure like any recursive function.

**Lemmas.** A lemma is a function that returns a proof of a proposition (the Curry–Howard reading): its type is the proposition, its body is the proof, and the compiler checks the body like any other function. A lemma about all lists is proved by a recursive function over the list, which is induction, with the recursive call as the induction hypothesis and the termination measure making it sound. A caller that needs the fact calls the lemma, and the call brings the fact into the context. There is no `assume`: a lemma that is not proved is a compile error. (Open detail: the surface syntax of a lemma and of the proposition-as-type is not yet designed; it is a Stage-level design task before the lemma stage of the plan.)

### 3.4 Every function has a rule, termination, and the floor

**Every function has a rule.** A function that has no rule is a compile error (P17 below), including a function literal, a `provided` trait method and an `impl fn`. Pure builtins and imported function declarations are given their rules by the compiler's own library of rules, not by the programmer (open detail, narrowed by decision (p): the decisions do not say how a pure builtin or a foreign (FFI) declaration gets its rule). Effectful builtins (`spawn`, `call`, `cast`, `wait_for_exit` and the like) get no rules: they cannot occur in a rule (section 3.5), and their use sites are checked structurally (sections 5.2 and 9). Because every callee has a rule, a call always yields the callee's conclusion; there is no case of a call that gives only its type.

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

Option 1 keeps the procedure on plain integers, and every rule is sound for the machine. It costs the programmer premises such as `s.count < s.limit`, which the guide's examples already contain. (Open detail: code that wraps on purpose, such as hashes and counters that roll over, cannot be written under option 1 without a premise; the decisions do not say how it is written.)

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

### 5.2 Actor behaviours and messages (step 5c)

A behaviour is a function from a message and the old state to a reply and a new state, so its rule is a function rule (as in guide Examples 2 and 3), plus three checks that use the actor structure. Decision (c) fixes when the state invariant holds; decision (e) fixes where a message precondition binds.

- **Spawn.** For every `spawn` (and `spawn_registered`, `spawn_device` and the other spawn forms) of a behaviour that has a rule, the initial state must meet the state premises of the rule. This is an obligation at the spawn site.
- **End of every behaviour.** The conclusion about the new state is proved for every branch of the behaviour. The pair (state premise at spawn, state conclusion at each step) is an inductive invariant, with the start of the induction at spawn; the compiler checks both halves and states no induction itself.
- **Message preconditions.** A rule on a message is bound to the message type and is checked at every `cast`, `call` and `send_after` of that message, whatever the receiver is. The behaviour's rule covers the state and the reply. After a `call`, the reply conclusion (`r ∈ { :ok, :refused }`) is assumed at the sender.

The invariant holds over the state at every dispatch boundary: at spawn, between dispatches, and after a restart (checked through the child spec). Nothing is claimed within a dispatch. State release (§15.1.1.2), evacuation and compaction move or copy state without changing any value, so invariants over values are unaffected by them. A `hot_swap` keeps the state and replaces the behaviour, so the new behaviour's state premises must follow from the old behaviour's conclusions. The semantics of the state across a swap are to be checked against the `hot_swap` specification before step 5c.

**Plan placement (decisions (j) and (o)).** Step 5c keeps the state invariant at dispatch boundaries, the spawn obligation and the check of restarts through the child spec. The checking of messages (the message-precondition bullet above, the reply assumption at the sender, and the check of message types against behaviours) moves to the protocol layer (section 9), which is built right after 5b, merged with this part of 5c. Decision (e) stands as the recorded rule; how it is checked at each send is built with the protocol layer. Effectful builtins (`spawn`, `call`, `cast`, `wait_for_exit`) have no rules (decision (p)): the checks above are structural checks of the spawn, send and reply sites.

`actor_ref` is untyped today, and nothing in the compiler ties a `cast` target to the behaviour that runs there. The message-type binding does not need it: the rule is checked at the send, by the message's type. When typed actor references are designed, this is revisited.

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

Decision (d), option A. Each module has an `.iface` file; for `inline_fn` and `con_time_fn` it already carries a record of the body or the kind. Every exported function, message and trait method carries its rule, premises and conclusion, in the `.iface`, as a record the importing module reads. The importing module assumes the conclusion and owes the premises at its call sites, without seeing the body. The termination measure is not exported (an importer needs only that the function returns, which the proof gives). A changed rule changes the `.iface`, which the build already treats as a change of the module's interface, so dependents are rebuilt. The record format is extensible from the start: a protocol record kind (section 9) can be added later without changing the records of rules (decision (o)).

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

The 5c rows about message rules (the `cast` of an atom outside the set, the `call` with `(:withdraw, 50)`, `(:withdraw, n)`) turn green with the protocol layer, which is merged with 5c. The protocol layer's own trials are planned with the revised notation after the second sample round (section 9.8); none are listed here.

Counts are fixed when the trials are written. Each stage is a PLAN_TRACKER row with its trial count and the number passing.

## 8. Owner decisions

Entries (a) to (h) were decided by Lee on 2026-12-24 and entries (i) to (p) on 2026-12-25. The options are kept for the record. The decisions of 2026-12-25 answer the conflicts between the protocols and role rules proposal and this design; the proposal's own numbering (decisions 1 to 16) is cited as "proposal decision N".

### (a) The exact symbol set, the keyword and where the rule sits relative to its function — decided (Lee, 2026-12-24)

**Decision.** The symbols are the guide's set minus `rec` and `[x ↦ e]`. A rule is introduced by `rule` and closed by `end`. A rule sits only directly before the function, behaviour or message it describes: not after it, not on either side. Every judgment begins with `Γ`, so the guide's Example 1 is fixed. The type judgments for parameters are optional and are checked against the signature.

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

### (e) Where a message precondition binds — decided (Lee, 2026-12-24)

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

**Decision.** Proposal decision 1 (two tiers), as clarified by the owner: the engineer oversees rule writing; it is not a strict separation of roles. The engineer may write any rule; the LLM drafts the rest; the engineer reviews. There is one rule per function, so decision (a) is unchanged. No mechanism protects engineer-written rules: the compiler treats all rules alike, nothing marks a tier, and the tiers are a description of oversight, not a compiler or process boundary. Every rule is proved, so decision (f) is unchanged. Typically the engineer writes protocols, role rules and the rules for computation that matters, and the LLM drafts the rules for helper functions. "Specification first" holds for the rules the engineer writes; a helper's rule may be drafted with its code.

**Options for the record.** Proposal decision 1: A two tiers with the engineer writing only specification rules and the LLM the function rules (taken as an oversight description, not a boundary); B one tier, the engineer and the LLM write all rules (the nearest to the outcome, with the engineer overseeing); C two tiers for actor code only. Conflict A1, rules per target: (1) one rule per target, the tier decides only the author (chosen); (2) two rules per target, an abstract one and a concrete one, with an implication proof (rejected); (3) the engineer's rules in a separate file; (4) a tier marker on each rule. Conflict A3, the record of authorship: (1) authorship is a process rule, not a compiler rule, and the engineer decides what matters per project (chosen); (2) a compiler marker for the engineer's rules; (3) "matters" defined by a list such as every exported function.

### (j) The protocol layer and when it comes — decided (Lee, 2026-12-25)

**Decision.** Proposal decision 2, option B with two refinements. Protocols and role rules are adopted as a layer after Stage 5b (section 9). (i) The protocol notation revision and a second sample round run now, alongside 5a and 5b; this is design and test work and needs no compiler. (ii) The protocol layer comes right after 5b, merged with 5c's message checking. The order is 5a, then 5b (with the notation revision and second sample round in parallel), then 5c (state invariant and spawn, plus the protocol layer), then 5d, 5e, 5.1 and the rest as planned.

**Options for the record.** A adopt before 5a starts; B adopt after 5b as a later layer (chosen); C do not adopt. For the 9A sample test that informed it, see section 9.7.

### (k) Stage 5a builds the syntax table-driven; decision (a) is amended later — decided (Lee, 2026-12-25)

**Decision.** Conflict A2. Stage 5a keeps decision (a) as it stands for now but builds the rule syntax table-driven: introducer keywords, the symbol set, attachment kinds and region-local words are tables. The owner approves amending decision (a) when the protocol layer arrives: new symbols (`⇝ ′ ∥`), new keywords, and a second `… end` declaration that is not attached to a function.

**Options for the record.** (1) Table-driven now, amend (a) later (chosen); (2) hard-code the closed set and redo it later; (3) put the protocol syntax in 5a (rejected by decision (j)).

### (l) The rule name of a function literal — decided (Lee, 2026-12-25)

**Decision.** The name of the binding when the literal is bound; an author's label, unique in the enclosing function, when the literal is inline. An error prints `enclosing_function/name`. This closes the open detail on how a lambda's rule is named.

**Options for the record.** A the binding's name when bound, a label when inline (chosen); B always an author's label; C a name made by the compiler from the source position.

### (m) Integers under oversight — decided (Lee, 2026-12-25)

**Decision.** Conflict B1. Decision (b) stands: mathematical integers, ranges from the signature, and an overflow obligation on every `+`, `−` and `·`. Proposal decision 4A (unbounded integers in the engineer's tier, with the overflow obligation on the LLM's rule) is withdrawn as unnecessary under one rule per function: the rule is the function's rule, so it already has the ranges of the signature in Γ.

**Options for the record.** (1) Keep (b) (chosen); (2) rules over unbounded integers with a separate refinement proof (needs two rules per target, rejected in (i)); (3) the engineer states widths (proposal decision 4B).

### (n) The floor rule applies to every rule — decided (Lee, 2026-12-25)

**Decision.** Conflict B2. The floor rule (P20) applies to every rule, including those the LLM drafts for helper functions. Full specifications for list and record code wait for layers 5.1 and 5.2.

**Options for the record.** (1) Every rule alike (chosen); (2) the floor for the engineer's rules only, so helper rules could be `⊤` (this is the mechanical `⊤` rule that decision (f) rejected); (3) every rule, with an exemption for helpers that only forward to a function that has a rule.

### (o) Plan order and the `.iface` format — decided (Lee, 2026-12-25)

**Decision.** Conflict B3. Stage 5c is split. It keeps the state invariant, the spawn obligation and the child-spec check. Message checking moves to the protocol layer, which is merged with it right after 5b (decision (j)). The format of the `.iface` rule records (Stage 5e) must allow a protocol record kind to be added later.

**Options for the record.** (1) The notation revision and sample round, the protocol layer, then 5c, 5d, 5e; (2) 5b to 5e as planned and the protocols afterwards, so the message checks of 5c are built twice; (3) split 5c, the invariant and spawn part stays and the message part moves (chosen, with the order of decision (j)).

### (p) Effectful builtins get no rules — decided (Lee, 2026-12-25)

**Decision.** Conflict B4. The effectful builtins (`spawn`, `call`, `cast`, `wait_for_exit`) get no rules. Protocol conformance is a structural check of send, spawn and reply sites against protocol lines (section 9.5). The open detail on builtin rules now covers only pure builtins and FFI declarations. This keeps the logic pure and leaves Stage 5b unchanged.

**Options for the record.** (1) No rules; a structural check at the sites (chosen); (2) an effect-state model in the logic; (3) rules for builtins that give only their types.

### Open details no decision fixes

These are left for the owner and are marked in the text. Nine were listed on 2026-12-24. Decision (l) closes one (the name of a function literal's rule) and decision (p) narrows one (builtin rules), so eight remain:

- How a function type carries a rule, for a call through a function value (section 5.1).
- How a pure builtin or a foreign declaration gets its rule (section 3.4). Effectful builtins have no rules (decision (p)).
- The surface syntax of a lemma and of a proposition as a type (section 3.3).
- The spelling and form of the termination measure for a group of mutually recursive functions (section 3.4).
- How a message type is named for a rule, and the rule for a message that is a bare atom (section 5.2). For a message declared in a protocol the protocol layer settles it (`message T`, section 9.2); the question stays for the rule form before that layer.
- Code that overflows on purpose (section 3.6).
- The mechanical test for the floor rule and the real claim for a unit-returning function (section 3.4).
- The numeric compile-time and memory targets per layer (section 4.3).

The protocol layer has its own open items (section 9.9).

## 9. The protocol layer (after Stage 5b)

Status: planned, not built. Decisions (i), (j), (k) and (o) fix its place in the plan. Its notation is a draft and is revised first (section 9.8). This section brings in the content of [formal_verification_protocols_and_role_rules_proposal.md](formal_verification_protocols_and_role_rules_proposal.md) (merged 2026-12-25) as the planned later layer. It is condensed: the proposal keeps the full discussion, the options considered and its decisions 1 to 16. The results of the first sample round are in [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md).

### 9.1 Goal and principle

Rules written for functions say what each function computes. They cannot say who sends what to whom, in what order, what is printed or how the program ends. The protocol layer adds a more abstract way to state those facts, so the engineer states them without writing implementation, and the LLM writes the code.

**Principle.** Each fact is stated once, at the most abstract level that can hold it. The specification names no `spawn`, no supervision, no stack or state policy, no `sequence` block, no effect list, no region, no memory class, no function name or signature, no reply-tuple shape and no `main`. The LLM chooses those under the language conventions (the small-`main` rule, the default policies).

The layer adds three things the engineer typically writes: protocols, message rules and role rules. Function rules (sections 2 to 5) stay as they are, one per function, and are proved by the same prover. Under decision (i) the engineer may write any of them and reviews the ones the LLM drafts.

### 9.2 Protocols

A protocol is a new top-level declaration, `protocol … end`, for one conversation. Draft syntax (the notation is revised, section 9.8):

```
protocol ping_pong
  roles     client, server, console
  message   (:ping) replies :pong
  client  ⇝ server   : (:ping)       by call
  server  ⇝ console  : ":ping\n"
  server  ⇝ client   : :pong         as reply
  client  ⇝ console  : ":pong\n"
  ends      0
end
```

- **Roles.** `roles` names the participants. A role may declare an abstract state with an initial value, `account(balance: int64 = 100)`. Record type and layout are the LLM's choice.
- **Messages and replies.** `message T` declares a message type once; `message T replies R` declares a message that is called, with its reply type on the same line. Field names come from patterns in the steps and rules, not from the `message` line. Declarations come before the lines that use them. For a bare atom message the form is `message :ping`, which also settles how such a message is named for a rule.
- **Steps.** `a ⇝ b : m` means role `a` sends `m` to `b`. `by call` waits for a reply, `as reply` marks the reply, `by cast` (the default) sends with no reply. A reply line may bind a name that has the declared reply type. Lines are in order within one causal chain; `∥` marks events that may happen in either order.
- **Console is a role.** Printing is a message to `console`, whose messages are implicitly strings. The LLM chooses `print_atom`, `println` or `device_io`. Only output that goes through the console role is proved (limit (a), section 9.6).
- **`ends`.** States how the program ends and with what exit status.
- **Qualified names.** `module@name` is used for anything that lives in another module, as for qualified calls in code, resolved through the `.iface`: a function inside a rule (`bank@fee(amount)`), a role (`bank@account`), a protocol (`bank@banking`) and a role rule.
- **Modules.** A protocol is declared at module level and is exportable through the `.iface`. A role may be bound to a behaviour in another module. Each module is checked against the declaring module's `.iface`; a link-time check of the whole application covers every role bound and the end-to-end order.
- **How many.** A module may declare any number of protocols, each one conversation, kept small. One actor may play roles in several protocols; its behaviour accepts the union of their messages, and two protocols it plays may not declare one message type with different replies.
- **Every send in some protocol.** The proposal asks that every `call`, `cast` and `send_after` of the application match a step of some declared protocol (checked at link time), which closes the hole that verification would otherwise have. Whether this is required everywhere or only for receivers that have a protocol is open (section 9.9, item 7).
- **Standard-library protocols.** Common conversations (supervision, timers, failure reporting) come from the standard library as reusable protocols.

### 9.3 Message rules

Message rules stay as decision (e) records them: bound to the message type and checked at every `cast`, `call` and `send_after` of that message. With a protocol, the message type and its reply type come from the `message` line and enter Γ, so a rule does not restate `amount : int64` or `reply : :ok | :refused`. The conformance check enforces the declarations: each send has a declared message type for that pair of roles; the receiving behaviour accepts every declared message type; the reply has the declared reply type and the caller's binding accepts it.

### 9.4 Role rules

A role rule states only what the protocol cannot: how a role chooses its reply and changes its state.

```
rule
  Γ ⊢ account receives (:withdraw, amount) in balance b    Γ ⊢ b ≥ 0
───────────────────────────────────────────────────────────────────── account
  Γ ⊢ amount ≤ b ⇒ reply = :ok ∧ balance′ = b − amount
  Γ ⊢ amount > b ⇒ reply = :refused ∧ balance′ = b
end
```

`Γ ⊢ account receives m in balance b` reads: in Γ, the role `account` receives `m` while its state is `balance = b`. The prime `′` marks the next state. The reply is checked against the declared reply type before the cases are proved. Where a role rule sits and how it is linked to the behaviour that plays the role is open (section 9.9, item 2).

### 9.5 Conformance, defined by inference rules

A protocol is a declaration, but what it means is defined by inference rules in `silica-formal-verification-specification.md`, in the style of multiparty session types. The protocol (the global type) is projected to each role (its local type, `π(R)`). A role's behaviour conforms when its sends, receives and replies are derived by introduction and elimination rules for `send`, `call`, `reply` and `cast`. A sketch, to be worked out in the specification (projection, `∥`, and the exact judgments are not yet fixed):

```
rule
  Γ ⊢ π(R, p) = call S with T replies U    Γ ⊢ m : T
──────────────────────────────────────────────────── call
  Γ ⊢ call(s, m) at p : U
end

rule
  Γ ⊢ π(R, p) = reply U to S    Γ ⊢ e : U
──────────────────────────────────────── reply
  Γ ⊢ (:reply, e, s′) at p
end
```

A `cast` rule is the `call` rule without the reply. A protocol line that no rule derives is an unproved conformance, and so a compile error.

The check is structural (decision (p)): it matches send, spawn and reply sites against protocol lines in the front end. It is not a verification condition of the prover, and the effectful builtins have no rules. A protocol runner that computes the expected output of a trial from the protocol is a reference run, not part of compiling, and it never gates a compile.

### 9.6 What keeps conformance decidable, and the two limits

Conformance is decidable only under restrictions the proposal's decisions lean toward. Each is a condition of "this protocol is checked", not a language rule:

- one actor per role (proposal decision 7A);
- actor references passed only through declared messages, as `actor_ref(role)` (proposal decision 13);
- defined restart semantics (proposal decision 8);
- order fixed, or explicitly marked `∥` (proposal decision 5B).

Without them, conformance for actors that pass references freely is undecidable in general.

- **Limit (a).** Only output through the console role is proved. A print outside a protocol is not covered.
- **Limit (b).** The whole-protocol check needs the whole application, so it runs at link time, not per module.

### 9.7 What the 9A sample test showed

Details are in [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md). Five existing actor trials were specified as protocols and role rules, and as per-function rules, and one blind generator wrote Silica from each. No prover exists, so every check was by hand.

- All five programs compiled and matched the expected output with protocols and role rules, and every role rule written holds on every arm. The notation, not the LLM, was the weak part: of about 62 open choices, about 21 were implementation detail, about 20 real spec gaps and about 21 came from stale docs or the compiler.
- About 50-80% of the observable behaviour was fixed by checkable text with protocols and role rules, against about 25-45% with per-function rules. Per-function rules were exact for computation and configuration (state transitions, limits, windows, overflow premises) and silent on sends, prints, order, time and exit. The two see what the other cannot, so they are complementary: rules for what functions compute, protocols for what the program shows. This is the combined design that decisions (i) and (j) adopt.
- The `ends` line prevented the hang in `wait_for_exit` that hit three of five per-function programs.
- Nothing about proofs was tested. Five small programs, one generator and one sample each; the expected output was visible to the generators.

**Notation changes the sample argues for, ranked:**

1. Separate "what may happen" from "what this run does"; state or derive each role's accepted messages and check "accepts exactly the declared types".
2. Value binding and state reads in steps, and a frame rule (state unchanged unless a rule says otherwise).
3. Define `str` and `++`, or replace them with Silica forms; one console line is one atomic message.
4. Exit and `ends` semantics: who ends the program, what the status means, what a root-supervisor failure does.
5. Supervision and restart forms, preferably as a standard-library protocol.
6. Timers (`after N ms as t`, `cancels t`) with a time model.
7. Total domains for role rules over a message.
8. Repetition; list types without a memory class; message shapes in protocols stated to be abstract.

Compiler and docs findings from the sample (stale `spawn` form in the docs, `region_dump_limit` for a reporter, the effect rule, `wait_for_exit` hangs) are in section 7 of the results document and are not spec problems.

### 9.8 Place in the plan, and rough cost

Order (decisions (j), (k), (o)): 5a (table-driven) → 5b, with the notation revision and the second sample round in parallel (design and test work, no compiler needed) → 5c (state invariant and spawn, plus the protocol layer with message checking) → 5d → 5e (the `.iface` format extensible) → 5.1 and the rest as planned. The second sample round reruns the five programs with the revised notation (section 9.7, items 1 to 6) and the combined design; its larger variants are listed in section 8 of the results document. The open items of section 9.9 are decided with the revised notation and that round.

Rough cost, from the proposal (sessions, rough): protocol syntax and conformance checker 5-7; console as a role 1-2; role-rule judgments 3-4; a protocol runner 2-3; ordering across actors 3-5 (the largest unknown); restart semantics for roles 2-3; role to instance mapping 3-4; protocol export in `.iface` and the link-time check 4-6; conformance rules in the specification 2-3; qualified names 1-2; several protocols per behaviour 2-3; standard-library protocols 2-4. The sum is about 30-46 sessions on top of the prover stages. This is a sum of rough numbers, not an estimate to plan from before the second sample round. Part of it replaces work in the old 5c, and the proposal's items on tier-to-tier implication proofs and on builtin rules are no longer needed (decisions (i) and (p)), so the net is smaller; by how much is not known.

### 9.9 Still open for the protocol layer

**Update 2026-12-26 (step 5p).** The 11 notation questions of [formal_verification_protocols_and_role_rules_proposal.md](formal_verification_protocols_and_role_rules_proposal.md) section 12.9 are **decided** (Lee, 2026-12-26); the revised notation is in its section 12 and the second sample round, aligned to the answers, is planned in [formal_verification_sample_test_5p_plan.md](formal_verification_sample_test_5p_plan.md). The answers settle or change these items: 1 (`str` and `++` are dropped; typed `write(v)` console writes), 5 (no supervision library protocol for now; supervision stays in 5d), 6 (logical lower-bound time model), 7 (decided: required where the receiving role has a protocol, everywhere after the conversion behind its own switch), 8 (computed values need only the integer layer, not 5.2) and 10 (decided: an additional check next to the golden, never a replacement). A role's accepted set is fixed in the protocol and the behaviour must cover it (no exact-match check). Carriers and the console are roles with a standard-library protocol; the language side (`device_io` deprecated in favour of carriers, a console carrier, the `(:text)` wire protocol) is recorded in the language specification as design only. The text of the items below is the earlier wording, kept as the record; where it differs, the proposal's section 12 governs.

All marked: decide with the revised notation and the second sample round. The numbers L1 to L12 are the conflict list of the 2026-12-25 merge; "proposal N" is a decision of the proposal's section 11.

1. **Symbols and keywords (L1; proposal 11).** A second lexer region introduced by `protocol`, region-local words (`by`, `as`, `message`, `replies`, `ends`, `receives`, `in`) and only `⇝ ′ ∥` added; protocol lines use ASCII punctuation that P2 rejects in a rule; settle `++` and `str` with item 8; grep for `protocol` as an identifier.
2. **Role rule placement and name (L2).** Recommended: the role name is the behaviour's function name, the rule sits directly before the behaviour, and `receives … in …` introduces the rule's variables (an extension of P7).
3. **A protocol is a declaration, not an inference rule (L3).** Recommended: accept it, provided the conformance rules of section 9.5 are written and approved before the checker is built.
4. **Message rules, message types and typed `actor_ref` (L4; proposal 12, 13).** Keep (e) now; message rules move to protocol lines with the layer; `message T replies R` (proposal 12) is recommended; typed `actor_ref` stays a separate type-system decision.
5. **Initial state, restart, supervision, frame rule, `hot_swap` (L5; proposal 8, 16d).** The initial state is declared twice; recommended: the role's declared value is a premise check against the spawn and child-spec obligations of (c), "after a restart the role meets its premises", supervision stays in 5d's rule form until library protocols exist; the frame rule is decided with the role-rule semantics.
6. **Ordering, `ends`, time and liveness (L6; proposal 5, 6).** The out-of-scope line of section 1 would be amended: at most the order of sends along a causal chain; `ends` states the exit status; timers and "every line completes before exit" (proposal 6B) wait for that amendment.
7. **Mandatory coverage (L7; proposal 7, 16).** Recommended: required only where the receiving role has a protocol, and everywhere as its own switch after the conversion; one actor per role and references only through declared messages are conditions of a checked protocol.
8. **Logic layers the layer assumes (L8).** Strings, `str`, `++`, role state over records; recommended: stateless protocols and string-literal console lines first, stateful roles after 5.1, `str` and `++` after 5.2.
9. **The conformance checker, runner and link-time check (L9).** Error codes and a budget for the structural pass, and the runner kept outside the compiler.
10. **Expected output computed from a protocol (L10; proposal 10).** Recommended: an additional check next to the real-output golden, never a replacement; a trial-policy change that needs the owner's explicit decision.
11. **Protocols in the `.iface` (L11; proposal 14).** A protocol record kind and role records, only for protocols checked per module.
12. **Conversion and enforcement (L12).** 5.4 stays "a rule for every function"; protocols are added for existing actor code where the engineer wants them; coverage of sends has its own switch.
13. **Remaining proposal decisions.** 3 (an operation name equals a function name): settled in effect by one rule per function, to be confirmed; 15 (protocol extension): not at first, recommended; 16 (how many protocols and the other parts): as in section 9.2, to be confirmed; 9 (sample test): round 1 done, round 2 is part of decision (j).
