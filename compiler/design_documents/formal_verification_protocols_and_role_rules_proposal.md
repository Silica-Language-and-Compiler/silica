# Proposal: protocols and role rules as the abstract language

Status: **Merged into [formal_verification_propositions_design.md](formal_verification_propositions_design.md) (section 9, the protocol layer, and section 8 entries (i) to (p)) on 2026-12-25.** Decisions 1 and 2 are decided, with the owner's clarifications; decision 4A is withdrawn; the other decisions are open for the protocol layer and are decided with the revised notation and the second sample round (design document section 9.9). The rest of this document is kept as the record of the discussion; where it differs from the design document, the design document governs. Estimates are rough.

**Revision, 2026-12-26 (step 5p, first half).** Section 12 is the revised notation (version 2), written from the 9A results. Where sections 4 to 6 differ from section 12, section 12 governs for the second sample round. The 11 notation questions of section 12.9 were **decided by Lee on 2026-12-26** and section 12 is revised to the answers (no `str`/`++`, typed console writes, no supervision protocol, carriers as roles, the console as a carrier; the accepted set is fixed in the protocol and the behaviour must cover it). It is provisional until the second round is run. The plan for the round is [formal_verification_sample_test_5p_plan.md](formal_verification_sample_test_5p_plan.md).

Related: [formal_verification_propositions_design.md](formal_verification_propositions_design.md) (the design this builds on), [how_to_write_code_with_proofs.md](how_to_write_code_with_proofs.md) (notation and examples), [formal_verification_plan.md](formal_verification_plan.md) (stages).

## 1. Goal

The rules should act as a more abstract programming language. The engineer, with an LLM, writes only abstract specifications. An LLM generates the Silica code. The compiler proves the code matches.

**Guiding principle.** Each fact is stated once, at the most abstract level that can hold it. No implementation detail appears in the specification. That means no `spawn`, no supervision, no stack or state policy, no `sequence` block, no effect list, no region, no memory class, no function name or signature, no reply-tuple shape, and no `main`.

Implementation is the LLM's job. It follows the language conventions: the small-`main` rule, the default policies, and the rest.

## 1.1 Fit with the original approach

The formal verification work started from a stated approach ([formal_verification_plan.md](formal_verification_plan.md), goal and intent; [silica-formal-verification-specification.md](silica-formal-verification-specification.md) for the notation). This table checks the proposal against each point of it.

| Point of the original approach | In this proposal | In line? |
|---|---|---|
| Verification is written as inference rules: premises, a line, a conclusion, every judgment `Γ ⊢ …` | Message rules, role rules and abstract operation rules are inference rules (sections 5 to 7). Protocol conformance is defined by inference rules too (below). | Yes |
| The compiler proves it itself: no external solver, no proof files, no separate checker; every compile | Conformance and rule proofs run in the compiler on every compile. The protocol runner (section 4.2) is a reference run inside the compiler, not a tool. | Yes |
| Specification first: the engineer writes the rules, an LLM generates the code, the compiler proves it | This is the whole proposal: the engineer writes protocols and rules, the LLM writes the code and the function rules. | Yes |
| Front-end only: no emitter or runtime change; the same proof on all five targets | Protocols, conformance and the link-time check are front-end work. Nothing in the emitters or the runtime. | Yes |
| Total correctness; no `assume`; an unproved rule is a compile error; no run-time fallback | Unchanged. Termination measures stay. A message outside every protocol, or a behaviour that does not conform, is a compile error. Nothing is checked at run time. | Yes |
| Rules are written in the inference-rule notation | A `protocol` is a new kind of declaration, not an inference rule. | **Partly** |

**Closing the one gap.** A protocol is a declaration, but what it means is defined by inference rules. Protocol conformance is defined in silica-formal-verification-specification.md, in the style of multiparty session types. The protocol (the *global* type) is projected to each role (the *local* type, written `π(R)` below). A role's behaviour then conforms to its local type, and judgments such as

```
Γ ⊢ account : banking.account
```

(the behaviour bound to role `account` conforms to its role in `banking`) are derived by introduction and elimination rules for `send`, `call`, `reply` and `cast`, as the existing sections derive judgments for tuples and references. The `protocol` text is the engineer's surface for the global type, as `rule` is the surface for a rule. Nothing the prover accepts is outside the judgments.

**Sketch of three such rules.** This is a sketch. The exact judgments, the form of the projection `π(R, p)` ("what role R does at point p") and the treatment of `∥` are to be worked out in the specification (section 10, item 11).

```
rule
  Γ ⊢ π(R, p) = call S with T replies U    Γ ⊢ m : T
──────────────────────────────────────────────────── call
  Γ ⊢ call(s, m) at p : U       (the call is well-formed; the binding has type U)
end

rule
  Γ ⊢ π(R, p) = reply U to S    Γ ⊢ e : U
──────────────────────────────────────── reply
  Γ ⊢ (:reply, e, s′) at p       (continues as π(R, p+1))
end

rule
  Γ ⊢ π(R) = receives T₁ … Tₙ    for each i:  Γ, m : Tᵢ ⊢ caseᵢ conforms π(R, after Tᵢ)
────────────────────────────────────────────────────────────────────────── role
  Γ ⊢ behaviour : P.R
end
```

A `cast` rule is the `call` rule without the reply: `π(R, p) = cast S with T` and `Γ ⊢ m : T` give a well-formed send of type `unit`. A protocol line that no rule derives is an unproved conformance, and so a compile error.

**Why verification stays possible: a decidability note.** Conformance is decidable only under restrictions that the decisions below already lean toward:

- **one actor per role** (decision 7A);
- **actor references passed only through declared messages**, as `actor_ref(role)` (decision 13);
- **defined restart semantics** (decision 8);
- **order fixed, or explicitly marked `∥`** (decision 5B).

Without them, conformance for actors that pass references freely is undecidable in general: the set of actors a role stands for, and the order messages can take, are then not finite. These four decisions are what keep verification possible. They are not matters of taste, and each of them carries a pointer back to this note.

**Two stated limits.**

- **(a) Only output through the console role is proved.** A print outside a protocol is not covered (section 4.1).
- **(b) The whole-protocol check needs the whole application.** It runs at link time, not per module (section 4.6).

## 2. How the design got here (options considered)

The question was: if the verification data existed alone, how should it be organized so an LLM can generate the code?

| # | Option | For | Against |
|---|---|---|---|
| 1 | **Rules only.** Premise and conclusion properties only. The LLM searches for code that satisfies them. | The most abstract. | Under-specified. It needs terms for output, actors and builtins. A failed proof does not say how to fix the code. |
| 2 | **Executable rules.** Rules limited to defining equations, with no regions, memory or effects. They can be run as a reference. The LLM adds concrete detail. The prover checks equivalence. | Unambiguous. | Close to writing the program twice. |
| 3 | **Refinement layers** (B / Event-B style). Each level is proved against the one above. | A clear framework. | A chain of levels to write and maintain. |
| 4 | **Protocol rules for actors** (session-type-like), plus function rules. | Messages and order are stated in one place. | Needs a conformance checker. |

### 2.1 The intermediate recommendation, and why it was rejected

The intermediate recommendation was: option 3 as the framework, option 2 for functions, option 4 for actors. For the ping-pong trial it looked like this:

```
protocol ping_pong
  message (:ping) replies :pong
  client ⇝ server : (:ping)    by call
  server ⇝ client : :pong      as reply
end

rule
  Γ ⊢ msg = :ping
──────────────────────── server
  Γ ⊢ server(msg, s) = (:reply, :pong, s)
end

rule
  Γ ⊢ r = call(server_ref, (:ping))
──────────────────────────────────── ping_client
  Γ ⊢ r = :pong
end

rule
  Γ ⊢ s = spawn(server, 0)    Γ ⊢ supervise(s)
────────────────────────────────────────────── main
  Γ ⊢ main() = 0
end
```

(The shape is a sketch. The equations were written as executable definitions of `server`, `ping_client` and `main`.)

It was rejected for two reasons, both from review:

1. **Duplication.** The equations for `server` and `ping_client` repeat what the protocol already says: the messages, their order and the replies. A fact stated in two places can drift apart.
2. **Implementation detail.** `spawn`, `supervise` and `main` are choices the LLM makes under the language conventions. They are not part of what the engineer wants. They also make the specification longer than it needs to be.

The proposal below keeps the protocol, drops the executable equations for actors, and leaves everything that is not a fact about behaviour to the LLM.

## 3. The proposal in one page

Engineers write three things:

| Written by the engineer | States | Section |
|---|---|---|
| **Protocol** | message types and reply types (declared once), messages, their order, replies, termination | 4 |
| **Message rule** | what a sender must establish (as today) | 5 |
| **Role rule** | how a role chooses its reply and changes its state; only what the protocol cannot say | 6 |

A module may declare any number of protocols, each one conversation (section 4.7). Protocol conformance is itself defined by inference rules (section 1.1), so the three items above stay inside the original approach.

For a computation with no actors, the engineer writes one abstract rule that is a full functional specification (section 7).

The LLM writes:

- the Silica code;
- the per-function rule for every function and every function literal it generates (section 8).

The compiler:

- checks the code against the protocol (conformance), and at link time checks that every `call`, `cast` and `send_after` of the application matches a step of some protocol (section 4.7);
- proves every rule, including the LLM-written function rules;
- computes the expected output of a trial by running the protocol (section 4.2).

## 4. Protocols

A protocol holds the messages, their order, the replies, and how the system ends. Draft syntax:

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

This is the whole specification of the trial `actor_ping_pong_two_actors`. It needs no rules beyond the protocol. The message type `(:ping)` and the reply type `:pong` are declared once, on the `message` line. The server holds no state, so none is declared. The `ends 0` line gives the exit code.

How to read it:

- `message T` declares a message type. `message T replies R` declares a message type that is called, and the type `R` of its reply. Declarations come before the lines that use them (section 4.5).
- `a ⇝ b : m` means role `a` sends message `m` to role `b`. `m` must have a declared message type (section 4.5).
- `by call` means the sender waits for a reply. `as reply` marks the reply. `by cast` (the default) is a send with no reply.
- Lines are in order within one causal chain. How unrelated chains are ordered is open (section 4.4).
- `ends` says how the program terminates and with what exit code.

