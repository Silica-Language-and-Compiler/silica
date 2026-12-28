# How to write Silica code with proofs (draft)

This guide shows how to write Silica with proof metadata: the inference rules that say what a function or an actor must do. Rules are logic: they state facts about the code, and nothing is generated from them. The compiler proves that the code meets the rules, on every compile.

Every Silica compiler does this: the Mac (Apple Silicon), Linux x86-64 and Linux AArch64 compilers, and the ESP32-S3 and NUCLEO-L476RG board compilers. A rule proved for one target is proved for all of them, because the proof is made before any code is generated.

The notation is a draft, but its main points are decided: a rule is written between `rule` and `end`, directly before the function, behaviour or message it describes; every function has a rule, including every function literal (lambda); a recursive function states a termination measure; and there is no way to assume a rule without proving it. Details that are still open are marked as such. The examples show the intended shape.

Rules for actors are planned after Stage 5b of the plan: role rules with an accepted set of messages, typed references, a rule for every site that delivers a message, and a rule for every spawn. They are described in [formal_verification_actor_rules.md](formal_verification_actor_rules.md). Their syntax is not final, so Examples 2 and 3 below show the behaviour and message rules as designed so far, and the guide has no site-rule or spawn-rule examples yet. A site rule or spawn rule sits inside the rule of the function that contains the site, after its conclusions, written as a bare `rule` … `end` with no key. The checker matches it to its site by the term its conclusion states.

## Who writes what

1. **The engineer oversees the rules; the LLM drafts them.** The engineer says what the code must guarantee and may write any rule. The LLM drafts the rest, typically the rules for helper functions, and the engineer reviews them. The engineer usually writes the rules for computation that matters. The rules are the contract. This is oversight, not a strict separation: the compiler treats every rule alike, and there is still one rule per function.
2. **The LLM writes the code.** The premises tell it what it may assume about the inputs. The conclusion tells it what the result must satisfy.
3. **The compiler proves the code meets the rules.** If a premise is not met at a call, or the code does not establish the conclusion, the compile fails. The error names the rule and the premise or conclusion that failed, so the LLM can fix the code, or the engineer can review and fix the rule.

Nobody types the Unicode symbols by hand. The LLM writes them, so the rules use the same notation as the formal-verification specification.

## Reading a rule

```
rule
  Γ ⊢ premise₁    Γ ⊢ premise₂    ...
─────────────────────────────── rule_name
  Γ ⊢ conclusion
end
```

- **Premises** (above the line) are what must hold before the code runs. A caller must establish them, and the code may rely on them.
- **The conclusion** (below the line) is what holds afterwards. The code must establish it, and a caller may rely on it.
- **`Γ ⊢ e : T`** reads "in the current context Γ, `e` has type `T`". **`Γ ⊢ P`** reads "in Γ, the proposition `P` holds".
- **The rule name** after the line ties the rule to the function, behaviour or message it describes. The rule sits **directly before** that declaration, never after it.
- **Every judgment, above and below the line, begins with `Γ ⊢`**, except the definition of an accepted set, which is the first line inside the rule and begins with `⟦name⟧ ≜`. A rule may extend the context, as in `Γ, x < 0 ⊢ ⊥`.
- **Every function has a rule**, including a function literal. A recursive function also states a termination measure (see Example 6), so the proof says the function returns as well as what it returns.

## Symbols

This is every symbol a rule may use. `rec` and `[x ↦ e]` are not part of the set: they belong to the compiler's own specification, not to the rules of a program. Each symbol's example is a single line that could appear above or below a rule line.

Typing the symbols: editor input methods for VS Code, Emacs and Vim are in `proof_symbol_input/` (the README has loading instructions for macOS, Windows and Linux). Type a backslash abbreviation such as `\vdash` to get `⊢`.

- [README with the abbreviation table and loading instructions](../../proof_symbol_input/README.md)
- [VS Code snippets](../../proof_symbol_input/vscode/silica-proof-symbols.code-snippets)
- [Emacs input method](../../proof_symbol_input/emacs/silica-proof-input.el)
- [Vim and Neovim mappings](../../proof_symbol_input/vim/silica_proof_symbols.vim)

Silica is functional: there are no objects, methods or mutable fields. A rule talks about values, pure function results, records, tuples, lists, atoms, regions and actors, using Silica's own terms. A behaviour is a function from a message and the old state to a reply and the new state, so the rules for actors are rules about that function.

