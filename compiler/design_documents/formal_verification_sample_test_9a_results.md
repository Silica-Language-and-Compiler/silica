# Sample test 9A: results (protocols and role rules, and the per-function comparison)

Status: RESULTS of a hand-judged sample. They inform decisions 1 and 2 of [formal_verification_protocols_and_role_rules_proposal.md](formal_verification_protocols_and_role_rules_proposal.md) (section 11) and change none of them. No prover exists, so every "rule holds" below is a hand proof or a hand counterexample. Estimates are rough.

Related: [formal_verification_propositions_design.md](formal_verification_propositions_design.md) (section 8, the recorded per-function design), [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md) (notation).

## 1. Method

Five existing trials were turned into specifications, and one blind generator (Sonnet, one run each) wrote Silica from each. The generator saw only the spec, an `expected_output.txt` and the language docs. Hand checks followed. The five programs:

| | Program | Original trial (role) |
|---|---|---|
| t1 | accumulate | `actor_chain_three_sends`: accumulating actor, call/reply, state-dependent prints |
| t2 | stack_size | `actor_list_state_stack`: list state, length/push reply |
| t3 | double_question | `record_message_cast_between_actors`: two actors, record message, cast chain |
| t4 | restart_after_fault | `transient_worker_restarted_within_limit` plus the inner supervisor module: restart, limits |
| t5 | cancel_before_fire | `cancel_before_fire`: `send_after`, `cancel_timer`, a check timer |