### 4.1 Output is a role

Printing is a message to a role, `console`. So output order is fixed by the protocol, like any other order. The LLM chooses `print_atom`, `println` and `device_io`. The spec says only that the text is sent to `console`. Limit: only output that goes through the console role is proved. A print outside a protocol is not covered (section 1.1).

### 4.2 Expected output is computed

The trial's expected output (`.scout`) is today written by hand or derived from a real run. With a protocol, the expected output is the sequence of messages sent to `console`, so it can be computed by running the protocol. For `ping_pong` that is `:ping`, a newline, `:pong`, a newline. A mismatch between the program's real output and the computed one is then a finding about the program, not about the golden.

This needs a protocol runner (section 10). It is a reference run of the protocol only. It does not run the generated code.

### 4.3 Messages outside the protocol cannot arrive

The compiler checks every sender: every `cast`, `call` and `send_after` must be a line of some protocol. So a message outside the protocol cannot arrive. Two things follow:

- Catch-all and error arms vanish from the specification. In the trial, `_: atom -> :error` in `server` exists only because nothing says which messages may arrive. A protocol says it.
- State that no line uses vanishes too. The ping-pong server needs none.

This also fills an existing gap. The propositions design records that `actor_ref` is untyped and that nothing ties a `cast` target to the behaviour that runs there (section 5.2 of that document). A conformance checker is the first thing that does.

### 4.4 Ordering across actors

Unrelated chains need a stated rule. The cast ping-pong trial shows the problem. Its header comment says Alice prints `kick`, then `done`. Its golden `actor_cast_ping_pong_roundtrip.scout` has `pong` and `kick` but no `done` line, and the program exits without waiting for it. So the order of `pong` and `kick`, and whether `done` is printed at all, are not fixed by the program. A protocol has to say.

A protocol for it, with the draft order notation:

```
protocol cast_ping_pong
  roles     env, alice, bob, console
  message   actor_ref(alice)
  message   (:kick)
  message   (:done)
  env   ⇝ bob      : alice                 by cast
  env   ⇝ alice    : (:kick)               by cast
  alice ⇝ console  : "kick\n"
  bob   ⇝ console  : "pong\n"
  bob   ⇝ alice    : (:done)               by cast
  alice ⇝ console  : "done\n"
  order    "kick\n" ∥ "pong\n"
  ends     0
end
```

Cast messages have no `replies` part. `actor_ref(alice)` is the type of a reference to the actor playing role `alice`. It is the typed form of Silica's existing untyped `actor_ref`, with the role as argument. It is not written `ref(alice)`, because `ref(L, normal, T)` and `ref?(…)` are existing region references (section 4.5). `env` is the outside stimulus. It is not `main`: how the LLM starts the actors is its own choice. `∥` marks two events that may happen in either order. Without `order`, the proposal's default would have to be chosen (decision 5).

If the protocol says `done` must be printed, the program must wait for it. The compiler cannot prove that without a rule for how `ends` relates to pending messages (decision 6).

### 4.5 Message and reply types

**The protocol is where message and reply types are declared, once.** Rules and code take them from there.

Form. Each message type is declared on a `message` line. A message that is called carries its reply type on the same line:

```
message   (:withdraw, int64) replies :ok | :refused
message   (:kick)
```

Types only are written in the declaration. Field names such as `amount` come from the patterns in the steps and rules (`(:withdraw, amount)`), not from the `message` line.

**Naming.** A typed reference to the actor playing a role is written `actor_ref(role)`, for example `actor_ref(alice)`. `actor_ref` is Silica's existing untyped actor reference type, so the role argument reads as its typed form. The form `ref(role)` is not used: `ref(L, normal, T)` and `ref?(…)` are region references, and the two would clash.

The reply type is tied to the message, not to a call/reply pair of lines. One message type has one reply type however many times it is sent, and a protocol with several message types or several call/reply pairs is unambiguous: the `as reply` line answers the call it follows, and its type is the `replies` type of that call's message. The alternative, a separate `reply` declaration, would need a second rule to say which message it belongs to, so it is not used. Cast messages and `send_after` messages have no `replies` part. Message and reply types are written once and used by every line. A reply line may bind a name (`account ⇝ client : r₁ as reply`). The name has the declared reply type.

Console. A message to `console` is a string. It needs no declaration: `console` messages are implicitly `string`, so `client ⇝ console : str(r₁) ++ "\n"` is checked as a string expression. A role that takes other message types (a device) would declare them.

Full banking example:

```
protocol banking
  roles     client, account(balance: int64 = 100), console
  message   (:withdraw, int64) replies :ok | :refused
  client  ⇝ account  : (:withdraw, 50)    by call
  account ⇝ client   : r₁                 as reply
  client  ⇝ console  : str(r₁) ++ "\n"
  client  ⇝ account  : (:withdraw, 80)    by call
  account ⇝ client   : r₂                 as reply
  client  ⇝ console  : str(r₂) ++ "\n"
  ends      0
end
```

What the conformance checker enforces from the declarations:

- **(a) Sends.** At each `call`, `cast` and `send_after`, the message has a declared message type for that pair of roles. `(:withdraw, "50")` is a compile error, because `"50"` is not an `int64`. An undeclared `(:deposit, 50)` is a compile error, because no `message` line covers it.
- **(b) Receivers.** The behaviour bound to the receiving role accepts every declared message type: the type of its first parameter covers each one.
- **(c) Replies.** The behaviour's `(:reply, r, …)` gives `r` the declared reply type. The caller's binding accepts it: `r1: atom` is accepted, `r1: :ok | :refused` is better.
- **(d) Context.** The declared types enter Γ. Message rules and role rules do not restate `amount : int64` or `reply : :ok | :refused`.

Today `actor_ref` is untyped, and nothing checks message types against behaviours (section 5.2 of the propositions design). The declarations close that gap inside the protocol. A smaller change could land before the prover: typed actor references, with a plain type check of every `call` and `cast` message against the receiving behaviour's parameter type, and of the reply against the caller's binding. That is a possibility, not a decision (decision 13). It does not need protocols, and it does not replace them, since protocols also fix order and termination.

### 4.6 Protocols and modules

A protocol is a top-level declaration in a module (decision 11A), like a function or a rule.

- **Roles bind across modules.** A role may be bound to a behaviour in another module. For example, `account` is bound to the behaviour in `bank.silica`, and `client` to the code in `main.silica`. The protocol is declared once. The modules that play its roles need not be the one that declares it.
- **Exportable.** A protocol is exportable and is carried in the module's `.iface`, as exported functions and their rules are (Stage 5e). A module that plays a role imports the protocol through the `.iface` of the declaring module.
- **Two levels of checking.**
  1. *Per module.* Each module's sends, behaviours and replies are checked against the protocol, using the `.iface` of the declaring module. This needs only the modules involved, so separate compilation holds.
  2. *Per application, at link time.* Every role is bound, the end-to-end order holds, and the expected output is computed. The application is one compilation unit (atoms are numbered per application), so this is where whole-protocol checks can run.
- **Libraries can provide a role.** A library may export a protocol with a reusable role, for example a standard-library server role. An application binds that role to its own code, or uses the library's behaviour for it.

This is decision 14. The whole-protocol check needs the whole application, so it runs at link time, not per module (section 1.1, limit b).

### Qualified names

Silica already writes `module@name` for a function in another module. The proposal uses the same spelling everywhere something lives in another module. No new syntax is added. The name is found through the `.iface` of that module, as for qualified calls in code. There are four cases.

**(i) A function from another module inside a rule.**

```
use bank;

rule
  Γ ⊢ amount > 0
──────────────────────────────────────────── charge
  Γ ⊢ charge(amount) = amount + bank@fee(amount)
end
```

The argument count picks the arity, as for qualified calls in code: overloaded functions of different arities are resolved by argument count.

**(ii) A role played by an actor from another module.** The role is qualified in the protocol:

```
protocol banking
  roles     client, bank@account(balance: int64 = 100), console
  message   (:withdraw, int64) replies :ok | :refused
  client  ⇝ bank@account : (:withdraw, 50)    by call
  bank@account ⇝ client  : r                  as reply
end
```

An unqualified role is bound in the declaring module.

**(iii) A protocol from another module.** After `use bank;`, the protocol is named `bank@banking`, for example when binding a role or reusing a protocol.

**(iv) A role rule for a role declared elsewhere** names the role qualified. The role is found through the `.iface`:

```
rule
  Γ ⊢ bank@account receives (:withdraw, amount) in balance b    Γ ⊢ b ≥ 0
───────────────────────────────────────────────────────────────────────── account
  Γ ⊢ amount ≤ b ⇒ reply = :ok ∧ balance′ = b − amount
  Γ ⊢ amount > b ⇒ reply = :refused ∧ balance′ = b
end
```

**Why `@`.** It is one spelling for "lives in that module", and it needs the same `.iface` lookup as qualified calls. A second spelling (`.` or `::`) would mean a second lookup rule for the same thing.

### 4.7 How many protocols

Protocols describe conversations, so the unit is one conversation.

- Not one per function: functions do not talk. Behaviours play roles.
- Not one per module: too coarse. Conversations span modules.
- Not one per application: not reusable, and not checkable piece by piece.

Recommended (decision 16A):

- **(a) A module may declare any number of protocols**, each one conversation, kept small like interfaces.
- **(b) One actor may play roles in several protocols.** Its behaviour accepts the union of their messages. Each protocol is checked on its own. Two protocols that the same behaviour plays must not declare the same message type with different replies: that is a compile error. For example, `account` plays `account` in `banking` and `source` in a second protocol:

  ```
  protocol audit
    roles     source, auditor
    message   (:log, atom, int64)
    source ⇝ auditor : (:log, r, amount)    by cast
  end
  ```

- **(c) Every `call`, `cast` and `send_after` in the application must match a step of some declared protocol**, checked at link time. Otherwise actors could talk outside any protocol, and verification would have a hole.
- **(d) Common conversations come from the standard library as reusable protocols**: supervision (child start, exit, restart), timers (`send_after`) and failure reporting. Applications bind their actors to those roles.