### Rule structure

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `rule` … `end` | Opens and closes a rule. The only ASCII words in a rule; the rule goes directly before the function it describes | `rule` … `end` | ASCII | ASCII |
| `─────` (rule line) | Separates premises (above) from the conclusion (below) | `Γ ⊢ n : int64` above the line, `Γ ⊢ double(n) : int64` below it | `\rule` | AltGr/Option+H |
| `name` after the line | The rule's name: the function or behaviour it describes | `───── double` | ASCII | ASCII |
| (space between premises) | "and": every premise must hold | `Γ ⊢ a : int64    Γ ⊢ b : int64` | ASCII | ASCII |
| `Γ` | The context: the bindings and facts known at this point. Every judgment starts with it | `Γ ⊢ x : int64` | `\Gamma` | AltGr/Option+G |
| `⊢` | "proves": what is on the right holds in the context on the left | `Γ ⊢ x ≥ 0` | `\vdash` | AltGr/Option+Backslash |
| `:` | "has type", with the type written in Silica syntax | `Γ ⊢ xs : List[int64, mem(normal)]` | ASCII | ASCII |
| `,` (in Γ) | Extends the context with one more binding or fact | `Γ, x : int64 ⊢ x + 1 : int64` | ASCII | ASCII |
| `₁ ₂ … ₙ` | Subscripts number similar items | `Γ ⊢ e₁ : T₁    Γ ⊢ e₂ : T₂` | `\_1` `\_2` `\_n` | AltGr/Option+1, 2, 3 |
| `ₛ` | Subscript s on an accepted set: the private set `⟦b⟧ₛ` (see below) | `⟦store⟧ₛ ≜ ⟦store⟧ ∪ {:drain}` | `\_s` | Editor input only |

### Named definitions

A name for a predicate or a constant is a module-level `≜` definition written outside any rule:

```
positive(n) ≜ n > 0
max_balance ≜ 1000000
sorted(xs) ≜ ∀ i ∈ [0, length(xs) − 1) . list_at(xs, i) ≤ list_at(xs, i + 1)
```

It is pure logic with no code and no run-time cost. Every rule of the module may use it, and importing modules see it through the `.iface`. It is not a rule. A definition may not be recursive: recursion needs a function with a termination measure, or a lemma. It uses the same `≜` as the accepted set of a role rule.

### Registered names

An application defines its registered actor names once, as a set, and each name's accepted set once:

```
ℛ ≜ { :account, :ledger }
⟦:account⟧ ≜ ({:deposit} × int64) ∪ ({:withdraw} × int64) ∪ {:balance}
```

Both are application-wide and may be written in any module, exactly once. They are pure logic like the named definitions above. A name defined twice, a member of `ℛ` with no `⟦:n⟧`, a `⟦:n⟧` for a name not in `ℛ`, and a spawn or send by a name not in `ℛ` are compile errors. A behaviour whose actor sends itself internal messages defines a private set on the second line of its rule: `⟦store⟧ₛ ≜ ⟦store⟧ ∪ {:drain} ∪ {:step}`. References from `spawn` carry only `⟦store⟧`, so no client can send `:drain`. A send through `self()` owes `m ∈ ⟦store⟧ₛ`, and the cover check runs over `⟦store⟧ₛ`. A `self()` passed to another actor as a reply address has the public type. With no `ₛ` line, `⟦b⟧ₛ = ⟦b⟧`.

A supervisor never sends data to its children, and `:get_child` gives a reference that accepts nothing (`actor_ref cast accepts ∅ end`): it names the child but cannot send to it. To send to a child, register it by name (`ℛ`, `⟦:n⟧`) or use the reference from a spawn rule.

The one registered spawn has a nested rule, matched by its conclusion `ν a . a : actor_ref … accepts ⟦:account⟧ end`, with the premise `⟦:account⟧ ⊆ ⟦account⟧`. A send by name has the premise `m ∈ ⟦:account⟧`, for example `(:deposit, n) ∈ ⟦:account⟧`. The accepted set holds the messages themselves: a message with a payload is a tuple, so its set is a product (`{:deposit} × int64`), and a bare atom is a one-element set (`{:balance}`). See [formal_verification_actor_rules.md](formal_verification_actor_rules.md), section 4.6.

### Comparison

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `=` | Equal. With a tuple or sum pattern on one side it also names the parts, as Silica's case patterns do | `Γ ⊢ counter(msg, s) = (:no_reply, t)` | ASCII | ASCII |
| `≠` | Not equal | `Γ ⊢ divisor ≠ 0` | `\ne` | AltGr/Option+Slash |
| `<` | Less than | `Γ ⊢ i < length(xs)` | ASCII | ASCII |
| `≤` | Less than or equal; may be chained | `Γ ⊢ lo ≤ clamp(x, lo, hi) ≤ hi` | `\le` | AltGr/Option+Comma |
| `>` | Greater than | `Γ ⊢ timeout_ms > 0` | ASCII | ASCII |
| `≥` | Greater than or equal | `Γ ⊢ abs(x) ≥ 0` | `\ge` | AltGr/Option+Period |

