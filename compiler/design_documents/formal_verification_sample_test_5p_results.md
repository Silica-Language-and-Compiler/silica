# Sample test 5p: results (the revised notation, version 2, and the combined design)

Status: RESULTS of a hand-judged second sample round, run on 2026-12-26. They inform the notation of [formal_verification_protocols_and_role_rules_proposal.md](formal_verification_protocols_and_role_rules_proposal.md) section 12 and change none of its decisions; the proposed changes of section 8 below are for Lee to accept or refuse. No prover or checker exists, so every "rule holds" below is a hand check, and every "protocol line holds" is my reading of the generated code. Estimates are rough, and the (a)/(b)/(c) classification is judgement.

Related: [formal_verification_sample_test_5p_plan.md](formal_verification_sample_test_5p_plan.md) (the plan this round followed), [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md) (round 1), [formal_verification_plan.md](formal_verification_plan.md) (step 5p).

## 1. Method as run

Ten programs, each specified in the version 2 notation by one spec writer (the writer knew the original program), and one Sonnet generator per run that saw only the spec, the expected output and the language docs. The five reused programs are t1 accumulate, t2 stack_size, t3 double_question, t4 restart_after_fault (reshaped, no supervision in the notation) and t5 cancel_before_fire. The five new ones are t6 bank (two modules), t7 one account actor in two protocols, t8 pure_clamp (no actors), t9 retry_on_refused (a branch the run cannot state) and t10 a storage carrier round trip. The originals of t1 to t5 and t10 are existing trials. The originals of t6 to t9 are hand-written for this round, compiled and checked by hand before the generators ran, with hand-derived golden output.

Runs made, 27 generation runs in all:

| Kind | Runs |
|---|---|
| First run of each program | t1 to t10 (10) |
| Variance (three runs in all) | t1, t3, t5, t6 (8 more) |
| Withheld expected output (generator got the spec only; the expected output was derived by hand from the spec first) | t3_run2, t6_run2 |
| Breaking mutations (two per program) | t1, t5, t6 (6) |
| Control (per-function rules only, no protocol) | t6, t7 (t8 has no protocol, so its control is the same spec) |
| Blind rerun of t10 | t10_run2 |

Stability: a second spec writer wrote t3 and t5 from section 12 and the original only, not the first spec.

**Deviations from the plan, stated so the numbers can be read correctly.**

