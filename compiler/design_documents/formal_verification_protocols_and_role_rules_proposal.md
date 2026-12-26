# Proposal: protocols and role rules as the abstract language

Status: **Merged into [formal_verification_propositions_design.md](formal_verification_propositions_design.md) (section 9, the protocol layer, and section 8 entries (i) to (p)) on 2026-12-25.** Decisions 1 and 2 are decided, with the owner's clarifications; decision 4A is withdrawn; the other decisions are open for the protocol layer and are decided with the revised notation and the second sample round (design document section 9.9). The rest of this document is kept as the record of the discussion; where it differs from the design document, the design document governs. Estimates are rough.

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
