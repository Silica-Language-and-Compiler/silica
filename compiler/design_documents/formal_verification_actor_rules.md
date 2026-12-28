# Rules for actors: role rules, typed references, site rules and spawn rules

Status: design, set by Lee on 2026-12-26. Not built. This document extends [formal_verification_propositions_design.md](formal_verification_propositions_design.md), which describes the rules for functions. The plan is in [formal_verification_plan.md](formal_verification_plan.md). The typed references are specified in [silica_actor_capabilities_specification.md](silica_actor_capabilities_specification.md).

The rule shapes below are illustrative. The exact syntax is open (section 11). The examples show the intended content, not final syntax.

## 1. Principle

Rules are logic. They state facts about the code. The compiler proves that the code meets them. A rule is not a program, and nothing is generated from it.

There are no protocols, no runs, no handlings, no write traces, no `ends`, no `emits`, and no send forms. Every fact about actors is stated by a rule on one of these things:

- a function (the design document, sections 2 to 5),
- an actor behaviour (a role rule, section 2),
- a site that delivers a message (a site rule, section 4),
- a spawn (a spawn rule, section 5).

The rest of this document describes the last three, and the integer rules and the other rules that still hold.

## 2. Role rules

A role rule is the rule of an actor behaviour. It has:

- a **state invariant**: a premise about the actor's own state,
- an **accepted set**, defined on the first line inside the rule, above the premises, with no `Γ ⊢`: `⟦account⟧ ≜ …`. It is the set of messages the behaviour accepts: the messages themselves, built with Cartesian products and unions,
- for each accepted message, a **premise on the message** and a **conclusion on the new state and the reply**.

**The accepted set is a definition.** `≜` ("is defined as") introduces the name `⟦account⟧`. The set holds the messages themselves. A message with a payload is a tuple, so its set is a Cartesian product: `{:deposit} × int64` is the set of all `(:deposit, n)` with `n ∈ int64`. A bare-atom message is a one-element set, `{:balance}`. A type name denotes its set of values (`int64 = [−2⁶³, 2⁶³)`). Union joins the cases:

```
⟦account⟧ ≜ ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance}
```

So `(:deposit, 50) ∈ ⟦account⟧` is literally true. Membership `m ∈ ⟦a⟧`, `⊆` and the cover check are plain set facts, and the payload types are part of the set. It is the same `≜` as the module-level definitions of named predicates and constants (`positive(n) ≜ n > 0`, written outside any rule; the design document, section 3.3). A premise is assumed; a definition introduces a name and assumes nothing. The cover check is that the arms' guards are exhaustive over `msg ∈ ⟦account⟧`.

**The private set.** A behaviour may define, on the second line of its rule (after the public `⟦b⟧ ≜ …`), a **private set** `⟦b⟧ₛ`: the public set plus the messages the actor sends only to itself. It is built with `∪` and products like any accepted set:

```
⟦store⟧  ≜ ⟦carrier⟧ ∪ {:sync} ∪ ({:read} × int64) ∪ {:read_stop} ∪ ({:trim} × int64)
⟦store⟧ₛ ≜ ⟦store⟧ ∪ {:drain} ∪ {:step}
```

`⟦b⟧ ⊆ ⟦b⟧ₛ` always holds. A behaviour with no `ₛ` definition has `⟦b⟧ₛ = ⟦b⟧`. The cover check runs over the private set: the arms' guards are exhaustive over `msg ∈ ⟦b⟧ₛ`. Section 4.1 says which references carry which set.

**In a role rule, `ρ` names the reply channel and `t` names the new state.** A call carries a private reply channel with the request. In the rule of a call behaviour, `ρ` is that channel: the one that arrived with `msg`. `t` is the new state. Each arm states the reply as the output `ρ⟨r⟩` on that channel, for example `msg = :balance ⇒ ρ⟨s.balance⟩`. This matches the call site rule `ν ρ . a⟨m, ρ⟩ ∧ ρ(r)`: what the behaviour outputs on `ρ` is what the caller receives as `r`. A cast behaviour has no `ρ` and no reply. Its arms state only `t`.

**The accepted set is a set.** It has no order. The behaviour must **cover** it: it has an arm for every message in the set. A catch-all arm is allowed. Cover, not equal: the behaviour may accept more than the set.

If an actor has several declarations, its accepted set is the union over its declarations.

**A premise mentions one thing only.** A message premise may mention only the message. The invariant may mention only the role's own state. A premise never mentions both.

**Total domains.** The conclusions must cover the accepted set. The arms are exhaustive over the set, or one arm is `otherwise`. A missing case is an error. A case that cannot happen under the message premise need not be covered.

**Guards.** Guards join with `∧`. There is no chained `⇒`.

**The frame rule.** For every field of the state that a conclusion does not mention as the new value, the new value equals the old value on that arm. This is stated once, here. The prover checks that the behaviour leaves such a field unchanged.