Option (c) is the check that closes the hole of section 4.3 for the whole application. It needs the whole application, so it is a link-time check.

## 5. Message rules

Message rules stay as in the current design. A message rule is bound to the message and is checked at every `cast`, `call` and `send_after`. Example 3 of the how-to is unchanged:

```
rule
  Γ ⊢ msg = (:withdraw, amount)
──────────────────────────────── withdraw
  Γ ⊢ amount > 0
end
```

## 6. Role rules

A role rule states only what the protocol cannot: how a role chooses its reply and changes its state. It names no function and no signature.

```
protocol banking
  roles     client, account(balance: int64 = 100), console
  message   (:withdraw, int64) replies :ok | :refused
  client  ⇝ account  : (:withdraw, amount)    by call
  account ⇝ client   : r                      as reply
end

rule
  Γ ⊢ msg = (:withdraw, amount)
──────────────────────────────── withdraw
  Γ ⊢ amount > 0
end

rule
  Γ ⊢ account receives (:withdraw, amount) in balance b    Γ ⊢ b ≥ 0
───────────────────────────────────────────────────────────────────── account
  Γ ⊢ amount ≤ b ⇒ reply = :ok ∧ balance′ = b − amount
  Γ ⊢ amount > b ⇒ reply = :refused ∧ balance′ = b
end
```

Notes:

- The types are declared once, in the protocol. `amount` (named by the pattern) is an `int64` and the reply `r` is `:ok | :refused` because the `message` line says so. This protocol deliberately has no concrete steps beyond the one call, but it uses the same `roles` and `message` lines as section 4.5. The rules below do not restate them (section 4.5, point d). Before this, `amount` and the reply type could only be inferred from the arithmetic and from the cases of the role rule.
- `account(balance: int64 = 100)` in `roles` declares the role's state as an abstract field with its initial value. The record type and its layout are the LLM's choice.
- `Γ ⊢ account receives m in balance b` reads: in Γ, the role `account` receives `m` while its state is `balance = b`. Section 10 lists it as a new piece.
- `′` (prime) marks the next state: `balance′` is the balance after the step.
- The rule says `reply = :ok`. The prover checks it against the declared reply type `:ok | :refused`, so a reply outside it is an error before the cases are proved.
- `balance′ ≥ 0` need not be stated. The prover derives it from `amount ≤ b`, `amount > 0` and `b ≥ 0`.
- The conclusions separate cases by `⇒`, so the rule is a full functional spec of the step. It is not only an invariant.
- The LLM chooses the Silica function, the record type and the `(:reply, …)` shape. The prover checks them against the role rule.

The rule line name `account` is the **role**. The link from a role to the behaviour the LLM writes is made by the compiler, not by the engineer (section 10, item 3).

## 7. A pure computation (no actors)

A non-actor function needs no protocol and no role. The engineer writes one abstract rule that is a full functional specification. It is the `clamp` example of the how-to, stated as a full rule instead of a range:

```
rule
  Γ ⊢ lo ≤ hi
───────────────────────────────── clamp
  Γ ⊢ x < lo ⇒ clamp(x, lo, hi) = lo
  Γ ⊢ lo ≤ x ∧ x ≤ hi ⇒ clamp(x, lo, hi) = x
  Γ ⊢ x > hi ⇒ clamp(x, lo, hi) = hi
end
```

This says what the result is, not only where it lies. It is abstract: it names no types beyond what the arithmetic needs, no region, no effect. The LLM writes `fn clamp(...)` and its own function rule (section 8). The prover shows the function rule implies the engineer's rule.

Two points need the owner:

- The operation name `clamp` is part of the engineer's vocabulary. Today a rule name must equal a function name. Under this proposal that stays true for pure operations, which keeps the rule simple, but it makes the name a small implementation fact (decision 3).
- The parameter types are not in the rule. Their integer width comes from the signature the LLM chooses. The overflow obligation then applies to the LLM's choice. If the engineer means unbounded integers, the rule must say so (decision 4).

## 8. Two tiers of rules

| Tier | Written by | Covers |
|---|---|---|
| Specification rules | the engineer, with an LLM | protocols, message rules, role rules, abstract operation rules (section 7) |
| Function rules | the LLM, as part of generating the code | every function and every function literal it generates |

Function rules are still required. They are still proved. Termination measures are still required for recursion. There is still no `assume`. The tier-2 rules are the ones the current design already describes.

**This changes a recorded decision.** The design says "every function has a rule", and the how-to says the engineer and their LLM write the rules. Under this proposal the engineer writes the specification rules, and the LLM writes the rest. I present this as a change the owner must decide. It is not a fact (decision 1).

What the tiers give: the engineer's burden is small and abstract, and the machine-written layer is checked against it. What they cost: two kinds of rule, and a need to prove that the function rules imply the specification rules (item 9 of section 10).

## 9. Effects on the existing plan

| Item | Effect | Notes |
|---|---|---|
| Stage 5a (lexer and parser) | **Depends on this choice.** `protocol`, `roles`, `message`, `replies`, `⇝`, `by`, `as`, `ends`, `receives … in …` and `′` are new syntax, and `protocol` is a new keyword to grep for. | Decide before 5a starts, or 5a must be redone. |
| Stage 5e (`.iface`) | **Carries protocols.** A protocol is exported in the module's `.iface` like an exported function and its rules (section 4.6). | New work: the export format. |
| Link time (application) | **New check.** Every role bound, end-to-end order, expected output computed (section 4.6), and every `call`, `cast` and `send_after` matches a step of some protocol (section 4.7). Not in the current plan. | New work (section 10, items 10 and 13). |
| silica-formal-verification-specification.md | **New section.** Protocol conformance as inference rules in the style of multiparty session types (section 1.1). | New work (section 10, item 11). |
| Qualified names (`module@name`) in rules and protocols | Resolved through the `.iface`, as for qualified calls (section 4.6). | New work (section 10, item 12). |
| Standard library | Reusable protocols for supervision, timers and failure reporting (section 4.7, d). | New work (section 10, item 14). |
| Stage 5b (core prover) | Unchanged. Function rules and termination are tier 2. | |
| Stages 5c, 5d | Change. Protocols subsume much of the message checking in 5c (every sender must match a protocol line and a declared message type, and every reply a declared reply type). Supervision in 5d is no longer written by the engineer, but restart semantics must still be given to roles (section 10). | |
| Stage 5.4 (conversion) | Changes meaning. For existing code: write protocols and role rules, then have an LLM write the function rules. Tier 1 is much smaller than "a rule for every function". | |
| Stage 5.5 (enforcement) | Unchanged for tier 2. Tier 1 gets its own switch. | |
| Stage 6 (documents) | The how-to is rewritten around the two tiers. | |

**Questions this adds.**

- How are unrelated chains ordered (decision 5)?
- What does `ends` promise about pending messages (decision 6)?
- How do roles map to several actor instances (decision 7)?
- What does a restart mean for a role (decision 8)?
- Where does a protocol live, and can it cross modules (decision 14)?
- May a protocol extend or be composed from another (decision 15)?
- How many protocols are there, and must every send match one (decision 16, section 4.7)?
- What does a role hand over when it sends an actor reference (`env ⇝ bob : alice` above)? The declaration is `message ref(alice)` (section 4.5); the form is `actor_ref(role)` (decision 13).

**Questions it resolves or removes.**

- *How a message type is named for a rule* (open detail in section 5.2 of the design): the protocol declares it, once (section 4.5).
- *Typed `actor_ref`* (section 5.2 of the design): the conformance checker ties a sender to a protocol line and to a declared message type, which gives the check without typing the reference. A typed reference is still possible as a smaller separate change (section 4.5, decision 13).
- *Supervisor and child-spec rules in the engineer's hands* (section 5.3): the LLM writes `init`, and the role rule covers the state. Step 5d keeps the child-spec check for the LLM's code.
- *Which spawn or `main` shape to specify*: neither appears in the specification.

**Not changed.** Decisions (a) to (h) of the design. Section 8 of the design stays as recorded until the owner decides.

## 9.1 Claims to keep calibrated

- The protocol checks (conformance, sender, order) are new and are not covered by any existing prover work. The cost is in section 10.
- The function-rule tier is the same prover as today.
- Whether role rules plus protocols are enough for an LLM to generate correct code is not shown. It must be tried on a sample (decision 9).

## 10. New pieces it needs

Costs are in sessions and are rough. "Where" is the place in the current plan.

| # | Piece | Rough cost | Where it fits |
|---|---|---|---|
| 1 | Protocol syntax with message and reply type declarations, and a conformance checker: every `cast`, `call` and `send_after` must match a protocol line and a declared message type, every reply must match its `as reply` line and the declared reply type, and each receiving behaviour must accept its declared message types (section 4.5). Also fills the gap that nothing checks message types against behaviours. | 5-7 | Syntax in 5a; checker in 5c |
| 2 | The console as a role: output builtins (`print_atom`, `println`, …) are sends to `console`, checked against protocol lines. | 1-2 | 5c, with item 1 |
| 3 | Role-rule judgments: `receives … in …`, prime `′` for next state, and the link from a role to the behaviour the LLM writes. The link must be found by the compiler (by the protocol and the `spawn` that uses the behaviour), not named by the engineer. | 3-4 | 5a for syntax; 5c for checking |
| 4 | Running protocols to derive the expected output. A reference runner for the protocol alone. | 2-3 | After 5c; used by the trials |
| 5 | Builtin rules. Already an open detail (for example `wait_for_exit`). Here the builtins used by the conventions (`spawn`, `call`, `cast`, `wait_for_exit`) need rules so the prover can relate the LLM's code to the protocol. | 2-3 | 5b |
| 6 | Ordering across actors with `cast`. The protocol either fixes the order or allows interleavings (section 4.4). The cast ping-pong trial is the example of the problem. | 3-5 (the largest unknown) | 5c |
| 7 | Supervision and restart semantics for roles: what a role's state is after a restart, and whether a protocol may continue across one. | 2-3 | 5d |
| 8 | Role to instance mapping: one role with many actors (a pool of accounts), and roles that are created while the program runs. | 3-4 | 5c, may slip to a later stage |
| 9 | Proving that the LLM's function rules imply the specification rules (tier 1 from tier 2). | 2-3 | 5c |
| 10 | Protocol export in `.iface` (Stage 5e format), per-module checks against the declaring module's `.iface`, and the link-time whole-protocol check (every role bound, end-to-end order, expected output computed) over the one-unit application. | 4-6 | 5e, and link time |
| 11 | Protocol conformance as inference rules in silica-formal-verification-specification.md: projection of a protocol to roles, and the `call`, `reply`, `cast` and role-conformance rules (section 1.1). | 2-3 | Specification text, then 5c |
| 12 | Qualified names in rules and protocols: `module@fn` in rules (arity by argument count), qualified roles, `module@protocol`, qualified role rules, all through the `.iface` (section 4.6). | 1-2 | 5a for syntax; 5e for lookup |
| 13 | Several protocols per module and per behaviour: union of messages, the compile error for one message type with two replies, and the link-time check that every `call`, `cast` and `send_after` matches a step of some protocol (section 4.7). | 2-3 | 5c, and link time |
| 14 | Standard-library protocols: supervision (child start, exit, restart), timers (`send_after`) and failure reporting. | 2-4 | After 5d; library |