### Arithmetic

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `+` | Addition | `Γ ⊢ t.count = s.count + 1` | ASCII | ASCII |
| `−` | Subtraction | `Γ ⊢ length(xs.tail) = length(xs) − 1` | `\minus` | AltGr/Option+Minus |
| `·` | Multiplication by a constant (linear arithmetic only) | `Γ ⊢ double(n) = 2 · n` | `\cdot` | AltGr/Option+8 |

### Integers and failure

A type name denotes its range as a set of integers: `int64 = [−2⁶³, 2⁶³)`, `uint8 = [0, 256)`. So "does not overflow" is `a + b ∈ int64` and "overflows" is `a + b ∉ int64`. A rule never writes a literal such as 9223372036854775807. For every integer type `T`, `x : T` implies `x ∈ T`: this is a built-in fact the prover always has, so a rule never states it. `e ∈ T` on an exact expression, such as `a + b ∈ int64`, is only a range claim and has no typing meaning. The converse does not hold as typing.

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `↑` | Undefined (Kleene): the term has no value, and the actor ends without a new state | `Γ ⊢ b = 0 ⇒ div(a, b)↑` | `\uparrow` | AltGr/Option+K |
| `↓` | Defined (Kleene): the term has a value | `Γ ⊢ account(msg, s)↓` | `\downarrow` | AltGr/Option+J |
| `≡` and `(mod m)` | Congruence: the two sides differ by a multiple of `m`. Used to state a wrapping result | `Γ ⊢ t.n ∈ int64 ∧ t.n ≡ s.n + k (mod 2⁶⁴)` | `\equiv` | AltGr/Option+C |
| `min`, `max` | Smaller or larger of two integers; `min T` and `max T` are the ends of a type's range | `Γ ⊢ t.n = min(s.n + k, max int64)` | words | ASCII |
| `≜` | Is defined as. Introduces a name; the first line inside a role rule, with no `Γ ⊢` | `⟦account⟧ ≜ ({:deposit} × int64) ∪ {:balance}` | `\triangleq` | AltGr/Option+D |

`↑` and `↓` are not `⊥` ("false"). A rule gives no reason for `↑`: the arm's guard says why. Every arm of a role rule states `↑` or `↓` for the behaviour term. There is no strictness convention: a reply or a state does not imply `↓`, and an arm with neither is a compile error. The Silica builtins `saturating_*_T` and `down_on_overflow_*_T` appear in code, not in rules.

### Logic

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∧` | And, inside one proposition | `Γ ⊢ 0 ≤ i ∧ i < length(xs)` | `\and` | AltGr/Option+A |
| `∨` | Or | `Γ ⊢ r = :ok ∨ r = :timeout` | `\or` | AltGr/Option+O |
| `¬` | Not | `Γ ⊢ ¬ (r = :refused)` | `\neg` | AltGr/Option+Shift+1 |
| `⇒` | Implies | `Γ ⊢ x ≥ 0 ⇒ abs(x) = x` | `\Rightarrow` | AltGr/Option+Equals |
| `⇔` | If and only if | `Γ ⊢ ok(r) = true ⇔ r = :ok` | `\Leftrightarrow` | AltGr/Option+Shift+Equals |
| `⊤` | True: always holds | `Γ ⊢ ⊤` (a rule with no real premise) | `\top` | AltGr/Option+T |
| `⊥` | False: never holds | `Γ, x < 0, x ≥ 0 ⊢ ⊥` (the case cannot happen) | `\bot` | AltGr/Option+Shift+T |

`⊤` and `⊥` are propositions. `true` and `false` are values, and a rule compares them with `= true` or `= false`. A boolean term does not stand as a proposition by itself: write `Γ ⊢ ok(r) = true`, not `Γ ⊢ ok(r)`.

### Quantifiers

Only bounded forms are allowed, over an integer range or the elements of a list, so the compiler can decide them. `ν` is a creation binder, not a quantifier. It is used in spawn rules and in call site rules (for the private reply channel), and is listed here because it has the same `symbol variable . body` form.

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∀` | For every | `Γ ⊢ ∀ i ∈ [0, length(xs)) . list_at(xs, i) ≥ 0` | `\forall` | AltGr/Option+Shift+A |
| `∃` | There is at least one | `Γ ⊢ ∃ i ∈ [0, length(xs)) . list_at(xs, i) = key` | `\exists` | AltGr/Option+X |
| `ν` | A new, fresh reference: create. Used in spawn rules | `Γ ⊢ ν a . a : actor_ref call accepts ({:deposit} × int64) ∪ {:balance} end` | `\nu` | Greek input or `\nu` |
| `⟨ ⟩` | `a⟨m⟩`: message `m` is delivered to `a`. Used in site rules | `Γ ⊢ a⟨(:deposit, 50)⟩` | `\langle \rangle` | Unicode input or the editor name |
| `x(y)` | Input: receive `y` on channel `x`; it binds `y`. Used for the reply of a call, with a fresh reply channel `ρ` from `ν ρ .` | `Γ ⊢ ν ρ . a⟨:balance, ρ⟩ ∧ ρ(r) ∧ r ≥ 0` | ASCII | ASCII |
| `□` | Always, with a time-window subscript: `□<d φ` means `φ` holds at every time before `d`, where `d` is a duration with its SI unit (`500ms`, `s`, `µs`). Used in `send_after` site rules | `Γ ⊢ □<500ms ¬ self⟨:tick⟩` | `\Box` | AltGr/Option+B |
| `.` (after a quantifier) | Separates the quantifier's variable from its body. A `.` followed by a field name is Silica field access | `∀ y ∈ ys . y > 0` | ASCII | ASCII |