**Definedness is explicit.** Every arm of a role rule states `↑` or `↓` for the behaviour term, `account(msg, s)` in the example. An arm in which the actor survives states `↓`: `account(msg, s)↓ ∧ ρ⟨:ok⟩ ∧ t.balance = s.balance + n`. A deliberately partial arm states `↑`: `account(msg, s)↑`. `t↑` is Kleene's "undefined": the actor ends without a new state. There is no reason in the rule. The arm's guard says why, and the compiler knows which reason the construct produces. `t↓` says `t` is defined. There is no strictness convention: stating a reply or a state does not imply `↓`. An arm with neither `↑` nor `↓` is a compile error. The arm is checked against the code like any other arm. (`⊥` stays "false"; the arrows avoid that clash.)

**Division.** `div(a, b)` in a rule is an uninterpreted function, with the usual rule that equal arguments give equal results. A function that divides has the arm `b = 0 ⇒ div(a, b)↑`. Totality and the fault are proved. The quotient value is not.

**Message shapes are abstract by default.** The set `{:withdraw} × int64` holds the tuples `(:withdraw, n)`. A record message whose fields have the same types in the same order is in the same product set, so it is a member of the same accepted set. One Silica type is used by every sender and receiver.

**The floor rule.** Every rule needs at least one real provable claim, one that is not provable from the types alone. This holds for role rules, site rules and spawn rules.

## 3. Supervision

Supervision stays in the per-function rules on `init` (the design document, section 5.3). There is no supervision protocol. A child spec in `init` gets an ordinary spawn rule, nested in `init`'s rule (section 5). A restart starts the child from its `initial_state`, so every restart starts valid.

A supervisor only manages its children: it starts, stops and restarts them through the runtime. It never sends data to them. `call_supervisor(sup, m)` is an ordinary call (section 4.4): its site rule has the premise `m ∈ ⟦supervisor⟧` (section 4.5) and concludes `ν ρ . sup⟨m, ρ⟩ ∧ ρ(r)`.

`:get_child` returns a reference that accepts nothing. The `child` field of its reply (and `child_info.child`) has type `actor_ref cast accepts ∅ end`. The mode is written as for any reference; it grants nothing, because `∅` holds no message. The reference names the child: it can be compared, monitored, or passed to `:terminate_actor`. But `m ∈ ∅` is false for every `m`, so every send site through it fails to compile. A sender reaches a child only by a registered name (`ℛ`, `⟦:n⟧`, section 4.6) or by a reference handed out from a spawn rule (section 5).

## 4. Typed references and site rules

### 4.1 Typed references

A reference is typed: `actor_ref call accepts M end` (or `actor_ref cast accepts M end`) carries the mode and the accepted set `M`. The set is fixed at spawn.

The compiler follows the reference, with its mode and set, through bindings, parameters, results, tuple and record fields, list elements, actor state and message fields. This is the same tracking that E2237 and E2238 already do for the mode.

A reference passed in a message, for a reply or for a sink, has a typed field. A send through it is checked in the same way.

**Public and private sets.** A reference created by `spawn` (`ν a . a : actor_ref … accepts ⟦store⟧ end`) carries only the public set `⟦b⟧`. No client holds a reference with the private set, so no client can send an internal message: `:drain ∉ ⟦store⟧`. Inside the actor, `self()` carries the private set `⟦b⟧ₛ`. A send made directly through `self()` owes `m ∈ ⟦b⟧ₛ`.

`self()` is also commonly passed on as a reply address, for example `cast(car, (:tx, s, self()))`. When `self()` is passed in a message, bound into a field, or stored, the value passed has the type `actor_ref … accepts ⟦b⟧ end` (the public set). Only sends made directly through `self()` in the actor's own code use `⟦b⟧ₛ`. The private set therefore never leaves the actor.

This follows Colin Gordon's work on actor capabilities: an actor's own reference may carry more capability than the references it hands out.

This is inspired by Colin Gordon's work on actor capabilities. Only the idea of a typed reference is taken: a reference says which messages may be sent through it. There is no message order. The reference type is in [silica_actor_capabilities_specification.md](silica_actor_capabilities_specification.md).

### 4.2 Sites

Every operation that delivers a message is a **site**, and each site has its own rule:

- `call`
- `cast`
- `send_after`
- `call_supervisor`
- casts to carriers
- casts to registered names

The language declares the accepted sets of carriers and supervisors once, in the standard library. The accepted sets of registered names are application-wide definitions (section 4.6).

### 4.3 What a site rule says

A site rule has these premises:

1. `m ∈ ⟦a⟧`. This is a type fact, taken from the type of the reference `a`.
2. The receiver's message premise for `m`, **discharged at the site**. The sender must establish it.

A send through `self()` has the premise `m ∈ ⟦b⟧ₛ`, where `b` is the sending behaviour. For the store carrier's own `:drain`:

```
rule
  Γ ⊢ :drain ∈ ⟦store⟧ₛ
──────────────────────────
  Γ ⊢ self⟨:drain⟩
end
```