The total is about 34-52 sessions on top of the prover stages. That is a rough sum of rough numbers. It is not an estimate to plan from until a sample (section 9.1) is done. Part of it replaces work in the current 5c and 5d, so the net is smaller than the sum. How much smaller is not known.

## 10.1 Sample test results (decision 9A)

Full detail, method, per-program checks and the findings for the compiler and docs are in [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md). This section is the summary. The test: five existing trials were specified as protocols and role rules by one agent, then one blind generator each (Sonnet, shown only the spec, the expected output and the language docs) wrote the Silica. No prover exists, so conformance and role rules were checked by hand. The same five programs were then specified with per-function rules (the recorded Stage 4 design) and generated the same way.

**Headline (protocols and role rules).** For these five small programs the answer is yes for behaviour: all five compiled and matched the expected output, and every role rule written holds on every case arm. The notation, not the LLM, was the weak part: of about 62 choices left open, about 21 were implementation detail, about 20 real spec gaps and about 21 came from stale docs or the compiler. The gaps cluster in who accepts which message, state and value binding in protocol lines, console expressions, exit semantics, supervision and timers.

**Headline (comparison).** Per-function rules were exact for computation and configuration (the pushed list, supervisor limits and window, record fields, overflow premises) and silent on sends, prints, order, time and exit. About 25-45% of the generated behaviour was fixed by checkable rules, against about 50-80% with protocols and role rules; the rest was an unchecked prose block. The two notations see what the other cannot, so they look complementary: rules for what functions compute, protocols for what the program shows. Neither run proved anything.

**What the tests do not show.** Nothing about proofs (no prover, so the tier-2 part of decision 1 and "how often it proves" are untested). Five programs of 15 to 90 lines, one generator model and one sample each, the expected output visible to the generators, specs written by an agent who knew the answers, and regression-trial originals whose purpose a spec may not keep.

**Bearing on decisions.** Decision 1: the data favour specification above and function rules below (option A, or C) over function rules alone (B), but the second half of A is untested. Decision 2: the protocol surface was not stable (about eight forms were invented) while the per-function layer is common to both timings, so B (after 5b) is cheaper than the first test alone suggested; the recommendation stands with a second sample round before 5a freezes the grammar. Decisions 5B and 6B hold, with a timer addition; 8A and 10A hold but are not enough alone; 12A worked; 16d moves from "later" to "needed for any realistic sample". The section 11 text is unchanged.

## 11. Decisions requested

Each is one decision for the owner, with its options. A recommendation follows each.

1. **Tier split. DECIDED 2026-12-25:** the engineer oversees rule writing; it is not a strict separation of roles. The engineer may write any rule; the LLM drafts the rest; the engineer reviews. One rule per function (decision (a) unchanged); no mechanism protects the engineer's rules; every rule is proved. The tiers describe oversight, not a compiler or process boundary. Recorded as (i) in the design document. Original question: does the engineer write only the specification rules, with the LLM writing the per-function rules (the change to "every function has a rule")?
   - A. Two tiers, as proposed.
   - B. Keep one tier: the engineer and the LLM write all rules.
   - C. Two tiers for actor code only. Pure functions keep one tier.
   - Recommendation: A, if the owner accepts the change. B if not.
2. **Adopt protocols and role rules at all, and when. DECIDED 2026-12-25: B with two refinements.** Adopted as a layer after Stage 5b. (i) The notation revision and a second sample round run now, alongside 5a and 5b. (ii) The layer comes right after 5b, merged with 5c's message checking; 5c keeps its state-invariant, spawn and child-spec part. Stage 5a is built table-driven (decision (a) is amended when the layer arrives). Recorded as (j), (k) and (o) in the design document.
   - A. Adopt before 5a starts.
   - B. Adopt after 5b, as a later layer. Stage 5a then does not include protocol syntax.
   - C. Do not adopt.
   - Recommendation: A, because 5a syntax depends on it.
3. **Does an abstract operation name equal a function name?**
   - A. Yes, as today (rule name = function name).
   - B. The engineer names an operation. The compiler binds it to a function by a separate mechanism (an annotation the LLM writes).
   - Recommendation: A for pure functions. B only if the first trials show a need.
4. **What type do abstract rules use? 4A WITHDRAWN 2026-12-25** as unnecessary under one rule per function: decision (b) stands (mathematical integers, ranges from the signature, overflow obligation on every `+ − ·`). Recorded as (m) in the design document.
   Original options:
   - A. Integers are unbounded in tier 1. The overflow obligation falls on the LLM's tier-2 rule and signature.
   - B. The engineer states widths.
   - Recommendation: A.
5. **Ordering of unrelated events.**
   - A. Line order is a total order. Concurrency is excluded from the spec.
   - B. Line order holds only within a causal chain. `∥` marks allowed interleavings. Unmarked unrelated events are an error.
   - C. Line order holds within a chain. Unrelated events are unordered unless `then` is written.
   - Recommendation: B. It forces the engineer to say what the cast ping-pong trial leaves unsaid. Also one of the four restrictions that keep conformance decidable (section 1.1).
6. **What `ends` promises about pending messages.**
   - A. The program may end with messages undelivered.
   - B. Every protocol line must complete before the exit code.
   - Recommendation: B. The cast ping-pong trial's missing `done` line is the case it would catch.
7. **Roles and instances.**
   - A. One role is one actor.
   - B. A role may be a family (`account[i]`), and rules quantify over instances.
   - Recommendation: A first, B later. B is the larger piece (item 8 of section 10). A is one of the four restrictions that keep conformance decidable (section 1.1).
8. **Restart semantics.**
   - A. A restart returns a role to its declared initial state, and the protocol continues.
   - B. A restart ends the protocol. Supervision is outside the specification.
   - C. A restart is a protocol line the engineer writes.
   - Recommendation: A, as the existing supervisor design starts each child from its `initial_state`. Defined restart semantics are one of the four restrictions that keep conformance decidable (section 1.1).
9. **How to test the idea before committing.**
   - A. Write protocols and role rules for a sample of existing actor trials (ping-pong, cast ping-pong, counter, bank), have an LLM generate the code, and measure how often it proves.
   - B. Decide without a sample.
   - Recommendation: A. It is cheap and settles whether role rules are enough for an LLM.
10. **Output as a role.**
    - A. `console` is a role, and expected output is computed from the protocol.
    - B. Output stays a builtin effect, and the expected output stays hand-derived.
    - Recommendation: A.
11. **Where the surface lives.**
    - A. `protocol` is a keyword and a new top-level declaration, with the same Unicode-region rule as `rule`.
    - B. A protocol is a section of a `rule` declaration (no new keyword).
    - Recommendation: A, after a grep for `protocol` as an identifier (the same check as for `rule`).
12. **How a reply type is tied to its message.**
    - A. `message T replies R`: one declaration per message type, the reply type on the same line (section 4.5).
    - B. A separate `reply R` line per call/reply pair.
    - Recommendation: A. The reply type cannot drift from its message, and several message types in one protocol need no extra rule. Console messages are implicitly `string` and need no declaration.
13. **Typed actor references before the prover.**
    - A. Land typed `actor_ref` and a plain type check of call/cast messages against the receiving behaviour's parameter type as a separate, smaller change before 5a. Protocol declarations then reuse it. The form for a reference in a protocol is `actor_ref(role)`, the typed form of the existing `actor_ref`. It is not `ref(role)`, which would clash with the region references `ref(L, normal, T)` and `ref?(…)`.
    - B. Leave it to the protocol conformance checker only.
    - Recommendation: A is worth costing, but it is not needed for the proposal. It also touches the language's type system, so it is the owner's call. Passing references only through declared `actor_ref(role)` messages is one of the four restrictions that keep conformance decidable (section 1.1).
14. **Where protocols live and whether they cross modules.**
    - A. Module level and exportable through `.iface`. Per-module checks, plus whole-application checks at link time (section 4.6).
    - B. Application level only. One file declares all protocols. Simpler, but libraries cannot provide roles.
    - C. Module level, not exportable. Every role must be in the declaring module. Too restrictive.
    - Recommendation: A. It matches how functions and rules already cross modules. Names from other modules are written `module@name` (section 4.6).
15. **Protocol extension.** May a protocol extend or be composed from another (`protocol teller extends bank@banking`)?
    - A. Not at first. Separate small protocols, plus actors playing several roles (decision 16), cover most cases. Revisit later.
    - B. `extends`: adds roles, messages and steps to an existing protocol.
    - C. General composition of protocols.
    - Recommendation: A.
