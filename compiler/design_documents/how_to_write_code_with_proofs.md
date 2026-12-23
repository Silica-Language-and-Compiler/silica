# How to write Silica code with proofs (draft)

This guide shows how to write Silica with proof metadata: the inference rules that say what a function or an actor must do. In Silica you write the rules first and the code second. The compiler then proves that the code meets the rules, on every compile.

Every Silica compiler does this: the Mac (Apple Silicon), Linux x86-64 and Linux AArch64 compilers, and the ESP32-S3 and NUCLEO-L476RG board compilers. A rule proved for one target is proved for all of them, because the proof is made before any code is generated.

The notation is still a draft. The exact symbol set and where a rule sits relative to its code are open design decisions, so the examples show the intended shape, not final syntax.

## Who writes what

1. **The engineer and their LLM write the rules.** The engineer says what the code must guarantee, and the LLM helps state it as inference rules. The rules are the contract.
2. **The LLM writes the code from the rules.** The premises tell it what it may assume about the inputs. The conclusion tells it what the result must satisfy.
3. **The compiler proves the code meets the rules.** If a premise is not met at a call, or the code does not establish the conclusion, the compile fails. The error names the rule and the premise or conclusion that failed, so the LLM can fix the code, or the engineer can fix the rule.

Nobody types the Unicode symbols by hand. The LLM writes them, so the rules use the same notation as the formal-verification specification.

## Reading a rule

```
  premise₁    premise₂    ...
─────────────────────────────── rule_name
  conclusion
```

- **Premises** (above the line) are what must hold before the code runs. A caller must establish them, and the code may rely on them.
- **The conclusion** (below the line) is what holds afterwards. The code must establish it, and a caller may rely on it.
- **`Γ ⊢ e : T`** reads "in the current context Γ, `e` has type `T`". **`Γ ⊢ P`** reads "in Γ, the proposition `P` holds".
- **The rule name** after the line ties the rule to the function, behaviour or state it describes.

## Symbols

This is every symbol a rule may use. The set is a draft, like the rest of the notation. Each symbol's example is a single line that could appear above or below a rule line.

Typing the symbols: editor input methods for VS Code, Emacs and Vim are in `proof_symbol_input/` (the README has loading instructions for macOS, Windows and Linux). Type a backslash abbreviation such as `\vdash` to get `⊢`.

- [README with the abbreviation table and loading instructions](../../proof_symbol_input/README.md)
- [VS Code snippets](../../proof_symbol_input/vscode/silica-proof-symbols.code-snippets)
- [Emacs input method](../../proof_symbol_input/emacs/silica-proof-input.el)
- [Vim and Neovim mappings](../../proof_symbol_input/vim/silica_proof_symbols.vim)

Silica is functional: there are no objects, methods or mutable fields. A rule talks about values, pure function results, records, tuples, lists, atoms, regions and actors, using Silica's own terms. A behaviour is a function from a message and the old state to a reply and the new state, so the rules for actors are rules about that function.

### Rule structure

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `─────` (rule line) | Separates premises (above) from the conclusion (below) | `Γ ⊢ n : int64` above the line, `Γ ⊢ double(n) : int64` below it | `\rule` | AltGr/Option+H |
| `name` after the line | The rule's name: the function or behaviour it describes | `───── double` | ASCII | ASCII |
| (space between premises) | "and": every premise must hold | `Γ ⊢ a : int64    Γ ⊢ b : int64` | ASCII | ASCII |
| `Γ` | The context: the bindings and facts known at this point | `Γ ⊢ x : int64` | `\Gamma` | AltGr/Option+G |
| `⊢` | "proves": what is on the right holds in the context on the left | `Γ ⊢ x ≥ 0` | `\vdash` | AltGr/Option+Backslash |
| `:` | "has type", with the type written in Silica syntax | `Γ ⊢ xs : List[int64, mem(normal)]` | ASCII | ASCII |
| `,` (in Γ) | Extends the context with one more binding or fact | `Γ, x : int64 ⊢ x + 1 : int64` | ASCII | ASCII |
| `₁ ₂ … ₙ` | Subscripts number similar items | `Γ ⊢ e₁ : T₁    Γ ⊢ e₂ : T₂` | `\_1` `\_2` `\_n` | AltGr/Option+1, 2, 3 |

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