A `send_after` to `self()` likewise has the premise `m ∈ ⟦b⟧ₛ`, and concludes `□<d ¬ self⟨m⟩`. With the public set the same premise fails: `Γ ⊢ :drain ∈ ⟦store⟧` is false, which is why a client cannot send it.

A call's site rule also gets the receiver's **reply conclusion**. After the call, the sender may rely on it.

A call is an output plus an input on a fresh private reply channel (the π-calculus encoding). Its conclusion is `ν ρ . a⟨m, ρ⟩ ∧ ρ(r) ∧ …`. The input `ρ(r)` receives `r` on `ρ` and binds `r`; the reply conclusion then speaks about `r`.

A `send_after` site has a full site rule like any send. Its conclusion states only the lower bound, in metric temporal logic: `□<d ¬ a⟨m⟩`, read "`m` is not delivered to `a` before `d`". The duration `d` carries its SI unit with the number: `□<500ms` (also `s`, `µs`). The prover converts to one base unit. The conclusion holds even if the timer is cancelled. The premises are the usual `m ∈ ⟦a⟧` and the message premise. `◇≥d` ("eventually") was rejected: it is false when the timer is cancelled.

### 4.4 Matching and placement

Site rules and spawn rules sit **inside the rule of the function that contains the site**, after that rule's conclusions. They are nested sub-rules: a `rule … end` inside a `rule … end`. Decision (a) holds as written: the function's rule sits directly before its function.

A nested rule has no key. It is written `rule` … `end` with nothing after `rule`. The checker matches it to a site in the function's code by the term its conclusion states:

| Site | Term the conclusion states |
|---|---|
| cast | `a⟨m⟩` (no reply channel) |
| call | `ν ρ . a⟨m, ρ⟩ ∧ ρ(r)` |
| send through `self()` | `self⟨m⟩` |
| send_after | `□<d ¬ self⟨m⟩` |
| spawn | `ν a . a : actor_ref … accepts ⟦beh⟧ end` |
| send by registered name | `:n⟨m⟩`, or the call form with `ν ρ` |
| registered spawn | `ν a . a : actor_ref … accepts ⟦:n⟧ end` |
| `call_supervisor` | `ν ρ . sup⟨m, ρ⟩ ∧ ρ(r)`, the same as any call |
| cast to a carrier | `a⟨m⟩`, the same as any cast |

Matching does not depend on order. Two sites in one function with the same target and message share one nested rule, and its premises must hold at each of them. If two such sites need different premises, they need different terms (a different message or a different target).

An error names the function and the term, for example `pay: a⟨:deposit⟩ has no rule` and `pay: rule concluding a⟨:withdraw⟩ matches no site`.

A site or spawn that no nested rule's conclusion matches is a compile error. A nested rule that matches no site is an error too (the same as P14).

### 4.5 Accepted sets of the language's actors

The language provides the carriers and the supervisor. Their accepted sets are written once, in the standard library, as one `≜` definition per kind. They are checked exactly like the sets of user actors. Lee decided this on 2026-12-27.

```
⟦carrier⟧    ≜ ({:open} × actor_ref × string) ∪ ({:tx} × string × actor_ref)
               ∪ ({:credit} × int64) ∪ {:close}
⟦store⟧      ≜ ⟦carrier⟧ ∪ {:sync} ∪ ({:read} × int64) ∪ {:read_stop} ∪ ({:trim} × int64)
⟦store⟧ₛ     ≜ ⟦store⟧ ∪ {:drain} ∪ {:step}
⟦store_backing⟧ₛ ≜ ⟦store⟧ₛ ∪ {:recover}
⟦supervisor⟧ ≜ ({:add_child} × child_spec) ∪ ({:remove_child} × atom)
               ∪ ({:restart_child} × atom) ∪ ({:terminate_child} × atom)
               ∪ ({:terminate_actor} × actor_ref) ∪ {:which_children}
               ∪ {:count_children} ∪ ({:get_child} × atom)
               ∪ ({:set_report_sink} × actor_ref)
```

- `⟦carrier⟧` is the set of program-to-carrier messages of the specification, §16.4.8, with the payload types the specification gives: `(:open, owner, address)`, `(:tx, segment, from)`, `(:credit, n)` and the bare `:close`. The `:tcp`, `:udp`, `:serial` and `:ble_gatt` kinds all use it. A `:tcp` listener gets no extra message from the program. Its `:accepted` goes to the owner, so a listener follows the same set. A kind that later gets extra messages adds one `≜` line in the same way as `⟦store⟧`.
- `⟦store⟧` adds the storage messages of §16.4.11: `:sync` and `:read_stop` are bare atoms, and `(:read, from)` and `(:trim, upto)` carry a sequence number, which is an `int64`. `∪` is union (Lee, 2026-12-27).
- `⟦store⟧ₛ` is the private set of the memory store carrier (`store_memory_carrier`). The carrier sends itself `:drain` (a `send_after` timer that flushes pending output) and `:step` (the next step of a replay or read). Neither is in §16.4.11, and no client sends them, so they are not in `⟦store⟧`. The message type of the behaviour lists exactly these two beyond `⟦store⟧`.
- `⟦store_backing⟧ₛ` is the private set of the file-backed store carrier (`dangerous_store_backing_carrier`). Both kinds share the public `⟦store⟧`. The backing carrier adds `:recover`, which it sends itself to read the block headers when it opens. Its message type lists `:drain`, `:step` and `:recover` beyond `⟦store⟧`.
- `⟦supervisor⟧` is the set of `call_supervisor` messages, §15.4.8.3. A message is a record `{ op: :add_child, child: child_spec }`; its fields have the types of the product `{:add_child} × child_spec`, so it is a member of that set. `:which_children` and `:count_children` have no payload. `child_spec`, `actor_ref` and `atom` are the specification's type names, each read as the set of its values. The `actor_ref` of `({:terminate_actor} × actor_ref)` is a reference with any accepted set, including `∅`, so the `child` of a `:get_child` reply can be passed to `:terminate_actor`.

