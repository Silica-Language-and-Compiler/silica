# Silica Actor Capabilities Specification

**Status:** Draft extension. **Not implemented.** Adds typed actor references: a reference carries the set of messages it may be used to send, and the mode (`call` or `cast`) it allows. Adds the dangerous-reference family in the same form.

**Implementation status.** Nothing in this document exists in the compiler yet. There is no `actor_ref call accepts M end` type form, and the E3500 to E3506 diagnostics of §9 are not allocated in `silica-specification.md` §1.6. What exists is a simpler mode check on plain references. The compiler follows an `actor_ref` through variables, parameters and results, tuple and record fields, list elements, actor state and message fields. It rejects a `cast` that reaches a call-only actor (**E2237**) and a `call` that reaches a cast-only actor (**E2238**). Where the mode is unknown at compile time, the runtime compares the convention recorded at spawn with the operation and fails the caller with `:language_error` (`silica-specification.md` §16.2.6.4). The dangerous and device families keep their own typed references (`dangerous_actor_ref`, `device_actor_ref`) with no accepted set.

The surface spelling in this document, such as `accepts … end`, is illustrative. The exact syntax is an open detail (§8).

**Related Documents**

| Document | Purpose |
|----------|---------|
| [silica-specification.md](silica-specification.md) | Core language specification |
| [silica-formal-verification-specification.md](silica-formal-verification-specification.md) | Formal verification framework |
| [formal_verification_actor_rules.md](formal_verification_actor_rules.md) | Role rules, site rules and spawn rules, which use the typed references of this document |
| [silica-specification-additional.md](silica-specification-additional.md) | Compiler failure rules |
| [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) | FFI worker actors, `dangerous_actor_ref`, and dangerous registry rules |

**Research Basis**

This extension is informed by Colin S. Gordon's work on actor capabilities, especially:

- Gordon, Colin S. *Actor Capabilities for Message Ordering*.

Gordon's work gives references a type that says which messages may be sent through them. This document takes that idea in its simplest form: a set of messages, with no order between them.

---

## 1. Introduction

### 1.1 Overview
This document gives actor references a type that records **what may be sent through them**. A reference carries:

1. its **mode**, `call` or `cast`, and
2. its **accepted set**: the set of messages that may be sent through it.

The set has no order and no state. Sending a message does not change the reference.

The goal is to reject statically a message that the receiving actor does not accept. Examples are a `:deposit` sent to an actor that only accepts `:balance`, or a cast of a message the actor has no arm for.

### 1.2 Design Goals
- Keep Silica's actor model and its FIFO mailbox semantics unchanged
- Lift the existing call-only and cast-only split into the actor reference type
- Make the accepted set of a reference a plain type fact, usable by the formal-verification rules (site rules and spawn rules)
- Apply the same discipline to ordinary `actor_ref` values and FFI worker `dangerous_actor_ref` values
- Fit Silica's no-generics, explicit-type, LLM-friendly design philosophy

### 1.3 Non-Goals
This document does not:
- Describe the order of messages. A reference does not say that one message must come before another.
- Track the state of a reference. There is no consumption, no derivative and no splitting.
- Introduce multiparty session types
- Change the region-based memory model or the runtime mailbox ordering
- Replace Silica's call/cast distinction with a new runtime messaging model
- Make FFI execution less dangerous or relax the FFI wrapper security model

---

## 2. Summary of the Extension

### 2.1 New Surface Concept
An actor reference type names a mode and an accepted set:

```silica
actor_ref call accepts M end
actor_ref cast accepts M end
dangerous_actor_ref cast accepts M end
```

`M` is the set of messages the actor accepts, built with Cartesian products and unions (§3). A message with a payload is a tuple, so its set is a product; a bare atom is a one-element set. Examples:

```silica
actor_ref call accepts ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance} end
actor_ref cast accepts {:heartbeat} end
actor_ref cast accepts {:request} ∪ {:reply_port_handoff} end
dangerous_actor_ref cast accepts {:ffi_request} end
```

### 2.2 Key Semantic Idea
A value of type `actor_ref call accepts M end` is both:
1. a handle to an actor, and
2. a static fact that `call` may be used through it, and only with a message whose label is in `M`.

The accepted set is **fixed when the actor is spawned** and **does not change**. A copy of a reference has the same type as the original. There is no flow-sensitive state to track.

### 2.3 Followed Through the Program
The compiler follows a reference, with its mode and accepted set, through the same places as the existing E2237 and E2238 check: bindings, parameters and results, tuple and record fields, list elements, actor state and message fields. A reference passed in a message, for a reply or for a sink, has a typed field, so a send through it is checked in the same way as any other.