**First test (proposal notation).** The spec of each program is a protocol plus role rules (the proposal's abstract language: roles, messages, console lines, `ends`). No function names, no signatures, no `main`. The spec writer knew the answer program.

**Comparison (per-function notation).** The same five programs, specified in the recorded Stage 4 design: one inference rule per function (name, signature, premises, conclusions), message rules bound to types. Each spec has a `// not expressible:` prose block for what the rules cannot say (spawn, call order, prints, timers, exit). The same generator model and the same instructions were used.

**Known setup flaws and facts** (counted as setup, not as a failure of either approach):

1. Comparison t1/t2 state `main() = :ok` (exit status 2, as the original). `expected_output.txt` was copied from the first test with exit status 0 by design. The generators followed the rules and exited 2. A setup flaw.
2. Comparison t3: nothing in the rules or prose ends the program, so it hung in `wait_for_exit`; the generator added `cast_exit(0)`. I re-ran comparison t1 and found the same hang (no actor or call ends it; I killed the process by hand after 11 minutes). Comparison t2 (re-run: output `0`, `2`, exit 2) ended only because the generator added `cast_exit(0)` itself.
3. Comparison t4: the rule gave `inner_child_start` the shape of an `init` function. A `child_spec` behaviour cannot hold that shape. This is an error caused by the notation.
4. Comparison t5 hit an intermittent compiler crash (E9003), unrelated to the spec; the generator guessed `print_atom` and changed that line, so the guess is not established.
5. Generator attempts to a compiling program: first test t1 3, t2 7-8, t3 6, t4 8, t5 5; comparison t1 4, t2 5, t3 6, t4 8, t5 3.

**Limits of both tests.** Five programs of 15 to 90 lines; one generator model and one sample each, so variance is unknown; generators saw the expected output; spec writers knew the answers; the originals are regression trials whose purpose a spec may not keep; no prover, so nothing was proved and no function rules were written in the first test.

## 2. First test: protocols and role rules

**Headline.** For these programs, yes for behaviour: all five compiled and matched the expected output, and every role rule written holds on every case arm. The notation, not the LLM, was the weak part. Of about 62 choices the specs left open, about 21 were implementation detail (a), about 20 were real spec gaps (b) and about 21 came from stale docs or the compiler (c). The (b) gaps cluster in who accepts which message (t3), state and value binding in protocol lines (t1, t3), console expressions `str` and `++`, exit semantics (all five), supervision and restart (t4) and timers (t5). The protocol is one scripted trace with constants; the role rule carries the generality.

| Program | Attempts | Role rules hold | Protocol respected | Output for the right reason | Largest spec gap |
|---|---|---|---|---|---|
| t1 accumulate | 3 | yes | yes | yes, synchronous calls | state and value binding in console lines; exit status 2 not statable |
| t2 stack_size | 7-8 | yes | yes | yes, synchronous calls | `str`/`++`; domain of the message (negative input) |
| t3 double_question | 6 | none written | yes, but roles over-accept | yes, causal chain | which role accepts which message; `2·n` without state; who exits |
| t4 restart_after_fault | 8 | yes (divider); `starts` unconstrained | yes except `:child_failed`; root failure path missing | yes, causal chain, rerun four times | supervision form, limit window, exit |
| t5 cancel_before_fire | 5 | yes (`:never`); frame and cancel rule not provable | ambiguous print timing | weak: a wrong implementation gives the same text | timer notation, time model, when a line fires |

**Notation changes the first test argues for, ranked.**

1. Separate "what may happen" from "what this run does", and state or derive each role's accepted messages; check "accepts exactly the declared types", not "covers".
2. Value binding and state reads in steps (pattern binders in message positions, `_`, role state readable in protocol lines or an `emits` clause), and a frame rule: state unchanged unless a rule says otherwise.
3. Define `str` and `++`, or replace them with Silica forms; say that one console line is one atomic message.
4. Exit and `ends` semantics: who ends the program, what the status means (atom-index codes cannot be stated), what a root-supervisor failure does.
5. Supervision and restart forms, preferably as a standard-library protocol: children, limit count and window, restart kind, restart as an event; `fails` lines name observed reasons, not required atoms.
6. Timers (`after N ms as t`, `cancels t`) with a time model, and when a console line fires relative to a timer.
7. Total domains for role rules over a message (a message rule or a stated total case).
8. Repetition; list types without a memory class; message shapes in protocols stated to be abstract.

## 3. Comparison: per-function rules

Per program: the rules checked by hand on every path, whether the output is right for the right reason, the differences from the original, and the open choices from the generator's log (a implementation detail, b real spec gap, c docs or compiler). "Share" is my estimate of how much of the generated observable behaviour is fixed by checkable rules, the rest being fixed only by the unchecked prose block.

### t1 accumulate, 4 attempts
- Rules: `acc` has one path, `r = t = s + msg`, holds under its premises. `main() = :ok` holds. The overflow premise `s + msg ≤ max` relates message to state; no sender can establish it and the code does not check it, so as a state invariant it is unprovable. A running sum cannot be shown overflow-free without a saturating or refusing change. A real finding, and one the protocol notation (unbounded integers, decision 4A) hides.
- Output: the six lines per call match, in causal order (synchronous calls). Right reason. Exit status 2, as the rule says (setup flaw 1). The program never ends by itself: `wait_for_exit` waits for an `exit` line on stdin (re-run: it hung and was killed by hand). The prose said "main waits for the program to end" and named nothing that ends it.
- Versus original: same logic. The generator added a failure reporter (stderr print) that the spec never mentioned.
- Choices: a 4, b 2 (nothing ends the program; the 0-versus-2 contradiction from setup flaw 1), c 3 (reporter and `region_dump_limit`, spawn arity).
- Share by checkable rules: about 25%. The return value is fixed; the prints, the call script, the spawn and the initial state are prose.

### t2 stack_size, 5 attempts
- Rules: `list_length = length(s)`; `push` gives `head = msg`, `tail = s`, `length + 1` (via `prepend`); `srv` is total over `msg` (`msg = 0`: reply `length(s)`, state unchanged; otherwise push). All hold on both arms. The negative-message question the first test left open is settled by the rule (`≠ 0` pushes), because a behaviour needs a conclusion for every message. No overflow obligation on `length(s) + 1` was written.
- Output: `0` and `2`, exit 2 (re-run). Right reason. The generator added `cast_exit(0)` before `wait_for_exit`, since the prose named no ender.
- Versus original: identical logic. The original's comment says `msg > 0` pushes; the rule says `≠ 0`.
- Choices: a 4, b 1 (nothing ends the program), c 5 (typed `length`, spawn arity, sequence wrapper for list ops, unused-effect error E3010, reporter).
- Share: about 45%. The whole computation is checkable; the call script and the prints are not.

### t3 double_question, 6 attempts
- Rules: `make_request` and `make_answer` hold (`2 · value` is within bounds by the message rule); `ask_doubler`, `hear_answer`, `asker` and `doubler` (`t = s` on every arm, including the ignored kinds) hold; the supervisor `init` holds (strategy, two children, ids, state 0, worker, permanent). The `Msg` message rule holds at all three sends by hand, though nothing enforces it. `main() = 0` holds as a literal return.
- Output: right order and text, causal chain, exit 0. The program hung until the generator added `finish` (`hear_answer`, then `cast_exit(0)`), so the generated asker does more than the prose line "calls hear_answer(v)".
- Versus original: the record message and the child registration are kept. This was the first test's loss (the tuple replaced the record), and here the notation fixed the record type. The explicit exit is new.
- Choices: a 5, b 2 (nothing ends the program; the per-receiver dispatch totality exists only as prose), c 4 (child spec `state_policy`, unused-effect error, reporter, a linker crash that was a consequence).
- Share: about 30%. The helper rules fix the message contents, but only because the program was split into pure helpers (`make_request`, `make_answer`) whose use is prose. Nothing proves the cast sends their result. Sends, prints and order are prose.

### t4 restart_after_fault, 8 attempts
- Rules: `divide_beh` holds for 1, 2 and 42 (`42 / msg`); `starts_beh` gives `t = s + 1` under a premise `0 ≤ s ≤ 1000` that the rules cannot discharge for an unbounded restart count; `handle_report` gives `t = s`; both `init` rules and the root `init` hold exactly, including the limit counts (1 and 0), the window, `:supervisor` versus `:worker` and `:transient`. The first test could state none of these. `inner_child_start = init(st)` holds but nothing uses it: its shape cannot be a child behaviour (setup fact 3). `main() = 0` holds only because `starts_beh` ends the program with 0, which is not provable.
- Output: the three lines, exit 0, causal chain divider, inner supervisor, root, `init`, `starts`. Right reason. The generator did not understand why the inner supervisor's `init` runs again after the restart, and the docs do not say.
- Versus original: close; `:transient` is kept (the first test dropped it); the reporter exits 1 on a root failure as the original does. Added: a no-op `inner_beh`.
- Choices: a 4, b 3 (the `init`-shaped child start; `init` versus `inner_init` naming; how a supervisor becomes a child), c 6 (a sequence as a case-arm right-hand side E1057, qualified-name syntax, spawn policies, two unused-effect errors).
- Share: about 25%. The tree shape and limits are exact and checkable. The fault, the restart chain, the `init` effect and the counter are prose. Division by zero is the point of the trial and is outside the notation (no division symbol; a total rule would be false for 0).

### t5 cancel_before_fire, 3 attempts
- Rules: `canceller` fixes the state per message (`:start` keeps, `:never` sets true, `:check` keeps) and holds on all three arms. The premise `msg ∈ {:start, :never, :check}` holds by hand (the self-sends and main's cast) but no rule discharges it for timer sends. `reporter`, `region_dump_limit` hold. `start_reporter() = :ok` holds only if `register_failure_reporter` returns `:ok`, and `main() = 0` depends on `cast_exit(0)`: both unprovable without builtin rules.
- Output: `cancel pending timer: :cancelled`, `cancelled message delivered: false`. The prose puts the last line in the `:check` arm, so the first test's print-timing ambiguity does not arise. The `:cancelled` output form is inferred from the quoted expected output.
- Versus original: the same logic; the reporter exits 70 on a report without the text `reason_tag:      0`.
- Choices: a 5, b 1 (nothing but the prose says which arm arms the timers; a behaviour that arms nothing would satisfy the rule), c 2 (the intermittent E9003, spawn arity).
- Share: about 25%. Timers, cancel, prints and exit are prose.

## 4. Side by side

Rules are inference rules in the comparison and role or protocol rules in the first test; counts are rules (protocols) in the first test and rules in the comparison. Shares are my rough estimates of behaviour fixed by checkable text.

| | t1 accumulate | t2 stack | t3 double question | t4 restart | t5 timer cancel |
|---|---|---|---|---|---|
| Spec lines: protocols | 20 | 22 | 14 | 28 | 25 |
| Spec lines: per-function | 38 | 48 | 102 | 127 | 66 |
| Rules: protocols (rules + 1 protocol) | 1 | 1 | 0 | 1 | 2 |
| Rules: per-function | 2 | 4 | 9 | 9 | 5 |
| Attempts: protocols / per-function | 3 / 4 | 7-8 / 5 | 6 / 6 | 8 / 8 | 5 / 3 |
| Output matches (exit as set up) | yes | yes | yes | yes | yes |
| Output right reason | yes | yes | yes | yes | protocols: weak; per-function: yes |
| Gaps (b): protocols / per-function | about 3 / 2 | about 3 / 1 | about 4 / 2 | about 6 / 3 | about 4 / 1 |
| Fixed by checkable text: protocols | about 80% | about 70% | about 75% | about 50% | about 55% |
| Fixed by checkable text: per-function | about 25% | about 45% | about 30% | about 25% | about 25% |
| Only the protocols could say | the three calls in order, the printed lines and their order, who talks to whom, the end | the call script, the two printed lines | the cast chain, the printed order across actors, the end (`ends 0`, which stopped the hang) | the restart as an event, the order of starts, when the program ends | timer arm, cancel and the order of the lines (invented syntax) |
| Only per-function rules could say | overflow premise (and its unprovability) | totality over every message; head, tail and length of the pushed list | the record type and kinds, the exact message built, the supervisor's child list | exact flags: limits, window, restart kind, `:supervisor`; the exact quotients | the state transition for every message |
| Spec-induced fault | none | none | none (but the print and dispatch stay prose) | `inner_child_start` given the wrong shape | none |

Reading the gap counts: the per-function (b) count (about 9 against about 20 in the first test) is lower largely because the prose block can say anything the spec writer knew, which the first test's notation could not. The prose is unchecked, so a smaller (b) count is not a more specific spec. If the prose blocks are removed, the per-function specs fix only the shapes of the functions and their results.

## 5. Synthesis

**What each notation specifies.**

- Per-function rules specify what each function computes: data shapes, state transitions, supervisor configuration, arithmetic, totality and overflow premises. They are exact where the protocol is silent (limits, kinds, `t = s + msg`, the pushed list) and they make a premise such as overflow visible and checkable.
- Protocols and role rules specify what the program shows: who sends what to whom, the order of console lines, call/reply pairing, when the program ends. They are shorter (about a third to a fifth of the lines in the larger programs), carry no function names, and they reached the originals' observable behaviour with fewer unchecked parts (about 50-80% checkable against about 25-45%).
- Neither states the fault in t4 (division by zero) or runtime guarantees such as "a cancelled timer never delivers".

**Complementary, not competing.** Each notation is blind exactly where the other sees. Per-function rules cannot talk about sends, prints, order, time, spawn or exit, and so left 55-75% of each program in prose; protocols cannot fix a limit window, a record's fields or a function's totality, and so left the (b) gaps listed in section 2. The spec writer's suggestion (rules say what functions compute, protocols say what the program shows) fits the data. Two further points count for protocols: the `ends` line prevented the hang that hit three of the five comparison programs (t1, t2 until the generator intervened, t3); and the protocol notation never forced an invented function name.

**Costs of the per-function notation** seen here: a spec two to nine times longer for the larger programs; it forces names and signatures (the guiding principle of the proposal says none should appear); restructuring code into pure helpers just so content is checkable (t3); a rule shape error that cost an attempt (t4); and a message rule that bounded the sender more than the original did (t3: `0 ≤ value ≤ 1000000`, needed only for `2 · value`).

**What a combined design would look like.**

1. The engineer writes protocols and role rules for the visible behaviour and the wiring: messages, console lines, replies, ends, supervision and timers as library protocols (decision 16d). Role rules state computation at the level of a role's message handling (as in the first test).
2. Per-function rules are written by the LLM (tier 2) for the code it generates, and the engineer writes them by hand only where the abstract level cannot state the fact (overflow premises, exact supervisor limits until a library supervision protocol exists, a pure helper whose result a rule must fix). They are the proof obligations that justify the role rules.
3. Facts that only the per-function notation held here move into the abstract layer on demand: a `limit` on a supervision protocol (count and window, restart kind), a frame rule, a total domain on a message rule, and an overflow premise on a role rule.

**Mapping to decision 1 (tiers).**

- A (two tiers; the engineer writes only the specification, the LLM writes the per-function rules): this is the combined design above. The evidence supports the first half (protocols and role rules fixed more behaviour than per-function rules in all five programs, and per-function rules alone left most observable behaviour in prose). It does not test the second half (the LLM writing function rules a prover accepts): neither test had a prover.
- B (one tier; engineer and LLM write all rules): this is the comparison notation. It was exact for computation and configuration and silent on most behaviour; it forced the notation to name functions. By itself it does not meet the proposal's goal of specifications without implementation detail. As a lower tier under protocols it does, which is A.
- C (two tiers for actor code only, pure functions keep one tier): consistent with the data. The one pure-function strength seen (t2's `push`, `list_length`; t3's helpers) is where per-function rules did best, and the actor and supervision behaviour is where protocols did best. The five programs are all actor programs, so no pure-function-only program was sampled; C is neither favoured nor weakened beyond this.

**Mapping to decision 2 (when to adopt).** The comparison does not undermine adopting protocols (A: before 5a, or B: after 5b). It shows that protocols alone cannot carry exact configuration (limits, windows, kinds) or overflow premises, so the per-function layer is needed beneath them in either case. If the owner wants 5a to be one stable grammar, the data say two things: the protocol surface is not yet stable (section 2, eight invented forms), and the per-function surface is stable but incomplete for behaviour. Option B (adopt after 5b, protocol syntax not in 5a) loses little, because 5a's per-function rules are used in the combined design anyway. Option A has the cost that its grammar is the unsettled one. This leaves the recommendation of the proposal (A) standing, with the earlier caveat (second sample round before 5a freezes the grammar) and the added note that B is cheap here because the per-function layer is common to both.

**Calibration.** Five small programs, one Sonnet generator each, hand-checked, no prover. The shares and gap counts are my estimates, and the (a)/(b)/(c) classification is judgement; a different reader would move several items. The comparison specs were written after the first test's, by the same author, with the first results known; the setup flaws above are not corrected for in the counts. The test measures how well each notation lets an LLM reproduce known programs, not how well an engineer writes new specs or whether a prover accepts the rules.

## 6. Bearing on decisions

- **Decision 1:** see section 5. The comparison supports "specification above, function rules below" over "function rules alone" as a way to specify behaviour. It says nothing about how often an LLM's function rules would prove.
- **Decision 2:** see section 5. Not undermined; the per-function layer is common to both timings, which makes B (after 5b) less costly than the first test alone suggested.
- **Decision 4A (unbounded integers in tier 1):** comparison t1 and t3 each needed an overflow premise (`s + msg`, `2 · value`) that the abstract layer would hide; the premise ended up bounding senders (t3) or being unprovable (t1). The obligation falls on the tier-2 rule, as 4A says, and the engineer would see it only if the rule is reported back. Keep 4A, and report unprovable premises in terms of the abstract rule.
- **Decisions 5B, 6B, 8A, 10A, 12A, 13A, 16d:** unchanged from the first test (sections 4 and 2 of that analysis). One addition to 6B: the `ends` line was the only notation that prevented the hang; the per-function notation had nothing for it.
- **Decisions 3, 7, 14, 15:** not exercised.

## 7. Compiler and docs findings from both tests

These came out of the generators' logs. None is a specification problem.

1. **Stale `spawn` form.** `docs/learn-silica.md` and the docs examples show the 3-argument `spawn`; the compiler requires the `state_policy` argument (4 or 5 arguments). Every generator hit E2005 at its first compile.
2. **Stale `first_program` example** in `docs/learn-silica.md` and the docs examples: the same age problem (the child-spec example lacks the `state_policy` field the compiler requires, E2092).
3. **`register_failure_reporter` needs `region_dump_limit`.** A function `region_dump_limit() -> int64` must be present in the module (E2090, E2236). This is not documented where a new program would look, and every generated program needed a reporter it was not asked for.
4. **Effect rules surprise (E3010).** An effect that a `sequence` does not directly use is an error, and calls to user functions carry no effect. Generators hit it repeatedly (comparison t1, t2, t3, t4 and the first test's programs) and fixed it by removing effects; the rule is not stated where a new program would look.
5. **Intermittent compiler crash (E9003, and E9002 seen in a library module), seen twice across the two tests.** In comparison t5 the same source crashed twice and compiled after the generator replaced `print_atom`; whether that was the cause is not established. A trial is recorded: `trials/compile_defects_list_op_in_tuple_case_arm_addition`.
6. **Programs hang in `wait_for_exit` when nothing calls `cast_exit`.** Seen in comparison t1 and t3 (and t2 until the generator added it). This is a trap for generated code; it is also a spec question (the `ends` line answered it, the per-function notation did not).
7. **A supervisor as a child:** the docs do not say how a `:supervisor` child gets its own `init` run. The generators found the form by a link error and by a rule that gave the wrong shape (t4).
8. **Smaller items:** `length[T, mem]` needs the typed form; list operations need a `sequence proc[mem(...)]` wrapper; a `sequence` is not allowed as a case-arm right-hand side (E1057); qualified names are `Module@f`, not `Module.f`; a `case` needs a catch-all.

## 8. A stronger test, with rough costs

| Test | What it adds | Cost |
|---|---|---|
| Three to five generators per spec, same model, both notations | variance: the (b) items should vary and the (a) items should not | about 50 runs, 1-2 sessions |
| A smaller and a stronger generator model | whether either notation depends on the model's inference | 20 runs, about 1 session |
| Withhold `expected_output.txt`; derive the expected output from the spec by hand | removes the largest leak; the spec itself is tested | 1 session |
| Breaking specs: change a line or rule so a correct implementation differs, and see whether the generator follows | shows sensitivity, not only satisfiability | 5 specs x 2 mutations, about 1 session |
| The combined design on the same five (protocols for behaviour, per-function rules for exact computation and configuration) | whether the (b) gaps fall without the prose block | 1 session writing, 1 session running |
| Revised protocol notation (section 2 items 1 to 6) rerun on the same five | whether the notation gaps close | 1 session writing, 1 session running |
| Remove the prose block from the per-function specs | the true specification content of that notation alone | 1 session |
| Larger programs: the bank example (decisions 7, 8, 12), a restart-with-state pool, an error path, a pure-function-only program (decision 1C) | scale and untouched parts | 3-5 sessions |
| Prover in the loop (later) | how often LLM-written function rules are accepted | after 5b/5c; not estimable now |