Over a list, `list_at` and `∀ y ∈ xs` are accepted today only for a list whose length is known (a list literal); over any list they come with the sequence layer of the prover.

### Membership and ranges

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∈` | Is an element of a list, range or atom set | `Γ ⊢ key ∈ xs` | `\in` | AltGr/Option+9 |
| `∅` | The empty set. Non-empty is written `S ≠ ∅`, so there is no separate symbol. Lists are not sets: use `length(xs) = 0` or `xs = []` | `Γ ⊢ ⟦a⟧ ≠ ∅`, `Γ ⊢ [a, b) = ∅` when `a ≥ b` | `\emptyset` | Unicode input or the editor name |
| `⊆` | Is a subset of | `Γ ⊢ (({:deposit} × int64) ∪ {:balance}) ⊆ ⟦account⟧` | `\subseteq` | Unicode input or the editor name |
| `∪` | Union of two sets | `⟦store⟧ ≜ ⟦carrier⟧ ∪ {:sync}` | `\cup` | AltGr/Option+Shift+S |
| `×` | Cartesian product of two sets. `{:deposit} × int64` is the set of the tuples `(:deposit, n)`; a bare atom is a one-element set | `⟦account⟧ ≜ ({:deposit} × int64) ∪ {:balance}` | `\times` | AltGr/Option+M |
| `ℛ` | The set of registered names (application-wide) | `ℛ ≜ { :account, :ledger }` | `\scrR` | AltGr/Option+R |
| `⟦ ⟧` | `⟦a⟧`: the accepted set of the reference or behaviour `a`: the messages themselves. Used in actor rules | `Γ ⊢ (:deposit, n) ∈ ⟦a⟧` | `\llbracket \rrbracket` | Unicode input or the editor name |
| `∉` | Is not an element of | `Γ ⊢ key ∉ xs.tail` | `\notin` | AltGr/Option+Shift+9 |
| `[a, b]` | Integer range including both ends | `Γ ⊢ n ∈ [1, 10]` | ASCII | ASCII |
| `[a, b)` | Integer range including a, excluding b | `Γ ⊢ i ∈ [0, length(xs))` | ASCII | ASCII |
| `{ … }` | A set of atoms | `Γ ⊢ msg ∈ { :start, :stop }` | ASCII | ASCII |

### Termination

| Symbol | Meaning | Example |
|---|---|---|
| `decreases` | The termination measure of a recursive function: an integer that is `≥ 0` on entry and smaller at every recursive call (spelling provisional) | `Γ ⊢ decreases n` |

## Silica terms inside a rule

These are not new symbols. They are Silica expressions, and a rule may use them only where they are pure.

- **Values:** literals, atoms (`:ok`), bindings and parameters by name.
- **Records:** field access, as in Silica: `s.count`.
- **Tuples and sums:** named through a pattern with `=`, never by position: `Γ ⊢ r = (:some, v)`, `Γ ⊢ r = :none`.
- **Lists:** `length(xs)`, `list_at(xs, i)`, `xs.head`, `xs.tail`. A Silica list is never nil: it is empty when `length(xs) = 0` (the `[]` pattern in code) and not empty when `length(xs) > 0`. When `length(xs) > 0`, `length(xs.tail) = length(xs) − 1`.
- **Function calls:** any function, because functions in Silica have no effects (effects belong to `sequence proc[...]` blocks). A call gives its rule's conclusion; every function has a rule. A rule may not call a builtin that needs an effect, such as `monotonic_time` or `cast`. A pure function with a rule can also be used inside other rules as a call. Named predicates and constants are `≜` definitions instead (see "Named definitions").
- **Regions and references:** types are written as in Silica, `region(L, normal)`, `ref(L, normal, T)`, `ref?(L, normal, T)`, `buf(L, normal, T, n)`. A rule reads through a reference with `read_ref(c)` and a buffer's size with `buffer_length(b)`. Lifetimes stay the compiler's job: a rule does not restate them.
- **Actors:** `actor_ref` is a type like any other. A message that is an atom is accepted as an atom set: `Γ ⊢ msg ∈ { :increment, :reset }`. A message tuple has its own rule, bound to the message type (Example 3).


## Example 1: a function

The engineer's request is: "clamp a value into a range; the range must be valid, and the result must be inside it."

**Step 1. Write the rule (engineer and LLM):**

```
rule
  Γ ⊢ lo : int64    Γ ⊢ hi : int64    Γ ⊢ lo ≤ hi