### 2.4 Relation to the Rules of the Formal-Verification Layer
The accepted set is a type fact. The rules in [formal_verification_actor_rules.md](formal_verification_actor_rules.md) use it:

- A **site rule** (for each `call`, `cast`, `send_after` and so on) has the premise `m ∈ ⟦a⟧`, taken from the type of the reference `a`. An old untyped reference has an unknown `⟦a⟧`, so its site rules fail.
- A **spawn rule** requires that the accepted set of the new reference is covered by the behaviour's accepted set, written `S ⊆ ⟦b⟧`, and its conclusion creates the reference with `ν`.

This document defines the type. That document defines what is proved with it.

---

## 3. Message Labels and Accepted Sets

### 3.1 Labels
An accepted set contains **labels**. A label names a message class. The compiler maps each sent message to a label by its tag atom: the first element of a tuple message such as `(:withdraw, 50)`, or the `command` atom of a record message such as `{ command: :open, path: p }`.

The messages themselves are the elements of the set, so the payload types are part of it: `{:deposit} × int64` is the set of the tuples `(:deposit, n)` with `n ∈ int64`, and a bare atom is a one-element set. Message shapes stay abstract by default: a record whose fields have the same types in the same order is in the same product set. (The surface spelling of the set is an open detail, §8.)

### 3.2 Sets
A set has no order. `{ :open, :write, :close }` and `{ :close, :open, :write }` are the same set. A set may be empty. A reference with an empty set cannot be used to send.

### 3.3 Covering
The behaviour of an actor accepts a set. The behaviour **covers** a set `M` when it has an arm for every label of `M`. A catch-all arm is allowed, so the behaviour may accept more than `M`. Cover, not equal.

An actor's accepted set is the union over its declarations if it has several.

---

## 4. Types

### 4.1 Actor Reference Types
```silica
actor_ref call accepts M end
actor_ref cast accepts M end
dangerous_actor_ref cast accepts M end
```

The mode is part of the type:
- `actor_ref call accepts M end` authorizes `call()` only.
- `actor_ref cast accepts M end` authorizes `cast()` only.
- `dangerous_actor_ref cast accepts M end` authorizes `cast()` only, to an FFI worker actor installed by `spawn_dangerous(...)` or `spawn_dangerous_registered(...)`.

There is intentionally no `dangerous_actor_ref call accepts M end`. FFI worker actors remain cast-only under the FFI wrapper security model.

### 4.2 A Reference Narrows
A reference may be given a smaller set than the actor accepts. A holder that should only send `:balance` gets `actor_ref call accepts {:balance} end`. The set of a reference is always covered by the actor's behaviour (§5.2). (Whether a reference with a larger set may be passed where one with a smaller set is expected is an open detail, §8.)

### 4.3 Legacy References
Today's `actor_ref` has no set. How it is treated while existing code is converted is an open detail (§8).

### 4.3a Supervisor References
A supervisor only manages its children; it never sends data to them. `call_supervisor(sup, m)` is an ordinary call whose premise is `m ∈ ⟦supervisor⟧`. The `:get_child` reply returns the child as `actor_ref cast accepts ∅ end`. The mode is written as for any reference and grants nothing, because `∅` holds no message. The reference names the child: it can be compared, monitored, or passed to `:terminate_actor`, whose `actor_ref` takes any accepted set, including `∅`. Every send through it fails, because `m ∈ ∅` is false for every `m`. A sender reaches a child only by a registered name or a reference handed out from a spawn rule. See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 3.

### 4.4 Self
Inside an actor, `self()` is a reference whose mode comes from the current actor's behaviour. A send made directly through `self()` is checked against the behaviour's **private set** `⟦b⟧ₛ`: the public set `⟦b⟧` plus the messages the actor sends only to itself (a behaviour with no private set has `⟦b⟧ₛ = ⟦b⟧`). References created by `spawn` carry only `⟦b⟧`, so no client can send an internal message. `self()` is often passed to others as a reply address; when it is passed in a message or stored, the value has the type `accepts ⟦b⟧` (the public set), so the private set never leaves the actor. An actor's own reference may carry more capability than the references it hands out, as in Gordon's actor capabilities. See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 4.1. `self()` inside an FFI worker behavior is not a path for fabricating ordinary authority over that worker; FFI workers expose dangerous cast capabilities through `spawn_dangerous(...)` or `spawn_dangerous_registered(...)`.

---

## 5. Spawn