16. **How many protocols (section 4.7).**
    - A. (a) a module may declare any number of protocols, each one conversation, kept small; (b) one actor may play roles in several protocols, its behaviour accepts the union of their messages, each protocol is checked on its own, and one message type with different replies in two protocols the same behaviour plays is a compile error; (c) every `call`, `cast` and `send_after` in the application must match a step of some declared protocol, checked at link time; (d) common conversations (supervision, timers, failure reporting) come from the standard library as reusable protocols.
    - B. One protocol per module.
    - C. (a) and (b), but sends outside protocols are allowed (unverified).
    - Recommendation: A. Without (c) there is a hole in verification, and C leaves it open on purpose. B is too coarse, because conversations span modules.

## 12. Revised notation (version 2), step 5p

Status: a draft for the second sample round, revised on 2026-12-26 to Lee's answers to the 11 questions of section 12.9 (all decided; the answers are recorded there). It changes sections 4 to 6 where they differ and leaves everything else in this document as it was. It is written from [formal_verification_sample_test_9a_results.md](formal_verification_sample_test_9a_results.md) (the "9A results") and keeps the owner decisions (a) to (p) of the design document, section 8; the few points where an answer touches those decisions are listed in the report that came with this revision and in section 12.11. Six further decisions of 2026-12-26 (F1 to F6: rendering, `print_*` sites, `extends`, exit with carriers, handlings closed by `end`, sends to the console and carriers listed in `sends`) settle ambiguities and contradictions listed in section 12.11 and are applied in sections 12.2 to 12.5, 12.8, 12.10 and 12.11. The second sample round was run on 2026-12-26 and its results, with the ranked changes to this notation, are in [formal_verification_sample_test_5p_results.md](formal_verification_sample_test_5p_results.md). Nothing here is proved or built. The language decisions in answer 9 (the `device_io` deprecation, the console carrier, the `(:text)` wire protocol) are recorded in the language specification as design only (§5.1, §5.2, §16.4.5, §16.4.8, §20.2.4, §22.5, §22.6); none of them exists in any build.

### 12.1 Change log

Items are in the order of the ranked changes in section 2 of the 9A results.

| # | Change | Driven by (9A finding) |
|---|---|---|
| 1 | A protocol has an **interface part** (roles, the messages each role sends, role rules: what may happen) and a separate **`run` part** (what this run does). A role's accepted set is **fixed in the protocol**, which lists every client role (outside senders included) and every message each sends. The behaviour must cover the set; there is no exact-match check. | t3: roles over-accepted (a doer role could take the other's message); t5: the `:never` premise had no source; the protocol was one scripted trace with constants while the role rule carried the generality |
| 2 | Steps are grouped into **handlings** (`on R receives m`). Pattern binders and `_` in message positions, `name = value` binders on a sent value, state read as `x` (before the handling) and `x′` (after), a **frame rule** for unprimed fields, and an optional `emits` clause in role rules that states sends to **any** role. | t1: console lines read state and value with no binding form; t3: `n` and `2·n` had no source; t5: when a line fires; comparison t1: unprovable running sum |
| 3 | **Typed console writes.** The console never takes values converted to strings. `str` and `++` are **dropped** from the notation. Output is a sequence of `write(v)` messages, one per value, matched structurally, in order, with no line grouping. | t1, t2, t5: all three had to guess `str` of a boolean, an atom and an int |
| 4 | `ends N by R`: the exit status is an integer, the role that asks for the exit is named, every application run must end or say `ends never`. A root-supervisor failure has the status the failure-reporting convention gives. | all five first-test programs; comparison t1, t2, t3 hung in `wait_for_exit` |
| 5 | **Retired (answer 5B).** No supervision library protocol, no `tree` block, no supervision events. Supervision stays in the per-function rules on `init` (step 5d). Replaced in section 12.5 by the **carrier library protocol** (answer 9), which is a message-level contract and not supervision. | t4: invented `supervision` block, limits not checkable; comparison t4: `init` shape given to a child start |
| 6 | A **timers library protocol**: `after N ms as t`, `cancels t as c`, a logical lower-bound time model, and a rule for when a console write belongs to a timer's delivery. | t5: invented timer syntax, print timing ambiguous, the text matched a wrong implementation |
| 7 | **Total domains**: a role rule must cover every message its role accepts, or say `fails`; a message rule may narrow the domain. | t2: negative input; t4: `m = 0`; t5: the premise `msg ∈ {…}` had nothing to discharge it |
| 8 | Small items: `repeat`, abstract list types, abstract message shapes, role state invariants (`where`), division as an uninterpreted function with a failure arm. | t1/t2/t4 and comparison t1/t4 |

What did not change: two tiers as oversight (decision (i)); one rule per function and every rule proved; the floor rule on every rule; no rules for the effectful builtins `spawn`, `call`, `cast` and `wait_for_exit`, and conformance as a structural check of their sites (decision (p)); a function literal's rule named by its binding or label (decision (l)); the four restrictions that keep conformance decidable (one actor per role, references only through declared `actor_ref(role)` messages, defined restart semantics, order fixed or marked `∥`; the third now rests on the 5d rules and decision (c), see section 12.5); integers as in decision (m); the session-type-style definition of conformance of section 1.1. Sections 12.2 to 12.8 and 12.10 say how each of these is kept.

### 12.2 The interface part and the run (change 1)

A protocol now has two parts. The first says what may happen. The second says what one run does. Round 1 mixed them: the protocol was a scripted trace with constants, and the generality sat in the role rules.

```
protocol accumulate
  roles     client, worker(total: int64 = 0), console
  sends     client : int64 to worker
  sends     worker : int64 to client
  sends     worker : write(string) to console
  sends     worker : write(int64) to console
  sends     client : :close to console
  message   int64 replies int64

  run
    client ⇝ worker : m₁ = 1                       by call
    on worker receives m₁
      worker ⇝ console : write("Before state is\n")
      worker ⇝ console : write(total)
      worker ⇝ console : write("\nReceived message\n")
      worker ⇝ console : write(m₁)
      worker ⇝ console : write("\nNew state is\n")
      worker ⇝ console : write(total′)
      worker ⇝ console : write("\n")
      worker ⇝ client  : r₁                        as reply
    end
    client ⇝ worker : m₂ = 2                       by call
    on worker receives m₂
      …
    end
    ends 0 by client
  end
end
```

Rules of the notation:

- **Interface part**: `roles`, `sends`, `message`, and the role rules (section 12.7). Every send a run makes, including every console write and every send to a carrier, is listed in a `sends` line (decided F6, below). It is the same at every run. A protocol with no `run` is a pure interface. The library protocols of sections 12.5 and 12.6 are of this kind.
- **`message T replies R`** is as in section 4.5.
- **Accepted messages are fixed in the protocol (answer 1).** The protocol lists every client role, outside senders included (the `env` role, a timer a role armed for itself, a carrier), and, in a `sends R : m₁ | m₂ to R′` line, every message that role `R` sends and to which role. The set a role `R′` accepts is the set of messages listed as sent to it in that protocol. **Sends to the console and to carriers are listed too (decided F6).** They are messages like any other. A console write is listed with the typed write form, one line per sender and written type: `sends worker : write(int64) to console`, `sends worker : write(string) to console`, `sends worker : write_line(string) to console`, and `sends client : :close to console` for the role that closes it (F4). For another carrier the contract messages the role sends are listed: `sends logger : (:tx, string, logger) to store`. Each such line is also checked against the library protocol of that carrier (`std@carrier`, `std@carrier_store`): a `sends` line to a carrier that the carrier contract does not accept is an error. `:close` is listed only for each role that actually sends it (the `by R` role of `ends`, F4), and each writing role has its own `write(T)` / `write_line(T)` lines. A run that writes a type or sends a carrier message that no `sends` line lists is an error too. There is no `accepts` line outside a protocol and nothing is derived from anywhere else: not from the sends in the code, not from another protocol. An actor that plays roles in several protocols accepts **every message listed for it across them (the union)**, as in section 4.7 (b); each protocol is still checked on its own.
- **Cover, not equal.** Conformance requires that the type of the first parameter of the behaviour **covers** the accepted set (the `covers` check of section 4.5 (b), kept). There is **no exact-match check**: a catch-all arm such as `_: atom -> :error` in the generated behaviour is not an error, and is often required, because the behaviour's parameter type has to be a type the language can write. The earlier text that required the parameter type to equal the set is removed. What a role rule says about messages the protocol does not list is nothing: such a message cannot arrive in a checked application (section 4.3), and the catch-all arm is a defensive branch that no rule covers.
- **The run** is a global trace: one branch only. It is projected to each role to give that role's local trace, exactly as the session-type definition of section 1.1 projects a global type. The behaviour conforms when, started as the application starts it, the sends and replies it makes in each handling are the ones the projection lists, in that order. Choice and recursion in the global type (a run with branches) are not in version 2; `repeat` (section 12.8) is the only repetition.
- **The run is one example, not the program's only behaviour.** Conformance of the interface part covers every message the role may accept; the run adds the one trace the expected output is computed from (section 4.2). A protocol may have several named runs (`run second_attempt`); one run is the application's run (it has `ends`, section 12.4).

### 12.3 Handlings, binding, state and the frame rule (change 2)

**Handlings.** A step line is either a send from outside any handling (the `env` role, or a role at start) or it is inside an **`on R receives pattern`** block. The block is one handling: the receipt of one message by role `R`, and every step `R` takes while handling it. **The handling closes with `end`** (decided F5), like Silica's own blocks; lines after the `end` are top-level run lines again (a send from outside any handling, the next `on`, or `ends`). A handling without its `end` is a compile error in the spec. A line in a block that is not from `R` is a compile error in the spec. So "when does this console write fire" has one answer: during the handling it is written in. This also removes the print-timing ambiguity of t5. A reply, a received segment or any other message that a carrier sends in is handled the same way: `on R receives (:rx, s)` (section 12.5).

**Binders.**

- In a sent position, `x = e` binds `x` to the value of `e` for the rest of the run: `env ⇝ asker : (:start, n = 21)`.
- In a receive position (`on R receives pattern`), the pattern binds its variables, `_` matches anything, and a pattern may repeat a bound name to require equality. Atoms and literals match themselves.
- A name is in scope from its binder to the end of the run, in handlings of any role. (A message carries its value, so this is a statement about the spec, not about the program.) A binder may not be rebound.