The message premises are written once, next to the set, and every site that sends to a carrier or supervisor must discharge them. The specification states no constraint on any of these messages, so no premise is written today. A constraint on a credit count would be written as:

```
msg = (:credit, n) ⇒ n > 0
```

This line is a form, not a rule of the specification. Credit counts, read positions and trim positions have no stated constraint. The carrier answers a bad request with a message (`:tx_failed`, `:read_failed`), so these are not premises. No constraint is invented here.

A send by a store carrier to itself uses premise 1 with the private set: `m ∈ ⟦store⟧ₛ` (memory store) or `m ∈ ⟦store_backing⟧ₛ` (backing store). The carrier and supervisor rules for the carriers' own code are matched by `self⟨m⟩` and `□<d ¬ self⟨m⟩`.

A cast to a carrier and a `call_supervisor` site use these sets for premise 1 of section 4.3: `m ∈ ⟦carrier⟧`, `m ∈ ⟦store⟧` or `m ∈ ⟦supervisor⟧`. A `call_supervisor` site is an ordinary call site: its conclusion is `ν ρ . sup⟨m, ρ⟩ ∧ ρ(r)` and it is matched by that term (section 4.4).

### 4.6 Registered names

Registered actor names are one application-wide set. An application is one compilation unit, so its names and their accepted sets live in its single namespace and are checked over the whole program. Lee decided this on 2026-12-27.

```
ℛ ≜ { :account, :ledger }
⟦:account⟧ ≜ ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance}
⟦:ledger⟧  ≜ ({:record} × int64) ∪ {:total}
```

- `ℛ` is the set of registered names. Each member `n` has one definition `⟦n⟧ ≜ …`, its accepted set.
- These are pure logic definitions like the module-level `≜` definitions (propositions design, section 3.3). They are not rules, and they have no code and no run-time cost. They are carried in the `.iface`.
- They may be written in any module of the application, and a library that registers a name writes its own. Each is written exactly once.
- Compile errors: a name or an accepted set defined twice anywhere in the application; a member of `ℛ` with no `⟦n⟧` definition; a `⟦n⟧` definition for an `n ∉ ℛ`; a registered spawn or a send by name whose name is not in `ℛ`.
- The one registration of a name has a spawn rule that proves the behaviour covers the name's set and uses `ν` once (section 5). A send by name has a site rule with the premise `m ∈ ⟦:account⟧` and no `ν`, because nothing is created. A call by name still uses a fresh reply channel `ν ρ`: `ρ` is the reply channel, not the actor.

```
rule
  Γ ⊢ ⊤
──────────────────────────
  Γ ⊢ open_bank() = :registered

  rule
    Γ ⊢ { balance: 0 }.balance ≥ 0
    Γ ⊢ ⟦:account⟧ ⊆ ⟦account⟧
  ──────────────────────────
    Γ ⊢ ν a . a : actor_ref call accepts ⟦:account⟧ end
  end
end

rule
  Γ ⊢ n : int64    Γ ⊢ n > 0
──────────────────────────
  Γ ⊢ pay_by_name(n) ≥ 0

  rule
    Γ ⊢ (:deposit, n) ∈ ⟦:account⟧
    Γ ⊢ n > 0
  ──────────────────────────
    Γ ⊢ :account⟨(:deposit, n)⟩
  end

  rule
    Γ ⊢ :balance ∈ ⟦:account⟧
  ──────────────────────────
    Γ ⊢ ν ρ . :account⟨:balance, ρ⟩ ∧ ρ(r) ∧ r ≥ 0
  end
end
```

A send to `:account` of `(:close)` fails to compile: `:close ∈ ⟦:account⟧` is false. A registered spawn of `account` as `:vault` fails to compile: `:vault ∉ ℛ`.

## 5. Spawn rules

Every spawn site has a rule. It sits inside the rule of the function that contains the spawn, matched by its conclusion `ν a . a : actor_ref … accepts ⟦beh⟧ end` (section 4.4). A registered spawn is matched by `ν a . a : actor_ref … accepts ⟦:account⟧ end`, and its covered set is `⟦:account⟧` (section 4.6):