─────────────────────────────────────────────────── clamp
  Γ ⊢ clamp(x, lo, hi) : int64
  Γ ⊢ lo ≤ clamp(x, lo, hi) ≤ hi
end
```

The type judgments for the parameters are optional; the compiler checks them against the signature.

**Step 2. Write the code (LLM).** The rule sits directly before the function:

```
fn clamp(x: int64, lo: int64, hi: int64) -> int64 {
    case x < lo of {
        true -> lo;
        false -> case x > hi of {
            true -> hi;
            false -> x
        }
    }
}
```

**Step 3. Compile.** The compiler proves the conclusion for each arm:

- The `lo` arm: `lo ≤ lo`, and `lo ≤ hi` holds by the premise.
- The `hi` arm: `hi ≤ hi`, and `lo ≤ hi` holds by the premise.
- The `x` arm: `x < lo` and `x > hi` are both false, so `lo ≤ x ≤ hi`.

There is no arithmetic here, so there is nothing to check for overflow. The function does not recurse, so it needs no termination measure.

**At a call site:**

```
y: int64 <- clamp(reading, 0, 100);     // proved: 0 ≤ 100
z: int64 <- clamp(reading, max, min);   // compile error unless max ≤ min is proved
```

The error for the second call names rule `clamp`, its third premise `lo ≤ hi`, and the values the compiler could not relate.

## Example 2: an actor's behaviour

The engineer's request is: "a counter actor whose count never goes below zero or above its limit."

A behaviour is a function from a message and the old state to a reply and the new state. The rule says: if the old state is in range, the new state is in range. The pattern on the right of `=` names the new state `t`. The messages here are atoms, so the rule states the accepted atoms as a premise.

**The rule (engineer and LLM):**

```
rule
  Γ ⊢ msg ∈ { :increment, :reset }    Γ ⊢ s : { count: int64, limit: int64 }    Γ ⊢ 0 ≤ s.count ≤ s.limit
────────────────────────────────────────────────────────────────────────────────────────────────────────── counter
  Γ ⊢ counter(msg, s) = (:no_reply, t)    Γ ⊢ 0 ≤ t.count ≤ t.limit    Γ ⊢ t.limit = s.limit
end
```

**The code (LLM):**

```
fn counter(msg: atom, s: { count: int64, limit: int64 }) -> (:no_reply, { count: int64, limit: int64 }) {
    case msg of {
        :increment -> case s.count < s.limit of {
            true -> (:no_reply, { count: s.count + 1, limit: s.limit });
            false -> (:no_reply, s)
        };
        _: atom -> (:no_reply, { count: 0, limit: s.limit })
    }
}
```

**What the compiler checks:**

- Each arm of `counter` gives a `t` that keeps `0 ≤ t.count ≤ t.limit` and the same `limit`.
- `s.count + 1` cannot overflow: the test `s.count < s.limit` puts it at most at `s.limit`, which is an `int64`.
- The state passed to `spawn` meets the premise `0 ≤ s.count ≤ s.limit`. A `spawn` with `{ count: 5, limit: 3 }` fails to compile.
- The invariant holds at every dispatch boundary: at spawn, between dispatches and after a restart. The compiler claims nothing inside one dispatch.

An `:increment` arm that adds 1 without the `s.count < s.limit` test fails to compile. The error names rule `counter` and the conclusion `t.count ≤ t.limit`.

## Example 3: actors passing messages

The engineer's request is: "a bank-balance actor. A withdrawal is answered `:ok` or `:refused`, and the balance never goes negative. A client may only withdraw a positive amount."

Messages are tuples whose first element is an atom, marked as messages with `impl ActorMessage`. A call-only behaviour returns `(:reply, Reply, State)`. Two rules cover the exchange. The **message rule** is the receiver's premise on the message: it says what any sender must establish. In the design for actors, it is discharged at each site that delivers the message (every `cast`, `call` and `send_after`), by that site's own rule. The **behaviour rule** covers the state and the reply: `ρ` names the reply channel that came with the message, `t` names the new state, and each arm states its reply as `ρ⟨…⟩`. The behaviour may assume the message rule of the message it accepts. (How a message type is named for its rule is an open detail; the tag atom is used here.)

**The rules:**

```
rule
  Γ ⊢ msg = (:withdraw, amount)