**State.** Inside the handling of `R`, `s` is the field `s` of `R`'s state when the message arrived, and `s′` is its value after the handling. Both can be written in any step of the handling, in console writes as well. The state of another role is not readable. Role-rule judgments use the same two forms. Outside a handling the declared initial value is `s`.

**Frame rule.** For every field of the role's state that a conclusion of a role rule does not mention as `s′`, `s′ = s` on that arm. It is the rule of the notation, stated once, and it removes the need to write `s′ = s` on every arm. The prover must check, on every arm, that the behaviour leaves such a field unchanged.

**Hand proof of the t1 example** under these rules: role rule `total′ = t + m ∧ reply = t + m` gives, for the console write `write(total′)` of the handling of `m₁ = 1` with `total = 0`, the value `1`. Only the integer layer is needed: the written values are integers and string literals, and no string is computed (answer 3). The overflow obligation on `t + m` is not hidden: the field has type `int64`, so the rule is checked like any rule (decision (m)), and it needs a premise from a message rule or a role invariant (section 12.8). The 9A comparison found exactly this, and unbounded integers are not restored.

### 12.4 Console writes, ends and exit (changes 3 and 4)

**No `str`, no `++` (answer 3).** The console never takes values converted to strings. `str` and `++` are not in the notation, and the notation adds no function that turns a value into text. Silica has no data type conversions, and the console is no exception.

**Typed writes.** Output is a sequence of typed writes. In a protocol, the step `a ⇝ console : write(v)` is one message from `a` to the console, carrying the value `v` in its own type: an integer, a boolean, an atom, a string literal, or another scalar. Rules:

- **One write is one message.** The console receives its messages one at a time in order. There is no line grouping and no `++`: a handling that prints a label and a number is two writes, `write("count: ")` and `write(n)`. Order matters, and the match is structural: the code's n-th write of a handling must be the n-th `write` the projection lists, with the same value or the same type of value.
- **Shorthand.** `write(v)` to the console stands for the three steps the code takes: `encode((:text), v)`, framing with `wireframe`, and `(:tx, segment, from)` to the console carrier (section 12.5). The structural check matches those three to the write. A `sends R : write(T) to console` (or `write_line(T)`) line is checked against the carrier library protocol by that expansion: it is accepted when `T` has a `(:text)` rendering (scalars and strings, per F1; records, tuples and lists not yet), because `write(v)` is shorthand for `encode((:text), v)` + `wireframe` + `(:tx, segment, from)`, and `(:tx, string, from)` is in `std@carrier`. A write to a TCP or storage carrier is the same shorthand with that carrier as the receiving role: the same readable output goes to another carrier by changing the carrier.
- **The text is the console's own (decided F1).** The notation does not say how a value is rendered. The console carrier's `(:text)` wire protocol does, and it renders exactly what today's `print_*` builtins print, type by type: `enc_int64` writes decimal digits, `enc_atom` writes `:name`, and so on (specification §16.4.5, design only). Existing console goldens therefore carry over unchanged. Records, tuples and lists are not writable until a rendering is specified for them. Each type or form written is listed in a `sends` line (decided F6, section 12.2). Newlines are explicit: `write("\n")`, or the form `write_line(v)`, which writes `v` and then a newline (the counterpart of `println`).
- **`print_*` sites while the builtins remain (decided F2).** The protocol checker treats each `print_T(v)` call as `write(v)` to the console role, and `println(s)` as `write_line(s)`. After the console carrier exists and code is converted, this matching is switched off together with the builtins. Protocols written now therefore do not change when programs move to the carrier.
- **The console is one serializing actor (decided F4).** The console carrier is a single actor that takes `(:tx, segment, from)` messages and writes each segment whole, so the output of two senders never overlaps. Per sender the order is the mailbox order; across senders it is the arrival order, which a protocol may rely on only where the sends are causally ordered (section 4.4), as with TCP.
- **Computed values** (a total, `2 · n`) need only the integer layer of the prover. They do not wait for layer 5.2 (strings and sequences), as the earlier `str` rule did. String literals are written as they are.
- **Reads.** A line the program reads from the console carrier is a message the carrier sends in, `(:rx, segment)`, handled with `on R receives` and decoded with `decode((:text), line)` (section 12.5). The decoded value is typed.

**`ends`.** `ends N by R` is the last line of a run. `N` is an integer literal (or a name bound to an integer). `R` is the role that asks the program to exit. It is one message from `R` to an implicit role `runtime` (`R ⇝ runtime : (:exit, N)`), and the structural check matches it to the `cast_exit` site, as for any other send. Consequences:

- *Who ends the program* is stated, and a run without `ends` is an error in a protocol that is the application's run: the link-time check requires that the application's run ends. This is the line that stopped the hang in `wait_for_exit` in 9A. A server that never ends says `ends never`; then `wait_for_exit` is correct and the run must be killed from outside.
- *Status.* The status is an integer. A status that is an atom index (main returning `:ok` gives 2 because the atom number is assigned per application) cannot be written, and the notation says so. A spec for an existing trial writes the intended status, not the atom index.
- *Pending messages (decision 6B, met through orderly close; decided F4).* Every line of the run, including lines in handlings that were triggered by timers, completes before the exit. A timer that is cancelled completes by being cancelled. For carriers this is met through the carrier contract's orderly close: `ends N by R` means that before `R` calls `cast_exit(N)` it sends `:close` to each carrier it owns and waits for `(:link_down, :closed)` (a storage carrier may use `:sync` and wait for `(:synced, next)`). The structural check matches the close, the wait and the `cast_exit` as part of `ends`; the protocol text stays the one line. There is no console-only drain in the runtime on exit: a program makes sure its output is written by closing the console carrier it owns. *Open, for round 2:* which role owns the console carrier when several roles write; the role in `ends … by R` must own it or be able to close it.
- *Root failure.* A failure that reaches the root supervisor without a restart left ends the program with the status the failure-reporting convention gives (the fault and abort statuses of the runtime failure reporting). Runs do not state failure or restart behaviour (answer 5B, section 12.5): a run never takes a `fails` arm of a role rule, and the notation has no line for a reporter that sets another status. A run's `ends N` therefore describes the run without failure.

### 12.5 Supervision is not in the notation; carriers are roles (change 5, answers 5 and 9)

**Supervision (answer 5B).** There is **no supervision library protocol for now**. The `std@supervision` protocol, the `tree` block, the events `on start(R)`, `R fails`, `R restarts`, `R gives up` and the restart rule of the earlier draft are removed from the notation. Supervision stays in the per-function rules on `init` of step 5d (the supervisor flags and the child specs, design document section 5.3). A run does not state failure or restart behaviour.

*Consequence, stated plainly:* failure and restart behaviour is not covered by checked protocol text. Restart limits, windows and the state a restarted role returns to are checked only as far as the 5d rules on `init` and decision (c) (the declared initial state as a premise at spawn and child-spec sites) reach. A restart sequence at run time (a child failing, its supervisor restarting it, the inner supervisor giving up) cannot be written as a protocol line, and the t4 program loses that part of its specification (the plan lists the change; the restart_with_state program is dropped from round 2). A supervision library protocol can come back later, with its own decision.

**Carriers as roles (answer 9).** A carrier (network kinds `:tcp`, `:udp`, `:serial`, `:ble_gatt` of specification §16.4.8, storage kind `(:store)` of §16.4.11, and the console carrier) is a **role** in a protocol, and its contract is written once as a standard-library protocol. This is a message-level contract between an owner and a built-in actor. It is not supervision and does not conflict with answer 5B.

```
protocol std@carrier
  roles     owner, carrier
  sends     owner   : (:open, owner: actor_ref(owner), address: string)
                    | (:tx, segment: string, from: actor_ref(owner))
                    | (:credit, n: int64)
                    | :close
                    to carrier
  sends     carrier : (:link_up, info: string)
                    | (:rx, segment: string)
                    | (:tx_credit, n: int64)
                    | (:tx_failed, reason: atom)
                    | (:link_down, reason: atom)
                    to owner
end

protocol std@carrier_store                             // the base carrier lines repeated in full, then the storage additions of §16.4.11
  roles     owner, carrier
  sends     owner   : (:open, owner: actor_ref(owner), address: string)
                    | (:tx, segment: string, from: actor_ref(owner))
                    | (:credit, n: int64)
                    | :close
                    | :sync | (:read, from: int64) | :read_stop | (:trim, upto: int64) to carrier
  sends     carrier : (:synced, next: int64) | (:log, oldest: int64, next: int64, capacity: int64)
                    | (:rx_end, next: int64) | (:read_failed, why: atom)
                    | (:link_up, info: string) | (:rx, segment: string) | (:tx_credit, n: int64)
                    | (:tx_failed, reason: atom) | (:link_down, reason: atom)
                    to owner
end
```

(The forms are the specification's contract, written as protocol lines; there is no `extends` (decided F3): `std@carrier_store` repeats the base carrier lines in full, and proposal decision 15, no protocol extension at first, is unchanged. A listening carrier's `(:accepted, fd, info)` is a further line of the base protocol for `:tcp` listeners.)

- **Every owner send is listed (decided F6).** The owner's sends to a carrier, the console included, are listed in the protocol's `sends` lines like any other message, for example `sends worker : write_line(string) to console` or `sends logger : (:tx, string, logger) to store`. Each line is checked against `std@carrier` or `std@carrier_store`: a line the carrier contract does not accept is an error.
- The carrier role has **no behaviour in the program**: it is the language's own actor. The structural check matches the owner's sites (`cast` of `(:open, …)`, `(:tx, …)`, `(:credit, …)`, `:close`) to the lines above, as for any send, and the owner's behaviour has to cover the carrier's messages it is listed as accepting (answer 1: cover, not equal). The cover check applies to roles that have a behaviour. A carrier role has none in the program (the language provides it), so `sends … to <carrier>` lines are checked against the carrier's library protocol instead, and the carrier's owner must cover the carrier→owner messages of the contract (a catch-all arm is allowed, Q1).
- `spawn_dangerous_carrier` gets **no rule**: decision (p) stands, and it is checked structurally as a spawn site.
- Reads are messages the carrier sends in: `on owner receives (:rx, seg)` is a handling like any other, with `seg` bound by the pattern.
- The **console** is a carrier role with the full base contract of `std@carrier` (`:open`, `(:tx, segment, from)`, `(:credit, n)` and `:close` to it; `(:link_up, info)`, `(:rx, segment)`, `(:tx_credit, n)`, `(:tx_failed, reason)` and `(:link_down, reason)` back to the owner), plus the `(:text)` wire protocol: `:tx` carries output and `:rx` carries input lines, decoded with `decode((:text), line)`. It is one actor that serializes the messages it accepts (section 12.4). `write(v)` is the shorthand of section 12.4. Orderly close (`:close`, then `(:link_down, :closed)`) is how the owner makes sure everything is written before exit.