### 5.1 Typed Spawn
The type of a spawn expression carries the mode and the set:

```silica
spawn call accepts M end (initial_state, behavior_fn) -> actor_ref call accepts M end
spawn cast accepts M end (initial_state, behavior_fn) -> actor_ref cast accepts M end
spawn_dangerous cast accepts M end (initial_state, behavior_fn) -> dangerous_actor_ref cast accepts M end
spawn_dangerous_registered cast accepts M end (initial_state, behavior_fn, name: atom) -> dangerous_actor_ref cast accepts M end
```

(Whether the set is written at the spawn or inferred from the behaviour is an open detail, §8.)

### 5.2 Spawn Typing Rule
If the result type is `actor_ref X accepts M end` or `dangerous_actor_ref cast accepts M end`, the compiler verifies that:
- the behavior's return convention matches the reference mode (`:reply` for `call`, `:no_reply` for `cast`), and
- the behavior covers `M`.

For `dangerous_actor_ref cast accepts M end`, the compiler also enforces the FFI wrapper placement rules: the behavior must be a cast-only FFI worker behavior passed directly to `spawn_dangerous(...)` or `spawn_dangerous_registered(...)`, and any `external_danger` sequence must occur directly inside that behavior.

The set is fixed at spawn. Later behaviour changes may not remove a label from a set that an outstanding reference carries.

---

## 6. Sending Through Typed References

```silica
call(actor: actor_ref call accepts M end, message: ActorMessage) -> Reply proc[concurrency]
cast(actor: actor_ref cast accepts M end, message: ActorMessage) -> unit proc[concurrency]
cast(actor: dangerous_actor_ref cast accepts M end, message: ActorMessage) -> unit proc[concurrency]
```

The send is accepted when the label of the message is in `M`. The reference is not changed by the send.

- `call()` is never valid for `actor_ref cast accepts M end` or `dangerous_actor_ref cast accepts M end`.
- `cast()` is never valid for `actor_ref call accepts M end`.
- A label that is not in `M` is rejected at compile time (E3500).
- Replies are not governed by the set. When a `call()` returns, the reply type is the actor's declared reply type.

Example:

```silica
sequence proc[concurrency]
    bank: actor_ref call accepts ({:deposit} × int64) ∪ {:balance} end <- open_account(100)
    r: atom <- call(bank, (:deposit, 50) impl ActorMessage {})   // accepted: :deposit is in the set
    s: atom <- call(bank, (:withdraw, 20) impl ActorMessage {})  // compile error: :withdraw is not in the set
produces
    pure ()
end
```

---

## 7. Mode, Dangerous References and FFI Workers

### 7.1 Mode Consistency
A call-only behaviour is reached only through `actor_ref call accepts M end`, and a cast-only behaviour only through `actor_ref cast accepts M end` or `dangerous_actor_ref cast accepts M end`. A behaviour has one convention. Mixed-mode actors are not permitted. The mode check and the accepted-set check are separate, and both are static. The runtime check that exists today stays as the fallback where the mode is unknown at compile time.

### 7.2 Dangerous Actor Capabilities
FFI worker actors use the same set discipline with a narrower reference family:

```silica
dangerous_actor_ref cast accepts M end
```

This reference means:
- the handle refers to an FFI worker actor in the dangerous actor family
- only `cast()` may be used through the reference
- the message must have a label in `M`
- the reference does not authorize direct foreign calls by the holder

The authority to execute foreign code stays confined to the FFI worker behavior installed by `spawn_dangerous(...)` or `spawn_dangerous_registered(...)`. The typed reference controls message authority to that worker. It does not move `external_danger` authority to the sender.

The ordinary and dangerous boundary stays explicit:
- `actor_ref cast accepts M end` is not coercible to `dangerous_actor_ref cast accepts M end`
- `dangerous_actor_ref cast accepts M end` is not coercible to `actor_ref cast accepts M end`
- ordinary actor registries return ordinary references
- dangerous actor registries return dangerous cast references
- dangerous registry names keep the spelling and lookup restrictions of the FFI wrapper specification

### 7.3 Request and Reply With FFI Workers
There is no `dangerous_actor_ref call`. Request and reply FFI work is modelled by a cast message that carries an ordinary reply reference with a typed field:

```silica
{
    command: :add,
    lhs: int64,
    rhs: int64,
    reply_to: actor_ref cast accepts {:ffi_result} end
}
```

The client holds a dangerous cast reference to the FFI worker. The worker holds an ordinary cast reference back to the result sink. A send through `reply_to` is checked in the same way as any other.