──────────────────────────────── withdraw
  Γ ⊢ amount > 0
end

rule
  Γ ⊢ msg = (:withdraw, amount)    Γ ⊢ s : { balance: int64 }    Γ ⊢ s.balance ≥ 0
─────────────────────────────────────────────────────────────────────────────────── account
  Γ ⊢ t.balance ≥ 0
  Γ ⊢ amount ≤ s.balance ⇒ account(msg, s)↓ ∧ ρ⟨:ok⟩ ∧ t.balance = s.balance − amount
  Γ ⊢ amount > s.balance ⇒ account(msg, s)↓ ∧ ρ⟨:refused⟩ ∧ t.balance = s.balance
end
```

**The code.** Each rule sits directly before the declaration it describes:

```
rule … withdraw … end
impl (:withdraw, int64);

rule … account … end
fn account(msg: (:withdraw, int64), s: { balance: int64 }) -> (:reply, atom, { balance: int64 }) {
    case msg of {
        (:withdraw, amount: int64) -> case amount <= s.balance of {
            true -> (:reply, :ok, { balance: s.balance - amount });
            false -> (:reply, :refused, s)
        }
    }
}
```

`s.balance - amount` cannot overflow: `amount > 0` comes from the message rule, and `amount ≤ s.balance` from the test.

**At the sender:**

```
r: atom <- call(bank, (:withdraw, 50) impl ActorMessage {});    // proved: 50 > 0
r: atom <- call(bank, (:withdraw, n) impl ActorMessage {});     // compile error unless n > 0 is proved here
```

After the first `call`, the sender may rely on `r ∈ { :ok, :refused }`: a `case r of` with only those two arms needs no catch-all.

## Example 4: a supervisor

The engineer's request is: "a supervisor that restarts only the failed child, allows at most 3 restarts in 10 seconds, and supervises the account actor of Example 3 starting with a non-negative balance."

A supervisor module uses the `Supervisor` trait. Its `init` returns the flags and the child list. The rule states what the flags and every child must satisfy. The compiler then knows each restart starts the child in a state that meets the child's own rule.

**The rule:**

```
rule
  Γ ⊢ st : { opening_balance: int64 }    Γ ⊢ st.opening_balance ≥ 0
─────────────────────────────────────────────────────────────────── bank_supervisor
  Γ ⊢ init(st) = (flags, children)
  Γ ⊢ flags.strategy = :one_for_one    Γ ⊢ flags.allowed_restart_count ≤ 3    Γ ⊢ flags.restarts_time_frame = 10
  Γ ⊢ ∀ c ∈ children . c.restart ∈ { :permanent, :transient } ∧ c.initial_state.balance ≥ 0
end
```

**The code:**

```
use Supervisor;
impl BankSupervisor for Supervisor;

rule … bank_supervisor … end
fn init(st: { opening_balance: int64 }) -> ({ strategy: :one_for_one | :one_for_all | :rest_for_one, allowed_restart_count: int64, restarts_time_frame: int64 }, List[{ id: atom, agent_type: :worker | :supervisor, initial_state: { balance: int64 }, behavior: fn(msg: (:withdraw, int64), state: { balance: int64 }) -> (:reply, atom, { balance: int64 }), restart: :permanent | :temporary | :transient, shutdown: int64, flavor: :plain | :dangerous, state_policy: state_policy }, mem(normal)]) {
    sequence proc[mem(normal)]
        flags: { strategy: :one_for_one | :one_for_all | :rest_for_one, allowed_restart_count: int64, restarts_time_frame: int64 } <- { strategy: :one_for_one, allowed_restart_count: 3, restarts_time_frame: 10 };
        account_child: { id: atom, agent_type: :worker | :supervisor, initial_state: { balance: int64 }, behavior: fn(msg: (:withdraw, int64), state: { balance: int64 }) -> (:reply, atom, { balance: int64 }), restart: :permanent | :temporary | :transient, shutdown: int64, flavor: :plain | :dangerous, state_policy: state_policy } <- { id: :account, agent_type: :worker,
                                       initial_state: { balance: st.opening_balance },
                                       behavior: account, restart: :permanent, shutdown: 100,
                                       flavor: :plain, state_policy: state_policy(:keep_state_area) };
        children: List[{ id: atom, agent_type: :worker | :supervisor, initial_state: { balance: int64 }, behavior: fn(msg: (:withdraw, int64), state: { balance: int64 }) -> (:reply, atom, { balance: int64 }), restart: :permanent | :temporary | :transient, shutdown: int64, flavor: :plain | :dangerous, state_policy: state_policy }, mem(normal)] <- [account_child]
    produces
        pure (flags, children)
    end
}
```

The record types are written out in full; there are no `supervisor_flags` or `child_spec` type names. `behavior` is the `account` function of Example 3, so the supervisor module also holds it. `flavor` and `state_policy` are fields every child record has.

**Starting it.** A failure reporter must be registered before the supervisor starts, and it needs a `region_dump_limit` function:

```
fn region_dump_limit() -> int64 {
    0
}

