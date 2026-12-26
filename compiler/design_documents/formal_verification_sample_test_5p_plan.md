# Sample test 5p: plan for the second round (not run)

Status 2026-12-26: the round was run and hand-checked; the results are in [formal_verification_sample_test_5p_results.md](formal_verification_sample_test_5p_results.md) (8 of 10 pass criteria pass, 3 and 9 miss). The text below is the plan as written before the round. Original status: a PLAN. Nothing here had been run. It tests the revised notation (section 12 of [formal_verification_protocols_and_role_rules_proposal.md](formal_verification_protocols_and_role_rules_proposal.md), "version 2") and the combined design. **Lee decided the 11 notation questions of section 12.9 on 2026-12-26**, and this plan is aligned to the answers: the accepted set is fixed in the protocol and the behaviour covers it (no exact-match check); the console takes typed writes, with no `str` and no `++`; there is no supervision library protocol, `tree` block or supervision event; `emits` states sends to any role and carriers are roles with a library protocol; the logical lower-bound time model for timers; `div` as an uninterpreted function. The round can start now. Estimates are rough.

Related: [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md) (round 1, and its section 8 list of stronger tests), [formal_verification_plan.md](formal_verification_plan.md) (step 5p).

## 1. Goal

Round 1 showed that the notation, not the generator, was the weak part. Round 2 answers four questions:

1. Do the revised forms close the gaps of round 1 (accepted messages, binding and state, console output, exit, timers, total domains)? Supervision is no longer a topic: it is not in the notation (answer 5B), and round 2 measures what that leaves uncovered instead.
2. Does an LLM generate correct code from the revised specs with fewer unspecified choices, and does the notation stay stable (no invented forms)?
3. How much of each program's observable behaviour is fixed by checked rules, and how much stays in prose, in the combined design (protocols and role rules above, per-function rules below)?
4. Do the new pieces work on programs round 1 did not exercise (several protocols per behaviour with the union of accepted messages, the timers and carrier library protocols, a pure-function-only program, a state invariant, a branch the run cannot state)?

It does not test proofs. There is still no prover, so every "rule holds" is a hand check.

## 2. Programs

**Reused from round 1** (same originals, same directories under the scratchpad of round 1; the specs are rewritten in version 2):

| | Program | What it exercises in version 2 |
|---|---|---|
| t1 | accumulate | handlings, state read as `x` and `x′`, binders, typed `write(v)` of integers and string literals (no `str`, no `++`), `repeat`, `ends N by R`, a role invariant with a message-rule bound (the overflow finding) |
| t2 | stack_size | total domain (negative input), `List[int64]` without a memory class, typed writes of integers, the accepted set fixed by the protocol's `sends` lines |
| t3 | double_question | accepted messages per role listed in the protocol (the behaviour covers the set; a catch-all arm is allowed), binder `n = 21`, `2 · n` from the bound name, `message record` against abstract shape, `ends 0 by asker` |
| t4 | restart_after_fault (**reshaped**) | no supervision in the notation (answer 5B): the spec keeps the `fails` arm for the fault, `div(a, b)` with its `b = 0 ⇒ fails(…)` arm, and the role's declared state; the supervisor flags and child specs go in the per-function 5d rules on `init`. The run does not state the restart, so the program's restart behaviour is recorded as **not covered by checked protocol text** and counted as prose |
| t5 | cancel_before_fire | the `std@timers` library protocol, `after`, `cancels … as`, the logical lower-bound time model (answer 6A), `on … receives :check` for the typed writes, total domain over three atoms, the timer messages listed in the protocol's `sends` lines |

All five fit. Note one change to t1 and t2 (and to t4, whose spec no longer uses supervision events): the specs state exit status 0 (`ends 0 by …`) and the `expected_output.txt` has no setup contradiction (round 1 setup flaw 1 is removed by construction).

**New programs** (written for this round; each is a small trial-sized program, 30 to 90 lines, taken from existing trials where one fits, so the original is a known good output):