1. The **initial state meets the behaviour's invariant.**
2. The **accepted set of the resulting reference is covered** by the behaviour's accepted set.

Rule syntax uses these more symbols, all added to decision (a)'s set by Lee on 2026-12-27:

- `⟦a⟧` is the accepted set of the reference or behaviour `a`. It is the `M` of the type `actor_ref call accepts M end` or `actor_ref cast accepts M end`. The type spelling is Silica code and does not change. `⟦a⟧` is only rule syntax.
- `a⟨m⟩` means message `m` is delivered to `a`. It is the π-calculus output with the overline dropped. A `!` was rejected because the spec's effect judgments use `τ ! ε`.
- `⊆` is the subset sign, used for the coverage line.
- `□` is "always", with a time-window subscript: `□<d φ` means `φ` holds at every time before `d`, where `d` is a duration with a unit, such as `500ms`. It is the metric temporal logic box. It is used only as `□<d ¬ a⟨m⟩`.
- `x(y)` is the π-calculus input prefix: "receive `y` on channel `x`". It binds `y`. Used for call replies, `ρ(r)`. `ν` and `⟨ ⟩` are reused from above.
- `∪` is union of two sets, used to build one accepted set from another: `⟦store⟧ ≜ ⟦carrier⟧ ∪ {:sync}`. Added by Lee on 2026-12-27.
- `×` is the Cartesian product of two sets, used to build the messages of an accepted set: `{:deposit} × int64` is the set of the tuples `(:deposit, n)` with `n ∈ int64`. A bare-atom message is a one-element set, `{:balance}`. Added by Lee on 2026-12-27.
- `≜` is "is defined as". It is the first line inside a role rule, with no `Γ ⊢`: `⟦account⟧ ≜ …`. A premise is assumed; a definition introduces the name. The cover check is that the arms' guards are exhaustive over `msg ∈ ⟦account⟧`.
- `↑`, `↓`, `≡` with `(mod m)`, and the words `min` and `max` are the integer and failure notation of section 6 (and `t↑`, `t↓` of section 2).
- `∅` is the empty set; non-empty is written `S ≠ ∅`, for example `Γ ⊢ ⟦a⟧ ≠ ∅`. Lists are not sets and keep `length(xs) = 0`.

Creation is written with `ν` (Greek nu, the π-calculus "new"). It is a binder in the same `symbol variable . body` form as `∀` and `∃`. The conclusion `ν a . P` says: a new reference `a` is created, and `P` holds for it. The meaning includes freshness. The new reference is distinct from every reference already in scope, so it cannot be an alias of an existing one. The prover may use that fact. The symbol was added to decision (a)'s set by Lee on 2026-12-27.

A child spec in `init` gets an ordinary spawn rule, nested in `init`'s rule and matched by its conclusion `ν a . a : actor_ref call accepts ⟦worker⟧ end`, where `worker` is the child's behaviour and the mode is the worker's. Its premises are that the child's `initial_state` meets the worker's invariant, and that the child's behaviour covers its set. Every restart starts from that same `initial_state`, so this one proof covers every restart. This folds in the old decision (c): the invariant holds at spawn, between dispatches and after a restart through the child spec. Nothing is claimed within one dispatch.

**A child spec.** A supervisor's `init` returns the flags and one child spec for a `worker` behaviour. The worker keeps `{ total: int64 }` with the invariant `total ≥ 0`, and `⟦worker⟧ ≜ ({:add} × int64) ∪ {:total}`. The child spec is the record of the specification, §15.4.8.3 (`id`, `agent_type`, `initial_state`, `behavior`, `restart`, `shutdown`, `flavor`, `state_policy`). Its `initial_state` is `{ total: st.opening_total }`.

```
rule
  Γ ⊢ st : { opening_total: int64 }
  Γ ⊢ st.opening_total ≥ 0
──────────────────────────
  Γ ⊢ init(st) = (flags, children)

  rule
    Γ ⊢ { total: st.opening_total }.total ≥ 0
  ──────────────────────────
    Γ ⊢ ν a . a : actor_ref call accepts ⟦worker⟧ end
  end
end
```

The premise is the worker's invariant `total ≥ 0` applied to the child's `initial_state`. The reference accepts exactly `⟦worker⟧`, so the cover check is the worker's own role-rule check and needs no premise here. The conclusion is matched to the child spec whose `behavior` is `worker`. The runtime creates the reference `a` when it starts the child. The supervisor sends nothing through it. A supervisor with `opening_total: -5` fails to compile: `init`'s premise `st.opening_total ≥ 0` is false.

State release, evacuation and compaction move or copy state without changing any value, so invariants over values are not affected by them.

## 6. Integers

Decision N4 (the earlier decision (m) of the design document, restated by Lee on 2026-12-27). Rules state integer behaviour and failure in plain logic, not Silica names.