### Logic

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∧` | And, inside one proposition | `Γ ⊢ 0 ≤ i ∧ i < length(xs)` | `\and` | AltGr/Option+A |
| `∨` | Or | `Γ ⊢ r = :ok ∨ r = :timeout` | `\or` | AltGr/Option+O |
| `¬` | Not | `Γ ⊢ ¬ xs.is_nil` | `\neg` | AltGr/Option+Shift+1 |
| `⇒` | Implies | `Γ ⊢ x ≥ 0 ⇒ abs(x) = x` | `\Rightarrow` | AltGr/Option+Equals |
| `⇔` | If and only if | `Γ ⊢ xs.is_nil ⇔ length(xs) = 0` | `\Leftrightarrow` | AltGr/Option+Shift+Equals |
| `⊤` | True: always holds | `Γ ⊢ ⊤` (a rule with no real premise) | `\top` | AltGr/Option+T |
| `⊥` | False: never holds | `Γ, x < 0, x ≥ 0 ⊢ ⊥` (the case cannot happen) | `\bot` | AltGr/Option+Shift+T |

### Quantifiers

Only bounded forms are allowed, over an integer range or the elements of a list, so the compiler can decide them.

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∀` | For every | `Γ ⊢ ∀ i ∈ [0, length(xs)) . list_at(xs, i) ≥ 0` | `\forall` | AltGr/Option+Shift+A |
| `∃` | There is at least one | `Γ ⊢ ∃ i ∈ [0, length(xs)) . list_at(xs, i) = key` | `\exists` | AltGr/Option+X |
| `.` (after a quantifier) | Separates the quantifier's variable from its body. A `.` followed by a field name is Silica field access | `∀ y ∈ ys . y > 0` | ASCII | ASCII |

### Membership and ranges

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `∈` | Is an element of a list, range or atom set | `Γ ⊢ key ∈ xs` | `\in` | AltGr/Option+9 |
| `∉` | Is not an element of | `Γ ⊢ key ∉ xs.tail` | `\notin` | AltGr/Option+Shift+9 |
| `[a, b]` | Integer range including both ends | `Γ ⊢ n ∈ [1, 10]` | ASCII | ASCII |
| `[a, b)` | Integer range including a, excluding b | `Γ ⊢ i ∈ [0, length(xs))` | ASCII | ASCII |
| `{ … }` | A set of atoms | `Γ ⊢ msg ∈ { :start, :stop }` | ASCII | ASCII |

### Recursive types and substitution

These come from the formal-verification specification, where the compiler states its own rules with them.