*Open in the round:* the owner of a carrier must cover every carrier message the protocol lists for it, including ones its code never provokes (`(:tx_credit, n)` on a program that never sends), which the catch-all arm of answer 1 makes cheap.

### 12.6 Timers as a library protocol (change 6, answer 6A)

The standard library exports `std@timers`. The notation:

```
canceller ⇝ canceller : :never  after 80 ms as t
canceller cancels t as c
canceller ⇝ canceller : :check  after 300 ms
```

- `after N ms` on a send is a `send_after`. The structural check matches the site and its delay. `as t` names the timer. The messages a role sends to itself by timer are listed in the protocol's `sends` lines like any other (answer 1).
- `R cancels t as c` is a `cancel_timer` site. `c` is bound to the result. The result type is the language's (`:cancelled` when the timer was pending, and the language's other result otherwise); the library protocol states it, and a run that claims `:cancelled` must show the cancel in the same handling as, or before, the delivery.
- **Time model (decided, answer 6A).** Logical and lower-bound. A handling takes no time. A message sent `after N ms` is delivered no earlier than `N` ms after the send, and a cancelled timer is never delivered. Two timers armed in one handling are delivered in the order of their delays. Nothing says a timer fires at a time: only the order of events that the model fixes is in the protocol. A run that depends on a time bound the model does not give (the real elapsed time of a handling) is not expressible, and the spec writer is told so.
- **When a write belongs to a timer.** A console write belongs to the handling of the message it is written under. The timer's delivery is an `on canceller receives :check` handling, so the writes of "cancelled message delivered: false" are written under it and fire then. This answers the t5 ambiguity.
- **The guarantee `a cancelled timer is never delivered`** is a rule of the library protocol and is what a wrong implementation breaks, so the run for t5 has a failing counterpart: a run where `:never` would be delivered is outside the protocol. The accepted set no longer decides this (answer 1 gives cover, not equal); the guarantee of the library protocol and the run's trace do.

### 12.7 Total domains (change 7)

A role rule over the accepted set must cover it. The accepted set is the set the protocol lists for the role (section 12.2), narrowed by the message rules' premises for the same message.

```
rule
  Γ ⊢ canceller receives m in delivered d
  ─────────────────────────────────────── canceller
  Γ ⊢ m = :start ⇒ delivered′ = d
  Γ ⊢ m = :never ⇒ delivered′ = true
  Γ ⊢ m = :check ⇒ delivered′ = d
end
```

- The arms must be exhaustive over the accepted set, or one arm is `otherwise`. A missing case is an error ("message not covered"). A case that cannot happen under the message rule's premise need not be covered. The behaviour's own catch-all arm, if any, is outside the rule (section 12.2).
- A deliberately partial role says so: `m = 0 ⇒ fails(:division_by_zero)`. `fails(reason)` is an arm: the role ends with that reason. It is the way to state the point of a fault trial (t4). A run never takes a `fails` arm (section 12.4); the arm is checked against the code like any other.
- With the frame rule, the arms for `:start` and `:check` could be left without a conclusion on `delivered′`. They are kept for the reader. The floor rule applies as before: a rule must have a real provable claim.
- **Division (answer 7A).** The notation has no division symbol (decision (a) stands, no new symbol). `div(a, b)` is an uninterpreted function with congruence (as calls are), and `b = 0 ⇒ fails(…)` is the arm that makes the function total. Quotient values are not proved: `42 / m` as a number is known only by congruence, so totality and the fault are proved but not the value.

### 12.8 Small items (change 8)

- **Repetition.** `repeat N as i` … `end` inside a run unrolls the lines `N` times, with `i` bound to 1…N. `N` is a literal or a bound integer. It is a macro: the checker works on the unrolled run. It replaces the three copied call blocks of t1.
- **List types.** A protocol and a role rule write `List[int64]` with no memory class. The memory class is the LLM's choice and is checked by the type checker, not by the protocol (section 1, principle). The Silica types `List[int64, mem(…)]` and the abstract `List[int64]` match for conformance.
- **Message shapes are abstract by default (answer 8A).** `(:question, int64)` means "a tagged tuple with these element types", and a Silica type matches if it is a tuple of the same elements, **or** a record whose fields in order have those types and whose first field is the tag. One Silica type is used by every sender and receiver (the checker reads it from the declaration). To pin a shape, the engineer writes `message record Request(id: int64, value: int64)`, and then only that record matches.
- **Role invariants.** A role's state declaration may have a `where` clause: `worker(total: int64 = 0) where 0 ≤ total ∧ total ≤ 1000000`. It is the state invariant of decision (c), checked at every dispatch boundary, and is the place the overflow premise of t1 comes from. The sender's bound goes in a message rule (`0 ≤ m ∧ m ≤ 1000`), so the two together discharge `t + m`.
- **`emits` in a role rule (answer 9).** A conclusion may say what the role sends for any message, not only the one in the run, and **to any role, not only the console**: `Γ ⊢ emits console : write("Before state is\n"), write(t), …`, or `Γ ⊢ emits carrier : (:tx, seg, self)`. The role rule then holds for every message, and the sends are as general as the state change. A run's console writes must agree with it and are **optional and derived**: a run may leave them out, and the expected console output is computed from the `emits` clauses and the run's messages.
- **`env`.** `env` is the role of the world outside the application: it sends messages and receives none, and it is not bound to a behaviour. The application's start (how the actors are spawned) is not in the specification, as before. `env` is a client role like any other and is listed in the protocol's `sends` lines (answer 1).
- **Qualified names** (section 4.6) are unchanged. A library protocol is `std@timers`, `std@carrier`, `std@carrier_store`.
- **Symbols and words.** New or changed words in the protocol region: `run`, `on`, `receives`, `end` (closes a handling, F5), `sends`, `emits`, `write`, `write_line`, `after`, `cancels`, `repeat`, `where`, `ends never`, `fails`. Removed with the answers: `accepts`, `str`, `++`, `tree`, `supervises`, `restarts`, `gives up`. New symbol: none beyond `⇝ ′ ∥`. The decision (a) amendment of decision (k) therefore stays the one the design document records.

### 12.9 Questions for Lee: DECIDED (2026-12-26)

Lee answered all 11 questions on 2026-12-26. The options as asked are kept below for the record, each with the answer marked. The notation of sections 12.1 to 12.8 is written to the answers.

**Question 1. Accepted messages per role.** How is the set of messages a role accepts fixed?
- A. Derived from the protocols the role plays, plus an optional `accepts` line; the behaviour's first parameter must equal the set.
- B. Always written by the engineer with `accepts`, and checked for equality.
- C. Keep "covers", as today's section 4.5 point (b).
- **DECIDED: Lee's own answer (replaces A, B and C).** A role's accepted set is fixed in the protocol, which lists every client role (outside senders included) and every message each sends. There is no `accepts` line outside a protocol and nothing is derived from elsewhere. A catch-all arm in the generated behaviour is not an error (it is often required), so there is no exact-match check on the behaviour: the behaviour must cover the listed set. An actor that plays roles in several protocols accepts every message listed for it across them (the union). Written in section 12.2. The "must equal" text is removed.

**Question 2. A run separate from the interface, and handlings.**
- A. An interface part plus a `run` part, steps grouped in `on R receives m` handlings.
- B. Flat steps in causal order, with an optional `may` section.
- C. Two separate declarations (`protocol`, `scenario`).
- **DECIDED: A.** Sections 12.2 and 12.3.

**Question 3. `str`, `++` and what one console line is.**
- A. Notation functions with a table; a console line is one message; consecutive prints are matched against the concatenation.
- B. String literals only in console lines.
- C. Take the forms from Silica's own print and string builtins.
- **DECIDED: Lee's own answer.** The console never takes values converted to strings. `str` and `++` are dropped from the notation. Console output is a sequence of typed writes, `write(v)`, each one message, matched structurally; order matters, no line grouping; the output text is the console's own rendering. Computed values need only the integer layer, not 5.2. Section 12.4. (The concatenation sub-question falls away.)

**Question 4. Exit.**
- A. `ends N by R`, `N` an integer, atom-index statuses not statable, every application run must end or say `ends never`, root failure gives the failure-reporting status.
- B. `ends` without `by R`.
- C. `ends :ok`-style atoms.
- **DECIDED: A**, as in section 12.4: R calls `cast_exit`, matched structurally; `ends never` allowed; every run line completes before exit (6B).

**Question 5. Supervision as a library protocol.**
- A. A `std@supervision` library protocol with a `tree` block and events.
- B. Leave supervision to the per-function rules of 5d; no library protocol until after the layer is built.
- C. As A, but restart is a line the engineer writes.
- **DECIDED: B.** No supervision library protocol for now. The `tree` block and the supervision events are removed from the notation; supervision stays in the per-function 5d rules on `init` (flags, child specs); runs do not state failure or restart behaviour. Consequence: failure and restart behaviour is not covered by checked protocol text (section 12.5).

**Question 6. Time in timers.**
- A. A logical lower-bound model.
- B. No time at all.
- C. A real-time model with a bound on handling time.
- **DECIDED: A.** Section 12.6.

**Question 7. Division in rules.**
- A. `div(a, b)` as an uninterpreted function (no new symbol) and a `fails` arm for `b = 0`.
- B. A `/` symbol with a divisor-not-zero obligation.
- C. Leave division out.
- **DECIDED: A.** Decision (a) stands. Quotient values are not proved. Section 12.7.