- **A type name denotes its range as a set of integers.** `int64 = [−2⁶³, 2⁶³)` and `uint8 = [0, 256)`. `min T` and `max T` are the smallest and largest element, for example `max int64`. So no rule writes a literal such as 9223372036854775807.
- **Typing implies range, one way.** For every integer type `T`, `x : T` implies `x ∈ T` (for example `x : int64` implies `x ∈ [−2⁶³, 2⁶³)`). This is a built-in fact the prover always has, so a rule never states it. `e ∈ T` on an exact expression, such as `s.balance + n ∈ int64`, is only a range claim. It has no typing meaning: `s.balance + n` is not a typed term because of it. The converse does not hold as typing.
- **Overflow is membership.** "Does not overflow" is `a + b ∈ int64`. "Overflows" is `a + b ∉ int64`.
- `+`, `−` and `·` in a rule are **exact integer maths**.
- The wrapping `+`, `-` and `*` in code must be **proved not to wrap**, unless the rule states the wrapped result. The proof may use the message premise, the role invariant, or an earlier guard arm. Otherwise the compile fails with an error that names the line.
- **Wrapping stated in a rule** uses the standard congruence: `t.balance ∈ int64 ∧ t.balance ≡ s.balance + n (mod 2⁶⁴)`. For a signed type the value is the two's-complement residue in the range.
- **Saturating** is clamped maths: `t.balance = min(s.balance + n, max int64)`, and `max(…, min T)` for the low side. One arm per case is also allowed.
- **Down on overflow** is stated with two arms: `… ∧ s.balance + n ∈ int64 ⇒ account(msg, s)↓ ∧ t.balance = s.balance + n`, and `… ∧ s.balance + n ∉ int64 ⇒ account(msg, s)↑`.
- **Failure** uses `t↑` (undefined: the actor ends without a new state) and `t↓` (defined), as in section 2. No reason atom appears in a rule.
- A domain bound tighter than the type is an explicit arm: a refusal reply (with `↓`), or `↑`.

The names `saturating_*_T` and `down_on_overflow_*_T` are Silica builtins (`silica-specification.md` §7.3.3). They appear in code, not in rules.

The notation adds `↑`, `↓`, `≡`, `(mod m)`, and the words `min` and `max`, to decision (a)'s symbol set.

## 7. Example: a bank account

An account accepts `:deposit`, `:withdraw` and `:balance`. The balance is never negative. A deposit or a withdrawal is a positive amount.

**The layout.** The site rules and the spawn rules are nested in the rules of the functions that contain them.

```
rule … account …            role rule of the behaviour account
fn account …

rule … pay …                rule of the function pay
  rule                        cast site rule, nested in pay's rule
  rule                        call site rule, nested in pay's rule
end
fn pay …

rule … open_bank …          rule of the function open_bank
  rule                        spawn rule, nested in open_bank's rule
end
fn open_bank …

rule … schedule …           rule of the function schedule
  rule                        send_after site rule
end
fn schedule …
```

**The role rule** (illustrative form):

```
rule
  ⟦account⟧ ≜ ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance}
  Γ ⊢ s : { balance: int64 }    Γ ⊢ s.balance ≥ 0
  Γ ⊢ msg = (:deposit, amount) ⇒ amount > 0
  Γ ⊢ msg = (:withdraw, amount) ⇒ amount > 0
───────────────────────────────────────────────────── account
  Γ ⊢ t.balance ≥ 0
  Γ ⊢ msg = (:deposit, amount) ∧ s.balance + amount ∈ int64 ⇒ account(msg, s)↓ ∧ ρ⟨:ok⟩ ∧ t.balance = s.balance + amount
  Γ ⊢ msg = (:deposit, amount) ∧ s.balance + amount ∉ int64 ⇒ account(msg, s)↓ ∧ ρ⟨:refused⟩ ∧ t.balance = s.balance
  Γ ⊢ msg = (:withdraw, amount) ∧ amount ≤ s.balance ⇒ account(msg, s)↓ ∧ ρ⟨:ok⟩ ∧ t.balance = s.balance − amount
  Γ ⊢ msg = (:withdraw, amount) ∧ amount > s.balance ⇒ account(msg, s)↓ ∧ ρ⟨:refused⟩ ∧ t.balance = s.balance
  Γ ⊢ msg = :balance ⇒ account(msg, s)↓ ∧ ρ⟨s.balance⟩ ∧ t.balance = s.balance
end
```

- The invariant `s.balance ≥ 0` mentions only the state.
- The message premises `amount > 0` mention only the message.
- The arms cover the accepted set. The deposit arm for a sum outside `int64` is the explicit refusal arm that keeps `+` from wrapping: the code's `+` is proved not to wrap from the guard.
- Every arm states `↓`. There is no strictness convention, so a reply and a new state do not imply it.
- `ρ` is the reply channel that came with `msg`, and `t` is the new state. Each arm states its reply as `ρ⟨…⟩` and its new state as a fact about `t`.
- By the frame rule, no field other than `balance` can change.