| Symbol | Meaning | Example | Editor | Keys (Windows/Linux AltGr, macOS Option) |
|---|---|---|---|---|
| `rec` | The enclosing recursive tuple type (Silica's `rec`) | `Γ ⊢ node : (int64, ref?(L, normal, rec), ref?(L, normal, rec))` | ASCII | ASCII |
| `[x ↦ e]` | Substitution: every `x` replaced by `e` | `T₂[rec ↦ (T₁, rec, rec)]` | `\mapsto` | AltGr/Option+Shift+Backslash |

## Silica terms inside a rule

These are not new symbols. They are Silica expressions, and a rule may use them only where they are pure.

- **Values:** literals, atoms (`:ok`), bindings and parameters by name.
- **Records:** field access, as in Silica: `s.count`.
- **Tuples and sums:** named through a pattern with `=`, never by position: `Γ ⊢ r = (:some, v)`, `Γ ⊢ r = :none`.
- **Lists:** `length(xs)`, `list_at(xs, i)`, `xs.head`, `xs.tail`, `xs.is_nil`.
- **Function calls:** any function, because functions in Silica have no effects (effects belong to `sequence proc[...]` blocks). A rule may not call a builtin that needs an effect, such as `monotonic_time` or `cast`.
- **Regions and references:** types are written as in Silica, `region(L, normal)`, `ref(L, normal, T)`, `ref?(L, normal, T)`, `buf(L, normal, T, n)`. A rule reads through a reference with `read_ref(c)` and a buffer's size with `buffer_length(b)`. Lifetimes stay the compiler's job: a rule does not restate them.
- **Actors:** `actor_ref` is a type like any other. Messages are atoms, so a behaviour's accepted messages are an atom set: `Γ ⊢ msg ∈ { :increment, :reset }`.

## Example 1: a function

The engineer's request is: "clamp a value into a range; the range must be valid, and the result must be inside it."

**Step 1. Write the rule (engineer and LLM):**

```
  Γ ⊢ lo : int64    Γ ⊢ hi : int64    Γ ⊢ lo ≤ hi
─────────────────────────────────────────────────── clamp
  Γ ⊢ clamp(x, lo, hi) : int64    lo ≤ clamp(x, lo, hi) ≤ hi
```

**Step 2. Generate the code from the rule (LLM):**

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

**At a call site:**

```
y: int64 <- clamp(reading, 0, 100);     // proved: 0 ≤ 100
z: int64 <- clamp(reading, max, min);   // compile error unless max ≤ min is proved
```

The error for the second call names rule `clamp`, its third premise `lo ≤ hi`, and the values the compiler could not relate.

## Example 2: an actor's behaviour

The engineer's request is: "a counter actor whose count never goes below zero or above its limit."

A behaviour is a function from a message and the old state to a reply and the new state. The rule says: if the old state is in range, the new state is in range. The pattern on the right of `=` names the new state `t`.

**The rule (engineer and LLM):**

```
  Γ ⊢ msg ∈ { :increment, :reset }    Γ ⊢ s : { count: int64, limit: int64 }    Γ ⊢ 0 ≤ s.count ≤ s.limit
────────────────────────────────────────────────────────────────────────────────────────────────────────── counter
  Γ ⊢ counter(msg, s) = (:no_reply, t)    Γ ⊢ 0 ≤ t.count ≤ t.limit    Γ ⊢ t.limit = s.limit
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
- The state passed to `spawn` meets the premise `0 ≤ s.count ≤ s.limit`. A `spawn` with `{ count: 5, limit: 3 }` fails to compile.
- Every `cast` or `call` to the actor sends an atom in `{ :increment, :reset }`.

An `:increment` arm that adds 1 without the `s.count < s.limit` test fails to compile. The error names rule `counter` and the conclusion `t.count ≤ t.limit`.

## Example 3: actors passing messages

The engineer's request is: "a bank-balance actor. A withdrawal is answered `:ok` or `:refused`, and the balance never goes negative. A client may only withdraw a positive amount."

Messages are tuples whose first element is an atom, marked as messages with `impl ActorMessage`. A call-only behaviour returns `(:reply, Reply, State)`. The rule covers both sides of the exchange: what a sender must send, and what the reply and the new state guarantee.

**The rule:**

```
  Γ ⊢ msg = (:withdraw, amount)    Γ ⊢ amount > 0    Γ ⊢ s : { balance: int64 }    Γ ⊢ s.balance ≥ 0
────────────────────────────────────────────────────────────────────────────────────────────────────── account
  Γ ⊢ account(msg, s) = (:reply, r, t)    Γ ⊢ r ∈ { :ok, :refused }    Γ ⊢ t.balance ≥ 0
  Γ ⊢ r = :ok ⇒ t.balance = s.balance − amount    Γ ⊢ r = :refused ⇒ t.balance = s.balance
```

**The code:**

```
impl (:withdraw, int64);

fn account(msg: (:withdraw, int64), s: { balance: int64 }) -> (:reply, atom, { balance: int64 }) {
    case msg of {
        (:withdraw, amount: int64) -> case amount <= s.balance of {
            true -> (:reply, :ok, { balance: s.balance - amount });
            false -> (:reply, :refused, s)
        }
    }
}
```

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
  Γ ⊢ st : { opening_balance: int64 }    Γ ⊢ st.opening_balance ≥ 0
─────────────────────────────────────────────────────────────────── bank_supervisor
  Γ ⊢ init(st) = (flags, children)
  Γ ⊢ flags.strategy = :one_for_one    Γ ⊢ flags.allowed_restart_count ≤ 3    Γ ⊢ flags.restarts_time_frame = 10
  Γ ⊢ ∀ c ∈ children . c.restart ∈ { :permanent, :transient } ∧ c.initial_state.balance ≥ 0
```

**The code:**

```
fn init(st: { opening_balance: int64 }) -> (supervisor_flags, List[child_spec, mem(normal)]) {
    sequence proc[mem(normal)]
        flags: supervisor_flags <- { strategy: :one_for_one, allowed_restart_count: 3, restarts_time_frame: 10 };
        account_child: child_spec <- { id: :account, agent_type: :account,
                                       initial_state: { balance: st.opening_balance },
                                       behavior: account, restart: :permanent, shutdown: 100 };
        children: List[child_spec, mem(normal)] <- [account_child]
    produces
        pure (flags, children)
    end
}
```

**What the compiler checks:**

- The flags and every child spec meet the conclusion.
- Each child's `initial_state` meets the premise of the child's own behaviour rule. Here that means `balance ≥ 0` for `account`, so a restarted account always starts valid.
- A `spawn_registered_supervisor(bank_supervisor, { opening_balance: -5 }, ...)` fails to compile: the premise `st.opening_balance ≥ 0` is not met.

## Example 5: traits

The engineer's request is: "every shape has a non-negative area, and `is_larger_than` agrees with the areas."

A rule on a `required` method binds every `impl fn` of it. A rule on a `provided` method is proved once, from the required method's rule, and holds for every type that implements the trait.

**The rules:**

```
  Γ ⊢ s : Shape
──────────────── area
  Γ ⊢ shape@area(s) ≥ 0

  Γ ⊢ s : Shape    Γ ⊢ other : Shape
───────────────────────────────────────────────────────── is_larger_than
  Γ ⊢ shape@is_larger_than(s, other) ⇔ shape@area(s) > shape@area(other)
```

**The code:**

```
// shape.silica
export trait Shape;
export area/1;
export is_larger_than/2;

required {
    fn area(s: Shape) -> int64;
}

provided {
    fn is_larger_than(s: Shape, other: Shape) -> boolean {
        shape@area(s) > shape@area(other)
    }
}

impl fn area(r: { width: int64, height: int64 }) -> int64 {
    r.width * r.height
}
```

**What the compiler checks:**

- `is_larger_than` meets its rule for every implementing type. The body is the conclusion itself, so this is proved once.
- Each `impl fn area` must meet `area ≥ 0`. The rectangle `impl` above fails: `r.width * r.height` can be negative. It also multiplies two variables, which is outside linear arithmetic. One fix keeps the trait's rule unchanged: the implementation clamps its inputs, so the result is non-negative for every rectangle:

```
impl fn area(r: { width: int64, height: int64 }) -> int64 {
    case r.width < 0 or r.height < 0 of {
        true -> 0;
        false -> r.width * r.height
    }
}
```

The product of two non-negative values still needs non-linear reasoning. Whether the prover handles that case (a product of two values both proved `≥ 0` is `≥ 0`) is one of the open decisions on what the compiler can decide.

An `impl` may not add premises of its own: a caller that holds only a `Shape` cannot know which `impl` it calls, so it can only establish the trait's premises.

## What the compiler can prove

The prover is part of the compiler, so it has no external solver. It decides:

- linear integer arithmetic over the signed and unsigned widths;
- equality on atoms and records;
- list lengths;
- booleans.

A rule that needs more than this is rejected as not provable, rather than accepted unchecked. When that happens, restate the rule within these limits, or split the code so that each part's rule can be proved.

## Tips for writing rules with an LLM

- **State the guarantee, not the algorithm.** `lo ≤ result ≤ hi` is a good conclusion. "Compares x with lo first" is not.
- **Make premises the caller's job.** Anything that must be true of the inputs goes above the line, not into a run-time check.
- **Keep one rule per function, behaviour or state.** The rule name links them.
- **When a compile fails, read which premise or conclusion is named.** Then decide whether the code is wrong (regenerate it) or the rule is wrong (fix it with the engineer).