---

## 8. Open Details

These are not decided:

- The exact syntax of `accepts`, and where it sits in a type and in a spawn expression. The spelling in this document is illustrative.
- How a message type is written in an accepted set (a label only, or a label with a type), and how a bare-atom message is named.
- ~~How a legacy untyped `actor_ref` is treated while existing code is converted.~~ Decided by Lee on 2026-12-27: for an old untyped reference `a`, `⟦a⟧` is unknown. No rule can prove `m ∈ ⟦a⟧`, so every site rule through it fails. Such sites are allowed only behind the conversion switch. There is no universe set and no `:dynamic` escape.
- Whether a reference with a larger set may be passed where one with a smaller set is expected (subset rule).
- Whether the set is written at the spawn or inferred from the behaviour.
- ~~The accepted sets of the standard-library carriers and supervisors, which the language declares once.~~ Decided by Lee on 2026-12-27: one `≜` definition per kind, with `∪` for additions; see [formal_verification_actor_rules.md](formal_verification_actor_rules.md) section 4.5.
- ~~Where a registered name records its accepted set.~~ Decided by Lee on 2026-12-27: registered names are one application-wide set `ℛ`, and each member has one application-wide definition `⟦:n⟧ ≜ …`; see [formal_verification_actor_rules.md](formal_verification_actor_rules.md) section 4.6.

---

## 9. Static Errors

Proposed range **E35xx**, not allocated:

- **E3500 — MessageNotAccepted.** The label of a sent message is not in the accepted set of the reference.
- **E3503 — IncompatibleSpawn.** A spawned behaviour does not cover the declared accepted set.
- **E3504 — IncompatibleMode.** A reference is declared or used inconsistently with `call()` or `cast()`.
- **E3505 — LabelIndeterminate.** The compiler cannot determine a unique label for the sent message.
- **E3506 — DangerousCapabilityMode.** The program declares, constructs or uses `dangerous_actor_ref call accepts M end`.

---

## 10. Implementation Requirements

Required components:
- parsing the three reference type forms and the typed spawn forms
- following a reference, with its mode and set, through bindings, parameters, results, fields, list elements, actor state and message fields (as E2237 and E2238 do today)
- the label check at every `call` and `cast`
- the covering check at every spawn
- mode consistency
- the boundary between ordinary and dangerous references
- the accepted set available as a type fact to the formal-verification rules

## 11. Design Constraints for Silica

- **No generics.** The types are explicit and concrete.
- **Explicit types.** The accepted set is written, not inferred, unless the open detail in §8 settles otherwise.
- **LLM-friendly syntax.** The surface is keyword-based (`accepts`, `end`).

## 12. Conformance

An implementation conforms to this specification if it:
- uses explicit mode- and set-typed reference forms
- gives every spawn a set that the behaviour covers
- rejects a send whose label is not in the set of the reference
- enforces mode consistency with the existing `call()` and `cast()` rules
- rejects `dangerous_actor_ref call accepts M end` and every coercion between ordinary and dangerous references
- does not model or govern reply messages
- makes the accepted set available to the formal-verification rules

## 13. Design Decisions

### 13.1 Unordered Sets
**Decision.** A reference carries a set of messages, with no order. Order of messages, state of a reference, consumption, splitting and the exhausted state are not part of this extension.

**Rationale.** A set is a plain type fact. It needs no flow-sensitive tracking, and a copy of a reference needs no special rule.

### 13.2 Fixed at Spawn
**Decision.** The accepted set of a reference is fixed at spawn.

**Rationale.** The covering check is then made once, at the spawn, and every send is checked against a type that does not change.

### 13.3 Reference Copyability
**Decision.** References are freely copyable. A copy has the same type.

### 13.4 Reply Types
**Decision.** Replies are not governed by the set. The reply type is the actor's declared reply type.

### 13.5 Mode in the Reference Type
**Decision.** The type includes the mode directly: `actor_ref call …`, `actor_ref cast …`, `dangerous_actor_ref cast …`.

**Rationale.** Silica already requires every behavior to be call-only or cast-only. Putting that on the reference makes the behavior-side rule an explicit capability held by callers.

### 13.6 Dangerous References
**Decision.** Dangerous references exist only as `dangerous_actor_ref cast accepts M end`.

**Rationale.** FFI worker actors are cast-mediated. A dangerous call capability would blur the FFI security model and encourage request and reply FFI flows that bypass explicit reply actors.

## 14. References

1. Gordon, Colin S. *Actor Capabilities for Message Ordering*.