**A function with a cast site and a call site.** `pay` deposits `n` into an account and returns the new balance. Its own rule has a real claim: the result is not negative. The two site rules are nested in it, after its conclusions.

```
rule
  Γ ⊢ a : actor_ref call accepts ({:deposit} × int64) ∪ {:balance} end    Γ ⊢ n : int64    Γ ⊢ n > 0
──────────────────────────────────────────────────────────────── pay
  Γ ⊢ pay(a, n) ≥ 0

  rule
    Γ ⊢ (:deposit, n) ∈ ⟦a⟧
    Γ ⊢ n > 0
  ──────────────────────────
    Γ ⊢ a⟨(:deposit, n)⟩
  end

  rule
    Γ ⊢ :balance ∈ ⟦a⟧
  ──────────────────────────
    Γ ⊢ ν ρ . a⟨:balance, ρ⟩ ∧ ρ(r) ∧ r ≥ 0
  end
end
```

The first premise of the cast rule is the type fact from the reference `a`. The second is the receiver's message premise, now owed by the sender, and `n > 0` comes from `pay`'s own premise. A `cast(a, (:deposit, m))` with `m > 0` unproved fails to compile. So does a `cast(a, (:close))`, because `:close ∈ ⟦a⟧` is false.

The call sends `:balance` with a fresh private reply channel `ρ`, then receives `r` on `ρ`. The part `r ≥ 0` is the receiver's reply conclusion, taken from the role rule. The sender uses it to prove `pay(a, n) ≥ 0`. Rejected spellings, for the record: the code's binding name for the reply, and a `reply(a, m)` term.

An error about these sites names the function and the term: `pay: a⟨:deposit⟩ has no rule`, `pay: ν ρ . a⟨:balance, ρ⟩ has no rule`.

**A send_after site rule.** `schedule` arms a 500 ms timer for the actor itself and returns `:scheduled`. Its own rule's claim is that result; the timer's bound is in the nested site rule.

```
rule
  Γ ⊢ self : actor_ref cast accepts {:tick} end
──────────────────────────
  Γ ⊢ schedule(self) = :scheduled

  rule
    Γ ⊢ :tick ∈ ⟦self⟧
  ──────────────────────────
    Γ ⊢ □<500ms ¬ self⟨:tick⟩
  end
end
```

The timer is 500 ms. The conclusion says `:tick` is not delivered to `self` before 500 ms. It says nothing about whether it is delivered. The bound carries its unit with the number.

**A spawn rule.** `open_bank` starts an account and returns the reference. Its own rule has a real claim: the accepted set of the result.

```
rule
  Γ ⊢ ⊤
──────────────────────────
  Γ ⊢ open_bank() : actor_ref call accepts ({:deposit} × int64) ∪ {:balance} end

  rule
    Γ ⊢ { balance: 0 }.balance ≥ 0
    Γ ⊢ (({:deposit} × int64) ∪ {:balance}) ⊆ ⟦account⟧
  ──────────────────────────
    Γ ⊢ ν a . a : actor_ref call accepts ({:deposit} × int64) ∪ {:balance} end
  end
end
```

The first line of the spawn rule is the invariant `balance ≥ 0` applied to the initial state. The second is the accepted set of the new reference being covered by the behaviour's accepted set `⟦account⟧`. The conclusion creates a fresh reference `a` with that accepted set. The type of the initial state is checked against the behaviour's signature, so it is not a premise. A spawn with `{ balance: -5 }` fails to compile. So does a reference whose set contains `:close`. The error names the function and the term: `open_bank: ν a . a : actor_ref … has no rule`.

## 8. What still holds from the earlier work

These parts of the earlier design stand, and are stated here only once:

- **One rule per function.** Every function has a rule, lambdas included, with a termination measure for recursion, and no `assume` or trust escape (decision (f) of the design document).
- **Two tiers are oversight wording only.** The engineer oversees the rules and may write any of them. The LLM drafts the rest. The compiler treats all rules alike.
- **The floor rule** applies to every rule (decision (n)).
- **Rules do not come from code and code does not come from rules.** A rule and its code are checked against each other. Which one is written first is the author's choice.
- **Adoption comes after Stage 5b.** The order is 5a (table-driven syntax), 5b (the core prover), 5c (the state invariant and spawn, typed references and site rules), then 5d and the rest as planned.

## 9. Decisions of the design document that this design changes

- **Decision (e)** (a message rule bound to the message type and checked at every `cast`, `call` and `send_after`) is replaced by site rules (section 4). The premise is the receiver's message premise, discharged at each site.
- **Decision (p), B4** (effectful builtins get no rules) is **reversed** for `call`, `cast`, `send_after`, `call_supervisor`, casts to carriers and to registered names, and for `spawn`. These now have site rules and spawn rules. Other effectful builtins, such as `wait_for_exit`, still have none.
- **Decision (c)** (the invariant at dispatch boundaries) is kept and folded into the spawn rule (section 5).
- **Decision (m)** (integers) is kept and restated as N4 (section 6).
- **Private sets** (Lee, 2026-12-28). A behaviour may define a private set `⟦b⟧ₛ` for the messages its actor sends only to itself (section 2). Spawn references carry `⟦b⟧`; `self()` carries `⟦b⟧ₛ` for sends made directly through it; the value of `self()` passed in a message or stored has the public type (section 4.1). The cover check runs over `⟦b⟧ₛ`. A behaviour with no `ₛ` definition has `⟦b⟧ₛ = ⟦b⟧`.
- **Decision S3** (a site rule keyed by function, operation, target and label) is replaced by matching each nested rule to its site by the term its conclusion states (section 4.4). Nested rules have no key (Lee, 2026-12-27).