1. **t10_run1 is contaminated.** Its generator read the original trial (`store_append_replay`) and its golden. It matched on its first compile, but it is excluded from every measure below. t10_run2 is the blind run and the only t10 sample.
2. **Wait-loop self-match.** The first wait loops in two generators' build scripts used `pgrep` and matched themselves, so they never cleared (t4 recorded it; the coordinator replaced it with a wait script). This cost time, not attempts.
3. **A stale compile lock** delayed several runs (t5_run3 queued about an hour, t6_run3 about half an hour). One queued command vanished (t1_mut1; likely killed while it held the lock) and was run again. In t6_mut2 a stale duplicate run of the same failing source happened. None of this changes any result; the "attempts" below count only compiles that the generator chose to make, as the generators reported them.
4. **One generator compiled once without the lock** (t2_run1). The compile succeeded and nothing else ran at the time.
5. **Three mutated specs left stale prose** (not two): t1 mutation 2 kept "the three calls" in its `// not expressible:` block after `repeat 4`; t5 mutation 2 kept `cast_exit(0)` in the prose after `ends 7`; t6 mutation 1 kept `a₂ = 80` in the prose after `a₂ = 40`. In all three the generators followed the protocol line and the expected output, not the stale prose, and said so in their `choices.md`. This counts for the mutations (a spec author who forgets the prose still gets the protocol's behaviour) and against the prose block (it can contradict the checked lines and nothing notices).
6. **The stale-compiler incident of the earlier session is not part of this round.** No result here depends on it.
7. **The generator brief** told the generators how the notation maps to the program: `write(v)` is the matching `print_*` builtin, `ends N by R` is a `cast_exit(N)` by R and `main` returning `wait_for_exit()`, `by call` is `call`, `after N ms` is `send_after`, `cancels` is `cancel_timer`. Exit and console-write "choices" are therefore close to zero by construction; they measure the notation less than the plan hoped (section 10, limits).
8. Spec writers' coverage tallies (section 3) were checked by me against the generated programs. I corrected two arithmetic slips in the writers' totals (t4 is 28 items, not 27; t9 is 33, not 31); the classification of items is theirs.

Hand check as run (plan §3 steps 7 and 8): for every generated program I read the source against the spec, checked each role rule and function rule on every arm of the code, matched each handling to the projected run (which role sends what, in which order, in which handling), compared output and exit status with `cmp` against the expected output, and classified every open choice. `cmp` of `out.txt` against the expected output (or the mutation's expected output) was run for every run: all 27 match (the tally agreed).

## 2. Headline

- **Behaviour.** Every generated program compiled and matched its expected output and exit status: 27 of 27 runs, 26 of 26 excluding t10_run1. No program hung. Six of six mutations were followed. The withheld-output runs matched what I derived from the spec alone.
- **Gaps.** Real spec gaps (b) on the five reused programs fell from about 20 to 3. Over all ten programs (t10_run1 excluded) I count 86 open choices: 49 implementation detail (a), 9 spec gaps (b), 28 stale docs or compiler (c). In round 1 the five programs had 62: 21, 20, 21.
- **Coverage.** In the combined design, 95 percent of the observable behaviour of t1 to t5 is fixed by checked rules or checked protocol lines (round 1: 50 to 80 percent with protocols alone, 25 to 45 percent with function rules alone). With the control specs (function rules alone) the new programs fall to 18 and 24 percent.
- **What did not close.** The notation is not yet stable: every spec writer invented forms (10 of 10 programs), and two writers for the same program disagreed on most of them. Two criteria miss (3 and 9), both on invented forms.
- **Compiler.** The compiler crashed twice (E9003, then E9002), both on union or sum types, and rejected the spec's own type for `cancel_timer` in every timer run that bound it. Section 9.

## 3. Per-program results

Counts are over every run of that program except t10_run1; the controls of t6 and t7 count with their program; choices seen in several runs are counted once. Coverage items are the spec writers' lists of observable behaviour (messages and their order, replies, console writes, state transitions, timer arms and cancels, carrier messages, exit status), each counted once at the strongest layer that fixes it: R checked rule, P checked protocol line, X prose only. Process wiring (spawns, the failure reporter, where `main` lives) is not in the list; section 10 says so as a limit. Spec size is the approximate count of non-blank lines inside code fences, by part, plus the `//` prose lines.

| | Attempts to a compiling program | Open choices a / b / c | Invented forms | Coverage R / P / X | Spec lines: protocol / rules / function rules / prose |
|---|---|---|---|---|---|
| t1 accumulate | 2, 1, 1 | 4 / 1 / 2 | 4 | 33 / 4 / 0 (37) | 19 / 14 / 7 / 6 |
| t2 stack_size | 1 | 6 / 1 / 1 | 3 | 8 / 9 / 0 (17) | 33 / 6 / 12 / 4 |
| t3 double_question | 5, 3, 4 | 6 / 0 / 4 | 2 | 7 / 6 / 0 (13) | 35 / 22 / 0 / 6 |
| t4 restart_after_fault | 8 (9 to link) | 4 / 1 / 3 | 4 | 20 / 3 / 5 (28) | 21 / 13 / 36 / 11 |
| t5 cancel_before_fire | 1, 2, 2 | 5 / 0 / 2 | 3 | 3 / 14 / 0 (17) | 29 / 7 / 7 / 6 |
| t6 bank | 4, 3, 5 | 7 / 1 / 5 | 5 (4 new) | 6 / 16 / 0 (22) | 42 / 11 / 6 / 5 |
| t7 two protocols | 13 | 5 / 1 / 6 | 6 | 13 / 15 / 1 (29) | 51 / 14 / 12 / 7 |
| t8 pure_clamp | 1 | 4 / 1 / 0 | 0 | 4 / 0 / 6 (10) | 0 / 7 / 9 / 5 |
| t9 retry_on_refused | 3 | 3 / 1 / 2 | 3 | 7 / 23 / 3 (33) | 54 / 17 / 12 / 7 |
| t10 store_roundtrip (run 2) | 3 | 5 / 2 / 3 | 8 | 48 / 29 / 4 (81) | 63 / 26 / 5 / 9 |

Round 1 attempts for comparison, t1 to t5: 3, 7-8, 6, 8, 5. Now: first run 2, 1, 5, 8, 1.

Per-program notes follow: what each generated program does, whether each rule holds on every arm, whether the output is right for the right reason, and the causes of differences from the original. "Rules hold" means every role rule, message rule and function rule I checked holds on every arm of the code; where a bound is only an obligation (the code does not check it) I say so.

### t1 accumulate
- Rules hold. `acc` computes `total = state + msg` and returns `(:reply, total, total)` on its one path; `reply = t + m`, `total′ = t + m` hold in all three runs. The console lines of the `emits` clause are printed in the stated order (nine writes per call). The message bound `0 ≤ msg ≤ 1000` and the sum premise `t + m ≤ 1000000` are not checked in code; the three calls (1, 2, 3, total at most 6) satisfy them.
- Right reason: the output is computed from the state and the message, not constants. The mutation (label, `repeat 4`) changed the output as the spec says.
- Versus the original: the original's `main` made the three calls itself. The generators added a client actor, because the spec has a `client` role that calls and ends the program, and a cast of the repeat count `3` from `main` to start it. The spec has no `env` role and no start message for the client, so that cast is a send the protocol does not list (b). All three runs did the same.
- Variance: run 1 split the program into three files and used `spawn_registered` and `call_registered`; runs 2 and 3 are single files (run 2 passes the worker ref as the client state). Run 2 wrote `last + r - r` only to avoid an unused binding (a wart caused by the compiler's unused-binding rule, c).
- Choices: a 4 (no supervisor, recursion for `repeat`, print mapping, bounds not checked), b 1 (the unlisted start message), c 2 (E3010; the dead binding).

### t2 stack_size
- Rules hold. `stack` is total: `m = 0` returns the length and leaves the list alone, any other `m` (negative too) is pushed and the reply is the new length. `llen` and `lpush` hold. The `length < 1000000` premise is not checked in code.
- Right reason: the two sizes are computed. Output `0`, `2`, exit 2.
- Versus the original: the same logic. The original's `main` does the calls; the generator again added a client actor started by a cast of `0` from `main` (b, the same gap as t1).
- Choices: a 6, b 1, c 1 (a W2300 warning that the state release of `stack` is not proven, no error).

### t3 double_question
- Rules hold. In all three runs the asker prints its line first and then casts `(:question, n)`; the doubler prints `n arrived at the doubler` and casts `(:answer, 2 * n)`; the asker prints the answer and `done` and calls `cast_exit(0)`. `state′ = s` holds on every arm. `2 · n` cannot overflow under the message rule (21, 42); the rule is not checked in code.
- Accepted set (criterion 7): see section 7. Runs 1 and 2 dispatch on `kind == :start` and treat every other tag as the answer; the doubler takes any tag. They cover the listed set and add a catch-all, which the plan allows. Run 3 types the tags exactly (`:start | :answer`, `:question`).
- Right reason: the causal chain asker, doubler, asker fixes the line order across the two actors; the withheld run confirms it (section 5).
- Versus the original: the original's messages are records `{ kind, reply_to, value }` and it has a supervisor and a reporter that exits 70. The spec writer used tuple messages without a `message record` line, so all three generators used tuples (the original's record is not reachable from this spec). Runs 1 and 2 kept a supervisor with two children (state 0, `:permanent`, allowed restart count 3 and window 5, values the spec did not state); run 3 has none. The exit by `cast_exit(0)` is new: the original never calls it and the golden relies on an `exit` line on standard input; the spec's `ends 0 by asker` made the generators add it.
- Choices: a 6, b 0, c 4 (E3010; E1055 unused tuple binding; E2023 tag type; the standard `Supervisor.silica` must be copied into the program directory).

### t4 restart_after_fault
- Rules hold. `starts_beh` gives `count′ = c + 1`, prints the first line every time and the second when the new count is 2, and calls `cast_exit(0)` there. `divide_beh` is `42 / msg`; for `msg = 0` the actor faults (the spec's `fails(:division_by_zero)`). The root `init` has strategy `:one_for_one`, 1 allowed restart, window 2000000000, one child `:inner`, `:supervisor`, `:permanent`; the inner `init` has 0 allowed restarts, one child `:divider`, `:worker`, `:transient`, initial state 0. All as the rules say.
- The output is right for the right reason: it needs the inner supervisor to restart exactly once. With 0 allowed restarts inside and 1 outside, the divider's death fails the inner supervisor and the root restarts it, so `inner_init` runs twice and sends `0` to `starts` twice. The generator observed both failure reports on standard error. Without the flag values of the 5d rules the second line would not appear. So the per-function rules on `init` fix the restart behaviour that the protocol cannot state.
- Versus the original: the same tree. Differences: the spec names `inner_init` as the inner supervisor's start function, but a child supervisor module needs `init/1` and a start function the child table names; the generator wrote `inner_init` for the logic and made `init` and `inner_child_start` call it (the child table names `inner@inner_child_start`, as the original does). The reporter only prints (the spec says a root failure never occurs in the run). `starts` is a registered plain actor outside the tree, spawned by `main`.
- Choices: a 4, b 1 (the spec names a start function the language shape does not allow; there is no form for a role that is a supervisor), c 3 (a child supervisor module must define `init/1` and its trait name must equal the module name; E3010 three times through wrong-line edits; `Supervisor.silica` not copied, E2092). Eight attempts to a clean compile, nine to link.
- Restart behaviour is prose-only in the notation (answer 5B): 3 of the 5 prose items. Reported with and without them in section 4.

### t5 cancel_before_fire
- Rules hold. All three runs: on `:start` they arm `:never` after 80 ms, cancel it at once, print the cancel result, arm `:check` after 300 ms; `:never` sets the state to true; `:check` prints the state and calls `cast_exit(0)`. `delivered′` follows the rule on all three arms. The catch-all arm in each run handles `:check` (and any other atom), which the plan allows.
- Right reason: yes. The cancel result is the value `cancel_timer` returns (printed with `print_atom`) and the delivered flag is the state, not a constant. A program that never cancels would receive `:never` after 80 ms, set the state to true and print `true`, so it would fail the expected output. (The label and exit mutations were run; a delay or cancel mutation was not, see criterion 6.)
- Versus the original: identical logic. The original's reporter exits 70 on a report with a non-normal reason; the generators' reporters only print.
- Choices: a 5, b 0, c 2 (E2003 on the type of `cancel_timer`'s result in all three runs; E3010).

### t6 bank
- Rules hold. `account` in module `bank`: `amount ≤ b` gives `(:reply, :ok, b − amount)`, otherwise `(:reply, :refused, b)`. Invariant `0 ≤ balance` is preserved on both arms (50, then 80 > 50 refused). No overflow: no addition. Message rule `0 < amount ≤ 1000000` is not checked at the send; the two amounts are constants that satisfy it.
- The three runs differ only in typing. Run 1's `account` ignores the tag and takes `(atom, int64)`; runs 2 and 3 take `(:withdraw, int64)` and return `(:reply, :ok | :refused, int64)`. Runs 2 and 3 bind the call result to `:ok | :refused`; the same statement crashed the compiler in the mutation 1 run (section 9).
- The run in the spec splits the client's work around each call (`on client receives r₁`). In all runs the call returns inline and the client does both calls and writes in one behaviour turn. The notation form for "the caller handles the reply" is invented by the writer and has no counterpart in the code (b).
- Right reason: yes (computed replies; the two mutations changed the output as the spec says).
- Choices: a 7, b 1, c 5 (E1069 `(:start, actor_ref)` as a parameter type; E1000 tuple bind with a literal tag; E2023 `_: :withdraw`; E3010; the E9003 crash).

### t7 two protocols, one actor
- Rules hold. The `account` behaviour takes `(:withdraw, int64) | :audit`; the withdraw arm gives `:ok` or `:refused` with `refused′ = f + (0 or 1)` and prints `balance: N` before replying; the audit arm gives `:flagged` when `refused > 0` and `:clean` otherwise (`audit_verdict`). Not exercised by the run (no `:audit` is ever sent) but correct by inspection. The `f < 1000000` premise is not checked.
- Order of the two writers: the account prints inside its handling before the reply, the client prints after the reply: the causal chain the spec states in prose. In all of t7 this is the only prose-only item.
- Differences from the original hand-written program: none in the output. Thirteen attempts: E2023 and E2005 on tuple patterns over the sum type, E9003 and E9002 (crash), E3010 (section 9). The generator's first working shape binds the `case` inside a plain sequence.
- Choices: a 5, b 1 (reply handling again), c 6.

### t8 pure_clamp
- Rule holds: `clamp` is a nested `case`, the three arms and `lo ≤ clamp ≤ hi` hold for `lo ≤ hi` (the precondition is an obligation on callers, not checked). `main` prints four results and returns 0.
- The notation cannot state what `main` prints or returns for a program with no actor (6 of 10 items are prose). The output matches because the prose block says it, so this is luck of a good prose block, not of the rules.
- Choices: a 4 (no actors, so no reporter; `0 - 5` for `−5`; nested `case`; precondition unchecked), b 1 (the printing and the exit of a non-actor `main`), c 0. One attempt.

### t9 retry_on_refused
- Rule holds. `account` handles `(:withdraw, int64)` and `(:deposit, int64)`; `retry_if_refused(acct, r1)` returns `r1` unless it is `:refused`, in which case it deposits 25, withdraws 30 once more and returns that answer. The second withdraw is not retried again: "exactly once" holds. The deposit premise `b + amount ≤ 1000000` is not checked (20 + 25).
- The branch is the point of t9. The run shows the retry trace only. The other trace (the first answer `:ok`) and "exactly once" are in the prose block, and the generator wrote them from the prose. The function rule on `retry_if_refused` covers the non-retry case, and that is what forced the helper's name into the spec. The code is correct on both traces by inspection, but nothing in the checked layers fixed the other trace. Version 2 has no choice in a run (b, expected).
- Choices: a 3, b 1 (the branch), c 2 (E1057 a sequence as a case-arm right-hand side; E3010). Three attempts.

### t10 store_roundtrip (t10_run2, the blind run)
- Rules hold. The `owner` behaviour handles all ten listed messages. `(:link_up, info)` prints `link_up ` then the text; `(:log, a, b, c)`, `(:tx_credit, n)`, `(:synced, n)`, `(:rx_end, n)` print their lines; `(:rx, seg)` unframes the segment with a fresh framing state, checks format `:etf` and schema 3, decodes and prints the reading or the note; a rejected or partial record prints nothing (the spec's note says so); `(:link_down, why)` prints for any reason except `:closed`, and for `:closed` arms the 300 ms timer whose delivery (`:settled`) prints the last two lines and calls `cast_exit(0)`.
- `ends` with close and wait (F4): the owner sends `:close` in its `(:rx_end, 3)` handling, waits for `(:link_down, :closed)`, arms the timer, and exits after the `:settled` writes. The structural check would match close, wait and `cast_exit`. A variant that exits without the close was not generated.
- Conformance difference: the run says `owner ⇝ store : (:open, owner, "")`. The generated `main` sends the `:open` (the owner does not exist yet when the carrier starts), as the original does. So one send site has a different sender than the spec says (b: the spec writer put the wrong role on it, and the notation has no way to say "the starting code sends it"). The output is not affected.
- Right reason: the owner prints only what the carrier sends back, so output depends on the real round trip through encode, frame, store, replay, unframe, decode.
- Choices: a 5, b 2 (the `:open` sender; `stored(v)`, which is a function-like term defined only in prose, with the segment count per value unstated), c 3 (E2024 a binding named with a keyword; E3010 unused `mem(normal)`; a decode warning). Three attempts.
- Excluded: t10_run1 (contaminated, one attempt, matched).

## 4. Coverage in the combined design

Items per program as in section 3. Percent is R+P over all items.

| | Items | R | P | X | Fixed by checked text | Prose only |
|---|---|---|---|---|---|---|
| t1 | 37 | 33 | 4 | 0 | 100% | 0% |
| t2 | 17 | 8 | 9 | 0 | 100% | 0% |
| t3 | 13 | 7 | 6 | 0 | 100% | 0% |
| t4 | 28 | 20 | 3 | 5 | 82% (92% without the 3 restart items) | 18% (8%) |
| t5 | 17 | 3 | 14 | 0 | 100% | 0% |
| t1 to t5 | 112 | 71 | 36 | 5 | 96% | 4% |
| t6 | 22 | 6 | 16 | 0 | 100% | 0% |
| t7 | 29 | 13 | 15 | 1 | 97% | 3% |
| t8 | 10 | 4 | 0 | 6 | 40% | 60% |
| t9 | 33 | 7 | 23 | 3 | 91% | 9% |
| t10 | 81 | 48 | 29 | 4 | 95% | 5% |
| all ten | 287 | 142 | 126 | 19 | 93% | 7% |

Reading the table: the protocol lines (P) carry about a third of it, and the role rules with `emits` (R) about half. The protocol P items are checked only in the sense that a future structural checker would match them; today they are lines I matched by hand. The 100 percent rows depend on the writers' item lists: spawns, the reporter and where `main` lives are not items. If wiring were counted as prose, the percentages would be lower in every row and the order would stay the same.

**Control against combined** (the control spec keeps only the per-function rules and a prose block):

| | Combined: R / P / X | Control: R / X | Share fixed, combined vs control |
|---|---|---|---|
| t6 | 6 / 16 / 0 (22) | 4 / 18 | 22 of 22 vs 4 of 22 (18%) |
| t7 | 13 / 15 / 1 (29) | 7 / 22 | 28 of 29 vs 7 of 29 (24%) |
| t8 | 4 / 0 / 6 (10) | 4 / 6 | same: no protocol exists in either (40%) |

Attempts did not rise in the control runs (t6 3 against 4, 3, 5 for the combined runs; t7 10 against 13), so the extra prose cost no attempts. What the control shows is how little a function rule says about sends, writes and order (the same finding as round 1, now with the notation completed). The control programs produced the expected output because the prose block said everything.

## 5. Variance, withheld output and mutations

**Variance** (three runs each):

| | Attempts | What differed | What did not |
|---|---|---|---|
| t1 | 2, 1, 1 | file split (3 files or 1), registered names or refs, `last + r - r` wart | output, exit 2, one client actor, no supervisor, `repeat` as recursion |
| t3 | 5, 3, 4 | supervisor with two children (runs 1, 2) or none (run 3); message type `(atom, int64)` or exact tag types; one catch-all dispatch or typed arms | output, exit 0, tuple messages, all effect forms the compiler wanted |
| t5 | 1, 2, 2 | helper functions (`on_start`, `on_check`) or inline; `self()` bound or used inline | the same four steps in the same order, same catch-all arm for `:check`, `cancel_timer` result typed `atom` |
| t6 | 4, 3, 5 | `account` ignores the tag or types it; `:ok | :refused` typed or `atom`; helper `show` | output, no supervisor, two calls in one behaviour turn |

All twelve runs of the four variance programs produce the expected output. The (a) items vary, as they should (module layout, supervisor yes or no, helper names). The (b) items do not vary: the same start cast (t1), the same reading of the split reply handling (t6) in every run. So the (b) gaps are properties of the spec and not noise of the generator.

**Withheld expected output** (t3_run2, t6_run2): the generators got the spec only. I derived the output from the spec first (in the writers' notes), and each generator's own derivation (`derived.txt`) agrees: derived text, program output and expected output are the same for both. Both specs fix the output completely, including the order of the two actors' lines (t3, by the causal chain).

**Mutations** (six, all followed):

| Mutation | Change | Output of the generated program |
|---|---|---|
| t1 mutation 1 | label `Received message` becomes `Got message` | the three lines change; exit 2 |
| t1 mutation 2 | `repeat 3` becomes `repeat 4` | a fourth block, final total 10; the stale "three calls" prose was ignored |
| t5 mutation 1 | label `cancelled message delivered: ` becomes `never delivered? ` | line 2 changes |
| t5 mutation 2 | `ends 0` becomes `ends 7` | exit status 7; the stale `cast_exit(0)` prose was ignored |
| t6 mutation 1 | `a₂ = 80` becomes `a₂ = 40` | `withdraw 40: :ok`; the stale `a₂ = 80` prose was ignored |
| t6 mutation 2 | opening balance 100 becomes 40 | both withdrawals refused |

## 6. Stability (two spec writers, t3 and t5)

The second writer (B) saw section 12 and the original, not the first spec.

| Topic | Writer A (first spec) | Writer B | Agree? |
|---|---|---|---|
| Typed console writes and their `sends` lines | `write(string)`, `write(int64)`, `write_line(string)`, one line per type (t5: `write(atom)`, `write(boolean)`) | the same | yes |
| Run structure: handlings, `ends 0 by R` | handlings with `end`, `ends 0 by R` | the same | yes |
| Timer lines in the run | `after N ms as t`, `cancels t as c` | the same | yes (B also put timers and a cancel in a role rule's `emits`; A did not) |
| Console ownership and `:close` | invented `owns R : console` | no `owns`; `:close` only in `sends`; notes say ownership is open | no |
| Message declaration and shape | `message (:start, int64)` per tuple (t3); none for t5 | t3: `message record Msg(kind, reply_to, value)` with constructor and pattern forms; t5: `message atom` | no |
| Role-rule `emits` and arms | conditional `m = … ⇒ emits …` to any role; catch-all arms left out | the same plus `otherwise ⇒ emits`, catch-all arms written into the rule, timers and `cancel` inside `emits`, opaque predicates | partly |
| Library naming | `uses std@timers` (t5) | none | no |
| `by cast` on a send | used | used | yes (both invented the same form, §12.2 shows only `by call`) |

Forms invented, counting each writer's own list: t3, writer A 2, writer B 8; t5, writer A 3, writer B 6. Of five main topics (typed writes, `ends`/ownership, timer lines, message declaration, role-rule emits) the writers agree on two clearly (typed writes, timer run lines) and `ends` only in part (`owns` differs). That is not the four of five the plan asked for.

## 7. The ten pass criteria

| # | Criterion | Result | Evidence |
|---|---|---|---|
| 1 | Behaviour: t1 to t5 compile, output and exit match, two of three runs for the variance programs | **Pass** | 27 of 27 runs (26 of 26 without t10_run1) match under `cmp`; t1, t3, t5 three of three; t2 and t4 one of one |
| 2 | Open choices: spec gaps (b) at most about 7 on t1 to t5, and none of accepted messages, binding, console writes, exit, timers has more than one gap per program | **Pass** | (b) is 3 on t1 to t5 (t1 and t2 the unlisted start message, t4 the supervisor start function), against about 20 in round 1; accepted messages 0, console writes 0, exit 0, timers 0, binding 1 per program at most |
| 3 | Invented forms: at most one per program on the reused five, and the two writers agree on four of five topics | **Miss** | Writer A invented 4, 3, 2, 4, 3 forms on t1 to t5; writers agree on two topics of five (section 6) |
| 4 | Coverage: at least 80 percent checked, at most 20 percent prose, on t1 to t5 (t4 reported with and without the restart items) | **Pass** | 107 of 112 items (96 percent) fixed by R or P; prose 4 percent; t4 82 percent, 92 percent without the restart items |
| 5 | No hangs, and every exit status is the one the spec states | **Pass** | all programs ended through `cast_exit` by the role named in `ends`; no timeout in 27 runs; the statuses match the specs (exit 2 for t1 and t2, 0 for the others, 7 for the t5 mutation) |
| 6 | Right reason on t5: a mutation of the delay or cancel changes the output, and a program that never cancels fails | **Pass, with a caveat** | all three runs compute `c` and the delivered flag; a program that never cancels prints `true` and fails the expected output; but the two mutations that were run changed a label and the exit status (the plan's delay or cancel mutation was not made, because one line cannot remove the cancel, as the t5 notes say) |
| 7 | Accepted-set check in t3 and t7: the `sends` lines name who takes which message without prose, and the behaviour covers the listed set | **Pass** | t3 (three runs) and t7 cover every listed message (`:start`, `:answer`, `:question`; `(:withdraw, int64)` and `:audit`); the catch-all arms of t3 runs 1 and 2 are allowed; no run sends a message the protocol does not list except the t1 and t2 start cast (counted as a gap under criterion 2) |
| 8 | Mutations: at least five of six followed | **Pass** | six of six; three of them overrode stale prose in the mutated spec |
| 9 | New pieces: t6, t7, t8, t10 specified without a new form on more than half of their topics; t9 expected to expose a gap | **Miss** | t6 (4 of 6 topics without a new form) and t8 (no invented forms, but console and exit are prose) pass; t7 (2 of 6) and t10 (8 invented forms, most topics) miss; t9 exposed the branch gap as expected; 1 of the 10 programs needs a branch |
| 10 | Overflow: the t1 and t6 specs make the premise visible and the hand check finds it provable from the stated bounds | **Pass, with a caveat** | t6: `0 ≤ balance`, `amount ≤ b ⇒ b − amount ≥ 0`, message bound, no addition: fully provable. t1: the premise `t + m ≤ 1000000` is a visible line of the role rule (round 1's hidden finding), provable for the run (total at most 6) and not from the role invariant and message bound alone, because `total ≤ 1000000` and `msg ≤ 1000` do not imply the sum fits; the premise is the obligation on the sender |

Judgement notes: the miss on 9 depends on how "topic" is counted. I counted per program the topics it exercises (accepted messages, binding and state, console writes, exit, domains, timers, carriers, other) and asked whether any new form was needed; a different reader could move t6 or t7 by one topic.

## 8. Proposed notation changes, ranked

From the invented forms, the unclear points of the writers and the (b) gaps. Counts are programs affected.

1. **The start of a run: who sends the first message, and every send must be listed.** Roles that act at the start (the client of t1 and t2, the supervisor `inner` of t4, the owner of t10) and the world's start messages had no form; t1 and t2 generators sent a message the protocol does not list; t10's `:open` had the wrong sender. Proposal: a run line `env ⇝ R : m` is the only way the world sends, and a role that acts at start has a line `R starts`; every send in the program, `main`'s included, must be in a `sends` line. Closes (b) in t1, t2, t10 and the invented forms of t2 (3), t4 (2). Four programs.
2. **A call's reply handled in the same step.** All three t6 generators and the t7 and t9 generators wrote the call inline. The split `on client receives r₁` form the writers invented does not match how a call works. Proposal: `client ⇝ account : m by call as r` binds the reply, and the client's following lines stay in the same handling; `as reply` stays for the callee. Closes (b) in t6, t7 (and the invented forms 2 and 3 of t6). Four programs, about six spec lines in each.
3. **Console ownership and `ends`.** `owns R : console` was invented by every one of the ten writers; writer B left it out; `by cast` was invented by both stability writers. Proposal: define both. Either `owns` is part of §12.4 (stated once, per protocol), or the owner is derived from `ends N by R`; and `by cast` is listed next to `by call` in §12.2. Ten programs.
4. **A premise form for state and message together.** `Γ ⊢ t + m ≤ N` (t1, t2, t4, t7, t9) and chained or conjunctive guards (`m = (:withdraw, a) ∧ a ≤ b ⇒ …`, `m = :audit ⇒ f > 0 ⇒ …`) were invented in five programs. Proposal: state them in §12.7 with one example, and say which of them the checker must discharge from the invariant (t1's sum premise is the case).
5. **Carriers and library protocols: declaration forms.** t10 invented eight forms (carrier parameters in `roles`, `uses`, the function-like term `stored(v)`, a binder inside a sent value, empty handlings, a timer in `emits`, a pattern on a decoded value). t5 invented `uses std@timers`; writer B omitted it. Proposal: one `uses` form, the library protocol's role declaration with its parameters, a standard function for "the stored form of a value" with its segment count, and permission for empty handlings and for timers in `emits`.
6. **Message shape: tuple or record.** Writer A used tuples, writer B a `message record` with constructor and pattern forms; the original uses a record. Say that an abstract tuple shape admits records whose fields match positionally (or does not), and give the record constructor and pattern forms if records are allowed.
7. **Output and exit of a program with no actor (t8).** 60 percent of t8 is prose. Add either a one-role protocol with the console, or `main` as a role with `ends N`.
8. **Choice in a run (t9).** One of ten programs needs a branch; its other trace and "exactly once" were prose. Add `choice` or `when` only if a second program needs it, or state the other trace as a second run of the same protocol (cheaper).
9. **Supervisor start function (t4).** The writer invented a role with no behaviour (the supervisor), and named a start function the language shape does not allow. Say in §12 that a supervisor role has the `init` rules and that the child spec names its start function.
10. **Small items.** Empty handlings (t10, t5's `:never` arm that the run never takes); catch-all arms in role rules (writer B put them in; §12.2 says they are outside the rules; say which); a write of an empty string as `write_line("")`; the index of `repeat` used directly as a message (t1).

Decisions of the design document section 9.9 that these results settle or inform: the accepted-set check as cover (answer 1) worked in t3 and t7 without a miss; the typed-write forms were stable (both writers agreed); the timer lines were stable; supervision stays out of the notation, and the 5d rules on `init` fixed the restart behaviour that the protocol could not (t4).

## 9. Compiler and docs findings

None of these is a specification problem. Items 1 to 6 are compiler findings, items 7 to 13 docs findings. Trials exist for two; the others need one (the "add trials for gaps" practice).

1. **E9003, then E9002, the compiler crash.** Two sightings this round; round 1 had two more (a list operation in a tuple case arm, and a library module), so four in all. Both of this round's crashes are on union or sum types:
   - t7_run1, `bank.silica`: `fn account(msg: (:withdraw, int64) | :audit, …)` with a function-body `case msg of { (:withdraw, amount: int64) -> …; :audit -> … }`. The same case bound inside a plain `sequence` compiled.
   - t6_mut1, `main.silica`: `r: :ok | :refused <- call(bank_ref, …)`, a call result bound to a union of atom literals, crashed during emitting (log in `sample5p_gen/t6_mut1/cc_attempt2_crash.log`). `r: atom` compiled. The identical statement compiled in t6_run2, t6_run3 and t7_run1's `attempt` function, so the crash depends on the surrounding code. I did not confirm that three of the four sightings share the union or sum shape: this round's two do, and the round 1 pair does not obviously (list operation in a tuple case arm).
   - A trial exists for the first shape: `trials/compile_defects_list_op_in_tuple_case_arm_addition` (it did not reproduce five times in five with the current compiler). New trials are needed for the sum-type case and the union-of-atoms call result.
2. **`cancel_timer` type.** The specification (§22.14) types it `-> :cancelled | :not_found`; the compiler gives E2003 (`cancel_timer returns atom, expected :cancelled | :not_found`) when the result is bound to that union. Seen in t5_run2, t5_run3, t5_mut1, t5_mut2 (every timer run that bound the union). The generators bound `atom`. One of the two is wrong: the compiler or §22.14.
3. **Trait-call comparison.** `.error "unsupported prim type"` on a comparison of the result of a trait call (the how-to's Example 5). Trial: `trials/compile_defects_trait_call_comparison_addition`. Not hit by a generated program; found while writing the specs.
4. **E2005 on a tuple arm over a sum.** `case msg of { (:withdraw, amount: int64) -> …` over `(:withdraw, int64) | :audit` in a function body gives "case pattern does not match scrutinee type" when the arm body is a block; binding the case in a sequence compiles (t7_run1, t7_control). Possibly intended; the docs do not say.
5. **E1000 and E2023 on tuples with a literal tag.** A bind pattern with an atom literal (`(:withdraw, amount: int64) <- msg`) does not parse (E1000, t6_run1, t6_run3); `(_: atom, …)` against a literal-tagged tuple type is E2023 (t6, t7, t3); `(:start, actor_ref)` as a parameter type is E1069 (t6_run3, t7_control). Check whether these are intended; the generators worked around all of them with `_: :tag` or a looser `atom` type.
6. **E1057.** A `sequence … end` cannot be a case arm's right-hand side (t9_run1; round 1 saw it too). Check whether it is intended and, if so, say it where case arms are described. Also E2024: a binding named with a keyword (`rec`) is rejected (t10_run2); the keyword list in the docs should say so.
7. **E3010 (effects are local) tripped 14 runs.** (t1_run1, t3_run1, t3_run3, t4, t5_mut2, t6_run2, t6_run3, t6_control, t6_mut1, t6_mut2, t7_run1, t7_control, t9, t10_run2.) The rule is in the docs, in one paragraph after the `boom` example in the language guide; the generators still declared effects on a sequence whose own steps do not use them, because they declared the effects of the helpers. It needs a place in the effects section, and probably a better message that names the helper.
8. **Trait name equals module name.** A child supervisor's trait name must equal its module name, or the link fails with an undefined `_silica_supervisor_start_…` symbol (t4). Not documented.
9. **A child supervisor module needs `init/1`.** Without it E2092 (t4). Not documented where a new program would look.
10. **`Supervisor.silica` must be copied into the program directory** (t3 runs 1 and 2, t4): without it E1009 or E2092. The guide says "compiled with the standard-library `Supervisor.silica`" but not that the file must be in the directory.
11. **`print_atom` and `print` are not listed** in the print builtin list of the language guide (`print_string`, `print_int64`, `print_boolean`, `print_char`, `println`, `println_stderr`). Every timer, bank and carrier program needs `print_atom`; the brief had to name it. The guide should list both.
12. **Unused-binding rule gives a wart** (t1_run2: `last + r - r`), E1055 for unused tuple bindings (t3, t6_control) and `_` rules should be stated with the effects rules.
13. **W2300** (state release not proven, no error) on t2, t7 and t10 behaviours that update a list or record with a function that is not a logging updater. A warning only; noted because a clean spec-to-program path should not warn.

Round 1 items that did not recur: the stale `spawn` form and the stale `first_program` example (the docs were corrected before this round, and no generator hit them).

## 10. Bearing on the open items, and limits

**Bearing.** The revised notation closes round 1's gap classes: accepted messages, console writes, exit and timers went from at least one gap per program to none in t1 to t5; the combined design fixed 96 percent of the observable behaviour of t1 to t5; mutations are followed; withheld outputs are fixed by the spec. What it does not yet do is stay stable: every writer invented forms (section 8, items 1 to 5 are the top of that list), and the notation for carriers (t10) is the least settled part. The per-function layer remained the only place that fixed exact configuration (t4's flags) and the sum premise (t1), as in round 1; the protocol layer carried the rest. Together they leave little in prose when the program has actors (4 percent of t1 to t5) and a lot when it has none (t8, 60 percent).

**Limits.** No proof was attempted; how often an LLM's function rules would be accepted by a prover stays unknown. Ten small programs, one generator model and, for most programs, one run do not cover scale, a stronger or smaller model, or an engineer writing a spec for a new program. The classification (a), (b), (c) and the coverage items are the spec writers' and my judgement, and the writers knew the originals. Four of the five new originals (t6 to t9) were hand-written for the round, so their goldens were derived by hand before the generators ran. The generator brief fixed the mapping of `write`, `ends`, `call`, `after` and `cancels`, so exit and console choices are close to zero by construction. Wiring (spawns, the reporter, supervision placement, where `main` lives) is not in the coverage items. The console carrier and `(:text)` do not exist, so the typed writes were matched to `print_*` by hand (F2). Supervision and restart are not in the notation; t4's restart chain was reported as prose, not resolved. The timers and carrier library protocols were exercised only through t5 and t10, and t10 has one blind run.