fn main() -> int64 {
    sequence proc[concurrency, device_io]
        rr: actor_ref <- spawn(0, rep, stack_policy(0, :keep_last_message), state_policy(:keep_state_area));
        _: atom <- register_failure_reporter(rr);
        _: supervisor_ref <- spawn_registered_supervisor(BankSupervisor, { opening_balance: 100 }, :bank_supervisor,
                                                         stack_policy(0, :keep_last_message), state_policy(:keep_state_area));
        r: atom <- call_registered(:account, (:withdraw, 30) impl ActorMessage {});
        _: boolean <- cast_exit(0);
        code: int64 <- wait_for_exit()
    produces
        pure code
    end
}
```

Here `rep` is the reporter behaviour. The working version of this example is the trial `howto_example4_bank_supervisor` with its helper module `BankSupervisor`.

**What the compiler checks:**

- The flags and every child spec meet the conclusion. The `∀` is over a list written out in the code, whose length is known; over a list built at run time it needs the sequence layer.
- Each child's `initial_state` meets the premise of the child's own behaviour rule. Here that means `balance ≥ 0` for `account`, so a restarted account always starts valid.
- A `spawn_registered_supervisor(BankSupervisor, { opening_balance: -5 }, ...)` (with the same remaining arguments as above) fails to compile: the premise `st.opening_balance ≥ 0` is not met.

## Example 5: traits

The engineer's request is: "every shape has a non-negative area, and `is_larger_than` agrees with the areas."

A rule on a `required` method is the trait's rule. Every `impl fn` of it states its own full rule, directly before it. The implementation may **not add premises** (a caller that holds only a `Shape` cannot know which `impl` it calls, so it can only establish the trait's premises), and its conclusion must **imply** the trait's. It may be stronger. A caller that knows the concrete type sees the implementation's rule; a caller that holds only the trait sees the trait's. A rule on a `provided` method is proved once, from the required method's rule, and holds for every type that implements the trait.

**The rules and code:**

```
// Shape.silica
export trait Shape;
export area/1;
export is_larger_than/2;

required {
    rule
      Γ ⊢ s : Shape
    ──────────────── area
      Γ ⊢ Shape@area(s) ≥ 0
    end
    fn area(s: Shape) -> int64;
}

provided {
    rule
      Γ ⊢ s : Shape    Γ ⊢ other : Shape
    ───────────────────────────────────────────────────────── is_larger_than
      Γ ⊢ Shape@is_larger_than(s, other) ⇔ Shape@area(s) > Shape@area(other)
    end
    fn is_larger_than(s: Shape, other: Shape) -> boolean {
        Shape@area(s) > Shape@area(other)
    }
}

rule
  Γ ⊢ r : { length: int64 }
─────────────────────────── area
  Γ ⊢ 0 ≤ area(r) ≤ 3000000