## 10. Limits

- Only what the rules say is proved. A message that no rule accepts is rejected, but nothing here says in what order messages arrive, what is printed, or when a program ends.
- An accepted set says which messages may be sent. It does not say that a message is sent.
- A behaviour that covers more than its set (a catch-all arm) is not checked on the extra messages. The protection is that no reference can send them.
- The prover has not been built, so no rule here has been proved by a tool. The examples were checked by hand.
- A role rule on actors that pass references freely depends on the typed references following the references everywhere. Where the compiler cannot follow one, the existing run-time check is the only protection.

## 11. Open details

Closed by Lee on 2026-12-27:

- **Untyped `actor_ref` during conversion.** For an old untyped reference `a`, `⟦a⟧` is unknown. No rule can prove `m ∈ ⟦a⟧`, so every site rule through it fails. Such sites are allowed only behind the conversion switch, the same "everywhere only after conversion" pattern as decision (f) and answer 10. There is no universe set and no `:dynamic` escape.
- **`send_after` sites.** They have a full site rule (section 4.3).
- **Standard-library accepted sets for carriers and supervisors.** One `≜` definition per kind, with `∪` for the storage additions, message premises written once, checked like user actors (section 4.5).

Still open:

These are listed, not decided:

- How a message type is named for a rule, and the rule for a message that is a bare atom.
- The remaining open details of the design document, section 8 (a function type carrying a rule, pure builtin and FFI rules, the lemma syntax, mutually recursive measures, the mechanical test for the floor rule, the per-layer compile-time and memory targets).

## 12. Open findings

Compiler and documentation defects found while the earlier notation was tested by hand. None is a specification problem. Each needs a trial where none exists.

**Compiler:**

1. **E9003 and E9002 crash on union or sum types.** `fn account(msg: (:withdraw, int64) | :audit, …)` with a `case msg of { (:withdraw, amount: int64) -> …; :audit -> … }` in a function body crashes. A call result bound to a union of atom literals (`r: :ok | :refused <- call(…)`) crashed during emitting in one program and compiled in others, so it depends on the surrounding code. An earlier trial exists for a list operation in a tuple case arm (`trials/compile_defects_list_op_in_tuple_case_arm_addition`). New trials are needed for the sum-type case and the union-of-atoms call result.
2. **`cancel_timer` type.** The specification (§22.14) types it `-> :cancelled | :not_found`. The compiler gives E2003 (`cancel_timer returns atom, expected :cancelled | :not_found`) when the result is bound to that union. One of the two is wrong.
3. **Trait-call comparison.** A comparison of the results of two trait calls gives `unsupported prim type` (the how-to guide's Example 5). Trial: `trials/compile_defects_trait_call_comparison_addition`.
4. **E2005 on a tuple arm over a sum.** A function-body `case` with the arm `(:withdraw, amount: int64) -> …` over `(:withdraw, int64) | :audit` gives "case pattern does not match scrutinee type" when the arm body is a block. The same case compiles inside a `sequence`. It may be intended. The docs do not say.
5. **E1000, E2023 and E1069 on tuples with a literal tag.** A bind pattern with an atom literal, `(:withdraw, amount: int64) <- msg`, does not parse (E1000). `(_: atom, …)` against a literal-tagged tuple type is E2023. `(:start, actor_ref)` as a parameter type is E1069. Check whether these are intended.
6. **E1057.** A `sequence … end` cannot be the right-hand side of a case arm. Check whether this is intended and, if so, say so where case arms are described. A binding named with a keyword (`rec`) is E2024. The keyword list in the docs should say so.

**Documentation gaps:**

7. **E3010 (effects are local)** was tripped by 14 generated programs. The rule needs a place in the effects section and a message that names the helper.
8. A child supervisor's **trait name must equal its module name**, or the link fails with an undefined `_silica_supervisor_start_…` symbol. Not documented.
9. A child supervisor module **needs `init/1`**, or E2092. Not documented where a new program would look.
10. **`Supervisor.silica` must be copied into the program directory**, or E1009 or E2092. The guide does not say so.
11. **`print_atom` and `print` are not listed** in the print builtin list of the language guide.
12. The **unused-binding rules** (E1055 for unused tuple bindings, and `_`) should be stated with the effects rules.
13. **W2300** (state release not proved) is a warning on behaviours that update a list or record with a function that is not a logging updater. Noted because a clean path should not warn.