**Question 8. Message shapes.**
- A. Abstract by default, with `message record Name(…)` to pin a shape.
- B. Always concrete.
- C. Always abstract.
- **DECIDED: A.** Section 12.8.

**Question 9. Printing as a rule.**
- A. `emits` in role rules, the run's console lines optional and derived.
- B. Console lines only in the run.
- **DECIDED: A, extended.** `emits` states sends to any role, not only the console; the run's console writes are optional and derived. Carriers (network kinds `:tcp`, `:udp`, `:serial`, `:ble_gatt`, and storage `(:store)`) are roles. Their cast-only contract is written once as a standard-library protocol (`std@carrier`, with the storage additions); it is a message-level contract, not supervision, so it does not conflict with answer 5. Reads are messages the carrier sends in, handled with `on R receives`. `spawn_dangerous_carrier` gets no rule (decision (p)). Language decisions in the same answer: `device_io` stays available but is **deprecated** in favour of carriers, all of it (the print builtins, `read_line`, the file builtins of §5.2). The console becomes a carrier: it has the full base carrier contract (`:open`, `(:tx, segment, from)`, `(:credit, n)`, `:close`; `(:link_up, info)`, `(:rx, segment)`, `(:tx_credit, n)`, `(:tx_failed, reason)`, `(:link_down, reason)`) and gets a new text wire protocol `(:text)`, a built-in `wire_text` module with one encoder and one decoder per scalar kind, each in its own type (like `(:etf)`; no data type conversion). `decode((:text), line)` reads a typed value from an input line. In a protocol, `write(v)` to the console is shorthand for `encode((:text), v)` plus `wireframe` framing plus `:tx` to the console carrier, matched structurally. Sections 12.4, 12.5, 12.8; specification §5.1, §5.2, §16.4.5, §16.4.8 (design only).

**Question 10. Mandatory coverage of sends.**
- A. Required where the receiving role has a protocol; required everywhere only after the conversion, behind its own switch.
- B. Required everywhere from the day the layer lands.
- C. Never required.
- **DECIDED: A**, the same pattern as decision (f).

**Question 11. Expected output from a protocol.**
- A. The computed output is an additional check next to the real-output golden, never a replacement.
- B. The computed output replaces the golden.
- C. The runner is a test tool only.
- **DECIDED: A.** A mismatch is a finding about the program or about the spec. No golden is regenerated from a protocol.

### 12.10 Where the revision stands on the proposal's decisions and the design document's items

Words: **resolves** (the revision settles it, provisionally until round 2); **changes** (the revision alters what the proposal or the design document says); **open** (not settled by the revision). The 11 notation questions are decided (2026-12-26).

| Item | Status | Note |
|---|---|---|
| Proposal 3 (operation name equals function name) | resolves | One rule per function (decision (i)), so a rule for a pure function is named by the function; a role rule is named by its behaviour (L2). No separate binding mechanism. |
| Proposal 5 (ordering) | resolves, changes | 5B kept, now with handlings: order is fixed inside a handling and along a causal chain; unmarked unrelated events are an error; `∥` is unchanged (section 12.3). Console writes are ordered, and not grouped (12.4). |
| Proposal 6 (`ends` and pending messages) | resolves | 6B kept, with `ends N by R`, `ends never` and the timer rule (section 12.4). Decided (answer 4A). With carriers, 6B is met through the contract's orderly close, matched as part of `ends` (decided F4); which role owns a console carrier with several writers is open for round 2. |
| Proposal 7 (roles and instances) | resolves | 7A (one role is one actor) is a condition of a checked protocol. 7B stays for later. |
| Proposal 8 (restart semantics) | open, changes | Answer 5B removes restart from the notation. Restart behaviour stays in the 5d rules on `init` and decision (c). The proposal's 8A is not part of the protocol layer for now. |
| Proposal 9 (sample test) | open | Round 1 done; round 2 is planned in [formal_verification_sample_test_5p_plan.md](formal_verification_sample_test_5p_plan.md) (aligned to the answers) and not run. |
| Proposal 10 (output as a role) | resolves, changes | `console` is a role (10A) and a carrier; output is typed writes; the computed output is an extra check next to the golden, never a replacement (answer 11A). |
| Proposal 11 (surface) | resolves in part | A second lexer region for `protocol … end`, region-local words as listed in section 12.8; the grep for `protocol` as an identifier is not done and stays open (L1). |
| Proposal 12 (reply type tied to the message) | resolves | `message T replies R` is kept; `sends` lines fix the accepted set (answer 1). |
| Proposal 13 (typed `actor_ref`) | open | `actor_ref(role)` stays the form in protocols. A typed reference in the language is a separate type-system decision. |
| Proposal 14 (protocols and modules) | open | Unchanged: module level, exportable through `.iface`; the library protocols of sections 12.5 (carriers) and 12.6 (timers) depend on it. Settled at 5e. |
| Proposal 15 (extension) | resolves | Recommendation A stands: no `extends`; `std@carrier_store` repeats the base carrier lines in full (decided F3). |
| Proposal 16 (how many protocols) | resolves in part | (a), (b), (d) as before; (d) now has two library protocol families written out (carriers 12.5, timers 12.6; supervision is not one); (c) mandatory coverage is decided as 10A. |
| L1 symbols and keywords | resolves in part | The word list is in section 12.8; no new symbol. `str` and `++` are dropped (answer 3). The grep for `protocol` as an identifier stays open. |
| L2 role rule placement and name | resolves (provisional) | The rule sits directly before the behaviour and is named by its function. `receives … in …` introduces its variables (an extension of the symbol rules). The behaviour literal's rule is named by binding or label (decision (l)). |
| L3 a protocol is a declaration | resolves (provisional) | Accepted, provided the conformance rules of design document 9.5 are written first; the run is projected exactly as a session-type global type (12.2). |
| L4 message rules, message types, typed `actor_ref` | resolves in part | Message rules stay bound to the message type; `message T replies R` is kept; typed `actor_ref` is open (proposal 13). |
| L5 initial state, restart, supervision, frame rule, `hot_swap` | resolves in part, changes | The frame rule (12.3) and the role's declared state as an obligation against spawn and child spec are resolved. Restart and supervision stay in 5d and decision (c); the notation does not state them (answer 5B). `hot_swap` is not covered and stays open until 5c's first check of its specification. |
| L6 ordering, `ends`, time, liveness | resolves in part, changes | The out-of-scope line of the design document section 1 is amended as 9.9 item 6 foresaw (order of sends along a causal chain, `ends`, a logical lower-bound time model, answer 6A). Liveness beyond "every line completes before exit" is not included. |
| L7 mandatory coverage | resolves | Decided: answer 10A. |
| L8 logic layers assumed | resolves, changes | Stateless protocols and string-literal writes first; stateful roles after 5.1. There is no `str` or `++`, and computed values need only the integer layer (answer 3), so nothing in the notation waits for 5.2. |
| L9 checker, runner, link-time check | open | Error codes and a budget for the structural pass are for 5c. The runner stays outside the compiler. The runner needs the `(:text)` rendering table, which is the `print_*` output type by type (decided F1). The structural check treats `print_T(v)` as `write(v)` and `println(s)` as `write_line(s)` while the builtins remain (decided F2). |
| L10 expected output from a protocol | resolves | Decided: answer 11A. |
| L11 protocols in `.iface` | open | A protocol record kind and role records, only for protocols checked per module (5e). |
| L12 conversion and enforcement | open | Unchanged. The deprecation of `device_io` (answer 9) adds a conversion item: existing print and file code moves to carriers over time. |

### 12.11 Risks and limits the revision leaves

- A run is one trace. Behaviour that depends on a choice (a retry on `:refused`) needs branches in the global type, which version 2 does not have. If round 2 shows that this is common, the proposal's choice and recursion forms are the next piece.
- **Failure and restart behaviour is not covered by checked protocol text** (answer 5B). It is covered only as far as the 5d rules on `init` and decision (c) reach. A fault trial can state the fault (`fails` arm of a role rule) but not what the supervisor does next.
- The timers notation is checked structurally against the code's `send_after` and `cancel_timer` sites. The checker does not check what the timer does at run time, and the prover does not check time.
- **Cover, not equal, leaves a catch-all arm unchecked.** A behaviour may accept more than the protocol lists and no rule says what it does with the extra. The protection is the link-time check that no unlisted message is sent in a checked application (answer 10A), not the behaviour's type. That check is mandatory only where the receiving role has a protocol, until the conversion.
- **Typed writes need the console's rendering for computed output.** The expected output computed from a protocol (answer 11A) needs the `(:text)` rendering of every scalar kind. That rendering is decided: it is what the `print_*` builtins print (F1), so the existing goldens are the reference. The console carrier and `wire_text` are still design only. Until they exist, the computed output is a comparison of the structural writes (values and their order), not of bytes, and the check next to the real-output golden compares what it can. Records, tuples and lists cannot be written until a rendering is specified for them.
- **Structural matching of `write(v)`** is a new three-part pattern (encode, frame, `:tx`), where earlier structural checks matched one builtin site (decision (p)). The pattern is checked at the sites the three calls make, and a program that encodes in one function and sends in another needs the matching across the call.
- The old `device_io` print builtins stay available and are deprecated. Decided F2: while they remain, the structural check treats each `print_T(v)` as `write(v)` and `println(s)` as `write_line(s)`, so protocols written now do not change when programs move; the matching is switched off with the builtins.
- **Decided on 2026-12-26 (F1 to F6), no longer open:** rendering of `(:text)` (the `print_*` output, F1); how a `print_*` site is checked (F2); no `extends` (F3); exit with carriers (orderly close, F4); every handling closes with `end` and lines after it are top-level run lines (F5, replaces "until the next `on` or the end of the run"); sends to the console and to any carrier are listed in the protocol's `sends` lines, as typed writes, and also checked against the carrier library protocol (F6, consistent with answer 1).
- **Still open from F4:** which role owns the console carrier when several roles write, and how a role that does not own it can still be the `by R` of `ends` (round 2).
- **Output order across senders** to the console is arrival order. A protocol may rely on it only where the sends are causally ordered (section 4.4).