| | Program | Why it is needed |
|---|---|---|
| t6 | bank (two actors, the proposal's banking protocol) | role state with `where` invariant, `call` with two reply types (`:ok | :refused`), a total domain over `amount ≤ b` and `amount > b`, a message rule (`amount > 0`) checked at every send, a qualified role across two modules (`bank@account`), the frame rule, `emits` to a role other than the console (the reply to the client) |
| t7 | two protocols, one actor | one behaviour plays a role in `banking` and in `audit` (section 4.7 b): the accepted set is the union of the messages listed for it in both protocols, the cover check on the union, the error for one message type with two replies (a deliberately breaking variant) |
| t8 | pure_clamp (no actors) | the abstract operation rule of section 7 with a function rule below it: the pure-function-only case of decision 1C and the combined design's second tier; no protocol |
| t9 | retry_on_refused (a client retries a `call` once on `:refused`) | the one branch that the run cannot state (12.11): measures whether version 2 needs choice in the global type; expected to need a gap note |
| t10 | store_roundtrip (**replaces restart_with_state**, which is dropped with answer 5B) (an owner appends records to a storage carrier, `:sync`, reads them back with `(:read, from)`; taken from the existing storage-carrier trials under `trials/transport_addition`) | a carrier as a role (the `std@carrier` and `std@carrier_store` library protocols), the owner's `(:open…)`, `(:tx, segment, from)`, `(:credit, n)`, `:sync`, `(:read, from)` and `:close` as protocol sends, reads handled with `on owner receives (:rx, seg)`, the carrier's replies listed in the protocol, `spawn_dangerous_carrier` left without a rule (decision (p)), `ends N by R` |

**Added by the decisions F1 to F6 (2026-12-26).** F5: every `on R receives m` handling in a run closes with `end`, and a spec with an unclosed handling is a spec error. F6: every console write and every carrier send in a run is listed in a `sends` line (`sends worker : write(int64) to console`, `sends logger : (:tx, string, logger) to store`) and checked against `std@carrier` or `std@carrier_store`; the spec writers list them, and a write or carrier send of a run that no `sends` line lists is a finding. Both are measured as invented forms only if a writer deviates.

Checks carried by the programs above (no new program is needed), from F1 to F4: 
- **F2, `print_*` matched as `write` (t1, t2, t5).** Each `print_T(v)` site in the generated program is matched to a `write(v)` line of the projection, and each `println(s)` to `write_line(s)`. Measure: sites matched, sites unmatched, and whether a protocol written with `write` needs any change when the program is changed to use the (design-only) carrier form. Records, tuples and lists in a write are reported as not writable (F1), not as gaps of the spec.
- **F4, `ends` with close and wait matched (t10, and t1 with the console).** The generated owner sends `:close` to each carrier it owns and waits for `(:link_down, :closed)` before `cast_exit` (a storage carrier: `:sync` and `(:synced, next)`). Measure: the structural check matches close, wait and `cast_exit` as part of the one line `ends N by R`; a variant that exits without the close is reported as a mismatch; no output is lost in the variants. Because the console carrier does not exist yet, the console half is checked on the spec only, and t10 carries the check on a real storage carrier.
- **F4, owner of the console carrier with several writers (t6, t7).** In t6 (client and bank) and t7 (one actor in two protocols) several roles write to the console. The spec writers state which role owns the console carrier and which role is `by R` in `ends`; record each form they invent. Output of two writers is relied on in arrival order only where the sends are causally ordered (section 4.4); a spec that relies on order across unrelated senders is a finding. This is the open point of proposal section 12.11.

Programs t6 to t10 are chosen from existing actor, timer and storage-carrier trials where possible (the specs are written without looking at the generated code, as in round 1). If no suitable original exists for t9, t9 is written fresh and its expected output is derived by hand.

## 3. Method

Same as round 1, so the numbers compare:

1. **Spec writer.** One agent writes the version 2 spec for each program (protocol with interface and run, role rules, and the per-function rules of the combined design). The writer may use the original program. The writer records every notation choice it had to invent (a form not in section 12) in a `notes.md`. The specs use typed `write(v)` for console output and never `str` or `++`; the generator is told that the console carrier and `(:text)` do not exist yet (design only), so the generated programs print with the existing, deprecated `print_*` builtins. By decision F2 the structural check treats each `print_T(v)` as `write(v)` and `println(s)` as `write_line(s)`, and by F1 the rendering is what the builtins print, so the hand check matches each `write(v)` to the `print_*` call of the value's own type and compares bytes with the existing golden. Spec text must stay within the spec: no function names or signatures in the protocol part; a function rule names its function.
2. **Combined design.** For each program also write the per-function rules for exact computation and configuration (the tier-2 part: limits, record fields, overflow premises, the pushed list). The prose block `// not expressible:` is kept, as in round 1, and is counted separately.
3. **Blind generator.** One generator (Sonnet) per spec, shown only the spec, `expected_output.txt` and the language docs. The docs given are the corrected ones: the stale `spawn` form and the stale `first_program` example of the 9A results (section 7, items 1 and 2) are fixed first, or the generator is given a short note of the current forms, so those items do not count again as open choices. Attempts are counted to a compiling program.
4. **Variance.** Three generators per spec on the same model for t1, t3, t5 and t6 (twelve runs); one for the others. Round 1 had one sample each, so no variance was known.
5. **Withheld expected output** for t3 and t6: the generator gets the spec only; the expected output is derived by hand from the spec first, and the generated output is compared with both. This tests whether the spec alone fixes the output.
6. **Breaking mutations.** For t1, t5 and t6, two mutated specs each (change one line or one rule so a correct implementation differs: a bound changed, a console line reordered, a limit changed). The generator must follow the mutation. This shows sensitivity.
7. **Hand check.** For every generated program: the role rules and function rules on every arm, conformance of each handling to the projected run, the output and exit status, the cause of every difference from the original.
8. **Classification.** Each open choice is classified as in round 1: (a) implementation detail, (b) real spec gap, (c) stale docs or compiler. Notation gaps found are written as proposed changes.

No compiler or runtime change is made. Compiler and docs defects found are listed as in section 7 of the 9A results, with a trial recorded where a defect is new (the "add trials for gaps" practice). Run one building agent at a time.

## 4. What is measured

For each program and each notation variant (protocols and role rules; combined design; per-function only on t6 to t8 as a control):

| Measure | Definition |
|---|---|
| Attempts | generator attempts to a compiling program, with the variance runs |
| Open choices, by category | counts of (a), (b), (c), each also by topic: accepted messages, binding and state, console writes, exit, timers, carriers, domains, other (supervision is not a topic: it is not in the notation) |
| Invented forms | notation forms the spec writer had to invent (each is a candidate change) |
| Behaviour covered | the share of observable behaviour fixed by checked rules, by checked protocol lines, and by prose only. Observable behaviour is the list of: messages sent and their order, replies, typed console writes, state transitions, supervision flags (counted only for the 5d rules on `init`: restart behaviour is not in the notation, so it counts as prose), timer arms and cancels, carrier messages, exit status. Each item is counted once, and assigned to the strongest layer that fixes it. |
| Rules holding | rules checked by hand, and whether they hold on every arm |
| Right reason | whether the output matches because the spec fixed it, or by luck (round 1 t5 was luck) |
| Spec size | lines of the protocol part, of role rules, of function rules, of prose |
| Hangs | programs that hang in `wait_for_exit` (expected: none, since every run ends) |
| Sensitivity | for the mutation runs: whether the generator followed the mutation |
| Stability | forms invented by two spec writers differ or not (see section 5, repeat of the writing step) |

For stability, the specs of t3 and t5 are written a second time by a second agent that sees only section 12 and the original, not the first spec. The forms invented by the two are compared.

## 5. Pass criteria

All of these are thresholds for the notation, not for the LLM. A miss is a finding that returns to the revision, not an automatic failure of the layer. Numbers are proposals and may be changed by Lee before the round.

1. **Behaviour.** Every generated program compiles and its output and exit status match the expected output on the reused programs t1 to t5, in at least two of three runs for the variance programs.
2. **Open choices.** Real spec gaps (b) fall to at most one third of round 1's count on the same five programs (round 1: about 20; so at most about 7 in total), and none of the topic classes of round 1 that the notation still has (accepted messages, binding, console writes, exit, timers) has more than one gap per program. The supervision class is dropped from the count with the notation (answer 5B); the restart behaviour of t4 is listed separately as not covered, not as a gap.
3. **Invented forms.** At most one invented form per program on the reused five, and the two spec writers agree on the form for at least four of five topics (the stability check).
4. **Coverage.** In the combined design, at least 80 percent of observable behaviour is fixed by checked rules or checked protocol lines on t1 to t5 (round 1: 50 to 80 percent with protocols alone, 25 to 45 percent with function rules alone), and no more than 20 percent is prose only. The restart behaviour of t4 counts as prose (answer 5B), so t4 may miss this limit on its own; the result is reported with and without that item.
5. **No hangs.** No program hangs in `wait_for_exit`, and every program's exit status is the one the spec states.
6. **Right reason.** The t5 output is fixed by the spec: the mutation of the delay or of the cancel gives a different output, and a program that never cancels fails the check.
7. **Accepted-set check.** In t3 and t7, the protocol's `sends` lines name which role takes which message without prose (in t7 as the union over both protocols), and the hand check shows the behaviour covers the whole listed set. A behaviour with a catch-all arm or an extra message is **not** a failure (answer 1: cover, not equal); a behaviour that does not cover a listed message is, and so is a send of a message the protocol does not list.
8. **Mutations.** The generator follows at least five of the six mutations (the mutated spec's behaviour appears).
9. **New pieces.** t6, t7, t8 and t10 (the carrier program) are specified and generated without a new form not in section 12 on more than half of their topics. t9 is expected to expose a gap (choice in a run); the number of programs that need branches decides whether the proposal's choice forms are the next piece.
10. **Overflow.** The t1 and t6 specs make the overflow premise visible as a role invariant or message rule, and the hand check finds it provable from the stated bounds (the finding round 1's comparison made visible).

## 6. Outputs

- Per-program spec files, the generated programs and `results.md`, kept under the round's scratchpad as in round 1, with a results document `formal_verification_sample_test_5p_results.md` written when the round is done, in the style of the 9A results.
- A list of proposed notation changes, ranked as in round 1, and the decisions of design document section 9.9 that the results settle.
- A list of compiler and docs defects, with trials where new.

## 7. Cost and order

- Writing the ten version 2 specs (and the combined design's function rules): about 2 sessions.
- First generation pass (one run each, ten programs, two notation variants): about 1 session; the variance, withheld-output and mutation runs: about 2 sessions (about 40 runs in all).
- Hand checks and the results document: about 2 sessions.
- Total about 6 sessions. A smaller first pass is t1, t3, t5 and t6, with the variance runs, in about 3 sessions.

The round needs no compiler change and does not wait for 5a or 5b. It runs alongside them. The generators run on the Mac with the current compiler; only one agent builds or runs at a time.

## 8. What the round will not show

No proof is attempted, so how often an LLM's function rules are accepted by the prover stays unknown. Ten small programs and one generator model do not cover scale, a stronger or smaller model, or an engineer writing a spec for a new program. The classification (a), (b), (c) is judgement. The timers and carrier library protocols are tested only through a few programs (t5, t10). Supervision and restart are not tested at all, because they are not in the notation; how much failure behaviour then stays unchecked is only counted, not resolved. The console carrier and `(:text)` do not exist, so the typed writes are matched to the old print builtins by hand. These limits are added to the results document when it is written.