end
impl fn area(r: { length: int64 }) -> int64 {
    case r.length < 0 of {
        true -> 0;
        false -> case r.length > 1000000 of {
            true -> 3000000;
            false -> r.length * 3
        }
    }
}
```

**What the compiler checks:**

- `is_larger_than` meets its rule for every implementing type. The body is the conclusion itself, so this is proved once.
- The `impl fn area` for a strip three units wide meets its own rule, and its conclusion `0 ≤ area(r) ≤ 3000000` implies the trait's `area ≥ 0`. It adds no premise. The clamp keeps `r.length * 3` inside `int64`, so there is no overflow obligation left, and since an `impl` cannot add premises, the code has to be written so that none is needed.
- A caller that knows the type is a strip sees the bound `3000000`; a caller of `Shape@area(s)` sees only `≥ 0`.

The direct comparison `Shape@area(s) > Shape@area(other)` in `is_larger_than` currently fails to assemble: the compiler emits an unsupported-type error for a comparison of two trait-typed calls. This is a compiler defect that is being fixed, and a trial covers it (`compile_defects_trait_call_comparison_addition`).

A rectangle `r.width * r.height` multiplies two variables, which the prover does not decide yet: it is rejected as outside the logic. A later addition lets a product of two values proved `≥ 0` be `≥ 0`; until then the rule uses constants only.

## Example 6: recursion and a function literal

The engineer's request is: "count down to zero, and triple a bounded number with a function literal."

A recursive function states a termination measure in its rule: `Γ ⊢ decreases n`. The compiler proves that the measure is `≥ 0` on entry and smaller at every recursive call, so the function always returns. A function literal is a function, so it carries its own rule, directly before it. A literal that is bound to a name takes that name as its rule name (below, `triple`); an inline literal uses a label of the author's choosing, unique in the enclosing function. An error about the rule prints `enclosing_function/name`, here `scaled/triple`.

```
rule
  Γ ⊢ n ≥ 0
──────────────── countdown
  Γ ⊢ countdown(n) = 0
  Γ ⊢ decreases n
end
fn countdown(n: int64) -> int64 {
    case n <= 0 of {
        true -> 0;
        false -> countdown(n - 1)
    }
}

rule
  Γ ⊢ 0 ≤ n ≤ 1000
──────────────────── scaled
  Γ ⊢ scaled(n) = 3 · n
end
fn scaled(n: int64) -> int64 {
    triple: fn(int64) -> int64 <-
        rule
          Γ ⊢ 0 ≤ x ≤ 1000
        ──────────────────── triple
          Γ ⊢ triple(x) = 3 · x
        end
        fn(x: int64) -> int64 { x * 3 };
    triple(n)
}
```

**What the compiler checks:**

- In `countdown`, the recursive call uses the function's own rule: the premise `n − 1 ≥ 0` holds because `n > 0` on that arm, and the measure `n − 1` is smaller than `n`. `n - 1` cannot overflow for the same reason.
- A `countdown` without the `decreases` line, or one that calls `countdown(n)` again with the same `n`, fails to compile.
- In `scaled`, the call `triple(n)` owes the premise `0 ≤ n ≤ 1000`, which is a premise of `scaled`; the result is `3 · n` by the literal's rule.
- A call through a function value that the compiler cannot name (a parameter of type `fn(int64) -> int64`) needs a rule carried by that value. How a function type carries a rule is an open detail.

## What the compiler can prove

The prover is part of the compiler, so it has no external solver. It is built in layers, each decidable, and a rule that needs a layer that does not exist yet is rejected. The first layer decides:

- linear integer arithmetic over the signed and unsigned widths, with every `+`, `−` and `·` checked for overflow unless a premise rules it out;
- equality on atoms;
- list lengths, and `list_at` and `∀` over a list of known length;
- booleans;
- calls: the callee's conclusion, and equal arguments giving equal results.

Later layers add records, tuples and sums, then lists and strings as sequences (length, index, concatenation, slice, `∀` over the elements), then facts about regions and references. Lemmas (functions that return proofs, which give induction) are added with them. There is no `assume`: a lemma that is not proved is a compile error.

A rule that needs more than the layers decide is rejected as not provable, rather than accepted unchecked. When that happens, restate the rule within these limits, or split the code so that each part's rule can be proved. If a proof is too big, the compiler says so and does not guess: split the rule or the function.

## Tips for writing rules with an LLM

- **State the guarantee, not the algorithm.** `lo ≤ result ≤ hi` is a good conclusion. "Compares x with lo first" is not.
- **Make the rule a real specification.** For new code, write at least one claim that is not true of the types alone, such as a range of the result or how the new state relates to the old. A rule that only says `⊤` is rejected, whoever drafted it: this holds for helper functions too. As the prover gains layers, say more: the result against the inputs, the new state against the old.
- **Make premises the caller's job.** Anything that must be true of the inputs goes above the line, not into a run-time check. Premises that keep `+`, `−` and `·` inside their width go there too.
- **Keep one rule per function, behaviour, message or function literal.** The rule name links them, and the rule goes directly before the declaration.
- **When a compile fails, read which premise, conclusion or measure is named.** Then decide whether the code is wrong (rewrite it) or the rule is wrong (the engineer reviews and fixes it).
- **Review the rules the LLM drafts.** The compiler proves whatever rules are there, so a weak drafted rule is proved just as readily as a strong one. The engineer checks that each drafted rule says something worth proving.
