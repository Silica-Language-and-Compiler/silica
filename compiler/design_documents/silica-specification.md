# The Silica Programming Language Specification

## Related Documents

| Document | Purpose |
|----------|---------|
| [silica-specification-additional.md](silica-specification-additional.md) | Compiler failure rules: anti-patterns that must fail at compile time |
| [silica_actor_capabilities_specification.md](silica_actor_capabilities_specification.md) | Actor capabilities, protocol-typed references, and message-order guarantees (draft extension) |
| [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) | **Fifi** (outbound C/FFI layer): `dangerous_*` modules, cast-mediated FFI workers, `external_danger`, sidecar metadata, and link-time validation |
| [macos_crash_handling_for_silica.md](macos_crash_handling_for_silica.md) | macOS-specific crash/fault handling notes for guarded FFI, signal/Mach exception boundaries, and actor-supervisor recovery caveats |
| [memory-effects-aarch64-implementation-plan.md](memory-effects-aarch64-implementation-plan.md) | Memory `Space` model for OS-free AArch64 and embedded targets (implementation plan) |
| [porting_for_os_free_targets.md](porting_for_os_free_targets.md) | OS-free / raw-metal port inventory: boot, `Space` pools, MMIO prims, board packs |
| [silica_device_actor_specification.md](silica_device_actor_specification.md) | Device-worker actors: `register_rwr` only in `spawn_device` behaviors, `device_actor_ref`, disjoint from Fifi |
| [transport_serialization_design.md](transport_serialization_design.md), [transport_links_design.md](transport_links_design.md) | Wire transport design (§16.4) and the carrier links (§16.4.9; declaration, `Link` and pack rows on the Mac and the ESP32-S3 since 2026-11-09) |
| [tls_quantum_safe_future.md](tls_quantum_safe_future.md) | **Future development:** first-class quantum-safe TLS (TLS 1.3 + hybrid ML-KEM), supervised session actors, Fifi taint |

Platform-specific runtime notes are added as Silica grows to support each target. The macOS crash-handling document is therefore not a portable guarantee for Linux, Windows, bare-metal targets, or future hosted runtimes; those platforms require their own fault-delivery, signal/exception, and process-isolation notes.

---

## 1. Introduction

### 1.1 Overview
Silica is a functional systems programming language designed for modern chip architectures (the supported targets are listed in §1.4). It emphasizes explicit effect tracking, message-passing concurrency through actors, and memory safety through region-based ownership without garbage collection.

### 1.2 Design Principles
**Important: transport is a full and equal citizen of Silica.** Data transport is a full behavior of modern computing devices, so it is built into the language and its compiler and checked by the effect system (the `transport` effect, §9.1.1), as actors and regions are; it is not an add-on library.

- **Explicit Effects**: All side effects are tracked in type signatures
- **Process Monad**: Sequential computations represented as monadic processes
- **Actor-Based Concurrency**: Message passing as primary concurrency mechanism
- **Region-Based Memory**: Safe memory management without garbage collection
- **References Stay With Their Region**: A `ref` or `buf` is never separated from the region that contains the memory it refers to; the region's lifetime is part of the reference type
- **Heap Is an Effect**: Allocating or growing region-backed storage is a `mem(<space>)` effect on a sequence, not an invisible runtime service
- **Transport Is Language**: Preparing a value for a link, every wire protocol and every carrier are defined by this specification (§16.4) and shipped with the compiler, as actors and regions are; a new protocol is an addition to the language, never a program library
- **Designed for Modern Chips**: First-class support for what current hardware actually exposes (AArch64, RISC-V, x86-64, and later targets), not a portable 1970s machine model
- **LLM-Friendly and Human-Readable**: Syntax and semantics designed to be easily parseable by Large Language Models while remaining intuitive for human developers. This includes one way at the language level, no type aliases, explicit type annotations, unambiguous syntax patterns, consistent naming conventions, and clear structural patterns that reduce ambiguity in both automated analysis and human comprehension.
  - **One Way at the Language Level**: Each job has one language-level construct; programs vary by composing those constructs. This keeps generation choices at the composition layer.
    - **No Loops**: Recursion only; runtime handles internal looping
    - **No Generics**: Polymorphism achieved through traits, not generic type parameters
    - **Unambiguous Syntax**: Distinct operators and delimiters for distinct jobs (see §1.3.2)
  - **No Aliases**: No type aliases or user-declared type names; the shape is written at the use site so readers and models do not unwind alias definition sets (see §1.3.8, §3.4.2)

### 1.3 LLM-Friendly Design Principles

Silica is designed to be both LLM-friendly and human-readable. One way at the language level is part of that: generators choose how to compose constructs, not which of several primitives to use for the same job. The following design choices support this goal:

#### 1.3.1 Explicit Type Annotations
- Function parameters and return types are always explicit: `fn add(x: int64, y: int64) -> int64`
- Variable bindings use explicit type annotations: `value: int64 <- 42`
- Pattern matching uses typed patterns: `case x of { n: int64 -> n * 2 }`
- Catch-all patterns in case expressions must use declared types: `_: int64 -> 0` (not just `_ -> 0`)
- **Benefit**: Eliminates ambiguity for LLMs parsing code, while making types clear to human readers

#### 1.3.2 Unambiguous Syntax Patterns
- Distinct operators for different operations:
  - `<-` for binding/assignment (clear left-to-right flow)
  - `=` for equality comparison and bindings where the grammar permits (not for declaring named types; §3.4.2)
  - `->` for function types and case branches
- Explicit effect declarations on sequences: `sequence proc[device_io, concurrency]`
- Clear block delimiters: `sequence...produces pure...end` for sequence blocks, `{...}` for case expressions
- **Benefit**: Reduces parsing ambiguity and makes code structure immediately apparent

#### 1.3.3 Consistent Naming Conventions
- **Built-in** type identifiers (`int64`, `string`, `List[…]`, …) and other predefined names follow the spelling given in §4; composite types are **structural** and written **inline** (§3.4.2), not introduced as new identifiers.
- Function and variable names use snake_case: `add_numbers`, `my_value`
- Keywords are lowercase: `fn`, `struct`, `trait`, `impl`
- **Benefit**: Predictable patterns that LLMs can learn and apply consistently

#### 1.3.4 Concrete Types Over Generics
- Silica has **no generic type parameters** (§1.2): there is no `Option<T>` or `Result<T, E>` in the type system.
- Optional and fallible values are ordinary **sum types** (tagged unions) with **concrete** payload types written **inline** wherever a type is required, e.g. `Some(int64) | None` or `Ok(int64) | Error(string)` (§3.4.2, §4.2.5).
- Silica has **no custom types** (no user-declared type names); the same inline sum shapes are used in application code and in library APIs (§20.1).
- **Traits** (e.g. `OptionLike`, `ResultLike`) supply shared operations by implementing them for specific **inline** type expressions, without introducing generics.
- **Benefit**: Every type occurrence is syntactically concrete, which avoids generic-inference ambiguity and keeps parsing and reading straightforward for tools and humans.

#### 1.3.5 Structured Pattern Matching
- Pattern matching uses explicit type annotations: `n: int64 if n > 0 -> ...`
- Catch-all patterns require type declarations: `_: int64 -> 0`
- Guards are clearly separated: `pattern if condition -> expression`
- Exhaustiveness checking ensures all cases are covered
- **Benefit**: Clear control flow that LLMs can analyze and humans can verify

#### 1.3.6 Explicit Effect Tracking
- All side effects are declared on sequence blocks: `sequence proc[device_io, mem(normal)]`
- Function declarations do not contain effect declarations; effects are declared only on sequences
- Effects are local: a sequence block declares the effects of its own operations, and calling a function does not add that function's effects to the caller
- **Benefit**: Makes side effects visible to both LLMs and humans, enabling better code analysis

#### 1.3.7 Module and Import Clarity
- Explicit module declarations and imports: `use calculator;`
- Clear export declarations: `export add/2;`
- Module structure matches file structure
- **Benefit**: Makes dependencies explicit and traceable

#### 1.3.8 No Aliases
- Silica has **no type aliases** and **no user-declared type names** (§3.4.2): there is no `type UserId = int64` and no named synonym for a record or sum
- Composite types are written **inline** at the use site; the same shape appears in application code and in library APIs
- **Benefit**: LLMs and humans do not get lost in deep or circular alias definition sets; the type in source is the type that is meant

### 1.4 Target Platform
Silica targets AArch64 (64-bit ARM) architectures with optional support for:
- Scalable Vector Extensions (SVE/SVE2)
- NEON vector instructions
- Memory Tagging Extensions (MTE)
- Pointer Authentication (PAC)

### 1.5 Compiler Interface

#### 1.5.1 Command Line Usage
```
silica-comp [options] <input.silica> [output.bc]
```

#### 1.5.2 Module Search Path Options
- `--search-path <path>`, `-I <path>`: Add directory to module search paths
  - Can be specified multiple times
  - Default: current directory (`.`)

#### 1.5.3 Examples
```bash
# Basic compilation
silica-comp main.silica

# With custom module paths
silica-comp -I ./modules -I ./stdlib main.silica

# Full command
silica-comp -I modules -I stdlib main.silica app.bc
```

### 1.6 Compiler Error Messages

Silica compiler error messages are designed to be both LLM-parseable and human-readable. Error messages follow a structured format that embeds machine-readable metadata within natural language text.

#### 1.6.1 Error Message Format

All compilation errors follow this pattern:

```
❌ Compilation error: 
[ErrorType] error at 
[file]
 line: [line]
 column: [column]
[ErrorCode]

[Human-readable error description]
See specification: spec:[section]

<!-- SILICA-ERROR-METADATA
errorCode: [ErrorCode]
errorType: error
file: [file]
line: [line]
column: [column]
offset: [offset]
specSection: [section]
-->
```

#### 1.6.2 Error Message Components

**Human-Readable Component**:
- Clear, natural language description of the error
- Specific location information (file, then `line:` and `column:` on separate lines)
- Reference to specification section using `spec:` prefix
- Emoji indicator (❌ for errors)

**LLM-Parseable Component**:
- A plain `key: value` metadata block, one key per line, embedded in an HTML comment (not JSON)
- Keys, in order: `errorCode`, `errorType`, `file`, `line`, `column`, `offset`, `specSection`
- `errorType` is `error` for errors; `offset` is the 0-based byte offset of the reported position
- `specSection` is the section anchor without the `spec:` prefix, e.g. `sect9.3.1`
- The same block is printed for every error kind; there are no extra per-kind keys (no effect or suggestion data)

#### 1.6.3 Example Error Message

```
❌ Compilation error: 
TypeError error at 
test_undeclared_function.silica
 line: 3
 column: 5
E2007

unknown function: undeclared_function
See specification: spec:sect10.3.3

<!-- SILICA-ERROR-METADATA
errorCode: E2007
errorType: error
file: test_undeclared_function.silica
line: 3
column: 5
offset: 60
specSection: sect10.3.3
-->
```

The `spec:` anchor names a section of this specification, written `sectN` for section N. The cited section states the rule the program broke and names the code. This specification is the only reference for error codes; there is no separate catalogue. A section may also appear in the message text as `(spec N)` or `(§N)`; it is the same section.

#### 1.6.4 Error Code Ranges and the Sections That Explain Them

A code identifies one rule. The first digits give the phase that reports it. Each row below lists the range, the phase and the sections that state the rules; each of those sections names its codes.

| Range | Phase | Sections |
| --- | --- | --- |
| E0001 to E0007 | Lexer: characters, literals, comments | §2.1, §2.2, §2.3.2, §2.5 |
| E1000 to E1073 | Parser: statements, blocks, declarations, literals, sequences | §3.10 (every code listed), §3.3.3, §3.3.5, §3.3.6, §3.4, §3.4.1, §3.4.2, §9.3.1, §15.4.8.5; the groupings of syntax errors are in §1.6.6 |
| E1009 to E1011, E4005 to E4019 | Module checker: `use`, `export`, module names, traits, files listed in `silica.config` | §19.6.1 to §19.6.3 |
| E1084, W4002, E9001 to E9003 | Build set-up and compiler defects: a missing `silica.config`, a failed interface extract, a compiler crash | §1.6.5 |
| E1080, E4020 to E4026, W4001 | Parser and module checker: `dangerous_*` modules and foreign declarations | §26.3.3 |
| E1081 | Parser: a malformed `carried_on` declaration | §16.4.9 |
| E1082, E4027 to E4029, E4035, E4050, E4051 | `inline_fn` | §3.4.1.2 |
| E1083, E4052 to E4058 | `con_time_fn` | §3.4.1.3 |
| E4059 | List `fast_map` and `fast_filter`: the function is not visible or not lane-pure | §5.6.4, §5.6.6 |
| E2000 to E2023 | Type checker: types, names, arity, literals, operators, declarations, collections | §10.3, §20.1.4 |
| E2090 to E2095 | Supervisor and FailureReporter traits, child specifications | §15.4.13.1, §15.4.13.2, §15.4.13.4 |
| E2091, E2007, E2005, E2003 | Actor built-ins: placement, spawn names, argument rules | §15.1.1.3 |
| E2236, E2241, E2243 | Failure reporter start order, ending the calling actor, supervisor operation names | §15.4.13.4, §15.1.2.3, §15.4.8.3 |
| E2100 | Two rules share this number: a reference that outlives its region (§12.1.4) and external-danger data in a produced value (§26.3.7) | §12.1.4, §26.3.7 |
| E2101 to E2103, E2406 | External-danger taint | §26.3.7 |
| E2110 to E2114 | Foreign declaration types and adapters | §26.3.6 |
| E2201 to E2217, E2239 | Device descriptions, peek and poke, device modules | §9.2.2.1 to §9.2.2.3, W2201 in §9.2.2.3 |
| E2219, E2223 to E2227, E2230 to E2233 | Device actors: placement, spawn, messaging, module names | §9.2.2.1, §9.2.2.4 |
| E2220 to E2222, E2226, E2227 | Board pin built-ins; E2220 also for every device construct (device prims, `:device` child specs, `register_rwr`, device types and descriptions) on a hosted target, file I/O on a target without a file system, and `fast_map` or `fast_filter` on a target without a lowering, or on the ESP32-S3 for a 64-bit or floating-point element type, a multiplication over 32-bit elements or a kernel deeper than four values (§5.6.4, §5.6.6) | §9.2.2.5, §9.2.2, §5.2 |
| E2235, E2237, E2238, E2240, E2244 | Registry names, call and cast targets, program arguments | §20.3.1, §16.1, §16.2.6, §5.4.1 |
| E2300 to E2302, E2311 | Region lifetime and move checks | §12.1.4, §26.3.8 |
| E2313, E2314, E2323 to E2328 | Buffer lengths (including the length argument of a buffer parameter, §4.4.4, and the count of an allocation bound to a literal-length type, §12.3.3: E2327, E2328), offsets, views; E2326 is a view passed to foreign code | §4.4.4, §12.3.3, §22.3.8, §26.3.6 |
| E2318 | Comparison of regions, references, buffers | §12.2.4 |
| E2321, W2300, E4037, E4039 | State release proof | §15.1.1.2 |
| E2401 to E2419, W2401 | Wire transport, carriers, links; E2003 and E2005 for the transport built-ins | §16.4.1 to §16.4.11, §22.19 |
| E3000 to E3014 | Effect checker | §9.3.1, §9.3.3 |
| E4001 | Internal check in the SIR generator; a program does not cause it | §1.6.4 |
| E4036, E4038 | Pinned FFI actors | §26.3.8 |
| E4040 to E4049 | FFI worker actors | §26.3.4 |
| E4030 to E4034 | Sidecar metadata and link manifest | §26.3.5 |

E2100 is the one number two rules share: a reference that outlives its region (§12.1.4) and external-danger data in a produced value (§26.3.7). The message tells them apart. The range E21xx is not reserved for lifetime errors: lifetime errors use E2100, and region binding errors use E2311 in the E23xx range.

An error without a code is a defect, so every message the compiler prints carries one. Every error and every warning uses the structured format of §1.6.1, with the metadata block. The class word in the first line names the kind of defect: `LexicalError`, `ParseError`, `TypeError`, `EffectError`, `CodegenError`, `ModuleError`, `InternalError` and `ModuleWarning`. `InternalError` is the class of the E9xxx range: a defect in the compiler, not in the program. `ModuleWarning` is the class of a warning from the module checker (W4002); a warning prints `warning` as its `errorType`. The messages that report the build or the compiler itself are explained in §1.6.5.

#### 1.6.5 Build and Compiler Messages

These messages report the build, not a construct in the source. Each uses the structured format of §1.6.1, with the file and line given below. The first two and the last are about the build; E9001 to E9003 report a defect in the compiler.

- **E1084, `silica.config` not found or empty** (`ModuleError`). The message reads `silica.config not found or empty. Create silica.config with one .silica file per line.` A build is the list of files in `silica.config`, one per line (§19.4.5). Run the compiler in the directory that holds `silica.config`. The location is `silica.config`, line 0.
- **E4019, a listed file does not exist** (`ModuleError`, §19.6.1). The message reads `File not found: <file>. Check silica.config - the file listed does not exist.` Every line of `silica.config` names a file that exists. The location is the missing file, line 0.
- **E4012, two modules with one name** (`ModuleError`, §19.6.1). The message reads `two modules named <name>: <file> and <file>. Every file in a build needs a distinct module name (spec 19.3.1).` Rename one of the files (§19.3.1).
- **E9001, internal parse table missing a file** (`InternalError`). The message reads `internal parse table missing file <path>`. The compiler lost a file it had already parsed. The program is not at fault.
- **E9002, the compiler crashed while compiling units** (`InternalError`). The message reads `the compiler crashed while compiling these units (recorded as failed):` and lists one unit per line. This is a compiler defect; keep the listed files, they reproduce it. The location is `silica.config`, line 0.
- **E9003, the compiler crashed while compiling one unit** (`InternalError`). The message reads `the compiler crashed while compiling <unit>; the unit is recorded as failed and skipped`. The compiler goes on with the other units. The location is the unit, line 0.
- **W4002, interface extract failed** (`ModuleWarning`, a warning). The message reads `iface extract failed for <module>`. The compiler could not write the interface of that module. The location is the module's source file, line 0.

#### 1.6.6 Syntax Defects With No Specific Rule

The parser groups its errors by the construct it was reading. The code names the group; the message names the defect and the place.

- **E1000 to E1073, statements and declarations.** A statement, block, binding, `case`, `sequence`, function or type declaration that does not have the form §3 gives. Each code is listed with its rule in §3.10 and the sections it points to. The message gives the token where the parser stopped.
- **E1040, a missing separator.** The parser expected `;` after a statement before the next statement. Look at the end of the previous statement.
- **E1058, a reserved word used as a name.** A binding named `region` or another keyword (§2.2.1).
- **E1081 to E1083, declarations with their own form.** `carried_on` (§16.4.9), `inline_fn` (§3.4.1.2) and `con_time_fn` (§3.4.1.3).
- **E1000, a syntax defect with no specific rule.** The parser found a defect that none of the other codes describes. The location is the position before the defect: the defect is on the line before the reported line, or at the end of it. Read the construct there against its form in §3. A defect that shows up here often enough gets a code of its own, so E1000 reports a missing description, not a rule of the language.
- **E1001, a parse failure with no code.** The unit is not valid Silica; read the form of the construct at the reported place (§3.10.6).

## 2. Lexical Structure

### 2.1 Character Set
Silica source code is UTF-8 encoded. The language uses ASCII characters for keywords, operators, and punctuation. Unicode is allowed in string literals, character literals, atom literals, and comments. A byte order mark (U+FEFF) at the very start of the file is skipped; a byte order mark anywhere later is a lexical error (E0001, §2.5). Source bytes that are not valid UTF-8 are a lexical error (E0007, §2.5).

### 2.2 Tokens

#### 2.2.1 Keywords
The following identifiers are reserved keywords:

```
actor      actor_ref  atom      atomic    boolean      buf       case
call_supervisor cast   char      concurrency core_id    dangerous_actor_ref device_actor_ref device_io device_window effect
efficiency_cores else end        enum      export    false     float16   float32
float64    fn         for        from      hot_swap   if        impl      import    int8
int16      int32      int64      lifetime  mailbox  mem       module    network_io normal    not
of         performance_cores proc      produces  provided pub       pure      recv      ref       region    register_rwr required return
sequence   spawn     spawn_dangerous spawn_device spawn_device_registered spawn_registered spawn_registered_supervisor string    struct    supervisor_ref trait     true      type
uint8      uint16     uint32     uint64    underscore unit       use        where
band       bnot       bor        bxor      rotl       rotr       sar        shl        shr
inline_fn  con_time_fn
```

`inline_fn` replaces `fn` at the start of a top-level function declaration (§3.4.1.2). It is not a type: written where a type is expected, or not followed by a function name, it is E1082.

`con_time_fn` replaces `fn` at the start of a top-level function declaration (§3.4.1.3). It is not a type: written where a type is expected, or not followed by a function name, it is E1083.

`region` is both a keyword and the name of the region type constructor, so it cannot be used as the name of a binding, parameter, or field (E1040); the samples in this specification name region handles `r`.

**Implementation status (2026-10-16).** Checked with the published compiler: `region` as a binding name (`region: int64 <- 3;`) is rejected by the parser with E1040, whose text is the generic "expected ';' after this statement before the next statement" at the token after `region`; `region` as a function parameter name is rejected with E1000, the uncategorized syntax error, at the parameter. A record field named `region` is accepted (`{ region: 3 }`, the type `{ region: int64 }` and the read `r.region` all compile), and the compiler's own record types use such a field. No diagnostic yet says that `region` is a reserved word, and the field case is not rejected, so the rule above is the design for fields and the codes above are what a program meets today for bindings and parameters. 
**Status 2026-11-18 (PR #74, `157a4f51ba`; trial `error_enforcement_addition/region_reserved_binding_name`):** a binding named `region` now gives E1058, the reserved-keyword diagnostic. Lee ruled 2026-11-18 that a record field named `region` stays accepted and that a parameter named `region` keeps the generic E1000, so the field and parameter cases above stand as written.

#### 2.2.2 Identifiers
Identifiers start with a letter (a-z, A-Z) or underscore (_), followed by any number of letters, digits (0-9), or underscores.

```
identifier ::= letter (letter | digit | "_")*
letter     ::= "a" | "b" | ... | "z" | "A" | "B" | ... | "Z"
digit      ::= "0" | "1" | ... | "9"
```

Examples of valid identifiers:
- `x`, `value`, `my_function`
- `_private`, `actor_ref`
- `TypeName`, `CONSTANT_VALUE`

#### 2.2.3 Literals

##### Integer Literals
```
integer_literal ::= decimal_literal | hex_literal | binary_literal

decimal_literal ::= digit+
hex_literal     ::= "0x" hex_digit+
binary_literal  ::= "0b" ("0" | "1")+

hex_digit      ::= digit | "a" | "b" | "c" | "d" | "e" | "f"
                  | "A" | "B" | "C" | "D" | "E" | "F"
```

Examples:
- `42`, `0x2A`, `0b101010`

##### Floating-Point Literals
```
float_literal ::= decimal_float | scientific_float

decimal_float     ::= digit+ "." digit+
scientific_float  ::= decimal_float ("e" | "E") ["+" | "-"] digit+
```

Examples:
- `3.14`, `0.5`, `1.0e10`, `2.5E-3`

##### Boolean Literals
```
boolean_literal ::= "true" | "false"
```

##### Character Literals
Character literals are enclosed in single quotes:
```
character_literal ::= "'" character "'"
```

Escape sequences:
```
escape_sequence ::= "\\" | "\'" | "\"" | "\n" | "\t" | "\r" | "\e" | "\x" hex_digit hex_digit
```

##### String Literals
String literals are enclosed in double quotes:
```
string_literal ::= "\"" {character | escape_sequence} "\""
```

##### Unit Literal
The unit value is represented by empty parentheses:
```
unit_literal ::= "(" ")"
```

##### Atom Literals
Atom literals are symbolic constants prefixed with a colon (`:`). They evaluate to themselves and are compared by identity. The atom name consists of all characters from the first character after the colon until a delimiter is encountered. **All characters are acceptable in atom names except the start character `:`**; any character not in the delimiter set below is valid, including Unicode (emojis, accented letters, etc.).

```
atom_literal ::= ":" atom_name
```

**Atom delimiters** (characters that end an atom name):
- Whitespace: space, tab, newline, carriage return
- Grouping: `( ) { } [ ] ,`
- Operators: `+ - * / % < > = ! : ; . |`
- Other: `& @ ? ~ ^` plus backtick and backslash

Examples:
- `:ok`, `:error`, `:not_found`
- `:ready`, `:pending`, `:done`
- `:red`, `:green`, `:blue`
- `:🔥`, `:café`, `:_private` (Unicode and underscore allowed)

Atoms are compile-time constants stored in an atom table. They require no runtime allocation and are compared by identity rather than by value, making equality checks constant-time. The colon prefix distinguishes atoms from identifiers and keywords in all contexts.

##### List Literals
List literals are enclosed in square brackets and require an explicit type annotation:
```
list_literal ::= "[" [element_list] "]" ":" "List" "[" element_type "]"

element_list ::= expression {"," expression}
```

Examples:
- `[]: List[string]` - empty list of strings
- `["hello", "world"]: List[string]` - list with two string elements
- `[1, 2, 3]: List[int64]` - list with three integer elements
- `[fn(x: int64) -> int64 { x * 2 }]: List[(int64 -> int64)]` - list with function elements

**Type Checking**: All elements in a list literal must have exactly the same type. The explicit type annotation `List[ElementType]` or `List[ElementType, Space]` must match the types of all elements and must match the **uniform** list type used for variables and function parameters that receive this literal (see §4.2.4 **Uniform list types**). Mixing different types in a list literal is a compile-time error, even if both types implement `Collectable`.

#### 2.2.4 Operators and Punctuation

##### Arithmetic Operators
```
"+"   "-"   "*"   "/"   "%"
```

##### Comparison Operators
```
"=="  "!="  "<"   "<="  ">"   ">="
```

##### Logical Operators
```
"and"  "or"  "not"
```

##### Assignment and Binding
```
"<-"  "="   "|"
```

##### Function and Type Operators
```
"->"  ":"   "::"
```

##### Module Qualification Operator
```
"@"
```

##### Grouping and Separation
```
"("   ")"   "["   "]"   "{"   "}"
","   ";"   "."   "|"
```

### 2.3 Comments

#### 2.3.1 Line Comments
Line comments start with `//` and continue to the end of the line:
```
line_comment ::= "//" {any_character_except_newline}
```

#### 2.3.2 Block Comments
Block comments are enclosed in `{-` and `-}` and can span multiple lines:
```
block_comment ::= "{-" {any_character} "-}"
```

Comments are ignored by the lexer and have no effect on program semantics.

### 2.4 Whitespace
Whitespace characters (spaces, tabs, newlines) are used to separate tokens but are otherwise ignored. At least one whitespace character or comment must separate adjacent tokens.

### 2.5 Lexical Errors
The lexer stops at the first lexical error, and the compiler reports it as a `LexicalError` before parsing begins.

| Code | Name | Meaning |
| --- | --- | --- |
| E0001 | UnexpectedCharacter | A character that begins no token outside literals and comments (for example `$`, `#`, a control character, a non-ASCII character, or a byte order mark after the first character) |
| E0002 | InvalidEscapeSequence | A backslash in a string or character literal that starts none of the escapes of §2.2.3 |
| E0003 | UnterminatedStringLiteral | A string literal with no closing `"` before the end of the file |
| E0004 | UnterminatedCharacterLiteral | A character literal with no closing `'`, or the empty literal `''` |
| E0005 | InvalidNumericLiteral | `0x` or `0b` without digits, a float exponent without digits, a second `.` (`1.5.2`), or a literal followed directly by a letter, digit or `_` (`12abc`, `0b102`, `1_`); integer and float literals alike |
| E0006 | UnterminatedBlockComment | A `{-` block comment with no closing `-}` before the end of the file |
| E0007 | InvalidUtf8 | Source bytes that are not UTF-8 (lone continuation byte, lead byte C0, C1 or F5-FF, truncated or overlong sequence, surrogate, value above U+10FFFF), checked in comments, strings, characters and atoms |

Reserved keywords used as identifiers are rejected by the parser, not the lexer.

## 3. Syntax

### 3.1 Grammar Notation
This specification uses Extended Backus-Naur Form (EBNF):
- `{item}` - zero or more repetitions
- `[item]` - optional item
- `item | item` - alternatives
- `"terminal"` - literal terminals
- `nonterminal` - grammar rules

### 3.2 Program Structure
```
program ::= {declaration}

declaration ::= function_declaration
              | effect_declaration
              | import_declaration
              | export_declaration
              | export_trait_declaration
              | required_section
              | provided_section
              | impl_fn_declaration
              | module_declaration
```

**Trait files.** A trait file (e.g. `shape.silica`) is itself a module. Its top-level declarations are `export_trait_declaration`, `export_fn_decl`, `required_section`, `provided_section`, and `impl_fn_declaration` items — there is no wrapping `trait Name { }` block. Other files use the trait via `use shape;` and call methods as `shape@method(value)`.

**Inline types and struct values.** Silica does not use top-level declarations to introduce new user-defined record or enum **names** (see §3.4.2). Record **types** are written inline as `{ field: Type, ... }` wherever a type is required. Record **values** are always **struct literals** (§3.3.7): either an anonymous `{ field: expression, ... }` or, where the grammar allows a disambiguating name for a value, `identifier { field: expression, ... }`. There is no `struct TypeName { ... }` declaration form in the surface language.

### 3.3 Expressions
```
expression ::= literal
             | identifier
             | atom_literal
             | "(" expression ")"
             | expression binary_operator expression
             | unary_operator expression
             | function_call
             | function_literal
             | case_expression
             | sequence_expression
             | struct_literal
             | field_access
             | tuple_literal
             | constructor_call
             | cast_expression
             | expression "impl" "ActorMessage" impl_marker_body

```

**Actor message marker (postfix):** `expr impl ActorMessage impl_marker_body` attaches the `ActorMessage` marker to the **payload** `expr` for type checking. The body is empty or `{}` only — `ActorMessage` has no methods (§16.3.2). This form is the usual way to satisfy `ActorMessage` at `call` and `cast` call sites. `impl_marker_body` is defined in §3.4.9.

#### 3.3.1 Literals
```
literal ::= integer_literal
          | float_literal
          | boolean_literal
          | character_literal
          | string_literal
          | unit_literal
          | atom_literal
```

For Phase 1 integer operations, `binary_operator` includes arithmetic `+`, `-`, `*`, `/`, `%`, comparisons, logical `and`/`or`, and the keyword bitwise operators `bor`, `band`, `bxor`, `shl`, `shr`, `sar`, `rotl`, and `rotr`. `unary_operator` includes logical `not` and keyword bitwise complement `bnot`. The bitwise keywords are operations, not atoms or identifiers.

#### 3.3.2 Function Calls
```
function_call ::= local_function_call
                 | module_qualified_call

local_function_call ::= identifier "(" [argument_list] ")"

module_qualified_call ::= identifier "@" identifier "(" [argument_list] ")"

argument_list ::= expression {"," expression}
```

**Local function calls** invoke functions defined in the same module using `function_name(args)`.

**Module-qualified calls** invoke functions from an imported module using `module_name@function_name(args)`. The module must first be imported with a `use` declaration. The `@` operator separates the module name from the function name. This same syntax is used for trait method calls — because each trait lives in its own file (module), `shape@area(rect)` calls the `area` method from the `shape` trait module.

**Module-qualified call examples:**

```silica
use shape;
use logger;

fn example(r: { width: int64, height: int64 }) -> int64 {
    shape@area(r)         // trait method call via module@method syntax
}

fn log_example(msg: string) -> atom {
    logger@write(msg)     // regular module call — same syntax
}
```

A call to a name that is both a built-in and a function of the calling module is **E2020**: call the module's function as `module@name(...)` (§19.3.3).

#### 3.3.3 Case Expressions
```
case_expression ::= "case" expression "of" "{" {case_branch} "}"
case_branch    ::= pattern ["if" expression] "->" expression ";"
```

Case expressions support optional guard expressions. A guard is evaluated after pattern matching succeeds, and the branch is only taken if the guard evaluates to `true`.

**`if` is only for case guards.** The keyword `if` is **not** permitted as the head of a standalone conditional (for example `if` … `then` … `else` …, or `if` … `{` … `}` … `else` …). The only valid use of `if` in Silica source text is in a case branch, in the form `pattern if guard_expression -> branch_body` (see §3.3.5). Use `case` (including `case` on a boolean) to express branching that would otherwise be written with `if`/`else` in other languages.

**Important**: Catch-all patterns (`_`) must use declared types. The wildcard pattern must be typed: `_: type -> expression`.

Example:
```silica
case x of {
    n: int64 if n > 0 -> n * 2;
    n: int64 if n < 0 -> -n * 2;
    _: int64 -> 0
}
```

**Example - Pattern matching with guards using helper functions:**
```silica
fn is_positive(x: int64) -> boolean {
    x > 0
}

fn test_guards(x: int64) -> int64 {
    case x of {
        y: int64 if is_positive(y) -> y * 2;
        _: int64 -> 0             // Fallback
    }
}
```

**Example - Pattern matching with multiple guards:**
```silica
fn categorize(x: int64) -> string {
    case x of {
        n: int64 if n > 100 -> "large";
        n: int64 if n > 10 -> "medium";
        n: int64 if n > 0 -> "small";
        _: int64 -> "zero or negative"
    }
}
```

**Exhaustiveness Checking with Guards:**

When guards are used in case expressions, exhaustiveness checking considers both pattern coverage and guard conditions:

1. **Pattern Exhaustiveness**: `boolean`, atom and sum-type cases are exhaustive only when their patterns list all values or variants (or end with a catch-all)
2. **Integer and string cases**: a `case` over an integer type (`int8` through `int64`, `uint8` through `uint64`) or `string` must **end with a catch-all arm** (`_: T -> ...`, typed with the scrutinee's type). It does not need an arm per value, and guards never substitute for the catch-all, however completely they appear to cover the integers. A case without the trailing catch-all arm is rejected with **E2008** (a type/pattern error)

**Exhaustiveness Rules:**

- **Patterns without guards**: Patterns without guards cover all values matching the pattern
- **Patterns with guards**: Patterns with guards only cover values that match both the pattern AND the guard condition
- **Catch-all patterns**: Catch-all patterns (`_: type`) cover all values not matched by previous patterns, regardless of guards

**Formal Guard Exhaustiveness Rules:**

The exhaustiveness checking algorithm for guards follows these formal rules:

**Rule 1: Pattern Coverage Set**

For a pattern `P` with guard `G`, the coverage set is:

```
Coverage(P, G) = { v | v matches P and G(v) = true }
```

If no guard is present, `G(v) = true` for all values.

**Rule 2: Guard Exhaustiveness**

A case expression `case e of { P1 if G1 -> E1; P2 if G2 -> E2; ...; Pn -> En }` is exhaustive if and only if:

```
Union(Coverage(P1, G1), Coverage(P2, G2), ..., Coverage(Pn, Gn)) = Domain(T)
```

where `T` is the type of expression `e` and `Domain(T)` is the set of all possible values of type `T`.

**Rule 3: Catch-All Pattern Coverage**

A catch-all pattern `_: T` covers all values:

```
Coverage(_: T, true) = Domain(T)
```

**Rule 4: Guarded Pattern Coverage**

For a guarded pattern `P if G`, coverage is the intersection:

```
Coverage(P if G) = Coverage(P, true) ∩ { v | G(v) = true }
```

**Rule 5: Exhaustiveness Checking Algorithm**

```pseudocode
function check_exhaustiveness(value_type, patterns):
    // Initialize coverage set
    total_coverage = empty_set()
    
    // Process each pattern
    for each pattern in patterns:
        if is_catch_all_pattern(pattern):
            // Catch-all covers everything
            total_coverage = Domain(value_type)
            break
        else if has_guard(pattern):
            // Guarded pattern: coverage is intersection
            pattern_coverage = compute_pattern_coverage(pattern.pattern, value_type)
            guard_coverage = compute_guard_coverage(pattern.guard, value_type)
            pattern_guard_coverage = intersection(pattern_coverage, guard_coverage)
            total_coverage = union(total_coverage, pattern_guard_coverage)
        else:
            // Unguarded pattern: covers all matching values
            pattern_coverage = compute_pattern_coverage(pattern.pattern, value_type)
            total_coverage = union(total_coverage, pattern_coverage)
        end if
    end for
    
    // Check if coverage is complete
    if total_coverage == Domain(value_type):
        return EXHAUSTIVE
    else:
        uncovered = difference(Domain(value_type), total_coverage)
        return NOT_EXHAUSTIVE(uncovered)
    end if
end function
```

**Rule 6: Guard Coverage Computation**

For a guard expression `G`, the guard coverage is:

```
GuardCoverage(G) = { v | G(v) evaluates to true }
```

**Guard Expression Evaluation:**

Guard expressions can contain any valid Silica expression, including:
- Arithmetic operations: `n > 0`, `x + y < 100`
- Comparison operations: `n == 42`, `str != ""`
- Logical operations: `n > 0 and n < 100`, `x or y`
- Function calls: `is_positive(n)`, `check_valid(value)`

**Practical Guard Exhaustiveness Examples:**

**Example 1: Integer Range Guards**

```silica
fn process_number(n: int64) -> int64 {
    case n of {
        n: int64 if n < 0 -> -1           // Negative numbers
        n: int64 if n >= 0 and n < 100 -> n * 2  // Range [0, 100)
        n: int64 if n >= 100 -> n + 100   // Range [100, infinity)
        _: int64 -> 0                     // Required trailing catch-all (nothing is left over here, but the arm is still required)
    }
}
```

This case expression is accepted because it ends with the catch-all arm:
- First pattern covers all negative values (`n < 0`)
- Second pattern covers range [0, 100) (`n >= 0 and n < 100`)
- Third pattern covers range [100, infinity) (`n >= 100`)
- The trailing `_: int64` arm is required for every integer case, whether or not the guards happen to cover every value

**Example 2: Guard Exhaustiveness with Catch-All**

```silica
fn process_with_guard(x: int64) -> int64 {
    case x of {
        x: int64 if x > 0 -> x * 2        // Positive numbers only
        x: int64 if x < 0 -> x * -1       // Negative numbers only
        _: int64 -> 0                     // Catch-all: covers x == 0
        // Accepted: the case ends with a catch-all arm
    }
}
```

This case expression is accepted because it ends with a catch-all arm:
- First pattern covers positive values (`x > 0`)
- Second pattern covers negative values (`x < 0`)
- Catch-all pattern covers zero (`x == 0`) and everything else

**Example 3: Missing Catch-All Arm (Error Case)**

```silica
fn incomplete_guards(x: int64) -> int64 {
    case x of {
        x: int64 if x > 0 -> x * 2        // Positive numbers
        x: int64 if x < 0 -> x * -1      // Negative numbers
        // ERROR E2008: the case has no catch-all arm; add `_: int64 -> ...` as the last arm
    }
}
```

**Example 4: Guard Exhaustiveness with Function Calls**

```silica
fn is_even(n: int64) -> boolean {
    (n % 2) == 0
}

fn process_even_odd(n: int64) -> int64 {
    case n of {
        n: int64 if is_even(n) -> n / 2      // Even numbers
        n: int64 if not is_even(n) -> n * 3 + 1  // Odd numbers
        _: int64 -> 0                         // Required trailing catch-all
    }
}
```

**Note**: Guards, including guards that call functions, never replace the trailing catch-all arm. Even though `is_even(n)` and `not is_even(n)` are complementary, the case still ends with `_: int64`.

**Example 5: Complex Guard Conditions**

```silica
fn categorize_age(age: int64) -> string {
    case age of {
        age: int64 if age < 0 -> "invalid"           // Negative ages
        age: int64 if age >= 0 and age < 13 -> "child"     // [0, 13)
        age: int64 if age >= 13 and age < 18 -> "teen"     // [13, 18)
        age: int64 if age >= 18 and age < 65 -> "adult"    // [18, 65)
        age: int64 if age >= 65 -> "senior"          // [65, infinity)
        _: int64 -> "unknown"                        // Required trailing catch-all
    }
}
```

**Example 6: Overlapping Guards**

```silica
fn overlapping_guards(x: int64) -> int64 {
    case x of {
        x: int64 if x > 10 -> x * 2        // x > 10
        x: int64 if x > 5 -> x + 1         // x > 5 (overlaps with x > 10)
        _: int64 -> 0                      // Catch-all for x <= 5
        // Accepted: overlapping guards are allowed, the catch-all arm covers the remainder
    }
}
```

**Note**: Overlapping guards are allowed - the first matching guard is used. The trailing catch-all arm is what the compiler requires.

**Example 7: Boolean Exhaustiveness**

```silica
fn process_boolean(b: boolean) -> int64 {
    case b of {
        b: boolean if b == true -> 1          // true case
        b: boolean if b == false -> 0         // false case
        // Exhaustive: covers all boolean values
    }
}
```

**Alternative (simpler) for booleans:**

```silica
fn process_boolean_simple(b: boolean) -> int64 {
    case b of {
        true -> 1
        false -> 0
        // Exhaustive: pattern matching without guards covers all boolean values
    }
}
```

**Example 8: Missing Catch-All Error Message**

When a case over an integer type or `string` has no catch-all arm, the compiler reports E2008. For the source of Example 3 (saved as `example.silica`), the `case` keyword is at line 2, column 5, byte offset 46:

```
❌ Compilation error: 
TypeError error at 
example.silica
 line: 2
 column: 5
E2008

case over int64 has no catch-all arm; add `_: int64 -> ...` as the last arm
See specification: spec:sect3.6.3

<!-- SILICA-ERROR-METADATA
errorCode: E2008
errorType: error
file: example.silica
line: 2
column: 5
offset: 46
specSection: sect3.6.3
-->
```

The error is raised because:
- The case matches an `int64` scrutinee, so its last arm must be `_: int64 -> ...`
- The two guarded arms (`x > 0`, `x < 0`) do not count as a catch-all, even where together they cover most values
- Adding `_: int64 -> 0` as the last arm fixes it

**Example 4: Complex Guard Conditions**

```silica
fn complex_guards(n: int64) -> string {
    case n of {
        n: int64 if n < 0 -> "negative"
        n: int64 if n == 0 -> "zero"
        n: int64 if n > 0 and n <= 10 -> "small positive"
        n: int64 if n > 10 and n <= 100 -> "medium positive"
        n: int64 if n > 100 -> "large positive"
        _: int64 -> "zero or negative"   // Required trailing catch-all
    }
}
```

This case expression is accepted because it ends with a catch-all arm. The guards cover the ranges (-infinity, 0), [0, 0], (0, 10], (10, 100], (100, infinity), but the trailing `_: int64` arm is still required.

**Example 5: Guard with Pattern and Type Matching**

```silica
fn guarded_pattern_matching(msg: Message) -> int {
    case msg of {
        AllocateMsg {size} if size > 0 and size < 1000 -> size * 2
        AllocateMsg {size} if size >= 1000 -> size
        AllocateMsg {size} if size <= 0 -> 0
        PrintMsg {text} if text != "" -> length_chars(text)
        PrintMsg {text} if text == "" -> 0
        _: Message -> -1
        // Sum-type arms are listed per variant; the catch-all here is optional
    }
}
```

This case expression is exhaustive because:
- `AllocateMsg` variants covered by three guards (size > 0 and < 1000, size >= 1000, size <= 0)
- `PrintMsg` variants covered by two guards (text != "", text == "")
- Catch-all covers any other Message variants

**Example 6: Guard Edge Cases**

```silica
fn guard_edge_cases(n: int64) -> int64 {
    case n of {
        n: int64 if n == 0 -> 0           // Exact match
        n: int64 if n != 0 -> n * 2       // All other values
        _: int64 -> 0                     // Required trailing catch-all
    }
}
```

This case expression is accepted because it ends with a catch-all arm:
- First pattern covers exactly zero (`n == 0`)
- Second pattern covers all non-zero values (`n != 0`)
- The catch-all arm is still required, even though the two guards are complementary

**Example 7: Guard Performance Implications**

Guards are evaluated at runtime, and complex guards may impact performance:

```silica
fn performance_aware_guards(x: int64) -> int64 {
    case x of {
        // Simple guard: fast evaluation (single comparison)
        x: int64 if x < 0 -> -1
        
        // Complex guard: slower evaluation (multiple comparisons)
        x: int64 if x >= 0 and x < 100 and is_prime(x) -> x * 2
        
        // Catch-all: fastest (no guard evaluation)
        _: int64 -> 0
    }
}
```

Performance considerations:
- Simple guards (`x < 0`) evaluate in 1-2 cycles
- Complex guards (`x >= 0 and x < 100 and is_prime(x)`) evaluate in 10-100+ cycles depending on function calls
- Catch-all patterns have no guard evaluation overhead

**Example 8: Guard Exhaustiveness with Boolean Patterns**

```silica
fn boolean_guards(b: boolean) -> int {
    case b of {
        b: boolean if b == true -> 1         // Redundant guard (pattern already matches true)
        b: boolean if b == false -> 0        // Redundant guard (pattern already matches false)
        // Exhaustive but redundant: guards are unnecessary for boolean patterns
    }
}
```

For boolean patterns, guards are often redundant:
- `b: boolean if b == true` is equivalent to `true ->`
- `b: boolean if b == false` is equivalent to `false ->`
- Guards are useful when combining with other conditions

**Example 9: Guard Exhaustiveness Checking Algorithm**

The compiler uses the following algorithm to check guard exhaustiveness:

```pseudocode
function check_guard_exhaustiveness(value_type, patterns):
    // Build coverage sets for each pattern
    coverage_sets = []
    
    for each pattern in patterns:
        if is_catch_all(pattern):
            // Catch-all covers everything
            return EXHAUSTIVE
        else if has_guard(pattern):
            // Compute guard coverage
            pattern_coverage = compute_pattern_coverage(pattern.pattern, value_type)
            guard_coverage = compute_guard_coverage(pattern.guard, value_type)
            pattern_guard_coverage = intersection(pattern_coverage, guard_coverage)
            coverage_sets.append(pattern_guard_coverage)
        else:
            // Unguarded pattern covers all matching values
            pattern_coverage = compute_pattern_coverage(pattern.pattern, value_type)
            coverage_sets.append(pattern_coverage)
        end if
    end for
    
    // Check if union covers all values
    total_coverage = union_all(coverage_sets)
    if total_coverage == Domain(value_type):
        return EXHAUSTIVE
    else:
        uncovered = difference(Domain(value_type), total_coverage)
        return NOT_EXHAUSTIVE(uncovered)
    end if
end function
```

**Example 10: Common Guard Patterns**

Common guard patterns (every integer case ends with a catch-all arm):

```silica
// Pattern 1: Range partitioning
case n of {
    n: int64 if n < 0 -> ...
    n: int64 if n >= 0 and n < 100 -> ...
    n: int64 if n >= 100 -> ...
    _: int64 -> ...
}

// Pattern 2: Equality partitioning
case x of {
    x: int64 if x == 0 -> ...
    x: int64 if x != 0 -> ...
    _: int64 -> ...
}

// Pattern 3: Guarded + catch-all
case x of {
    x: int64 if x > 0 -> ...
    _: int64 -> ...  // Covers x <= 0
}

// Pattern 4: Multiple conditions
case msg of {
    AllocateMsg {size} if size > 0 -> ...
    AllocateMsg {size} if size <= 0 -> ...
    _: Message -> ...
}
```
- Pattern-matched variables: Variables bound in the pattern can be used in guards
- Nested expressions: Complex expressions combining multiple operations

**Conservative Guard Coverage Algorithm:**

The compiler uses a conservative approach to compute guard coverage:

```pseudocode
function compute_guard_coverage(guard_expr, value_type):
    // Initialize coverage set
    coverage = empty_set()
    
    // Analyze guard expression structure
    case guard_expr of:
        // Simple comparisons: can analyze statically
        comparison_op(pattern_var, literal):
            if comparison_op == ">" or ">=":
                coverage = { v | v > literal }
            else if comparison_op == "<" or "<=":
                coverage = { v | v < literal }
            else if comparison_op == "==":
                coverage = { literal }  // Exact match
            else if comparison_op == "!=":
                coverage = Domain(value_type) \ { literal }  // All except literal
            end if
        
        // Function calls: conservative assumption
        function_call(func_name, args):
            // Cannot statically determine coverage for arbitrary functions
            // Assume function may not cover all cases
            coverage = unknown_coverage()  // Conservative: assume partial coverage
        
        // Logical operations: combine coverage sets
        logical_and(guard1, guard2):
            coverage1 = compute_guard_coverage(guard1, value_type)
            coverage2 = compute_guard_coverage(guard2, value_type)
            coverage = intersection(coverage1, coverage2)  // Both must be true
        
        logical_or(guard1, guard2):
            coverage1 = compute_guard_coverage(guard1, value_type)
            coverage2 = compute_guard_coverage(guard2, value_type)
            coverage = union(coverage1, coverage2)  // Either can be true
        
        logical_not(guard1):
            coverage1 = compute_guard_coverage(guard1, value_type)
            coverage = difference(Domain(value_type), coverage1)  // Complement
        
        // Arithmetic operations: conservative assumption
        arithmetic_op(expr1, expr2):
            // Cannot statically determine coverage for complex arithmetic
            coverage = unknown_coverage()  // Conservative: assume partial coverage
        
        // Default: unknown coverage
        default:
            coverage = unknown_coverage()  // Conservative: assume partial coverage
    end case
    
    return coverage
end function
```

**Unknown Coverage Handling:**

When guard coverage cannot be determined statically (e.g., function calls, complex arithmetic), the compiler treats the guard as having `unknown_coverage()`. This means:

- **Exhaustiveness Check**: Guards with unknown coverage do not contribute to exhaustiveness verification
- **Catch-All Requirement**: A catch-all pattern (`_: type`) is required when guards have unknown coverage
- **Conservative Safety**: The compiler assumes guarded patterns may not cover all cases

**Function Calls in Guards:**

Any Silica function can be used in guard expressions. Function calls in guards are handled conservatively:

```silica
fn is_positive(x: int64) -> boolean {
    x > 0
}

fn categorize(x: int64) -> string {
    case x of {
        n: int64 if is_positive(n) -> "positive";  // Function call in guard
        n: int64 if n < 0 -> "negative";
        _: int64 -> "zero"  // Required: catch-all for unknown coverage
    }
}
```

**Guard Coverage Examples:**

**Example 1: Simple Comparison (Known Coverage)**
```silica
case x of {
    n: int64 if n > 0 -> n * 2;      // Coverage: {1, 2, 3, ...}
    n: int64 if n < 0 -> -n * 2;     // Coverage: {..., -3, -2, -1}
    _: int64 -> 0                    // Coverage: {0} (exhaustive)
}
```
Coverage analysis: `{n > 0} ∪ {n < 0} ∪ {0} = Domain(int64)` ✓ Exhaustive

**Example 2: Function Call (Unknown Coverage)**
```silica
fn check_valid(n: int64) -> boolean {
    // Complex logic that cannot be statically analyzed
    n % 2 == 0 and n > 10
}

case x of {
    n: int64 if check_valid(n) -> n;  // Unknown coverage
    _: int64 -> 0                     // Required: catch-all
}
```
Coverage analysis: `unknown_coverage() ∪ Domain(int64) = Domain(int64)` ✓ Exhaustive (catch-all covers all)

**Example 3: Multiple Guards (Combined Coverage)**
```silica
case x of {
    n: int64 if n > 100 -> "large";           // Coverage: {101, 102, ...}
    n: int64 if n > 10 and n <= 100 -> "medium";  // Coverage: {11, 12, ..., 100}
    n: int64 if n > 0 and n <= 10 -> "small";     // Coverage: {1, 2, ..., 10}
    _: int64 -> "zero or negative"            // Coverage: {0, -1, -2, ...}
}
```
Coverage analysis: `{n > 100} ∪ {n > 10 and n <= 100} ∪ {n > 0 and n <= 10} ∪ {rest} = Domain(int64)` ✓ Exhaustive

**Guard Exhaustiveness Verification:**

The exhaustiveness checker verifies guards as follows:

1. **Compute Coverage**: For each guarded pattern, compute `Coverage(P, G)`
2. **Handle Unknown Coverage**: If `Coverage(P, G) = unknown_coverage()`, the guarded arm contributes nothing to coverage
3. **Integer and string cases**: Require the trailing catch-all arm (E2008 if absent); the coverage union is not consulted
4. **Boolean, atom and sum-type cases**: Verify the union equals `Domain(T)` or a catch-all pattern exists

**Note**: For integer and string cases the trailing catch-all arm is always required; guard coverage never substitutes for it.

**Rule 7: Integer and String Cases Require a Catch-All Arm**

For a case over an integer type or `string`, with or without guards:

1. **Catch-All Arm Required**: The last arm must be a catch-all pattern `_: T`, typed with the scrutinee's type
2. **No Arm Per Value**: Integer cases need no arm per value; the catch-all covers every value not matched earlier
3. **Guards Do Not Count**: Complete guard coverage of the integers does not replace the catch-all arm
4. **Error**: A case without the trailing catch-all arm is rejected with E2008

**Example: Accepted Integer Case**

```silica
case x of {
    n: int64 if n > 0 -> expr1;    // Covers positive integers
    n: int64 if n < 0 -> expr2;    // Covers negative integers
    _: int64 -> expr3               // Covers zero (catch-all)
}
```

**Example: Rejected Integer Case (E2008)**

```silica
case x of {
    n: int64 if n > 0 -> expr1;
    n: int64 if n < 0 -> expr2;
    // ERROR E2008: no catch-all arm; add `_: int64 -> ...` as the last arm
}
```

An integer case whose guards happen to cover every value (for example `n >= 0` and `n < 0`) is rejected in the same way.

**Rule 8: Boolean Guard Exhaustiveness**

For boolean types, guards can be exhaustive:

```silica
case x of {
    true if condition1 -> expr1;
    true if condition2 -> expr2;
    false -> expr3;
}
```

**Coverage Analysis:**

```
Coverage(true if condition1) = {true} ∩ {v | condition1(v)} = {true} if condition1(true)
Coverage(true if condition2) = {true} ∩ {v | condition2(v)} = {true} if condition2(true)
Coverage(false) = {false}

// If condition1(true) or condition2(true) is true, then true is covered
// If condition1(true) and condition2(true) are both false, then true is not covered
```

**Rule 9: Overlapping Guard Coverage**

When guards overlap, the first matching pattern wins:

```silica
case x of {
    n: int64 if n > 100 -> expr1;   // Covers {101, 102, ...}
    n: int64 if n > 10 -> expr2;     // Covers {11, 12, ..., 100, 101, ...}
    // First pattern matches first, so {101, 102, ...} goes to expr1
    // {11, 12, ..., 100} goes to expr2
    _: int64 -> expr3                // Covers {..., 10}
}
```

**Coverage Analysis:**

```
Coverage(n: int64 if n > 100) = {101, 102, ...}
Coverage(n: int64 if n > 10) = {11, 12, ..., 100}  // Excluding {101, 102, ...} (already matched)
Coverage(_: int64) = {..., 10}

Total Coverage = {101, 102, ...} ∪ {11, 12, ..., 100} ∪ {..., 10} = Domain(int64)
```

**Result**: EXHAUSTIVE (with overlapping guards)

**Formal Exhaustiveness Theorem:**

For `boolean`, atom and sum-type scrutinees, a case expression `case e of { P1 if G1 -> E1; ...; Pn -> En }` is exhaustive if and only if:

```
∀v ∈ Domain(T). ∃i ∈ {1, ..., n}. (v matches Pi) ∧ (Gi(v) = true ∨ Gi is absent)
```

where `T` is the type of `e`, `Pi` are patterns, and `Gi` are guard expressions (or `true` if absent). For integer and `string` scrutinees the condition is instead syntactic: the last arm is `_: T` (E2008 otherwise).

**Example - Accepted with guards:**
```silica
fn classify(x: int64) -> string {
    case x of {
        n: int64 if n > 0 -> "positive";
        n: int64 if n < 0 -> "negative";
        _: int64 -> "zero"  // Catch-all covers zero and any other unmatched cases
    }
}
```
This is accepted because it ends with a catch-all arm:
- Positive integers are covered by `n: int64 if n > 0`
- Negative integers are covered by `n: int64 if n < 0`
- Zero and all other cases are covered by `_: int64`

**Example - Rejected (missing catch-all, E2008):**
```silica
fn classify(x: int64) -> string {
    case x of {
        n: int64 if n > 0 -> "positive";
        n: int64 if n < 0 -> "negative";
        // ERROR E2008: no catch-all arm; add `_: int64 -> ...` as the last arm
    }
}
```

**Example - Accepted with overlapping guards:**
```silica
fn categorize(x: int64) -> string {
    case x of {
        n: int64 if n > 100 -> "large";
        n: int64 if n > 10 -> "medium";  // Covers 11-100 (overlaps with n > 100, but first match wins)
        n: int64 if n > 0 -> "small";    // Covers 1-10
        _: int64 -> "zero or negative"   // Covers 0 and negative
    }
}
```
This is accepted because it ends with a catch-all arm:
- Values > 100 are covered by the first branch
- Values 11-100 are covered by the second branch (first match wins)
- Values 1-10 are covered by the third branch
- Values <= 0 are covered by the catch-all

**Guard Evaluation Order and Semantics:**

Guard evaluation follows a strict order that ensures predictable behavior and efficient execution:

**Evaluation Sequence:**

1. **Pattern Matching First**: Pattern matching is always attempted before guard evaluation
   - The compiler first checks if the value matches the pattern structure
   - If pattern matching fails, the guard is never evaluated
   - Pattern variables are bound only if pattern matching succeeds
   
2. **Guard Evaluation After Pattern Match**: Guards are evaluated only after pattern matching succeeds
   - Guards can use variables bound by pattern matching
   - Guard evaluation occurs in the context where pattern variables are available
   - Guard expressions have access to all pattern-bound variables
   
3. **Guard Result Determines Branch Selection**: Branch selection depends on guard evaluation result
   - If guard evaluates to `true`, the branch is taken and expression is evaluated
   - If guard evaluates to `false`, matching continues to the next branch
   - Guard evaluation is deterministic - same value and guard always produce same result
   
4. **Short-Circuit Behavior**: Guard evaluation uses short-circuit evaluation for logical operations
   - Logical `and` operations short-circuit on first `false` value
   - Logical `or` operations short-circuit on first `true` value
   - Logical `not` operations evaluate their operand completely
   
5. **Catch-All Pattern Evaluation**: Catch-all patterns are evaluated only when no previous pattern matches or all guards fail
   - Catch-all patterns are reached when pattern matching fails for all previous patterns
   - Catch-all patterns are also reached when pattern matching succeeds but all guards evaluate to `false`
   - Catch-all patterns never have guards (they match all values by definition)

**Guard Evaluation Guarantees:**

The compiler and runtime provide the following guarantees for guard evaluation:

- **Deterministic Evaluation**: Guards are evaluated deterministically - same inputs produce same outputs
- **No Side Effects Required**: Guards should be pure expressions without side effects (side effects are allowed but not recommended)
- **Exception Handling**: If guard evaluation raises an exception, the exception propagates normally (does not fall through to next pattern)
- **Performance**: Guard evaluation is optimized - expensive guards may be hoisted or optimized by the compiler

**Guard Evaluation Examples:**

**Example 1: Simple Guard Evaluation**
```silica
case x of {
    n: int64 if n > 0 -> n * 2;    // Pattern matches, guard evaluates n > 0
    n: int64 if n < 0 -> -n * 2;   // Pattern matches, guard evaluates n < 0
    _: int64 -> 0                   // Catch-all: reached if n == 0
}
```
Evaluation order for `x = 5`:
1. Pattern `n: int64` matches, binds `n = 5`
2. Guard `n > 0` evaluates to `true`
3. Branch taken, expression `n * 2` evaluates to `10`

**Example 2: Guard with Short-Circuit Evaluation**
```silica
case x of {
    n: int64 if n > 0 and n < 100 -> "small positive";
    n: int64 if n >= 100 -> "large";
    _: int64 -> "other"
}
```
Evaluation order for `x = -5`:
1. Pattern `n: int64` matches, binds `n = -5`
2. Guard `n > 0 and n < 100` evaluates:
   - `n > 0` evaluates to `false`
   - Short-circuit: `n < 100` is not evaluated
   - Guard result: `false`
3. Matching continues to next pattern
4. Pattern `n: int64` matches, binds `n = -5`
5. Guard `n >= 100` evaluates to `false`
6. Matching continues to catch-all
7. Catch-all pattern matches, expression evaluates to `"other"`

**Example 3: Guard with Function Calls**
```silica
fn is_valid(n: int64) -> boolean {
    n > 0 and n < 1000
}

case x of {
    n: int64 if is_valid(n) -> "valid";
    _: int64 -> "invalid"
}
```
Evaluation order for `x = 500`:
1. Pattern `n: int64` matches, binds `n = 500`
2. Guard `is_valid(n)` evaluates:
   - Function `is_valid(500)` is called
   - Function evaluates `500 > 0 and 500 < 1000` → `true`
   - Guard result: `true`
3. Branch taken, expression evaluates to `"valid"`

**Guard Evaluation Performance:**

Guard evaluation performance characteristics:

- **Pattern Match Cost**: Pattern matching cost depends on pattern complexity (O(1) for simple patterns, O(depth) for nested patterns)
- **Guard Evaluation Cost**: Guard evaluation cost depends on guard expression complexity (O(1) for simple comparisons, O(n) for function calls)
- **Short-Circuit Optimization**: Short-circuit evaluation minimizes guard evaluation cost when possible
- **Compiler Optimization**: Compiler may optimize guard evaluation through hoisting, common subexpression elimination, and other optimizations

**Cross-References:**
- See Section 3.6.5 (AArch64-Specific Pattern Matching Optimizations) for guard evaluation optimizations
- See Section 3.6.4 (Pattern Compilation Strategy) for guard compilation strategies
- See Section 7.5 (Logical Expressions) for logical operator semantics used in guards
- See Section 3.6.5 (AArch64-Specific Pattern Matching Optimizations) for register allocation in guarded pattern matching
- See Section 3.6.3 (Exhaustiveness Checking) for formal exhaustiveness rules

**Exhaustiveness Algorithm:**

The compiler performs exhaustiveness checking as follows:

1. **Collect all patterns**: Identify all patterns in the case expression
2. **Identify uncovered values**: For each pattern type, determine which values are not covered
3. **Check guard coverage**: For boolean, atom and sum-type patterns with guards, verify that guards cover all cases or a catch-all exists. Integer and `string` cases are not checked this way: they require the trailing catch-all arm (E2008)
4. **Verify completeness**: Ensure all possible values are covered by either:
   - A pattern without guards
   - A pattern with a guard that evaluates to `true` for that value
   - A catch-all pattern

**Formal Exhaustiveness Judgment:**

```
exhaustive(case e of { p1 if g1 -> e1; ...; pn if gn -> en; _ -> e_default }, T)
```

This judgment holds when:
- All values of type `T` are covered by patterns `p1 ... pn` or the catch-all pattern
- For each value `v` of type `T`:
  - Either `v` matches some `pi` and `gi` evaluates to `true` for `v`
  - Or `v` matches no `pi`, or all matching `pi` have `gi` evaluating to `false`, and the catch-all pattern exists

**Syntax errors in `case`.** A `case` writes `of` after its scrutinee (**E1073**). A case arm that holds several statements is wrapped in `{ ... }` (**E1064**). A `sequence ... produces pure ... end` block is not written directly after `->` in an arm; wrap the arm in `{ ... }` (**E1057**).

#### 3.3.4 List Pattern Matching

Lists support pattern matching with explicit element type annotations. The pattern matching syntax for lists is:

```silica
case list_expression of {
    []: List[ElementType] -> expression;                    // Empty list pattern
    [head: ElementType, tail: List[ElementType]] -> expression;  // Non-empty pattern
    _: List[ElementType] -> expression;                     // Catch-all pattern
}
```

**Pattern Matching Rules:**

1. The `ElementType` in the pattern must match the list's element type exactly
2. Pattern matching is exhaustive - all cases must be covered
3. The `head` variable has type `ElementType` (the list's element type)
4. The `tail` variable has type `List[ElementType]` with the same element type
5. All patterns must explicitly specify `List[ElementType]` or `List[ElementType, Space]` - `List` alone is not valid; pattern list types must **match** the scrutinee and any function parameters or variables in the same `case` arm (see §4.2.4 **Uniform list types**)
6. The non-empty pattern matches a list with at least one element, binding the first element to `head` and the remaining elements to `tail`

**Examples:**

```silica
// Pattern matching on list of strings
case my_strings: List[string] of {
    []: List[string] -> "empty";
    [first: string, rest: List[string]] -> first;
    _: List[string] -> "other";
}

// Pattern matching on list of functions
case my_functions: List[(int64 -> int64)] of {
    []: List[(int64 -> int64)] -> fn(x: int64) -> int64 { 0 };
    [f: (int64 -> int64), rest: List[(int64 -> int64)]] -> f;
    _: List[(int64 -> int64)] -> fn(x: int64) -> int64 { x };
}

// Recursive list processing
fn sum_list(list: List[int64]) -> int64 {
    case list of {
        []: List[int64] -> 0;
        [head: int64, tail: List[int64]] -> head + sum_list(tail);
        _: List[int64] -> 0;
    }
}

// Building lists recursively
fn build_list(count: int64) -> List[int64] {
    case count of {
        0: int64 -> empty[int64]();
        n: int64 -> {
            rest: List[int64] <- build_list(n - 1);
            prepend[int64](n, rest)
        };
        _: int64 -> empty[int64]();
    }
}
```

#### 3.3.5 Conditional logic: `if` only in case guards

Silica has **no** standalone conditional expression or statement using `if` with `else`, and **no** `if` … `then` … `else` expression form. Independent `if`/`else` is not part of the language surface.

The keyword **`if`** appears **only** in **case branch guards**, after a pattern and before `->`:

```
case_branch ::= pattern ["if" expression] "->" expression ";"
```

The guard expression must have type `boolean`. It is evaluated only after the pattern matches; the branch runs only if the guard is `true`.

To branch on a condition (for example a comparison), use a **`case`** on a boolean or on the scrutinee you are dispatching on, with as many branches as needed. For example, instead of a hypothetical `if`/`else` on `divisor == 0`, write:

```silica
case divisor == 0 of {
    true -> -1;
    false -> 100 / divisor
}
```

Use additional patterns, guards, or nested `case` expressions for more structure. Implementations may lower guards to efficient control flow internally; that does not add `if`/`else` as user-facing syntax.

Using `if` outside a case-arm guard is **E1066**: branch with `case ... of { ... }`.

#### 3.3.6 Function Literals
```
function_literal ::= "fn" parameter_list "->" type "{" statement_list "}"
```

The return type is required and is written with `->`, as in a function declaration. A literal without one is
rejected (error E1071); its type is not inferred.

Example:
```silica
fn(x: int, y: int) -> int { x + y }
fn(msg: Message) -> atom {
    sequence proc[device_io]
        print(msg)
    produces
        pure :ok
    end
}
```

**Implementation status (2026-10-16).** Closure environments are not implemented. A function literal may capture (use) a binding of its enclosing scope only when the compiler can see that the binding holds an integer literal where the literal is written: a binding of an integer type (`int8` to `int64`, `uint8` to `uint64`) whose value is an integer literal, as in `n: int64 <- 3`. The literal's value is built into a small wrapper function, so the capturing literal can then be bound to a name, passed as an argument, called, or sent as the message of a `call` or `cast` (trial `actors_addition/actor_message_capturing_fn_literal`). Capturing anything else is rejected with error E1072: a function parameter, a computed value (`m: int64 <- n * 2`), a binding of a non-integer literal (a float, boolean, string or atom), a name that a later binding or a case pattern rebinds, or a formal of an enclosing function literal. Pass such a value to the literal as a parameter instead. A capturing literal cannot be returned from the function that owns the captured bindings either: that is rejected with E1067. The examples in §3.4.1 that return a capturing literal (`make_multiplier`, `create_function_tuple`) show the intended design and are rejected today.

A function literal that captures a local binding may not be returned from the function that owns the binding: **E1067**. Closure environments are not supported, so pass the values as parameters. A literal may capture only names bound to integer literals (E1072, §3.10).

#### 3.3.7 Struct Literals
Record values are written only as struct literals—there is no separate named `struct` declaration form (§3.4.2).

```
struct_literal ::= "{" field_initializer {"," field_initializer} "}"
                 | identifier "{" [field_initializer {"," field_initializer}] "}"

field_initializer ::= identifier ":" expression
```

Examples:
```silica
{ x: 42, y: 23 }
Point { x: 10, y: 20 }
```

The form `identifier "{" … "}"` is a **value** (a struct literal with a leading name where permitted by the grammar), not a type declaration. Anonymous struct literals `{ … }` are the usual form for inline record values that match an inline record type.

A field whose value has another type than the field's declared type is **E2003** (`field has type string, expected int64`). A field the type does not have is E2005 (`no field val on this type`).

#### 3.3.8 Field Access
```
field_access ::= expression "." identifier
```

Example:
```silica
point.x
point.y
```

#### 3.3.9 Tuple Literals
```
tuple_literal ::= "(" expression {"," expression} ")"
```

Example:
```silica
(1, 2, 3)
(42, "hello")
```

#### 3.3.10 Constructor Calls
```
constructor_call ::= identifier "::" identifier ["(" expression ")"]
```

**Note:** Sum-type variants are constructed **without** a type-name qualifier (e.g. `Some(42)`, `None`); there are no custom type names to place before `::` (§3.4.2). The `::` form remains available where the grammar uses module or namespace qualification, not for user-defined type aliases.

Example:
```silica
Some(42)
Ok(100)
```

**Note**: Constructor calls do not use generic type parameters. The enclosing **inline** sum type (e.g. `Some(int) | None`, `Ok(int) | Error(string)`) is determined from the context of the expression—there is no separate type name to qualify (§3.4.2).

#### 3.3.11 Cast Expressions
```
cast_expression ::= "cast" "(" expression "," expression ")"
```

Example:
```silica
cast(actor_ref, message)
```

#### 3.3.12 Sequence Expressions
```
sequence_expression ::= "sequence" ["proc" "[" effect_list "]"] {statement} "produces" "pure" expression "end"
statement          ::= pattern "<-" expression ";"
                     | expression ";"
```

A sequence block runs steps in order and returns a value. The `produces` keyword marks the result boundary; `pure` asserts the returned expression introduces no new effects. Effectful sequences must declare effects: `sequence proc[ε]`.

Example (effect-free):
```silica
fn main() -> int64 {
    sequence
        p: Point <- Point { x: 10, y: 20 };
        result: int64 <- p.x + p.y;
    produces
        pure result
    end
}
```

Example (effectful):
```silica
fn read_and_process(path: string) -> int64 {
    sequence proc[DeviceIO]
        content: string <- read_lines(path);
        trimmed: string <- trim_leading(content);
    produces
        pure length_chars(trimmed)
    end
}
```

### 3.4 Declarations

**Declaration errors.** A function declaration starts with `fn` (**E1045**), has a return type written `-> <type>` (**E1042**), closes its parameter list with `)` (**E1065**) and has a body that parses (**E1069**, for example a call whose function name is a keyword such as `link`).

#### 3.4.1 Function Declarations
```
function_declaration ::= "fn" identifier parameter_list [":" type] "{" statement_list "}"

parameter_list ::= "(" [parameter {"," parameter}] ")"
parameter      ::= identifier ":" type
```

**Restriction: Function declarations are only allowed at the top level of a program.** Nested function declarations inside other function bodies are not permitted in Silica. This restriction ensures:

1. **Clear program structure**: All functions are visible at the module level, making dependencies and call graphs explicit
2. **Simplified compilation**: Top-level functions simplify code generation and optimization
3. **Consistent scoping**: Function names are always in the module scope, avoiding complex nested scoping rules

If you need to define a helper function that is only used within another function, you have two options:
- **Move the function to top-level**: Declare it at the module level and pass any needed context as parameters
- **Use function literals (lambdas)**: Anonymous functions created with `fn(...) { ... }` can be used within expressions and can capture variables from their enclosing scope

**Restriction: A function takes at most 8 parameters.** A function with more than 8 parameters is error E1070 (`function '<f>' has more than 8 parameters; a function takes at most 8 parameters: group related parameters into a record or a tuple`). The parser reports it. Group related parameters into a record or a tuple.

**Example - Invalid (nested function):**
```silica
fn outer() -> int {
    fn inner(x: int) -> int {  // ERROR: Nested function declarations are not allowed
        x + 1
    }
    inner(5)
}
```

**Example - Valid (top-level function):**
```silica
fn helper(x: int) -> int {
    x + 1
}

fn outer() -> int {
    helper(5)
}
```

**Example - Valid (function literal):**
```silica
fn outer() -> int {
    inner: (int) -> int <- fn(x: int) -> int { x + 1 };
    inner(5)
}
```

**Example - Function with effects:**
```silica
fn main() -> int64 {
    sequence proc[device_io, concurrency]
        echo_ref: actor_ref <- spawn(
            EchoState { received: 0 },
            fn(msg: Response, state: EchoState) -> EchoState {
                print_string("Received message: ");
                EchoState { received: state.received + 1 }
            },
            stack_policy(0, :keep_last_message)
        );
    produces
        pure 0
    end
}
```

**Function Literals and Effects:**

Function literals do not declare effects. When a function literal uses effectful operations, it must contain a sequence block that declares the required effects (e.g., `sequence proc[device_io]`).

**Syntax:**
```
function_literal ::= "fn" parameter_list "->" type "{" statement_list "}"
```

**Example - Function literal with device_io effect (effects declared on sequence inside):**
```silica
fn main() -> int {
    sequence proc[concurrency, device_io]
        echo_ref: actor_ref <- spawn(
            EchoState { received: 0 },
            fn(msg: Response, state: EchoState) -> EchoState {
                sequence proc[device_io]
                    print_string("Received message: ");
                    print_int(msg.result);
                    print_ln("");
                produces
                    pure EchoState { received: state.received + msg.result }
                end
            },
            stack_policy(0, :keep_last_message)
        );
    produces
        pure 0
    end
}
```

**Example - Function literals in compound types (tuples):**
```silica
fn create_function_tuple(x: int64) -> (fn(int64) -> int64, fn(int64) -> int64) {
    (
        fn(n: int64) -> int64 { n + x },        // Adder function
        fn(n: int64) -> int64 { n * x }         // Multiplier function
    )
}

fn apply_tuple_first_func(funcs: (fn(int64) -> int64, fn(int64) -> int64), value: int64) -> int64 {
    (f1: fn(int64) -> int64, f2: fn(int64) -> int64) <- funcs;
    part: int64 <- f1(value);
    f2(part)
}
```

**Example - Function literals passed as parameters:**
```silica
fn accept_function(func: fn(int64) -> int64, value: int64) -> int64 {
    func(value)
}

fn make_multiplier(factor: int64) -> fn(int64) -> int64 {
    fn(x: int64) -> int64 { x * factor }
}

fn main() -> int64 {
    // Pass function literal directly as parameter
    result1: int64 <- accept_function(fn(x: int64) -> int64 { x * 2 }, 10);
    
    // Create and pass a multiplier function
    tripler: fn(int64) -> int64 <- make_multiplier(3);
    result2: int64 <- accept_function(tripler, 7);
    
    result1 + result2
}
```

**Note:** If a function literal uses operations requiring effects (such as `print_string`, `print_int`, `cast`, `spawn`, etc.), it must contain a sequence block that declares those effects (e.g., `sequence proc[device_io]`). Effectful operations may not appear outside sequence blocks.

**Declaration errors.** A function has at most 8 parameters (E1070). A return type written as an OR of atoms (`:ok | ResultState`) must be a list of atom literals; an OR that mixes in a type name is E2003 (`invalid OR return type`). A return type that is a malformed inline record type is E2003. `main` returns an integer, a float or an atom (E2019, §10.3.6).

#### 3.4.1.1 Function Effect Declaration Rules

**Critical Rule: Function signatures do NOT declare effects.** All effect declarations must appear on `sequence` blocks within the function body. This applies to **all** functions, including behavior functions.

**Incorrect Syntax (not allowed in Silica):**
```silica
fn example() -> int64 proc[device_io] { ... }              // ✗ WRONG
fn behavior(msg: Msg, state: State) -> State proc[mailbox] { ... }  // ✗ WRONG
```

**Correct Syntax:**
```silica
fn example() -> int64 {
    sequence proc[device_io]
        // Implementation here
    produces
        pure result
    end
}

fn behavior(msg: Msg, state: State) -> State {
    sequence proc[concurrency]
        // Implementation here
    produces
        pure new_state
    end
}
```

**Effect Declaration Requirements:**
- Effects are declared **on the sequence block**, not on the function signature
- Each sequence block declares its own `proc[effects]` requirements
- Nested sequence blocks (e.g., inside function literals) each declare their own effects
- The function signature contains only the return type: `fn name(params) -> ReturnType`
- Effects stay inside the sequence block that declares them; they do not propagate to callers (the one exception, `register_rwr`, is in §9.3.1 rule 4)

**Example - Actor Behavior Function:**
```silica
fn counter_actor(
  msg: { command: string, reply_to: actor_ref },
  state: int64
) -> int64 {
    sequence proc[concurrency]
        new_state: int64 <- case msg of {
            {command: "inc", reply_to} -> state + 1,
            {command: "get", reply_to} -> {
                cast(reply_to, (:result, state) impl ActorMessage {});
                state
            }
        };
    produces
        pure new_state
    end
}
```

#### 3.4.1.2 Inline Functions (`inline_fn`)

A small pure function can be declared with the keyword `inline_fn` in place of `fn`, at the top level:

```silica
inline_fn mix(x: uint64, k: uint64) -> uint64 {
    (x rotl 13) bxor k
}

inline_fn twice(x: uint64, k: uint64) -> uint64 {
    mix(mix(x, k), k)
}
```

**Meaning.** The compiler replaces every call of an `inline_fn` by a copy of its body, at the SIR level, so the call costs no call frame, no argument registers and no return. The result of a program is the result it would have if the same function were an ordinary `fn`; `inline_fn` changes the cost and nothing else. The rules are:

- **Arguments are evaluated exactly once, from left to right, before the body runs**, as for an ordinary call, even when the body uses a parameter twice or not at all. An argument that prints, for example, prints once, in call order.
- **Across modules.** An exported `inline_fn` (`export mix/2;`) is inlined into the modules that call it as `module@mix(...)`. The body travels in the exporting module's `.iface` file on `inline_fn=` lines; an interface that carries no usable body for a function a program calls is E4051.
- **Also out of line.** Every `inline_fn` is emitted as an ordinary function as well, so its name may be used as a function value (`apply(mix, 5, 9)`); a call through a function value is an ordinary call.
- Everything else about a function declaration (parameters, return type, at most 8 parameters) is as in §3.4.1. An `inline_fn` has no effects: it contains no `sequence` block (E4027).

**Checked like effects: a violation is an error, never a silent fallback to an ordinary call.**

| Code | Rule |
| --- | --- |
| E4027 | The body is not pure: it holds a `sequence proc[...]` block. |
| E4028 | The function is recursive, directly or through other `inline_fn` functions; the message lists the functions in the cycle. |
| E4029 | The body, with the `inline_fn` calls inside it expanded, is larger than 200 SIR nodes. |
| E4035 | The body calls something that is not an `inline_fn`. Only operators, the `to_<integer type>` conversions and other `inline_fn` functions may be called. |
| E4050 | The body holds an operation or form that cannot be copied. A body is built from arithmetic, comparisons, bitwise operators (including `bxor`, `sar`, `rotl`, `rotr`), boolean operators, `case` whose patterns are literals, names or `_`, let bindings, and calls of other `inline_fn` functions. Strings are accepted as parameters and results (passed through or chosen by `case`), in `==` and `!=`, and as literals in the body, including literals returned by a `case` over integers; every other string operation (`concat` and the other string built-ins) is not accepted, nor is a string-literal pattern in a `case`, nor a string literal whose source text contains a raw line break (the `\n` escape inside a literal is accepted). Tuples, records, list patterns, buffer reads, sum-typed parameters, generic `inline_fn` functions and overloaded `inline_fn` functions are not accepted. |
| E4051 | A call names an `inline_fn` of another module whose `.iface` file carries no usable body for it (the `inline_fn=` record is missing or cannot be parsed). |
| E1082 | `inline_fn` is not followed by a function name (for example, it is written where a function type is expected). |


#### 3.4.1.3 Constant-Time Functions (`con_time_fn`)

A function whose body must compile to code with no conditional branch is declared with the keyword `con_time_fn` in place of `fn`, at the top level:

```silica
con_time_fn ct_min(a: uint64, b: uint64) -> uint64 {
    below: uint64 <- con_time_lt(a, b);
    con_time_select(below, a, b)
}
```

**Meaning.** A `con_time_fn` is an ordinary out-of-line function: it is called, takes a frame and returns like any `fn`, its name may be used as a function value, and it may be exported (`export ct_min/2;`) and called as `module@ct_min(...)`. The `.iface` file of the exporting module records that the function is a `con_time_fn` (a `con_time_fn=` line), so a `con_time_fn` of another module may be called from a `con_time_fn`. The keyword adds a check on the body and nothing else: the result of a call is the result the same body has as an `fn`. **Checked like effects: a violation is an error, never a silent fallback to an ordinary function.**

**What a body may hold.** Integer and boolean values only (`uint8` to `uint64`, `int8` to `int64`, `boolean`), built from:

- let bindings and names;
- arithmetic `+`, `-`, `*` on signed and unsigned integers (no arithmetic operation traps on overflow, so none branches);
- comparisons `==`, `!=`, `<`, `<=`, `>`, `>=` and `not` (they compile to flag-setting instructions that produce a value, not to a branch);
- the bitwise operators `band`, `bor`, `bxor`, `bnot`, `shl`, `shr`, `sar`, `rotl`, `rotr` (§7.3.1);
- the `to_<integer type>` conversions;
- the `con_time_eq`, `con_time_lt` and `con_time_select` builtins (§7.3.2);
- calls to other `con_time_fn` functions, in this module or another;
- calls to `inline_fn` functions, whose bodies are expanded in place first and then checked as part of the `con_time_fn`.

| Code | Rule |
| --- | --- |
| E1083 | `con_time_fn` is not followed by a function name (for example, it is written where a function type is expected). |
| E4052 | The body holds a `case`, also one that comes in with the body of an `inline_fn` it calls. Use `con_time_select`. |
| E4053 | The function is recursive, directly or through other `con_time_fn` functions; the message lists the functions in the cycle. |
| E4054 | The body uses `/` or `%`. Integer division and remainder are not constant-time operations: the time they take can depend on their operands. Use shifts, masks or `con_time_select`. |
| E4055 | The body calls something that is not a `con_time_fn`, an `inline_fn`, an allowed operator or conversion, or a `con_time_*` builtin (for example an ordinary `fn`). |
| E4056 | The body is not pure: it holds a `sequence proc[...]` block. |
| E4057 | The body uses `and` or `or`, which are short-circuit operators and compile to a branch. Combine masks with `band` and `bor`. |
| E4058 | Any other form: float values or operations, strings, tuples, records, function values, generic or overloaded `con_time_fn` functions. |

**What the compiler emits.** For an accepted body the compiler emits no conditional branch that depends on a value of the body, on any of the five targets. This is a property of the checked body and of the code the compiler emits for it; the language has no secret or public types, so which parameters hold secrets is for the caller to decide, and the check is the same for all of them. Cryptographic code is written in libraries (BEES), not in the language.

**Two facts that are public by design.**

- *Stack-growth guard.* The prologue of a `con_time_fn` that is not a leaf (one that calls another function) holds the standard stack-growth check (§15.1.2). It branches on the stack pointer only, so its timing depends on the stack depth at the call and never on a value of the body.
- *64-bit shifts on targets with 32-bit registers.* On such a target (today the ESP32-S3 and the STM32-L476RG) a `uint64` or `int64` shift or rotate (`shl`, `shr`, `sar`, `rotl`, `rotr`) is a helper whose time depends on the shift **amount**, never on the value shifted. A `con_time_fn` that applies these to a secret value must therefore use a public amount (a literal, or a value that is not secret). The compiler does not restrict amounts.

`zeroize` (§22.3.4) needs a `sequence` and is not allowed in a `con_time_fn` (E4056); call it from the ordinary function that owns the buffer.

#### 3.4.2 Types are inline only (no custom types)

Silica **does not** provide **custom types**: declarations that introduce a **new user-defined type name** are absent. There is no `type Ping = …`, no `struct Ping { … }`, and no `enum` that binds a fresh type identifier for application code. **Composite types are always structural and written inline** wherever a type is required (parameters, returns, `impl … for …`, pattern annotations, etc.): tuples `(T1, …, Tn)`, inline records `{ f1: T1, …, fn: Tn }`, tagged tuples `( :tag, T1, …)` (§3.7), lists, variants written as sum types, and combinations thereof.

**Record values (struct literals only):** Values of record type are always written as **struct literals** (§3.3.7)—for example `p: { x: int64, y: int64 } <- { x: 42, y: 23 }` or `{ x: 42, y: 23 }` in an expression. The reserved keyword `struct` does **not** begin a record type declaration; unnamed record shape is carried by inline `{ field: Type, … }` in type positions and `{ field: expression, … }` in expression positions.

**Sum types with record variants:** A sum may hold record variants with any field names and types beside atom, tuple and other record variants. A case over such a sum excludes the atom variants first, then compares the first word behind the pointer: a tuple variant's tag atom or a record variant's shape number (§3.7). A record pattern matches the first record variant whose fields it names.

The identifiers `int64`, `string`, `atom`, and other **built-in** names are predefined. **Trait implementations** attach to these **inline type expressions** via `impl fn` entries in the trait's file (§3.4.8), for example `impl { seq: int64 };` or `impl (:ping, int64);` in `actormessage.silica` (§16.3.2).

**Ill-formed:** any declaration of the form `type Name = …` or `struct Name { … }` or `enum Name { … }` as a user-defined type definition.

**Note:** Some later sections use `type … =` only as **expository shorthand** for built-in or runtime concepts, or as non-normative sketches; they are **not** valid user source for introducing names (§3.4.2). Any example that looks like a `type` alias for application data should be read as the corresponding **inline** type instead.

A named `struct` or type alias declaration is **E1047** and a named struct construction is **E1061**; write the record inline. The variants of one sum type that are records give a shared field the same type: otherwise **E2009** (`record variants of the sum type {x:int64}|{x:string} give the field x different types`). A malformed inline record type, with unbalanced braces, is E2003.

#### 3.4.3 Effect Declarations
```
effect_declaration ::= "effect" identifier "=" effect ";"
```

#### 3.4.4 Import Declarations
```
import_declaration ::= "use" module_list ";"

module_list ::= identifier {"," identifier}
```

#### 3.4.5 Export Declarations
```
export_declaration ::= "export" export_list ";"
                     | "export" "trait" identifier ";"

export_list ::= export_item {"," export_item}
export_item ::= identifier "/" integer_literal
```

The `export trait TraitName;` form appears at the top of a trait file to declare that this file defines the named trait. It is distinct from a regular function export. Methods of the trait are exported separately using the `identifier "/" integer_literal` form (e.g. `export area/1;`).

#### 3.4.6 Struct Declarations (superseded by §3.4.2)

**Note:** Silica does not use `struct` to introduce user-defined type names (§3.4.2). Record **types** use inline `{ field: T, … }`; record **values** use **struct literals** only (§3.3.7). The following grammar is **not** part of the surface language described in this specification.

```
struct_declaration ::= "struct" identifier "{" struct_fields "}" ";"

struct_fields ::= [struct_field {"," struct_field}]
struct_field  ::= identifier ":" type
```

Example (historical only):
```silica
struct Point {
    x: int,
    y: int
}
```

#### 3.4.7 Enum Declarations (superseded by §3.4.2)

**Note:** Silica does not use `enum` to introduce user-defined type names (§3.4.2). The following grammar is **not** part of the surface language described in this specification.

```
enum_declaration ::= "enum" identifier "{" enum_variants "}" ";"

enum_variants ::= enum_variant {"," enum_variant}
enum_variant  ::= identifier [variant_payload]

variant_payload ::= "(" [type {"," type}] ")"
                  | "{" struct_fields "}"
```

Examples:
```silica
enum Option {
    Some(int),
    None
}

enum Result {
    Ok(int),
    Error(string)
}

enum Message {
    Text { content: string },
    Number(int)
}
```

#### 3.4.8 Trait Declarations

A trait is declared in a file named after the trait. The filename (without `.silica`) is the trait name and module name. The file contains export declarations, a `required` block, an optional `provided` block, and `impl fn` declarations — all at the top level with no wrapping `trait Name { }` block.

**File = Trait Rule**: `shape.silica` defines the `Shape` trait and all its implementations. Other modules `use shape;` and call `shape@area(rect)`.

**Core Concepts:**
- **Provided methods**: Fully implemented methods with bodies. May call required methods via the trait's own module call (e.g. `shape@area(s)`). Can be overridden by `impl fn` declarations.
- **Required methods**: Method signatures (no body) that implementing types must provide via `impl fn`. Compile error if not implemented for a used concrete type.
- **Marker traits**: Traits with no methods — just `export trait MarkerName;`. Implementations use `impl ConcreteType;`.

**Syntax:**
```
trait_file ::= export_trait_decl {export_fn_decl} [required_section] [provided_section] {impl_fn_decl}

export_trait_decl ::= "export" "trait" identifier ";"
export_fn_decl    ::= "export" identifier "/" integer_literal ";"

required_section ::= "required" "{" required_method+ "}"
required_method  ::= "fn" identifier "(" parameter_list ")" "->" type ";"

provided_section ::= "provided" "{" provided_method+ "}"
provided_method  ::= "fn" identifier "(" parameter_list ")" "->" type "{" expression "}"

impl_fn_decl ::= "impl" "fn" identifier "(" parameter_list ")" "->" type "{" expression "}"
```

**Marker Traits** (no methods):
```
marker_trait_file ::= export_trait_decl {impl_type_decl}
impl_type_decl ::= "impl" type ";"
```

**Example — trait with required and provided:**
```silica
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

impl fn area(p: { x: int64, y: int64, radius: int64 }) -> int64 {
    p.radius * p.radius * 3
}
```

**Example — using the trait:**
```silica
// geometry_operations.silica
use shape;

export largest/2;

fn largest(s1: Shape, s2: Shape) -> boolean {
    shape@is_larger_than(s1, s2)
}
```

**Example — marker trait:**
```silica
// actormessage.silica
export trait ActorMessage;

impl (:window_event, int64);
impl (:mouse_click, int64, int64);
```

An `impl` of the `Supervisor` trait without `fn init/1` is **E2092** (§15.4.13).

#### 3.4.9 Implementation Declarations

Implementations are declared using `impl fn` at the top level of the trait's file. Each `impl fn` provides the body for a `required` method for a specific concrete type. The concrete type is determined by the parameter type — no `for TypeName` clause is needed.

**Syntax:**
```
impl_fn_decl ::= "impl" "fn" identifier "(" parameter_list ")" "->" type "{" expression "}"
```

**Rules:**
- `impl fn` declarations appear only in the trait's own file (the file named after the trait). The one exception is the built-in `DeviceDescription` trait, whose implementations are written in `device_*` modules ([silica_device_actor_specification.md](silica_device_actor_specification.md) §4.9)
- The compiler matches `impl fn name` to `required fn name/arity` by name and arity
- The concrete type of the first parameter determines which type this implementation covers
- All `required` methods must have at least one `impl fn` per concrete type, or the compiler errors
- `provided` methods do not require `impl fn` — they are inherited automatically by all implementing types
- `provided` methods may be overridden with `impl fn` using the same name

**Example:**
```silica
// comparable.silica
export trait Comparable;
export equals/2;
export less_than/2;

required {
    fn equals(a: Comparable, b: Comparable) -> boolean;
    fn less_than(a: Comparable, b: Comparable) -> boolean;
}

impl fn equals(a: { name: string, age: int64 }, b: { name: string, age: int64 }) -> boolean {
    a.name == b.name and a.age == b.age
}

impl fn less_than(a: { name: string, age: int64 }, b: { name: string, age: int64 }) -> boolean {
    a.age < b.age
}

impl fn equals(a: int64, b: int64) -> boolean {
    a == b
}

impl fn less_than(a: int64, b: int64) -> boolean {
    a < b
}
```

**`ActorMessage` implementations:** Valid forms are: (1) **postfix on the payload** — `expr impl ActorMessage {}` (§3.3, §16.3.2); (2) **type-level** — `impl ConcreteType;` in `actormessage.silica`, when reusing types. The compiler **must not** infer `ActorMessage` without explicit impl.

```
impl_marker_body ::= /* empty */ | "{" "}"
```

#### 3.4.10 Dynamic Dispatch

When a provided method calls a required method, the call is **dynamically dispatched** at runtime to the implementation's version of that method. This allows provided methods to define common logic while delegating to type-specific implementations. Inside a `provided` block, required methods are called using the trait's own module name via the `@` operator.

**Example:**

```silica
// drawable.silica
export trait Drawable;
export render/1;
export position/1;
export bounds/1;

required {
    fn position(d: Drawable) -> { x: int64, y: int64 };
    fn bounds(d: Drawable) -> { width: int64, height: int64 };
}

provided {
    fn render(d: Drawable) -> atom {
        pos: { x: int64, y: int64 } <- drawable@position(d);
        b: { width: int64, height: int64 } <- drawable@bounds(d);
        atom
    }
}

impl fn position(r: { x: int64, y: int64, width: int64, height: int64 }) -> { x: int64, y: int64 } {
    { x: r.x, y: r.y }
}

impl fn bounds(r: { x: int64, y: int64, width: int64, height: int64 }) -> { width: int64, height: int64 } {
    { width: r.width, height: r.height }
}

impl fn position(c: { center: { x: int64, y: int64 }, radius: int64 }) -> { x: int64, y: int64 } {
    c.center
}

impl fn bounds(c: { center: { x: int64, y: int64 }, radius: int64 }) -> { width: int64, height: int64 } {
    { width: c.radius * 2, height: c.radius * 2 }
}
```

```silica
// caller
use drawable;

fn draw(shape: Drawable) -> atom {
    drawable@render(shape)
}
```

When `render` executes, it calls `position` and `bounds` on the actual concrete type at runtime via `drawable@position(d)` and `drawable@bounds(d)`, allowing the same provided logic to work with different type implementations.

#### 3.4.11 Trait Method Disambiguation

Under Silica's trait system, every trait method call explicitly names the trait module using the `@` operator: `traitname@method(value)`. Because the trait name is always present at the call site, ambiguity between traits that define the same method name is impossible.

**Example — two traits with the same method name, no conflict:**
```silica
use logger;
use debugger;

fn run(tool: { name: string }) -> atom {
    logger@log(tool, "info message");
    debugger@log(tool, "debug message")
}
```

Each call unambiguously identifies its source trait. No qualified disambiguation syntax is needed.

#### 3.4.12 Type Implementation Disambiguation

**Problem: Same Trait, Different Type Implementations**

When a single trait has multiple `impl fn` declarations for different concrete types, the compiler cannot determine which implementation to use if the argument's type is ambiguous:

```silica
// display.silica
export trait Display;
export format/1;

required {
    fn format(d: Display) -> string;
}

impl fn format(n: int32) -> string { "int32: " ++ int_to_string(n) }
impl fn format(n: int64) -> string { "int64: " ++ int_to_string(n) }
```

```silica
fn test() -> string {
    // Which implementation? int32 or int64? The compiler picks int64 (rule 2 below).
    Display@format(42)
}
```

The literal `42` could be treated as `int32` or `int64`. The compiler does not reject the call and does not report
an ambiguity; it applies the selection rule below. (The trait module is named `Display`, in `Display.silica`:
an exported trait name must match its file name, E4017.)

**Resolution: Inference from the viable implementations**

An integer literal has type `int` (§10.1.2): it is unsized until context fixes it. At a trait
method call the compiler collects the implementations whose parameter type the argument can
inhabit, and:

1. **Exactly one viable implementation**: that implementation is selected and the literal takes
   its parameter type. No annotation is needed. `Shape@double_area(5)` where the only numeric
   implementation is `impl fn area(side: int32)` resolves to `int32`.
2. **More than one viable implementation, integer argument**: the call is not rejected and there is no
   ambiguity error for an integer. The compiler selects one implementation by this rule, verified against the
   compiler:
   - if an `int64` implementation is among the viable ones, it is selected (an untyped integer literal
     defaults to `int64`), whatever the order of the `impl fn` declarations;
   - otherwise the first viable implementation in declaration order is selected (with `impl fn format(n: int16)`
     declared before `impl fn format(n: int32)`, `Display@format(42)` calls the `int16` one; declared the other
     way round it calls the `int32` one).

   The rule is positional and implicit, so a program that depends on it is fragile. Bind the value to a typed
   name and pass that name to choose the implementation explicitly.
3. **Untyped float literal, two or more float widths**: a float literal without a width, or arithmetic on
   only such literals (`1.5 * 2.0`), either in parentheses (`(1.5)`), as the **first argument** of a
   module-qualified trait call whose implementations cover two or more float widths (`float16`, `float32`,
   `float64`) is ambiguous and is rejected with **E2021**. There is no default width to fall back on, so the
   compiler does not guess. The error is reported at the first argument, and the message names the widths the
   implementations cover:

   ```
   ambiguous float width: ScaledBothFloats@twice has float32 and float64 implementations; give the argument a typed binding
   ```

   (With three widths the message reads `float16, float32 and float64 implementations`.) Bind the value to a
   typed name (`y: float64 <- 1.5`) and pass the name: a typed binding still selects its matching
   implementation. When the implementations cover only **one** float width, the literal is not ambiguous and
   takes that width. This rule applies to floats only; rule 2 holds for integers.
4. **No viable implementation**: the call is rejected with the ordinary argument type error E2003, reported
   against the call's parameter type (see the sample below). There is no trait-specific error code for this case.

**Choosing an implementation explicitly (the typed form always selects the matching implementation):**
```silica
fn test() -> string {
    sequence proc[mem(normal)]
        small: int32 <- 42;
        large: int64 <- 42;
        result1: string <- Display@format(small);
        result2: string <- Display@format(large)
    produces
        pure result1
    end
}
```

**Compiler Error for a Call with No Viable Implementation:**

`Display@format("hi")` with the two numeric implementations above:

```
❌ Compilation error: 
TypeError error at 
main.silica
 line: 4
 column: 20
E2003

argument type string does not match parameter type int64 for Display@format
See specification: spec:sect6

<!-- SILICA-ERROR-METADATA
errorCode: E2003
errorType: error
file: main.silica
line: 4
column: 20
offset: 55
specSection: sect6
-->
```

The error is reported at the argument. E4001 is not used for trait calls; it is an internal code reporting a
builtin that the type checker accepted but the code generator cannot lower.

#### 3.4.13 Actor System Traits

Silica provides marker traits for the actor system. These are stdlib traits defined in their own files.

**ActorState Trait (`actorstate.silica`):**
```silica
// actorstate.silica (stdlib)
export trait ActorState;

// Types used as actor initial state must declare impl:
// impl { field1: T1, field2: T2 };
```

Types used as actor initial state in `spawn(initial_state, ...)` must implement `ActorState`. Only **inline** composite types with explicit `impl ConcreteType;` in `actorstate.silica` implement this trait — no blanket implementations for primitive types.

**ActorMessage Trait (`actormessage.silica`):**
```silica
// actormessage.silica (stdlib)
export trait ActorMessage;

// Types used as messages must declare impl:
// impl (:tag, payload_type);
```

The compiler does not yet check a sent message's type against the receiving behaviour (known limitation, §16.3.2). Types used as messages in `call()` and `cast()` must implement `ActorMessage` through **`expr impl ActorMessage {}`** (on the payload) and/or explicit type-level `impl ConcreteType;` in `actormessage.silica`. The `expr impl ActorMessage {}` postfix form is syntactic sugar that the compiler desugars to an `impl` lookup in `actormessage.silica`. The compiler does not infer `ActorMessage` from type structure alone. See §16.3.2 for tagged tuple forms.

**Trait-as-Type:**
When a trait is used directly as a type (e.g., `ActorMessage`), it represents any concrete type implementing that trait, resolved at compile time.

#### 3.4.14 Module Declarations
```
module_declaration ::= "module" identifier ";"
```

Note: Modules are typically inferred from filenames, but explicit module declarations are also supported.

Modules that declare or use outbound foreign (FFI) wrapper bindings must follow the `dangerous_*` naming and dependency rules in [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) §3.

Modules that call the device poke prims (`map_device`, `peek`, `poke`) or define device-worker behaviors must follow the `device_*` naming and dependency rules in [silica_device_actor_specification.md](silica_device_actor_specification.md) §3. A module must not depend on both a `device_*` module and a `dangerous_*` module.

### 3.5 Patterns
```
pattern ::= literal_pattern
          | atom_pattern
          | identifier_pattern
          | wildcard_pattern
          | tuple_pattern
          | record_pattern
          | variant_pattern
          | pattern_alternative

literal_pattern  ::= literal
atom_pattern     ::= atom_literal
identifier_pattern ::= identifier ":" type
wildcard_pattern  ::= "_" ":" type
tuple_pattern     ::= "(" typed_pattern {"," typed_pattern} ")"
typed_pattern     ::= identifier ":" type
record_pattern    ::= "{" identifier ":" pattern {"," identifier ":" pattern} "}"
variant_pattern   ::= identifier [pattern]
pattern_alternative ::= pattern "|" pattern {"|" pattern}
```

### 3.6 Pattern Matching Semantics

#### 3.6.1 Pattern Matching Judgment

The pattern matching judgment has the form:

```
ρ ⊢ p ⇓ v ⇒ ρ'

Where:
- ρ is the current environment
- p is the pattern to match
- v is the value to match against
- ρ' is the extended environment with pattern bindings
```

#### 3.6.2 Pattern Matching Rules

**Literal Pattern:**
```
─────────────────────────────
ρ ⊢ n ⇓ n ⇒ ρ          (integer literal match)
ρ ⊢ true ⇓ true ⇒ ρ    (boolean literal match)
ρ ⊢ false ⇓ false ⇒ ρ  (boolean literal match)
ρ ⊢ 'c' ⇓ 'c' ⇒ ρ      (character literal match)
ρ ⊢ "s" ⇓ "s" ⇒ ρ      (string literal match)
ρ ⊢ () ⇓ () ⇒ ρ        (unit literal match)
```

**Typed Identifier Pattern:**
```
ρ ⊢ x:τ ⇓ v ⇒ ρ[x → v]    (bind identifier to typed value)
  where typeof(v) ≡ τ
```

**Wildcard Pattern:**
```
ρ ⊢ _:τ ⇓ v ⇒ ρ           (match any value of type τ, no binding)
  where typeof(v) ≡ τ
```

**Note**: Wildcard patterns must include a type annotation. The pattern `_: type` matches any value of the specified type without binding it to a variable.

**Typed Tuple Pattern:**
```
ρ ⊢ x₁:τ₁ ⇓ v₁ ⇒ ρ₁    ρ₁ ⊢ x₂:τ₂ ⇓ v₂ ⇒ ρ₂    ...    ρₙ₋₁ ⊢ xₙ:τₙ ⇓ vₙ ⇒ ρₙ
  where typeof(vᵢ) ≡ τᵢ for each i
─────────────────────────────────────────────────────────────────────
ρ ⊢ (x₁:τ₁, x₂:τ₂, ..., xₙ:τₙ) ⇓ (v₁, v₂, ..., vₙ) ⇒ ρₙ
```

**Record Pattern:**
```
For each field fᵢ: pᵢ in the record pattern,
ρ ⊢ pᵢ ⇓ v.fᵢ ⇒ ρᵢ    (where ρ₀ = ρ, ρᵢ extends ρᵢ₋₁)
─────────────────────────────────────────────────────
ρ ⊢ {f₁: p₁, f₂: p₂, ..., fₙ: pₙ} ⇓ {f₁: v₁, f₂: v₂, ..., fₙ: vₙ} ⇒ ρₙ
```

**Variant Pattern:**
```
ρ ⊢ p ⇓ v ⇒ ρ'    (where Constructor(v) is the input value)
─────────────────────────────────────────────────────────────
ρ ⊢ Constructor(p) ⇓ Constructor(v) ⇒ ρ'
```

**Pattern errors.** A `case` pattern whose type is not the scrutinee's type is **E2005** (`case pattern does not match scrutinee type`); a `case` on a boolean covers `true` and `false` or has a wildcard arm. A guard that uses none of the names its pattern binds is **E2014**; move the condition before the `case`.

#### 3.6.3 Exhaustiveness Checking

Pattern matches over `boolean`, atom and sum types must be exhaustive: every value or variant must be matched, either by listing them or with a catch-all.

**Integer and string cases:** a `case` over an integer type (`int8`, `int16`, `int32`, `int64`, `uint8`, `uint16`, `uint32`, `uint64`) or `string` must **end with a catch-all arm** (`_: int64 -> ...`, typed with the scrutinee's type). Integer cases do not need an arm per value, and guards never replace the catch-all arm. A case without it is rejected with **E2008** (a type/pattern error): `case over int64 has no catch-all arm; add `_: int64 -> ...` as the last arm`. See the Example 8 error message in §3.3.3.

**Type Coverage Analysis:**
For a type τ, a set of patterns P covers τ if:
- Every possible value of type τ matches at least one pattern in P
- No pattern in P matches impossible values

**Exhaustiveness Algorithm:**
1. **Literal Types**: Integer and `string` cases require the trailing catch-all arm (E2008 otherwise); `boolean` and atom cases must cover all values
2. **Variant Types**: Check that all constructors are present
3. **Tuple/Record Types**: Check that destructuring covers all components
4. **Wildcard Patterns**: `_: type` covers all remaining cases of the specified type

**Non-Exhaustive Match Detection:**
If a match is not exhaustive, the compiler reports an error with:
- The uncovered cases

#### 3.6.4 Pattern Compilation Strategy

Pattern matching is compiled to efficient code using decision trees, jump tables, and guard evaluation. The compiler analyzes patterns to determine the most efficient compilation strategy.

**Compilation Strategies:**

The compiler selects compilation strategies based on pattern characteristics:

1. **Decision Tree Compilation**: For complex pattern matching with multiple branches
2. **Jump Table Optimization**: For dense integer/enum pattern matching
3. **Guard Compilation**: Pattern match followed by guard evaluation
4. **Exhaustiveness Checking**: Compile-time verification of pattern coverage

**Decision Tree Compilation:**

For pattern matching with multiple branches, the compiler builds a decision tree:

```silica
case x of {
    {a: int64, b: int64} -> expr1;
    {a: int64} -> expr2;
    _: RecordType -> expr3;
}
```

**Compilation Strategy:**

1. **Constructor Splitting**: First test variant constructors
2. **Field Extraction**: Extract tuple/record fields
3. **Value Testing**: Test literal values
4. **Binding Assignment**: Create environment bindings

**Optimization Techniques:**
- **Common Subexpression Elimination**: Share pattern tests across branches
- **Guard Hoisting**: Move expensive tests earlier in the tree
- **Redundancy Elimination**: Remove unreachable pattern branches
- **Backtracking Minimization**: Prefer deterministic patterns over backtracking
- **Early Exit**: Check most common patterns first
- **Type Specialization**: Generate specialized code for common types (int64, boolean, etc.)

**Jump Table Optimization:**

For dense integer or enum pattern matching, the compiler uses jump tables:

```silica
case x of {
    0 -> expr0;
    1 -> expr1;
    2 -> expr2;
    // ... many cases ...
    100 -> expr100;
    _: int64 -> default_expr;
}
```

**Compilation Strategy:**

- **Density Check**: Use jump tables when pattern density > 50% (e.g., 50+ consecutive integer values)
- **Bounds Check**: Generate bounds check before jump table access
- **Fallback**: Use decision tree for sparse patterns

**Guard Compilation:**

Patterns with guards are compiled in two phases: pattern matching followed by guard evaluation:

```silica
case x of {
    n: int64 if n > 0 -> expr1;
    n: int64 if n < 0 -> expr2;
    _: int64 -> expr3;
}
```

**Compilation Strategy:**

1. **Pattern Match First**: Match pattern structure (bind variables)
2. **Guard Evaluation**: Evaluate guard condition after pattern match succeeds
3. **Fallback**: If guard fails, continue to next pattern
4. **Catch-All**: Catch-all pattern covers all unmatched cases

**Exhaustiveness Checking Algorithm:**

The compiler verifies pattern exhaustiveness at compile time:

1. **Build Coverage Set**: Compute values covered by each pattern
2. **Check Completeness**: Verify all possible values are covered
3. **Guard Handling**: Guarded patterns don't contribute to exhaustiveness (guards may not cover all cases)
4. **Catch-All**: Catch-all patterns (`_: type`) cover all unmatched values

**Performance Characteristics:**
- **O(1)** for simple literal matches (direct branch)
- **O(1)** for jump table patterns (single indirect jump)
- **O(depth)** for nested pattern matching (decision tree traversal)
- **O(guards)** for guarded patterns (pattern match + guard evaluation)
- **Optimal Branching**: Decision tree minimizes comparisons

#### 3.6.5 AArch64-Specific Pattern Matching Optimizations

The compiler generates highly optimized pattern matching code specifically tailored for AArch64 architecture, leveraging hardware features that are not available on other architectures.

**Conditional Execution Optimization:**

AArch64 provides conditional execution instructions that eliminate branch misprediction penalties for simple pattern matches. The compiler uses conditional select (`CSEL`), conditional set (`CSET`), and conditional compare (`CCMP`, `CCMN`) instructions to optimize pattern matching:

- **Conditional Select (CSEL)**: For simple two-way pattern matches, the compiler generates `CSEL` instructions that select between values based on condition flags without branching
- **Conditional Set (CSET)**: For boolean pattern matching results, `CSET` instructions set register values based on condition flags
- **Conditional Compare (CCMP, CCMN)**: For pattern matching with multiple conditions, `CCMP` and `CCMN` instructions chain comparisons without intermediate branches

**Jump Table Generation with PC-Relative Addressing:**

For dense integer and enum pattern matching, the compiler generates jump tables using AArch64's PC-relative addressing capabilities:

- **ADR Instruction**: Generates PC-relative addresses for jump table base addresses
- **ADRP + ADD**: For large jump tables, uses `ADRP` to load page-aligned base address, then `ADRP` + `ADD` for final address calculation
- **Indirect Branch Optimization**: Uses `BR` instruction with register-indirect addressing for jump table dispatch
- **Bounds Checking**: Generates efficient bounds checks using `CMP` and conditional branches before jump table access

**Pattern Matching with Guards Using Conditional Instructions:**

Pattern matching with guard expressions leverages AArch64's conditional execution capabilities:

- **Guard Evaluation**: Guards are evaluated using conditional compare instructions (`CCMP`, `CCMN`) that set condition flags without branching
- **Pattern-Guard Fusion**: For patterns with simple guards (e.g., `n: int64 if n > 0`), the compiler fuses pattern matching and guard evaluation into a single conditional instruction sequence
- **Guard Short-Circuiting**: Complex guards use conditional branches (`B.cond`) that leverage AArch64's branch prediction hardware
- **Guard Hoisting**: Expensive guard evaluations are hoisted before pattern matching when possible, using AArch64's out-of-order execution capabilities

**Guard Evaluation Code Generation:**

The compiler generates optimized guard evaluation code using AArch64 conditional instructions. The following pseudocode illustrates the guard evaluation algorithm:

```pseudocode
function generate_guard_evaluation(pattern_var, guard_expr, next_pattern_label, fallthrough_label):
    // Evaluate guard expression and branch based on result
    guard_result_reg = evaluate_guard_expression(pattern_var, guard_expr)
    
    // Branch to next pattern if guard fails, fallthrough if guard succeeds
    CBNZ guard_result_reg, next_pattern_label  // Branch if guard fails (non-zero = false)
    // Fallthrough: guard succeeded, execute pattern branch
    return fallthrough_label
end function

function evaluate_guard_expression(pattern_var, guard_expr):
    case guard_expr.type:
        // Simple comparison: use conditional compare
        comparison_op(pattern_var, literal):
            if comparison_op == ">":
                CMP pattern_var, literal
                CSET result_reg, GT  // Set result_reg = 1 if pattern_var > literal
            else if comparison_op == ">=":
                CMP pattern_var, literal
                CSET result_reg, GE  // Set result_reg = 1 if pattern_var >= literal
            else if comparison_op == "<":
                CMP pattern_var, literal
                CSET result_reg, LT  // Set result_reg = 1 if pattern_var < literal
            else if comparison_op == "<=":
                CMP pattern_var, literal
                CSET result_reg, LE  // Set result_reg = 1 if pattern_var <= literal
            else if comparison_op == "==":
                CMP pattern_var, literal
                CSET result_reg, EQ  // Set result_reg = 1 if pattern_var == literal
            else if comparison_op == "!=":
                CMP pattern_var, literal
                CSET result_reg, NE  // Set result_reg = 1 if pattern_var != literal
            end if
            return result_reg
        
        // Function call: evaluate function and check result
        function_call(func_name, args):
            // Allocate registers for function arguments
            arg_regs = allocate_argument_registers(args)
            // Call function
            MOV X0, pattern_var  // First argument
            BL func_name  // Branch and link to function
            // Function result in X0
            // Check if result is true (non-zero)
            CBNZ X0, guard_succeeds_label
            MOV result_reg, #0  // Guard fails
            B guard_done_label
            guard_succeeds_label:
            MOV result_reg, #1  // Guard succeeds
            guard_done_label:
            return result_reg
        
        // Logical AND: evaluate both guards, combine results
        logical_and(guard1, guard2):
            result1_reg = evaluate_guard_expression(pattern_var, guard1)
            // Short-circuit: if first guard fails, skip second guard
            CBZ result1_reg, guard_fails_label
            result2_reg = evaluate_guard_expression(pattern_var, guard2)
            // Both guards must succeed
            AND result_reg, result1_reg, result2_reg
            B guard_done_label
            guard_fails_label:
            MOV result_reg, #0
            guard_done_label:
            return result_reg
        
        // Logical OR: evaluate guards, combine results
        logical_or(guard1, guard2):
            result1_reg = evaluate_guard_expression(pattern_var, guard1)
            // Short-circuit: if first guard succeeds, skip second guard
            CBNZ result1_reg, guard_succeeds_label
            result2_reg = evaluate_guard_expression(pattern_var, guard2)
            // Either guard can succeed
            ORR result_reg, result1_reg, result2_reg
            B guard_done_label
            guard_succeeds_label:
            MOV result_reg, #1
            guard_done_label:
            return result_reg
        
        // Logical NOT: negate guard result
        logical_not(guard1):
            result1_reg = evaluate_guard_expression(pattern_var, guard1)
            // Negate: if guard1 is true (1), result is false (0), and vice versa
            EOR result_reg, result1_reg, #1  // XOR with 1 to negate
            return result_reg
        
        // Complex arithmetic: evaluate expression, compare result
        arithmetic_op(expr1, expr2):
            // Evaluate arithmetic expression
            result_reg = evaluate_arithmetic_expression(pattern_var, arithmetic_op)
            // Compare result (typically against zero or literal)
            CMP result_reg, #0
            CSET result_reg, NE  // Set result_reg = 1 if result != 0
            return result_reg
    end case
end function
```

**Guard Evaluation in Decision Trees:**

When guards are used in decision tree pattern matching, guards are integrated into the decision tree structure:

```pseudocode
function generate_decision_tree_with_guards(value_reg, patterns_with_guards):
    // Build decision tree with guard evaluation at each node
    for each pattern_with_guard in patterns_with_guards:
        pattern = pattern_with_guard.pattern
        guard = pattern_with_guard.guard
        
        // Generate pattern matching code
        pattern_match_label = generate_pattern_match(value_reg, pattern)
        
        // Generate guard evaluation code after pattern match succeeds
        guard_eval_label = generate_guard_evaluation(pattern_var, guard, next_pattern_label, guard_succeeds_label)
        
        // Guard succeeds: execute pattern branch
        guard_succeeds_label:
        generate_pattern_branch_code(pattern_with_guard.branch_expr)
        B pattern_matching_done_label
        
        // Guard fails: continue to next pattern
        next_pattern_label:
        // Continue decision tree traversal
    end for
    
    // No pattern matched: exhaustiveness error or catch-all
    pattern_matching_done_label:
    return
end function
```

**Guard Hoisting Optimization:**

The compiler hoists expensive guard evaluations when possible to improve performance:

```pseudocode
function hoist_guards(patterns_with_guards):
    // Identify guards that can be hoisted (no dependencies on pattern bindings)
    hoistable_guards = []
    for each pattern_with_guard in patterns_with_guards:
        guard = pattern_with_guard.guard
        if is_hoistable(guard):
            // Guard only depends on input value, not pattern bindings
            hoistable_guards.append(guard)
        end if
    end for
    
    // Evaluate hoisted guards before pattern matching
    for each guard in hoistable_guards:
        guard_result = evaluate_guard_before_pattern_matching(guard)
        // Store result for later use in pattern matching
        store_guard_result(guard, guard_result)
    end for
    
    // Pattern matching can now use pre-evaluated guard results
    return patterns_with_guards
end function
```

**Guard Performance Characteristics:**

Guard evaluation performance varies based on guard complexity:

- **Simple Comparisons** (`n > 0`, `x == 42`): 1-2 cycles (single `CMP` + `CSET`)
- **Function Calls** (`is_positive(n)`): Function call overhead + guard check (~10-50 cycles depending on function complexity)
- **Logical Operations** (`n > 0 and n < 100`): 2-4 cycles (two comparisons + logical operation)
- **Complex Arithmetic** (`n * 2 < 100`): 3-10 cycles (arithmetic + comparison)

**Guard Evaluation Register Usage:**

Guards use temporary registers that are freed after evaluation:

- **Simple Guards**: 1-2 temporary registers (comparison result)
- **Function Call Guards**: 2-8 argument registers (X0-X7) + 1 result register
- **Complex Guards**: 3-5 temporary registers (intermediate results)

Guards do not interfere with pattern matching register allocation since guard registers are allocated separately and freed immediately after guard evaluation completes.

**Decision Tree Optimization for AArch64:**

Decision tree compilation is optimized for AArch64's branch prediction and instruction pipeline:

- **Branch Prediction Hints**: The compiler uses AArch64's branch prediction hints (`B.cond` with hint bits) to improve prediction accuracy for common pattern paths
- **Instruction Scheduling**: Pattern matching code is scheduled to maximize AArch64's dual-issue capabilities (two instructions per cycle on many cores)
- **Register Pressure Management**: Decision tree code generation considers AArch64's 32 general-purpose registers to minimize register spills
- **Cache-Aware Code Layout**: Pattern matching code is laid out to maximize instruction cache utilization, leveraging AArch64's instruction prefetch capabilities

**Variant Pattern Matching Optimization:**

Variant (enum) pattern matching uses AArch64-specific optimizations:

- **Tag Extraction**: Variant tags are extracted using efficient bit manipulation instructions (`UBFX`, `SBFX`) that leverage AArch64's flexible bitfield extraction
- **Tag Comparison**: Multiple tag comparisons use `CMP` with immediate values, optimized for AArch64's immediate encoding capabilities
- **Variant Dispatch**: Variant dispatch uses jump tables with PC-relative addressing for dense variant sets, or decision trees with conditional branches for sparse sets

**Record Pattern Matching Optimization:**

Record pattern matching leverages AArch64's load/store capabilities:

- **Field Extraction**: Record fields are extracted using efficient load instructions (`LDR`, `LDP`) that leverage AArch64's load-pair capabilities
- **Field Comparison**: Field comparisons use `CMP` instructions optimized for AArch64's comparison semantics
- **Nested Record Matching**: Nested record patterns use AArch64's register windows and callee-saved registers to minimize stack operations

**Tuple Pattern Matching Optimization:**

Tuple pattern matching uses AArch64's multiple register load/store capabilities:

- **Tuple Decomposition**: Tuple elements are extracted using `LDP` (Load Pair) instructions that load two 64-bit values in a single instruction
- **Register Allocation**: Tuple elements are allocated to AArch64's 32 general-purpose registers to minimize memory accesses
- **Nested Tuple Matching**: Nested tuple patterns leverage AArch64's register renaming and out-of-order execution capabilities

**Register Allocation Strategies for Pattern Matching:**

The compiler implements sophisticated register allocation strategies specifically optimized for AArch64's 32 general-purpose registers when generating pattern matching code.

**AArch64 Register Architecture:**

AArch64 provides 32 general-purpose registers (X0-X31) that are used for pattern matching:

- **X0-X7**: Parameter/result registers (caller-saved)
- **X8**: Indirect result location register
- **X9-X15**: Temporary registers (caller-saved)
- **X16-X17**: IP0/IP1 (intra-procedure call registers)
- **X18**: Platform register (reserved)
- **X19-X28**: Callee-saved registers
- **X29**: Frame pointer (FP)
- **X30**: Link register (LR)
- **X31/SP**: Stack pointer

**Pattern Matching Register Allocation Algorithm:**

The compiler uses the following algorithm for register allocation in pattern matching:

```pseudocode
function allocate_registers_for_pattern_matching(pattern_expr, available_registers):
    // Phase 1: Allocate registers for pattern value
    pattern_value_reg = allocate_register(available_registers)
    
    // Phase 2: Allocate registers for pattern matching temporaries
    temp_registers = []
    for each subpattern in pattern_expr:
        temp_reg = allocate_register(available_registers)
        temp_registers.append(temp_reg)
    end for
    
    // Phase 3: Allocate registers for guard evaluation (if guards present)
    guard_registers = []
    if has_guards(pattern_expr):
        for each guard in pattern_expr:
            guard_temp_reg = allocate_register(available_registers)
            guard_registers.append(guard_temp_reg)
        end for
    end if
    
    // Phase 4: Spill strategy when register pressure is high
    if register_pressure > REGISTER_PRESSURE_THRESHOLD:
        spilled_registers = spill_to_stack(least_used_registers)
    end if
    
    return RegisterAllocation(pattern_value_reg, temp_registers, guard_registers)
end function
```

**Register Allocation for Different Pattern Types:**

**Literal Pattern Register Allocation:**

For literal patterns, minimal registers are needed:

- **Pattern Value**: 1 register (X0-X7 for parameter passing)
- **Comparison Result**: 1 register (X9-X15 for temporary)
- **Total**: 2 registers

```assembly
// Literal pattern: case x of { 42 -> ... }
LDR   X0, [X1]        // Load pattern value (X0 = x)
MOV   X9, #42         // Load literal (X9 = 42)
CMP   X0, X9          // Compare (uses condition flags)
B.EQ  match_42        // Branch if match
```

**Variant Pattern Register Allocation:**

For variant patterns, tag extraction and dispatch require registers:

- **Pattern Value**: 1 register (X0-X7)
- **Tag Extraction**: 1 register (X9-X15 for tag)
- **Tag Comparison**: Uses condition flags (no additional register)
- **Dispatch Address**: 1 register (X16-X17 for indirect branch)
- **Total**: 3 registers

```assembly
// Variant pattern: case x of { Some(n) -> ...; None -> ... }
LDR   X0, [X1]        // Load pattern value (X0 = x)
UBFX  X9, X0, #0, #8  // Extract tag (X9 = variant tag)
CMP   X9, #0          // Compare tag (Some = 0, None = 1)
B.EQ  match_some      // Branch if Some
B     match_none      // Branch if None
```

**Record Pattern Register Allocation:**

For record patterns, multiple field extractions require registers:

- **Pattern Value**: 1 register (X0-X7)
- **Field Extraction**: N registers for N fields (X9-X15, X19-X28)
- **Field Comparison**: Uses condition flags (no additional registers)
- **Total**: 1 + N registers (where N is number of fields)

```assembly
// Record pattern: case x of { {a, b} -> ... }
LDR   X0, [X1]        // Load pattern value (X0 = x)
LDP   X9, X10, [X0]   // Load pair: X9 = a, X10 = b (load-pair optimization)
// Field comparisons use X9, X10 directly
```

**Tuple Pattern Register Allocation:**

For tuple patterns, tuple decomposition uses load-pair instructions:

- **Pattern Value**: 1 register (X0-X7)
- **Tuple Elements**: N/2 load-pair operations (X9-X15, X19-X28)
- **Total**: 1 + ceil(N/2) registers (load-pair optimization)

```assembly
// Tuple pattern: case x of { (a, b, c) -> ... }
LDR   X0, [X1]        // Load pattern value (X0 = x)
LDP   X9, X10, [X0]   // Load pair: X9 = a, X10 = b
LDR   X11, [X0, #16]  // Load: X11 = c
// Tuple elements in X9, X10, X11
```

**Guarded Pattern Register Allocation:**

For guarded patterns, guard evaluation requires additional registers:

- **Pattern Matching**: Same as pattern type (see above)
- **Guard Evaluation**: M registers for M guard expressions (X9-X15, X19-X28)
- **Guard Result**: 1 register for guard boolean result (X9-X15)
- **Total**: Pattern registers + M + 1 registers

```assembly
// Guarded pattern: case x of { n: int64 if n > 0 -> ... }
LDR   X0, [X1]        // Load pattern value (X0 = x)
MOV   X9, X0          // Copy to X9 for guard evaluation
CMP   X9, #0          // Guard: n > 0
B.LE  next_pattern    // Branch if guard fails
// Pattern match and guard both passed
```

**Register Pressure Management:**

When register pressure is high, the compiler implements spill strategies:

**Spill Strategy 1: Stack Spilling**

When registers are exhausted, values are spilled to the stack:

```pseudocode
function spill_to_stack(register):
    // Save register to stack
    stack_offset = allocate_stack_slot()
    STR register, [SP, #stack_offset]
    
    // Mark register as available
    mark_register_available(register)
    
    return stack_offset
end function

function reload_from_stack(stack_offset, target_register):
    // Reload register from stack
    LDR target_register, [SP, #stack_offset]
    
    // Free stack slot
    free_stack_slot(stack_offset)
end function
```

**Spill Strategy 2: Register Prioritization**

The compiler prioritizes registers based on usage frequency:

- **High Priority**: Pattern value register (used throughout matching)
- **Medium Priority**: Frequently used temporaries (tag extraction, field access)
- **Low Priority**: Rarely used temporaries (guard intermediates, comparison results)

**Spill Strategy 3: Live Range Analysis**

The compiler analyzes register live ranges to minimize spills:

- **Short Live Ranges**: Spill registers with short live ranges first
- **Long Live Ranges**: Keep registers with long live ranges in registers
- **Dead Registers**: Immediately free registers when they become dead

**Register Allocation Performance Characteristics:**

| Pattern Type | Registers Used | Spill Probability | Performance Impact |
|-------------|---------------|------------------|-------------------|
| Literal | 2 | Low | Minimal overhead |
| Variant | 3 | Low | Minimal overhead |
| Record (2 fields) | 3 | Low | Load-pair optimization |
| Record (4+ fields) | 5+ | Medium | May require spills |
| Tuple (2 elements) | 2 | Low | Load-pair optimization |
| Tuple (4+ elements) | 3+ | Medium | May require spills |
| Guarded (simple) | +2 | Low | Guard evaluation overhead |
| Guarded (complex) | +4+ | Medium | May require spills |

**Register Allocation Optimization Techniques:**

**Technique 1: Register Coalescing**

The compiler coalesces registers when possible:

- **Pattern Value Reuse**: Reuse pattern value register for extracted values when possible
- **Temporary Reuse**: Reuse temporary registers across different pattern branches
- **Guard Reuse**: Reuse guard evaluation registers across multiple guards

**Technique 2: Register Renaming**

The compiler uses register renaming to avoid false dependencies:

- **Out-of-Order Execution**: Leverages AArch64's out-of-order execution capabilities
- **Register Renaming**: Hardware register renaming eliminates false dependencies
- **Pipeline Efficiency**: Maximizes instruction-level parallelism

**Technique 3: Callee-Saved Register Usage**

The compiler uses callee-saved registers for long-lived values:

- **X19-X28**: Used for values that span multiple pattern branches
- **Frame Pointer**: X29 used for stack frame management
- **Link Register**: X30 used for function calls within pattern matching

**Register Allocation Examples:**

**Example 1: Simple Pattern (Low Register Pressure)**

```silica
case x of {
    42 -> result1
    100 -> result2
    _: int64 -> result3
}
```

Register allocation:
- X0: Pattern value (x)
- X9: Literal comparison temporary
- Total: 2 registers (low pressure, no spills)

**Example 2: Complex Pattern (High Register Pressure)**

```silica
case x of {
    {a: int64, b: int64, c: int64, d: int64} if a > 0 and b > 0 -> result1
    {a: int64, b: int64, c: int64, d: int64} if c > 0 -> result2
    _: RecordType -> result3
}
```

Register allocation:
- X0: Pattern value (x)
- X9-X12: Field extraction (a, b, c, d)
- X13-X14: Guard evaluation temporaries
- Total: 7 registers (medium pressure, may require spills for guard evaluation)

**Performance Characteristics on AArch64:**

Pattern matching performance on AArch64 exceeds that of traditional architectures:

- **Simple Literal Matches**: O(1) with single conditional instruction (`CSEL` or `CSET`), typically 1-2 cycles
- **Jump Table Patterns**: O(1) with PC-relative addressing, typically 2-3 cycles including bounds check
- **Decision Tree Patterns**: O(depth) with optimized branch prediction, typically 1-2 cycles per level
- **Guarded Patterns**: O(1) pattern match + O(1) guard evaluation with conditional instructions, typically 2-4 cycles total
- **Variant Patterns**: O(1) tag extraction + O(1) dispatch, typically 2-3 cycles
- **Record Patterns**: O(fields) with load-pair optimization, typically 1 cycle per field pair
- **Tuple Patterns**: O(elements) with load-pair optimization, typically 1 cycle per element pair

**Cross-References:**
- See Section 27.1.1 (Region-Aware Code Generation) for register allocation strategies used in pattern matching
- See Section 27.2.1 (Asymmetric Core Utilization) for core-specific pattern matching optimizations
- See Section 3.6.4 (Pattern Compilation Strategy) for general pattern matching compilation strategies
- See Section 18.2.3 (AArch64 Memory Model Mapping) for memory ordering implications of pattern matching
- See Section 15.1.2.1 (AArch64 Runtime Integration) for actor state register allocation
- See Section 21.1.3.1 (SVE Runtime Behavior) for SIMD register allocation

### 3.7 Types
```
type ::= type_identifier
       | function_type
       | tuple_type
       | record_type
       | variant_type
       | effect_type

type_identifier ::= identifier

function_type   ::= "(" [type {"," type}] ")" "->" type
tuple_type      ::= "(" type {"," type} ")"
                | tagged_tuple_type
tagged_tuple_type ::= "(" atom_literal "," type {"," type} ")"
record_type     ::= "{" identifier ":" type {"," identifier ":" type} "}"
variant_type    ::= variant {"|" variant}
variant         ::= identifier | atom_literal | tuple_type | record_type

effect_type     ::= "proc" "[" effect_list "]" type
effect_list     ::= effect {"," effect}
effect          ::= effect_identifier
```

**Record layout:** Every record value begins with a shape word: the build-wide number of its shape, which is its field names and field types in declared order. Shapes are numbered once per build, from 65536, in `silica.shapes`; the fields follow the shape word, one word each. In memory, word 0 is the shape; word k+1 is field k; a record's size is 8 + 8·fields. Records the runtime builds (child_info, core_info, cpu_topology, numa_node, memory_range, cache_hierarchy, cache_level, actor_memory_usage) carry reserved shapes 65536..65543.

**Variants:** a `variant` of a sum is an atom (a bare identifier or `atom_literal`), a tuple (including a tagged tuple), or a record; see §3.4.2 for how a case distinguishes them.

**Tagged tuple types:** `tagged_tuple_type` fixes the first component to a specific atom literal `:tag` (see §2.2.3). It is **not** interchangeable with `(atom, T1, …)` (first slot any atom). For actor mailboxes, tagged tuples require an explicit `impl ActorMessage` as described in §16.3.2.1.

### 3.8 Effects
```
effect ::= effect_identifier
```

### 3.9 Operator Precedence and Associativity

From highest to lowest precedence:

1. Function application (left associative)
2. Unary operators: `not`, `bnot` (right associative)
3. Type annotation: `#` (left associative)
4. Binary operators:
   - `*`, `/`, `%` (left associative)
   - `+`, `-` (left associative)
   - `shl`, `shr`, `sar`, `rotl`, `rotr` (left associative)
   - `band` (left associative)
   - `bxor` (left associative)
   - `bor` (left associative)
   - `<`, `<=`, `>`, `>=` (non-associative)
   - `==`, `!=` (non-associative)
   - `and` (left associative)
   - `or` (left associative)

Parentheses can be used to override precedence.

### 3.10 Syntax Errors

The parser stops at the first syntax error and reports one code. Each subsection states the rule, names the codes it covers and says what to change. Sequence-block errors (E1048 to E1054, E1056) are in §9.3.1; the other parser codes are in the section of the construct they check: §3.3.3 (E1057, E1064, E1073), §3.3.5 (E1066), §3.3.6 (E1071, E1072), §3.4 (E1042, E1045, E1065, E1067, E1069), §3.4.1 (E1070), §3.4.2 (E1047, E1061), §15.4.8.5 (E1068).

#### 3.10.1 Separators and Delimiters

- **E1040.** A statement in a block ends with `;` when another statement follows it. Add the `;` the message points to.
- **E1041.** The last expression of a block is the block's value and takes no `;`. Remove the `;`.
- **E1046.** A record literal or record type ends at its `}`. A `.` after the last field is not a separator; remove it.
- **E1060.** Every `{` has a matching `}`. The message reports a `{` with no `}` before the end of the file.

#### 3.10.2 Spacing in Names and Atoms

- **E1043.** In a variable declaration the name and its `:` are adjacent, with no whitespace between them: `n: int64 <- 1;`, not `n : int64 <- 1;`. The parser reads `name:` as the start of a declaration.
- **E1044.** An atom literal is `:` followed at once by the atom's name: `:ok`, not `: ok` (§2.2.3).

#### 3.10.3 Unused Variables

- **E1055.** A name bound with `name: Type <- expr;` must be used later in its scope: read in an expression, passed to a function, returned, or put in a value the scope produces. A binding whose value is wanted only for its effect binds to `_` (`_: atom <- println("x");`). A typed discard `_: T <- e` checks `e` against `T` exactly as `name: T <- e` would, so `_: int32 <- x64 + y64` with `int64` operands is rejected with E2003 as the named binding is; `_: unit <- e` accepts a value of any type. The check is made after the whole function is parsed; the error names the first binding that is never read.

#### 3.10.4 Incomplete List Types

- **E1062.** A function that returns a list writes the whole type, `-> List[T, mem(S)]`. A bare `List` or `List[T]` before the body's `{` is rejected (§4.2.4).
- **E1063.** The `[` of `List[` is closed by a matching `]`.

#### 3.10.5 Reserved Words as Names

- **E1058.** A reserved word (§2.2.1) is not a variable name. Choose another name. `region` is a reserved word.
- **E1059.** A reserved word is not a record field name either.

#### 3.10.6 Syntax Defects With No Specific Rule

- **E1000.** The parser found a syntax defect that none of the more specific codes describes. The message gives the location before the defect; look at the line before the reported line.
- **E1001.** A parse failure that carries no more specific code is reported as E1001. The unit is not valid Silica; read §3 for the form of the construct at the reported place.

#### 3.10.7 Declaration, Case and Sequence Errors

Each rule is stated with its construct; this list names the code and the change to make.

- **E1042.** A function declaration has a return type: write `-> <type>` before the body (§3.4.1).
- **E1045.** A function declaration starts with `fn`: `fn <name>(...) -> <type> { ... }` (§3.4.1).
- **E1065.** The parameter list of a function declaration is closed with `)` before the body.
- **E1069.** A function whose body cannot be parsed, for example a call whose function name is a keyword such as `link`, is rejected (§3.4.1). Rename the function.
- **E1047.** A named `struct` or type alias declaration does not exist. Records and types are written inline where they are used (§3.4.2).
- **E1061.** A named struct construction does not exist. Write an anonymous record `{ field: value }` (§3.4.2).
- **E1057.** A `sequence ... produces pure ... end` block is not the right-hand side of `->` in a case arm. Wrap the arm in `{ ... }` (§3.3.3).
- **E1064.** A case arm that holds several statements is wrapped in `{ ... }` (§3.3.3).
- **E1073.** A `case` writes `of` after its scrutinee: `case <expression> of { <pattern> -> <expression>; ... }` (§3.3.3).
- **E1066.** `if` appears only as a case-arm guard. Branch with `case ... of { ... }` (§3.3.5).
- **E1068.** `link`, `monitor` and `demonitor` are actor intrinsics; a module function or export cannot have one of these names (§15.4.8.5).
- **E1048.** `produces` appears without a preceding `sequence`.
- **E1049.** A sequence block has no `produces`.
- **E1050.** The `produces` clause lacks `pure`: write `produces pure <expr> end`.
- **E1051.** A sequence block has no closing `end`.
- **E1052.** The keyword `sequence` is written twice in one block.
- **E1053.** The keyword `produces` is written twice in one block.
- **E1054.** An extra `end` follows a sequence block. A sequence block closes with one `end`; a function closes with `}`.
- **E1056.** A sequence with no effects omits `proc`: write `sequence produces pure <expr> end`, not `sequence proc[] ...` (§9.3.1).

## 4. Built-in Types

### 4.1 Primitive Types

#### 4.1.1 Unit Type
The `unit` type has a single value, written as `()`. It represents the absence of meaningful data.

```
type unit = ()
```

#### 4.1.2 Boolean Type
The `boolean` type represents boolean values.

```
type boolean = true | false
```

#### 4.1.3 Integer Types
Silica provides multiple integer types with different bit widths:

**Signed integers:**
```
type int8   // 8-bit signed integer (-128 to 127)
type int16  // 16-bit signed integer (-32,768 to 32,767)
type int32  // 32-bit signed integer (-2,147,483,648 to 2,147,483,647)
type int64  // 64-bit signed integer (-9,223,372,036,854,775,808 to 9,223,372,036,854,775,807)
```

**Unsigned integers:**
```
type uint8   // 8-bit unsigned integer (0 to 255)
type uint16  // 16-bit unsigned integer (0 to 65,535)
type uint32  // 32-bit unsigned integer (0 to 4,294,967,295)
type uint64  // 64-bit unsigned integer (0 to 18,446,744,073,709,551,615)
```

For 8-bit unsigned buffer elements (e.g. raw octets), use `uint8` (e.g. `buf(L, Space, uint8, N)`).

#### 4.1.4 Floating-Point Types
Silica provides multiple floating-point types with different precisions:

```
type float16  // 16-bit half precision floating-point (IEEE 754 binary16)
type float32  // 32-bit single precision floating-point (IEEE 754 binary32)
type float64  // 64-bit double precision floating-point (IEEE 754 binary64)
```

#### 4.1.5 Character Type
The `char` type represents Unicode scalar values.

```
type char
```

#### 4.1.6 String Type
The `string` type represents an arbitrary sequence of bytes: a byte buffer. Any
byte value may appear at any position, including `0x00` (NUL) and bytes that do
not form valid UTF-8.

A string carries its length explicitly. It is **not** terminated by a sentinel
byte, so `0x00` is ordinary data rather than an end marker: `"a\x00b"` is a
three-byte string, and `length_bytes("\x00")` is `1`.

Strings are commonly used to hold UTF-8 text, and the character-oriented
operations in §5.3 interpret the bytes as UTF-8, but the type itself imposes no
encoding constraint. The bytes themselves are reachable one at a time with
`byte_at` and as a slice with `byte_slice`, and a string is built from computed
bytes with `bytes_of` and `join_bytes` (§22.19); these are the operations a wire
protocol's decoder and encoder are written with (§16.4).

```
type string
```

#### 4.1.7 Atom Type
The `atom` type represents symbolic constants that evaluate to themselves. Atoms are prefixed with a colon (`:`); all characters except the atom delimiters (see §2.2.3 Atom Literals) are valid in atom names, including Unicode such as emojis and accented letters.

```
type atom
```

Atoms are interned at compile time into a global atom table. Each unique atom name maps to a fixed integer index, so atom equality is a single integer comparison rather than a string comparison. Atoms require no runtime heap allocation.

**One table per program (normative).** The atom table is program-wide. An atom has the same index in every compilation unit, so atoms passed between modules, in messages, in actor state, or matched in `case` patterns compare equal whenever their names are equal. An implementation that assigns atom indices per compilation unit must reconcile them when it links the program. No atom is created at run time.

**Names at run time (§22.19).** `atom_name(a)` answers an atom's name without its colon, and
`atom_index_of_name(s)` answers the index of the atom with that name, or -1 when the program has no such
atom; `atom_of_bits(i)` is the atom at index `i`. No atom is created at run time: a name that arrives on a
wire and matches no atom of the program is rejected by the decoder (§16.4.4), never interned.

**Atom Literal Syntax:**
```silica
:ok                // atom representing success
:error             // atom representing failure
:not_found         // atom representing absence
:pending           // atom representing a waiting state
```

**Usage in Variable Bindings:**
```silica
status: atom <- :ok
reason: atom <- :not_found
```

**Usage in Case Expressions:**
```silica
fn describe_status(s: atom) -> string {
    case s of {
        :ok -> "success";
        :error -> "failure";
        :pending -> "waiting";
        _: atom -> "unknown"
    }
}
```

**Usage as Function Parameters and Return Types:**
```silica
fn validate(input: int64) -> atom {
    case input > 0 of {
        true -> :valid;
        false -> :invalid
    }
}
```

**Usage in Tuples (Tagged Values):**
Atoms combine naturally with tuples to create tagged values, providing a lightweight alternative to defining variant types:
```silica
fn safe_divide(x: int64, y: int64) -> (atom, int64) {
    case y == 0 of {
        true -> (:error, 0);
        false -> (:ok, x / y)
    }
}

fn handle_result(result: (atom, int64)) -> string {
    case result of {
        (:ok, v: int64) -> "result: " + int_to_string(v);
        (:error, _: int64) -> "division by zero"
    }
}
```

**Atom Identity Semantics:**
Two atoms are equal if and only if they have the same name. Atom comparison is O(1) since the compiler maps each atom to a unique integer index at compile time.

```silica
:ok == :ok           // true
:ok == :error        // false
:ok != :error        // true
```

**Representation:**
Atoms are represented as integer indices into the atom table. The atom table is generated at compile time and stored in read-only data. Atom comparison is one integer comparison of the two indices. The index width and the comparison instruction are chosen by each port: for example, the AArch64 ports use 64-bit indices and compare with a single `CMP` instruction (§26.1).

### 4.2 Compound Types

#### 4.2.1 Function Types
Function types have the form `(ParamTypes...) -> ReturnType`.

Examples:
```
(int, int) -> int                    // binary function
() -> atom                           // nullary function returning atom
(string) -> int proc[mem(normal)]    // function returning a process
```

#### 4.2.2 Tuple Types
Tuple types have the form `(Type1, Type2, ..., TypeN)`.

Examples:
```
(int, boolean)                          // pair of int and boolean
(char, char, char)                   // triple of characters
()                                   // unit (empty tuple)
```

**Recursive Tuple Types (Extension):**

Tuple types may contain the keyword `rec` in type positions. `rec` refers to the innermost enclosing tuple type, in every position. Recursive positions are represented as `ref(R, Space, rec) | :none` (optional region reference). The shorthand `ref?(R, Space, T)` denotes `ref(R, Space, T) | :none`.

Examples:
```
(int64, ref?(R, normal, (int64, rec, rec)), ref?(R, normal, (int64, rec, rec)))   // BST node
(int64, ref?(R, normal, (int64, rec)))                                            // linked list node
```

`rec` binds to the innermost tuple type that encloses it. A `rec` with no enclosing tuple type (an unbound `rec`) is a compile error, E2010. This holds in every position: a binding annotation, a record field, a parameter type and a return type. A structure root, parameter or return is therefore spelled with its node shape, not with a bare `rec`:

```
root: ref?(L, normal, (KeyType, ValueType, int64, ref?(L, normal, rec), ref?(L, normal, rec)))   // correct
root: ref?(L, normal, rec)                                                                       // E2010, no enclosing tuple
```

In a nested tuple, `rec` binds to the inner tuple, not the outer one:

```
(int64, (int64, ref?(R, normal, rec)))   // rec is the inner pair (int64, ref?(R, normal, rec)), not the whole tuple
```

A node whose recursive slots sit inside an inner tuple cannot name the node with `rec`. Restructure it so the recursive slots are direct elements of the node tuple. A node that held children as `List[(int64, ref?(L, normal, rec))]`, where `rec` would bind to the pair, instead holds `List[ref?(L, normal, rec)]`; a `List` is not a tuple, so `rec` binds to the node, and the per-child datum (for example a rank) moves into the child node:

```
(ItemType, int64, List[ref?(L, normal, rec), normal])   // node: item, rank, children
```

The reason is type-directed copying of messages (Q18): the copier follows only references whose layout the type names, using descriptors built at compile time from the type, with no per-cell layout header at run time.

- **Base case:** The atom `:none` denotes an empty recursive position.
- **Construction:** `alloc_rec(r, (value, ...))` allocates a recursive tuple in a region; returns `ref(R, Space, tuple_type)`. Effect: `mem(Space)`.
- **Decomposition:** Use `read_ref(ref)` to obtain the tuple value, then decompose with `(pattern) <- expr`. Pattern match on `ref?` slots: `case slot of { :none -> ...; ref_var: ref(R, normal, <node tuple type>) -> ... }`.
- **Type checking:** Structural equality with `rec`-scoped occurs check. `rec` is valid only inside a tuple type and binds to the innermost one; otherwise E2010.

See [recursive_tuple_specification.md](recursive_tuple_specification.md) for full design.

**Tuple type errors.** A tuple decomposition `(a, b, c) <- expr;` has as many names as `expr` has elements, with matching types; a mismatch is **E2005** (`tuple decomposition pattern type (int64,int64,int64) does not match RHS type (int64, int64)`). A tuple has at least two elements (E2006) and a decomposition binds at most 14 names (E2012; §10.3.6).

**`rec` and `alloc_rec` errors (E2010).** `rec` outside a tuple type is E2010, as above. A recursive tuple type must also have a base: at least one element that is not `rec`; `unguarded recursive tuple type lacks a non-recursive base` is E2010. `alloc_rec` takes a recursive tuple type and returns `ref(R, Space, T)`; an element type with no `rec`, or a result that is not a `ref`, is E2010 (`alloc_rec element type must be a recursive tuple`). A `ref?(R, Space, T)` written with other than three parameters is E2010.

#### 4.2.3 Record Types
Record types have the form `{field1: Type1, field2: Type2, ..., fieldN: TypeN}`.

Example:
```
{ name: string, age: int, active: boolean }
```

#### 4.2.4 List Types
List types are parameterized by their element type and, when memory-backed list storage is in use, by a **memory space** `Space`. The full form is `List[ElementType, Space]` where `ElementType` must implement the `Collectable` trait and `Space` is a memory space from the same vocabulary as `mem(Space)` and region types (see §4.4). The two-parameter form ties list storage to a specific region policy; `Space` is part of the type and is not inferred only from the enclosing `sequence` block.

A shorthand `List[ElementType]` may appear in generic descriptions; where `List[ElementType, Space]` is required by the implementation, **every** occurrence that describes the **same** list data flow must use the **same** spelling (see **Uniform list types** below).

```
List[ElementType: Collectable]
List[ElementType, Space]     // Space explicit when lists are region-backed (silica-compiler)
```

Lists are immutable - all operations return new lists rather than modifying existing lists. The language implementation uses structural sharing to make head operations (prepend, remove_head) efficient without copying all elements.

Examples:
- `List[string]` / `List[string, normal]` - list of strings (full form when space is explicit)
- `List[int64]` / `List[int64, normal]` - list of signed integers
- `List[uint32]` / `List[uint32, normal]` - list of unsigned integers
- `List[(int64 -> int64)]` - list of functions
- `List[List[int64, normal], normal]` - nested list (inner and outer list types each carry `Space` where required)

**Type Annotation Requirement**: All list variables and expressions must specify the element type using `List[ElementType]` or `List[ElementType, Space]` syntax, where `ElementType` is either a **concrete** inline type or the **`Collectable`** placeholder (§8.2.4). The compiler does **not** infer an element type from list literal elements alone without an annotation. **`Collectable`** in the element position is resolved to a concrete `T` from binding, parameter, return, or scrutinee context before codegen (§8.2.4). **Memory space `S`** remains part of `List[T, S]` and must still agree with `sequence proc[mem(S)]` for that value flow; `S` is not inferred from the enclosing sequence effect alone. The type `List` alone (without an element-type position) is not valid. **Explicit** bracket instantiation on list calls (e.g. `empty[int64, normal]()`) remains supported when context resolution is not used or not desired. Standard generated data structures use the trait-oriented constructor function-record model described in their design documents instead of relying on list-style bracket instantiation for construction.

**Uniform list types (parameters, variables, and call sites):** The list type of a **formal parameter** of a function must **match** the list type of any **argument** passed to that function: same `ElementType` and, when `List[..., Space]` is used, the **same** `Space`. **Local variables**, **`let`** bindings, **return types**, **list literal** annotations (`[...] : List[...]`), **pattern** annotations in `case`, and the **scrutinee** type in `case` must all use that **same** list type for a given value or call chain. Mixing `List[ElementType]` in one position with `List[ElementType, Space]` in another for the same list value is **ill-formed**. Implementations may require the canonical `List[ElementType, Space]` form everywhere in source; see `design_documents/list_implementation_design.md` (silica-compiler).

**Immutability**: Lists in Silica are immutable. All list operations return new lists rather than modifying existing lists. The language implementation uses structural sharing to make these operations efficient - when prepending an element or removing the head, the original list structure is reused rather than copying all elements.

**Head Operations Only**: All list modification operations work only on the head of the list. There are no operations to remove elements from the middle or end of a list.

**Internal Representation**: Lists are composed of sets of buffers. The buffer size is chosen by the implementation, not by the program, and is not part of the language's rules. An implementation may size the buffers to the vector processing units of its target so that list operations can be vectorized: for example, 128-bit or 256-bit buffers for NEON/SVE on AArch64 (§21.1, §21.2). When a non-primitive type is stored in a list, a reference to a Silica region is placed in the buffer at the correct location relative to existing region references.

A `List` type names its memory space, `List[T, mem(S)]`; `List[int64]` is **E2015** (§10.3.7).

A collection type is written with all of its bracket arguments, the last of them `mem(Space)`: `OrderedSet[ItemType, mem(Space)]`, `OrderedMap[KeyType, ValueType, mem(Space)]` (and likewise `Heap`, `SearchTree`, `Tree`, `BinaryTree` with one type and the space, `DirectedGraph`, `UndirectedGraph`, `PriorityQueue` with two, `WeightedGraph` with three). A collection type with too few or too many bracket arguments, or whose last argument is not `mem(Space)`, is **E2015** where it is written: in a binding, a parameter, a result type, and inside a record, tuple or function type there (`OrderedSet type must be written OrderedSet[ItemType, mem(Space)] (got OrderedSet[int64])`).

#### 4.2.5 Variant Types
Variant types represent sum types with the form `Constructor1 [Type1] | Constructor2 [Type2] | ...`.

Examples:
```
type status = Ok | Error
```

### 4.3 Process Types
Process types represent monadic computations and have the form `proc[Effects] ResultType`.

Examples:
```
proc[] int                           // pure computation returning int
proc[mem(normal)] ref(R, normal, int)   // computation allocating memory
proc[concurrency] actor_ref          // computation spawning an actor
```

### 4.4 Region and Memory Types

A type that is not one of the memory constructors (`region`, `ref`, `ref?`, `buf`, `buf_view`, `atomic_ref`) in a memory position is **E2010** (`invalid memory region type`, `unknown memory region constructor`). The parameter rules of each constructor are in §4.4.1 to §4.4.5.

#### 4.4.1 Lifetime Type and Lifetime Identifiers

**Lifetime Type:** The built-in type `lifetime` represents a lifetime identifier. Values of type `lifetime` are obtained from the built-in function `fresh_lifetime()` (see §22.1). Each call to `fresh_lifetime()` returns a unique lifetime value.

**Lifetime Identifiers (L*):** Region types use lifetime identifiers (e.g. `L1`, `L2`) to track region scope. The first parameter of `region`, `ref`, and `buf` types is a lifetime identifier. Programmers obtain lifetime values via `fresh_lifetime()` and pass them to region-allocating functions. This ensures unique lifetimes when composing multiple regions in the same scope.

**Allocation Scope:** Region allocation (`alloc_region`, `alloc_ref`, `alloc_buf`) is permitted only within sequence blocks (`sequence ... produces pure ... end`), not at function scope or in other expression positions outside such blocks.

**Errors (E2010).** `region(R, Space) requires 2 parameters`; `region: region identifier R cannot be empty`; `region: invalid memory space '<s>', expected normal/normal_writeback/normal_writethrough/normal_noncacheable/atomic/device`. A type constructor the compiler does not know in a memory position is `unknown memory region constructor` and `invalid memory region type`.

#### 4.4.2 Region Types
Region types represent memory regions: `region(L, Space)` where L is a lifetime identifier and Space is a memory space.

**Memory Space Types:**

```
normal                              // Normal memory (write-back cacheable, default)
normal_writeback                    // Normal memory with write-back caching (default normal)
normal_writethrough                 // Normal memory with write-through caching
normal_noncacheable                // Normal memory, non-cacheable
atomic                              // Atomic memory region (for atomic operations)
device                              // Device memory (reserved for future driver library)
```

**Normal Memory Variants:**
- **normal** or **normal_writeback**: Write-back cacheable memory. Writes go to cache first, flushed to memory on eviction. Best performance for most use cases. This is the default when `normal` is specified.
- **normal_writethrough**: Write-through cacheable memory. Writes update both cache and memory immediately. Useful when you need data to be immediately visible to other cores or DMA devices.
- **normal_noncacheable**: Non-cacheable memory. All accesses go directly to memory, bypassing cache. Use for DMA buffers, shared memory with devices, or when cache coherency overhead is undesirable.

**Atomic Memory:**
- **atomic**: Memory space specifically for atomic operations. Provides hardware support for atomic read-modify-write operations.

**Device Memory:**
- **device**: Memory-mapped I/O space for device registers. Reserved for future device driver library. Application code should use normal memory variants. Device registers are not reached through a `region(L, device)`: they are mapped as a `device_window` (§4.4.6) and read and written only with `peek` and `poke`, on OS-free targets (§9.2.2).

```
region(L1, normal)                  // normal memory region (write-back), lifetime L1
region(L1, normal_writeback)       // explicit write-back (same as normal)
region(L1, normal_writethrough)     // write-through cacheable
region(L1, normal_noncacheable)     // non-cacheable
region(L1, atomic)                  // atomic memory region
region(L1, device)                  // device memory (driver library only)
```

The lifetime identifier (e.g. `L1`) is obtained from `fresh_lifetime()` and must be unique among region allocations in the same or composable scope.

**Region Handle Move Semantics:** Region handles are move-only; they cannot be copied. When a region handle is passed to any function, ownership transfers (the handle is moved). The function must return it if the caller is to keep it; a parameter that is neither returned nor moved is dropped and released at the end of the body. This ensures exactly one handle exists per region at any time. See §12.1.5 for the special case of `spawn`, and §12.1.6 when a region (or related resources) is carried **inside an actor message** (`call`, `cast`).

A region type of a built-in whose result is bound to another type than `region(L, Space)` is **E2003**. The malformed forms are E2010 (§4.4.1).

#### 4.4.3 Reference Types
Reference types represent pointers to memory: `ref(L, Space, T)`.

```
ref(L1, normal, int)                  // reference to int in region with lifetime L1
```

**Errors (E2010).** `ref(R, Space, T) requires 3 parameters`; `ref: region identifier R cannot be empty`; `ref: element type T cannot be empty`; `ref: invalid memory space '<s>'`. `ref` and `buf` need a lifetime identifier as first parameter (§4.4.1).

#### 4.4.4 Buffer Types
Buffer types represent contiguous arrays: `buf(L, Space, T, N)`. `N` may be either a non-negative integer literal or a runtime-sized identifier whose value has type `int64` in the current type-checking context. Runtime-sized buffers are useful for region-backed collections whose capacity is chosen by a constructor argument.

```
buf(L1, normal, int, 1024)            // buffer of 1024 ints
buf(L1, normal, int64, capacity)      // buffer sized by runtime int64 value `capacity`
```

A literal length is a claim the compiler either decides at compile time or sees checked at the binding: an allocation whose count is a literal is compared with the literal at compile time, and an allocation whose count is known only at run time must be made with `alloc_buf_checked`, which compares the count with the literal once before it allocates (§12.3.3).

Region-backed collections grow functionally: allocate a fresh region and larger `buf`, copy the live elements, and return a record containing the new region handle, capacity, and buffer. Code that needs a runtime size after effectful buffer operations should bind the size to a local value before the operations and use that saved value in the returned record.

**Errors (E2010).** `buf(R, Space, T, N) requires 4 parameters`; `buf: region identifier R cannot be empty`; `buf: element type T cannot be empty`; `buf: invalid memory space '<s>'`; `buf: length N must be non-negative`; `buf: length N must be a non-negative integer literal or runtime int64 identifier`; `buf: runtime length identifier '<n>' is not in scope`; `buf: runtime length identifier '<n>' must have type int64`. A buffer argument of a buffer built-in that is not a `buf(R, Space, T, N)` is E2010 as well (§22.3.3 to §22.3.7).

**Lifetime mismatch (E2003).** A buffer travels with the region it was made in: its lifetime `L` is the region's. A buffer of lifetime `L1` where a buffer of lifetime `L2` is expected is E2003 and cites this section. The message names the buffer's lifetime, the lifetime expected and, for a call argument, the parameter by position: `type mismatch: b is a buffer of lifetime L1, but parameter 1 of first belongs to lifetime L2 in this call (the lifetime of the region or of another argument passed with it); a buffer, view or reference travels with the region it was made in: pass b together with that region`. Pass the buffer together with the region it was made in (§10.3.1).

**A buffer parameter that takes a buffer of any length.** When a function declares a parameter `p: buf(L, Space, T, n)` whose length `n` is an `int64` parameter of the same function, a call may pass a buffer whose length is spelled differently: a literal, or a name other than `n`. The lifetime, the memory space and the element type must still match the parameter's (a mismatch there is E2003, as before). The argument given for `n` in that call is the length the function is told, and the call holds it equal to the length of the buffer passed:

```
fn at(rm: region(LM, normal), msg_n: int64, msg: buf(LM, normal, uint8, msg_n), i: int64) -> uint8 { ... }

at(r, 16, lit, 3)        // lit: buf(L1, normal, uint8, 16): two equal literals, accepted, nothing checked at run time
at(r, n, dyn, 2)         // dyn: buf(L1, normal, uint8, n), n another name than msg_n: one run-time check
at(r, given, lit, 3)     // literal-length buffer, a name for msg_n: one run-time check
at(r, 15, lit, 3)        // ✗ E2313: lit has length 16, msg_n is 15 in this call
at(r, k + 1, lit, 3)     // ✗ E2313: the argument for msg_n is neither a literal nor a name
```

The accepted shapes are these. The buffer's length is a literal or a name, and the argument for `n` is an integer literal or a plain name; the argument for `n` must not be any other expression, because the call reads it a second time to make the comparison and an expression with effects must not run twice. The rule holds for calls to functions of the same module and of other modules, for recursive calls and for calls in tail position, and for a function with several buffer parameters, each with its own length parameter.

The comparison is made where the call is made. When the length argument and the buffer's length are both literals and differ, the call is rejected at compile time with E2313 (`buffer length mismatch: update is given a buffer of length 1568 for a parameter of length msg_n, and msg_n is 1024 in this call`, reported at the buffer argument); when they are equal literals nothing is checked at run time. When either is a name, the call compares the argument's value with the length stored with the buffer once, before the function runs, and a difference ends the actor with `(:explicit, :buf_bounds)` as an out-of-bounds index does, or aborts with status 71 in `main` (§12.3.1, §15.4.6). An argument for `n` that is neither a literal nor a name is E2313 as well (`buffer length: msg_n is the length of a buffer parameter of update and the buffer given has length 1568, so the argument for msg_n must be an integer literal or a name (it is compared with the buffer's length where the call is made)`, reported at the length argument). Inside the function `n` is the value passed, and for a call under this rule it equals the buffer's length.

When the buffer passed has a length spelled exactly as the parameter's (`buf(L1, normal, uint8, msg_n)` for `buf(LM, normal, uint8, msg_n)`, as in a recursive call that passes its own parameters on), the call is accepted as before and no check is made. Buffer safety never depended on the check: every access to a buffer is tested against the length stored with the buffer, not against the type.

Not covered: a buffer with a named length inside a tuple or record parameter type, in a return type, or in the type of a function value; a call through a function value; a call to a foreign binding (§26); a function with another function of the same name and arity; and a named length that is not an `int64` parameter of the function. In those places a buffer whose length is spelled differently from the parameter's is E2003, as before.

A **buffer view**, `buf_view(L, Space, T, N)`, names a window of `N` elements of a buffer or view without copying it. `N` is a non-negative integer literal. Its rules, its built-ins and where a view may and may not go are in §22.3.8.

#### 4.4.5 Atomic memory space

Atomic-capable cells use **`ref(L, atomic, T)`**. The **`atomic`** memory space (second parameter) selects hardware atomic-capable backing; there is no separate **`atomic_ref`** type name. **`alloc_ref(r, initial)`** produces **`ref(R, atomic, T)`** (see §22).

```
ref(L1, atomic, int)                  // reference in atomic memory space
```

An atomic cell written with a type that does not have three parameters, or with an empty region identifier, element type or invalid memory space, is E2010 (`atomic_ref(R, Space, T) requires 3 parameters`).

#### 4.4.6 Device window type

`device_window(L, D)` is the mapped register range of one device. `L` is a lifetime identifier and `D` is a **device tag**, a one-atom tagged tuple type such as `(:my_uart)` that names the device's description. It is created only by `map_device` (§9.2.2), is move-only like a region handle, and is accepted only by `peek` and `poke`; `alloc_ref`, `alloc_buf`, `read_ref`, `write_ref`, and the other region prims reject it. Full rules: [silica_device_actor_specification.md](silica_device_actor_specification.md) §4.7, §4.9.

```
device_window(L1, (:my_uart))    // mapped registers of the device tagged :my_uart
```

### 4.5 Actor Types

#### 4.5.1 Actor Reference Types
Actor references are a primitive type (like `int` or `boolean`):

```
actor_ref                            // actor reference (primitive type)
dangerous_actor_ref                  // FFI worker actor reference (primitive type)
device_actor_ref                     // device-worker actor reference (primitive type)
supervisor_ref                       // supervisor reference (primitive type)
```

The `actor_ref` type is not parameterized by message type. It is a primitive type that represents a reference to an ordinary actor, created by the `spawn()` function. Every actor reference denotes its actor by a 64-bit identity that is never reused. References are compared with the six comparison operators (§7.4), which compare that identity as the pair (position, child number) (§15.1.4); `actor_ref_equal` and `actor_ref_not_equal` (§22.4) are equivalent built-in forms of `==` and `!=`.

The `dangerous_actor_ref` type is distinct from `actor_ref`. It represents a reference to an FFI worker actor that executes outbound foreign calls inside `external_danger` sequences in its behavior. It is created only by `spawn_dangerous(...)`. There is no subtyping or coercion between `actor_ref` and `dangerous_actor_ref`.

The `device_actor_ref` type is distinct from `actor_ref` and from `dangerous_actor_ref`. It represents a reference to a device worker actor that calls `map_device`, `peek`, and `poke` inside `register_rwr` sequences in its behavior. It is created only by `spawn_device(...)` or `spawn_device_registered(...)`. There is no subtyping or coercion among the three reference types. Full rules: [silica_device_actor_specification.md](silica_device_actor_specification.md).

The `supervisor_ref` type is distinct from `actor_ref`. It represents a runtime-managed supervisor created by `spawn_registered_supervisor(...)`. It is not accepted by ordinary `call()` or `cast()`; supervisor maintenance uses `call_supervisor(...)`.

#### 4.5.2 Timer References

```
timer_ref                            // pending timer (primitive type)
```

A `timer_ref` is an opaque primitive value returned by `send_after` (§22.14). It identifies one pending timer, and it may be held in variables, state and messages like any other primitive. All six comparison operators (`==`, `!=`, `<`, `>`, `<=`, `>=`) are accepted on two `timer_ref` values. `==` and `!=` tell whether two values denote the same timer. The order given by `<`, `>`, `<=` and `>=` is unspecified, but it is consistent within one run. Its only other use is `cancel_timer`.

### 4.6 Core Affinity Types

Silica specifies CPU core affinity for actor placement with core ids. A core id is a `uint64`. The form `core_id(n)` denotes exactly the `uint64` value `n`; it is not a distinct type. A set of cores is a `List[uint64,normal]`.

```
core_id                              // Single CPU core identifier: a uint64 (core_id(n) is the same value as n)
performance_cores                     // Built-in: high-performance cores
efficiency_cores                      // Built-in: low-power efficiency cores
```

The `spawn()` function accepts **only** a single logical core index for placement, as its optional last argument, after the stack policy (§15.1.2.2) and the state policy (so it is the fifth argument of `spawn`): a **`uint64`** value or **`core_id(n)`** with **`n: uint64`**. Use `get_cpu_topology()`, `get_efficiency_cores()`, or `get_performance_cores()` to obtain ids, then pass one id.

Lists of core ids, `performance_cores`, and `efficiency_cores` are **not** valid as `spawn`'s core argument.

```silica
spawn(initial_state, behavior, stack_policy(0, :keep_last_message), state_policy(:keep_state_area), 0)
spawn(initial_state, behavior, stack_policy(0, :keep_last_message), state_policy(:keep_state_area), core_id(0))
```

The core an actor is spawned on is the core it is pinned to for its whole life, unless the program moves it to another core (see **Actor Pinning Policy**, §15.1.2).

### 4.7 SIMD Vector Types

Silica provides first-class SIMD vector types for AArch64 architectures using concrete types and marker traits:

#### 4.7.1 Marker Traits for Vector Elements

```
// vec128element.silica — marker trait for NEON 128-bit vector elements
export trait Vec128Element;

impl int8;
impl int16;
impl int32;
impl int64;
impl float32;
```

```
// vecelement.silica — marker trait for SVE scalable vector elements
export trait VecElement;

impl int8;
impl int16;
impl int32;
impl int64;
impl float16;
impl float32;
impl float64;
```

#### 4.7.2 NEON 128-bit Vector Types
Fixed-width 128-bit vectors using NEON instructions:

```
Vec128Int8    // 16 × int8 elements
Vec128Int16   // 8 × int16 elements
Vec128Int32   // 4 × int32 elements
Vec128Int64   // 2 × int64 elements
Vec128Float32 // 4 × float32 elements
Vec128Boolean    // Boolean vector for comparisons
```

**Note**: All NEON vector types use concrete element types. The `Vec128Element` trait marks types that can be used as NEON vector elements.

#### 4.7.3 SVE Scalable Vector Types
Scalable vectors using SVE/SVE2 instructions (size determined at runtime):

```
VecInt8       // Scalable vector of int8
VecInt16      // Scalable vector of int16
VecInt32      // Scalable vector of int32
VecInt64      // Scalable vector of int64
VecFloat16    // Scalable vector of float16
VecFloat32    // Scalable vector of float32
VecFloat64    // Scalable vector of float64
VecBoolean       // Scalable boolean vector
```

**Note**: All SVE vector types use concrete element types. The `VecElement` trait marks types that can be used as SVE vector elements.

#### 4.7.4 SVE Predicate Type
```
Pred          // SVE predicate mask for conditional operations
```

The `Pred` type represents a predicate mask used for conditional vector operations in SVE.

## 5. Built-in Functions and Primitives

Silica provides a comprehensive set of built-in functions and language primitives for common operations. These are always available without requiring imports. A builtin is always called unqualified; a module that defines a function with a builtin's name must call its own function qualified (`module@name(...)`), and an unqualified call to it is a compile error (E2020, §19.3.3).

### 5.1 Print Functions

All print functions require the `device_io` effect. The `device_io` effect is limited to: print (stdout), read from file, write to file, and read from console.

#### 5.1.1 String Printing
```
print(value: string) -> atom proc[device_io]
println(value: string) -> atom proc[device_io]
```

Print a string to stdout. `println` appends a newline. Returns `:ok` on success.

`println_stderr(value: string) -> atom proc[device_io]` writes the string and a newline to standard error in the same way.

A line written by `println` is not split by the output of other actors. Each port guarantees this by its own means: the hosted targets write the text and its newline with one system call (`writev`); the ESP32-S3 console routines hold one console lock from the text to its newline.

#### 5.1.2 Numeric Printing
```
print_int8(value: int8) -> atom proc[device_io]
print_int16(value: int16) -> atom proc[device_io]
print_int32(value: int32) -> atom proc[device_io]
print_int64(value: int64) -> atom proc[device_io]
```

Print integer values to stdout. Returns `:ok` on success.

```
print_uint8(value: uint8) -> atom proc[device_io]
print_uint16(value: uint16) -> atom proc[device_io]
print_uint32(value: uint32) -> atom proc[device_io]
print_uint64(value: uint64) -> atom proc[device_io]
```

The unsigned forms print the value in decimal. Each argument must have exactly the named type.

#### 5.1.3 Floating-Point Printing
```
print_float16(value: float16) -> atom proc[device_io]
print_float32(value: float32) -> atom proc[device_io]
print_float64(value: float64) -> atom proc[device_io]
```

Print floating-point values to stdout. Returns `:ok` on success.

#### 5.1.4 Other Type Printing
```
print_boolean(value: boolean) -> atom proc[device_io]
print_char(value: char) -> atom proc[device_io]
print_atom(value: atom) -> atom proc[device_io]
```

Print boolean, character and atom values to stdout. Returns `:ok` on success.

### 5.2 File I/O Functions

All file I/O functions (read, write, directory operations) require the `device_io` effect.

A target that has no file system rejects a file I/O built-in with **E2220** at compile time. A bare-metal board has none, so `read_lines`, `file_exists`, `delete_file` and `append_file` are rejected there: `the prim 'main.read_lines' cannot be compiled for STM32-L476RG_raw: ... file io is not supported on this target (no filesystem on bare metal)`. The message names the module, the function and the prim.

#### 5.2.1 File Reading
```
read_file(path: string) -> string proc[device_io]
read_lines(path: string) -> list<string> proc[device_io]
```

Read entire file contents or lines from a file.

**Implementation status (2026-10-16).** Only `read_lines`, `file_exists`, `append_file` and `delete_file` of §5.2 exist in the compilers. `read_lines(path: string) -> string` returns the whole content of the file as one string, not a list of lines; there is no `read_file`. `write_file`, `get_file_size`, the directory operations (§5.2.4), `exec_command` (§5.4.2) and `get_cpu_topology_info` (§5.5) are not implemented. The same holds for the matching entries of §22.6, §22.8 and §22.9. The intended `read_lines` result type is kept above as the design.

#### 5.2.2 File Writing
```
write_file(path: string, content: string) -> atom proc[device_io]
append_file(path: string, content: string) -> boolean proc[device_io]
```

Write or append content to a file.

#### 5.2.3 File Operations
```
file_exists(path: string) -> boolean proc[device_io]
delete_file(path: string) -> boolean proc[device_io]
get_file_size(path: string) -> int64 proc[device_io]
```

Check file existence, delete files, and get file sizes.

#### 5.2.4 Directory Operations
```
create_directory(path: string) -> atom proc[device_io]
remove_directory(path: string) -> atom proc[device_io]
list_directory(path: string) -> list<string> proc[device_io]
```

Create, remove, and list directory contents.

### 5.3 String Operations

String operations are pure functions (no effects required).

#### 5.3.1 String Length
```
length_bytes(s: string) -> int64
length_chars(s: string) -> int64
```

These are the only user-available functions for finding the length of strings.

`length_bytes` returns the exact number of bytes in the string, counting every
byte, including `0x00`.

`length_chars` interprets those bytes as UTF-8 and returns the character count.
Bytes that are not part of a well-formed UTF-8 sequence are counted one byte per
character, so `length_chars` is defined for every string and never fails. For a
string that is valid UTF-8 this is the number of Unicode scalar values; for a
string of arbitrary bytes it degrades to the byte count.

#### 5.3.2 String Manipulation
```
concat(a: string, b: string) -> string
substring(s: string, start: int64, end: int64) -> string
substring_until_char(s: string, start: int64, char: char) -> string
```

Concatenate strings and extract substrings. `substring` uses **character-based**
indices (UTF-8 code points), not byte offsets. E.g. `substring("Hi🙂!", 2, 3)` returns
`"🙂"`.

Positions are counted exactly as `length_chars` counts them: each well-formed
UTF-8 sequence is one position, and each byte that is not part of a well-formed
sequence is one position. Indices are therefore byte offsets for input that is
not valid UTF-8.

`concat` and `substring` preserve bytes exactly, including `0x00`; neither
truncates at a NUL byte.

#### 5.3.3 String Predicates
```
starts_with(s: string, prefix: string) -> boolean
ends_with(s: string, suffix: string) -> boolean
contains(s: string, substr: string) -> boolean
```

Check string prefixes, suffixes, and containment.

Each predicate answers `boolean`. A result bound to another type is **E2003** (`starts_with returns boolean, got expected type string`).

### 5.4 Process Execution

#### 5.4.1 Program Arguments
```
program_args() -> List[string, mem(normal)] proc[device_io]
```

Return the arguments the program was started with. Requires the `device_io` effect.

The list holds the arguments in the order they were given, one string for each argument. The program's own
name is not included. Started as `./app build -v`, the program gets `["build", "-v"]`. Started with no
arguments, it gets the empty list.

Each string holds exactly the bytes of its argument as the host passed it. The runtime does not split, join,
expand or decode arguments; quoting and globbing belong to the shell that started the program. An argument may
be the empty string, and it may contain bytes that are not valid UTF-8 (§4.1.6). The string operations of
§5.3 treat such bytes as they treat them in any other string.

`program_args` is called in the body of `main` itself. It may not be called in any other function, including
one that `main` calls, or in an actor's behaviour (E2244). The check is lexical: the call must appear in the
function named `main`. Arguments are input to the program, and the program's input enters at `main`: `main`
passes what an actor needs to that actor in the message that starts its work, so a reader of `main` sees every
place the arguments go. `main` may call `program_args` more than once; each call returns a new list with the
same contents. The list is allocated in `main`'s `normal` memory, like any list `main` builds. Its strings
are not copied: each one refers to the bytes the host passed, which the runtime keeps unchanged for the whole run, as
it keeps string literals. A string sent to an actor is copied like any other message contents.

A raw target has no host to give arguments, so there `program_args` returns the empty list. One program builds
for every target, and a program meant for a board treats the empty list as "no arguments given".

The example prints each argument on its own line. `print_each` receives the list as an ordinary parameter; it
does not call `program_args` itself.

```silica
fn print_each(args: List[string, mem(normal)]) -> atom {
    case args of {
        []: List[string, mem(normal)] -> :ok;
        [h: string, t: List[string, mem(normal)]] -> {
            sequence proc[device_io]
                _: atom <- println(h);
                o: atom <- print_each(t)
            produces
                pure o
            end
        }
    }
}

fn main() -> int64 {
    sequence proc[device_io]
        args: List[string, mem(normal)] <- program_args();
        _: atom <- print_each(args)
    produces
        pure 0
    end
}
```

**Implementation status (2026-12-07).** `program_args` is not yet implemented.

`program_args` called in an actor behavior is **E2244**; only `main` reads the arguments and passes them on in a message. A wrong argument count is E2005.

#### 5.4.2 Command Execution
```
exec_command(command: string, args: list<string>) -> string proc[device_io]
```

Execute a system command and return its output. Requires the `device_io` effect.

### 5.5 System Information

```
get_cpu_topology_info() -> string proc[device_io]
```

Get CPU topology information as a JSON string. Requires the `device_io` effect.

### 5.6 List Operations

All list operations work with the `List[ElementType]` type where `ElementType` must implement `Collectable`. Lists are immutable - all operations return new lists rather than modifying existing lists.

#### 5.6.1 List Construction

```silica
// Create empty list with explicit element type
fn empty[ElementType: Collectable]() -> List[ElementType]
```

#### 5.6.2 Head Operations

```silica
// Prepend an element to the front of a list (returns new list)
// Efficient: uses structural sharing, does not copy existing elements
fn prepend[ElementType: Collectable](item: ElementType, list: List[ElementType]) -> List[ElementType]

// Remove the head element from a list (returns new list)
// Efficient: uses structural sharing, does not copy remaining elements
// Returns empty list if input list is empty
fn remove_head[ElementType: Collectable](list: List[ElementType]) -> List[ElementType]

// Get the head element of a list
// Returns the first element
fn head[ElementType: Collectable](list: List[ElementType]) -> ElementType
// Runtime error if list is empty

// Get the tail of a list (all elements except the head)
// Returns a new list containing all elements except the first
fn tail[ElementType: Collectable](list: List[ElementType]) -> List[ElementType]
// Returns empty list if input list has 0 or 1 elements
```

#### 5.6.3 List Utilities

```silica
// Reverse a list (returns new list with elements in reverse order)
fn reverse[ElementType: Collectable](list: List[ElementType]) -> List[ElementType]

// Get list length
fn length[ElementType: Collectable](list: List[ElementType]) -> int64

// Check if list is empty
fn is_empty[ElementType: Collectable](list: List[ElementType]) -> boolean
```

**Operation Notes:**
- **Uniform list types**: Arguments to **`empty`**, **`prepend`**, **`length`**, and other list operations must have the **same** `List[ElementType]` or `List[ElementType, Space]` type as the surrounding variables and function parameters (§4.2.4).
- **Head operations only**: All list modification operations work only on the head of the list. There are no operations to remove elements from the middle or end of a list.
- **Immutability**: All operations return new lists; they never modify existing lists.
- **Structural sharing**: When prepending or removing the head, Silica uses structural sharing to avoid copying all elements. The original list structure is reused efficiently.
- **Memory effects (`mem`)**: Constructing or growing a list allocates storage in a **Silica memory region**; that allocation must occur under an explicit **`mem(<space>)`** effect declared on a **`sequence`** block. Use **`sequence proc[mem(<space>)]`** … **`produces`** **`pure`** … **`end`**, where **`<space>`** is a memory space such as **`normal`**, **`normal_writethrough`**, **`atomic`**, **`normal_noncacheable`**, etc. (see **§4.4** and `tutorials_and_howtos/memory_region_types.md`). The **same** **`mem(<space>)`** covers the list’s region and **every** additional buffer allocated when the list spine grows. For blocks that also call **I/O** (e.g. **`print`**), declare combined effects, e.g. **`sequence proc[mem(normal), device_io]`**. Compiler implementation details for **`List[T, S]`** as a region-backed bundle are in **`design_documents/list_implementation_design.md`** (silica-compiler).

**Examples:**

```silica
// Create a list
my_list: List[string] <- ["hello", "world"]: List[string];

// Prepend an element (returns new list)
new_list: List[string] <- prepend[string]("new", my_list);
// my_list is unchanged, new_list is ["new", "hello", "world"]

// Remove head element (returns new list)
shorter_list: List[string] <- remove_head[string](my_list);
// my_list is unchanged, shorter_list is ["world"]

// Get head element
first: string <- head[string](my_list);  // "hello"

// Get tail
rest: List[string] <- tail[string](my_list);  // ["world"]

// Reverse list
reversed: List[string] <- reverse[string](my_list);  // ["world", "hello"]

// Check properties
len: int64 <- length[string](my_list);  // 2
empty_flag: boolean <- is_empty[string](my_list);  // false

// Create empty list
empty_list: List[string] <- empty[string]();
```

#### 5.6.4 List `fast_map`

```silica
// Apply a function to every element; the result has the same length and the same element type.
fn fast_map[ElementType, Space](list: List[ElementType, Space], f: fn(ElementType) -> ElementType) -> List[ElementType, Space]
```

`fast_map[T, S](xs, f)` returns a new list whose i-th element is `f` applied to the i-th element of `xs`, in order. The source list is unchanged (lists are persistent). Like `prepend`, `fast_map` allocates, so it is used inside a `sequence proc[mem(<space>)]` block. The result element type is the source element type: `f` has the type `fn(T) -> T`.

`fast_map` runs `f` on the processor's vector unit, one list chunk at a time (a chunk holds 16 bytes of elements, so one chunk is one vector operation: 2 x 64-bit, 4 x 32-bit, 8 x 16-bit or 16 x 8-bit lanes). There is never a fallback to an element-by-element call. The rules that follow make that possible.

**`map` and `fast_map` compared.** Both build a new list from a list and a function. They differ in what the function may be, in the element types, and in how the function is applied. `map` is §5.6.5.

| Property | `map` (§5.6.5) | `fast_map` (§5.6.4) |
| --- | --- | --- |
| Form | `map[T, U, S](xs, f)`; `map[T, S](xs, f)` for U = T | `fast_map[T, S](xs, f)` |
| What the function may be | Any function value of type `fn(T) -> U`: a function literal, a named function, `module@name`, a function-typed parameter or binding. It may call builtins, call other functions, recurse, use integer `/` and `%`, and allocate. | A function visible at the call (a function literal written as the argument, a named function of the same module, or an `inline_fn` of another module) and lane-pure: straight-line arithmetic, comparison and selection on the element, with constants. Otherwise **E4059**. |
| Element types | `T` and `U` are any type a list can hold: numbers, `boolean`, atoms, `string`, records, tuples, lists. | `T` is one of `int8`, `int16`, `int32`, `int64`, `uint8`, `uint16`, `uint32`, `uint64`, `float32`, `float64`. Any other type is **E2022**. |
| Result type | `List[U, S]` (`List[T, S]` in the short form). | `List[T, S]`: the source's element type. |
| Targets | Every target. | A target whose processor has a 128-bit vector unit and for which the compiler has a `fast_map` lowering: `apple_silicon_mac`, `linux_aarch64`, `linux_x86_64`, and `ESP32-S3_raw` for 8-, 16- and 32-bit integer element types only. Every other target, and the ESP32-S3 for the cases its table row lists, rejects the call with **E2220** (the passage below). |
| How the function is applied | Called once for each element. | Never called: its body is compiled into the loop as vector instructions, and one instruction sequence handles a whole 16-byte chunk of elements. |
| Order of application | One element at a time, first element first. | Not observable: the function is pure, so the elements of a chunk are computed together. The result has the elements in the same order. |
| Errors | Argument count **E2005**; argument or result type mismatch **E2003**, reported against the generated function's name (§5.6.5). | Argument count **E2005**; element type **E2022**; function not visible or not lane-pure **E4059**; target without a lowering **E2220**. |
| Overflow | An element is stored at its type's width, so a result that passes the range of an 8- or 16-bit type is cut to that width when it is stored (`uint8` `200 + 100` is stored as 44). | The same, except on `ESP32-S3_raw` for a signed element type, where add, subtract and negate clamp ("Overflow on the ESP32-S3" below). A result that fits the type is the same everywhere. |
| Allocation | On hosts the result is allocated once, with room for every element; on the raw board targets a scalar result is built from several frame blocks (§5.6.5). Nothing is allocated per element apart from what `f` itself returns. | The result is allocated once, with the source list's shape chunk for chunk; nothing is allocated per element. |
| Effects | An ordinary function call for the effect checker: the sequence that contains it does not need `mem(S)` for the call. | Allocates like `prepend`: used inside a `sequence proc[mem(<space>)]` block. |

**Why `fast_map` is faster than `map`.** The reasons are separate, and the first two do not depend on each other.

1. *No call per element.* `map` calls `f` once for every element: each element pays for a call and a return. `fast_map` never calls `f`. The compiler turns the body of `f` into a short sequence of vector instructions (a kernel) and puts that sequence inside the loop.
2. *Several elements per instruction.* A 16-byte vector holds 2 elements of 8 bytes, 4 of 4 bytes, 8 of 2 bytes or 16 of 1 byte, and each kernel instruction works on all of them at once. So the narrower the element type, the more elements each instruction handles. The cost of `map` per element does not depend on the element width.
3. *No per-element bookkeeping.* For each 16-byte chunk `fast_map` does one vector load, the kernel on all the elements of the chunk, and one vector store. There is no per-element stepping of the source list and no address computation for the result element.

What is not the difference: on hosts both functions build the result in one allocation, and `fast_map` on the ESP32-S3 needs one block. `map` does not allocate per element either (§5.6.5), so the saving is not in allocation. On the ESP32-S3 the chip's vector add and subtract are signed and saturating, so for an unsigned element type each add or subtract takes several instructions there ("Overflow on the ESP32-S3" below); the gain on that chip is smaller for unsigned types than for signed ones. The price of the speed is the restrictions in this section: a lane-pure function that is visible at the call, a numeric element type, and a target with a lowering. Measurements, with their method and limits, are in `benchmarking/list_map/README.md`; the specification states no numbers.

**What a chip needs for `fast_map`.** Two conditions, both required:

1. the processor has a 128-bit vector unit, and
2. the compiler has a `fast_map` lowering for that target.

| Target | Chip feature used | `fast_map` |
| --- | --- | --- |
| `apple_silicon_mac` | AArch64 Advanced SIMD (NEON), which every AArch64 processor of the A profile has | compiled |
| `linux_aarch64` | the same | compiled |
| `linux_x86_64` | SSE2, which is part of the x86-64 baseline, so every x86-64 processor has it; nothing newer (no SSE4, no AVX) is required | compiled |
| `x86_64-pc_uefi` | the processor has SSE2, but the compiler has no lowering for this target yet | rejected, **E2220** |
| `ESP32-S3_raw` | the ESP32-S3's vector instructions (Espressif's Processor Instruction Extensions): eight 128-bit registers with 8-, 16- or 32-bit integer lanes, no 64-bit and no floating-point lanes, and multiply for 8- and 16-bit lanes only | compiled for 8-, 16- and 32-bit integer element types; rejected with **E2220** for 64-bit and floating-point element types, for a multiplication over 32-bit elements, and for a kernel deeper than four values; signed overflow differs ("Overflow on the ESP32-S3" below) |
| `STM32-L476RG_raw` | the Cortex-M4 has no vector registers | rejected, **E2220** |

No run-time feature detection is involved. What is needed is fixed by the target, so a program that calls `fast_map` either compiles for a target or is rejected for it, before any code is emitted. On a target that rejects `fast_map`, use `map`.

On `ESP32-S3_raw` the rejection is by element type and by kernel, and each has its own reason in the **E2220** message, reported before any code is emitted: `int64`, `uint64`, `float32` and `float64` elements (the chip has no 64-bit and no floating-point lanes); a kernel that multiplies `int32` or `uint32` elements (the chip multiplies 8- and 16-bit lanes only); and a kernel that needs more than four values at once on its evaluation stack (the chip has eight vector registers). `int8`, `uint8`, `int16`, `uint16`, `int32` and `uint32` elements are compiled otherwise. `STM32-L476RG_raw` rejects every `fast_map`: its Cortex-M4 has no vector registers. `x86_64-pc_uefi` rejects every `fast_map` until it has a lowering.

**Overflow on the ESP32-S3.** This rule is normative. The ESP32-S3's vector add and subtract are signed and saturating. On `ESP32-S3_raw`, in a `fast_map` over a signed element type (`int8`, `int16`, `int32`), add, subtract and negate clamp a result that does not fit the type to the type's largest or smallest value; on every other target, and in `map` on every target including `ESP32-S3_raw`, the result is cut to the type's width when it is stored. An element is stored at its type's width: a narrow integer (8 or 16 bits) computed in ordinary code is held in a 32-bit register and is cut to its type's width only when it is stored as a list element, in `map` and in `fast_map` alike. For `int8`, the element that results from `100 + 100` is 127 on the ESP32-S3 and -56 elsewhere; from `-100 - 100` it is -128 there and 56 elsewhere; from negating -128 it is 127 there and -128 elsewhere. When the true result fits the type, the result is identical on every target. Unsigned element types (`uint8`, `uint16`, `uint32`) are not affected: on `ESP32-S3_raw` their add and subtract are built so that the stored element is exactly the one the other targets store (the `uint8` element that results from `200 + 100` is 44), at the cost of more instructions. Multiplication (8- and 16-bit), the comparisons and the bitwise operations give the same results on every target. A program whose `fast_map` function can overflow a signed element type is therefore not portable between the ESP32-S3 and the other targets; the program is correct on all of them when the element type holds every result.

- **Element type.** `T` is one of `int8`, `int16`, `int32`, `int64`, `uint8`, `uint16`, `uint32`, `uint64`, `float32`, `float64`. Any other type (boolean, string, atom, records, tuples, `float16`) is **E2022**.
- **Argument count.** `fast_map` takes two arguments, the list and the function; another count is **E2005**.
- **Visible function.** `f` must be visible where `fast_map` is called: a function literal written as the argument, a named function of the same module, or an `inline_fn` of another module (`module@name`). A function value held in a binding, a parameter or a record field is not visible.
- **Lane-pure function.** The body of `f` may contain only: the element parameter; constants of the element type; `true` and `false`; `+`, `-`, `*` and negation on elements (negation is `negate_<type>(x)`, for example `negate_int32(x)` or `negate_float64(x)`; it exists for signed integer and float element types only, there is no negate for `uint8` to `uint64`, and a unary minus is **E2013**, §10.3.5); `/` on float elements (integer `/` and `%` can fail and are rejected); `band`, `bor`, `bxor` and `bnot` on integer elements; comparisons `==`, `!=`, `<`, `<=`, `>`, `>=` between elements; `and`, `or` and `not` on booleans; selection `case <boolean condition> of { true -> a; false -> b }` (no guards; the patterns are `true`, `false` or `_`); bindings inside a block (`y: int64 <- x * 2;`); and calls to other visible functions that are themselves lane-pure. Calls are looked through up to 16 deep; recursion is rejected. A body nested more than 8 values deep is rejected.
- **Not allowed.** Calls to builtins such as `print_int64`, calls to functions of other modules that are not `inline_fn`, recursion, integer division and remainder, shifts and rotations (`shl`, `shr`, `sar`, `rotl`, `rotr`), `case` on a value that is not a boolean or with other patterns, allocation (`prepend`, records, strings) and message sends. A function that takes other than one parameter, or that returns a boolean, is also rejected. Every one of these is **E4059**, reported at the function that contains the `fast_map` call.
- **Captured names.** A function literal captures only names bound to integer literals (§3.10, E1072): `n: int64 <- 3;` followed by `fn(x: int64) -> int64 { x * n }` works.

```silica
fn bump(x: int64) -> int64 {
    x * 2 + 1
}

fn example() -> List[int64, mem(normal)] {
    sequence proc[mem(normal)]
        xs: List[int64, mem(normal)] <- [1, 2, 3, 4, 5];
        ys: List[int64, mem(normal)] <- fast_map[int64, mem(normal)](xs, fn(x: int64) -> int64 { bump(x) + 1 });
        zs: List[int64, mem(normal)] <- fast_map[int64, mem(normal)](ys, fn(x: int64) -> int64 { case x > 6 of { true -> x; false -> 0 - x } })
    produces
        pure zs
    end
}
// ys is [4, 6, 8, 10, 12]; zs is [-4, -6, 8, 10, 12]; xs is unchanged.
```

**Error codes.**

| Code | Meaning |
| --- | --- |
| E2005 | `fast_map` is called with other than two arguments: `fast_map expects 2 arguments (list, function)`. |
| E2022 | The element type has no vector lanes: `fast_map over a List whose elements are <T>: fast_map runs its function on the processor's vector unit, and only the integer types, float32 and float64 have vector lanes`. |
| E4059 | The function is not visible where `fast_map` is called, or it is not lane-pure: `function '<enclosing fn>': the function passed to fast_map, '<name>', <reason>. fast_map runs its function on the processor's vector unit, so the function must be visible where fast_map is called and lane-pure: ...`. |
| E2220 | The target has no `fast_map` lowering: `the prim 'fast_map' cannot be compiled for <target>: <reason>`. The reason says whether the processor has no vector unit or the compiler does not lower to it yet, and ends with `use map, which applies the function to one element at a time`. |

**Implementation status.** Implemented with NEON on macOS Apple Silicon and Linux AArch64, and with SSE2 on Linux x86-64. SSE2 has no 64-bit compare, no 8-, 32- or 64-bit multiply and no unsigned compare; the Linux x86-64 lowering builds each of them from SSE2 instructions. On that target the kernel's working registers `xmm0` to `xmm7` are also where float values live, so the ones a kernel uses are saved and restored around the loop, in a save area at the end of the result's frame block. The result list has the source's shape chunk for chunk; each chunk is one vector load, the kernel and one vector store. On ESP32-S3_raw `fast_map` is implemented on the chip's vector instructions for 8-, 16- and 32-bit integer elements: each chunk is one 128-bit load, the kernel on all its lanes and one 128-bit store, and the rules above (element types, multiplication, depth, overflow) are checked before any code is emitted. The ESP32-S3 lowering passes its trials on the physical ESP32-S3 boards: the integer element types give the same results as the hosts, the signed clamping is as described above, and the four rejection programs (64-bit elements, float elements, a multiplication over 32-bit elements) are rejected with E2220 on the ESP32-S3, the STM32 Nucleo and UEFI, each with its target's own message. A `fast_map` call for STM32-L476RG_raw or x86_64-pc_uefi, or for ESP32-S3_raw in a case its table row rejects, is rejected with **E2220** before any assembly is written, by the same pre-emit target check that rejects device constructs on a hosted target (the reason is the target's own, as the table above gives). `reduce` is not implemented; `fast_filter` is §5.6.6. Design and mechanism: `list_implementation_design.md`.

#### 5.6.5 List `map`

```silica
// Apply a function to every element, one element at a time; the result has the same length.
fn map[ElementType, ResultType, Space](list: List[ElementType, Space], f: fn(ElementType) -> ResultType) -> List[ResultType, Space]
// Short form, ResultType = ElementType:
fn map[ElementType, Space](list: List[ElementType, Space], f: fn(ElementType) -> ElementType) -> List[ElementType, Space]
```

`map[T, U, S](xs, f)` returns a new `List[U, S]` whose i-th element is `f` applied to the i-th element of `xs`. `f` is applied to one element at a time, first element first. The result has the same length and order as `xs`, and the source list is unchanged. `map[T, S](xs, f)` is the same call with `U = T`. `map` does not use the processor's vector unit; `fast_map` (§5.6.4) does. The table at the start of §5.6.4 compares the two, and the passage after it says why `fast_map` is faster.

- **The function.** `f` is any function value of type `fn(T) -> U`: a function literal, a named function of the module, `module@name`, or a function value held in a binding or received as a parameter. It need not be pure or lane-pure: it may call builtins (such as `print_int64`), call other functions, recurse, use integer `/` and `%`, and allocate (strings, records, lists).
- **Element types.** `T` and `U` are any type a list can hold: integers, floats, `boolean`, `string`, atoms, records, tuples and lists.
- **Targets.** `map` works on every target.
- **Captured names.** A function literal captures only names bound to integer literals (§3.10, E1072), as for `fast_map`.
- **Allocation.** On the hosts the result is allocated once, in one block with room for every element; `map` allocates nothing per element, apart from what `f` itself returns (a record, string or list result is allocated by `f`). On the raw board targets (ESP32-S3_raw and STM32-L476RG_raw) the result of a scalar `map` does not need one contiguous block of the actor's memory: it is built from several frame blocks (on the STM32-L476RG_raw pieces of 896 bytes, the first holding 52 int64 or 416 int8 elements and each further one 56 int64; on the ESP32-S3_raw pieces of 1920 bytes, the first holding 116 int64 or 928 int8 and each further one 120 int64). A list whose result is larger than the actor's memory ends the actor with `:out_of_memory`, as for any allocation. `fast_map` on the ESP32-S3 keeps the one-block limit.
- **Effects.** `map` allocates its result, so a `map` call needs `mem(S)` of the enclosing `sequence proc[...]` block, exactly like `prepend` and `fast_map`. A call in a sequence that does not declare `mem(S)` is **E3002** ("Effect not declared in caller: mem(normal)"), located at the call. A call outside any sequence block, in the body of an ordinary function, is **E3001**; wrap the call in `sequence proc[mem(<space>)] r: <type> <- <call> produces pure r end`. A call whose space `S` differs from the first `mem(...)` space declared by the sequence is **E3011** ("List primitive effect space mismatch for map"). A sequence block that declares `mem(S)` only because of a `map` call is accepted (the declaration is used, so there is no E3010). A function whose body holds such a sequence needs nothing of its callers: the effect is local to the sequence (§9.3.1 rule 4).
- **Stack.** The loop is a tail call to itself, so the stack does not grow with the length of the list.

```silica
fn digit_sum(n: int64) -> int64 {
    case n == 0 of {
        true -> 0;
        false -> (n % 10) + digit_sum(n / 10)
    }
}

fn example() -> List[int64, mem(normal)] {
    sequence proc[mem(normal)]
        xs: List[int64, mem(normal)] <- [123, 10, 9];
        flags: List[boolean, mem(normal)] <- map[int64, boolean, mem(normal)](xs, fn(x: int64) -> boolean { x > 9 });
        ys: List[int64, mem(normal)] <- map[int64, int64, mem(normal)](xs, digit_sum)
    produces
        pure ys
    end
}
// flags is [true, true, false]; ys is [6, 1, 9]; xs is unchanged.
```

**Which one to use.** `fast_map` for lane-pure arithmetic on integer or float lists where the target has a lowering (§5.6.4); it is rejected for any other function or element type, and on a target without a lowering (E2220). On the ESP32-S3 a signed result that does not fit the type is clamped in `fast_map` and cut to the type's width in `map` (§5.6.4, "Overflow on the ESP32-S3"). `map` for everything else, and on every target.

**Expansion and errors.** The compiler expands `map` before parsing (`parser/list_map_expand.silica`, called from `parser/parser_runner.silica`): each distinct `map[T, U, S]` in a unit becomes a call to a generated function `__silica_map_K` for that (T, U, S), and the generated functions are added to the unit. The generated function is one loop, a tail call to itself for each element. On its first turn it makes the result list, with room for every element in one block, and a private copy of the source list's handle; each turn calls `f` on the next source element, stores the result as the result list's next element in place, and steps the copy to its tail in place. The operations it uses are builtins that only a generated function can name. A type error in a `map` call is reported at the location of the `map` call and its message names `map`, not the generated function: a wrong argument count is **E2005**, and an argument or result of the wrong type is **E2003** (trial `trials/error_enforcement_addition/list_map_errors_trial`). `map` after `@` or `.` (another module's function named `map`, or a field) is left alone, and so is a call `map(...)` without type arguments.

**Implementation status.** Implemented on every target, hosted and boards, because the expansion happens before any target-specific stage. The trials are `trials/list_addition/list_map_*` and `trials/error_enforcement_addition/list_map_errors_trial/`. `reduce` is not implemented; `filter` is §5.6.6. Design and mechanism: `list_implementation_design.md`.

#### 5.6.6 List `filter` and `fast_filter`

```silica
// Keep, in order, the elements for which f returns true; the result is a new list.
fn filter[ElementType, Space](list: List[ElementType, Space], f: fn(ElementType) -> boolean) -> List[ElementType, Space]
fn fast_filter[ElementType, Space](list: List[ElementType, Space], f: fn(ElementType) -> boolean) -> List[ElementType, Space]
```

`filter[T, S](xs, f)` returns a new `List[T, S]` holding, in their original order, the elements of `xs` for which `f` returns `true`. The source list is unchanged. An empty source, or a source in which `f` is true for no element, gives the empty list. `fast_filter[T, S](xs, f)` gives the same result as `filter`, computed on the processor's vector unit. They are the filtering counterparts of `map` (§5.6.5) and `fast_map` (§5.6.4), and the same split applies: `filter` takes any function and any element type on every target, `fast_filter` takes only a lane-pure, visible function over a numeric element type on a target with a lowering.

**`filter`.** `f` is any function value of type `fn(T) -> boolean`: a function literal, a named function, `module@name`, or a function value held in a binding or received as a parameter. It may call builtins, call other functions, recurse, use integer `/` and `%`, and allocate. `T` is any type a list can hold. `filter` works on every target. The compiler generates it as an in-place scalar loop over the list's chunks, one element at a time, first element first, like `map`; on hosts the result is allocated once, with room for every element of the source, and a kept element is stored as the result's next element; on the raw board targets (ESP32-S3_raw and STM32-L476RG_raw) the result of a scalar `filter` is built from several frame blocks and does not need one contiguous block of the actor's memory, as for `map` (§5.6.5), while `fast_filter` on the ESP32-S3 keeps the one-block limit. A captured name follows the rule for `map` (§3.10, E1072). A `filter` call needs `mem(S)` of the enclosing `sequence proc[...]` block, as `map` does (§5.6.5): E3002 when the sequence does not declare it, E3001 when the call is outside any sequence block, E3011 when the call's space differs from the sequence's first declared `mem` space; a sequence that declares `mem(S)` only for a `filter` call is accepted. A type error in a `filter` call is reported at the call and names `filter`: a wrong argument count is **E2005**, and an argument or a result of the wrong type is **E2003**.

**`fast_filter`.** For each 16-byte chunk of the source the function is evaluated for all the lanes at once, which gives a mask, and the kept lanes are copied to the next free slots of the result. The requirements are those of `fast_map` (§5.6.4):

- **Element type.** `T` is one of `int8`, `int16`, `int32`, `int64`, `uint8`, `uint16`, `uint32`, `uint64`, `float32`, `float64`. Any other type is **E2022**.
- **Argument count.** Two arguments, the list and the function; another count is **E2005**.
- **Visible function.** `f` must be visible where `fast_filter` is called: a function literal written as the argument, a named function of the same module, or an `inline_fn` of another module (`module@name`). A function value held in a binding, a parameter or a record field is not visible.
- **Lane-pure function.** The body of `f` has the form allowed for `fast_map` (§5.6.4: straight-line arithmetic, comparison and selection on the element, with constants and bindings, and calls to other visible lane-pure functions; no calls to builtins, allocation or message sends), and it must produce its boolean from comparisons of elements; `and`, `or` and `not` may combine comparisons. A function that takes other than one parameter is rejected. A function that is not visible or not lane-pure is **E4059**, with a message that names `fast_filter` and suggests `filter`.
- **Type errors.** Type problems are reported as for `fast_map`: **E2003**, **E2005**, **E2022**.
- **Allocation.** The result block is sized for the whole source: the handle plus as many chunks as the source has. It is allocated once, and nothing is allocated per element. An empty result is the empty list (handle 0).
- **Effects.** `fast_filter` allocates like `fast_map`: it is used inside a `sequence proc[mem(<space>)]` block.

There is no scalar fallback: on a target where `fast_filter` is rejected, use `filter`.

| Target | `fast_filter` |
| --- | --- |
| `apple_silicon_mac`, `linux_aarch64` | compiled (NEON) |
| `linux_x86_64` | compiled (SSE2) |
| `ESP32-S3_raw` | compiled for 8-, 16- and 32-bit integer element types; rejected with **E2220** for 64-bit and floating-point element types, for a multiplication over 32-bit elements, and for a kernel deeper than four values; signed overflow differs as for `fast_map` |
| `STM32-L476RG_raw` | rejected, **E2220** (the Cortex-M4 has no vector registers) |
| `x86_64-pc_uefi` | rejected, **E2220** |

The E2220 message reads `the prim 'fast_filter' cannot be compiled for <target>: <reason>` and ends with a pointer to `filter`. The ESP32-S3 rejection is by element type and by kernel, as in §5.6.4. The kernel arithmetic on `ESP32-S3_raw` is the same lowering as `fast_map`'s, so the rule "Overflow on the ESP32-S3" (§5.6.4) applies to arithmetic inside the function of a `fast_filter` over a signed element type: add, subtract and negate clamp there, and wrap or are cut to the width elsewhere.

**Why `fast_filter` is faster than `filter`.** `filter` calls `f` once for every element and decides for each element whether to keep it. `fast_filter` evaluates the test for a whole chunk of elements per step, with no call per element and, on `apple_silicon_mac`, `linux_aarch64` and `linux_x86_64`, no branch per element. The gain is smaller than `fast_map`'s, because the kept elements are still copied lane by lane into the result. Measurements are not yet recorded.

**Layout of the result.** A list built by `filter` or `fast_filter` is filled from the front of its storage, so its last chunk may be partly filled. (A list built by `prepend` has a partly filled first chunk, located by the cursor field.) Every list operation is driven by the length field, so both shapes are valid and the result is used like any other list.

```silica
fn is_even(x: int32) -> boolean {
    (x % 2) == 0
}

fn example() -> List[int32, mem(normal)] {
    sequence proc[mem(normal)]
        xs: List[int32, mem(normal)] <- [1, 2, 3, 4, 5, 6];
        a: List[int32, mem(normal)] <- filter[int32, mem(normal)](xs, is_even);
        b: List[int32, mem(normal)] <- fast_filter[int32, mem(normal)](xs, fn(x: int32) -> boolean { (x > 2) and (x < 6) })
    produces
        pure b
    end
}
// a is [2, 4, 6]; b is [3, 4, 5]; xs is unchanged.
```

**Which one to use.** `fast_filter` for a lane-pure test on a numeric list where the target has a lowering; `filter` for everything else, and on every target.

**Error codes.**

| Code | Meaning |
| --- | --- |
| E2003 | An argument or a result of the wrong type. |
| E2005 | A wrong number of arguments. |
| E3001 | `filter` (or `map`) called outside any sequence block. |
| E3002 | `filter` (or `map`) in a sequence that does not declare `mem(S)`. |
| E3011 | The space of the call differs from the sequence's first declared `mem` space. |
| E2022 | `fast_filter` over an element type that has no vector lanes. |
| E4059 | The function passed to `fast_filter` is not visible where it is called, or is not lane-pure; the message names `fast_filter` and suggests `filter`. |
| E2220 | The target has no `fast_filter` lowering, or the ESP32-S3 cannot compile the element type or kernel. |

**Implementation status.** `filter` is implemented on every target. `fast_filter` is implemented with NEON on macOS Apple Silicon and Linux AArch64, with SSE2 on Linux x86-64, and on ESP32-S3_raw for 8-, 16- and 32-bit integer elements; `STM32-L476RG_raw` and `x86_64-pc_uefi` reject it with E2220. The trials are `trials/list_addition/list_filter_*`, `trials/list_fast_filter_addition`, `trials/list_fast_filter_narrow_addition`, `trials/error_enforcement_addition/list_fast_filter_errors_trial` and `trials/error_enforcement_addition/fast_filter_unsupported_target_trial`. `reduce` is not implemented. Design and mechanism: `list_implementation_design.md`.

### 5.7 Checked Integer Arithmetic

```
checked_int64_add(a: int64, b: int64) -> (boolean, int64)
checked_int64_mul(a: int64, b: int64) -> (boolean, int64)
checked_int64_add1(a: int64) -> (boolean, int64)
checked_int64_byte_size(count: int64, element_size: int64) -> (boolean, int64)
```

These are pure built-ins (no effects). Each computes a signed 64-bit result and reports whether it fits:

- `(true, result)` when the exact result is representable as `int64`.
- `(false, _)` when the operation overflows. The second element is then unspecified and must not be used.

`checked_int64_add1(a)` is `checked_int64_add(a, 1)`. `checked_int64_byte_size(count, element_size)` computes the byte size `count × element_size` of a buffer; it also returns `false` when either argument is negative. The runtime uses the same checks when it sizes buffers (`alloc_buf`).

A checked built-in returns `(boolean, int64)`. Binding its result to another type is **E2003** (`checked int64 built-in returns (boolean, int64), got <type>`). Both arguments are `int64`.

## 6. Language Features

### 6.1 Advanced Pattern Matching

#### 6.1.1 Record Patterns
Record patterns allow destructuring record values:

```silica
fn distance_from_origin(p: { x: int, y: int }) -> int {
    case p.x == 0 && p.y == 0 of {
        true -> 0
        false -> p.x * p.x + p.y * p.y  // Simplified for now
    }
}
```

#### 6.1.2 Variant Patterns
Variant patterns match against sum type constructors:

```silica
// Note: Sum types and variant patterns not yet implemented in experiments
// This shows the intended future syntax

fn handle_result(success: boolean, message: string) -> string {
    case success of {
        true -> "Success: " + message
        false -> "Error: " + message
    }
}
```

### 6.2 Exception Handling

#### 6.2.1 Exception Types
Silica provides structured exception handling:

```silica
type exception =
    DivisionByZero
  | InvalidArgument(string)
  | FileNotFound(string)
```

#### 6.2.2 Throwing Exceptions
Safe division using case expressions:

```silica
fn safe_divide(x: int, y: int) -> int {
    case y == 0 of {
        true -> 0  // Return 0 for division by zero
        false -> x / y
    }
}
```

#### 6.2.3 Result Handling
Error handling through return values (exceptions not yet implemented):

```silica
fn main() -> int {
    sequence
        result:int <- safe_divide(10, 2);
        // In future: proper error handling with Result types
    produces pure result
    end
}
```

#### 6.2.4 AArch64-Specific Exception Handling Patterns

Silica integrates with AArch64 hardware exception mechanisms to provide efficient and safe error handling. The language exposes AArch64 exception handling capabilities through structured error handling patterns.

**AArch64 Exception Types:**

AArch64 hardware generates exceptions for various error conditions:

- **Synchronous Exceptions**: Generated by instruction execution (e.g., division by zero, memory access violations)
- **Asynchronous Exceptions**: Generated by external events (e.g., interrupts, system calls)
- **System Errors**: Generated by system-level conditions (e.g., MTE tag faults, pointer authentication failures)

**Hardware Exception Integration:**

Silica integrates with AArch64 exception handling mechanisms:

```pseudocode
// AArch64 exception handling flow
function handle_hardware_exception(exception_type, exception_info):
    case exception_type of {
        DIVISION_BY_ZERO -> {
            // AArch64 generates synchronous exception for division by zero
            // Silica runtime converts to language-level error handling
            raise_exception(DivisionByZero)
        }
        MEMORY_ACCESS_VIOLATION -> {
            // AArch64 generates synchronous exception for invalid memory access
            // Silica runtime converts to language-level error handling
            raise_exception(InvalidMemoryAccess(exception_info.address))
        }
        MTE_TAG_FAULT -> {
            // AArch64 MTE generates tag fault exception
            // Silica runtime converts to language-level error handling
            raise_exception(MemoryTagMismatch(exception_info.address, exception_info.tag))
        }
        POINTER_AUTHENTICATION_FAILURE -> {
            // AArch64 PAC generates authentication failure exception
            // Silica runtime converts to language-level error handling
            raise_exception(PointerAuthenticationFailed(exception_info.address))
        }
        _: ExceptionType -> {
            // Other AArch64 exceptions
            raise_exception(SystemError(exception_type, exception_info))
        }
    }
end function
```

**Exception Handling in Actor Contexts:**

Actors handle exceptions independently, providing isolation:

```silica
// Actor behavior with exception handling (inline record types only; §3.4.2)
fn safe_calculator(msg: { command: string, value: int64 }, state: int64) -> int64 {
    case msg.command of {
        "divide" -> {
            divisor: int64 <- msg.value;
            case divisor == 0 of {
                true -> { result: 0, error: Some(DivisionByZero) };
                false -> {
                    result: int64 <- state / divisor;
                    { result: result, error: None }
                }
            }
        }
        "multiply" -> {
            // Multiplication (no error possible)
            result: int64 <- state * msg.value;
            { result: result, error: None }
        }
        _: string -> {
            // Unknown command
            { result: 0, error: Some(InvalidArgument(msg.command)) }
        }
    }
}
```

**AArch64 Hardware Exception to Silica Error Mapping:**

The runtime maps AArch64 hardware exceptions to Silica error types:

| AArch64 Exception | Silica Exception Type | Handling Strategy |
|------------------|----------------------|------------------|
| Division by zero (`DIV`) | `DivisionByZero` | Check divisor before division, return error |
| Memory access violation (`SEGV`) | `InvalidMemoryAccess(address)` | Bounds checking, region validation |
| MTE tag fault (`SEGV_MTESERR`) | `MemoryTagMismatch(address, tag)` | Tag validation, memory safety checks |
| Pointer authentication failure (`SEGV_PACERR`) | `PointerAuthenticationFailed(address)` | PAC validation, pointer integrity checks |
| Illegal instruction (`SIGILL`) | `IllegalInstruction(opcode)` | Instruction validation, feature detection |
| Floating-point exception (`SIGFPE`) | `FloatingPointError(operation)` | FP operation validation, NaN handling |

**Exception Handling Best Practices:**

**Practice 1: Check Before Operations**

Always check conditions before operations that may generate hardware exceptions:

```silica
fn safe_divide(x: int64, y: int64) -> Ok(int64) | Error(string) {
    case y == 0 of {
        true -> Error("Division by zero");
        false -> Ok(x / y)
    }
}
```

**Practice 2: Use Result Types for Error Propagation**

Use Result types to propagate errors without exceptions:

```silica
fn process_with_errors(x: int64, y: int64) -> Ok(int64) | Error(string) {
    sequence
        // Chain operations with error handling
        result1: Ok(int64) | Error(string) <- safe_divide(x, y);
    produces pure case result1 of {
            Ok(value) -> {
                // Continue processing
                Ok(value * 2)
            }
            Error(msg) -> {
                // Propagate error
                Error(msg)
            }
        }
    end
}
```

**Practice 3: Actor Exception Isolation**

Actors handle exceptions independently, providing isolation:

```silica
// Actor with robust error handling (inline record state; §3.4.2)
fn robust_actor(
    msg: { value1: int64, value2: int64 },
    state: { value: int64, error_count: int64 }
) -> { value: int64, error_count: int64 } {
    sequence
        result: Ok(int64) | Error(string) <- process_with_errors(msg.value1, msg.value2);
    produces pure case result of {
            Ok(value) -> {
                { value: value, error_count: state.error_count }
            }
            Error(msg) -> {
                { value: state.value, error_count: state.error_count + 1 }
            }
        }
    end
}
```

**AArch64 Exception Handling Performance:**

Exception handling has performance implications:

- **Hardware Exception Overhead**: Hardware exceptions incur significant overhead (~1000-10000 cycles)
- **Software Error Checking**: Software checks (e.g., `if divisor == 0`) have minimal overhead (~1-2 cycles)
- **Result Type Overhead**: Result type pattern matching has minimal overhead (~2-5 cycles)
- **Best Practice**: Prefer software checks over hardware exceptions for performance

**Exception Handling Examples:**

**Example 1: Division by Zero Prevention**

```silica
fn safe_division(x: int64, y: int64) -> Ok(int64) | Error(string) {
    case y == 0 of {
        true -> Error("Division by zero");
        false -> Ok(x / y)
    }
}
```

**Example 2: Memory Access Validation**

```silica
fn safe_memory_access(ref: ref(R, normal, int), index: int) -> Ok(int64) | Error(string) {
    case index < 0 or index >= buffer_length(ref) of {
        true -> Error("Index out of bounds");
        false -> Ok(read_ref(ref, index))
    }
}
```

**Example 3: MTE Tag Validation**

```silica
fn safe_tagged_access(ptr: ref(R, normal, { payload: int64 })) -> Ok({ payload: int64 }) | Error(string) {
    tag_valid: boolean <- check_tag_nodedata(ptr);
    case tag_valid of {
        false -> Error("Tag mismatch - potential use-after-free");
        true -> Ok(read_ref(ptr))
    }
}
```

**Cross-References:**
- See §20.1.2 (fallible results, inline sum types) for `Ok(…) | Error(…)` usage
- See Section 15.3 (Actor Failure and Supervision) for actor exception handling
- See Section 21.3.3 (MTE Runtime Integration) for MTE exception handling
- See Section 21.4.5 (PAC Authentication Failure Handling) for PAC exception handling
- See Section 12.4 (Memory Safety Guarantees) for memory access exception prevention
- See Section 15.1.2.1 (AArch64 Runtime Integration) for hardware exception integration
- See Section 6.2.1 (Exception Types) for exception type definitions
- See Section 6.2.2 (Throwing Exceptions) for exception throwing semantics

### 6.3 Advanced Effects

#### 6.3.1 Effect Composition
Effects can be combined:

```silica
effect io_and_mem = [device_io, mem(normal)]

fn combined_operation() -> int {
    sequence proc[io_and_mem]
        // Operations that require both I/O and memory effects
    produces pure 42
    end
}
```

## 7. Basic Expressions

### 7.1 Literals
Literal expressions evaluate to their corresponding values:

```
42          // evaluates to integer 42
true        // evaluates to boolean true
'a'         // evaluates to character 'a'
"hello"     // evaluates to string "hello"
()          // evaluates to unit value
:ok         // evaluates to atom :ok
```

### 7.2 Identifiers
Identifier expressions evaluate to the value bound to that identifier in the current scope.

```
x           // evaluates to the value of variable x
my_function // evaluates to the function bound to my_function
```

### 7.3 Arithmetic Expressions
Arithmetic operators work on integers:

```
x + y       // integer addition
a - b       // integer subtraction
m * n       // integer multiplication
p / q       // integer division (truncates toward zero)
r % s       // integer remainder
```

Arithmetic operators also work on the float types `float16`, `float32` and `float64`; both operands have the same type, and there is no conversion between widths.

**Literal operands.** A numeric literal has no width of its own. It is unsized until context fixes it:

1. A literal takes the type its position expects: the declared type of a binding, a parameter, a function result, a record field, a tuple or list element, or a typed tuple pattern. `x: float32 <- 1.5` is a `float32`; `print_float32(1.5)` passes a `float32`.
2. Otherwise, as an operand of an arithmetic or comparison operator it takes the type of the other operand: with `x: float32`, `x + 1.5` and `x < 1.5` are `float32` operations; with `f() -> float64`, `f() + 1.5` is `float64`. This applies through parentheses and through arithmetic made only of literals: in `x == 3.0 - 1.5` the right-hand side is a `float32`.
3. Where nothing fixes it, an integer literal is `int64` and a float literal is `float64`: `1.5 + 2.5 == 4.0` is a `float64` comparison, and `(a, n) <- (1.5, 2)` binds `a: float64`.

Two operands that are not literals must have the same type; `x32 + y64` is E2003.

### 7.3.1 Bitwise Expressions
Bitwise expressions are available on every unsigned integer width: `uint8`, `uint16`, `uint32` and `uint64`; the arithmetic shift `sar` is available on every signed width: `int8`, `int16`, `int32` and `int64`. The width is part of the language on every target and does not change by phase.

```
a bor b     // bitwise OR
a band b    // bitwise AND
a bxor b    // bitwise exclusive OR
bnot a      // bitwise complement
a shl n     // logical left shift by n bits
a shr n     // logical right shift by n bits (unsigned a)
s sar n     // arithmetic right shift by n bits (signed s)
a rotl n    // rotate left by n bits within the width of a
a rotr n    // rotate right by n bits within the width of a
```

`bor`, `band`, `bxor`, `bnot`, `shl`, `shr`, `sar`, `rotl`, and `rotr` are keyword operations. These operations are pure and have effect `[]`.

- `bor`, `band`, and `bxor` take two operands of the same unsigned type T and return T. An integer literal operand takes the type of the other operand, so `1023 band status` on a `uint32` is a `uint32`. Float literals follow the same rule (§7.3).
- `bnot` takes one operand of unsigned type T and returns T. It complements the bits within the width of T: `bnot` of the `uint8` value 2 is 253, and `bnot` of the `uint16` value 0 is 65535.
- `shl` and `shr` take a left operand of unsigned type T and a shift amount, and return T. The amount is an `int64`, or a value of type T (so `one shl (pin band 31)` on `uint32` values is allowed). A literal amount must be in the range `0..W-1`, where W is the bit width of T (`0..7`, `0..15`, `0..31` or `0..63`); a literal outside that range is `E2003`. `shl` shifts in zeros and discards the bits shifted out of the width of T, so `3 shl 7` on `uint8` values is 128 and `255 shl 8` on `uint16` values is 65280. `shr` is a logical shift: it shifts in zeros.
- `sar` takes a left operand of signed type S (`int8`, `int16`, `int32` or `int64`) and a shift amount, and returns S. It is an arithmetic shift: the sign bit is copied into the vacated high bits (sign-extending, rounding toward negative infinity), so `sar` of the `int8` value -128 by 1 is -64, of -1 by 7 is -1, and of 127 by 6 is 1. The amount is an `int64` or a value of type S; a literal amount must be in `0..W-1` for the width W of S, and a literal outside that range is `E2003`. `sar` has the same precedence and associativity as `shl` and `shr`. An unsigned operand to `sar` is `E2003` (use `shr`), and a signed operand to `shr` is `E2003` (use `sar`).
- `rotl` and `rotr` take a left operand of unsigned type T and a rotate amount, and return T. The bits rotated out of one end of the width of T re-enter at the other end, so `rotl` of the `uint8` value 129 (0x81) by 1 is 3 and `rotr` of 129 by 1 is 192 (0xC0). The amount is an `int64` or a value of type T, as for `shl` and `shr`, and counts modulo the width W of T: an amount of 0 or W returns the operand and W+1 rotates by 1. Unlike the shifts, a literal rotate amount is not range-checked. `rotl` and `rotr` have the same precedence and associativity as `shl` and `shr`. A signed operand is `E2003`.
- Every result is truncated to the width of its operand type T; no operation widens its operands.
- Both operands of `bor`, `band`, and `bxor`, and the operand of `bnot`, must have the same unsigned type. A signed operand (`int8`, `int16`, `int32`, `int64`) or a mix of widths is `E2003`, and the language has no conversion: produce each operand in the unsigned type it is used in.

### 7.3.2 Constant-Time Builtins

Three builtin functions work on `uint8`, `uint16`, `uint32` and `uint64`. All operands and the result have the same one type T, and they may be used anywhere (in an ordinary function, in an `inline_fn`, in a `con_time_fn`, §3.4.1.3). They are pure and have effect `[]`.

```
con_time_eq(a, b)         // all ones if a == b, otherwise 0
con_time_lt(a, b)         // all ones if a < b (unsigned), otherwise 0
con_time_select(m, a, b)  // (a band m) bor (b band bnot m)
```

- "All ones" is the largest value of T (255, 65535, 4294967295 or 18446744073709551615), so the result of `con_time_eq` and `con_time_lt` is a mask that `band` and `con_time_select` use directly.
- `con_time_select(m, a, b)` is exactly `(a band m) bor (b band bnot m)`: with an all-ones mask it returns `a`, with a zero mask it returns `b`, and with any other mask it mixes the bits of `a` and `b`.
- `con_time_lt` compares as unsigned numbers, also on `uint64` values whose high bit is set.
- On all five targets each builtin compiles to straight-line code with no conditional branch.
- A signed operand, a mix of types, or a non-integer operand is `E2003`; a wrong number of arguments is `E2005`.

A fourth constant-time builtin, `con_time_buf_eq(region, a, b)`, compares two whole buffers and returns a `uint64` mask. It touches memory, so it is not a pure expression builtin: it needs a sequence `proc[mem(Space)]` and cannot be used inside a `con_time_fn` (`E4056`). It is defined in §22.3.5.

```silica
con_time_fn ct_min(a: uint64, b: uint64) -> uint64 {
    below: uint64 <- con_time_lt(a, b);
    con_time_select(below, a, b)
}
```

**Errors.** A `con_time_eq`, `con_time_lt` or `con_time_select` call with the wrong number of arguments is **E2005** (`con_time_eq expects 2 argument(s)`). Every operand and the result are of one type among `uint8`, `uint16`, `uint32` and `uint64`; any other operand or result type is **E2003** (`con_time_eq works on uint8, uint16, uint32 or uint64 values, every operand and the result of one type`). `to_int64` and `to_uint64` take a named integer value (E2003).

### 7.4 Comparison Expressions
Comparison operators return boolean values:

```
x == y      // equality
a != b      // inequality
p < q       // less than
r <= s      // less than or equal
m > n       // greater than
u >= v      // greater than or equal
```

The six comparison operators are also defined on the actor reference types (`actor_ref`, `dangerous_actor_ref`, `device_actor_ref`, `supervisor_ref`). They compare actor identities as the pair (position, child number) (§15.1.4). Both operands must have the same reference type; mixing reference types is an error (`E2003`). The built-in functions `actor_ref_equal` and `actor_ref_not_equal` (§22.4) are equivalent to `==` and `!=`.

**Equality on sum values.** `==` and `!=` on a value of a sum type compare identity, not contents. A sum value is held in one word. For an atom variant the word is the atom, so `:none == :none` is true and a comparison against an atom literal behaves as written. For a variant with fields (a tagged tuple such as `(:some, 4)` or a record variant) the word is a reference to the payload, so `==` is true only when both sides are the same value: the same binding, or a value derived by passing that same reference. Two separately built `(:some, 4)` values are not `==` (`!=` is true). Contents are never compared. A value with fields that is copied into another actor by a message or a reply is a copy (§15.4.7.3), so the copy is a different value and is not `==` to the original; an atom variant is still the same atom. To compare contents, match with `case` on the variant and compare the fields. `==` and `!=` on a tuple or a record are rejected at compile time as E2003 (§10.3.1). Trial `native_emitter_actors_addition/sum_equality_identity`.

```
fn same(a: :none | (:some, int64), b: :none | (:some, int64)) -> boolean {
    a == b                       // identity
}
x: :none | (:some, int64) <- (:some, 4);
same(x, x)                       // true
same((:some, 4), (:some, 4))     // false: two separately built values
same(:none, :none)               // true
// contents: case a of { (:some, p: int64) -> case b of { (:some, q: int64) -> p == q; :none -> false }; :none -> false }
```

The comparison built-ins take two operands of one type; a wrong operand count is **E2005** and a result position of another type is E2003.

### 7.5 Logical Expressions
Logical operators work on booleans:

```
not p       // logical negation
p and q     // logical conjunction
r or s      // logical disjunction
```

### 7.6 Function Application
Function application has the form `function(arg1, arg2, ..., argN)`:

```
add(3, 4)           // applies add function to 3 and 4
length_bytes("hello")   // applies length_bytes built-in to string (byte length)
f()                 // applies nullary function
```

### 7.7 Grouping
Parentheses can be used to group expressions and override precedence:

```
(2 + 3) * 4         // evaluates to 20, not 14
not (p and q)       // equivalent to (not p) or (not q)
```

### 7.8 Order of Evaluation of Operands

**This describes the order the compiler implements today; the language does not yet guarantee it.** When both operands of a binary operator, or of a two-operand built-in called like a function such as `concat(x, y)`, are calls with effects (for example both print), the order in which the two calls run depends on where the operation stands in the program. The Mac host and ESP32 compilers follow the same rule; the Nucleo board compiler follows them. A program must not rely on side effects in both operands of one operator: bind the operands first, in the order wanted (`x: T <- left(); y: T <- right(); x + y`).

Measured on the Mac host with operands that each print a line (trials `native_emitter_islands_addition/operand_order_*`):

- **The operation is the whole body of a function** (`fn f(p, q) -> int64 { a(p) + b(q) }`): the RIGHT operand runs first (`b`, then `a`). Measured for `+`, `/`, `<`, `==` on int64, `concat` and `==` on string, and for `+` with a case whose arm is a block as the right operand.
- **The operation follows a named binding in the function body** (`k: int64 <- p; a(k) + b(q)`): the LEFT operand runs first. Measured for the same six operations.
- **The operation is the body of a typed case arm** (`n: int64 -> a(n) + b(q)`): the LEFT operand runs first. Measured for the same six operations.
- **The value of a discarded binding** (`_: int64 <- a(p) + b(q)` in a sequence block): the RIGHT operand runs first. Measured for `+`, `/`, `<`, `==` on int64, `concat` and `==` on string.
- **Inside the sequence block of `main`**: `concat(a(), b())` as an argument of `println` runs the RIGHT operand first; `na() + nb()` and `na() - nb()` as arguments of `print_int64`, and `a() == b()` on strings as a case scrutinee, run the LEFT operand first. The order differs between the built-in and the operators in the same block.
- **Arguments of a call to a user function** are separate from operator operands and are always evaluated from left to right (`sub(a(p), b(q))` runs `a`, then `b`), as for an `inline_fn` (§3.4.1.2).

Example (Mac host):

```
fn f(p: int64, q: int64) -> int64 { a(p) + b(q) }                  // prints b, then a
fn g(p: int64, q: int64) -> int64 { k: int64 <- p; a(k) + b(q) }   // prints a, then b
```

Other positions (int32 operands, a case as the left or right operand of a function-body operation) have not been measured and nothing is stated for them.

## 8. Type System

### 8.1 Type Constructors
Type constructors define how to build complex types from simpler ones.

Built-in type constructors:
- `ref<R, S, T>` - reference in region R, space S, to type T
- `buf<R, S, T, N>` - buffer in region R, space S, of N elements of type T

Composite types are written **inline** only (§3.4.2). For example, a stack holding integers might use the parameter type `{ elements: List[int32, normal], size: int32 }`—not a separate named alias.

### 8.2 Type Equivalence and Subtyping

#### 8.2.1 Structural Equivalence
Types are equivalent if they have the same structure:

```
int ≡ int                                   // primitive types
(int, boolean) ≡ (int, boolean)                   // tuple types
{a: int, b: boolean} ≡ {a: int, b: boolean}       // record types
```

#### 8.2.2 Structural equivalence for composite types
User-defined composite types are **not named** (§3.4.2). Equivalence is **structural**: two inline types are equivalent when their structure matches exactly (same tuple shape, same record fields and field types, same tagged-tuple tag and components, etc.).

```
{ x: int64, y: int64 } ≡ { x: int64, y: int64 }
(int64, boolean) ≡ (int64, boolean)
```

#### 8.2.3 Subtyping Rules and Trait-Based Polymorphism

Silica has no structural subtyping - all types must match exactly. Polymorphism is achieved through independent trait implementations:

**No Structural Subtyping:**
```
// Types must match exactly; no widening:
// (int64, int64) is distinct from (int64, int32)
```

**Trait-Based Polymorphism:**
Traits are independent behavioral specifications. Multiple traits can be implemented for the same concrete type. Since every call site names the trait explicitly via `@`, conflicts between traits that define the same method name are impossible.

```silica
// display.silica — each trait is in its own file
export trait Display;
export to_string/1;

provided {
    fn to_string(d: Display) -> string { "default" }
}

impl fn to_string(n: int64) -> string { "int" }
```

```silica
// comparable.silica
export trait Comparable;
export equals/2;

required {
    fn equals(a: Comparable, b: Comparable) -> boolean;
}

impl fn equals(a: int64, b: int64) -> boolean {
    a == b
}
```

```silica
// usage
use display;
use comparable;

fn describe(value: int64) -> string {
    display@to_string(value)
}

fn compare_values(a: int64, b: int64) -> boolean {
    comparable@equals(a, b)
}
```

**Trait Independence:**
- Traits never reference or inherit from other traits
- No trait-to-trait composition
- Each trait lives in its own file; `traitname@method(value)` calls are always unambiguous

#### 8.2.4 Collectable Trait

The `Collectable` trait is a marker trait indicating that a type can be collected in lists. Marker traits have no provided or required methods; they serve only for compile-time type checking.

```silica
// collectable.silica (stdlib)
export trait Collectable;

// Automatically declared for all inline struct instances (by language rule)
impl { x: int64, y: int64 };

// Can be checked at compile time
fn collect_items(items: List[Collectable]) -> int64 {
    // Process list of any Collectable type
    0
}
```

**Element types that are not values.** A `List[T, S]` holds values, so `T` is a type of a value: a number, `boolean`, atom, `string`, record, tuple, sum, function or list. `discard`, and an effect written where the element type goes (`List[mem(normal), mem(normal)]`), are not the type of a value and are rejected with **E2023** (`List element type discard is not the type of a value: ... (got List[discard, mem(normal)])`): at a list type annotation (a binding, a parameter, a return type) at that declaration, and at the bracket arguments of any list builtin (`empty`, `prepend`, `map`, `filter`, ...) at the call. The shapes that are accepted and rejected as elements are listed in `Phase1_TODOs/list_map_filter_reduce_and_hardening_todo.md` (TODO 2); the rejection trials are in `trials/error_enforcement_addition/list_element_errors_trial`.

**Automatic Collectable Implementation**

The following types automatically implement `Collectable` without requiring explicit `impl` declarations. These automatic implementations are language rules, not explicit code. The compiler treats these types as `Collectable` by default. No explicit `impl Collectable for ...` declarations are needed or allowed for these built-in cases.

**Primitive Types (Automatic Collectable):**

All built-in scalar types below implement **`Collectable`** by language rule. **Signed and unsigned integer types of each width are treated symmetrically** (for example `int32` and `uint32` are both **`Collectable`**).

- `unit`
- `boolean`
- `int8`, `uint8`
- `int16`, `uint16`
- `int32`, `uint32`
- `int64`, `uint64`
- `float16`
- `float32`
- `float64`
- `char`
- `string`
- `atom`

**Function Types (Automatic Collectable):**
All function types of the form `(T1 -> T2)` where `T1` and `T2` are concrete types automatically implement `Collectable`. This includes:
- Simple function types: `(int64 -> int64)`, `(string -> boolean)`, etc.
- Higher-order function types: `((int64 -> int64) -> string)`, `((string -> boolean) -> (int64 -> int64))`, etc.
- Functions with any arity: `(int64, string -> boolean)`, `(int64, int64, int64 -> int64)`, etc.

**Tuple Types (Automatic Collectable):**
All tuple types of the form `(T1, T2, ...)` where all `Ti` are concrete types automatically implement `Collectable`. This includes:
- `(int64, string)`
- `(uint8, int64, string)`
- `(boolean, int64, string)`
- `((int64 -> int64), string)` (tuples containing functions)
- Any combination of concrete types

**Struct Types (Automatic Collectable):**
All inline struct instances automatically implement `Collectable`:
```silica
{ x: int64, y: int64 }  // Inline struct literal
// This struct instance automatically implements Collectable
```

**Inline sum types (Automatic Collectable):**
Inline sum types (§4.2.5) whose components satisfy the usual `Collectable` rules automatically implement `Collectable` by language rule; no explicit `impl` is required.

**List Type (Automatic Collectable):**
The `List` type itself automatically implements `Collectable`, enabling nested lists:
```silica
// List[ElementType] automatically implements Collectable for any ElementType
// This allows: List[List[string]], List[List[List[int64]]], etc.
```

**Type Checking Rules for Lists:**
- All elements in a list literal must have exactly the same type
- The type annotation `List[ElementType]` or `List[ElementType, Space]` must match the types of all elements exactly after any compile-time resolution of placeholders (see **Collectable element placeholder** below)
- Mixing different types in a list literal is a compile-time error, even if both types implement `Collectable`
- Every list element type (concrete or resolved from a placeholder) must implement `Collectable`
- `List` alone (without an element type position) is not a valid type

**Collectable element placeholder (`List[Collectable, Space]` and `List[Collectable]`):**

Silica allows the **`Collectable`** trait name in the element-type position of a list type as a **compile-time placeholder**, not as a runtime heterogeneous list. This is an optional alternative to spelling a concrete element type at every list position when specialization from context is desired.

```silica
// Placeholder in a type position; resolved before codegen for this value flow
keys: List[Collectable, mem(normal)]

// Equivalent after resolution for one binding (example)
keys: List[(int32, string), mem(normal)]
```

**Meaning:** `List[Collectable, S]` (or `List[Collectable]` when space is inferred from the same value flow) means “some single concrete `T` such that `T` implements `Collectable`.” The compiler **must** resolve `T` to a concrete inline type before monomorphizing list primitives (`empty`, `prepend`, `length`, pattern matching, and buffer lowering). At runtime each list still holds **one homogeneous** element type, identical to `List[T, S]` with concrete `T`.

**Resolution sources (checked in order when a placeholder appears):**
1. **Binding or parameter annotation** on the same value flow — e.g. `xs: List[int64, normal] <- empty()` is not a placeholder.
2. **Expected type** from a `let` / parameter / return position — e.g. `xs: List[int64, normal] <- empty()` when `empty` is declared to return `List[Collectable, normal]` for stdlib list primitives.
3. **Scrutinee-driven list operations** — e.g. a list pattern or list primitive argument resolves list element placeholders from the resolved `List[T, S]` scrutinee or parameter type.
4. **Explicit bracket instantiation** at a list call site — e.g. `empty[int64, normal]()` when the programmer prefers explicit spelling for list primitives.

**Errors:** If `Collectable` cannot be resolved to exactly one concrete `T` for a value flow, the compiler reports an ambiguity or missing-context error. Unresolved `List[Collectable, S]` must not reach codegen.

**When to use concrete `T` vs placeholder:** Use **`List[T, S]`** with concrete `T` when the element type is known at the write site. Use **`List[Collectable, S]`** in **shared list stdlib** modules and list type schemas where the same source must serve all `Collectable` instantiations without duplicating functions per element type. Bracket specialization at list call sites (`operation[T, mem(S)](...)`) remains valid but is **not required** when context resolution applies.

**Standard generated structures:** Graph, ordered set/map, heap, and priority-queue families use the Phase 1 trait-oriented constructor function-record model rather than public `Collectable` placeholders for construction. Collection variables declare explicit collection types, including memory effects; constructors take inline records whose comparator/extractor fields witness node id, key, value, item, priority, edge payload, and weight types. **Algorithm authority (locked):** [Phase1_TODOs/data_structure_to_algorithms.md](Phase1_TODOs/data_structure_to_algorithms.md) — Adams weight-balanced trees for ordered collections and live graphs; Brodal–Okasaki heaps for `Heap` and `PriorityQueue`; Okasaki skew binary random-access lists for dense matrix graphs and tree child sequences; CSR graphs as O(V+E) snapshots from live WBT graphs. Trait API authority: `Phase1_TODOs/data_structures_as_traits.md`. Representation shapes and naming: `graph_representation_design.md`, `balanced_tree_and_heap_design.md`, `btree_set_design.md` (ordered set/map). Generated representation records store concrete inline payload/list types after constructor-record checking. All public mutators return new values (functional persistence); ordered comparators return `atom` values `:less`, `:equal`, or `:greater`.

**Note**: While many types implement `Collectable`, a list can only contain elements of a single, specific type after resolution. For example, a resolved `List[string]` cannot contain `int64` values, even though both `string` and `int64` implement `Collectable`.

**Trait-Based Polymorphism Examples:**

**Example 1: Basic Trait Polymorphism**

```silica
// display.silica
export trait Display;
export show/1;

required {
    fn show(d: Display) -> string;
}

impl fn show(p: {x: int64, y: int64}) -> string {
    format("Point({}, {})", p.x, p.y)
}

impl fn show(r: {width: int64, height: int64}) -> string {
    format("Rectangle({}x{})", r.width, r.height)
}
```

```silica
// usage
use display;

fn print_display(value: Display) -> atom {
    str: string <- display@show(value);
    print_string(str)
}

fn example() -> atom {
    point: {x: int64, y: int64} <- {x: 3, y: 7};
    rect: {width: int64, height: int64} <- {width: 4, height: 5};
    print_display(point);
    print_display(rect)
}
```

**Example 2: Multiple Trait Constraints**

```silica
// display.silica
export trait Display;
export show/1;

required {
    fn show(d: Display) -> string;
}

impl fn show(p: {x: int64, y: int64}) -> string {
    format("Point({}, {})", p.x, p.y)
}
```

```silica
// math.silica
export trait Math;
export compute/2;

required {
    fn compute(m: Math, other: int64) -> int64;
}

impl fn compute(p: {x: int64, y: int64}, other: int64) -> int64 {
    (p.x + p.y) * other
}
```

```silica
// usage
use display;
use math;

fn print_and_compute(value: Display, math_value: Math, scale: int64) -> atom {
    str: string <- display@show(value);
    print_string(str);
    result: int64 <- math@compute(math_value, scale);
    print_int64(result)
}

fn example() -> atom {
    point: {x: int64, y: int64} <- {x: 2, y: 3};
    print_and_compute(point, point, 4)
}
```

**Example 3: Trait Constraints in Function Parameters**

```silica
// comparable.silica
export trait Comparable;
export equals/2;
export less_than/2;

required {
    fn equals(a: Comparable, b: Comparable) -> boolean;
    fn less_than(a: Comparable, b: Comparable) -> boolean;
}

impl fn equals(a: {name: string, age: int64}, b: {name: string, age: int64}) -> boolean {
    a.name == b.name and a.age == b.age
}

impl fn less_than(a: {name: string, age: int64}, b: {name: string, age: int64}) -> boolean {
    a.age < b.age
}
```

```silica
// usage
use comparable;

fn find_maximum(a: Comparable, b: Comparable) -> Comparable {
    case comparable@less_than(a, b) of {
        true -> b;
        false -> a
    }
}

fn example() -> {name: string, age: int64} {
    person1: {name: string, age: int64} <- {name: "Alice", age: 30};
    person2: {name: string, age: int64} <- {name: "Bob", age: 25};
    max_person: {name: string, age: int64} <- find_maximum(person1, person2);
    max_person
}
```

**Example 4: Trait-Based Collections**

```silica
// collectionelement.silica
export trait CollectionElement;
export to_string/1;

required {
    fn to_string(e: CollectionElement) -> string;
}

impl fn to_string(n: int64) -> string {
    format("{}", n)
}

impl fn to_string(s: string) -> string {
    s
}
```

```silica
// usage
use collectionelement;

fn print_collection_element(elem: CollectionElement) -> atom {
    str: string <- collectionelement@to_string(elem);
    print_string(str)
}

fn example() -> atom {
    num: int64 <- 42;
    text: string <- "Hello";
    print_collection_element(num);
    print_collection_element(text)
}
```

**Key Points:**

1. **No Structural Subtyping**: Distinct inline record types (e.g. `{x: int64, y: int64}` and `{width: int64, height: int64}`) are not subtypes of each other, even if they have similar structure
2. **Trait-Based Polymorphism**: Types with `impl fn` declarations in the trait's file can be used interchangeably in trait-constrained contexts
3. **Explicit Trait Constraints**: Function parameters specify trait requirements (e.g., `value: Display`)
4. **Multiple Trait Implementation**: Types can have `impl fn` declarations across multiple trait files
5. **Trait Method Dispatch**: `traitname@method(value)` dispatches to the appropriate `impl fn` based on the concrete type at compile time

**Difference from Structural Subtyping:**

- **Structural Subtyping**: Types with same structure are automatically compatible
- **Trait-Based Polymorphism**: Types must have explicit `impl fn` entries in the trait file to be compatible
- **Explicit vs. Implicit**: Trait implementation is explicit, structural subtyping is implicit

#### 8.2.5 Trait Composition and Design Patterns

Trait-based polymorphism enables powerful design patterns. Types can participate in multiple traits by having `impl fn` declarations in each respective trait file.

**Trait Composition Patterns:**

**Example 1: Multiple Trait Implementation**
```silica
// display.silica
export trait Display;
export show/1;

required {
    fn show(d: Display) -> string;
}

impl fn show(p: {x: int64, y: int64}) -> string {
    format("Point({}, {})", p.x, p.y)
}
```

```silica
// debug.silica
export trait Debug;
export debug/1;

required {
    fn debug(d: Debug) -> string;
}

impl fn debug(p: {x: int64, y: int64}) -> string {
    format("Point2D {{ x: {}, y: {} }}", p.x, p.y)
}
```

```silica
// usage
use debug;

fn print_debug(value: Debug) -> atom {
    debug_str: string <- debug@debug(value);
    print_string(debug_str)
}
```

**Example 2: Multiple Trait Constraints**
```silica
// serialize.silica
export trait Serialize;
export serialize/1;

required {
    fn serialize(s: Serialize) -> string;
}

impl fn serialize(r: {id: int64, name: string}) -> string {
    format("{{id: {}, name: \"{}\"}}", r.id, r.name)
}
```

```silica
// deserialize.silica
export trait Deserialize;
export deserialize/1;

required {
    fn deserialize(data: string) -> Deserialize;
}

impl fn deserialize(data: string) -> {id: int64, name: string} {
    // Parse JSON-like string (simplified)
    {id: 1, name: "Alice"}
}
```

```silica
// usage
use serialize;
use deserialize;

fn round_trip(value: Serialize) -> atom {
    serialized: string <- serialize@serialize(value);
    // further processing...
    atom
}
```

**Example 3: Trait-Based Type Erasure**
```silica
// anyvalue.silica
export trait AnyValue;
export type_name/1;
export to_string/1;

required {
    fn type_name(v: AnyValue) -> string;
    fn to_string(v: AnyValue) -> string;
}

impl fn type_name(n: int64) -> string { "int64" }
impl fn to_string(n: int64) -> string { format("{}", n) }

impl fn type_name(s: string) -> string { "string" }
impl fn to_string(s: string) -> string { s }
```

```silica
// usage
use anyvalue;

fn process_any_value(value: AnyValue) -> atom {
    type_str: string <- anyvalue@type_name(value);
    str_value: string <- anyvalue@to_string(value);
    print_string(type_str);
    print_string(str_value)
}
```

**Common Trait Design Patterns:**

**Pattern 1: Marker Traits**
```silica
// passable.silica
export trait Passable;

// Implement for types that can be passed between actors
impl int64;
impl string;
```

```silica
// usage
use passable;

fn cast_message(msg: Passable) -> atom {
    // Can accept any Passable type
    atom
}
```

**Pattern 2: Builder Pattern with Traits**
```silica
// buildable.silica
export trait Buildable;
export build/1;

required {
    fn build(b: Buildable) -> Buildable;
}

impl fn build(cfg: {host: string, port: int64}) -> {host: string, port: int64} {
    cfg
}
```

```silica
// usage
use buildable;

fn create_config(builder: Buildable) -> Buildable {
    buildable@build(builder)
}
```

**Pattern 3: Strategy Pattern with Traits**
```silica
// sortstrategy.silica
export trait SortStrategy;
export sort/2;

required {
    fn sort(s: SortStrategy, data: List[int64]) -> List[int64];
}

// Different strategies as distinct inline tagged shapes (§3.7)
impl fn sort(s: (:quick, unit), data: List[int64, normal]) -> List[int64, normal] {
    data
}

impl fn sort(s: (:merge, unit), data: List[int64, normal]) -> List[int64, normal] {
    data
}
```

```silica
// usage
use sortstrategy;

fn sort_data(strategy: SortStrategy, data: List[int64, normal]) -> List[int64, normal] {
    sortstrategy@sort(strategy, data)
}
```

**Trait-Based Type Checking:**

While Silica requires explicit type annotations for all variable bindings, function parameters, and return types, trait constraints enable flexible type usage through trait-based type checking. The type checker verifies that types have `impl fn` entries in the relevant trait file rather than inferring types.

**Example: Trait-Based Type Checking**
```silica
// numeric.silica
export trait Numeric;
export add/2;
export multiply/2;

required {
    fn add(a: Numeric, b: Numeric) -> Numeric;
    fn multiply(a: Numeric, b: Numeric) -> Numeric;
}

impl fn add(a: int64, b: int64) -> int64 { a + b }
impl fn multiply(a: int64, b: int64) -> int64 { a * b }
```

```silica
// usage
use numeric;

fn compute(value: Numeric, factor: Numeric) -> Numeric {
    numeric@multiply(value, factor)
}

fn example() -> int64 {
    x: int64 <- 10;
    y: int64 <- 5;
    result: int64 <- compute(x, y);
    result
}
```

**Cross-References:**
- See Section 3.4.8 (Trait Declarations) for trait declaration syntax
- See Section 3.4.9 (Implementation Declarations) for trait implementation syntax
- See Section 10.1.4.1 (Trait-Constrained Function Application) for trait constraint resolution
- See Section 19.3.2 (Name Resolution) for trait method resolution

### 8.3 Type Declarations

A variable binding without a type annotation is **E2018**: write `name: <type> <- ...` (§8.3.1).

#### 8.3.1 Explicit Type Requirements
All types must be explicitly declared in Silica. There is no type inference - every variable binding, function parameter, and return type must have an explicit type annotation. However, when using trait-constrained function parameters (e.g., `x: Display`), the type checker verifies trait implementations rather than inferring types. This trait-based type checking enables polymorphism while maintaining explicit type annotations.

A binding without a type is **E2018**: `variable binding 'v' must have an explicit type annotation; write 'name: <type> <- ...'`.

#### 8.3.2 Type Annotation Rules
1. Function parameters must have explicit types: `fn add(x: int64, y: int64) -> int64`
2. Variable bindings must have explicit types: `value: int64 <- 42`
3. Function return types must be explicit: `-> int64`
4. Pattern matching uses typed patterns: `n: int64 if n > 0 -> ...`

#### 8.3.3 Type Annotation Examples

```
fn add(x: int64, y: int64) -> int64 { x + y }        // explicit types

fn example() -> int64 {
    sequence
        x: int64 <- 42;                               // variable binding with type
    produces pure x
    end
}
```

## 9. Effect System

### 9.1 Effect Types

#### 9.1.1 Built-in Effects
Silica defines several built-in effects that track different kinds of side effects:

- `mem(Space)` - Memory allocation/deallocation in space `Space`
  - `mem(normal)` or `mem(normal_writeback)` - Normal write-back cacheable memory
  - `mem(normal_writethrough)` - Normal write-through cacheable memory
  - `mem(normal_noncacheable)` - Normal non-cacheable memory
  - `mem(atomic)` - Atomic memory operations
  - `mem(device)` - Device memory (reserved for driver library)
- `concurrency` - Actor spawning, message passing, and scheduling
- `atomic` - Atomic memory operations
- `device_io` - Limited to: print (stdout), read from file, write to file, read from console
- `network_io` - Network communications of all kinds (sockets, HTTP, etc.), reached through Fifi wrappers (§20.4)
- `hot_swap` - Code loading (dynamic loading, JIT, self-modifying code). Code written by the program must be visible to instruction fetch before it runs; the implementation makes it so, and the program never issues a barrier itself. (AArch64 does it with an `ISB` barrier, §18.2.3.2.)
- `register_rwr` - Direct device register (MMIO) access. Register accesses happen in program order and are not merged, reordered or elided; the implementation supplies whatever ordering the target needs and the program never issues a barrier itself. (AArch64 uses `DSB SY` before and `ISB` after, §18.2.3.2.) This effect authorizes **execution** of the poke prims `map_device`, `peek`, and `poke` (§9.2.2) inside a **device worker** behavior installed by `spawn_device` / `spawn_device_registered`; it does **not** authorize `main`, ordinary `spawn` behaviors, or the spawn install site. Full rules: [silica_device_actor_specification.md](silica_device_actor_specification.md). Named exceptions (reset, early panic, IRQ enqueue) are listed in that document §7.
- `external_danger` - Outbound calls to `dangerous_*` FFI wrapper modules inside an FFI worker actor's `external_danger` sequence. This effect authorizes **execution** of foreign calls inside the worker behavior installed by `spawn_dangerous`; it does **not** authorize callers at the `spawn_dangerous` install site. Full rules: [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) §4. Same-process guarded-FFI crash handling is best-effort and differs by platform. The per-platform notes are separate documents: macOS is in [macos_crash_handling_for_silica.md](macos_crash_handling_for_silica.md), and notes for other platforms will be added as Silica expands to support them.
- `transport` - Wire transport (§16.4): the derived calls `encode`, `decode` and `recreate`, and the byte-string builtins `byte_at`, `byte_slice`, `bytes_of` and `join_bytes` (§22.19). A sequence that calls one of them declares `transport` **beside** its allocation effect: `sequence proc[mem(normal), transport]`. The allocation effect may be any `mem(...)` kind (`mem(normal)` is not special; `mem(normal_noncacheable)`, `mem(atomic)`, ... satisfy it); `transport` alone is enough for `byte_at` and `recreate`, which allocate nothing. A transport operation in a sequence without `transport` is E3013; without any `mem(...)` it is the ordinary E3002; a declared `transport` that no operation in the block needs is E3010. Like every effect it is local to its sequence (§9.3.1 rule 4): a caller of a function that encodes needs no `transport` of its own.
- `entropy` - Random bytes from the system entropy source (§22.3.3): the builtin `random_bytes(region, buf, n)`. A sequence that calls it declares `entropy` **beside** the buffer's allocation effect: `sequence proc[mem(normal), entropy]`, where `mem(Space)` is the space of the buffer. `random_bytes` without `entropy` is E3014; without the `mem(Space)` of the buffer it is the ordinary E3002 (reported first); a declared `entropy` that nothing in the block needs is E3010. Like every effect it is local to its sequence (§9.3.1 rule 4): a caller of a function that fills a buffer needs no `entropy` of its own.
  - **Sources.** The bytes come from the operating system's entropy source on a hosted target and from the chip's hardware random number generator on a board. A source that fails ends the actor with `:entropy_unavailable`; a source that cannot report failure is a documented limit of its port. The per-target sources and limits are in §22.3.3.

**Memory effect guarantees (hosting; normative at this time):** The **distinct hardware behaviors** associated with each `mem(Space)` and region `Space` (write-back, write-through, non-cacheable normal, device, and atomic backing rules in **§12.1.1** and following) are **fully supported and guaranteed only on OS-free executions**—for example bare-metal **boards**, firmware, or any environment where the **Silica runtime and linker script control** how memory regions are mapped and which **cacheability / ordering attributes** apply. On **OS-hosted** programs—**macOS**, **Linux**, **Windows**, **Solaris**, and comparable multiprogramming systems—application memory is exposed through the **traditional flat virtual address model** historically rooted in Unix and the **PDP-11** view of a process: ordinary allocations receive **uniform, OS-chosen** attributes, not a portable, per-allocation choice of Silica memory spaces. Because the **operating system controls and shares physical RAM** among processes, that model **cannot be sidestepped** by a portable application runtime to obtain, for all Silica regions, the same per-space **page-table / MAIR-class** distinctions the language describes. On OS-hosted targets, `mem(Space)` and `region(R, Space)` remain in the **type and effect system** for static discipline, documentation, and integration with **non-portable** or **driver-mediated** buffers where available, but **this specification does not guarantee**, at this time, that each memory space maps to **different hardware attributes** on those OSes. See **§12.1.1.0**.

**Note**: Message type safety for actors is ensured through:
1. Function parameter types (behavior functions receive typed messages)
2. The `ActorMessage` trait (all message types must satisfy this trait via explicit `impl`; see §16.3.2)
3. Compile-time type checking

An effect named in a declaration that is not a built-in, built-in alias or user-defined effect is **E3005** (§9.3.3).

#### 9.1.2 Effect Aliases
Effects can be aliased for convenience and abstraction:

```
effect actor_eff = [concurrency]
effect io_eff = [mem(normal), device_io]
effect atomic_eff = [mem(atomic), atomic]
effect network_eff = [network_io]
effect hot_swap_eff = [hot_swap]
effect register_rwr_eff = [register_rwr]
```

**Note**: Message type safety for actors is meant to be ensured through function parameter types and the `ActorMessage` rules in §16.3.2. The check of a sent message against the receiver's behaviour is not yet implemented; see the known limitation in §16.3.2.

An alias given a parameter it does not take is **E3007** (§9.3.3).

#### 9.1.3 User-Defined Effects
New effects can be declared for domain-specific side effects:

```
effect logging = []        // pure effect for logging framework
effect database = [mem(normal), device_io]  // database operations
```

A user-defined effect given a parameter it does not take is **E3007** (§9.3.3).

### 9.2 Effect Composition

#### 9.2.1 Effect Sets
Effects are combined in sets: `proc[effect1, effect2, ...] Result`

```
proc[mem(normal), atomic] int           // memory + atomic operations
proc[concurrency] actor_ref             // actor spawning
proc[] unit                             // pure computation
```

#### 9.2.2 Built-in Memory Operations
Silica provides built-in memory operations as primitive language constructs that return processes:

```
alloc_region(Space) -> region(R, Space) proc[mem(Space)]
// R is taken from the binding's explicit type annotation (e.g. region(R1, Space)); no implicit typing
alloc_ref(Region, Value) -> ref(R, Space, T) proc[mem(Space)]
read_ref(Ref) -> T proc[mem(Space)]
write_ref(Ref, Value) -> atom proc[mem(Space)]
```

These operations are not function calls but fundamental language primitives for memory management.

**Device operations (OS-free targets):**

```
map_device(device: D, base: uint64) -> device_window(R, D) proc[register_rwr]
peek(window: device_window(R, D), register: atom) -> T proc[register_rwr]
poke(window: device_window(R, D), register: atom, value: T) -> atom proc[register_rwr]
```

`D` is a device tag (§4.4.6). Every device needs a **device description**: the programmer's implementation of the built-in `DeviceDescription` trait for that tag, listing each register's name, offset, width, and access mode (`:read_write`, `:read_only`, `:write_only`, `:write_one_to_clear`). The compiler reads it as data and checks every access against it; a `map_device` whose tag has no description is a compile-time error.

`map_device((:my_uart), base)` binds the device's registers at `base` (a bind, not an allocation); the window's size comes from the description. `peek` is one volatile load and `poke` one volatile store of a register named by an atom literal, never by offset. The programmer states every access width with one of four closed built-in marker traits, `Register8`, `Register16`, `Register32`, and `Register64`, each implemented only by `uint8`, `uint16`, `uint32`, or `uint64` respectively. The marker is required: `peek(uart, :status) impl Register32 {}` and `poke(uart, :fifo, value impl Register32 {})`. The marked expression's type must be the marker's type, and the marker's width must be the register's described width. A `poke` to a read-only register or a `peek` of a write-only one is a compile-time error. Every `peek` is performed even when its result is unused; a read done only for its effect binds to `_`. There is no read-modify-write prim.

- **Where they may appear:** only in a `register_rwr` sequence of a device-worker behavior installed by `spawn_device` / `spawn_device_registered`, in a `device_*` module.
- **Names:** `map_device`, `peek`, and `poke` are not reserved words, but they are builtins, so the builtin-name rule of §19.3.3 applies: an unqualified call is always the prim (and is rejected where it is not allowed, as above), and a module's own function with one of these names is called only module-qualified (`m@peek(...)`), never unqualified.
- **Targets:** every port checks these rules the same way. A hosted target, which reaches no device, rejects each device construct with **E2220** from the emitter at compile time, naming the module, function and construct: `the prim 'peek' cannot be compiled for linux_aarch64: ...`. The rule is that `map_device`, `peek`, `poke`, `spawn_device`, `cast_device` (and their `_registered` forms), `:device` child specs, `register_rwr`, `device_window`, `device_actor_ref` and device descriptions compile only for a raw target (silica_device_actor_specification.md §10). The pin built-ins have the same rule (§9.2.2.5).

Full rules (markers, device descriptions, access modes, handle movement, enforcement): [silica_device_actor_specification.md](silica_device_actor_specification.md) §4.7–§4.9, §10, §11.

##### 9.2.2.1 Device Modules

A module that calls the device prims (`map_device`, `peek`, `poke`) or the board pin built-ins, that uses `register_rwr`, or that names `device_actor_ref`, `device_window`, `spawn_device`, `spawn_device_registered`, `cast_device` or `cast_device_registered`, has a name that begins with `device_`. A module that uses a `device_*` module has the `device_` prefix too, so the requirement reaches the application root along `use`, as `dangerous_` does for foreign code (§26.3.3).

- **E2232.** A device-only name (the list above) appears in a module whose name does not begin with `device_`. Rename the module or move the code into a `device_*` module.
- **E2230.** A module uses a `device_*` module but does not start with `device_`. Rename it.
- **E2231.** A module depends on both a `device_*` module and a `dangerous_*` module, or a `device_*` module uses a `dangerous_*` module or the reverse. A device worker never calls foreign code and an FFI worker never touches device registers. Split the module.
- **E2216.** `map_device`, `peek`, `poke` or a pin built-in is called in a module that is not a `device_*` module. The name then resolves to no function, so the message points here instead of reporting an unknown function (§19.3.3).
- **E2217.** A `device_*` module defines a function named `map_device`, `peek` or `poke`. In such a module the name is the prim. Rename the function, or call it module-qualified from another module.
- **E2219.** `sequence proc[register_rwr]` appears in `main`. `main` is not a device worker; device access runs in a device worker started with `spawn_device` (§15.1.1).

##### 9.2.2.2 Device Descriptions

Every device a program accesses has one description that lists its registers. A device the board pack lists is described only by the board pack. Any other device is described by the programmer: an `impl fn registers(device: (:tag))` of the built-in `DeviceDescription` trait, written in a `device_*` module that has `use devicedescription;`.

The body is one list literal of record literals `{ name: atom, offset: uint64, width: uint64, access: atom }` whose fields are literals. No call, binding, conditional or arithmetic appears in it. The compiler reads the description as data.

- **E2210.** `impl fn registers(device: (:tag))` appears outside a `device_*` module.
- **E2201.** A second description for one device tag. A program has one description per tag.
- **E2202.** The body is not a single list literal of literal records with these four fields.
- **E2203.** A register name appears twice in one description.
- **E2204.** A register's `width` is not 8, 16, 32 or 64.
- **E2205.** A register's `offset` is not a multiple of its width in bytes.
- **E2206.** Two registers overlap.
- **E2207.** `access` is not `:read_write`, `:read_only`, `:write_only` or `:write_one_to_clear`.
- **E2208.** The description lists no registers.
- **E2209.** `map_device` names a tag that has no description visible from the calling module. Write the `impl fn registers` in that module or in a module it `use`s.
- **E2239.** The program describes a device that the board pack already describes. The board pack's description is the only one; use the board pack's module, for example `device_esp32s3_uart_registers`.

The window of a device is as large as its highest `offset + width / 8`. The base address is not in the description; it is the second argument of `map_device` and, for a board-pack device, must be a base the board pack lists for that tag.

##### 9.2.2.3 Peek and Poke

`peek(window, :register)` is one volatile read and `poke(window, :register, value)` one volatile write of a register named by an atom literal. Each access carries a width marker, `impl Register8`, `impl Register16`, `impl Register32` or `impl Register64` (§9.2.2).

A `peek` is produced in the integer type its context expects when that type holds every value of the register's type: `x: int64 <- peek(w, :r) impl Register32 {}` reads a `uint32` and gives an `int64` of the same value. A `uint8` may be produced as `uint16`, `uint32`, `uint64`, `int16`, `int32` or `int64`; a `uint16` as `uint32`, `uint64`, `int32` or `int64`; a `uint32` as `uint64` or `int64`. With no integer type expected the read is the marker's type. This is not a conversion: no value of one type is turned into another; the hardware word is read into a register of the wider type (zero extension), and Silica has no data type conversions.

A call into a board pack module (`board_pack` or `board_pack_*`) is produced in the integer type its context expects under the same rule: `sclk: int64 <- board_pack@crystal_hz()`. A narrower integer type is E2003. Only a marked `peek` and a board-pack fact widen: a marker on any other expression asserts its type exactly, and an ordinary call never widens.

- **E2211.** A `peek` or a `poke` value has no `RegisterN` marker.
- **E2212.** The marked expression has another type than the marker's (`impl Register32 {}` needs a `uint32`), or a `peek` is bound to an integer type that cannot hold every value of its register's type (`impl Register32 {}` into a `uint16` or an `int32`). Only a `peek` is produced in a wider type; a marker on any other expression asserts the marker's type exactly.
- **E2213.** The first argument of `map_device` is not a device tag such as `(:my_uart)`, the first argument of `peek` or `poke` is not a `device_window`, or the register is not an atom literal that the device's description lists.
- **E2214.** The marker's width differs from the register's described width.
- **E2215.** A `poke` to a `:read_only` register, or a `peek` of a `:write_only` register.
- **W2201 (warning).** A `poke` writes back the value a `peek` of the same `:write_one_to_clear` register returned. That clears every bit that was set. Poke only the bits to clear.

`map_device` returns `device_window(R, D)` for the tag `D` it was given: a binding of another window type is **E2003**. `map_device`, `peek` and `poke` called with the wrong number of arguments are **E2005**.

##### 9.2.2.4 Device Actors: Spawn and Messages

A device worker is a cast-only actor started with `spawn_device` or `spawn_device_registered` (§15.1.1). Only a device worker uses `register_rwr` and the device prims. Clients reach it with `cast_device` and `cast_device_registered`.

- **E2223.** `spawn` or `spawn_registered` starts a behavior that uses `register_rwr` or the device prims. Use `spawn_device` (or `spawn_device_registered`) and bind the result as `device_actor_ref`.
- **E2224.** `spawn_device` or `spawn_device_registered` starts a behavior that uses `external_danger` or `dangerous_*` code. A device worker and an FFI worker are different actors (§26.3.4).
- **E2225.** `cast`, `call` or `send` names a `device_actor_ref`. Use `cast_device` or `cast_device_registered`. There is no `call` to a device worker.
- **E2233.** A name registered for a device worker begins with `:device_`. `spawn_device_registered` and `cast_device_registered` require that spelling, and `cast_registered` rejects it. The device registry is separate from the ordinary one.

A completed `register_rwr` sequence produces pure values only: it never produces a `device_window`.

##### 9.2.2.5 Board Pin Built-ins

On a board target, `pin_mode(pin, mode)`, `pin_pull(pin, pull)`, `pin_write(pin, value)` and `pin_read(pin)` drive the board's general-purpose pins. They are device prims: they appear in a `device_*` module, inside a device worker's `register_rwr` sequence, with the same placement errors as `peek` and `poke` (E2216, E2217, E2219, E2223, E2232).

- **E2226.** `pin_mode`'s mode is not one of the atom literals `:input`, `:output`, `:output_open_drain`, or `pin_pull`'s pull is not one of `:none`, `:up`, `:down`.
- **E2221.** A literal pin number is not a pin of the board: `pin 60 is not a pin of the ST NUCLEO-L476RG`. Use a pin the board lists.
- **E2222.** A literal pin is reserved on the board because the board's own hardware uses it (the message names the use). The pin built-ins never touch it.
- **E2227.** A literal pin is read-only on the board, and the built-in is `pin_mode`, `pin_pull` or `pin_write`. Only `pin_read` uses a read-only pin.
- **E2220.** The target has no pins at all (every OS-hosted target): `the prim 'pin_read' cannot be compiled for linux_aarch64: this target has no GPIO pins`. Compile for a board target.

A pin number that is not a literal is checked when the program runs: a pin the board does not allow ends the program with an abort report that names the built-in, the pin and the place.

A pin built-in called with the wrong number of arguments is **E2005** (`pin_read expects 1 argument: (pin: uint32)`); a result of the wrong type is **E2003**.

#### 9.2.3 Process Composition
Processes compose through monadic binding:

```
// Creates a process value (not executed)
process_value: proc[mem(normal), mem(atomic)] (region(R1, normal), region(R2, atomic)) <- sequence proc[mem(normal), mem(atomic)]
    x: region(R1, normal) <- alloc_region(normal)     // creates process value
    y: region(R2, atomic) <- alloc_region(atomic)     // creates process value
produces
    pure (x, y)
end

// Execute the process using spawn
result: (region(R1, normal), region(R2, atomic)) <- spawn(process_value)
```

#### 9.2.4 Effect Subeffecting
Effects form a subeffecting lattice:

- `mem(normal) <: mem(atomic)` - atomic space includes normal operations
- `mem(normal_writeback) <: mem(normal)` - write-back is the default normal
- `mem(normal_writethrough) <: mem(normal)` - write-through is a normal variant
- `mem(normal_noncacheable) <: mem(normal)` - non-cacheable is a normal variant
- `[] <: E` - pure computations can be used where effects are expected
- `[e1] <: [e1, e2]` - subset relation for effect sets

**Note**: All normal memory variants (`normal_writeback`, `normal_writethrough`, `normal_noncacheable`) are subtypes of `mem(normal)` for effect checking purposes. However, regions allocated with different normal variants are not interchangeable - a region allocated as `normal_noncacheable` cannot be used where `normal_writeback` is expected.

### 9.3 Effect Tracking Rules

#### 9.3.1 Effect Declaration on Sequences
**Function declarations do not contain effect declarations.** Effects are declared only on sequence blocks using `sequence proc[effect_list]`.

**Effect Declaration Rules:**

1. **Pure Functions**: Functions with no effects need no sequence block:
   ```
   fn add(x: int64, y: int64) -> int64 {
       x + y
   }
   ```

2. **Single Effect**: Effects are declared on the sequence block:
   ```
   fn allocate(r: region(R, normal)) -> ref(R, normal, int) {
       sequence proc[mem(normal)]
           ref: ref(R, normal, int) <- alloc_ref(r, 0);
       produces
           pure ref
       end
   }
   ```

3. **Multiple Effects**: All effects are declared on the sequence:
   ```
   fn allocate_and_print(r: region(R, normal)) -> ref(R, normal, int) {
       sequence proc[mem(normal), device_io]
           ref: ref(R, normal, int) <- alloc_ref(r, 0);
           print_string("Allocated");
       produces
           pure ref
       end
   }
   ```

4. **Effects Are Local**: A sequence block declares only the effects of its own operations. Calling a function never adds that function's effects to the caller: the callee's own sequence block declares and discharges them. A caller that declares an effect only because a callee uses it gets E3010 (unused effect declaration):
   ```
   fn helper() -> ref(R, normal, int) { ... }  // uses sequence proc[mem(normal)] internally

   fn caller() -> ref(R, normal, int) {
       ref: ref(R, normal, int) <- helper();   // no sequence block needed: helper's effects stay in helper
       ref
   }
   ```
   **Exception, `register_rwr`:** a function whose body holds a `register_rwr` sequence reaches a device, so every caller must also declare `register_rwr`. This keeps device access out of `main` and ordinary behaviours transitively ([silica_device_actor_specification.md](silica_device_actor_specification.md) §4.4). No other effect is passed to callers.

**Effect Set Union Algorithm:**

When multiple effects are combined (e.g., from multiple function calls or operations), the compiler computes the union of effect sets using the following algorithm:

```pseudocode
function union_effect_sets(effect_set1, effect_set2):
    // Initialize result set
    result = empty_set()
    
    // Add all effects from first set
    for each effect in effect_set1:
        result = result ∪ {effect}
    
    // Add all effects from second set
    for each effect in effect_set2:
        result = result ∪ {effect}
    
    // Apply subeffecting: if e1 <: e2, keep only e2 (more general)
    // Remove redundant effects based on subeffecting lattice
    result = minimize_effect_set(result)
    
    return result
end function

function minimize_effect_set(effect_set):
    // Remove redundant effects based on subeffecting
    minimized = effect_set
    
    // Check for subeffecting relationships
    for each effect1 in minimized:
        for each effect2 in minimized:
            if effect1 != effect2 and effect1 <: effect2:
                // effect1 is subsumed by effect2, remove effect1
                minimized = minimized \ {effect1}
            end if
        end for
    end for
    
    return minimized
end function
```

**Subeffecting in Effect Union:**

The effect union algorithm respects the subeffecting lattice:

- **Subeffecting Rules**:
  - `mem(normal) <: mem(atomic)` - atomic space includes normal operations
  - `mem(normal_writeback) <: mem(normal)` - write-back is a normal variant
  - `mem(normal_writethrough) <: mem(normal)` - write-through is a normal variant
  - `mem(normal_noncacheable) <: mem(normal)` - non-cacheable is a normal variant
  - `[] <: E` - pure computations can be used where effects are expected
  - `[e1] <: [e1, e2]` - subset relation for effect sets

**Effect Union Examples:**

**Example 1: Simple Union**
```silica
// Function with mem(normal) - effects on sequence
fn alloc() -> ref(R, normal, int) { sequence proc[mem(normal)] ... }

// Function with device_io - effects on sequence
fn print() -> atom { sequence proc[device_io] ... }

// Combined effects: union declared on sequence
fn alloc_and_print() -> ref(R, normal, int) {
    sequence proc[mem(normal), device_io]
        ref: ref(R, normal, int) <- alloc();  // mem(normal)
        print();                              // device_io
    produces
        pure ref                              // Combined: [mem(normal), device_io]
    end
}
```

**Example 2: Subeffecting in Union**
```silica
// Function with mem(normal) - effects on sequence
fn alloc_normal() -> ref(R, normal, int) { ... }

// Function with mem(atomic) - effects on sequence
fn make_atomic_cell() -> ref(R, atomic, int) { ... }

// Combined: mem(normal) <: mem(atomic), effects on sequence
fn alloc_both() -> (ref(R, normal, int), ref(R, atomic, int)) {
    sequence proc[mem(atomic)]
        ref1: ref(R, normal, int) <- alloc_normal();  // mem(normal)
        ref2: ref(R, atomic, int) <- make_atomic_cell();  // mem(atomic)
    produces
        pure (ref1, ref2)                             // Union: [mem(atomic)] (normal subsumed)
    end
}
```

**Example 3: Multiple Effect Union**
```silica
// Multiple effects declared on sequence
fn complex() -> atom {
    sequence proc[mem(normal), device_io, concurrency]
        alloc();        // mem(normal)
        print();        // device_io
        spawn(...);     // concurrency
    produces
        pure ()         // Union: [mem(normal), device_io, concurrency]
    end
}
```

**Example 4: Effect Composition Through Nested Calls**

Each function declares only the effects of its own operations; a caller does not redeclare its callees' effects:

```silica
// Helper function with mem(normal) - effects on sequence
fn allocate_helper() -> ref(R, normal, int) {
    sequence proc[mem(normal)]
        r: region(R, normal) <- alloc_region(normal);
        ref: ref(R, normal, int) <- alloc_ref(r, 42);
    produces
        pure ref
    end
}

// Helper function with device_io - effects on sequence
fn print_helper() -> atom {
    sequence proc[device_io]
        print_string("Helper called")
    produces
        pure :ok
    end
}

// Function that calls both helpers - no sequence block: the helpers' effects stay in the helpers
fn composed_operation() -> ref(R, normal, int) {
    _: atom <- print_helper();                   // device_io is declared and discharged inside print_helper
    allocate_helper()                            // mem(normal) is declared and discharged inside allocate_helper
}
```

**Example 5: Effect Composition with Subeffecting**

When effects have subeffecting relationships, the compiler minimizes the effect set:

```silica
// Function with mem(normal) - effects on sequence
fn alloc_normal() -> ref(R, normal, int) { ... }

// Function with mem(atomic) - effects on sequence (mem(normal) <: mem(atomic))
fn make_atomic_cell() -> ref(R, atomic, int) { ... }

// Combined: mem(normal) is subsumed by mem(atomic)
fn alloc_both() -> (ref(R, normal, int), ref(R, atomic, int)) {
    sequence proc[mem(atomic)]
        ref1: ref(R, normal, int) <- alloc_normal();   // mem(normal)
        ref2: ref(R, atomic, int) <- make_atomic_cell();   // mem(atomic)
    produces
        pure (ref1, ref2)                              // Union: [mem(atomic)] (normal subsumed)
    end
}
```

**Example 6: Effect Composition in Sequence Expressions**

Sequence expressions compose effects from multiple statements:

```silica
fn complex_operation() -> int {
    sequence proc[mem(normal), device_io, concurrency]
        // Statement 1: mem(normal)
        r: region(R, normal) <- alloc_region(normal);
        ref: ref(R, normal, int) <- alloc_ref(r, 42);
        
        // Statement 2: device_io
        print_string("Allocated: ");
        print_int(read_ref(ref));
        
        // Statement 3: concurrency
        actor_ref: actor_ref <- spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message));
        cast(actor_ref, SomeMessage {});
    produces
        pure read_ref(ref)  // Combined: [mem(normal), device_io, concurrency]
    end
}
```

**Example 7: Effect Composition with Function Literals**

Function literals do not declare effects; the sequence inside declares them. Effects compose with the enclosing sequence:

```silica
fn actor_with_effects() -> actor_ref {
    sequence proc[mem(normal), device_io, concurrency]
        // Function literal - effects on sequence inside
        behavior_fn: fn(msg: Message, state: State) -> State = 
            fn(msg: Message, state: State) -> State {
                sequence proc[mem(normal), device_io]
                    r: region(R, normal) <- alloc_region(normal);
                    print_string("Processing message");
                produces
                    pure State { value: 42 }
                end
            };
        
        // Spawn actor (concurrency effect)
    produces
        pure spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message))  // Combined: [mem(normal), device_io, concurrency]
    end
}
```

**Example 8: Effect Composition Error Cases**

When effects are not properly declared, compilation errors occur:

```silica
// ERROR: Function uses mem(normal) but doesn't declare it
fn allocate_missing_effect(r: region(R, normal)) -> ref(R, normal, int) {
    alloc_ref(r, 0)  // Error: mem(normal) effect not declared
}

// ERROR: Function calls helper with effects but doesn't declare them
fn caller_missing_effects() -> int {
    allocate_helper()  // Error: mem(normal) effect not declared in caller
}

// CORRECT: All effects properly declared
fn allocate_correct(r: region(R, normal)) -> ref(R, normal, int) {
    alloc_ref(r, 0)  // Correct: mem(normal) declared
}

fn caller_correct() -> ref(R, normal, int) {
    allocate_helper()  // Correct: mem(normal) declared in caller
}
```

**Example 9: Effect Composition with Conditional Execution**

Effects compose correctly even with conditional execution:

```silica
fn conditional_effects(condition: boolean) -> int {
    sequence proc[mem(normal), device_io]
        result: int <- case condition of {
            true -> {
                r: region(R, normal) <- alloc_region(normal);
                ref: ref(R, normal, int) <- alloc_ref(r, 42);
                print_string("Branch 1");
                read_ref(ref)
            };
            false -> {
                print_string("Branch 2");
                0
            }
        };
    produces pure result
    end
}
```

**Example 10: Effect Composition with Pattern Matching**

Effects compose correctly in pattern matching expressions:

```silica
fn pattern_matching_effects(msg: Message) -> int {
    sequence proc[mem(normal), device_io]
        result: int <- case msg of {
            AllocateMsg {size} -> {
                // Pattern branch: mem(normal)
                r: region(R, normal) <- alloc_region(normal);
                alloc_ref(r, size);
                0
            }
            PrintMsg {text} -> {
                // Pattern branch: device_io
                print_string(text);
                0
            }
            _: Message -> {
                // Catch-all: no effects
                0
            }
        };
        // Combined: [mem(normal), device_io] (union of all branches)
    produces pure result
    end
}
```

**Minimal Effect Set Computation:**

The compiler computes the minimal effect set by removing redundant effects:

```pseudocode
function compute_minimal_effects(function_body):
    // Collect all effects from function body
    all_effects = empty_set()
    
    // Traverse function body and collect effects
    for each operation in function_body:
        op_effects = get_operation_effects(operation)
        all_effects = union_effect_sets(all_effects, op_effects)
    end for
    
    // Minimize effect set (remove redundant effects)
    minimal_effects = minimize_effect_set(all_effects)
    
    return minimal_effects
end function
```

**Effect Union in Function Calls:**

When a function calls another function, the caller's effect set must include all effects from the callee:

```pseudocode
function check_function_call(caller_effects, callee_effects):
    // Verify callee effects are subsumed by caller effects
    for each effect in callee_effects:
        if not is_subsumed_by(effect, caller_effects):
            error("Caller must declare effect: " + effect)
        end if
    end for
end function

function is_subsumed_by(effect, effect_set):
    // Check if effect is subsumed by any effect in effect_set
    for each e in effect_set:
        if effect <: e:
            return true  // Effect is subsumed
        end if
    end for
    
    // Check if effect is directly in the set
    if effect in effect_set:
        return true
    end if
    
    return false  // Effect not subsumed
end function
```

**Effect Checking:**

The type checker verifies that:
1. All effects used in the function body are declared on sequence blocks
2. All effects required by called functions are declared on the enclosing sequence
3. Effect mismatches are reported by the effect checker (E3001, E3002; §9.3.3)

**No Effect Inference:**

Silica does not infer effects. If a function uses an effect but does not declare it, a compilation error occurs:

```
// ERROR: Function uses mem(normal) but doesn't declare it
fn allocate(r: region(R, normal)) -> ref(R, normal, int) {
    alloc_ref(r, 0)  // Error: mem(normal) effect not declared
}
```

**Function Literals and Effects:**

Function literals (anonymous functions) can also declare effects using the same `proc[...]` syntax. This is required when the function literal uses operations that require specific effects:

```
// Function literal with device_io effect
fn(msg: Response, state: EchoState) -> EchoState {
    print_string("Received message: ");
    print_int(msg.result);
    EchoState { received: state.received + msg.result }
}
```

Function literals must declare all effects they use, just like regular function declarations. If a function literal uses an effect but doesn't declare it, the effect checker reports E3001.

**Sequence syntax errors.** `produces` without a `sequence` is **E1048**; a sequence block without `produces` is **E1049**; a `produces` clause without `pure` is **E1050**; a sequence block without its closing `end` is **E1051**; the keyword `sequence` twice in one block is **E1052**; `produces` twice is **E1053**; an extra `end` after a block is **E1054**; `proc[]` with no effects is **E1056** (omit `proc`). `proc[...]` on a function's return type is **E3009**. A nested `external_danger` sequence is **E3012**.

#### 9.3.3 Effect Error Examples

Silica's effect system requires explicit effect declarations. When effects are missing or mismatched, the compiler generates specific error messages. This section provides examples of common effect errors and their error messages.

**Error Message Format:**

Effect errors follow the standard Silica error message format (§1.6.1) with the same metadata block as every other error:

```
❌ Compilation error: 
[ErrorType] error at 
[file]
 line: [line]
 column: [column]
[ErrorCode]

[Human-readable error description]
See specification: spec:[section]

<!-- SILICA-ERROR-METADATA
errorCode: [ErrorCode]
errorType: error
file: [file]
line: [line]
column: [column]
offset: [offset]
specSection: [section]
-->
```

**Example 1: Missing Effect Declaration**

**Code:**
```silica
fn allocate_int(r: region(R, normal)) -> ref(R, normal, int) {
    alloc_ref(r, 0)  // Error: mem(normal) effect not declared
}
```

**Error Message:**
```
❌ Compilation error: 
EffectError error at 
example.silica
 line: 2
 column: 5
E3001

Function 'allocate_int' uses effect mem(normal) but the effectful code is not inside a sequence block. Add proc[mem(normal)] to a sequence-produces pure-end block for region operations (alloc_region, alloc_ref, read_ref, write_ref, alloc_rec, build) and list operations (literals, empty, prepend, remove_head, length, map, filter, reduce)
See specification: spec:sect9.3.1

<!-- SILICA-ERROR-METADATA
errorCode: E3001
errorType: error
file: example.silica
line: 2
column: 5
offset: 67
specSection: sect9.3.1
-->
```

**Fix:**
```silica
fn allocate_int(r: region(R, normal)) -> int64 {
    sequence proc[mem(normal)]
        x: ref(R, normal, int) <- alloc_ref(r, 0);
        v: int64 <- read_ref(x)
    produces
        pure v
    end
}
```

**Example 2: Missing Effect on a Sequence**

**Code:**
```silica
fn caller() -> int64 {
    sequence
        r: region(R, normal) <- alloc_region(normal)  // Error: mem(normal) effect not declared
    produces
        pure 0
    end
}
```

**Error Message:**
```
❌ Compilation error: 
EffectError error at 
example.silica
 line: 3
 column: 33
E3002

Effect not declared in caller: mem(normal)
See specification: spec:sect9.3.1

<!-- SILICA-ERROR-METADATA
errorCode: E3002
errorType: error
file: example.silica
line: 3
column: 33
offset: 68
specSection: sect9.3.1
-->
```

**Fix:**
```silica
fn caller() -> int64 {
    sequence proc[mem(normal)]
        r: region(R, normal) <- alloc_region(normal)
    produces
        pure 0
    end
}
```

**Example 3: A Call Whose Effect the Sequence Does Not Declare**

**Code:**
```silica
fn report() -> int64 {
    sequence proc[mem(normal)]
        print_string("Hello")
    produces
        pure 0
    end
}
```

**Error Message:**
```
❌ Compilation error: 
EffectError error at 
example.silica
 line: 3
 column: 9
E3002

Effect not declared in caller: device_io
See specification: spec:sect9.3.1

<!-- SILICA-ERROR-METADATA
errorCode: E3002
errorType: error
file: example.silica
line: 3
column: 9
offset: 49
specSection: sect9.3.1
-->
```

A function declares no effects; only a `sequence` does. A call to an operation that needs an effect is accepted inside a sequence that declares it (E3002 names the first effect that is missing). The compiler emits no separate code for an effect mismatch between a caller and a callee: E3002 is the code for it.

**Fix:**
```silica
fn report() -> int64 {
    sequence proc[mem(normal), device_io]
        print_string("Hello")
    produces
        pure 0
    end
}
```

**Example 4: Effect Used in a Function Literal**

**Code:**
```silica
fn create_actor() -> actor_ref {
    behavior_fn: (Msg, State) -> State = fn(msg: Msg, state: State) -> State {
        print_string("Received")  // Error: effectful code outside a sequence block
        state
    };
    spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message), state_policy(:keep_state_area))
}
```

The function literal is checked as a function of its own (`main.__lam0` in the message). The compiler reports **E3001** (`Function '<owner>.__lam0' uses effect device_io but the effectful code is not inside a sequence block`). The compiler emits no separate code for a missing effect in a function literal: E3001 is the code. Put the effectful code in a `sequence proc[device_io] ... produces pure ... end` block inside the literal.

**Example 5: Multiple Missing Effects (First One Reported)**

**Code:**
```silica
fn complex_operation() -> atom {
    sequence
        r: region(R, normal) <- alloc_region(normal);
        print_string("Allocated")
    produces pure :ok
    end
}
```

**Error Message:**

The compiler reports only the first unsubsumed effect (here `device_io`, from the `print_string` line); `mem(normal)` is reported after that one is fixed.
```
❌ Compilation error: 
EffectError error at 
example.silica
 line: 4
 column: 9
E3002

Effect not declared in caller: device_io
See specification: spec:sect9.3.1

<!-- SILICA-ERROR-METADATA
errorCode: E3002
errorType: error
file: example.silica
line: 4
column: 9
offset: 113
specSection: sect9.3.1
-->
```

**Fix:**
```silica
fn complex_operation() -> atom {
    sequence proc[mem(normal), device_io]
        r: region(R, normal) <- alloc_region(normal);
        print_string("Allocated")
    produces pure :ok
    end
}
```

**Effect Error Recovery:**

When encountering effect errors, consider:

1. **Add Missing Effects**: Declare all effects used in the function body
2. **Remove Callee Effects**: Effects are local; if E3010 reports an effect the sequence only declared because a called function uses it, remove it from the caller (except `register_rwr`, §9.3.1 rule 4)
3. **Effect Composition**: Use effect aliases to simplify effect declarations
4. **Refactor**: Consider splitting functions to separate effectful and pure operations

**Effect Error Codes:**

- **E3000**: Effect checker fallback code: an effect failure that carries no code of its own is reported as E3000
- **E3001**: Missing effect declaration on sequence
- **E3002**: Effect not declared in caller: an effect required by a called operation is not subsumed by the effects declared on the enclosing sequence (reported for the first such effect)
- **E3003, E3004**: not used. The compiler never emits them. An effect an operation needs but the sequence does not declare is E3002, also when the operation is in a call; effectful code in a function literal outside a sequence is E3001.
- **E3005**: Undeclared effect: an effect named in a declaration is not a built-in effect, built-in alias, or user-defined effect/alias
- **E3007**: Invalid parameter on an effect (a parameter given to an effect alias or user-defined effect that takes none)
- **E3009**: Effect declared on a function's return type; functions never declare effects, `proc[...]` is allowed only directly after the `sequence` keyword
- **E3010**: Unused effect declaration (UnusedEffectDeclaration): an effect declared on a sequence that nothing in the block requires
- **E3011**: List memory space mismatch: a `List[T, S]` inside a sequence uses a space `S` different from the sequence's declared `mem(...)`
- **E3012**: Nested `external_danger`: `sequence proc[external_danger]` is valid only as the root body of a function
- **E3013**: Transport operation without the `transport` effect: a sequence calls `encode`, `decode`, `recreate`, `byte_at`, `byte_slice`, `bytes_of` or `join_bytes` and its `proc[...]` does not name `transport` (§9.1.1, §16.4). The allocation these operations need is checked separately and is satisfied by any `mem(...)` kind (E3002 when none is declared)
- **E3014**: Entropy operation without the `entropy` effect: a sequence calls `random_bytes` and its `proc[...]` does not name `entropy` (§9.1.1, §22.3.3). The buffer's `mem(...)` effect is checked separately (E3002, reported first)

#### 9.3.2 Effect Composition
Effect polymorphism is achieved through concrete functions for each effect combination, preserving all effect information.

**Effect Composition in Sequence Expressions:**
Effects compose naturally in `sequence...produces pure...end` blocks. When binding multiple expressions with effects, the resulting process type includes all effects from all bound expressions:

```silica
fn example() -> atom {
    sequence proc[mem(normal), device_io]
        // Creates process with mem(normal) effect
        r: region(R, normal) <- alloc_region(normal);
        
        // Creates process with device_io effect
        print_string("Region allocated");
        
        // Creates process with mem(normal) effect
        ref: ref(R, normal, int64) <- alloc_ref(r, 42);
        
        // Result process has both mem(normal) and device_io effects
    produces
        pure ()
    end
}
```

**Nested Sequence Expressions:**
Nested `sequence...produces pure...end` blocks compose effects from inner to outer:

```silica
fn nested_example() -> atom {
    sequence proc[mem(normal), device_io, concurrency]
        // Outer sequence block
        r: region(R, normal) <- alloc_region(normal);
        
        inner_result: unit <- sequence proc[device_io]
            // Inner sequence block with device_io
            print_string("Inner block");
        produces
            pure ()
        end;
        
        // Spawn actor (requires concurrency)
        actor_ref: actor_ref <- spawn(initial_state, behavior, stack_policy(0, :keep_last_message));
        
        // Result includes all effects: mem(normal), device_io, concurrency
    produces
        pure ()
    end
}
```

**Effect Propagation:**
Effects do not propagate through function calls (§9.3.1 rule 4). An effect-typed action value such as `proc[mem(normal)] int` is different: the action runs inside the sequence that runs it, so that sequence declares the action's effects:

```
// Pure computation with logging (preserves pure effect)
fn with_logging_pure(action: proc[] int) -> int {
    sequence proc[logging]
        log("Starting action");
        result: int <- action;
        log("Action complete");
    produces
        pure result
    end
}

// Memory normal computation with logging (preserves mem(normal))
fn with_logging_mem_normal(action: proc[mem(normal)] int) -> int {
    sequence proc[mem(normal), logging]
        log("Starting action");
        result: int <- action;
        log("Action complete");
    produces
        pure result
    end
}

// Concurrency computation with logging (preserves concurrency)
fn with_logging_concurrency(action: proc[concurrency] int) -> int {
    sequence proc[concurrency, logging]
        log("Starting action");
        result: int <- action;
        log("Action complete");
    produces
        pure result
    end
}

// Combined effects: mem(normal) + concurrency (preserves both)
fn with_logging_mem_normal_concurrency(action: proc[mem(normal), concurrency] int) 
    -> int {
    sequence proc[mem(normal), concurrency, logging]
        log("Starting action");
        result: int <- action;
        log("Action complete");
    produces
        pure result
    end
}
```

**Note**: Silica does not support generic type parameters or effect variables. Effect polymorphism is achieved through:
1. **Effect aliases** (for common effect combinations)
2. **Concrete functions** (for specific effect combinations)
3. **Trait-based composition** (for non-effect polymorphism)

All effects are declared on sequence blocks - no effect erasure occurs.

**Cross-References:**
- See Section 9.3.1 (Function Effects) for effect declaration and propagation rules
- See Section 9.2 (Effect Composition) for effect set composition semantics
- See Section 9.2.4 (Effect Subeffecting) for effect subtyping relationships
- See Section 10.1.4 (Function Application) for effect checking in function calls
- See Section 9.3.3 (Effect Error Examples) for effect error handling

### 9.4 Effect Safety

#### 9.4.1 Effect Checking
Effect capability enforcement is done at compile time. The type checker ensures:
- All effects in a function body are declared on sequence blocks
- Effects stay local to their sequence blocks; only `register_rwr` is required of callers (§9.3.1 rule 4)
- Effect subeffecting is respected
- Functions requiring effects cannot be called without appropriate effect declarations

**Compile-Time Enforcement:**
```silica
fn requires_io() -> atom {
    print_string("Hello")
}

fn pure_function() -> atom {
    requires_io()  // ERROR: pure_function() doesn't declare device_io effect
}

fn caller() -> atom {
    requires_io()  // OK: caller() declares device_io effect
}
```

#### 9.4.2 Effect Type Safety
The type system ensures effect safety at compile time. All effect violations are caught during type checking, not at runtime. Well-typed programs cannot violate effect requirements.

## 10. Type Checking

### 10.1 Type Checking Rules

#### 10.1.1 Expression Typing
Every expression has a type and effect:

```
Γ ⊢ e : τ ! ε

Where:
- Γ is the type environment (variable bindings)
- e is the expression
- τ is the result type
- ε is the effect set
```

#### 10.1.2 Literal Typing
```
Γ ⊢ n : int ! []          where n is an integer literal
Γ ⊢ f : float ! []        where f is a float literal
Γ ⊢ true : boolean ! []
Γ ⊢ false : boolean ! []
Γ ⊢ 'c' : char ! []
Γ ⊢ "s" : string ! []
Γ ⊢ () : unit ! []
```

`int` and `float` are the unsized literal types. A literal is given a sized type by its context (§7.3): the type its position expects, or else the type of the other operand of an arithmetic or comparison operator. Where nothing fixes it, `int` is `int64` and `float` is `float64`.

#### 10.1.3 Variable Typing
```
Γ ⊢ x : Γ(x) ! []         if x ∈ dom(Γ)
```

#### 10.1.4 Function Application
```
Γ ⊢ f : (τ₁, τ₂, ..., τₙ) → τ ! ε
Γ ⊢ e₁ : τ₁ ! ε₁
...
Γ ⊢ eₙ : τₙ ! εₙ
─────────────────────────────────────────
Γ ⊢ f(e₁, ..., eₙ) : τ ! ε ∪ ε₁ ∪ ... ∪ εₙ
```

#### 10.1.4.1 Trait-Constrained Function Application

When a function parameter has a trait constraint (e.g., `x: Display`), the type checker verifies that the argument type implements the required trait.

**Trait Constraint Checking:**

For a function with trait-constrained parameters:
```
fn f(x: TraitName) -> τ ! ε
```

The type checking rule is:
```
Γ ⊢ e : τ_e ! ε_e
τ_e implements TraitName
─────────────────────────────────────────
Γ ⊢ f(e) : τ ! ε ∪ ε_e
```

**Trait Implementation Lookup:**

The type checker looks up trait implementations using the following algorithm:

1. **Direct Implementation**: Check if an `impl fn TraitMethod` exists in the trait's file for the argument's concrete type

**Trait Constraint Examples:**

```silica
// display.silica
export trait Display;
export show/1;

required {
    fn show(d: Display) -> string;
}

impl fn show(n: int64) -> string {
    format("{}", n)
}
```

```silica
// usage
use display;

fn print_value(x: Display) -> atom {
    str: string <- display@show(x);
    print_string(str)
}

fn example() -> atom {
    value: int64 <- 42;
    print_value(value)  // Valid: int64 has impl fn show in display.silica
}
```

**Multiple Trait Constraints:**

When a function requires multiple trait constraints, all constraints must be satisfied:

```silica
use display;
use comparable;

fn print_and_compare(x: Display, y: Comparable) -> boolean {
    str: string <- display@show(x);
    print_string(str);
    comparable@equals(y, y)
}

// Type checking: Both arguments must have impl fn entries in their respective trait files
```

**Trait Constraint Error:**

If an argument type does not have an `impl fn` in the required trait's file, a type error is generated:

```
Type τ_e does not implement trait TraitName
Required trait: TraitName
Argument type: τ_e
No impl fn found in TraitName's file for type τ_e
```

**Example Error:**

```silica
use display;

// int64 has no impl fn show in display.silica
fn print_value(x: Display) -> atom {
    str: string <- display@show(x);
    print_string(str)
}

fn example() -> atom {
    value: int64 <- 42;
    print_value(value)  // ERROR: int64 does not implement Display
}
```

**Trait Method Resolution:**

When calling a method on a trait-constrained value, the compiler resolves the method implementation:

1. **Lookup Implementation**: Find `impl fn MethodName` in the trait's file for the concrete type
2. **Method Binding**: Bind the `traitname@method(value)` call to the matching `impl fn`
3. **Type Checking**: Verify method signature matches the `required` definition

**Trait Constraint Propagation:**

Trait constraints propagate through function calls:

```silica
use display;

fn helper(x: Display) -> string {
    display@show(x)  // Trait constraint propagates: x must implement Display
}

fn caller(value: int64) -> string {
    helper(value)  // int64 must have impl fn show in display.silica for this to type-check
}
```

#### 10.1.5 Process Creation
```
Γ ⊢ e : τ ! ε
─────────────────
Γ ⊢ proc { e } : proc[ε] τ ! []
```

### 10.2 Declaration Type Checking

#### 10.2.1 Function Declaration
```
Γ ⊢ body : τ_body ! ε_body
τ_body ≡ τ_return
parameters define new bindings in Γ
─────────────────
Γ ⊢ fn f(params): τ_return { body } : () ! []
```

#### 10.2.2 Type Declaration
```
Type declaration is well-formed
─────────────────
Γ ⊢ type T<α₁, ..., αₙ> = τ : () ! []
```

#### 10.2.3 Effect Declaration
```
Effect declaration is well-formed
─────────────────
Γ ⊢ effect E<α₁, ..., αₙ> = [effects] : () ! []
```

### 10.3 Type Errors

The type checker reports the first rule a program breaks. Each rule below states what the compiler checks and names its code. A code is followed by the change that removes the error.

#### 10.3.1 Type Mismatch
```
Expected type τ_expected, but got τ_actual
```

A value must have the type its position expects: the annotation of a binding, the declared type of a parameter, the return type of a function, the type of a record field.

- **E2001.** A literal does not fit the type its position expects. A boolean literal needs a boolean position, a string literal a `string` position, an atom literal an atom position, and an integer or float literal a numeric position. The message reads `<kind> literal requires <type>, got <type>`. Change the literal or the annotation.
- **E2003.** An expression has a type other than the one expected. The message names the binding or built-in (`type mismatch: x`, `print_int8 expects atom result, got int64`, `field has type string, expected int64`). A record literal's fields are each checked against the field's declared type (§3.3.7). Change the expression or the declared type.
  **Lifetime mismatch.** A buffer, a view or a reference travels with the region it was made in. A `ref`, a `region` or a `device_window` of one lifetime is not a value of another lifetime. When two types are the same carrier and differ in the lifetime alone, the message names the value's lifetime, the lifetime expected and, for a call argument, the parameter by position: `type mismatch: r is a reference of lifetime L1, but parameter 2 of first belongs to lifetime L2 in this call (the lifetime of the region or of another argument passed with it); a buffer, view or reference travels with the region it was made in: pass r together with that region`. Outside a call argument it reads `type mismatch: r is a reference of lifetime L1, but lifetime L2 is expected here; a buffer, view or reference travels with the region it was made in: pass r together with that region`. The kind word is `buffer`, `view`, `reference`, `region` or `device window`. For a region argument the call form ends `pass the region the other arguments were made in`. A buffer cites §4.4.4 and a view cites §22.3.8. Pass the value together with the region it was made in.
- **E2005.** The shape of an expression does not match the shape expected: a call with the wrong number of arguments (§10.3.4), a `case` pattern whose type is not the scrutinee's type (§3.6.2), a tuple decomposition pattern that does not match the right-hand side (§4.2.2), a record without the field named, a built-in given an argument of another kind. The message names the construct.
- **E2011.** An integer literal is outside the range of the integer type it must have: `integer literal -1 is out of range for uint8`. The range of each type is in §4.1.3. Use a literal in range or a wider type.
- **E2000.** A type error that carries no code of its own is reported as E2000. It marks a gap in the checker, not a rule; the message describes the failure.

#### 10.3.2 Effect Mismatch
```
Process requires effects [ε_required] but declares [ε_declared]
```

The effect checker reports this class; its codes are in §9.3.1 and §9.3.3.

#### 10.3.3 Unbound Variable
```
Variable x is not in scope
```

- **E2002.** A name is not bound where it is used: `undefined identifier: y_`. Bind it before use, spell it as bound, or import the module that defines it. The message adds a hint for common near misses (`bool is unknown, was boolean desired?`).
- **E2007.** A call names a function that does not exist: `unknown function: my_apply`. A function of another module is called module-qualified, `module@name(...)` (§19.3.3), and the module needs a `use`.
- **E2020.** A call is ambiguous because the name is both a built-in and a function of this module. Call the module's function as `module@name(...)` (§19.3.3).
- **E2021.** An untyped float literal (or arithmetic on only such literals, in parentheses) is the first argument of a module-qualified trait call whose implementations cover two or more float widths: `ambiguous float width: ScaledBothFloats@twice has float32 and float64 implementations; give the argument a typed binding`. Bind the value to a typed name (`y: float64 <- 1.5`) and pass the name (§3.4.12).
- **E2022.** `fast_map` is applied to a list whose element type is not an integer type, `float32` or `float64`: `fast_map over a List whose elements are boolean: fast_map runs its function on the processor's vector unit, and only the integer types, float32 and float64 have vector lanes`. Use `fast_map` on a list of numbers (§5.6.4).
- **E2022 for `fast_filter`.** `fast_filter` is applied to a list whose element type is not an integer type, `float32` or `float64`. Use `filter` (§5.6.6).

#### 10.3.4 Arity Mismatch
```
Function expects n arguments, but got m
```

- **E2005.** A call has a different number of arguments than the function takes: `f argument count mismatch`. A built-in reports its own form (`<name> requires 3 arguments`). Add or remove arguments. A behavior takes exactly two parameters, the message and the state (§15.2.1).
- **E2004.** A binary operator is not known to the checker: `unknown operator: <op>`. Operators are in §7.3 to §7.5.

#### 10.3.5 Operators

- **E2013.** Unary minus is not part of the language. Write `negate_<type>(x)` where `<type>` is the operand's numeric type, for example `negate_int64(x)` (§7.3).
- **E2318.** A comparison operator is not defined on `region`, `ref`, `ref?`, `buf`, `buf_view` and `device_window` values. They have no equality or ordering. Test a `ref?` against `:none` with a `case` (§12.2.4).

#### 10.3.6 Declarations

- **E2006.** A single-element tuple type `(T)` does not exist; a tuple has at least two elements. `unit` is not a return type (§4.1.1); a function returns a value.
- **E2012.** A tuple decomposition binds at most 14 names (`tuple decomposition pattern has <n> elements; a tuple decomposition binds at most 14 names: split the tuple into nested tuples and decompose it in two steps`). Split a longer tuple into nested tuples and decompose in two steps (§4.2.2).
- **E2014.** A guard in a `case` arm must use at least one name the arm's pattern binds: `Guard does not depend on pattern bindings`. A condition that does not depend on the pattern belongs before the `case` (§3.3.5).
- **E2018.** A binding has an explicit type: `name: <type> <- ...` (§8.3.1).
- **E2019.** `main` returns an integer, a float or an atom. It does not return a tuple, a record, a list or `unit`: `main must return an integer, float, or atom, got (int64, int64)`. Return the status as one integer or atom (§3.2).

#### 10.3.7 Collections

- **E2015.** A `List` type names its memory space: `List[T, mem(S)]`. The same holds for the collection types: each is written with its full list of bracket arguments ending in `mem(Space)`; a wrong number of arguments, or a last argument that is not `mem(Space)`, is E2015 at the declaration (§4.2.4).
- **E2016.** A list operation whose element type is `Collectable` needs a concrete `List` type in context: a typed binding, a parameter or a return type (§8.2.4). `empty[Collectable, S]()` needs a typed binding on the left.
- **E2023.** A `List` whose element type is not the type of a value is rejected: `List element type discard is not the type of a value: a list holds values of one Collectable type, such as a number, boolean, atom, string, record, tuple, sum, function or list (got List[discard, mem(normal)])`. It applies to `discard` and to an effect written as the element (`List[mem(normal), mem(normal)]`), at any list type annotation (a binding, a parameter, a return type) where it is written, and at the bracket arguments of any list builtin (`empty[discard, mem(normal)]`, `prepend[discard, ...]`, `map[int64, discard, mem(normal)]`, `filter[...]`) at the call (§8.2.4).
- **E2017.** A collection declaration or lookup is malformed: a lookup that returns a status other than `:not_found | :found`, a constructor record with an unexpected field, a placeholder type with no collection declaration in scope, or a module that does not match the collection binding's type (§4.2.4, §8.2.4).

### 10.4 Effect Checking Examples

```
fn pure_add(x: int, y: int) -> int {
    x + y        // Type: int ! []
}
// Function type: (int, int) -> int ! []

fn allocate_pair(r: region(R, normal))
 -> (ref(R, normal, int), ref(R, normal, int)) {
    sequence proc[mem(normal)]
        x: ref(R, normal, int) <- alloc_ref(r, 1)    // creates process value
        y: ref(R, normal, int) <- alloc_ref(r, 2)    // creates process value
    produces pure (x, y)                                         // returns composed process value
    end
}
// Effects properly declared: mem(normal)
// Returns a process value that must be spawned to execute

fn bad_alloc(r: region(R, normal)) -> ref(R, normal, int) {
    alloc_ref(r, 42)    // ERROR: requires mem(normal) but declares []
}
```

## 11. Process Semantics and Execution

### 11.1 Process Monad Structure

#### 11.1.1 Process Type
A process `proc[ε] τ` represents a computation that:
- Produces a value of type `τ`
- May perform effects in the set `ε`
- Is executed sequentially within its context

#### 11.1.2 Monadic Operations
Processes support monadic binding (`<-`) and implicit return:

```
sequence proc[ε]
    p <- m    // bind: create process m, bind to p
produces
    pure q    // value produced by the block
end
```

**Note**: Binding creates process values but does not execute them. Processes are executed using the `spawn()` function. The `produces pure` line declares the block's return value; the expression must be effect-free.

#### 11.1.3 Sequential Execution
When processes are executed via `spawn()`, execution is strictly sequential:

```
computation: proc[] (int, int) <- sequence
    x: int <- computation1    // creates process for computation1
    y: int <- computation2    // creates process for computation2
produces
    pure (x, y)
end

// Execution happens when spawned
result: (int, int) <- spawn(computation)
```

### 11.2 Effect Execution Model

#### 11.2.1 Effect Capabilities
Each effect requires runtime capability checking:

- `mem(S)` - Access to memory space S
- `concurrency` - Actor spawning, message passing, and scheduling
- `atomic` - Atomic memory operations
- `device_io` - Device access permissions

#### 11.2.2 Effect Tracking
Effects are tracked through the execution stack:

```
Execution Stack:
┌─────────────────────────────────┐
│ Process: proc[mem(normal)] ref  │  // current process
├─────────────────────────────────┤
│ Process: proc[concurrency] unit │  // caller
├─────────────────────────────────┤
│ Process: proc[] int            │  // root
└─────────────────────────────────┘

Active Effects: [mem(normal), concurrency]
```

#### 11.2.3 Effect Safety
Runtime enforces effect capabilities when processes are executed via `spawn()`:

```
// Creates process value (not executed yet)
process: proc[mem(normal)] ref(R, normal, int) <- alloc_ref(r, value)
// ✓ Allowed: mem(normal) effect declared

// Execute the process
ref: ref(R, normal, int) <- spawn(process)
// ✓ Allowed: mem(normal) capability active during execution

// Invalid process (missing required effect)
bad_process: proc[] ref(R, normal, int) <- alloc_ref(r, value)
// ✗ Type Error: process requires mem(normal) but declares []
```

### 11.3 Process Lifecycle

#### 11.3.1 Process Creation
Processes are created when bound but not executed:

```
p: proc[mem(normal)] ref(R, normal, int) <- alloc_ref(r, 42)    // creates process value, does not execute
```

Processes are executed using the built-in `spawn()` function. Binding creates a process value that can be passed around or executed later.

#### 11.3.2 Process Execution
Processes are executed using the `spawn()` function:

```
// Process creation (not executed)
computation: proc[mem(normal)] (ref(R, normal, int), ref(R, normal, int)) <- sequence proc[mem(normal)]
    x: ref(R, normal, int) <- alloc_ref(r, 1)
    y: ref(R, normal, int) <- alloc_ref(r, 2)
produces pure (x, y)
end

// Process execution via spawn
result: (ref(R, normal, int), ref(R, normal, int)) <- spawn(computation)
```

#### 11.3.3 Process Composition
Processes compose through monadic binding:

```
fn allocate_pair(r: region(R, normal))
 -> (ref(R, normal, int), ref(R, normal, int)) proc[mem(normal)] {
    x: ref(R, normal, int) <- alloc_ref(r, 1)    // creates process value
    y: ref(R, normal, int) <- alloc_ref(r, 2)    // creates process value
    return (x, y)                                 // returns composed process value
}

// Usage: the function returns a process value that must be spawned
pair_process: proc[mem(normal)] (ref(R, normal, int), ref(R, normal, int)) <- allocate_pair(r)
result: (ref(R, normal, int), ref(R, normal, int)) <- spawn(pair_process)

fn allocate_quad(r: region(R, normal))
    -> (ref(R, normal, int), ref(R, normal, int),
        ref(R, normal, int), ref(R, normal, int)) proc[mem(normal)] {
    sequence proc[mem(normal)]
        (a: ref(R, normal, int), b: ref(R, normal, int)) <- allocate_pair(r)    // creates process value
        (c: ref(R, normal, int), d: ref(R, normal, int)) <- allocate_pair(r)    // creates process value
    produces pure (a, b, c, d)                                                              // returns composed process value
    end
}
```

## 12. Memory Model

### 12.1 Region-Based Memory Management

#### 12.1.1 Region Allocation
Regions are allocated explicitly and provide memory pools:

```
alloc_region(normal) -> region(R, normal) proc[mem(normal)]
alloc_region(normal_writeback) -> region(R, normal_writeback) proc[mem(normal_writeback)]
alloc_region(normal_writethrough) -> region(R, normal_writethrough) proc[mem(normal_writethrough)]
alloc_region(normal_noncacheable) -> region(R, normal_noncacheable) proc[mem(normal_noncacheable)]
alloc_region(atomic) -> region(R, atomic) proc[mem(atomic)]
alloc_region(device) -> region(R, device) proc[mem(device)]  // Driver library only
```

Region memory reads as zero when it is claimed and is zeroed when it is released, as specified in §12.4.4.

**Memory Space Selection Guidelines:**

- **normal** (write-back): Use for general application data, actor state, most buffers. Provides best performance through caching.
- **normal_writethrough**: Use when data must be immediately visible to other cores or DMA devices without explicit cache flushing. Slightly slower than write-back but ensures coherency.
- **normal_noncacheable**: Use for DMA buffers shared with network cards or other devices, memory-mapped shared memory, or when cache overhead is undesirable. All accesses bypass cache.
- **atomic**: Use for memory regions containing atomic references that will be accessed by multiple actors concurrently.
- **device**: Reserved for future device driver library. Application code should not use device memory directly.

#### 12.1.1.0 Memory spaces: OS-free guarantee vs OS-hosted programs

**Normative (at this time):** Silica **fully supports** the memory-effect and region **Space** vocabulary—including distinct **cache policies**, **shareability**, and **device** vs **normal** distinctions as defined in this chapter—**only on OS-free systems**. Examples include **bare-metal boards**, **microcontroller** targets where the Silica runtime owns the memory map, **single-application firmware**, and **any execution environment** where there is **no general-purpose OS** interposing a process model and a single default mapping policy for all user allocations. On such targets, the implementation maps each `Space` to the **appropriate hardware mechanisms** for that architecture (for AArch64, **§12.1.1.1**; for other chips, the corresponding cache, MPU/MMU, bus, or memory-controller attributes as documented for that board—e.g. **ESP32-S3** and similar SoCs under **Espressif IDF**-style control of internal RAM, external RAM, and peripherals).

**OS-hosted systems**—including **macOS**, **Linux**, **Windows**, **Solaris**, and analogous OSes—present memory to applications using the **classic PDP-11–era model** carried forward into modern Unix and Windows: a **flat virtual address space** per process with **ordinary heap and anonymous mappings** subject to **kernel-defined** caching and coherency, **not** application-selectable MAIR indices or equivalent per Silica region. The **OS must arbitrate shared RAM**; portable user-space code therefore **cannot** rely on sidestepping that model to obtain, for **every** `alloc_region(Space)`, hardware attributes that match **normal_writethrough**, **normal_noncacheable**, or **device** as specified here. Implementations on OS-hosted targets may still use **`mem(Space)`** for **static checking**, **API clarity**, and **bridges** to **special allocations** (drivers, pinned DMA buffers) where the platform provides them, but **this specification does not guarantee** distinct hardware-backed spaces for generic Silica regions on those OSes **at this time**.

Implementations **SHOULD** document, per target, whether execution is **OS-free** (full space semantics) or **OS-hosted** (discipline without guaranteed attribute differentiation).

#### 12.1.1.1 AArch64 Memory Attribute Mapping

On **AArch64 OS-free** (or otherwise **EL1-controlled**) Silica runtimes, memory spaces map directly to AArch64 memory attributes configured in the `MAIR_EL1` (Memory Attribute Indirection Register). The compiler and runtime configure these attributes so that region backing storage uses the intended hardware behavior. On **OS-hosted** AArch64 programs, the application may **not** control `MAIR_EL1` or per-page attribute indices for ordinary allocations; see **§12.1.1.0**.

**MAIR_EL1 Runtime Initialization:**

The following applies where the Silica runtime **may program AArch64 memory attributes**—principally **OS-free** firmware or **EL1** Silica images (see **§12.1.1.0**). **OS-hosted** application processes **do not** program `MAIR_EL1` for ordinary allocations; their memory model remains kernel-defined.

The runtime initializes `MAIR_EL1` during program startup to configure memory attributes:

1. **Initialization Timing**: `MAIR_EL1` is configured once during program initialization, before any memory regions are allocated
2. **Privilege Level**: Programming `MAIR_EL1` requires **EL1** (or higher). **OS-free** Silica runtimes at EL1 set it directly. **OS-hosted** user-space processes **cannot** set it portably for app heap; the kernel owns page attributes
3. **Configuration Method**: **OS-free:** direct `MSR MAIR_EL1` (or bootloader-established values). **OS-hosted:** only indirect, non-portable kernel or driver paths—**not** guaranteed for generic `alloc_region(Space)` (§12.1.1.0)
4. **Error Handling**: If configuration is unavailable or fails, the implementation falls back to documented default attributes (typically write-back cacheable) and **SHOULD** report reduced `Space` capability
5. **Scope**: Where EL1 is shared (e.g. multiprogramming at EL1), attribute configuration is **system-defined**; **§12.1.1.0** governs whether per-space guarantees apply
6. **Persistence**: Once configured for that execution environment, `MAIR_EL1` attribute bytes used by Silica mappings persist until the environment reinitializes them

**System Register Access:**

Access to AArch64 system registers (e.g., `MAIR_EL1`, `MPIDR_EL1`, `CLIDR_EL1`) requires appropriate privilege levels. For detailed information about system register access patterns, privilege requirements, and fallback strategies, see Section 21.0.2 (AArch64 System Register Access).

**Memory Attribute Register (MAIR_EL1) Mapping:**

| Silica Memory Space | MAIR_EL1 Attr Index | Outer Attributes | Inner Attributes | Cache Policy | Shareability |
|---------------------|---------------------|-------------------|------------------|--------------|--------------|
| `normal` | Attr0 | WBRAWA | WBRAWA | Write-Back, Read-Allocate, Write-Allocate | Inner Shareable |
| `normal_writeback` | Attr0 | WBRAWA | WBRAWA | Write-Back, Read-Allocate, Write-Allocate | Inner Shareable |
| `normal_writethrough` | Attr1 | WTRAWA | WTRAWA | Write-Through, Read-Allocate, Write-Allocate | Inner Shareable |
| `normal_noncacheable` | Attr2 | NCNB | NCNB | Non-Cacheable, Non-Bufferable | Inner Shareable |
| `atomic` | Attr0 | WBRAWA | WBRAWA | Write-Back, Read-Allocate, Write-Allocate | Inner Shareable |
| `device` | Attr3 | DEV_nGnRE | DEV_nGnRE | Device, Non-Gathering, Non-Reordering, Early Write Acknowledgment | Outer Shareable |

**Attribute Encoding:**

Each MAIR_EL1 attribute byte encodes cache and memory properties:

- **WBRAWA** (Write-Back, Read-Allocate, Write-Allocate): `0xFF` (11111111)
  - Outer: Write-Back, Read-Allocate, Write-Allocate
  - Inner: Write-Back, Read-Allocate, Write-Allocate
  
- **WTRAWA** (Write-Through, Read-Allocate, Write-Allocate): `0x44` (01000100)
  - Outer: Write-Through, Read-Allocate, Write-Allocate
  - Inner: Write-Through, Read-Allocate, Write-Allocate
  
- **NCNB** (Non-Cacheable, Non-Bufferable): `0x00` (00000000)
  - Outer: Non-Cacheable, Non-Bufferable
  - Inner: Non-Cacheable, Non-Bufferable
  
- **DEV_nGnRE** (Device, Non-Gathering, Non-Reordering, Early Write Acknowledgment): `0x04` (00000100)
  - Outer: Device, Non-Gathering, Non-Reordering, Early Write Acknowledgment
  - Inner: Device, Non-Gathering, Non-Reordering, Early Write Acknowledgment

**MAIR_EL1 Register Structure:**

The MAIR_EL1 (Memory Attribute Indirection Register) is a 64-bit system register that defines memory attributes used by page table entries. The register is divided into 8 attribute bytes, each 8 bits wide:

```
MAIR_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:56 │ 55:48 │ 47:40 │ 39:32 │ 31:24 │ 23:16 │ 15:8  │ 7:0  │
│ Attr7 │ Attr6 │ Attr5 │ Attr4 │ Attr3 │ Attr2 │ Attr1 │ Attr0 │
└─────────────────────────────────────────────────────────────┘
```

Each attribute byte (Attr0 through Attr7) encodes cache and memory properties:

**Attribute Byte Encoding:**

Each 8-bit attribute byte is divided into two 4-bit fields:

```
┌─────────┬─────────┐
│ Outer   │ Inner   │
│ [7:4]   │ [3:0]   │
└─────────┴─────────┘
```

**Outer and Inner Attribute Field Encoding:**

Each 4-bit field encodes memory attributes:

| Bits | Meaning | Description |
|------|---------|-------------|
| [3] | Outer/Inner Shareable | 0 = Non-shareable, 1 = Shareable |
| [2:0] | Memory Type | 000 = Device, 001-111 = Normal Memory (cache policy) |

**Normal Memory Cache Policy Encoding:**

For normal memory (not device), bits [2:0] encode cache policy:

| Bits [2:0] | Cache Policy | Description |
|------------|--------------|-------------|
| 000 | Non-cacheable | No caching |
| 001 | Write-Back, Read-Allocate, Write-Allocate | WBRAWA |
| 010 | Write-Through, Read-Allocate, Write-Allocate | WTRAWA |
| 011 | Write-Back, Read-Allocate, No Write-Allocate | WBRA |
| 100-111 | Reserved | Reserved for future use |

**Silica MAIR_EL1 Configuration:**

At program startup, the runtime configures MAIR_EL1 with the following attribute assignments:

```
MAIR_EL1 Configuration:
Attr0 = 0xFF (WBRAWA)  // normal, normal_writeback, atomic
Attr1 = 0x44 (WTRAWA)  // normal_writethrough
Attr2 = 0x00 (NCNB)    // normal_noncacheable
Attr3 = 0x04 (DEV_nGnRE) // device
Attr4-Attr7 = Reserved (0x00)
```

**Runtime MAIR_EL1 Initialization:**

The runtime initializes MAIR_EL1 during program startup:

```pseudocode
// Initialize MAIR_EL1 register
MAIR_EL1 = 0x0000000000000000  // Clear register

// Set Attr0: Write-Back, Read-Allocate, Write-Allocate (WBRAWA)
// Outer: 1111 (WBRAWA, Inner Shareable)
// Inner: 1111 (WBRAWA, Inner Shareable)
MAIR_EL1[7:0] = 0xFF

// Set Attr1: Write-Through, Read-Allocate, Write-Allocate (WTRAWA)
// Outer: 0100 (WTRAWA, Inner Shareable)
// Inner: 0100 (WTRAWA, Inner Shareable)
MAIR_EL1[15:8] = 0x44

// Set Attr2: Non-Cacheable, Non-Bufferable (NCNB)
// Outer: 0000 (Non-cacheable, Inner Shareable)
// Inner: 0000 (Non-cacheable, Inner Shareable)
MAIR_EL1[23:16] = 0x00

// Set Attr3: Device, Non-Gathering, Non-Reordering, Early Write Acknowledgment
// Outer: 0000 (Device nGnRE, Outer Shareable)
// Inner: 0100 (Device nGnRE, Outer Shareable)
MAIR_EL1[31:24] = 0x04

// Write MAIR_EL1 register
MSR MAIR_EL1, MAIR_EL1
```

**Page Table Entry (PTE) Configuration:**

When allocating regions, the runtime configures page table entries with the appropriate memory attribute index:

```
PTE[MAIR_INDEX] = memory_space_to_mair_index(memory_space)
```

The `atomic` memory space uses the same cache attributes as `normal` but with additional hardware guarantees for atomic operations (LDAR/STLR instructions).

**Runtime Behavior:**

- **Cache Coherency**: All memory spaces except `normal_noncacheable` and `device` participate in AArch64 cache coherency protocols (MESI/MOESI)
- **Write Visibility**: 
  - `normal` and `normal_writeback`: Writes become visible to other cores when cache lines are evicted or explicitly flushed
  - `normal_writethrough`: Writes are immediately written to main memory, visible to other cores and DMA devices
  - `normal_noncacheable`: All accesses bypass cache, immediately visible
  - `atomic`: Uses acquire/release semantics for cross-core visibility
- **DMA Visibility**: `normal_writethrough` and `normal_noncacheable` ensure DMA devices see writes without explicit cache maintenance operations

#### 12.1.1.2 Memory Space Runtime Guarantees

**Note on Latency Specifications**: The latency ranges specified in this section represent **typical/average latencies** under normal system load conditions. Actual latencies may vary significantly based on hardware, system load, NUMA topology, cache state, and other factors. These values are provided for guidance and should not be interpreted as performance guarantees.

Each memory space provides specific runtime guarantees for write visibility, cache coherency, and DMA access.

**normal (Write-Back) Runtime Guarantees:**

- **Write Visibility to Other Cores**: 
  - Writes are initially stored in the local core's cache
  - Writes become visible to other cores when:
    1. Cache line is evicted (LRU replacement)
    2. Cache line is explicitly flushed via cache maintenance operations
    3. Another core requests the same cache line (cache coherency protocol)
  - **Visibility Latency**:
    - **Cache-to-cache transfer**: 10-100 nanoseconds (typical)
      - Same NUMA node: 10-50 nanoseconds
      - Cross-NUMA node: 50-200 nanoseconds
      - Cache coherency protocol overhead: ~5-20 nanoseconds
    - **Hardware-specific variations**:
      - **Apple Silicon (M-series)**: 5-30 nanoseconds (optimized cache hierarchy)
      - **Generic AArch64**: 10-100 nanoseconds (standard cache coherency)
      - **High-end servers**: 20-150 nanoseconds (larger cache hierarchies)
  
- **Cache Coherency**: 
  - Participates in AArch64 MESI/MOESI cache coherency protocols
  - Cache lines transition through Modified/Exclusive/Shared/Invalid states
  - Hardware ensures all cores see a consistent view of memory
  - **Coherency latency**: 5-20 nanoseconds per cache line transition
  
- **DMA Visibility**: 
  - DMA devices may not see writes immediately (writes are in cache)
  - Explicit cache flushing required: `DC CIVAC` (Cache Invalidate by Virtual Address to Point of Coherency)
  - **Flush latency**: 100-500 nanoseconds (depends on cache size)
  - Use `normal_writethrough` or `normal_noncacheable` for DMA buffers
  
- **Performance**: 
  - Best performance for most use cases
  - Write-back caching minimizes memory traffic
  - **Cache hit latency**: 1-5 nanoseconds (L1), 5-15 nanoseconds (L2), 15-50 nanoseconds (L3)
  - **Cache miss latency**: 50-300 nanoseconds (depends on memory hierarchy)

**normal_writethrough Runtime Guarantees:**

- **Write Visibility to Other Cores**: 
  - Writes are immediately written to both cache and main memory
  - Other cores see writes immediately (no cache coherency delay)
  - **Visibility Latency**:
    - **Memory write latency**: 50-200 nanoseconds (typical)
      - Same NUMA node: 50-150 nanoseconds
      - Cross-NUMA node: 150-300 nanoseconds
    - **Hardware-specific variations**:
      - **Apple Silicon (M-series)**: 30-100 nanoseconds (unified memory architecture)
      - **Generic AArch64**: 50-200 nanoseconds (standard DDR memory)
      - **High-end servers**: 100-300 nanoseconds (larger memory hierarchies)
  
- **Cache Coherency**: 
  - Participates in cache coherency protocols
  - Cache always contains valid data (no Modified state)
  - Cache lines are always in Shared or Exclusive state
  - **Coherency overhead**: Minimal (no Modified state transitions)
  
- **DMA Visibility**: 
  - DMA devices see writes immediately (writes go directly to memory)
  - No explicit cache flushing required
  - **DMA visibility latency**: Same as memory write latency (50-200 nanoseconds)
  - Suitable for DMA buffers shared with network cards or other devices
  
- **Performance**: 
  - Slightly slower than write-back (every write goes to memory)
  - **Write latency**: 50-200 nanoseconds (memory access time)
  - **Read latency**: 1-5 nanoseconds (L1 cache hit), 5-15 nanoseconds (L2 cache hit)
  - Still benefits from read caching
  - Good balance between performance and visibility

**normal_noncacheable Runtime Guarantees:**

- **Write Visibility to Other Cores**: 
  - All accesses bypass cache entirely
  - Writes go directly to main memory
  - Immediate visibility to all cores and devices
  - **Visibility Latency**:
    - **Memory access latency**: 100-300 nanoseconds (typical)
      - Same NUMA node: 100-200 nanoseconds
      - Cross-NUMA node: 200-400 nanoseconds
    - **Hardware-specific variations**:
      - **Apple Silicon (M-series)**: 50-150 nanoseconds (unified memory, no NUMA)
      - **Generic AArch64**: 100-300 nanoseconds (standard DDR memory)
      - **High-end servers**: 150-400 nanoseconds (NUMA-aware systems)
  
- **Cache Coherency**: 
  - Does not participate in cache coherency (no caching)
  - All accesses are uncached memory operations
  - No cache state to maintain
  - **No coherency overhead**: Zero (no cache operations)
  
- **DMA Visibility**: 
  - DMA devices see all accesses immediately
  - No cache coherency concerns
  - **DMA visibility latency**: Same as memory access latency (100-300 nanoseconds)
  - Ideal for DMA buffers, memory-mapped I/O, shared memory
  
- **Performance**: 
  - Slowest option (no cache benefits)
  - **Access latency**: 100-300 nanoseconds (predictable, no cache misses)
  - **No cache hit benefits**: All accesses go to memory
  - Use only when cache is undesirable or DMA visibility is critical

**atomic Runtime Guarantees:**

- **Write Visibility to Other Cores**: 
  - Uses acquire/release semantics for cross-core visibility
  - Store-release (`STLR`) ensures prior writes are visible before the store
  - Load-acquire (`LDAR`) ensures subsequent reads see the store-release
  - **Visibility Latency**:
    - **Acquire/release operations**: 100-200 nanoseconds (typical)
      - Same NUMA node: 100-150 nanoseconds
      - Cross-NUMA node: 150-250 nanoseconds
      - Barrier overhead: ~5-20 nanoseconds (instruction semantics)
    - **Sequential consistency (seq_cst)**: 150-300 nanoseconds
      - Additional barrier overhead: ~10-50 nanoseconds (`DMB ISH`)
    - **Hardware-specific variations**:
      - **Apple Silicon (M-series)**: 50-150 nanoseconds (optimized atomic operations)
      - **Generic AArch64**: 100-200 nanoseconds (standard atomic instructions)
      - **High-end servers**: 150-300 nanoseconds (larger memory hierarchies)
  
- **Cache Coherency**: 
  - Participates in cache coherency protocols
  - Atomic operations use cache-coherent memory
  - Hardware ensures atomicity across cores
  - **Coherency latency**: 5-20 nanoseconds per atomic operation
  
- **DMA Visibility**: 
  - Atomic operations are cache-coherent
  - DMA devices see atomic operations after cache coherency completes
  - **DMA visibility latency**: 150-300 nanoseconds (cache coherency + memory access)
  - May require explicit cache flushing for DMA visibility
  
- **Performance**: 
  - Similar to `normal` for non-atomic operations
  - **Atomic operation overhead**:
    - **LDAR/STLR**: Minimal overhead (~5-10 nanoseconds vs. normal load/store)
    - **LDXR/STXR loops**: 50-200 nanoseconds (depends on contention)
      - Low contention: 50-100 nanoseconds
      - High contention: 100-500 nanoseconds (retry loops)
  - Optimal for lock-free data structures

**device Runtime Guarantees:**

- **Write Visibility**: 
  - Device memory is not cacheable
  - Writes go directly to device registers
  - Visibility is device-dependent (some devices have write buffers)
  
- **Cache Coherency**: 
  - Does not participate in cache coherency
  - Device memory is marked as Device type (non-cacheable, non-bufferable)
  
- **DMA Visibility**: 
  - Device memory is directly accessible to devices
  - No cache coherency concerns
  
- **Performance**: 
  - Device-dependent latency (typically slower than normal memory)
  - Reserved for device driver library use

**Summary Table:**

*Latency values are typical ranges under normal conditions. Actual values may vary.*

| Memory Space | Write Visibility Latency (typical) | Cache Coherency | DMA Visibility Latency (typical) | Performance |
|--------------|-----------------------------------|-----------------|----------------------------------|-------------|
| `normal` | 10-100ns (cache-to-cache) | Yes (MESI/MOESI) | 100-500ns (with flush) | Best |
| `normal_writethrough` | 50-200ns (memory write) | Yes (Shared/Exclusive) | 50-200ns (immediate) | Good |
| `normal_noncacheable` | 100-300ns (memory access) | N/A (no cache) | 100-300ns (immediate) | Slowest |
| `atomic` | 100-200ns (acquire/release) | Yes (MESI/MOESI) | 150-300ns (coherency) | Good |
| `device` | Device-dependent | N/A | Direct | Device-dependent |

**Detailed Latency Specification Notes:**

The latency ranges specified throughout this section represent **typical/average latencies** under normal system load conditions. The following notes provide additional context:

- **Typical Latency**: The ranges shown (e.g., 10-100ns) represent typical latencies observed under normal operating conditions
- **Best-Case Scenarios**: Actual latencies may be faster than the lower bound in optimal conditions:
  - Cache hits may be faster (1-5ns for L1 cache)
  - Low system load may reduce contention
  - Optimal memory alignment may improve performance
- **Worst-Case Scenarios**: Actual latencies may be slower than the upper bound under adverse conditions:
  - Cache pressure may increase cache miss rates
  - High system load may increase contention
  - NUMA distance may increase cross-node latency
  - Memory controller congestion may delay operations

**Hardware-Specific Latency Notes:**

- **Apple Silicon (M-series)**: Generally 2-3x faster than generic AArch64 due to unified memory architecture and optimized cache hierarchy. Typical latencies are often at the lower end of ranges.
- **Generic AArch64**: Standard latency ranges apply (typical server/workstation hardware). Latencies are typically in the middle of the specified ranges.
- **High-end servers**: May have higher latency due to larger NUMA hierarchies and memory subsystems. Latencies may approach the upper bounds, especially for cross-NUMA operations.
- **Latency Variability**: Actual latency depends on:
  - System load and contention
  - Memory controller state
  - Cache state and pressure
  - NUMA topology and distance
  - Hardware-specific optimizations

#### 12.1.1.3 Write-Back vs Write-Through Performance Implications

Understanding the performance trade-offs between write-back (`normal`) and write-through (`normal_writethrough`) memory spaces is crucial for optimizing Silica programs.

**Performance Characteristics Comparison:**

**Write-Back (`normal`) Performance:**

- **Write Performance**: 
  - **Cache Hit**: Writes complete in 1-5 nanoseconds (L1 cache write)
  - **Cache Miss**: Writes trigger cache line allocation, adding 50-300 nanoseconds overhead
  - **Write Buffering**: Multiple writes to same cache line are buffered, reducing memory traffic
  - **Best Case**: Sequential writes to same cache line achieve near-L1 cache performance
  
- **Read Performance**:
  - **Cache Hit**: Reads complete in 1-5 nanoseconds (L1), 5-15 nanoseconds (L2), 15-50 nanoseconds (L3)
  - **Cache Miss**: Reads trigger cache line fetch, adding 50-300 nanoseconds overhead
  - **Prefetching**: Hardware prefetching improves sequential read performance
  
- **Memory Traffic**:
  - **Reduced Traffic**: Write-back minimizes memory writes by batching writes in cache lines
  - **Write Coalescing**: Multiple writes to same cache line are coalesced into single memory write
  - **Bandwidth Efficiency**: Write-back uses memory bandwidth more efficiently than write-through
  
- **Cache Coherency Overhead**:
  - **Modified State**: Cache lines in Modified state require invalidation before other cores can read
  - **Coherency Protocol**: MESI/MOESI protocol adds 5-20 nanoseconds overhead per cache line transition
  - **False Sharing**: Multiple cores writing to same cache line cause frequent coherency traffic

**Write-Through (`normal_writethrough`) Performance:**

- **Write Performance**:
  - **Immediate Memory Write**: Every write goes to memory, adding 50-200 nanoseconds latency
  - **No Write Buffering**: Writes cannot be buffered or coalesced (each write goes to memory)
  - **Predictable Latency**: Write latency is predictable (no cache miss variability)
  - **Worst Case**: Every write pays full memory access cost
  
- **Read Performance**:
  - **Cache Hit**: Reads benefit from caching (same as write-back: 1-50 nanoseconds)
  - **Cache Miss**: Reads trigger cache line fetch (same as write-back: 50-300 nanoseconds)
  - **Read Caching**: Read performance is identical to write-back (both use read caching)
  
- **Memory Traffic**:
  - **Increased Traffic**: Write-through doubles memory write traffic compared to write-back
  - **No Write Coalescing**: Each write generates separate memory transaction
  - **Bandwidth Consumption**: Write-through consumes more memory bandwidth
  
- **Cache Coherency Overhead**:
  - **Shared/Exclusive State**: Cache lines are always in Shared or Exclusive state (no Modified state)
  - **Reduced Coherency**: No Modified-to-Shared transitions, reducing coherency overhead
  - **Immediate Visibility**: Writes are immediately visible, reducing coherency protocol complexity

**Performance Trade-Offs:**

**When to Use Write-Back (`normal`):**

- **High Write Frequency**: Applications with frequent writes benefit from write-back caching
- **Sequential Writes**: Sequential writes to same cache line achieve best performance with write-back
- **Memory Bandwidth Constraints**: Write-back reduces memory bandwidth consumption
- **General-Purpose Data**: Most application data benefits from write-back performance
- **Actor State**: Actor state and local data structures benefit from write-back caching

**When to Use Write-Through (`normal_writethrough`):**

- **DMA Visibility Requirements**: When DMA devices must see writes immediately
- **Cross-Core Visibility**: When other cores must see writes immediately (reduced coherency overhead)
- **Predictable Latency**: When write latency predictability is more important than peak performance
- **Shared Buffers**: Buffers shared between CPU and DMA devices
- **Debugging**: When immediate memory visibility aids debugging (writes visible in memory immediately)

**Performance Impact Scenarios:**

**Scenario 1: High Write Frequency**
- **Write-Back**: Excellent performance - writes are buffered in cache, memory traffic minimized
- **Write-Through**: Poor performance - every write pays full memory access cost
- **Recommendation**: Use write-back for high write frequency scenarios

**Scenario 2: DMA Buffer Sharing**
- **Write-Back**: Requires explicit cache flushing, adding 100-500 nanoseconds overhead per flush
- **Write-Through**: Immediate DMA visibility, no flushing required
- **Recommendation**: Use write-through for DMA buffers

**Scenario 3: Cross-Core Communication**
- **Write-Back**: Cache coherency protocol ensures visibility, but may have 10-100 nanoseconds delay
- **Write-Through**: Immediate visibility, but higher write latency (50-200 nanoseconds)
- **Recommendation**: Use write-back for general cross-core communication, write-through only if immediate visibility is critical

**Scenario 4: Read-Heavy Workloads**
- **Write-Back**: Excellent read performance (same as write-through)
- **Write-Through**: Excellent read performance (same as write-back)
- **Recommendation**: Both perform equally well for read-heavy workloads

**Scenario 5: Write-Heavy Workloads**
- **Write-Back**: Excellent performance - writes are buffered and coalesced
- **Write-Through**: Poor performance - every write pays full memory cost
- **Recommendation**: Use write-back for write-heavy workloads

**Cache Coherency Implications:**

**Write-Back Cache Coherency:**
- **Modified State Transitions**: Cache lines transition through Modified state, requiring invalidation
- **Coherency Traffic**: Modified-to-Shared transitions generate coherency protocol messages
- **False Sharing Impact**: False sharing causes frequent coherency traffic with write-back
- **Coherency Overhead**: 5-20 nanoseconds per cache line state transition

**Write-Through Cache Coherency:**
- **No Modified State**: Cache lines never enter Modified state (always Shared or Exclusive)
- **Reduced Coherency Traffic**: No Modified-to-Shared transitions, reducing coherency messages
- **False Sharing Impact**: False sharing has less impact (no Modified state transitions)
- **Coherency Overhead**: Minimal (no Modified state management)

**Memory Bandwidth Considerations:**

**Write-Back Bandwidth Usage:**
- **Efficient Bandwidth Usage**: Write-back uses memory bandwidth efficiently
- **Write Coalescing**: Multiple writes to same cache line coalesce into single memory write
- **Bandwidth Savings**: 50-90% bandwidth savings compared to write-through for write-heavy workloads

**Write-Through Bandwidth Usage:**
- **Higher Bandwidth Usage**: Write-through consumes more memory bandwidth
- **No Write Coalescing**: Each write generates separate memory transaction
- **Bandwidth Impact**: 2x bandwidth consumption compared to write-back for write-heavy workloads

**Cross-References:**
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for memory attribute configuration
- See Section 12.1.1.2 (Memory Space Runtime Guarantees) for detailed runtime guarantees
- See Section 18.2.3 (AArch64 Memory Model Mapping) for memory ordering implications
- See Section 15.1.2.4 (Message Delivery During Migration) for cache performance during migration

**Performance Guarantees:**

The specification provides latency ranges as **guidelines** rather than strict guarantees:
- Applications should not rely on exact latency values
- Performance-critical code should benchmark on target hardware
- Latency ranges are intended to help developers choose appropriate memory spaces

#### 12.1.2 Region Lifetime and Allocation Strategy

**Allocation Strategy:** A region is an area in the stack frame of the function that executes `alloc_region`, not a heap block (Lee, 2026-11-01; chunk 15 phase 4e; the implicit heap is removed on the hosted targets, while the Linux and ESP32-S3 targets keep the heap until chunk 15 phases 8 and 9). When a sequence block exits, all regions allocated within that scope are deallocated (unless returned). This enables returning regions and references when the lifetime analysis permits.

**Region Lifetime:** Regions exist until scope exit or process termination:

```
sequence proc[mem(normal)]
    L1: lifetime <- fresh_lifetime();
    r: region(L1, normal) <- alloc_region(normal)    // region created (frame area)
    ref1: ref(L1, normal, int64) <- alloc_ref(r, 42)
    // implicit deallocation when sequence exits (unless r is returned)
produces pure () end
```

**Region Return Lifetime Extension:** A region is *not* deallocated when a region reference is returned. When a sequence, block, or function returns a value of type `region(L, Space)`, the region's lifetime extends to the caller's scope. The region remains allocated as long as the returned value is in use.

#### 12.1.3 Region Isolation
Regions provide memory isolation:

```
L1: lifetime <- fresh_lifetime();
L2: lifetime <- fresh_lifetime();
r1: region(L1, normal) <- alloc_region(normal)
r2: region(L2, normal) <- alloc_region(normal)
// r1 and r2 are separate memory pools
// no aliasing between different regions
```

#### 12.1.4 Static Region Lifetime Analysis
The compiler performs static analysis to verify region lifetimes and ensure memory safety:

**Implementation status**: Phase A (single scope) is implemented. Phases B (nested scopes) and C (cross-function analysis) require implementation after functions are fully supported. **Status 2026-11-18 (Lee): Phases B and C as first written are superseded by the per-call lifetime check (E2311, always on) and the region checker (`compiler/src/region_checker/region_checker_core.silica`: E2301 use after move, flow-sensitive through nested lets and case arms; E2300 case (a); E2302 for `write_ref` of a frame value into an older cell), which runs only for a unit that declares `strict region_check;`; the gaps, not built, are: (1) the reference-use rule of Phase B (nothing checks that the region behind a `ref` is still live when the ref is used); (2) the callee-side rule of Phase C (a `ref(L)` parameter with no `region(L)` parameter may not be returned or sent); (3) E2300 cases (b) and (c); (4) the Phase A return check does not look inside records or lists (hazard H8).** The old text above is kept as the record.

**Lifetime Tracking:**
- Regions are tracked through their lexical scope (sequence blocks)
- Lifetime identifiers are obtained via `fresh_lifetime()`; lifetime names in a function signature are implicitly quantified per signature and instantiated at each call, consistently across the arguments and the result (no `L: lifetime` parameter)
- Each distinct region allocation must use a distinct lifetime; duplicate lifetimes across composable scopes are a compile error
- References cannot outlive their containing region
- Region deallocation is verified to occur after all references are no longer accessible

**Formal Lifetime Analysis Rules:**

The lifetime analysis uses a formal judgment system to track region lifetimes and reference scope dependencies.

**Lifetime Environment:**
```
L ::= ∅ | L, Lᵢ:scope
```
A lifetime environment `L` maps lifetime identifiers `Lᵢ` to their lexical scopes.

**Scope Dependency Set (ScopDep):**
```
ScopDep ::= ∅ | ScopDep, ref(Lᵢ, Space, T):scope
```
The scope dependency set ScopDep tracks all references and their creation scopes.

**Lifetime Analysis Judgment:**
```
Γ; L; ScopDep ⊢ e : T; L'; ScopDep'
```
This judgment states that expression `e` has type `T` in type environment `Γ`, lifetime environment `L`, and scope dependency set `ScopDep`, producing updated environments `L'` and `ScopDep'`.

**Region Allocation Rule:**
```
Γ; L; ScopDep ⊢ x: region(Lᵢ, Space) <- alloc_region(Space) : proc[mem(Space)] region(Lᵢ, Space); L, Lᵢ:scope_current; ScopDep
```
When a region is allocated, the lifetime identifier Lᵢ is taken from the explicit type annotation on the binding (e.g. `region(L1, Space)`). Lᵢ is added to the lifetime environment with the current scope. The same identifier must not be used for a different allocation in an overlapping or composable scope.

**Reference Allocation Rule:**
```
Γ; L, Lᵢ:scope_r; ScopDep ⊢ alloc_ref(r, v) : proc[mem(Space)] ref(Lᵢ, Space, T); L, Lᵢ:scope_r; ScopDep, ref(Lᵢ, Space, T):scope_current
```
When a reference is allocated in region `Lᵢ`, the reference is added to the scope dependency set. The region `Lᵢ` must exist in the lifetime environment.

**Reference Usage Rule:**
```
Γ; L, Lᵢ:scope_r; ScopDep, ref(Lᵢ, Space, T):scope_ref ⊢ read_ref(ref) : proc[mem(Space)] T; L, Lᵢ:scope_r; ScopDep, ref(Lᵢ, Space, T):scope_ref
```
A reference can only be used if:
1. The region `Lᵢ` exists in the lifetime environment
2. The reference exists in the scope dependency set
3. The current scope is within the region's scope: `scope_current ≤ scope_r`
4. The current scope is within the reference's creation scope: `scope_current ≤ scope_ref`

**Scope Exit Rule:**
```
Γ; L, Lᵢ:scope_r; ScopDep, ref(Lᵢ, Space, T):scope_ref ⊢ end_scope : unit; L'; ScopDep'
```
When exiting a scope:
1. All regions allocated in the current scope are removed, *except* those that are returned (escape to the caller): `L' = L \ {Lᵢ | scope_r = scope_current and Lᵢ ∉ returned_regions}`. Returned regions have their scope extended to the caller.
2. All references allocated in the current scope are removed: `ScopDep' = ScopDep \ {ref(Lᵢ, Space, T) | scope_ref = scope_current}`
3. Safety check: No references to deallocated regions remain: `∀ ref(Lᵢ, Space, T) ∈ ScopDep'. Lᵢ ∈ L'`

A region is considered *returned* when the scope's return value has type `region(Lᵢ, Space)` or contains such a type (e.g., in a tuple or record).

**Region Isolation Enforcement:** The type checker verifies L matching at creation (`alloc_ref`, `alloc_buf`) and at use (`read_ref`, `write_ref`, `buf_load`, `buf_store`). A `ref(L1, ...)` cannot be used with a `region(L2, ...)` when L1 ≠ L2.

**Cross-Function Analysis:**

**Function Parameter Lifetime Extension:**
```
fn f(L1: lifetime, r: region(L1, Space)) -> T proc[mem(Space)]
```
When a region is passed as a function parameter, its lifetime extends to at least the function's return scope.

**Function Return Lifetime Constraint:**
```
fn f(...) -> ref(Lᵢ, Space, T) proc[mem(Space)]
```
When a function returns a reference, the region `Lᵢ` must outlive the function call:
```
scope_return ≤ scope_r
```

**Region Return Lifetime Extension:**
```
fn f(...) -> region(Lᵢ, Space) proc[mem(Space)]
```
When a function or sequence returns a region reference, the region is *not* deallocated at scope exit. Its lifetime extends to the caller's scope. The region remains allocated as long as the returned value is in use.

**Function Call Lifetime Propagation:**
```
Γ; L; ScopDep ⊢ f(args) : T proc[E]; L'; ScopDep'
```
Function calls propagate lifetime constraints:
- Regions passed as arguments extend their lifetimes to the call site
- References returned from functions require their regions to outlive the call
- Regions returned from functions or sequences extend their lifetimes to the caller (they are not deallocated at scope exit)

**Analysis Algorithm:**

The lifetime analysis algorithm processes expressions and statements to compute updated lifetime environments `L'` and scope dependency sets `ScopDep'`:

**Algorithm: Compute Lifetime Environments**

```pseudocode
function analyze_lifetime(expr, Γ, L, ScopDep):
    // Initialize result environments
    L' = L
    ScopDep' = ScopDep
    
    case expr of:
        // Region allocation: Lᵢ from explicit type annotation on binding (no implicit)
        alloc_region(Space):
            Lᵢ = region_id_from_binding_type()  // From binding's type annotation, e.g. region(L1, Space)
            scope_current = current_scope()
            L' = L ∪ {Lᵢ:scope_current}
            ScopDep' = ScopDep
            return (region(Lᵢ, Space), L', ScopDep')
        
        // Reference allocation: add reference to ScopDep, verify region exists
        alloc_ref(r, v):
            // Analyze region parameter
            (τ_r, L_r, ScopDep_r) = analyze_lifetime(r, Γ, L, ScopDep)
            // Verify r is a region type
            if τ_r != region(Lᵢ, Space):
                error("Expected region type")
            // Verify region exists in lifetime environment
            if Lᵢ ∉ L_r:
                error("Region Lᵢ not in scope")
            // Analyze value
            (τ_v, L_v, ScopDep_v) = analyze_lifetime(v, Γ, L_r, ScopDep_r)
            // Add reference to scope dependency set
            scope_current = current_scope()
            ScopDep' = ScopDep_v ∪ {ref(Lᵢ, Space, τ_v):scope_current}
            L' = L_v
            return (ref(Lᵢ, Space, τ_v), L', ScopDep')
        
        // Reference read: verify reference and region exist
        read_ref(ref_expr):
            // Analyze reference expression
            (τ_ref, L_ref, ScopDep_ref) = analyze_lifetime(ref_expr, Γ, L, ScopDep)
            // Verify ref_expr is a reference type
            if τ_ref != ref(Lᵢ, Space, T):
                error("Expected reference type")
            // Verify region exists
            if Lᵢ ∉ L_ref:
                error("Region Lᵢ not in scope")
            // Verify reference exists in scope dependency set
            if ref(Lᵢ, Space, T) ∉ ScopDep_ref:
                error("Reference not in scope dependency set")
            // Verify scope constraints
            scope_current = current_scope()
            scope_r = L_ref[Lᵢ]
            scope_ref = ScopDep_ref[ref(Lᵢ, Space, T)]
            if scope_current > scope_r:
                error("Reference used after region deallocation")
            if scope_current > scope_ref:
                error("Reference used after creation scope")
            // Reference read doesn't modify environments
            return (T, L_ref, ScopDep_ref)
        
        // Reference write: verify reference and region exist
        write_ref(ref_expr, value):
            // Analyze reference (same as read_ref)
            (τ_ref, L_ref, ScopDep_ref) = analyze_lifetime(ref_expr, Γ, L, ScopDep)
            if τ_ref != ref(Lᵢ, Space, T):
                error("Expected reference type")
            if Lᵢ ∉ L_ref or ref(Lᵢ, Space, T) ∉ ScopDep_ref:
                error("Reference or region not in scope")
            // Verify scope constraints (same as read_ref)
            scope_current = current_scope()
            scope_r = L_ref[Lᵢ]
            scope_ref = ScopDep_ref[ref(Lᵢ, Space, T)]
            if scope_current > scope_r or scope_current > scope_ref:
                error("Reference used after deallocation")
            // Analyze value
            (τ_v, L_v, ScopDep_v) = analyze_lifetime(value, Γ, L_ref, ScopDep_ref)
            // Verify value type matches reference type
            if τ_v != T:
                error("Type mismatch in write_ref")
            return (atom, L_v, ScopDep_v)
        
        // Function call: propagate lifetime constraints
        function_call(f, args):
            // Analyze function type
            τ_f = lookup_function_type(f, Γ)
            // Analyze arguments and collect lifetime constraints
            L_args = L
            ScopDep_args = ScopDep
            for each arg in args:
                (τ_arg, L_arg, ScopDep_arg) = analyze_lifetime(arg, Γ, L_args, ScopDep_args)
                L_args = L_arg
                ScopDep_args = ScopDep_arg
            // Function call doesn't extend lifetimes (regions passed as args extend via parameter rules)
            return (return_type(τ_f), L_args, ScopDep_args)
        
        // Scope exit: remove scoped regions and references (except returned regions)
        end_scope(scope_id):
            scope_current = scope_id
            // Remove regions allocated in this scope; do NOT remove regions that are returned
            // (returned regions extend to caller scope — see Region Return Lifetime Extension)
            L' = {Lᵢ:scope_r | Lᵢ:scope_r ∈ L and (scope_r != scope_current or Lᵢ ∈ returned_regions)}
            // returned_regions = lifetime IDs in the scope's return value type
            // Remove references allocated in this scope
            ScopDep' = {ref(Lᵢ, Space, T):scope_ref | ref(Lᵢ, Space, T):scope_ref ∈ ScopDep and scope_ref != scope_current}
            // Safety check: verify no references to deallocated regions
            for each ref(Lᵢ, Space, T) in ScopDep':
                if Lᵢ ∉ L':
                    error("Reference to deallocated region")
            return (atom, L', ScopDep')
        
        // Sequence expression: sequential composition
        sequence_expr(stmts):
            L_current = L
            ScopDep_current = ScopDep
            for each stmt in stmts:
                (τ_stmt, L_stmt, ScopDep_stmt) = analyze_lifetime(stmt, Γ, L_current, ScopDep_current)
                L_current = L_stmt
                ScopDep_current = ScopDep_stmt
            return (return_type(last_stmt), L_current, ScopDep_current)
        
        // Other expressions: no lifetime effects
        default:
            return (type_of(expr), L, ScopDep)
    end case
end function
```

**Detailed Algorithm Steps:**

1. **Region Creation Points**: Identify all `alloc_region()` calls and their lexical scopes
   - For each `alloc_region(Space)` at scope `s`, add `Lᵢ:s` to `L`
   - Algorithm: `L' = L ∪ {Lᵢ:current_scope()}`

2. **Reference Dependencies**: Track all `alloc_ref()` calls and their region parameters
   - For each `alloc_ref(r, v)` at scope `s`, verify `r` exists in `L` and add `ref(Lᵢ, Space, T):s` to `ScopDep`
   - Algorithm: Verify `Lᵢ ∈ L`, then `ScopDep' = ScopDep ∪ {ref(Lᵢ, Space, T):current_scope()}`

3. **Lifetime Bounds**: Compute the minimum lifetime for each region based on reference usage
   - For each reference `ref(Lᵢ, Space, T)` in `ScopDep`, ensure `scope_ref ≤ scope_r` where `Lᵢ:scope_r ∈ L`
   - Algorithm: At each reference use, check `current_scope() ≤ L[Lᵢ]` and `current_scope() ≤ ScopDep[ref(Lᵢ, Space, T)]`

4. **Safety Verification**: Ensure no references are used after region deallocation
   - At each scope exit, verify: `∀ ref(Lᵢ, Space, T) ∈ ScopDep'. Lᵢ ∈ L'`
   - At each reference use, verify: `scope_current ≤ scope_r` and `scope_current ≤ scope_ref`
   - Algorithm: Check constraints before allowing reference operations

**Environment Update Rules:**

The algorithm computes `L'` and `ScopDep'` as follows:

- **L' (Updated Lifetime Environment)**:
  - **Region Allocation**: `L' = L ∪ {Lᵢ:current_scope()}`
  - **Scope Exit**: `L' = {Lᵢ:scope_r | Lᵢ:scope_r ∈ L and scope_r != exited_scope}` for regions not returned; returned regions extend to caller scope and are not removed
  - **Other Operations**: `L' = L` (no change)

- **ScopDep' (Updated Scope Dependency Set)**:
  - **Reference Allocation**: `ScopDep' = ScopDep ∪ {ref(Lᵢ, Space, T):current_scope()}`
  - **Scope Exit**: `ScopDep' = {ref(Lᵢ, Space, T):scope_ref | ref(Lᵢ, Space, T):scope_ref ∈ ScopDep and scope_ref != exited_scope}`
  - **Reference Use**: `ScopDep' = ScopDep` (no change, but verify constraints)
  - **Other Operations**: `ScopDep' = ScopDep` (no change)

**Example (region not returned):**
```silica
fn example() -> int64 {
    sequence proc[mem(normal)]
        L1: lifetime <- fresh_lifetime();
        r: region(L1, normal) <- alloc_region(normal);  // L = {L1:scope_seq}
        ref1: ref(L1, normal, int64) <- alloc_ref(r, 42);  // ScopDep = {ref1:scope_seq}
        // ref1 is valid here: scope_current = scope_seq, scope_r = scope_seq, scope_ref = scope_seq
        value: int64 <- read_ref(ref1);  // ✓ Valid: scope_seq ≤ scope_seq
        // Region r and ref1 are deallocated at end of scope (r not returned)
    produces pure value end  // L' = ∅, ScopDep' = ∅, safety check: ✓ No references remain
    // ERROR: Cannot use ref1 here - region r is deallocated
    // read_ref(ref1) would fail: L1 ∉ L'
}
```

**Example (region returned — lifetime extends):**
```silica
fn alloc_and_return() -> region(L1, normal) {
    sequence proc[mem(normal)]
        L1: lifetime <- fresh_lifetime();
        r: region(L1, normal) <- alloc_region(normal);
    produces
        pure r   // r is returned: region is NOT deallocated, lifetime extends to caller
    end
}
```

**Example (multiple regions — fresh_lifetime for distinct identifiers):**
```silica
// Correct: use fresh_lifetime() for each region when composing
sequence proc[mem(normal)]
    L1: lifetime <- fresh_lifetime();
    L2: lifetime <- fresh_lifetime();
    x: region(L1, normal) <- alloc_region(normal);
    y: region(L2, normal) <- alloc_region(normal);
    // x and y have distinct types region(L1, normal) and region(L2, normal)
produces pure () end

// Error: using same L for both would cause confusion
// L1: lifetime <- fresh_lifetime();
// x: region(L1, normal) <- alloc_region(normal);
// y: region(L1, normal) <- alloc_region(normal);  // ERROR: duplicate L1 for different regions
```

**Recursive Data Structures:**

For recursive data structures containing references, lifetime analysis tracks references through the structure:

```
// Singly linked list via recursive tuple and ref? (§4.2.2): a cell is
// ref(R, normal, (int64, ref?(R, normal, rec))) with rec = (int64, ref?(R, normal, rec)) (the innermost enclosing tuple).
// End of list uses :none in the ref? slot instead of Some(next).
```

When analyzing recursive structures:
- References within the structure must satisfy: `scope_ref ≤ scope_r`
- The structure's lifetime is bounded by the minimum lifetime of all contained references

**Cross-Function Analysis:**
The compiler analyzes region lifetimes across function boundaries:
- Function parameters containing regions extend the region lifetime
- Return values containing references must ensure the region outlives the return
- Return values containing regions extend the region lifetime to the caller (regions are not deallocated when returned)
- Function calls propagate region lifetime constraints

<a id="spec-region-handles-actor-spawn"></a>

**E2100.** A function whose return type holds a `ref` or `buf` of a lifetime returns the region of that lifetime as well; otherwise the reference outlives its region: `reference outlives region: return type contains ref/buf for lifetime 'L' but region is not returned`. The same number is used for external-danger data in a produced value (§26.3.7).

#### 12.1.5 Region Handles and Actor Spawn

When a region handle is passed to an actor via `spawn(initial_state, behavior_fn)`, the region handle moves from spawn to the actor's initial state. The spawner passes ownership of the region to the actor.

**Region Move Semantics:** When `spawn` is invoked with an `initial_state` that contains a region handle:

1. **Handle is moved**: Ownership of the handle transfers from the spawner to the actor via the `initial_state`.
2. **Region content is moved**: The region and all its allocated cells and values move to the actor.
3. **Actor receives the region**: The actor's `initial_state` contains the handle to the moved region.
4. **Spawner releases ownership**: The spawner no longer owns or can access the region after the `spawn` call.

Once spawned, the actor exclusively owns the region. The spawner cannot access the region after spawn, and the region remains under the actor's control for the lifetime of the actor.

**Semantics:**
- **Ownership Transfer**: Complete ownership transfer from spawner to actor.
- **No Sharing**: Only the actor has access to the region; the spawner cannot read or modify it.
- **Use case**: Use when an actor should have exclusive access to data for its entire lifetime.

See §15.1.1 (Actor Creation) for the `spawn` function signature.

<a id="spec-region-handles-actor-messages"></a>

#### 12.1.6 Region Handles in Actor Messages

When the **message** operand to `call()` or `cast()` (Chapter 16) **contains** a region handle or other **move-only** values tied to a region’s ownership—`region(R, Space)`, `ref(...)`, and any composite message payload that embeds them under the usual linearity rules—the same **move** discipline applies as for ordinary function arguments (§4.4.2). Ownership **transfers from the actor that issued the `call` or `cast` to the receiving actor** when the message is **submitted** for delivery: that actor’s bindings that were moved **must not** be used afterward; misuse is a **compile-time error**.

**A buffer is not a message part.** A `buf(...)` value is created, used and deleted inside a dangerous actor, and may be that actor’s state, but it never crosses an actor message boundary: it cannot appear in a message, in a reply, or in a spawn’s initial state, at any depth. Only a copied non-buffer value leaves a dangerous actor. A dangerous actor’s buffer stays in that actor.

**`call()` and replies:** If the behavior returns `(:reply, reply_value, new_state)` and `reply_value` carries region-owned data back to the caller, ownership of that payload **returns** to the **caller** by the same move/return rules as a function result—the reply path is not a second, hidden copy.

**No cross-actor sharing:** A region is **owned by at most one actor at a time**; actor communication transfers ownership by **message moves**, not by shared mutable heaps. The one named exception is the atomic region `region(L, atomic)`: application-lifetime and copyable, it holds only word-scalar atomic cells and may be shared by actors on every target (§17.2.4). See also §15.1.2.2 (actor stack architecture).

### 12.2 Reference Semantics

#### 12.2.1 Reference Creation
References are allocated within regions:

```
alloc_ref(r, initial_value) -> ref(R, Space, T) proc[mem(Space)]
```

#### 12.2.2 Reference Operations
References support reading and writing:

```
read_ref(reference) -> T proc[mem(Space)]
write_ref(reference, value) -> atom proc[mem(Space)]
```

#### 12.2.3 Reference Identity
References are identity-based:

```
r1: ref(R, normal, int) <- alloc_ref(r, 42)
r2: ref(R, normal, int) <- alloc_ref(r, 42)
r1 ≠ r2    // different references, even with same value
```

#### 12.2.4 Regions, References and Buffers Are Not Compared

`==`, `!=`, `<`, `<=`, `>` and `>=` are not defined on `region`, `ref`, `ref?`, `buf`, `buf_view` or `device_window` values. These values name memory; they have no equality or ordering in the language, and two references are not compared for identity even though they are identity-based (§12.2.3). The compiler rejects the comparison with **E2318**: `comparison operator == is not defined on region(L, normal): region, ref, ref?, buf and device_window values have no equality or ordering`.

To test an optional reference, match it against `:none` with a `case`. To compare the contents of two buffers, use `con_time_buf_eq` (§22.3.5) or read the elements.

```
r: ref?(L, normal, (int64, rec)) <- ...;
case r of {
    :none -> 0;
    node: ref(L, normal, (int64, rec)) -> 1
}
```

### 12.3 Buffer Semantics

#### 12.3.1 Buffer Types
Buffers represent contiguous memory arrays:

```
buf(R, Space, T, N)    // buffer of N elements of type T
```

`N` is accepted as either a non-negative integer literal or a simple runtime identifier bound to an `int64` value in the current context. `alloc_buf(region, n)` allocates using the runtime `n` operand; the buffer type records the same size parameter for type checking and bounds-checking metadata.

Element sizes in a buffer, in bytes: `int8`, `uint8` 1; `int16`, `uint16`, `float16` 2; `int32`, `uint32`, `float32` 4; `int64`, `uint64`, `float64`, `boolean` and `atom` 8. The same size is used for allocation, indexing and the bounds check.

A **buffer view**, `buf_view(R, Space, T, N)`, is a window of `N` consecutive elements of a buffer or of another view. It is defined with its operations in §22.3.8.

#### 12.3.2 Buffer Operations
Buffers support indexed access:

```
read_buf(buffer, index) -> T proc[mem(Space)]
write_buf(buffer, index, value) -> atom proc[mem(Space)]
```

The byte-order forms `read_buf_le16`, `read_buf_be32`, `write_buf_le64` and their siblings, which read and write a whole 2, 4 or 8 byte word in a `uint8` buffer, are defined in §22.3.6.

The bulk operations `copy_buf`, `fill_buf` and `xor_buf`, which act on whole buffers, are defined in §22.3.7.

A window of a buffer is read and written with the `*_view` forms of these operations (`read_view`, `write_view` and the byte-order forms), made with `view_buf` and `view_view`: §22.3.8.

**Errors.** `read_buf` and `write_buf` take `(buffer, index)` and `(buffer, index, value)`: another argument count is **E2005**, a value or result of the wrong element type is **E2003**, and an argument that is not a `buf(R, Space, T, N)` is **E2010**.

The allocation builtins `alloc_buf(r, n)` and `alloc_buf_checked(r, n)` take a region and a count. The region-less forms `alloc_buf(n)` and `alloc_buf_checked(n)` make a bare buffer and are allowed only where a foreign function takes the buffer (E2323, §22.3.8). `alloc_buf_checked` is defined in §12.3.3.

#### 12.3.3 Bounds Checking
Buffer access is bounds-checked. The compiler emits bounds checks before every `buf_load` and `buf_store`:

- **MTE (Memory Tagging Extensions)**: When MTE hardware is available (see §21.3), the implementation may use hardware-assisted bounds checking.
- **Software fallback**: When MTE is not available, the compiler emits a comparison and conditional branch before each load/store: compare index against buffer size N (from `buf(L, Space, T, N)`). **Out-of-bounds outcome (Lee, 2026-10-23):** inside an actor an out-of-bounds index, an invalid buffer size (`alloc_buf` with a negative count or an overflowing byte size) and a list-index failure terminate the actor with `failure_reason` `(:explicit, :buf_bounds)`, `(:explicit, :buf_invalid)` and `(:explicit, :list_index)`; the supervisor handles the exit as for any other failure (§15.4.11), and the access is never performed. Only in `main`, which is not an actor, do they remain a runtime abort (status 71, §15.4.6). A literal `alloc_buf` count that differs from the literal N of its `buf` type is the compile-time error E2313, and a literal index outside 0..N-1 for a literal N is E2314; the run-time check stays for every index. The count of an allocation bound to a literal-length type has its own rule, below.

```
buf: buf(L1, normal, int, 10) <- alloc_buf(r, 10)  // buffer of size 10
dynamic: buf(L1, normal, int64, capacity) <- alloc_buf(r, capacity)
x: int <- read_buf(buf, 5)           // ✓ valid index
y: int <- read_buf(buf, 15)          // ✗ E2314 (literal index outside 0..9); with a run-time index, the actor ends with (:explicit, :buf_bounds)
```

**What a literal length proves.** A buffer type `buf(L, Space, T, N)` with a literal `N` says the buffer has `N` elements. Where the buffer is allocated, the compiler holds the count to that claim:

- A literal count equal to `N` is accepted and nothing is checked.
- A literal count that differs from `N` is E2313 (`buffer length mismatch: alloc_buf allocates 32 elements for a buffer of length 64`), reported at the count. `alloc_buf_checked` is reported under its own name.
- A count that is not a literal (a name, an expression or a call) is E2327 with `alloc_buf` and with `alloc_buf_retained`: `buffer length not checked: alloc_buf is given a count that is not a literal for a buffer of length 64; use alloc_buf_checked, or write the count's name as the length in the buffer type`. For `alloc_buf_retained` the message ends `alloc_buf_retained has no checked form; write the count's name as the length in the buffer type`. It is reported at the count.

`alloc_buf_checked(r, n)` allocates like `alloc_buf(r, n)` (and `alloc_buf_checked(n)` like `alloc_buf(n)`, a bare buffer under the E2323 rule of §22.3.8) and has the same effect `mem(Space)`. Bound to `buf(L, Space, T, N)` with a literal `N` and a count that is not a literal, it compares `n` with `N` once, **before** it allocates. A count that differs allocates nothing and clears nothing, so a huge count ends in this failure and not in an allocation failure. The failure is the one of an out-of-bounds index: inside an actor the actor ends with `(:explicit, :buf_bounds)` (failure report `reason_tag` 4) and in `main` the process aborts with status 71 (`[silica] abort: buffer index out of bounds`). When the count equals `N` the buffer is made and the buffer then has exactly `N` elements.

```
c: buf(L1, normal, uint8, 64) <- alloc_buf_checked(r, n)    // one check n == 64 before allocating
d: buf(L1, normal, uint8, 64) <- alloc_buf_checked(r, 64)   // equal literals: plain alloc_buf, no check
e: buf(L1, normal, uint8, 64) <- alloc_buf(r, n)            // ✗ E2327: use alloc_buf_checked
f: buf(L1, normal, uint8, n)  <- alloc_buf_checked(r, n)    // ✗ E2328: nothing to check; use alloc_buf
g: buf(L1, normal, uint8, 64) <- alloc_buf_checked(r, 32)   // ✗ E2313
```

`alloc_buf_checked` bound to a type whose length is a name is **E2328** (`buffer length check without a literal length: alloc_buf_checked is bound to a buffer whose length is n, so there is nothing to check; use alloc_buf`), reported at the count. `alloc_buf_checked` with a negative literal count is E2313; a negative literal count of `alloc_buf` and `alloc_buf_retained` is unchanged and ends as an invalid buffer size at run time (`(:explicit, :buf_invalid)`). All of these cite this section.

A length mismatch between two buffers (or views) that a built-in needs equal, when both lengths are literals, is **E2313** (§22.3.5, §22.3.7, §22.3.8). A call that passes a buffer for a parameter whose length is a named `int64` parameter holds the argument given for that name equal to the buffer's length: two differing literals, or a length argument that is neither a literal nor a name, are **E2313** at compile time, and any other difference is found by one check at the call and ends the actor with `(:explicit, :buf_bounds)` like an out-of-bounds index (abort 71 in `main`) (§4.4.4). A literal offset, index or count outside a buffer is **E2314** (§22.3.3, §22.3.6, §22.3.8); the run-time form ends the actor as above.

### 12.4 Memory Safety Guarantees

#### 12.4.1 Region Isolation
No cross-region references. The type checker enforces region isolation at two points:

1. **At creation**: When type-checking `alloc_ref(region_expr, value)` or `alloc_buf(region_expr, n)`, the region expression's lifetime L must match the result type's L.
2. **At use**: When type-checking `read_ref`, `write_ref`, `buf_load`, or `buf_store`, the ref/buf's L must be in the lifetime environment and must match the region it was allocated in.

```
L1: lifetime <- fresh_lifetime();
L2: lifetime <- fresh_lifetime();
r1: region(L1, normal) <- alloc_region(normal)
r2: region(L2, normal) <- alloc_region(normal)
ref1: ref(L1, normal, int) <- alloc_ref(r1, 42)

// Cannot create reference in r2 pointing to r1's memory
// Type system prevents: ref(L2, normal, ref(L1, normal, int))
// alloc_ref(r2, ref1) would fail: region has L2, ref has L1
```

#### 12.4.2 Lifetime Safety
References cannot outlive their regions:

```
sequence proc[mem(normal)]
    L1: lifetime <- fresh_lifetime();
    r: region(L1, normal) <- alloc_region(normal)
    ref: ref(L1, normal, int) <- alloc_ref(r, 42)
    // ref is valid here
produces pure () end
// r deallocated here
// ref is now invalid (use would be memory error)
```

#### 12.4.3 Type Safety
Memory operations preserve types:

```
ref_int: ref(L1, normal, int) <- alloc_ref(r, 42)
ref_str: ref(L1, normal, string) <- alloc_ref(r, "hello")

x: int <- read_ref(ref_int)    // x : int
y: string <- read_ref(ref_str)    // y : string
```

#### 12.4.4 Memory Is Zeroed on Claim and on Release
Memory is zeroed when it is claimed and again when it is released. This is a normative guarantee, and it is required for security.

**Zero on claim.** Every claim of memory reads as zero in every byte before the program can see it. This covers the allocating primitives (`alloc_buf`, `alloc_ref`, `alloc_rec` and the others), frame allocations, region memory, actor stacks and stack chunks, actor state areas, message buffers, and runtime-internal blocks.

**Zero on release.** Every release writes zero over the whole released memory before anything can use it again. This covers frame allocations at function return, region release, actor end, stack chunks that are returned or trimmed, state areas that are freed or vacated by evacuation and compaction, message buffers, runtime-internal frees, and the span a foreign function returns for a string result (FFI wrapper specification §11.1.1).

**Scope.** The guarantee holds on every target, hosted and bare metal (apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw, and STM32-L476RG_raw), and in every build. A program cannot turn it off. An implementation may not skip either zeroing, not even when it could prove that the memory is already zero or unchanged.

**Method.** The method is the implementation's choice. It may use word or paired stores, wide or vector stores, non-temporal stores, a cache-line zeroing instruction where the target has one, or any other means, and it may differ per target, per release kind and per size. Only the result is specified: every byte reads zero.

## 13. Operational Semantics

### 13.1 Evaluation Judgment

The evaluation judgment has the form:

```
ρ; σ; κ ⊢ e ⇓ v; σ'; κ'

Where:
- ρ is the environment (variable bindings)
- σ is the memory state (regions, references, buffers)
- κ is the capability context (active effects)
- e is the expression to evaluate
- v is the result value
- σ' is the updated memory state
- κ' is the updated capability context
```

### 13.2 Expression Evaluation Rules

#### 13.2.1 Literal Evaluation
```
ρ; σ; κ ⊢ n ⇓ n; σ; κ          (integer literal)
ρ; σ; κ ⊢ true ⇓ true; σ; κ     (boolean literal)
ρ; σ; κ ⊢ 'c' ⇓ 'c'; σ; κ       (character literal)
ρ; σ; κ ⊢ "s" ⇓ "s"; σ; κ       (string literal)
ρ; σ; κ ⊢ () ⇓ (); σ; κ         (unit literal)
```

#### 13.2.2 Variable Lookup
```
ρ(x) = v
─────────────────────────────
ρ; σ; κ ⊢ x ⇓ v; σ; κ
```

#### 13.2.3 Arithmetic Operations
```
ρ; σ; κ ⊢ e₁ ⇓ n₁; σ₁; κ₁
ρ; σ₁; κ₁ ⊢ e₂ ⇓ n₂; σ₂; κ₂
─────────────────────────────
ρ; σ; κ ⊢ e₁ + e₂ ⇓ n₁ + n₂; σ₂; κ₂
```

Similar rules for `-`, `*`, `/`, `%`.

#### 13.2.4 Function Application
```
ρ; σ; κ ⊢ f ⇓ <λx.e, ρ'>; σ₁; κ₁
ρ; σ₁; κ₁ ⊢ e_arg ⇓ v_arg; σ₂; κ₂
ρ'[x → v_arg]; σ₂; κ₂ ⊢ e ⇓ v_result; σ₃; κ₃
────────────────────────────────────────────────
ρ; σ; κ ⊢ f(e_arg) ⇓ v_result; σ₃; κ₃
```

#### 13.2.5 Process Creation
```
─────────────────────────────
ρ; σ; κ ⊢ proc { e } ⇓ <proc e ρ>; σ; κ
```

#### 13.2.6 Process Creation (Binding)
Binding creates a process value but does not execute it:

```
────────────────────────────────────────────
ρ; σ; κ ⊢ x: proc[ε] τ <- e_proc ⇓ <proc e_proc ρ>; σ; κ
```

#### 13.2.7 Process Execution (Spawn)
Processes are executed using the `spawn()` function:

```
ρ; σ; κ ⊢ e_proc ⇓ <proc e_body ρ_proc>; σ₁; κ₁
ρ_proc; σ₁; κ₁ ⊢ e_body ⇓ v_result; σ₂; κ₂
────────────────────────────────────────────
ρ; σ; κ ⊢ x: τ <- spawn(e_proc) ⇓ v_result; σ₂; κ₂
```

### 13.3 Memory Operation Semantics

#### 13.3.1 Region Allocation
```
κ contains mem(Space)
σ' = σ[r ↦ new_region(Space)]
─────────────────────────────
ρ; σ; κ ⊢ alloc_region(Space) ⇓ r; σ'; κ
```

The memory of `new_region(Space)` reads as zero in every byte, and releasing the region writes zero over all of its memory, as required by §12.4.4.

#### 13.3.2 Reference Allocation
```
κ contains mem(Space)
σ(region) = region_state
σ' = σ[region ↦ region_state[ref ↦ initial_value]]
─────────────────────────────
ρ; σ; κ ⊢ alloc_ref(region, initial_value) ⇓ ref; σ'; κ
```

#### 13.3.3 Reference Read
```
κ contains mem(Space)
σ(region)(ref) = value
─────────────────────────────
ρ; σ; κ ⊢ read_ref(ref) ⇓ value; σ; κ
```

#### 13.3.4 Reference Write
```
κ contains mem(Space)
region_state' = σ(region)[ref → new_value]
σ' = σ[region ↦ region_state']
─────────────────────────────
ρ; σ; κ ⊢ write_ref(ref, new_value) ⇓ (); σ'; κ
```

### 13.4 Control Flow Semantics

#### 13.4.1 Case Expression
```
ρ; σ; κ ⊢ e_scrut ⇓ v; σ₁; κ₁
pattern_match(v, p₁) = bindings₁
ρ₁ = ρ ∪ bindings₁
ρ₁; σ₁; κ₁ ⊢ e₁ ⇓ v_result; σ₂; κ₂
─────────────────────────────────
ρ; σ; κ ⊢ case e_scrut of { p₁ -> e₁; ... } ⇓ v_result; σ₂; κ₂
```

### 13.5 Sequence Expression Semantics

The `sequence ... produces pure ... end` expression creates a process value through monadic binding:

```
sequence [proc[ε]]
    x <- e1    // creates process e1, binds result to x
    y <- e2    // creates process e2, binds result to y
produces
    pure result    // value the block returns (must be effect-free)
end
```

This creates a process value that must be executed using `spawn()` to actually run the computations.

**Note**: The `produces pure` line declares the block's return value. The expression after `pure` must be effect-free; all effects must appear in the steps above `produces`.

## 14. Safety Properties

### 14.1 Memory Safety

#### 14.1.1 No Null Pointers
All references are guaranteed to be valid:

- References are created by explicit allocation
- No implicit null values
- Type system prevents uninitialized references

#### 14.1.2 No Dangling Pointers
Reference lifetimes are bounded by region lifetimes:

```
{
    r: region(R, normal) <- alloc_region(normal)
    ref: ref(R, normal, int) <- alloc_ref(r, 42)
    // ref is valid here
}
// r and ref are deallocated together (when r is not returned)
```

When a region reference is returned, the region is *not* deallocated at scope exit; its lifetime extends to the caller.

#### 14.1.3 No Use-After-Free
Attempting to use a reference after its region is deallocated is a type error:

```
fn bad_lifetime() {
    r: region(R, normal) <- alloc_region(normal)
    ref: ref(R, normal, int) <- alloc_ref(r, 42)
    return ref    // ERROR: ref would outlive region r
}
```

### 14.2 Type Safety

#### 14.2.1 Type Preservation
Well-typed programs don't go wrong:

```
If ⊢ program : τ then either:
- program evaluates to value of type τ, or
- program encounters runtime effect violation
```

#### 14.2.2 Effect Safety
Effect violations are caught at runtime:

```
proc[] int = alloc_ref(r, 42)    // Type checks!
// But fails at runtime: missing mem(normal) capability
```

#### 14.2.3 Pattern Match Exhaustiveness
Case expressions must cover all possible values:

```
// opt : Some(int64) | None
case opt of {
    Some(x: int64) -> x
    // Missing None case: compilation error
}
```

### 14.3 Concurrency Safety

#### 14.3.1 Actor Isolation
Actors have isolated state and communication:

- No shared mutable state between actors
- All communication through message passing
- Actor failures don't corrupt other actors

#### 14.3.2 Message Ordering
Messages maintain happens-before relationships:

```
cast(actor1, msg1)
cast(actor1, msg2)
// actor1 receives msg1 before msg2
```

#### 14.3.3 Atomicity Guarantees
Atomic operations provide strong guarantees:

```
atomic_compare_exchange(ref, expected, new, :acq_rel)
// Either succeeds completely or fails completely
// No partial updates visible to other threads
```

### 14.4 Runtime Safety

#### 14.4.1 Bounds Checking
Array/buffer access is bounds-checked:

```
buf: buf(R, normal, int, 10) <- alloc_buf(r, 10)
x: int <- read_buf(buf, 15)    // E2314 for a literal index; a run-time index out of bounds ends the actor with (:explicit, :buf_bounds) (abort 71 in main)
```

#### 14.4.2 Division by Zero
Integer division checks for zero divisor:

```
x / 0    // Runtime error: division by zero
```

#### 14.4.3 Case Clause Failure
A `case` expression with no matching clause is a runtime error:

```
case x of {
    1 -> "one"
}    // Runtime error when x is not 1
```

When this occurs in an actor behavior, the actor terminates abnormally, pending `call()` wrappers receive the actor death result, and the actor's supervisor is notified before teardown completes. When this occurs in top-level or other non-actor code, the runtime prints `case_clause` and exits the application with a nonzero status.

#### 14.4.4 Effect Violations
Missing capabilities cause runtime errors:

```
// Without mem(normal) capability:
alloc_ref(r, 42)    // Runtime error: capability violation
```

## 15. Actor Model Semantics

**Intrinsic Functions**: Actors, supervisors, and their related functions defined in this specification (`spawn()`, `spawn_dangerous()`, `spawn_device()`, `spawn_device_registered()`, `spawn_registered()`, `spawn_registered_supervisor()`, `call()`, `call_supervisor()`, `cast()`, `cast_device()`, `cast_device_registered()`, `self()`, `recv()`, etc.) are intrinsic to the Silica compiler. They are implemented directly in the compiler and runtime, similar to how basic arithmetic operators (`+`, `-`, `*`, `/`) are implemented. These functions are not defined in user code or standard libraries but are built-in language primitives.

### 15.1 Actor Lifecycle

#### 15.1.1 Actor Creation
Actors are created with initial state and behavior function:

```
spawn(initial_state, behavior_fn, stack_policy, state_policy [, core_id]) -> actor_ref
spawn_dangerous(initial_state, behavior_fn, stack_policy, state_policy [, core_id]) -> dangerous_actor_ref proc[concurrency]
spawn_device(initial_state, behavior_fn, stack_policy, state_policy [, core_id]) -> device_actor_ref proc[concurrency]
spawn_device_registered(initial_state, behavior_fn, name: atom, stack_policy, state_policy [, core_id]) -> device_actor_ref proc[concurrency]
spawn_registered(initial_state, behavior_fn, name: atom, stack_policy, state_policy [, core_id]) -> actor_ref proc[concurrency]
spawn_registered_supervisor(supervisor_impl_type, initial_state, name: atom, stack_policy, state_policy [, core_id]) -> supervisor_ref proc[concurrency]
stop_self(reason: :normal | (:explicit, atom)) -> :ok  proc[concurrency]
fail_self(reason: atom) -> !  proc[concurrency]
link(target: actor_ref) -> :ok  proc[concurrency]
monitor(target: actor_ref) -> monitor_ref  proc[concurrency]
demonitor(ref: monitor_ref) -> :ok  proc[concurrency]
set_actor_watch_limit(target: actor_ref, limit: int64) -> :ok  proc[concurrency]
```

`spawn` creates an ordinary anonymous actor. Its behavior function must not contain `external_danger` sequences or call `dangerous_*` module functions; use `spawn_dangerous` for FFI worker actors (see [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) §4). It must not contain `register_rwr` sequences or poke prims; use `spawn_device` for device worker actors (see [silica_device_actor_specification.md](silica_device_actor_specification.md)).

`spawn_dangerous` creates an FFI worker actor whose behavior executes outbound foreign calls inside `sequence proc[external_danger] ... produces pure ... end`. It returns `dangerous_actor_ref`, requires `concurrency` at the call site, and must **not** be used from a sequence block that declares `external_danger`. Installing a worker with `spawn_dangerous` does not execute foreign calls; the worker executes them when it receives casts. Its behavior must not contain `register_rwr` or poke prims.

`spawn_device` creates a device worker actor whose behavior calls `map_device`, `peek`, and `poke` inside `sequence proc[register_rwr] ... produces pure ... end`. It returns `device_actor_ref`, requires `concurrency` at the call site, and must **not** be used from a sequence block that declares `register_rwr`. Installing a worker with `spawn_device` does not execute MMIO; the worker executes poke when it receives casts. Its behavior must not contain `external_danger` or call `dangerous_*` functions. `spawn_device_registered` is the same install, registered under an atom in the **device** registry; clients look it up with `cast_device_registered`, not `cast_registered`. Full rules: [silica_device_actor_specification.md](silica_device_actor_specification.md).

`spawn_registered` creates an ordinary actor and registers it under an atom name; it does not create a supervisor and does not imply a supervision link. `spawn_registered_supervisor` creates a runtime-managed supervisor, registers it under an atom name, calls the required `Supervisor.init/1` implementation for the named supervisor implementation type, and returns a `supervisor_ref`; see **§15.4.8** and **§15.4.13**. `link`, `unlink`, `monitor`, and `demonitor` operate on already-running ordinary actors; see **§15.4.8.5–§15.4.8.7**. `stop_self` and `fail_self` end the calling actor; see **§15.1.2.3**.

When `initial_state` contains a region handle, the handle is moved from `spawn` to the actor. The actor receives exclusive ownership of the region.

**Optional core id:** When present, it is the last argument (after the stack policy and the state policy) and must be a **`uint64`** logical core id or **`core_id(n)`** with **`n: uint64`**. It must not be a list of cores, `performance_cores`, or `efficiency_cores`. The actor is **pinned** to that core, or, without a core id, to the core the runtime assigns at spawn, until the program moves it or the actor terminates (see **Actor Pinning Policy**, §15.1.2).

The `spawn()` function is the execution point for actor creation. It returns an `actor_ref` handle that can be used with `call()`, `cast()`, and control operations like `pin_actor_to_core()`. The actor begins executing immediately when `spawn()` is called.

**Handler Function Reuse**: The same behavior function can be passed to multiple `spawn()` calls, creating multiple independent actor instances with the same handler logic.

**Handler Function Parameterization**: Behavior functions **cannot** be parameterized differently per actor. Each call to `spawn()` uses the function as-is. If different behavior is needed, define separate handler functions or use different initial state to drive conditional logic within the handler.

**Behavior Function Return Type:** The behavior function must return **exactly one of**:
- `(:reply, Reply, State)` — for **call-only** behaviors that handle synchronous requests
- `(:no_reply, State)` — for **cast-only** behaviors that handle asynchronous notifications

The behavior function **must never** return a union of both forms. Each behavior handles exactly one calling convention.

The effects required by the behavior function are declared on sequence blocks inside it.

The `initial_state` parameter must implement the `ActorState` trait (for named types only). The `actor_ref` return type is a primitive type (like `int` or `boolean`), not parameterized by message type. However, the compiler tracks the **calling convention** of each `actor_ref` based on the behavior's return type.

**Calling Convention Tracking:** The compiler infers and tracks whether an `actor_ref` is **call-only** (behavior returns `(:reply, ...)`) or **cast-only** (behavior returns `(:no_reply, ...)`). This information is used for compile-time type checking of `call()` and `cast()` operations.

**State Type Constraints:** The initial state must be a type that implements `ActorState`; §16.3.1 says which types do. Within such a type, the state may be built from:
- Primitive types: `int64`, `boolean`, `string`, etc.
- Composite types: tuples, records, unions
- Region handles: `region(R, normal)`, `region(R, atomic)`, etc.
- Arbitrarily large structures

**State Semantics:** When a message is processed:
- The state is **moved** to the behavior function (not copied)
- The behavior returns a new state via the tagged tuple
- The new state becomes the actor's state for the next message
- This preserves region ownership and avoids unnecessary copying

**Supervisor Registration:** Actors supervised by a runtime-managed supervisor have an owning `supervisor_ref` recorded in runtime metadata; that supervisor is notified when the actor terminates (see §15.1.3).

Errors for the spawn built-ins are in §15.1.1.3 (E2091, E2007, E2005, E2003, E2010); the rules for a pinned FFI actor are in §26.3.8 (E4036, E4038) and the state-release proof in §15.1.1.2 (E4037, E4039).

#### 15.1.1.1 Handler Functions and Module System

**Actor Definition**: Each actor is defined by a **handler function** in a module. Handler functions are ordinary Silica functions with the signature:

```
fn handler_name(msg: MessageType, state: StateType) -> (:reply, Reply, State) | (:no_reply, State)
```

**No Special Syntax**: There is no special actor definition syntax (no `actor`, `handler`, or `impl Actor` keyword). Actors are created by passing ordinary functions to `spawn()`.

**Module Definition**: Handler functions are defined in modules just like any other function:

```silica
// module my_actors.silica
// (int64 impl entries are declared in actormessage.silica and actorstate.silica)

// This is a handler function - nothing special about its definition
fn counter_handler(msg: int64, state: int64) -> (:reply, int64, int64) {
    new_state: int64 <- state + msg;
    (:reply, new_state, new_state)
}

fn log_handler(msg: string, state: int64) -> (:no_reply, int64) {
    sequence proc[device_io, concurrency]
        println(msg);
    produces pure (:no_reply, state + 1) end
}
```

**Export and Import**: Handler functions can be exported and imported like any other function:

```silica
export counter_handler/2;
export log_handler/2;
```

```silica
use my_actors;

fn main() -> atom {
    sequence proc[concurrency]
        counter: actor_ref <- spawn(0, my_actors@counter_handler, stack_policy(0, :keep_last_message));
        logger: actor_ref <- spawn(0, my_actors@log_handler, stack_policy(0, :keep_last_message));
    produces pure :ok end
}
```

**Function Identity**: A handler function is just a function. It has no special runtime behavior or metadata. The only thing that makes it an "actor handler" is that it's passed to `spawn()`. The same function can be:
- Passed to `spawn()` to create an actor
- Called directly as a regular function (not recommended, but syntactically valid)
- Exported, imported, passed as arguments, etc.

**No Actor Type**: There is no `ActorHandler` type or similar. The type system treats handler functions as regular functions with specific signatures.

**Region handles in initial state:** When `initial_state` contains a region handle, the handle is moved from `spawn` to the actor (see §4.4.2, §12.1.5). The region and all its contents are moved; the actor receives exclusive ownership. The spawner releases all access to the region after the spawn call.

**Important**: `spawn()` creates and immediately starts executing the actor. The returned `actor_ref` is a handle to the running actor that can be used for message passing and control operations.

#### 15.1.1.2 State Release Proof

An actor's state lives in its own state area. When a dispatch ends, the runtime frees the parts of the old state that the new state no longer holds. The compiler proves, for each behavior, that it can name those parts exactly: every slot of the state is either kept, updated from its own old value along one chain, or dropped in a way the analysis can see. A behavior with this proof frees its old nodes exactly. A behavior without it takes a fallback: every dispatch copies the whole live state at its end, at a cost proportional to the state's size.

The result of the analysis is reported as follows.

- **W2300 (warning).** `state release not proven for behaviour '<name>': <reason>`. The program is correct and runs; each dispatch of this behavior copies the whole state. The reason is one of: a name aliases the old state and reaches the new state; a slot is updated twice from one version; a version is kept twice in the new state; a function is not a logging updater; a slot is replaced without an update; a pattern on a state value hides its parts; the result shape is not analysed. Restructure the behavior so the reason no longer holds.
- **E2321 (error).** The same message as W2300, reported as an error by a module that declares `strict state_release;` after its `module` line. Use it to keep a behavior on the proven path.
- **E4037 (error).** A behavior that allocates a buffer a foreign function keeps (`alloc_buf_retained`, §26.3.8) must have a proven release, because the fallback copy would move the buffer the foreign code holds. `behaviour '<name>' allocates a buffer C keeps (alloc_buf_retained) but its state release is not proven: <reason>`. Restructure the behavior until W2300 would not be reported for it.
- **E4039 (error).** A behavior that allocates a buffer a foreign function keeps does not call `compact_state()`: compaction would move that buffer. A pinned actor never compacts its state area.

#### 15.1.1.3 Actor Built-in Errors

The actor built-ins (`spawn` and its forms, `call`, `cast`, `send`, `link`, the supervision calls and the failure-report accessors) are checked for placement, argument count and argument types.

- **E2091.** A built-in is called where it is not allowed. `link`, `unlink` (§15.4.8.5), `monitor`, `demonitor` (§15.4.8.6), `stop_self`, `fail_self` (§15.1.2.3), `kill_abnormal`, `start_child`, `child_table_first_ref`, `child_table_row_ref` (§15.4.13.3), `failure_reason_tag`, `failure_reason_atom`, `failure_agent_type`, `failure_release` (§15.4.11), `supervision_ingress_enqueue` (§15.4.9) and `supervision_wait_and_drain_one` (§15.4.10) are called from an actor behavior function only. `wait_for_exit` is called from `main` only (§15.1.2.5). The parent of `add_child` is an `actor_ref` spawned from a state type that implements `Supervisor` (§15.4.13.3). `spawn_linked` is not part of the language surface; use `spawn_registered`, or `spawn_registered_supervisor` for a supervisor.
- **E2007.** A spawn names a behavior function that does not exist: `spawn: unknown behavior function: <name>`.
- **E2005.** A call has the wrong number of arguments or an argument of the wrong kind, for example a `spawn` whose behavior does not take exactly two parameters (the message and the state, §15.2.1), or a message that does not satisfy `ActorMessage` (§16.3.2).
- **E2003.** An argument or a result has the wrong type: a reference, a failure reason or a child specification of another type than the built-in takes or returns.
- **E2010.** The state of an actor, or a built-in's type, names a region or buffer type with a malformed parameter list (§4.4).

#### 15.1.2 Actor Execution Model
Each actor follows a **gen_server-style** model (cf. Erlang `gen_server`): a **non-recursive** behavior function is invoked **once per message** by the runtime. The **infinite loop** lives only in the runtime, not as a user-written tail-recursive receive loop.

**Behavior Function Return Type Constraint:**

Each behavior function must return **exactly one** of these forms (never both):

**Call-only behavior:**
```
fn handler(msg: Msg, state: State) -> (:reply, Reply, State) { ... }
```

**Cast-only behavior:**
```
fn handler(msg: Msg, state: State) -> (:no_reply, State) { ... }
```

A behavior function's return type **must not** be a union of `(:reply, ...)` and `(:no_reply, ...)` forms. All code paths must return the same form. This is enforced at compile time — if some paths return `(:reply, ...)` and others return `(:no_reply, ...)`, the compiler reports a **type error**.

Each actor executes as an infinite loop **inside** the runtime system:

```
// Runtime-internal loop (not user code):
actor_loop(state, behavior) {
    (message, origin) <- recv_with_origin()     // runtime receives message + call/cast flag
    result <- behavior(message, state)          // user behavior returns action
    case result of {
        (:reply, reply_value, new_state) -> {
            reply_to_caller(origin, reply_value)
            actor_loop(new_state, behavior)
        }
        (:no_reply, new_state) -> {
            actor_loop(new_state, behavior)
        }
    }
}
```

**Receiving**: The `recv()` operation is performed only by the actor runtime, **between** behavior invocations. User-defined behavior functions receive the message and current state as parameters; they **never** call `recv()` directly. The `recv()` function is not user-callable and is an internal runtime operation.

**Outbound messaging**: The behavior function **may** perform `call()`, `cast()`, and other concurrency effects **inside** its body (typically within `sequence` blocks that declare the required effects).

**Recursion Constraint**: Behavior functions (handlers) are **not allowed to be recursive**. A behavior function cannot call itself, either directly or indirectly through other functions.

**Rationale**:
- Each message invokes the behavior exactly once
- Recursion would complicate stack management and predictability
- The runtime owns the message loop; user code does not implement recursion over messages
- If recursive logic is needed, structure it as non-recursive message-driven state machines

**Actor Pinning Policy (normative):**

Every actor is **pinned** to a core from the moment it is spawned until it terminates.

- **Initial core**: the core passed as `spawn`'s optional last argument (after the stack policy and the state policy) or, when none is passed, the core the runtime assigns at spawn time.
- **Changing core**: an actor's core changes **only** when the program migrates it with `migrate_actor()` (the `pin_actor_to_*` helpers of §22.10 are shorthands for migrating to a chosen core). After a migration the actor is pinned to the new core.
- **End of pinning**: pinning ends **only** when the actor terminates: normal exit, `remove_actor()`, `kill_abnormal()`, termination by its supervisor, or failure.
- **No unpinned state**: there is no operation that unpins an actor.
- **No runtime movement**: the runtime **never** moves an actor on its own: not for load balancing, thermal throttling, core parking, power management, NUMA locality, or region allocation. A program that wants any such policy implements it with `migrate_actor()`.
- **When a move takes effect**: nothing interrupts a dispatch to move the actor. A move requested while the actor is running takes effect at its next dispatch boundary; migration is handled by the runtime outside the behavior function (§16.2.6.6), and message order is preserved (§15.1.2.4.1).
- **Dispatch boundary and scheduler yield point (definitions)**:
  - A **dispatch boundary** is the moment a behavior function returns. A pending migration, and a stop requested by `stop_self` or `remove_actor`, take effect only there.
  - A **scheduler yield point** is a dispatch boundary, or a point where the running actor suspends to wait: a `call()` or `call_with_timeout()` awaiting its reply, or any other operation this specification says suspends only the calling actor (for example a foreign call on a thread-isolated target, §15.4.13.5). At a yield point the runtime's per-core scheduler may run another actor on the same core. A suspended actor resumes on the same core, inside the same dispatch.
  - Between yield points an actor is never preempted. A program that wants long computation to share its core ends its dispatch early and continues the work by sending itself a message with `cast(self(), …)` (§16.2.6.5).
  - **Ending is the exception.** `fail_self`, `kill_abnormal`, a failure, and a supervisor's kill (§15.4.12.2) end an actor where it stands, even in the middle of a dispatch. The dispatch is abandoned, never resumed.

**What "pinned" guarantees depends on the host** (compare the OS-free / OS-hosted split for memory spaces in §12.1.1.0):

- **OS-free** (the Silica runtime owns the chip's cores; applications, libraries and firmware images running on raw cores): pinning is **exclusive and hard**. The actor executes exclusively on its core, and nothing but the program moves it.
- **OS-hosted** (macOS, Linux, Windows, and analogous OSes): the actor is bound to the runtime's carrier thread for its logical core, and the runtime never moves it to another carrier on its own. The runtime requests affinity for that carrier thread from the OS where the OS allows it, but the OS still owns the cores: it may run other threads on the same core, may migrate the carrier thread, and on some hosts treats affinity only as a hint (Apple Silicon macOS offers no hard thread-to-core binding). Exclusive or hard placement is therefore **not** guaranteed on an OS-hosted target. On such a target `migrate_actor()` transfers the actor between carrier threads, as the BEAM migrates processes between its scheduler threads.

**Implementation status (2026-10-20).** On the three hosted targets (Apple Silicon macOS, Linux AArch64, Linux x86-64) hosted carriers are the only execution model: there is one carrier thread per logical core by default (`SILICA_CARRIER_COUNT` overrides it; the default is `hw.logicalcpu`, or the online processor count on Linux), many actors share a carrier, and dangerous actors are their own operating-system threads. The ESP32-S3 meets the section with per-core cooperative schedulers. Call cycles longer than a self-call are not detected (a self-call is the compile-time error E2240, §16.2.6.5).

**Migration API** (`proc[concurrency]`; details in §22.10):

- `migrate_actor(actor_ref, target_core: uint64) -> :ok | :invalid_target | :actor_not_found | :migration_blocked`: moves the actor from whatever core it is on to `target_core` and pins it there.
  - `:ok` means the move has been **requested**; it takes effect at the actor's next dispatch boundary.
  - `:invalid_target` means the core does not exist or is unavailable.
  - `:actor_not_found` means the actor has terminated.
  - `:migration_blocked` means the actor cannot be moved right now. A hosted runtime answers it when the target carrier's thread cannot be started (for example because dangerous actors hold every thread the host allows, §15.4.13.5).
  - On any error atom, the actor stays pinned to its current core.

<a id="spec-actor-stack-architecture"></a>

#### 15.1.2.2 Actor Stack Architecture

**Runtime-Managed Stacks**: Each actor has its own **dedicated stack** maintained by the Silica runtime, **not** by the operating system. This section is the language's contract for those stacks. The hosted-platform mechanics behind it are in [hosted_chained_stack_chunks.md](hosted_chained_stack_chunks.md), which also gives the earlier design in [actor_growable_stack_design.md](actor_growable_stack_design.md) §2, §4 and §7 for the parts that still apply.

**Key Properties**:
- **Not OS Threads**: Actors are not backed by OS threads. Multiple actors can execute on the same OS thread
- **Lightweight**: An idle actor holds no stack memory at all, only its control block and mailbox, so the number of actors a machine can hold is limited by what they are doing, not by how many there are
- **Chained Chunks**: Each actor's stack is a chain of chunks that the actor itself maps from the operating system and unmaps. Nothing is taken at spawn, and the program declares no size
- **Unbounded**: A stack grows on demand by chaining a further chunk. There is no per-actor maximum and no runtime-wide cap: a single actor may grow until the machine's memory is exhausted. A program that spawns a million actors with default policies works
- **Runtime Managed**: The runtime maps, clears, keeps, releases and finally unmaps each chunk; the program never sees an address

**Chunks**: A hosted actor (Apple silicon macOS, Linux AArch64, Linux x86-64) takes no stack memory at spawn: a spawn costs the actor's control block and nothing else, and an actor that is spawned and never dispatched holds no chunk. Its first dispatch maps its **first chunk**: 16,384 bytes on a host with 16 KiB pages (Apple silicon) and 8,192 bytes on a host with 4 KiB pages. When a function's frame does not fit in the current chunk, the actor chains a further chunk and the frame is placed there. Each further chunk is twice the size of the last, up to 262,144 bytes, and a chunk is larger when a single frame or frame allocation needs it. Every chunk size is a whole number of pages. No frame ever moves once it is placed, so a pointer into a frame stays valid across growth. The specification does not fix a page size.

- Each actor maps its own chunks from the operating system and unmaps them. There is no process-wide pool, no shared free list and no global lock: the chain is the actor's own bookkeeping, and the limit is available memory.
- Every chunk is zeroed when it is claimed and cleared before it is kept or unmapped, as §12.4.4 ("Memory Is Zeroed on Claim and on Release") requires; neither clear is ever skipped.
- **The stack limit check.** Every checked function guarantees that its transient use of the stack (pushes, spills, outgoing arguments, adoption and frame allocation) stays above the limit of the chunk it runs in. The runtime keeps a reserve below that limit for its own routines and for leaf code that is not checked: 2,048 bytes on AArch64 and 4,096 bytes on x86-64. The bound each unit needs is computed by the assembler.
- The actor's state lives in its own chain of **state segments**, separate from its stack chunks. A segment is one mapping of whole pages; the first is one page and each further one is twice the last, up to 262,144 bytes, and a node larger than that gets a segment sized to it. State nodes never move except when the state is compacted, and a buffer retained for foreign code is allocated in a segment like any other node. Every segment is zeroed when it is claimed and cleared when it is released (§12.4.4); a state hole is cleared when it is freed and is not cleared again when it is reused. Idle actors under every release algorithm keep their state segments; the algorithms decide only what happens to stack chunks. Under `:keep_state_area` the segment a compaction leaves behind is kept as a spare for the next compaction, so the committed state settles at twice the live size one compaction after growth stops.
- A value of any nesting depth can be sent, replied, passed as the state of a spawn and kept as state. The copy is bounded by memory, not by stack depth; when memory cannot be had the actor ends with `(:explicit, :reservation_exceeded)` or `(:explicit, :out_of_memory)`. Deep recursion in `main` itself is bounded by the operating-system thread stack and ends with fault 70 at the guard page.
- A foreign (FFI) call runs on a guarded chunk of its own on the actor's chain, with an inaccessible guard page below it, and not on the operating-system thread stack. The chunk's mapping is a header page, a guard page, and then the foreign stack plus the runtime's reserve. It counts against the actor's cap (below), and the actor's release algorithm returns it like any other chunk. A foreign function that runs past its stack faults on the guard page and ends the actor. The foreign stack is 262,144 bytes by default; the environment variable `SILICA_FFI_STACK_BYTES=<bytes>` sets it for the whole process (rounded up to whole pages). The runtime's own libc calls run on the carrier thread's stack, not on the actor's chunks.
- A mapping the host refuses, for a stack chunk, a state segment or a foreign chunk, ends the actor with `failure_reason` `(:explicit, :out_of_memory)`; no other actor is affected. `(:explicit, :stack_reserve_failed)` remains a defined atom but the hosted runtimes never raise it. On Linux, when a mapping is refused the runtime writes a line on standard error that names the limit `vm.max_map_count` and its value, because a program with very many actors, each holding a chunk, may need the limit raised.
- A program may **lower the reserve** for an actor with a stack policy at spawn (below). The reserve is an optional **cap** on the bytes of all the actor's stack chunks, state segments and foreign chunk together, rounded up to whole pages; `0` means no cap. The cap is counted in whole chunks and segments. An actor that would pass the cap fails with `failure_reason` `(:explicit, :reservation_exceeded)`; no other actor is affected. A cap smaller than the first chunk ends the actor at its first dispatch. With no cap this cannot happen: memory runs out first.
- **Tail loops.** A self tail-recursive function whose result is a scalar and whose non-scalar parameters are all flat records or tuples (every field a scalar word, at most 1,024 bytes in total) runs in constant stack. A tail loop whose parameters hold nested nodes (a string, a list, a reference, a buffer, a nested record) keeps each iteration's allocations until the function returns. A self tail-recursive function whose result is a record or a tuple is not compiled as a loop and uses one frame for each iteration.

**Message Boundary and Release**: Each message handler execution is a finite call on the actor's stack. When the behavior returns, the stack pointer resets for the next message and the stack is empty. Exactly the chunks that message touched are cleared, under the actor's release algorithm (§12.4.4): a chunk the algorithm keeps is cleared and stays on the chain, and a chunk it returns is cleared and unmapped. Chunks the message did not reach are already clear and are not touched. Whether an idle actor later releases the rest is the algorithm's rule.

**Release Algorithms**: `release` names one of these five. Each is a memory-retention policy that allocators and language runtimes have long used, the name says what the actor keeps, and between them they cover the ways actors behave, from one that handles a message every few microseconds to one that wakes rarely. The two constants, a window of 32 messages and an idle period, are part of the algorithms' definitions. The idle period is one second unless the environment variable `SILICA_IDLE_RELEASE_MS=<milliseconds>` names another (unset, `0` or non-numeric means one second; values above 3,600,000 are clamped to an hour), and it is **an upper bound**: a hosted runtime also keeps a budget for the stack chunks that idle actors still hold, which counts every chunk an actor has kept (by default the machine's memory plus swap divided by 32, shared among the carriers, never less than 16 platform pages per carrier; `SILICA_IDLE_STACK_BUDGET=<bytes>` sets the process total), and when the kept chunks exceed it the oldest are released before their period ends.

| `release` | keeps while idle | releases | choose it for |
|---|---|---|---|
| `:release_on_return` | nothing | everything, each time the handler returns | actors that mostly sleep, and very large populations, where an idle actor must cost no stack memory at all; every message maps its chunks again |
| `:keep_last_message` | what the last message used | the excess, each time the handler returns | actors whose depth varies from message to message with no pattern; waste is bounded by one message, and a deeper message maps further chunks again |
| `:track_recent_peak` | the most used by any of the last 32 messages | gradually, as the deep messages leave the window | actors with bursts and phases: a burst does not map chunks on every message, and a quiet stretch drains the memory over 32 messages |
| `:release_when_idle` | everything, while messages keep arriving | all of it, once no message has arrived for the idle period (one second by default), or sooner when the budget for kept stack chunks is exceeded | request-driven actors that are busy in periods and quiet between them |
| `:keep_high_water` | the most it has ever used | nothing, until the actor ends | steady high-rate actors that must never map a chunk again once warm, and workers that grow large once and stay busy |

`get_actor_memory_usage` reports the retained amount an algorithm currently holds (below).

Every spawn example in this specification names its stack policy; the process-execution `spawn(process)` of §11 is a different construct and takes none.

**Stack Policy at Spawn**: Every spawn form takes a stack policy as its last required argument, before the optional core id. There is no spawn without one: the program states, for every actor, how its stack is capped and released, which is the nothing-hidden rule applied to memory.

```
stack_policy(reserve: int64, release: atom) -> stack_policy
```

`reserve` is an optional cap in bytes on all the actor's stack chunks, state segments and foreign chunk together, rounded up to whole pages; `0` means no cap, which is what a program that spawns millions of actors uses. `release` names one of the five release algorithms below. The policy is the only knob: there is no initial size, because the runtime chooses chunk sizes, and no maximum unless the program lowers the reserve.

**Memory Exhaustion**: Stack growth is not a failure and not a supervision event, and with no cap the runtime never refuses to grow a stack or to spawn. When the host refuses a mapping, the actor that needed it ends with `(:explicit, :out_of_memory)` and its supervisor is told as for any exit (§15.4.11.2). When the machine's memory and swap are exhausted the host's own out-of-memory handling may also act first, and it chooses a process, which may or may not be the Silica program.

**The main Function**: `main` is not an actor and does not receive a runtime-managed stack. It runs on the platform's ordinary program stack, with no growth and no release, which is the nothing-hidden rule applied to the program's entry: nothing is provisioned that the program cannot see. A `main` is therefore kept small; a program whose work needs a deep or long-lived stack spawns an actor for it and calls or casts into it. Such a `main` usually waits in `wait_for_exit` until an actor issues `cast_exit`, then returns (§15.1.2.5). The compiler itself is written this way. Exhausting the stack of `main` is a fatal fault: there is no supervisor to notify, so the process ends with the fault report and exit status 70 (§15.4.5.5).

**Platform Notes**: Lazy page migration and NUMA-aware placement of stack pages (design document §4.3, §5.3) apply on platforms that have NUMA nodes and are not implemented on those that do not. Hosted actor stacks as described here map their chunks from the operating system; the rules for targets without one are decided per target in its port design.

**Implementation status (2026-12-04).** The observable stack rules of this section hold on every target; the mechanics differ between hosted targets and boards in detail.
- **Hosted targets** (Apple silicon macOS, Linux AArch64, Linux x86-64) chain chunks as specified above, as the boards do. Actors are not threads: hosted carriers are the only execution model, with one carrier thread per logical core by default (`SILICA_CARRIER_COUNT` overrides it; §15.1.2), and many actors share a carrier, each running on its own chain of chunks. Only a dangerous actor (§15.4.13.5) is an operating-system thread of its own, so only dangerous actors are bounded by the number of threads the host allows. On a hosted target `migrate_actor` transfers the actor between carriers (§15.1.2), and `actor_carrier_index` (§22.10) reports which carrier an actor is bound to.
- **ESP32-S3** (raw, two cores) has no address-space reservation. An actor holds no stack until its first dispatch; its machine stack and its auxiliary stack are then chains of heap chunks (the ESP32-S3 keeps the heap until chunk 15 phase 9) that grow on demand (twice the previous chunk, up to 16 KB machine and 4 KB auxiliary) and are released by the actor's release algorithm. A lowered `reserve` caps what an actor's chunks may hold together; reaching it, with the stack or the state area, ends the actor with `(:explicit, :reservation_exceeded)`. With the default `reserve` the limit is the heap: when the heap has no block for a stack chunk, the actor that needed it ends with `(:explicit, :out_of_memory)` (for the first chunks, the actor about to run). Allocations inside an exit path (the exit notice, a failure report to a reporter, a supervisor exit report), a timer that fires, and the registry tables at start remain a runtime abort, status 71. `main` has two fixed stacks, sized per image from a static bound, and crossing one is a fatal fault, status 70. The target is sized for 1,000 actors and supervisors resident with heap left for the program ([actor_memory_budget_plan.md](actor_memory_budget_plan.md)).

**Observing a Stack**:

```
get_actor_memory_usage(ref: actor_ref) -> { reserved: int64, committed: int64, retained: int64, high_water: int64 }   proc[concurrency]
```

All four are bytes. `reserved` is the cap in force, rounded up to whole pages, or 0 when there is no cap. `committed` is the bytes of stack chunks, state segments and the foreign chunk the actor holds now; `retained` is what the release algorithm holds for the actor's stack while idle (state segments are not counted); `high_water` is the most the actor has ever held, counted the same way. An actor that has been spawned and never dispatched reads 0 in all four. Under `:release_on_return` an idle actor holds no stack chunk. An actor that has ended reads 0 in all four once its memory has been released; the exit notice is sent before that release, so a reader that has just received the notice may briefly see non-zero values.

**Stack Usage**: During message handler execution:
- Handler runs on the actor's dedicated stack
- Local variables, function calls, and return addresses stored on actor stack
- When handler returns, stack pointer resets for next message
- Each message handler execution is a finite call stack operation

**Example**:
```silica
fn handler(msg: int64, state: int64) -> (:reply, int64, int64) {
    // This execution uses the actor's dedicated stack
    // Local variables allocated on stack
    result: int64 <- msg + state;

    // When this returns, stack is reset for next message and released
    (:reply, result, result)
}

fn main() -> atom {
    sequence proc[concurrency]
        // Nothing is mapped yet; the first message gives the actor its first chunk.
        // The stack grows as needed by chaining chunks, limited only by machine
        // memory, and this actor gives them all back after every message.
        actor: actor_ref <- spawn(0, handler, stack_policy(0, :release_on_return));
    produces pure :ok end
}
```

**Advantages**:
- **Scalability**: Thousands or millions of actors, because an idle one costs no stack memory
- **Predictability**: Each actor's stack is isolated; one actor's growth never corrupts another's
- **Flexibility**: Stack grows naturally; no need to pre-allocate all memory
- **Efficiency**: Only chunks the actor needs stay held

**Important**: The behavior function returns a tagged tuple `(:reply, Reply, State) | (:no_reply, State)` that encodes both the reply and new state. This keeps each message handler a finite call stack on the actor's stack (see `actor_growable_stack_design.md`).

#### 15.1.2.3 Actor Termination

An actor ends in one of these ways:

- **Stopping itself.** A behavior ends its own actor with one of two built-ins:

  ```
  stop_self(reason: :normal | (:explicit, atom)) -> :ok   proc[concurrency]
  fail_self(reason: atom) -> !                            proc[concurrency]
  ```

  - `stop_self` is an **orderly stop**. The current dispatch runs to completion: a call-only behavior still returns its `(:reply, …)` and the caller receives the reply. The runtime then ends the actor with the given `failure_reason` (§15.4.11.2).
  - `fail_self` is an **immediate abnormal stop**. It never returns. The actor ends at once with `failure_reason` `(:explicit, reason)`, and the current dispatch is abandoned. With `stop_self((:explicit, reason))`, it is how a program produces an `(:explicit, atom)` reason; the runtime produces a few itself (§15.4.11.2).
  - An actor ends itself only with `stop_self` or `fail_self`. `remove_actor` and `kill_abnormal` must not name the calling actor: the compiler rejects the call (E2241 TerminateSelfByRemoveOrKill) where the target is `self()` or a name bound from `self()`, and otherwise the calling actor fails with `failure_reason` `:language_error`. Nothing is done to it first: it is not marked killed or removed, and a `call()` it is serving receives the actor-death result (`actor_not_found` in the caller), never a reply.
- **Being removed.** `remove_actor(target)` (§22.10) ends another actor with `failure_reason` `:normal` at its next dispatch boundary. A call in progress still receives its reply.
- **Being killed.** `kill_abnormal(target)` (§22.4) ends another actor immediately with `failure_reason` `(:explicit, :killed)`.
- **Being shut down by its supervisor** (§15.4.12.2).
- **Failing:** a runtime trap, `panic` (§22.16) or a contained fault (§15.4).

**Implementation status (2026-10-23).** `stop_self` and `fail_self` are implemented on all four targets (type checker, SIR lowering, the emitters and their runtimes; trials `actor_self_stop_addition`, and `error_enforcement_addition/stop_self_in_main`, `fail_self_in_plain_function`, `stop_self_reason_not_normal_or_explicit`): both are admitted only in a behaviour (E2091 elsewhere, as `kill_abnormal`), `stop_self` takes the literal `:normal` or a `(:explicit, atom)` tuple (E2003 for any other reason), and `fail_self` has the type its context expects, since it never returns. `panic` (§22.16) is not implemented. The compile-time rejection of `remove_actor` and `kill_abnormal` whose target is `self()` or an alias bound from `self()` is implemented (E2241). A target the compiler cannot see, such as one hidden behind a function parameter, still fails the caller with `:language_error` at run time on every target (trials `actors_addition/remove_actor_self_language_error`, `kill_abnormal_self_language_error`).

When an actor ends, the runtime:
- Stops the actor’s message loop
- Notifies its owning supervisor, if any (see §15.1.3)
- Completes any outstanding synchronous `call()` wrappers with the actor-death result before teardown finishes
- Drops all remaining non-call messages in the mailbox
- Removes the actor's registered name, if it has one (§20.3.1)
- Releases the actor's stack and resources

After an actor has ended, a `cast()` to it returns `false` and a `call()` to it raises `actor_not_found` (§16.1.4).

**Failure and outstanding calls:** If an actor terminates for any reason before replying to a synchronous `call()`--including runtime traps, explicit abnormal kill, supervisor cascade termination, or ordinary shutdown--the runtime must wake every affected caller before actor teardown completes. This includes the call currently being processed, if any, and any queued call messages that have not yet been processed. Each wrapper is completed exactly once with the actor-death result; queued cast/send messages are discarded without reply. A restarted actor does not inherit or replay the failed actor's pending calls.

**Example:**
```silica
// actormessage.silica declares: impl atom;

fn server(msg: atom, state: int64) -> (:no_reply, int64) {
    case msg of {
        :shutdown -> {
            sequence proc[concurrency]
                // Cleanup happens here, then the actor stops once this dispatch returns.
                _: atom <- stop_self(:normal)
            produces pure (:no_reply, state) end
        }
        _ -> (:no_reply, state)
    }
}
```

`stop_self` and `fail_self` called outside an actor behavior function are **E2091**; an argument that is not `:normal | (:explicit, atom)` for `stop_self`, or not an atom for `fail_self`, is E2005 or E2003.

#### 15.1.2.5 Ending the Program: `wait_for_exit` and `cast_exit`

A program's `main` starts its supervision tree, casts the first work into it, and waits in `wait_for_exit`. The wait
ends on one of two triggers; `wait_for_exit` then returns a value, `main` continues to its end, and the program ends
with `main`'s result as it always does.

```
wait_for_exit() -> int64                  proc[concurrency, device_io]
cast_exit(value: int64) -> boolean        proc[concurrency]
```

**`wait_for_exit`** carries `device_io` as well as `concurrency`, because it reads standard input; a `main` that calls it declares both. It is called by `main`, normally as the last step before its result. `main` is not an actor
(§15.1.2.2), so it does not take part in dispatch while it waits; the actors run. It watches two triggers:

1. **Standard input.** A line that reads exactly `exit` (a trailing carriage return is ignored) is recorded as
   `cast_exit(0)`: `wait_for_exit` returns 0, and a `cast_exit` issued afterwards returns `false`, because the request
   is already recorded (the first request wins, whichever trigger made it). Any other line is ignored. If standard input reaches its end, `wait_for_exit` stops
   reading it and continues to wait for `cast_exit`; the end of input does not end the wait. On a raw target
   standard input is the console.
2. **`cast_exit(value)`** from an actor makes `wait_for_exit` return `value`.

An idle program does not end its wait: a program that issues no `cast_exit` and receives no `exit` line waits until
it is ended from outside. When `main` returns, the program ends; the actors are not given a chance to finish:
running dispatches are abandoned, no exit notifications are delivered, supervisors are not notified, and messages
still waiting in mailboxes are discarded. The one exception is the failure reports already handed to a registered
`FailureReporter` (§15.4.13.4): the runtime lets the reporter handle them, for a bounded time, before the process ends.

**`cast_exit`** asks for the wait to end. It is meant for batch programs, which do a piece of work and finish, such
as a compiler or a converter. A long-running program that behaves like a server does not end itself with
`cast_exit`; it runs until it is told to stop from outside, by the `exit` line or by its host. Like `cast`
(§16.1.2) `cast_exit` does not wait: it records the request and returns at once. The first request wins.
`cast_exit` returns `true` when its request was recorded and `false` when an earlier request had already been
recorded, whose value is the one `wait_for_exit` returns. `cast_exit` is the one cast-family call that returns `false`, and it never raises (hosted and board runtimes: the first request wins by compare-and-swap, a later one returns 0; trial `actors_addition/cast_exit_ends_process_with_status`). `main` can return at any moment after a recorded request,
so nothing that follows `cast_exit` in the same dispatch is guaranteed to run.

- **What has finished when the program ends.** Everything the issuing actor wrote before calling `cast_exit` has
  been written, because writes complete before they return. Work that other actors have not done yet has not: a
  message cast to another actor may still be in its mailbox. An actor that needs another actor's work done before
  the program ends uses `call` for that work, and issues `cast_exit` after the reply has arrived.
- **Issued while serving a call.** `cast_exit` may be issued from any actor. If the actor is serving a `call`, the
  caller is not guaranteed to receive its reply before the program ends.
- **The value.** Any `int64`. `main` decides what to do with it; a `main` that returns `int64` usually returns it,
  which makes it the exit status, but `main` may end with any result its signature allows.

A program in this shape, whose worker hands the result of its work back to `main`:

```silica
fn compile_beh(msg: int64, state: int64) -> (:no_reply, int64) {
    sequence proc[concurrency]
        code: int64 <- main_driver@run();
        _: boolean <- cast_exit(code)
    produces
        pure (:no_reply, state)
    end
}

fn main() -> int64 {
    sequence proc[concurrency, device_io]
        pipeline: actor_ref <- spawn(0, compile_beh, stack_policy(0, :keep_high_water));
        _: boolean <- cast(pipeline, 0 impl ActorMessage {});
        code: int64 <- wait_for_exit()
    produces
        pure code
    end
}
```

A supervised program starts its supervisor first, as in "Keep `main` small" of the language guide; `pipeline` is
then one of its children.

`wait_for_exit` called outside `main` is **E2091**; a wrong argument count is E2005 and a wrong type E2003.

#### 15.1.2.1 AArch64 Runtime Integration

The actor runtime integrates with AArch64 hardware features to provide efficient scheduling, core affinity, and power management.

**Actor Scheduling on AArch64 Cores:**

The runtime schedules actors on AArch64 cores using the following mechanisms:

1. **Core Affinity Enforcement**: Every actor is pinned (Actor Pinning Policy above). On an OS-hosted target the runtime binds each carrier thread to its core with `pthread_setaffinity_np()` or the host's equivalent where one exists; on an OS-free target each core's scheduler dispatches only the actors pinned to it
2. **NUMA Awareness**: When an actor is spawned without a core id, the runtime prefers a core on the same NUMA node as its data regions to minimize cross-NUMA memory access latency. The runtime never re-places an actor after spawn
3. **Initial Core Assignment**: An actor spawned without a core id is assigned a core at spawn time and is pinned to it from then on; only the program moves it
4. **Core Topology Detection**: The runtime queries AArch64 CPU topology via system registers and `/proc/cpuinfo`/`sysfs` to determine:
   - Core IDs and their physical/logical mapping
   - NUMA node assignments for each core
   - Cache hierarchy (L1/L2/L3 cache relationships)
   - Big.LITTLE core types (performance vs efficiency cores)

**System Register Access for Topology:**

Access to topology registers (`MPIDR_EL1`, `CLIDR_EL1`, `CCSIDR_EL1`) requires EL1 privilege. For detailed information about system register access patterns, privilege requirements, and fallback strategies, see Section 21.0.2 (AArch64 System Register Access).

**Topology Detection Timing:**

- **Initialization Timing**: Topology detection occurs during runtime initialization, before actor scheduling begins
- **Error Handling**: Failed topology detection results in fallback to default topology assumptions (single NUMA node, uniform cores)

**AArch64 Core Topology Registers:**

**MPIDR_EL1 (Multiprocessor Affinity Register):**

The `MPIDR_EL1` register provides core identification and affinity information:

```
MPIDR_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:40 │ 39:32 │ 31:24 │ 23:16 │ 15:8  │ 7:0   │
│ Reserved│ Aff3 │ Aff2 │ Aff1 │ Aff0 │ U     │
└─────────────────────────────────────────────────────────────┘
```

**Key Fields:**

- **U (bit 0)**: Uniprocessor bit (0 = multiprocessor system)
- **Aff0 [7:0]**: Affinity level 0 (CPU ID within cluster)
- **Aff1 [15:8]**: Affinity level 1 (Cluster ID)
- **Aff2 [23:16]**: Affinity level 2 (NUMA node ID, if supported)
- **Aff3 [31:24]**: Affinity level 3 (Socket ID, if supported)

**Core ID Extraction:**

```pseudocode
// Read MPIDR_EL1 for current core
MRS MPIDR_EL1, MPIDR_EL1

// Extract core identification
CPU_ID = MPIDR_EL1[7:0]        // Affinity level 0 (CPU within cluster)
CLUSTER_ID = MPIDR_EL1[15:8]   // Affinity level 1 (cluster)
NUMA_NODE = MPIDR_EL1[23:16]   // Affinity level 2 (NUMA node)
SOCKET_ID = MPIDR_EL1[31:24]   // Affinity level 3 (socket)

// Construct logical core ID
LOGICAL_CORE_ID = (SOCKET_ID << 24) | (NUMA_NODE << 16) | (CLUSTER_ID << 8) | CPU_ID
```

**Cache ID Registers:**

**CLIDR_EL1 (Cache Level ID Register):**

The `CLIDR_EL1` register describes the cache hierarchy:

```
CLIDR_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:30 │ 29:27 │ 26:24 │ 23:21 │ 20:18 │ 17:15 │ 14:12 │ 11:9 │ 8:6 │ 5:3 │ 2:0 │
│ Reserved│ LoC  │ LoUIS│ LoUU │ Ctype7│ Ctype6│ Ctype5│ Ctype4│ Ctype3│ Ctype2│ Ctype1│
└─────────────────────────────────────────────────────────────┘
```

**Key Fields:**

- **Ctype1 [2:0]**: Cache type for level 1 (0 = no cache, 1 = instruction only, 2 = data only, 3 = unified)
- **Ctype2 [5:3]**: Cache type for level 2
- **Ctype3 [8:6]**: Cache type for level 3
- **LoC [29:27]**: Level of Coherency (outermost cache level that maintains coherency)
- **LoUIS [26:24]**: Level of Unification Inner Shareable
- **LoUU [23:21]**: Level of Unification Uniprocessor

**CCSIDR_EL1 (Cache Size ID Register):**

The `CCSIDR_EL1` register provides cache size information for a specific cache level:

```
CCSIDR_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:32 │ 31:29 │ 28:27 │ 26:13 │ 12:3 │ 2:0 │
│ Reserved│ WT   │ WB   │ NumSets│ Associativity│ LineSize│
└─────────────────────────────────────────────────────────────┘
```

**Key Fields:**

- **LineSize [2:0]**: Cache line size (log2(bytes) - 4, e.g., 4 = 64 bytes)
- **Associativity [12:3]**: Cache associativity (log2(ways) - 1)
- **NumSets [26:13]**: Number of sets (log2(sets) - 1)
- **WB [28:27]**: Write-Back support
- **WT [31:29]**: Write-Through support

**Cache Size Calculation:**

```pseudocode
// Select cache level (via CSSELR_EL1)
CSSELR_EL1[3:1] = cache_level  // Select cache level (1, 2, or 3)
IS = 0  // Instruction cache (0) or Data cache (1)
CSSELR_EL1[0] = IS
MSR CSSELR_EL1, CSSELR_EL1

// Read cache size information
MRS CCSIDR_EL1, CCSIDR_EL1

// Calculate cache parameters
LINE_SIZE = 2^(CCSIDR_EL1[2:0] + 4)  // Cache line size in bytes
ASSOCIATIVITY = 2^(CCSIDR_EL1[12:3] + 1)  // Number of ways
NUM_SETS = 2^(CCSIDR_EL1[26:13] + 1)  // Number of sets

// Calculate total cache size
CACHE_SIZE = LINE_SIZE * ASSOCIATIVITY * NUM_SETS
```

**Runtime Topology Detection Algorithm:**

```pseudocode
function detect_cpu_topology():
    topology = {}
    
    // Query all cores
    for each core in system:
        // Set core affinity
        set_cpu_affinity(core)
        
        // Read MPIDR_EL1
        MRS MPIDR_EL1, MPIDR_EL1
        cpu_id = MPIDR_EL1[7:0]
        cluster_id = MPIDR_EL1[15:8]
        numa_node = MPIDR_EL1[23:16]
        socket_id = MPIDR_EL1[31:24]
        
        // Read cache hierarchy
        MRS CLIDR_EL1, CLIDR_EL1
        l1_type = CLIDR_EL1[2:0]
        l2_type = CLIDR_EL1[5:3]
        l3_type = CLIDR_EL1[8:6]
        
        // Query L1 cache size
        CSSELR_EL1 = (1 << 1) | 0  // Level 1, Data cache
        MSR CSSELR_EL1, CSSELR_EL1
        MRS CCSIDR_EL1, CCSIDR_EL1
        l1_size = calculate_cache_size(CCSIDR_EL1)
        
        // Query L2 cache size
        CSSELR_EL1 = (2 << 1) | 0  // Level 2, Data cache
        MSR CSSELR_EL1, CSSELR_EL1
        MRS CCSIDR_EL1, CCSIDR_EL1
        l2_size = calculate_cache_size(CCSIDR_EL1)
        
        // Query L3 cache size (if present)
        if l3_type != 0:
            CSSELR_EL1 = (3 << 1) | 0  // Level 3, Data cache
            MSR CSSELR_EL1, CSSELR_EL1
            MRS CCSIDR_EL1, CCSIDR_EL1
            l3_size = calculate_cache_size(CCSIDR_EL1)
        end if
        
        // Store topology information
        topology[core] = {
            cpu_id: cpu_id,
            cluster_id: cluster_id,
            numa_node: numa_node,
            socket_id: socket_id,
            l1_cache_size: l1_size,
            l2_cache_size: l2_size,
            l3_cache_size: l3_size,
            l1_shared_with: find_shared_l1_cores(cpu_id),
            l2_shared_with: find_shared_l2_cores(cluster_id),
            l3_shared_with: find_shared_l3_cores(numa_node)
        }
    end for
    
    return topology
end function
```

**Big.LITTLE Core Detection:**

For systems with heterogeneous cores (performance vs. efficiency), the runtime detects core types:

```pseudocode
function detect_core_types():
    // Read MIDR_EL1 (Main ID Register) for each core
    for each core in system:
        set_cpu_affinity(core)
        MRS MIDR_EL1, MIDR_EL1
        
        // Extract implementer and part number
        IMPLEMENTER = MIDR_EL1[31:24]
        PART_NUM = MIDR_EL1[15:4]
        
        // Determine core type based on implementer/part number
        // (implementation-specific, e.g., ARM Cortex-A78 vs Cortex-A55)
        if is_performance_core(IMPLEMENTER, PART_NUM):
            core_type[core] = PERFORMANCE_CORE
        else:
            core_type[core] = EFFICIENCY_CORE
        end if
    end for
end function
```

**NUMA Topology Detection:**

NUMA node information is extracted from MPIDR_EL1 and cross-referenced with system information:

```pseudocode
function detect_numa_topology():
    // Read MPIDR_EL1 for NUMA node assignment
    for each core in system:
        set_cpu_affinity(core)
        MRS MPIDR_EL1, MPIDR_EL1
        numa_node = MPIDR_EL1[23:16]
        
        // Cross-reference with /proc/cpuinfo or sysfs
        // /sys/devices/system/node/node{N}/cpulist
        numa_nodes[numa_node].cores.append(core)
    end for
    
    // Query NUMA node memory information
    for each numa_node in numa_nodes:
        // Read from /sys/devices/system/node/node{N}/meminfo
        numa_nodes[numa_node].memory_size = read_numa_memory_size(numa_node)
    end for
end function
```

**Core Affinity Mechanisms:**

When an actor is spawned with core affinity:

```silica
// Pin actor to a specific logical core (uint64 id from topology)
actor_ref: actor_ref <- spawn(initial_state, behavior, stack_policy(0, :keep_last_message), state_policy(:keep_state_area), core_id(0))
```

The runtime:
1. **Thread Creation**: Creates a pthread bound to the specified core(s)
2. **Affinity Setting**: Uses `pthread_setaffinity_np()` to set CPU affinity mask
3. **Migration Prevention**: Asks the OS not to migrate the carrier thread to other cores. On hosts where affinity is only a hint (for example Apple Silicon macOS) this cannot be enforced; see the OS-hosted guarantee in the Actor Pinning Policy (§15.1.2)
4. **Core Validation**: Verifies that specified cores exist and are available

**NUMA-Aware Actor Placement:**

The runtime optimizes actor placement for NUMA architectures:

1. **NUMA Node Detection**: Queries NUMA topology via `numa_available()` and `numa_node_of_cpu()`
2. **Region-to-NUMA Mapping**: Tracks which NUMA node each region is allocated on
3. **Actor-to-Region Affinity**: At spawn, for an actor spawned without a core id, places it on a core within the same NUMA node as its primary data regions
4. **Cross-NUMA Minimization**: Minimizes cross-NUMA memory accesses by co-locating actors with their data

**Interaction with AArch64 Power Management:**

The runtime interacts with AArch64 power management features to balance performance and energy efficiency. Power management affects actor scheduling, core selection, and runtime behavior.

**1. CPU Frequency Scaling (DVFS - Dynamic Voltage and Frequency Scaling):**

The runtime interacts with CPU frequency scaling:

**Behavior:**
- **Performance Cores**: Actors pinned to performance cores may trigger frequency scaling
  - High-priority actors → CPU frequency increases (up to maximum)
  - Low-priority actors → CPU frequency may decrease (power saving)
- **Efficiency Cores**: Frequency scaling is more aggressive on efficiency cores
  - Efficiency cores scale down more quickly during idle periods
  - Efficiency cores scale up when load increases

**Runtime Adaptation:**
```pseudocode
function schedule_actor_with_frequency_scaling(actor, core):
    // The actor is already pinned to `core` (Actor Pinning Policy, §15.1.2);
    // only the core's frequency is adjusted here.
    
    // Monitor actor priority and load
    if actor.priority == HIGH_PRIORITY:
        // Request maximum frequency for performance cores
        if is_performance_core(core):
            set_cpu_frequency(core, MAX_FREQUENCY)
        end if
    else if actor.priority == LOW_PRIORITY:
        // Allow frequency scaling down for power saving
        set_cpu_frequency(core, SCALABLE)
    end if
end function
```

**Frequency Scaling Impact:**
- **Performance**: Higher frequency → faster execution, higher power consumption
- **Latency**: Frequency changes take ~10-100 microseconds (transition time)
- **Actor Execution**: Actors continue executing during frequency transitions (no interruption)

**2. Core Parking and Unparking:**

Efficiency cores may be parked and unparked based on system load. The runtime never moves an actor because its core is parked. On an OS-hosted target the OS may park a core and run the actor's carrier thread elsewhere; the actor stays bound to its carrier and its recorded core does not change. On an OS-free target, parking a core is the program's decision, and the program migrates that core's actors first with `migrate_actor()`.

**3. Thermal Throttling:**

The runtime monitors thermal conditions. When cores thermal throttle, actors running on those cores experience performance degradation but continue executing on them; the runtime does not move them. Application code can monitor thermal conditions and migrate actors with `migrate_actor()` as needed.

**4. Energy Efficiency Optimization:**

Energy efficiency affects only the **initial** core of an actor spawned without a core id. After spawn the choice is fixed: the runtime never rebalances actors between cores (Actor Pinning Policy, §15.1.2).

**Behavior:**
- **Low-Priority Actors**: Initially placed on efficiency cores
  - Efficiency cores consume less power
  - Lower performance but adequate for low-priority work
- **High-Priority Actors**: Initially placed on performance cores
  - Performance cores provide maximum performance
  - Higher power consumption but necessary for performance-critical work
- **Rebalancing**: Never done by the runtime; a program that wants to spread load for power reasons migrates its actors with `migrate_actor()`

**Runtime Strategy (spawn without a core id):**
```pseudocode
function choose_initial_core(actor):
    // Runs once, at spawn; the result is the core the actor is pinned to.
    if actor.priority == HIGH_PRIORITY:
        return find_available_performance_core()
    else:
        return find_available_efficiency_core()
    end if
end function
```

**Energy Efficiency Impact:**
- **Power Consumption**: Efficiency cores consume ~30-50% less power than performance cores
- **Performance Trade-off**: Efficiency cores provide ~50-70% of performance core performance
- **Battery Life**: Better battery life on mobile devices (Apple Silicon, ARM laptops)

**Power Management Runtime Behavior Summary:**

| Feature | Behavior | Impact on Actors | Application Response |
|---------|----------|------------------|----------------------|
| **Frequency Scaling** | CPU frequency adjusts based on load | Performance varies with frequency | Request max frequency for high-priority actors |
| **Core Parking** | Efficiency cores powered down | Actors are not moved by the runtime | Migrate actors off the core with `migrate_actor()` if needed |
| **Thermal Throttling** | Cores throttle when hot | Performance degradation on hot cores; actors are not moved | Use `migrate_actor()` to move actors to cooler cores |
| **Energy Optimization** | Initial actor placement considers efficiency | Placement at spawn time based on affinity | Choose a core id (e.g. from topology lists) and pass `uint64` to `spawn` |

**Power Management Integration:**

The runtime integrates with OS power management via:

- **sysfs interfaces**: `/sys/devices/system/cpu/cpu{N}/cpufreq/` for frequency control
- **thermal interfaces**: `/sys/devices/virtual/thermal/` for temperature monitoring
- **core parking**: `/sys/devices/system/cpu/cpu{N}/online` for core state
- **cgroup integration**: CPU cgroups for power-aware scheduling

**OS Scheduler Integration:**

The actor runtime integrates with the Linux kernel scheduler:

1. **SCHED_FIFO/SCHED_RR**: High-priority actors may use real-time scheduling policies
2. **SCHED_NORMAL**: Most actors use normal scheduling with nice values for priority
3. **Cgroup Integration**: Actors can be placed in cgroups for resource limits
4. **Scheduler Hints**: The runtime provides scheduler hints via `sched_setaffinity()` and `sched_setscheduler()`

**Cache-Aware Scheduling:**

The runtime optimizes for cache locality:

1. **L1 Cache Affinity**: Actors accessing the same data are scheduled on cores sharing L1 cache (typically not possible, as L1 is per-core)
2. **L2 Cache Affinity**: Actors are scheduled on cores sharing L2 cache when possible (some AArch64 chips share L2 between cores)
3. **L3 Cache Affinity**: Actors are scheduled within the same L3 cache domain (typically per-NUMA node)
4. **Cache Line Alignment**: The runtime ensures actor data structures are cache-line aligned (64-byte alignment)

**Runtime Actor State:**

Each actor maintains runtime state for AArch64 integration:

```
actor_runtime_state {
    core_id: uint64,           // Core the actor is pinned to
    numa_node: int,            // NUMA node of the actor's core
    cache_domain: int,          // Cache domain (L2/L3 sharing)
    priority: int,              // Scheduling priority
    affinity_mask: cpu_set_t,   // CPU affinity mask
}
```

**Example: NUMA-Aware Actor Placement**

```silica
// Allocate region on NUMA node 0
r: region(R, normal) <- alloc_region_on_numa(0, normal);

// Spawn actor on same NUMA node
actor_ref: actor_ref <- spawn_on_numa(initial_state, behavior, 0);

// Runtime ensures actor runs on a core within NUMA node 0
// minimizing cross-NUMA memory access latency
```

#### 15.1.2.4 Message Delivery During Migration

When the program migrates an actor with `migrate_actor()`, message delivery guarantees ensure correct actor semantics and message ordering.
- **NUMA Cache Effects**: Cross-NUMA migration may cause cache misses if data is not local to target core

**Migration Control:**

Actor migration is **program-only**: an actor changes core only when the program calls `migrate_actor()` (Actor Pinning Policy, §15.1.2). The runtime never migrates an actor for load balancing, thermal management, core parking, power, or NUMA locality.

**Migration API:**

```silica
// Move an actor from whatever core it is on to target_core, and pin it there
migrate_actor(actor_ref: actor_ref, target_core: uint64)
    -> :ok | :invalid_target | :actor_not_found | :migration_blocked proc[concurrency]

// Also a move: re-pins the actor to core_id (every actor is always pinned)
pin_actor_to_core(actor_ref: actor_ref, core_id: uint64) -> (int64, affinity_error) proc[concurrency]
```

**Migration Policy:**

- **Always Pinned**: Every actor is pinned from spawn until it terminates; there is no unpinned state
- **No Automatic Migration**: The runtime never migrates actors between cores on its own
- **Program Migration Only**: Actors migrate only when the program calls `migrate_actor()` or a `pin_actor_to_*` helper; the actor is then pinned to the new core
- **Migration Responsibility**: Application programmers are responsible for implementing migration policies (load balancing, thermal management, etc.) if needed

**NUMA-Aware Migration Strategies:**

The runtime never decides on its own to migrate an actor (Actor Pinning Policy, §15.1.2). NUMA topology is used in two places: the runtime uses it to choose the initial core of an actor spawned without a core id, and programs use it to decide their own moves. The decision algorithm below is a model for such program-level policies; the runtime does not run it on existing actors.

**NUMA Topology Detection:**

The runtime detects NUMA topology from the target's own topology interfaces (on AArch64, system registers and kernel interfaces), and exposes it to programs through the topology queries (§22.10):

```pseudocode
function detect_numa_topology():
    // Read MPIDR_EL1 for NUMA node information
    MRS MPIDR_EL1, MPIDR_EL1
    NUMA_NODE = MPIDR_EL1[23:16]  // Affinity level 2 (NUMA node)
    
    // Query kernel interfaces for NUMA topology
    // /sys/devices/system/node/node{N}/cpulist provides core-to-NUMA mapping
    // /proc/cpuinfo provides core identification
    
    // Build NUMA topology map
    for each core in system:
        core_numa_node = query_numa_node(core)
        numa_topology[core] = core_numa_node
    end for
    
    return numa_topology
end function
```

**NUMA-Aware Migration Decision Algorithm:**

A program-level placement policy can use the following algorithm and then call `migrate_actor()` with its result. The runtime itself applies only the scoring part, once, when choosing the initial core for an actor spawned without a core id:

```pseudocode
function decide_actor_migration(actor, current_core, target_candidates):
    // Get actor's data region NUMA affinity
    actor_data_numa = get_actor_data_numa_node(actor)
    
    // Get current core NUMA node
    current_numa = numa_topology[current_core]
    
    // Evaluate migration candidates
    best_core = current_core
    best_score = evaluate_placement_score(actor, current_core, actor_data_numa)
    
    for each candidate_core in target_candidates:
        candidate_numa = numa_topology[candidate_core]
        score = evaluate_placement_score(actor, candidate_core, actor_data_numa)
        
        if score > best_score:
            best_score = score
            best_core = candidate_core
        end if
    end for
    
    // Migration decision: migrate if significantly better placement available
    if best_core != current_core and best_score > best_score + MIGRATION_THRESHOLD:
        return MIGRATE_TO(best_core)
    else:
        return STAY_ON_CURRENT_CORE
    end if
end function

function evaluate_placement_score(actor, core, data_numa):
    core_numa = numa_topology[core]
    
    // Same NUMA node: highest score (local memory access)
    if core_numa == data_numa:
        return 100
    
    // Different NUMA node: lower score (cross-NUMA access)
    // Score decreases with NUMA distance
    numa_distance = get_numa_distance(core_numa, data_numa)
    return 100 - (numa_distance * 20)  // Penalty for cross-NUMA access
end function
```

**NUMA Migration Scenarios:**

The runtime handles different NUMA migration scenarios with specific behavioral guarantees:

**Scenario 1: Same-NUMA Migration**

When migrating an actor within the same NUMA node:

- **Memory Access Latency**: No change - memory access remains local to NUMA node
- **Cache Performance**: Cache may be cold on target core, but cache warm-up is fast (same NUMA node)
- **Migration Overhead**: Minimal - only execution context moves, memory stays local
- **Behavioral Guarantee**: Actor execution continues normally with no observable performance degradation after cache warm-up

**Scenario 2: Cross-NUMA Migration**

When migrating an actor to a different NUMA node:

- **Memory Access Latency**: Increases - memory access now crosses NUMA boundaries
- **Cache Performance**: Cache is cold on target core, and cache misses may access remote NUMA memory
- **Migration Overhead**: Higher - execution context moves, and memory access patterns change
- **Behavioral Guarantee**: Actor execution continues correctly, but memory access latency increases by 2-3x for remote NUMA access

**Scenario 3: NUMA-Optimized Placement**

When placing a new actor spawned without a core id, or when a program moves an actor for NUMA locality:

- **Placement Strategy**: At spawn the runtime selects a core on the same NUMA node as the actor's data regions; for a move, the program names the core
- **Data Locality**: Maximizes data locality by keeping actor and data on same NUMA node
- **Performance**: Optimal memory access latency (local NUMA access)
- **Behavioral Guarantee**: Actor is placed to minimize cross-NUMA memory access

**NUMA Migration Behavioral Guarantees:**

The runtime provides the following behavioral guarantees for every move a program requests:

1. **Correctness**: Actor execution remains correct regardless of NUMA placement - migration does not affect program semantics
2. **Message Delivery**: Messages continue to be delivered correctly during and after migration, regardless of NUMA placement
3. **State Consistency**: Actor state remains consistent during migration - no partial state visible across NUMA boundaries
4. **Memory Access**: Memory access remains valid, but latency may increase for cross-NUMA access
5. **Cache Coherency**: Cache coherency is maintained across NUMA boundaries by the target's hardware cache coherency protocol (on AArch64, the AArch64 coherency protocols)

**NUMA Migration Decision Factors:**

A program-level placement policy should consider the following factors:

- **Data Region NUMA Affinity**: NUMA node where actor's data regions are allocated
- **Current Core NUMA Node**: NUMA node of the core where actor currently executes
- **Target Core NUMA Node**: NUMA node of potential migration target cores
- **NUMA Distance**: Distance between NUMA nodes (affects memory access latency)
- **Core Load**: Load on source and target cores (affects migration benefit)
- **Actor Priority**: Priority of actor (high-priority actors get better NUMA placement)

**NUMA Migration Timing:**

NUMA placement happens at exactly two kinds of moment:

- **Actor Spawn**: An actor spawned without a core id is placed on a core in the same NUMA node as its data regions, and is pinned there
- **Program Migrations**: `migrate_actor()` takes the target core from the program; the runtime does not substitute a different core
- **Nothing Else**: Allocating regions, load, and temperature never move an actor

**NUMA Migration Examples:**

**Example 1: Same-NUMA Migration**

```silica
// Actor with data on NUMA node 0
actor_ref: actor_ref <- spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message));

// Data region allocated on NUMA node 0
sequence proc[mem(normal)]
    r: region(R, normal) <- alloc_region(normal);  // Allocated on NUMA node 0
    // Actor is placed on core in NUMA node 0 (optimal placement)
produces pure ()
end

// Migration within NUMA node 0 (minimal overhead)
migrate_actor(actor_ref, target_core_in_numa_0);  // Same NUMA, fast migration
```

**Example 2: Cross-NUMA Migration**

```silica
// Actor with data on NUMA node 0
actor_ref: actor_ref <- spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message));

// Data region allocated on NUMA node 0
sequence proc[mem(normal)]
    r: region(R, normal) <- alloc_region(normal);  // Allocated on NUMA node 0
    // Actor is placed on core in NUMA node 0
produces pure ()
end

// Migration to NUMA node 1 (cross-NUMA, higher latency)
migrate_actor(actor_ref, target_core_in_numa_1);  
// Memory access latency increases (cross-NUMA access)
// Actor execution remains correct, but performance may degrade
```

**Example 3: NUMA-Optimized Placement**

```silica
// Allocate data region on specific NUMA node
sequence proc[mem(normal), concurrency]
    // Allocate region on NUMA node 0
    r: region(R, normal) <- alloc_region_on_numa(normal, numa_node_0);
    
    // Spawn actor - runtime places on core in NUMA node 0
    actor_ref: actor_ref <- spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message));
    // Actor automatically placed on NUMA node 0 core (optimal)
produces pure ()
end
```

**NUMA Migration Performance Characteristics:**

| Migration Type | Memory Access Latency Change | Cache Warm-Up Time | Migration Overhead | Performance Impact |
|---------------|------------------------------|-------------------|-------------------|-------------------|
| Same-NUMA | No change (local access) | ~100-1000 operations | ~1-5 microseconds | Minimal after warm-up |
| Cross-NUMA | 2-3x increase (remote access) | ~1000-10000 operations | ~5-20 microseconds | Moderate (increased latency) |
| NUMA-Optimal Placement | Optimal (local access) | ~100-1000 operations | ~1-5 microseconds | Best performance |

**Migration Best Practices:**

Developers implementing manual migration should consider:

- **NUMA Awareness**: Allocate data regions on the same NUMA node as target cores to minimize cross-NUMA migration overhead
- **Choose the Core at Spawn**: Every actor is pinned from spawn; pass a core id to `spawn` for performance-critical actors rather than moving them later
- **Cache-Friendly Data**: Use cache-friendly data structures to minimize cache miss impact after migration
- **Migration Timing**: Migrate actors during low-activity periods to minimize performance impact
- **NUMA Placement**: When spawning actors, allocate data regions first, then spawn actors to ensure NUMA-optimal placement
- **Cross-NUMA Avoidance**: Avoid cross-NUMA migration for performance-critical actors - prefer same-NUMA migration

**Cross-References:**
- See Section 15.1.2.1 (AArch64 Runtime Integration) for core topology and scheduling details
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for NUMA memory configuration
- See Section 15.1.2.4.1 (Message Delivery During Migration) for message delivery guarantees during migration
- See Section 23.1.3 (CPU Scheduling and Affinity) for scheduling and affinity controls
- See Section 18.2.3.2 (Memory Barrier Instruction Selection Strategy) for NUMA-aware barrier selection

#### 15.1.2.4.1 Message Delivery During Migration

When an actor migrates between cores, message delivery guarantees ensure correct actor semantics and message ordering.

**Message Queue Preservation:**

During actor migration, the actor's message queue is preserved:

1. **Queue Transfer**: The message queue is atomically transferred from source core to target core
2. **Queue Integrity**: All messages in the queue remain intact during migration
3. **No Message Loss**: No messages are lost during migration - all queued messages are preserved
4. **Atomic Transfer**: Queue transfer is atomic - messages are either all on source core or all on target core, never split

**FIFO Ordering Guarantees:**

Message ordering is preserved across migration:

1. **Pre-Migration Messages**: Messages already queued when the migration takes effect, at a dispatch boundary, move with the queue and are processed on the target core, in their original order
2. **Migration Messages**: Messages received during migration are queued and processed after migration completes
3. **Post-Migration Messages**: Messages received after migration completes are processed in order
4. **FIFO Preservation**: The relative order of all messages is preserved across migration

**Message Delivery Atomicity:**

Message delivery operations are atomic with respect to migration:

1. **Cast atomicity**: A `cast()` operation either completes before migration starts or after migration completes - never during migration
2. **Receive Atomicity**: A `recv()` operation processes messages atomically - either all messages from a batch or none
3. **Migration Barrier**: Migration acts as a barrier - no message operations occur during the migration window

**Migration Window:**

The migration window is the period during which an actor is transitioning between cores:

1. **Window Start**: Migration window begins when the runtime starts a move the program requested
2. **Window Duration**: Migration window duration is typically 1-20 microseconds (depends on NUMA topology)
3. **Window End**: Migration window ends when actor is fully operational on target core
4. **Message Handling**: During migration window, incoming messages are queued but not processed

**Example: Message Delivery During Migration**

```silica
// Actor A casts messages to Actor B
cast(actor_b, msg1)  // Delivered before migration
cast(actor_b, msg2)  // Delivered before migration

// The program calls migrate_actor(actor_b, 3) (migration window starts)
// Migration occurs (1-20 microseconds)

cast(actor_b, msg3)  // Queued during migration, delivered after migration completes
cast(actor_b, msg4)  // Delivered after migration completes

// Actor B processes messages in order: msg1, msg2, msg3, msg4
```

**Cross-Core Message Delivery:**

When messages are sent from one core to an actor on another core:

1. **Cross-core cast**: `cast()` operation may complete before message reaches target core
2. **Message Routing**: Runtime routes messages to correct core based on actor's current location
3. **Location Tracking**: Runtime tracks actor location and updates routing when migration occurs
4. **Delivery Guarantee**: Messages are guaranteed to reach the actor regardless of migration timing

**Migration and Message Ordering:**

Actor migration preserves message ordering semantics:

1. **Per-Actor Ordering**: Messages to a single actor maintain FIFO order across migration
2. **Cross-Actor Ordering**: Messages between different actors maintain ordering relative to synchronization points
3. **Happens-Before**: Migration preserves happens-before relationships established by message passing

**Error Handling:**

If migration fails:

1. **Migration Rollback**: Actor remains on source core, migration is rolled back
2. **Message Queue**: Message queue remains on source core, no messages are lost
3. **No Automatic Retry**: The runtime does not retry; the actor stays pinned to its source core, and retrying is the program's decision
4. **Error Reporting**: A failure detected when the move is requested is returned as the error atom from `migrate_actor()`. A move that fails when it takes effect, after `:ok` was returned, leaves the actor pinned to its source core

**Cross-References:**
- See Section 16.1.3 (Message Ordering) for general message ordering guarantees
- See Section 15.1.2.4 (Message Delivery During Migration) for migration performance characteristics
- See Section 18.1.1 (Actor Message Ordering) for happens-before relationships

#### 15.1.3 Supervisor Notification

**Supervisor Registration:** When an actor terminates, for any of the reasons in §15.1.2.3, its owning runtime-managed supervisor, if any, is notified through the supervision ingress.

**Supervisor Semantics:**
- A supervisor is a runtime-managed process referenced by `supervisor_ref`
- When a supervised actor terminates, the runtime enqueues a structured notification on the supervisor ingress
- The runtime-owned supervisor behavior inspects the termination reason and applies restart, removal, termination, or escalation policy
- This enables supervisor trees and fault tolerance (OTP-style supervision)

**Supervisor Specification:** Full details of supervisor registration, failure notification delivery, the high-priority supervision ingress, restart protocols, and the required `Supervisor` trait are specified in **§15.4 Supervision and Fault Tolerance**. A supervisor can also forward a report of every child exit to a report sink actor (§15.4.10.5).

**Root actors.** An actor or supervisor that has no supervisor, such as a root supervisor started by `main`, writes the line `[silica] root actor exited (no supervisor)` to standard error (the console, on a board such as the ESP32-S3), in addition to any failure report, when it is ended by `stop_self`, `remove_actor` or `kill_abnormal`; a root supervisor also writes it when it ends because it exceeded its restart intensity (§15.4.13.2) or a restart found a child's name already taken (`:duplicate_child_id`). A root actor that fails where it stands (`fail_self`, a language error, a memory fault or any other failure of its own) gets its failure report and no line. When a `FailureReporter` is registered the line is written before the report is handed over, because the reporter may end the program; otherwise it follows the report.

#### 15.1.4 Actor Identity
Each actor has a unique identity. The built-in function `self()` returns the current actor's reference:

```
self() -> actor_ref                       proc[concurrency]
actor_id(ref: actor_ref | dangerous_actor_ref | device_actor_ref | supervisor_ref) -> uint64
                                          proc[concurrency]
```

The `actor_ref` type is a primitive type (like `int` or `boolean`), representing a reference to an actor. An `actor_ref` denotes its actor by the actor's **identity**.

**Identity value (normative).** Every actor's identity is a **64-bit value**, fixed for the actor's lifetime and never reused while the program runs:

| Bits | Field | Meaning |
|------|-------|---------|
| High 32 | **Position** | The spawner that numbered the actor |
| Low 32 | **Child number** | The number that spawner gave the actor |

`actor_id` returns the value, for printing, hashing, and putting on the wire. It is conventionally printed as `<position.child_number>`. A distribution layer carries it as two 32-bit fields; for example, the BEAM distribution protocol's id and serial.

**On the wire (§16.4).** An `actor_ref` encodes as the identity word split into its two 32-bit fields,
child number then position, with the program's node name and creation (`nonode@nohost` and 0 for a
standalone program; the ETF binding writes `NEW_PID_EXT`). It decodes only when the node name and creation
are this program's; any other is `:foreign_actor`. `actor_ref_bits` and `actor_ref_of_word` are the pure
conversions between a reference and its word.

**Positions.** A position identifies a **spawner**: a supervisor, any other actor that spawns actors, or the program's `main` (which is not an actor).

- The compiler numbers the positions of every spawner visible in the program at build time, in tree order.
  - Position 0 belongs to `main`.
  - Root supervisors, which `main` starts with `spawn_registered_supervisor`, take the next positions. A root supervisor is addressed by its registered name as well as by its position.
- A spawner that starts other spawners at run time owns a **block of positions**. The compiler sizes the block at build time. A spawner that is itself started at run time receives a slice of its parent's block, for any spawners it starts in turn.
- A spawner hands out positions only from its own block. No counter is shared between actors.
- A spawner's position is **stable across its restarts**.

**Implementation status (2026-10-12).** The compilers do not yet number positions at build time. Position 0 is `main`'s, and root supervisors started from `main` take 1, 2, … in start order, as above. Every other spawner takes the next free position from one run-time counter at its first spawn, so positions below the root supervisors depend on run-time order, and a spawner's restarted children take fresh positions when their supervisor restarts. Identity, equality, order, and dead-reference behaviour are otherwise as this section specifies. Build-time positions remain the specified design.

**Child numbers.** A spawner numbers the actors it spawns from 0 upward and never reuses a number.

- A restarted child gets the spawner's next number, so it has a new identity.
- When a spawner is itself restarted, its numbering **continues**. Its supervisor keeps the high-water mark in the spawner's child-table row and hands it back on restart (§15.4.12.1).

**Exhaustion.** A spawner can run out of child numbers (2^32) or of positions in its block. When either happens, its next spawn fails and the spawner fails with `failure_reason` `(:explicit, :identity_exhausted)`. For a supervisor, that is handled like a breach of its restart intensity (§15.4.13.2).

**Equality and order.** `==`, `!=`, `<`, `<=`, `>` and `>=` are defined on each actor reference type (§4.5.1). They compare identities as the pair (position, child number).

- Two references are equal exactly when they denote the same actor.
- A reference to an actor that has ended **never equals** a reference to a live actor.
- Sending to such a reference behaves as §16.1 specifies. The runtime must never read the ended actor's released memory to do so.

**Named actors** compare by identity, never by name. A name is only a lookup (§20.3.1). When a supervised child registered under a name is restarted, the name refers to the new actor, and the new actor's identity differs from the old one's.

A call to an identity built-in with the wrong number of arguments is **E2005**, and an argument or result of the wrong type is **E2003**.

### 15.2 Actor Behavior Functions

#### 15.2.1 Behavior Function Signature
Behavior functions transform messages and state. The function signature contains only the parameter and return types; effects are declared in the sequence block:

```silica
fn counter(msg: { command: string, reply_to: actor_ref }, state: int64) -> int64 {
    sequence proc[concurrency]
        result: int64 <- case msg of {
            {command: "increment", reply_to} -> state + 1,
            {command: "get", reply_to} -> {
                // Cast response back to the requester
                cast(reply_to, { result: state } impl ActorMessage {});
                state
            },
            {command: "reset", reply_to} -> 0
        };
    produces
        pure result
    end
}
```

#### 15.2.2 State Encapsulation
Actor state is private and can only be modified by the actor itself:

```
// External code cannot access or modify actor state
actor_ref: actor_ref <- spawn(0, counter, stack_policy(0, :keep_last_message))
// No way to read or write the counter value directly
```

#### 15.2.3 Behavior Hot-Swapping
Actors can change their behavior by returning a different behavior function type (future extension).

### 15.3 Actor Failure and Supervision

#### 15.3.1 Actor Termination
Actors terminate when their behavior function cannot handle a message:

```
fn fragile_behavior(msg: string, state: unit) -> atom proc[concurrency] {
    case msg of
        "quit" -> // terminate actor (no return)
        other -> return ()  // continue
    end
}
```

#### 15.3.2 Failure Isolation
Actor failures don't affect other actors:

```
actor1: actor_ref <- spawn((), fragile_behavior, stack_policy(0, :keep_last_message))
actor2: actor_ref <- spawn((), robust_behavior, stack_policy(0, :keep_last_message))

cast(actor1, "quit")    // actor1 terminates
cast(actor2, "ping")    // actor2 continues normally
```

### 15.4 Supervision and Fault Tolerance

> **Status**: This section expands the stubs at §15.1.3 and §16.2.7.
> Sections marked **[DEFERRED]** are formally left open for a future revision.
> Conflicts with other parts of the specification are called out in §15.4.16.

---

The supervision built-ins have the placement rules (**E2091**) and the argument rules (E2005, E2003) of §15.1.1.3.

#### 15.4.1 Overview

Silica provides BEAM-like actor crash containment in a compiled, native binary runtime:

- A failure in one actor must not crash or corrupt other actors.
- "Let it crash" semantics apply at the actor level.
- The system continues execution after an actor failure, subject to the containment gate (§15.4.4).
- No VM is involved: Silica compiles to native binaries.
- The language is functionally pure and memory-safe by construction.
- Crash containment uses the hardware memory protection the target offers, and is only as strong as that hardware (§15.4.3.2, §15.4.13.5). Primary target architecture: AArch64, which relies on the ARM Memory Tagging Extension (MTE); x86-64 is also supported, with FFI containment designed around Memory Protection Keys (MPK).

This section specifies:

1. **Crash containment** (§15.4.3–§15.4.7): how native memory faults are converted into actor deaths rather than OS process deaths, and when the whole process must abort instead.
2. **Supervision** (§15.4.8–§15.4.13): how supervisor actors are structured, how failure notifications are delivered, and how restart/shutdown sequences work.

Relationship to other sections:

| Section | Responsibility |
|---------|---------------|
| §15.1.2.2 | Per-actor stacks, growable on demand — the memory isolation substrate |
| §15.1.3 | Supervisor notification stub — expanded here |
| §16 | Standard `call()` / `cast()` message passing — used by orderly supervision paths |
| §15.4 (this section) | Crash containment gate, signal handling, supervision protocol |
| [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) | Outbound FFI wrapper calls, `dangerous_*` modules, cast-mediated workers, sidecar metadata (fault containment at FFI boundary: §15.4.13.5 below) |

---

#### 15.4.2 Definitions

**Actor**: As defined in §15.1 — a unit of concurrent execution with its own dedicated stack (§15.1.2.2), state, mailbox, and behavior function.

**Mutator code**: User program code executing inside an actor's behavior function.

**Trusted runtime**: The native binary runtime that manages actor lifecycle, scheduling, message routing, and global state. The trusted runtime is not part of the Silica language specification; corruption there is unrecoverable.

**Critical runtime section**: Any runtime code that manipulates shared state whose corruption would make the runtime unable to continue:

- Scheduler run queues
- Global allocators
- Actor table / actor registry metadata
- Standard mailbox metadata
- Supervision ingress state (§15.4.9)
- Global allocator state

Faults occurring in a critical section must terminate the entire OS process.

**Containment gate**: The set of conditions (§15.4.4) that must all hold before the runtime attempts non-local recovery of a single-actor fault instead of aborting the process.

**Supervision ingress**: A per-supervisor priority channel for failure notifications, distinct from the supervisor's standard message mailbox (§15.4.9).

**Trap failure path**: An actor failure caused by a hardware-detected memory fault that is recovered via non-local control transfer (`siglongjmp`). The actor's mutator is torn down without running any further user code. The runtime — not the actor — constructs and delivers the exit notification (§15.4.10.1).

---

#### 15.4.3 Memory Safety Model

##### 15.4.3.1 Language Guarantees

- No raw pointers are exposed to user code.
- All references are safe handles.
- Bounds checks are enforced.
- No undefined behavior is expressible in the language.

##### 15.4.3.2 Hardware Guarantees (AArch64)

On AArch64 targets, the runtime enables the Memory Tagging Extension (MTE):

- All allocations are tagged.
- All pointer loads carry a tag.
- A tag mismatch triggers a **synchronous** hardware exception (SIGSEGV or SIGBUS on Linux).

This converts memory misuse from silent corruption into deterministic, containable faults.

##### 15.4.3.3 Consequence

Because the language cannot express undefined behavior and MTE converts misuse to synchronous hardware exceptions, the set of possible faults is closed:

- Most runtime failures are language-level conditions (pattern match failure, out-of-memory, etc.).
- Remaining memory faults appear as synchronous OS signals.
- The signal handler can determine, based on thread-local state, whether the fault occurred in mutator code or in trusted runtime code.

---

#### 15.4.4 Containment Gate

This section specifies when the runtime may attempt **non-local recovery** (continue scheduling other actors in the same OS process after a fault) rather than aborting the process.

**All four conditions must hold**:

1. **Hardware-detected fault**: The fault was delivered as a synchronous OS signal (SIGSEGV or SIGBUS) from a hardware memory protection mechanism (MTE tag mismatch or equivalent), not a software-raised signal and not an asynchronous signal unrelated to memory tagging.

2. **Fault in mutator code**: The fault occurred while the OS thread was executing actor mutator code. The TLS variable `in_mutator` must be `true` and `current_actor` must be non-null at the time of the fault.

3. **Not in a critical runtime section**: The runtime was not executing inside a critical section (§15.4.2) when the fault occurred. If a critical section lock or flag was held at fault time, the fault is uncontainable.

4. **Runtime invariants hold**: After the fault and before recovery, the runtime can verify that structures it needs to continue scheduling and message delivery (actor table, standard mailbox metadata, supervision ingress state, global allocator) were not corrupted by the fault.

**If any condition fails**:
→ Generate diagnostics (actor id, fault address, instruction pointer) and enqueue unwind report for delivery to `FailureReporter` (§15.4.13.4)
→ **End the entire OS process** with a fatal fault report and exit status 70 (§15.4.5.5)

This gate is the native-binary analogue of BEAM's "VM must be intact" rule: recovery is permitted only when the substrate needed to run other actors is known to be sound.

**Scope**: This gate applies only to hardware-delivered signals on the §15.4.5 path. Language-level errors, explicit shutdown, and normal actor termination reach the runtime teardown path (§15.4.10.1) without passing through this gate.

---

#### 15.4.5 Signal Handling

##### 15.4.5.1 Signal Setup

The runtime installs signal handlers at startup:

- `sigaction(SIGSEGV, ...)`, `sigaction(SIGBUS, ...)`, `sigaction(SIGILL, ...)` and `sigaction(SIGFPE, ...)`
- `sigaltstack` to provide an alternate stack for signal delivery to the **host runtime thread** (not the actor's growable execution stack; see §15.1.2.2)

On OS-free targets there are no signals. The runtime installs the processor's exception vectors and, where the
processor has them, data breakpoints over the guard at the end of each fixed stack; an exception taken there enters
the same decision algorithm (§15.4.5.3) with the exception cause in place of the signal number.

##### 15.4.5.2 Signal Handler Requirements

The signal handler must be async-signal-safe:

- **No allocation**: The handler must not call any allocator.
- **No locks**: The handler must not acquire any lock that may be held by interrupted code.
- **No complex runtime logic**: The handler reads pre-established TLS variables and either performs a non-local jump or ends the process with a fatal fault report (§15.4.5.5). It ends the process with `_exit`, never with C `exit()` or `abort()`.
- **Minimal state writes**: Only writes to actor metadata fields that are designated async-signal-safe (fault reason).

##### 15.4.5.3 Signal Handler Decision Algorithm

On delivery of SIGSEGV or SIGBUS:

```
signal_handler(signo, siginfo, ucontext):
    1. Identify the current OS thread.
    2. Read TLS:
         current_actor  → actor_ref or null
         in_mutator     → boolean
    3. Check containment gate (§15.4.4):
         if in_mutator == true
         and current_actor != null
         and not in_critical_section()
         and runtime_invariants_hold():
             record_fault_in_actor_metadata(current_actor, signo, siginfo)
             siglongjmp(current_actor.recovery_point, FAULT_REASON_MEMORY)
         else:
             emit_crash_dump(current_actor, signo, siginfo, ucontext)
             fatal_fault_exit(siginfo, ucontext)      // banner + exit status 70, §15.4.5.5
```

`in_critical_section()` and `runtime_invariants_hold()` must themselves be async-signal-safe. In practice, these are implemented as atomic flag reads set/cleared by the runtime around critical sections.

##### 15.4.5.4 TLS Variables

Each OS thread that executes actor mutator code maintains:

| Variable | Type | Meaning |
|----------|------|---------|
| `current_actor` | `actor_ref` or null | The actor currently executing on this thread, or null if not in an actor |
| `in_mutator` | `boolean` | True only when the thread is executing user (mutator) code inside the behavior function |

`in_mutator` is set to `true` immediately before calling the behavior function and cleared immediately after the call returns or before calling any trusted runtime function.

##### 15.4.5.5 Process-Fatal Reports and Exit Status

A Silica process ends abnormally in exactly one of the following ways. The report and the exit status are the
same on every target, hosted or OS-free; only where the report is written differs (below).

| Class | When | Report (one line) | Exit status |
|-------|------|-------------------|-------------|
| **Fatal fault** | A synchronous hardware exception that is not recovered: the containment gate fails (§15.4.4); the fault is outside any actor, including exhausting the stack of `main`, which is not an actor (§15.1.2.2); the fault is in trusted runtime code; a fault in guarded foreign code (§26) when no actor is current; a fault inside the fault handler itself; or debug mode (§15.4.15.1) | `[silica] fault at 0x<pc>` followed, where available, by ` in <symbol>+0x<offset>`, then `  addr=0x<fault address>` and, on targets with actors, `  actor=0x<actor>  sbase=0x<stack base>  ssize=0x<stack size>` | **70** |
| **Runtime abort** | The runtime detects a condition it cannot continue from: a failed runtime check in `main` (region capacity, buffer validity or bounds, list index, an internal invariant; inside an actor the same failures end the actor instead, with `(:explicit, :region_alloc_failed)`, `:buf_invalid`, `:buf_bounds` or `:list_index`, and reach its supervisor), a resource the runtime cannot obtain, or a containment failure that was not raised by hardware | `[silica] abort: <reason> at 0x<pc>` followed, where available, by ` in <symbol>+0x<offset>` | **71** |
| **Language-level failure in `main`** | A pattern-match or arithmetic failure raised in `main`, which has no supervisor; a `call` from `main` to an ended actor (§16.1.4; a `cast` to one returns `false` and is not a failure); a calling-convention mismatch found at run time (§16.2.6.4) | the failure's atom name (`case_clause`, `badarith`, `actor_not_found`, `language_error`) | **1** |

Rules:

- The runtime never ends a process through C `abort()`, `SIGABRT` (status 134) or the default action of a caught
  signal (status 139). To make that true from the first instruction, the fault handlers are installed by the startup
  code before `main` runs, and a fault raised while the handler itself is running takes a last-resort path that
  writes the fault report line and exits 70 without re-entering the handler.
- A process-fatal path ends the process with the async-signal-safe `_exit` (status 70 or 71), never with C `exit()`,
  which would run exit handlers and flush buffers from inside a signal handler. Statuses 70 and 71 are reserved to the runtime reports above; a `main` that returns 70 or 71 is
  told apart from them by the absence of the report line.
- The report line is all a process-fatal path writes. It runs in a signal or exception handler, where delivering an unwind report through `FailureReporter` (§15.4.13.4) is not possible, so unwind reports belong to actor failures (§15.4.6.4) and are not part of a process-fatal report.
- A failure inside an actor that the containment gate recovers, and every actor exit reason in §15.4.11 (including
  `(:explicit, :reservation_exceeded)`, `(:explicit, :stack_reserve_failed)` and `(:explicit, :thread_limit)`), is delivered through supervision and is
  not a process-fatal report.
- **Where the report goes.** Hosted: the report line is written to standard error and the process exits with the
  status. OS-free: the report line is written to the console as program output, followed by the console's exit
  marker carrying the status; target-specific details (for example an exception cause code) may follow the marker.
- **Fields a target cannot supply are omitted, never invented.** The symbol needs a runtime symbol lookup and
  symbol sizes; the actor fields need an actor runtime. Addresses differ from run to run and between targets, so
  tools that compare reports treat every `0x` value as opaque.

The mechanisms each target uses to meet this contract are described in
[runtime_failure_reporting.md](runtime_failure_reporting.md) (non-normative).

---

#### 15.4.6 Actor Execution and Recovery Mechanism

##### 15.4.6.1 Recovery Setup

Before executing each message handler invocation, the runtime establishes a recovery point:

```
// Runtime internal — not user code
actor_dispatch_one_message(actor, state, message, behavior):
    save_point: sigjmp_buf
    status <- sigsetjmp(save_point, 1)   // save signal mask
    if status == 0:
        actor.recovery_point <- save_point
        set_tls(in_mutator, true)
        result <- behavior(message, state)
        set_tls(in_mutator, false)
        handle_normal_result(actor, result)
    else:
        // Arrived here via siglongjmp from signal handler
        set_tls(in_mutator, false)
        set_tls(current_actor, null)
        handle_actor_crash(actor, status)
```

##### 15.4.6.2 Outcomes

| Outcome | Description |
|---------|-------------|
| Normal return | `behavior` returns `(:reply, ...)` or `(:no_reply, ...)`. Runtime processes the result and loops. |
| Trap path | `siglongjmp` fires. Actor is marked dead. Runtime resumes scheduling other actors. |

An actor never resumes execution after a trap. Its stack is reclaimed and its mailbox is dropped.

##### 15.4.6.3 Stack Lifecycle

Each message handler invocation is a finite call on the actor's dedicated stack (§15.1.2.2). When `behavior` returns normally, the runtime resets the stack pointer for the next message. When the actor dies (trap or orderly), the runtime reclaims the entire stack.

##### 15.4.6.4 Stack Unwinding for Diagnostics

When any error causes an actor to terminate, the runtime **must** unwind the actor's call stack and produce a structured failure report before the stack is reclaimed. This report is delivered to the root `FailureReporter` actor via `handle_report` (§15.4.13.4) using **asynchronous delivery** onto that actor—the runtime **does not** synchronously invoke `handle_report` from the dying actor's teardown stack. It is not included in the structured failure notification payload delivered to the supervisor ingress (§15.4.11); the two channels are independent.

**Timing**

| Failure path | When unwinding occurs |
|---|---|
| Trap path | Inside `handle_actor_crash`, after `siglongjmp` returns on the runtime's own stack but before the actor's dedicated stack is reclaimed. The actor stack is intact at this point. |
| Language-level / normal shutdown | During the runtime's orderly teardown path, before the stack is reclaimed. |

On both paths the unwind is performed entirely by the trusted runtime; no user code runs.

**Frame Table**

The Silica compiler emits a **Silica Frame Table (SFT)** alongside each compiled module. The SFT records, for each instruction range:

- The enclosing function name (fully qualified: `module@function/arity`)
- The source file path and line number
- The frame size (bytes used on the actor stack at that point)
- The return address slot offset within the frame

The runtime uses the SFT — not DWARF — as the primary unwinding source. The SFT is always present in both debug and release builds. DWARF debug information, if present, may supplement the SFT with local variable values in debug mode.

**Unwind Report Format**

The report is a self-contained text block designed to be both human-readable and parseable by an LLM or automated tool. The format is:

```
=== Silica Actor Failure ===
actor_id:     <integer id>
agent_type:   <atom>
behavior:     <module>@<function>/<arity>
message_seq:  <monotonic message counter for this actor>
reason:       <failure_reason atom> [— <supplemental detail>]
fault_addr:   <hex address>  (trap path only; omitted on orderly path)

stack_trace:  (most recent call first)
  [0]  <module>@<function>/<arity>
       at <source_file>:<line>
  [1]  <module>@<function>/<arity>
       at <source_file>:<line>
  ...
  [N]  <runtime dispatch frame — omitted from user-visible trace>

supervisor:   <actor_id> (type: <agent_type>) | none

region_dumps:
  [0]  region:<id>  <n> bytes captured of <total> bytes  [MTE tags included]
       0000:  01 02 03 04 05 06 07 08  09 0a 0b 0c 0d 0e 0f 10  |................|  [tags: 5 5 5 5 5 5 5 5]
       0010:  ...
  [1]  region:<id>  <n> bytes captured of <total> bytes  [MTE tags included]
       ...
=== End Silica Actor Failure ===
```

Rules:

- Every labeled field appears on its own line with a fixed-width label followed by `:` and two spaces.
- Each stack frame occupies two lines: the `[N]  module@fn/arity` line and an indented `at file:line` line.
- The `[runtime dispatch frame]` sentinel marks the boundary between user frames and runtime internals; the runtime frames themselves are not shown.
- `reason` is one of the variants of the inline sum type defined in §15.4.11.2: `:normal | :language_error | :memory_fault | (:explicit, atom) | :foreign_fault | :noproc | :limit_reached | :unknown` (`:limit_reached` appears in a `DOWN` message when the target is at its watch limit (§15.4.8.7); `:noproc` appears in a `DOWN` message and as the explicit reason `(:explicit, :noproc)` of an actor whose `link` target had already ended (§15.4.8.5)).. A dash-separated detail string may follow for additional context (e.g. `memory_fault — MTE tag mismatch at 0x0000_7fff_dead_beef`).
- `fault_addr` is present only on the trap path; it is omitted (not shown as zero) on the orderly path.
- `region_dumps` appears only when `FailureReporter.region_dump_limit()` returns a value greater than zero (§15.4.13.4). One entry per region handle the actor held at time of death. Each entry shows up to `region_dump_limit()` bytes. Where the target has memory tagging (AArch64 with MTE), the tag for each 16-byte granule is appended as `[tags: N N N ...]` (one nibble per granule, decimal). Where it has none (x86-64) the tag annotation is absent.
- The delimiters `=== Silica Actor Failure ===` and `=== End Silica Actor Failure ===` are literal strings, enabling reliable extraction from log streams.

**Implementation status (2026-10-16, updated 2026-10-24).** The runtimes write a shorter report than the format above, the same on every target apart from the pointer spelling:

```
=== Silica Actor Failure ===
actor_id:        <decimal identity>
agent_type_atom: <atom index of the agent type; 0 for a root actor>
reason:          <failure reason, e.g. :language_error — integer division by zero, (:explicit, :killed)>
reason_tag:      <number of the failure reason>
supervisor_acb:  <pointer; 0x0, (nil) or 0x00000000 when the actor has no supervisor>
call_stack:
  #0  <behavior symbol, or <unknown behavior>>
  #1  _actor_thread_main
=== End Silica Actor Failure ===
```

`actor_id` is the actor's 64-bit identity (§15.1.4) printed in decimal. `reason` (added 2026-10-24) is the failure reason in readable form; the dash is U+2014 and the detail text after it appears only where the runtime knows the cause (`integer division by zero`, `no case arm matched`); an atom that the runtime's copy of the atom table does not hold prints `:unknown`. Implemented on all four targets (trial `failure_reason_line_addition`); verified on the Mac, Linux verification in progress, ESP32-S3 board run pending. **Status 2026-11-18:** superseded; `failure_reason_line_addition` has `.linux_aarch64.ascomp`, `.linux_x86_64.ascomp` and `.esp32_s3.ascomp` goldens and is not in the ESP32-S3 skip list (`trials/targets/ESP32-S3_raw.skip`; only the STM32 skip list names it), and the Linux and ESP32-S3 whole-tree runs were green (`f81d3e136e`, 2026-11-04; board runs `029447ad31`, 2026-11-07, and `978f663e08`, 2026-11-12), as runtime_failure_reporting.md records. `reason_tag` is the runtime's code for the failure reason; the codes are 0 for `:normal`, 2 for `:language_error` (division by zero, no case arm matched, and the convention-mismatch, name-taken and misuse sites), 3 for `:memory_fault` (a board CPU exception in an actor), 4 for every `(:explicit, atom)` reason (including `(:explicit, :killed)` from `kill_abnormal` and from a `shutdown` of 0, `(:explicit, :shutdown)` from a `shutdown` above 0, and `(:explicit, :actor_not_found)`) and 5 for `:foreign_fault`. Tag 1 is no longer written; before 2026-10-23 it meant `(:explicit, :killed)`. The report has no source file or line, no `behavior` or `message_seq` field, and no `supervisor:` line. The root supervisor's own report is recognised by a null `supervisor_acb` and the frame `#0  <unknown behavior>`. The hosted runtimes append a `=== Region Dump ===` block per held region when the reporter's `region_dump_limit()` is above zero. The fault line of a process-fatal report (§15.4.5.5) prints the current actor's control-block address in `actor=0x…`, not its identity. The format above, with source file and line, `behavior`, `message_seq`, a `supervisor:` line and the MTE tags, remains the design and is what a conforming report will carry; the short form printed today is described, with the runtime symbols that print it, in [runtime_failure_reporting.md](runtime_failure_reporting.md) §7.

**Example**

```
=== Silica Actor Failure ===
actor_id:     42
agent_type:   :counter_worker
behavior:     counter_module@counter_handler/2
message_seq:  17
reason:       memory_fault — MTE tag mismatch at 0x0000_7fff_dead_beef
fault_addr:   0x0000_7fff_dead_beef

stack_trace:  (most recent call first)
  [0]  counter_module@process_value/1
       at src/counter_module.silica:87
  [1]  counter_module@counter_handler/2
       at src/counter_module.silica:42
  [runtime dispatch frame — omitted]

supervisor:   7 (type: :root_supervisor)
=== End Silica Actor Failure ===
```

**Debug vs Production**

| Mode | Frame detail | Local variables |
|------|-------------|-----------------|
| Debug | Full (all frames, file + line always) | Yes, if DWARF present |
| Production | Full (SFT always present) | No |

In both modes the report is always produced; there is no configuration to suppress it. A failure with no diagnostic output is a runtime defect.

**Delivery**

All unwind reports are **semantically** delivered to the root `FailureReporter` actor (§15.4.13.4): the runtime produces the formatted report string (and optional region-binary attachments per §15.4.13.6) and **`handle_report` is invoked only on the `FailureReporter` actor's OS thread** when that actor is scheduled. The trusted runtime achieves this by **enqueueing** a bounded handoff message to that actor immediately after composing the textual report—not by calling `handle_report` synchronously from the dying actor's teardown path or from supervisor restart logic. Enqueue failure or policy overflow falls back per §15.4.13.4. The `FailureReporter` implementation decides the final destination **after** invocation (stderr, file, remote sink, etc.). There is no special case for root actors vs. supervised actors — every report takes the same path.

There is no separate "runtime log" destination. The report travels with the failure notification or goes to stderr; it is not emitted to any third channel.

---

#### 15.4.7 Memory Isolation

##### 15.4.7.1 Per-Actor Stacks

Actor stacks are isolated by construction (§15.1.2.2). One actor's mutator cannot address another actor's stack without going through the runtime's message-passing mechanism. MTE tags enforce this at the hardware level.

Stacks grow on demand; there is no fixed limit that triggers a classical "stack overflow" fault. If host memory is exhausted, the result is an out-of-memory condition on the growth path — a resource failure handled separately from a tag-mismatch trap.

##### 15.4.7.2 Guard Pages and MTE for Other Memory

Guard pages and MTE tag mismatches are the primary mechanism for containing overruns in **bounded** memory (region-backed buffers, runtime metadata, fixed allocations). These complement flexible actor stacks and are the mechanism that makes §15.4.4 containment possible for those faults.

##### 15.4.7.3 Message Passing and Ownership

Messages passed between actors must be values that the runtime can safely copy or move into a recipient's mailbox:

- **Copy semantics** (preferred): plain data values copied at send time; sender and receiver are fully independent.
- **Buffers**: a `buf(...)` is not a message part and is never sent (§12.1.6).
- **Region handles**: moving a region handle via a message transfers ownership (§15.1.1.1). The sender loses access after the send.

Values that cannot be safely transferred (e.g. certain unresolved region handles) must be represented as a summary or redacted form in messages. For failure payloads specifically, region handle contents are captured as binary dumps by the runtime before region reclamation and handed to **`handle_report`** alongside the textual report (**asynchronous delivery**, §15.4.13.4–§15.4.13.6); region handles themselves are never placed in failure notification fields.

---

#### 15.4.8 Supervisor Actors

##### 15.4.8.1 Runtime-Managed Supervisors

A **supervisor** is a runtime-managed Silica process created only by `spawn_registered_supervisor(...)` (§15.1.1). A supervisor implementation module uses the required `Supervisor` trait (§15.4.13) to provide `init/1`, which returns restart policy and initial `child_spec` values. The programmer does **not** provide or modify the supervisor behavior function.

The runtime-owned supervisor behavior accepts only the fixed supervisor-maintenance protocol (§15.4.8.3), maintains the supervisor child table (§15.4.13.3), receives child-exit notifications through the supervision ingress (§15.4.9), and applies restart policy (§15.4.12).

The source-level handle for a supervisor is `supervisor_ref`, distinct from `actor_ref`. A `supervisor_ref` is not accepted by ordinary `call()` or `cast()`. Supervisor maintenance is synchronous and explicit through `call_supervisor(supervisor_ref, SupervisorMessage)`, which returns the concrete record type specified in §15.4.8.3.

A supervisor may itself be a child of another supervisor through that parent supervisor's `child_spec` table. Ordinary actors do not become supervisors by implementing actor behavior; supervisor identity comes from `spawn_registered_supervisor` and the `supervisor_ref` it returns.

##### 15.4.8.2 Single Supervisor Per Child

Each child actor has **at most one** supervisor — the runtime-managed supervisor that spawned it from a `child_spec` returned by `init/1` or accepted through `call_supervisor(..., { op: :add_child, ... })`. This simplifies failure delivery addressing and matches the single-parent supervision tree model (cf. OTP).

An actor that has no supervisor is a **root actor**. When a root actor dies, its unwind report (§15.4.6.4) goes to the `FailureReporter` like every other report, and falls back to stderr only when no `FailureReporter` is running (§15.4.13.4).

##### 15.4.8.3 Supervisor Maintenance Calls

Supervisor maintenance is performed by sending a fixed message protocol to the runtime-owned supervisor behavior:

```silica
call_supervisor(supervisor_ref, SupervisorMessage) -> {
    tag: :child_started | :ok | :children | :count | :child_info | :error,
    child: actor_ref,
    status: atom,
    children: List[
        {
            id: atom,
            agent_type: atom,
            child: actor_ref,
            restart: :permanent | :temporary | :transient
        },
        mem(normal)
    ],
    count: int64,
    child_info: {
        id: atom,
        agent_type: atom,
        child: actor_ref,
        restart: :permanent | :temporary | :transient
    },
    error: atom
} proc[concurrency]
```

`call_supervisor` has one concrete, non-polymorphic return type. The return type is not inferred from the `SupervisorMessage` variant.

```
SupervisorMessage =
    { op: :add_child, child: child_spec }
  | { op: :remove_child, id: atom }
  | { op: :restart_child, id: atom }
  | { op: :terminate_child, id: atom }
  | { op: :terminate_actor, child: actor_ref }
  | { op: :which_children }
  | { op: :count_children }
  | { op: :get_child, id: atom }
  | { op: :set_report_sink, sink: actor_ref }
```

The expected replies are:

| Message | Successful reply |
|---------|------------------|
| `{ op: :add_child, child: child_spec }` | `{ tag: :child_started, child: actor_ref, ... }` |
| `{ op: :remove_child, id: atom }` | `{ tag: :ok, status: :removed, error: :ok, ... }` |
| `{ op: :restart_child, id: atom }` | `{ tag: :child_started, child: actor_ref, error: :ok, ... }` |
| `{ op: :terminate_child, id: atom }` | `{ tag: :ok, status: :terminated, error: :ok, ... }` |
| `{ op: :terminate_actor, child: actor_ref }` | `{ tag: :ok, status: :terminated, ... }` |
| `{ op: :set_report_sink, sink: actor_ref }` | `{ tag: :ok, status: :sink_set, ... }` |
| `{ op: :which_children }` | `{ tag: :children, children: List[child_info, mem(normal)], ... }` |
| `{ op: :count_children }` | `{ tag: :count, count: int64, ... }` |
| `{ op: :get_child, id: atom }` | `{ tag: :child_info, child_info: child_info, error: :ok, ... }` |

Any operation can return `{ tag: :error, error: reason_atom, ... }`; `:get_child`, `:restart_child`, `:terminate_child` and `:remove_child` for an unknown id are not that reply (below).

The `op` of a message is one of the nine operations above. A message whose literal `op` atom names none of them is rejected when the program is compiled (E2243 UnknownSupervisorOperation). The operation is chosen from that literal: a message that is not a record literal at the call, or whose `op` is not a literal atom, names no operation the compiler can choose, and the call replies `{ tag: :error, error: :unknown_supervisor_op, ... }` with nothing done.

**`:terminate_actor`** names the child by its actor reference (§15.1.4), not by its `id`. If the row with that reference no longer holds it, because the child has since ended or been restarted, the reply is `{ tag: :error, error: :not_found, ... }` and nothing is terminated. A request aimed at an old reference therefore never reaches that child's replacement. A reference that names no child of the supervisor gets the same reply. The child ends as `:terminate_child` ends it, and a child that names its own reference gets the reply `:terminate_child` gives a child that names its own `id`: `{ tag: :error, error: :language_error, ... }`, with nothing terminated.

**`:get_child`** names the child by its `id`. When a live child has that id, the reply is `{ tag: :child_info, child: <the child>, child_info: { id, agent_type, child, restart }, error: :ok, ... }`. When no child of the supervisor has that id, the reply still has tag `:child_info`, and its `error` is `:not_found`: `child` and `child_info.child` are then the reference that names no actor, and the other fields of `child_info` hold no meaningful value. A program tests `error` before it uses the child (trial `supervisor_unknown_id_addition/get_child_unknown_id`).

**`:restart_child`** names the child by its `id`. When a child of the supervisor has that id, it is stopped if it is running and started again, and the reply is `{ tag: :child_started, child: <the new child>, status: :ok, error: :ok, ... }`. When no child of the supervisor has that id, nothing is stopped or started; the reply still has tag `:child_started` and status `:ok`, and its `error` is `:not_found`: `child` is then the reference that names no actor. A program tests `error` before it uses the child (trial `supervisor_unknown_id_addition/restart_child_unknown_id`). A restart that starts no child for another reason (the child's registered name is held by another actor) gives the same reply. A child that names its own `id` gets `{ tag: :error, error: :language_error, ... }`, with nothing restarted.

**`:terminate_child`** and **`:remove_child`** name the child by its `id`. When a child of the supervisor has that id, it is stopped and the reply is `{ tag: :ok, status: :terminated, error: :ok, ... }` (`status: :removed` for `:remove_child`). When no child of the supervisor has that id, nothing is stopped; the reply keeps tag `:ok` and its status (`:terminated` or `:removed`), and its `error` is `:not_found`. A program tests `error` to learn whether a child was stopped (trials `supervisor_unknown_id_addition/terminate_child_unknown_id` and `remove_child_unknown_id`). `:not_found` means that no live child holds the id, so a child that has already ended or been stopped is no longer a child for this purpose: a second `:terminate_child` of the same id, and a `:remove_child` after a `:terminate_child`, answer `:not_found`, as `:get_child` does (trial `supervisor_unknown_id_addition/terminate_child_twice_not_found`). A child that names its own `id` gets `{ tag: :error, error: :language_error, ... }`, with nothing stopped.

**Stopped children are reported.** A child that `:terminate_child`, `:terminate_actor`, `:remove_child` or `:restart_child` stops while it is running ends with reason `:normal`, and its death reaches the FailureReporter like any other (§15.4.13.4): one report per stopped child, including every child of the group that `:restart_child` stops under `:one_for_all`. Such an exit is the operation's own and is not reported to a report sink (§15.4.10.5). An operation that stops nothing (an `id` or reference that names no live child, a child that names itself) produces no report (trials `supervisor_operation_reports_addition`).

**`:set_report_sink`** names the actor that receives this supervisor's exit reports (§15.4.10.5).

**Implementation status (2026-11-28).** Every operation is implemented. `:terminate_actor` is in the type checker, the SIR lowering, the five emitters and their runtimes (trials `supervisors_addition/working_terminate_actor_*`); the `supervisors_addition` suite passes with it on apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw and STM32-L476RG_raw. A row is matched by the identity of the child it holds (§15.1.4), after the exits already in the supervision ingress are handled (§15.4.9.4). The exit it causes is the operation's own, as `:terminate_child`'s is, and is not reported to a report sink (§15.4.10.5). The compile-time rejection of an unknown `op` (E2243) has the trials `error_enforcement_addition/supervisor_unknown_op_*`. `:set_report_sink`, with the report sink of §15.4.10.5, is implemented on all targets (trials `supervisor_exit_reports_addition`): it answers `{ tag: :error, ... }` when `sink` names no live actor or a call-only one. `:get_child` finds a child by its `id` (trials `supervisors_addition/phase_d_protocol_restart_and_lookup`). `:restart_child` and `:get_child` for an id that names no child answer error `:not_found` on all five targets (trials `supervisor_unknown_id_addition`). `:terminate_child` and `:remove_child` for an id that names no child answer error `:not_found` on all five targets.

There is no `cast_supervisor`, and `cast(supervisor_ref, ...)` is invalid. `call(supervisor_ref, ...)` is invalid; ordinary actor `call()` accepts `actor_ref`, not `supervisor_ref`.

##### 15.4.8.4 Exit Propagation

A link between two ordinary actors is bidirectional (§15.4.8.5), and a link never ends a supervisor. A supervisor traps exits in the sense that a child's exit reaches it as a notification (§15.4.9) and never ends it. This does not let a child supervisor outlive its parent: when a supervisor ends, for any reason, it first shuts down all of its live children by the protocol of §15.4.12.2, and a child supervisor stops its own subtree before it ends. Each child's registered names are freed before the parent learns of the exit and may restart it. A subtree therefore never outlives the supervisor that started it.

##### 15.4.8.5 Post-Spawn Linking (`link`, `unlink`)

```
link(target: actor_ref)   -> :ok  proc[concurrency]
unlink(target: actor_ref) -> :ok  proc[concurrency]
```

`link` establishes a bidirectional link between the calling ordinary actor and `target` after both are already running. When one of the two actors ends for a reason other than `:normal`, the other is ended with the same reason (rules below). This is an actor-linking primitive, not the public supervisor child-creation path. `unlink` removes the link between the calling actor and `target`.

**Rules**:

- A link is symmetric: there is one link per pair of actors, whichever of the two asked for it. `link` is idempotent: calling it multiple times between the same pair of actors has the same effect as calling it once. One `unlink`, from either actor, removes it.
- `unlink` of an actor the caller is not linked to does nothing and answers `:ok`. `link` to oneself does nothing and answers `:ok`.
- If `target` has already ended when `link` is called, the calling actor ends at once with `failure_reason` `(:explicit, :noproc)`; it does not silently succeed.
- `unlink(target)` removes the link between the caller and `target` if there is one, and answers `:ok`. It does nothing if there is none. Either side of a link may call it.
- `link` and `unlink` may only be called from within an actor behavior function. A call in `main` or in a plain function, even one that only a behavior calls, is a compile error, E2091.
- Supervisor-owned children are created from `child_spec` rows. Their exit notifications are routed to the owning supervisor's supervision ingress (§15.4.9). Ordinary `link` does not add a child table row and does not make the target supervised by the caller.
- When a linked actor ends with the reason `:normal`, the other actor is not ended and the link is removed. This includes an actor that its supervisor stopped with `:terminate_child` or `:terminate_actor` (§15.4.8.3), which ends with `:normal`.
- When a linked actor ends with any other reason, the other actor is ended with that same `failure_reason`. It is ended at its next dispatch boundary, before the user messages already queued for it. It then ends like any actor that failed with that reason: its supervisor is notified and applies its restart policy, monitors on it fire (§15.4.8.6), and its own links are followed.
- A supervisor is never ended by a link.
- There is no exit-trapping form of a link for ordinary actors: a link exit is never delivered to a behavior as a message.

**Implementation status (2026-11-29).** `link` and `unlink` are implemented on apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw and STM32-L476RG_raw (trials `links_addition/*`; the E2091 rule is covered by `error_enforcement_addition/link_in_main_trial`, `link_in_plain_function_trial` and `unlink_in_main_trial`). The following points are as implemented and await confirmation; they are not yet rules of the language:

- `link` called from `main` (or from a plain function that is not an actor behaviour) is rejected at compile time with E2091 ("link may only be called from within an actor behavior function").
- The runtime keeps no general-heap memory of its own for links and has no fixed table or built-in bound. The bookkeeping lives in each actor's own state area and is released with the actor or when the link ends; the messages that carry the changes are held the way all messages are. When an actor's memory cannot hold another half, that actor fails with `(:explicit, :reservation_exceeded)` if the program lowered its reservation, otherwise `(:explicit, :out_of_memory)` on the hosts; on the boards it fails with `(:explicit, :out_of_memory)`.
- A failing actor's link exits are sent before its exit notice and its failure report.
- A `link` to a target at its watch limit (§15.4.8.7) is refused: no link exists, the caller is not ended, and it receives `(:link_refused, actor_ref, :limit_reached)` in its mailbox.
- A linked peer ends when it takes the exit message at its next dispatch boundary; casts to it succeed until then.
- `state_area_bytes()` includes the actor's halves.
- When an actor's state area has no room above its edge at the call, its own half is added at its next dispatch boundary.
- Trials: `links_addition`, `failure_reason_values_addition`; the memory an ended actor returns is covered by `actor_end_memory_addition` (hosts) and `state_copy_exhaustion_addition` (boards).

`link`, `monitor` and `demonitor` are actor intrinsics. A module function or export with one of these names is **E1068**; rename it.

##### 15.4.8.6 Monitors (`monitor`, `demonitor`)

```
monitor(target: actor_ref) -> monitor_ref  proc[concurrency]
demonitor(ref: monitor_ref) -> :ok         proc[concurrency]
```

A monitor is a **unidirectional** observation: the monitoring actor is notified when the monitored actor dies, but the reverse is not true. The monitored actor is unaffected if the monitoring actor dies.

`monitor_ref` is an opaque, non-transferable handle valid only in the actor that created it.

**`monitor` rules**:

- Returns a `monitor_ref` immediately.
- If `target` has already ended when `monitor` is called, one `DOWN` message with `failure_reason: :noproc` is delivered to the calling actor's standard mailbox. It is delivered once the runtime has recorded that the actor has ended, which may be shortly after the `monitor` call returns; it is not guaranteed to be in the mailbox when `monitor` returns.
- When `target` subsequently dies, the runtime delivers a `DOWN` message to the monitoring actor's **standard mailbox** (not the supervision ingress).
- If the monitoring actor handles only calls (it has no cast handling, §16.2.6.4), the `DOWN` message is delivered through its call handling: the runtime runs the behavior with the message as it does for a call made by the runtime, and discards the reply.
- There is no internally defined bound on the number of monitors on any target. The number is limited only by the memory of the actors that hold them (see **Implementation**, below); when an actor's memory runs out, it fails with the reason its state area reports.
- Multiple monitors on the same target are independent: each produces its own `DOWN` message and has its own `monitor_ref`.

**`DOWN` message format** (delivered to standard mailbox):

```
(:down, monitor_ref, actor_ref, failure_reason)
```

| Field | Type | Description |
|-------|------|-------------|
| `:down` | atom | Message discriminator. |
| `monitor_ref` | `monitor_ref` | The reference returned by the `monitor` call that established this observation. |
| `actor_ref` | `actor_ref` | The ref of the actor that died. |
| `failure_reason` | `failure_reason` | The exit reason (§15.4.11.2). `:noproc` if the actor was already dead at monitor creation time. |

**`demonitor` rules**:

- Removes the monitor identified by `ref`, so that no `DOWN` message is generated for it afterwards. A `DOWN` message already placed in the watcher's mailbox before `demonitor` ran is not removed and is still received, so a watcher must be prepared to receive a `DOWN` for a reference it has demonitored. The runtime does not filter `DOWN` messages: it delivers every one that was sent.
- The monitored actor stops producing a `DOWN` for `ref` once it has handled the request to remove the monitor. A target that ends before it has handled that request still sends its `DOWN`.
- Safe to call after the monitored actor has already died (idempotent for already-fired monitors).
- A `monitor_ref` is non-transferable. Calling `demonitor` with one that the calling actor did not create returns `:ok` and has no effect.

**Comparison**: two `monitor_ref` values compare with `==` and `!=` only. There is no ordering, no arithmetic and no printing of a `monitor_ref`. Comparing two `monitor_ref` values with any other comparison operator is a compile error, E2003. Comparing a `monitor_ref` with an integer literal is a compile error, E2001.

**Implementation status (2026-11-29).** `monitor` and `demonitor` are implemented on apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw and STM32-L476RG_raw (trials `monitors_addition/*`). As implemented:

- A monitor fires once and is then gone. It does not follow a supervisor restart of the watched actor: a restarted child is a new actor and the monitor on the old one is not carried over.
- An actor stopped by `:terminate_child` or `:terminate_actor` (§15.4.8.3) gives `:down` with `failure_reason` `:normal`.
- `monitor` called from `main` (or from a plain function that is not an actor behaviour) is rejected at compile time with E2091 ("monitor may only be called from within an actor behavior function"), because `main` is not an actor that can receive `:down`.
- Boards report a foreign fault reason as `:unknown`.
- The runtime keeps no general-heap memory of its own for monitors and has no fixed table or built-in bound. The bookkeeping lives in each actor's own state area and is released with the actor or when the watch ends; the messages that carry the changes are held the way all messages are. When an actor's memory cannot hold another half, that actor fails with `(:explicit, :reservation_exceeded)` if the program lowered its reservation, otherwise `(:explicit, :out_of_memory)` on the hosts; on the boards it fails with `(:explicit, :out_of_memory)`.
- A `monitor` on a target at its watch limit (§15.4.8.7) keeps nothing on the target; the watcher receives `(:down, monitor_ref, actor_ref, :limit_reached)` at once.
- A failing actor's `:down` messages are sent before its exit notice and its failure report.
- A `:down` for a call-only watcher is delivered through the watcher's call handling (see the `monitor` rules above).
- `state_area_bytes()` includes the actor's halves.
- `monitor` answers `:down` with `:noproc` if the runtime message for a live target cannot be allocated.
- `demonitor`: a target that ends before it has handled the unwatch still sends its `:down`, so a `:down` can arrive after `demonitor` returned. This is consistent with the rule above that a watcher must be prepared for it.
- When an actor's state area has no room above its edge at the call, its own half is added at its next dispatch boundary.
- Trials: `monitors_addition`, `monitor_values_addition`, `failure_reason_values_addition`; the memory an ended actor returns is covered by `actor_end_memory_addition` (hosts) and `state_copy_exhaustion_addition` (boards).

**Implementation (monitors and links, §15.4.8.5-§15.4.8.8).** Each actor owns its half of every monitor and link in its own state area. A watcher holds the half "I watch B, reference R"; the target holds the half "watched by A, reference R"; a link is one half in each of the two peers. A half is released when it fires, when `demonitor` or `unlink` removes it, or together with its owner. Nothing is shared between actors, and there is no global lock, no fixed table and no built-in bound: the limit is the owning actor's memory. An actor whose state area cannot take another half fails with the reason its state area reports when it cannot grow: on the hosts `(:explicit, :reservation_exceeded)` when the program lowered the reservation, otherwise `(:explicit, :out_of_memory)`; on the boards `(:explicit, :out_of_memory)`.

Every change that reaches another actor (a watch, an unwatch, a link, an unlink, and an actor's end) travels as a runtime message through the other actor's mailbox. The receiving actor's runtime handles it at a dispatch boundary and never shows it to the behaviour. A link exit is placed at the head of the peer's mailbox, so it is the next message the peer takes. The halves survive state compaction under every state policy (`:keep_state_area`, `:shrink_after_compaction`, `:compact_on_request`). Trials: `trials/links_addition`, `trials/monitors_addition`, `trials/monitor_values_addition`, `trials/failure_reason_values_addition`.

##### 15.4.8.7 Watch Limit (`set_actor_watch_limit`)

> **Open decisions:** the shape of a refused link, `(:link_refused, actor_ref, :limit_reached)`; the scope of a limit (one incarnation of an actor). Implemented on all five targets.

```
set_actor_watch_limit(target: actor_ref, limit: int64) -> :ok  proc[concurrency]
```

An actor keeps its half of every monitor on it and of every link it is part of in its own state area (§15.4.8.5, §15.4.8.6). `set_actor_watch_limit` bounds how many of those halves other actors may place on `target`. It is an ordinary builtin (not a keyword); it needs `proc[concurrency]`, may be called from `main` and from an actor (subject to "Who may set the limit" below), and is checked as `(target: actor_ref, limit: int64)`: a wrong argument count is E2005 ("set_actor_watch_limit expects 2 arguments: (target: actor_ref, limit: int64)"), an argument of the wrong type is a type error.

**Who may set the limit.** The caller is checked at the call. The following callers may set the limit of `target`:

- `target` itself, for example `set_actor_watch_limit(self(), n)` in its behaviour;
- the supervisor of `target`, that is the actor named as its parent by `add_child(parent, child)`;
- `main`, only when `target` has no supervisor.

A call by any other caller ends the caller with `:language_error` and changes nothing; when the caller is `main`, which is not an actor, the failure is the language-level failure of §15.4.5.5. A child of a runtime-managed supervisor sets its own limit in its behaviour. On an actor that has ended, the answer is `:ok` for every caller. Trials: `trials/watch_limit_caller_addition`.

- **Counted.** The halves placed by others: the monitors watching `target` plus the links `target` is part of (a link `target` itself asked for with `link` counts too). `target`'s own `link` and `monitor` calls are never refused by its own limit.
- **No limit until the builtin is called.** `limit >= 0` allows at most that many halves; `0` refuses every new monitor and link; a negative `limit` removes the limit. Lowering the limit below the current count removes nothing; it only refuses new requests.
- **Scope.** A limit belongs to one incarnation of an actor: a restarted child has none. Calling the builtin on an ended actor does nothing and answers `:ok`.
- **Order.** The setting travels to `target` as a runtime message and takes effect when `target` reaches it in its mailbox. A monitor or link that the same actor sends after the call arrives after it; from different actors there is no order.
- **A monitor at the limit.** `target` keeps nothing. The watcher receives `(:down, monitor_ref, actor_ref, :limit_reached)` at once, and its own half is dropped when it takes that message, as for every `DOWN`.
- **A link at the limit.** No link exists and the caller is not ended. It receives `(:link_refused, actor_ref, :limit_reached)` (the atom, the target's reference, the reason) in its ordinary mailbox (a call-only actor takes it as it takes a `DOWN`) and keeps running.
- **Atoms.** `:limit_reached` and `:link_refused` join a program's atom table when it calls the builtin.
- **Effect.** A target with a limit keeps nothing for a refused request, so a flood of monitors and links does not grow its state area; trial `watch_limit_addition/flood_does_not_grow_state_area`.

A wrong argument count or kind for `set_actor_watch_limit` is **E2005**.

##### 15.4.8.8 Links vs. Monitors — When to Use Each

**Implementation status (2026-11-29).** Monitors (§15.4.8.6) and links (§15.4.8.5) are implemented on all five targets.

| | Link (`link`) | Monitor |
|---|---|---|
| Direction | Bidirectional | Unidirectional |
| Effect on observer if target dies | Observer also exits with the same reason, unless the reason is `:normal` or the observer is a supervisor | Observer receives `DOWN` message only |
| Effect on target if observer dies | Target also exits with the same reason, unless the reason is `:normal` or the target is a supervisor | None |
| Typical use | Peer failure coupling between ordinary actors | Client observing a server; one-shot `call` with death detection |

---

#### 15.4.9 High-Priority Supervision Ingress

`supervision_ingress_enqueue` called outside an actor behavior function is **E2091** (§15.1.1.3).

##### 15.4.9.1 Motivation

Failure notifications from supervised children must reach the supervisor **ahead of** any accumulated backlog of ordinary `cast` / `call` traffic. Placing failure notifications on the supervisor's standard FIFO mailbox (§16.2.2) risks unbounded delay behind routine messages.

##### 15.4.9.2 Dedicated Ingress Channel

Each supervisor maintains a **supervision ingress** — a separate, bounded-priority queue used by the runtime-owned supervisor behavior. The runtime drains this queue before processing ordinary supervisor-maintenance calls on each scheduling turn.

| Channel | Contents | Priority |
|---------|----------|----------|
| Supervisor call queue | `call_supervisor()` maintenance messages | Normal FIFO |
| Supervision ingress | Child failure notifications | Checked first each turn |

The supervision ingress is a runtime-internal structure. It is not a second "mailbox" that user code can address directly as an `actor_ref` or `supervisor_ref`.

**Note**: This extends the single-mailbox model described in §16.2.2. Supervisors have a runtime-maintained ingress plus their synchronous supervisor-call queue; ordinary actors have only the standard mailbox (see §16.2.2).

##### 15.4.9.3 How the Ingress is Populated

The supervision ingress is populated exclusively by the **trusted runtime** — never by user-level `cast()` calls. When a supervised child dies (for any reason — see §15.4.10), the runtime constructs an exit notification (§15.4.11) and enqueues it directly into the owning supervisor's ingress. No user code in the dying actor participates in this delivery.

The supervisor's runtime-owned behavior processes ingress notifications before ordinary `call_supervisor` maintenance messages.

##### 15.4.9.4 Ordering Guarantee

The runtime guarantees:

- Failure notifications from a child are visible to the supervisor runtime before any later supervisor-maintenance call is processed.
- Multiple children's failure notifications are delivered in ingress-arrival order (FIFO within the ingress).

---

#### 15.4.10 Exit Notification for Supervised Children

When a supervised child dies, the runtime delivers exactly **one** exit notification to the owning supervisor's supervision ingress. The delivery mechanism is identical regardless of how the child died — there is no separate "orderly path" and "trap path" at the notification level.

`supervision_wait_and_drain_one` called outside an actor behavior function is **E2091**; its argument errors are E2005 and E2003 (§15.1.1.3).

##### 15.4.10.1 Unified Delivery

On any child death (language-level error, hardware memory fault, explicit termination, or normal shutdown), `handle_actor_crash` or the equivalent orderly teardown path in the runtime:

1. Unwinds the actor's stack (§15.4.6.4) and produces the unwind report before reclaiming the stack.
2. Reads the child's runtime metadata: actor id, `agent_type`, failure reason, and the owning `supervisor_ref` recorded when the supervisor spawned the child from its `child_spec`.
3. Constructs an exit notification (§15.4.11) from that metadata.
4. Enqueues the notification directly into the supervisor's supervision ingress (§15.4.9).

The dying actor's behavior function does **not** participate. No user code in the child sends anything.

##### 15.4.10.2 Stack Growth is Not a Failure

Actor stacks grow on demand without a fixed upper bound (§15.1.2.2). Stack growth that succeeds is transparent to the supervision layer. The supervisor is **never** notified about stack growth events.

If a stack grow attempt cannot get a chunk, the actor that needed it ends with `(:explicit, :out_of_memory)`, and that exit is delivered through supervision like any other (§15.4.11.2). A lowered reserve that growth would pass ends the actor with `(:explicit, :reservation_exceeded)`.

##### 15.4.10.3 Async-Signal-Safe Constraint

On the trap path, `handle_actor_crash` runs after `siglongjmp` returns the runtime to the runtime's own stack — not inside the signal handler. At that point async-signal-safe constraints no longer apply, and the runtime may freely construct and enqueue the exit notification. The signal handler itself only records the fault reason and faulting address into pre-allocated async-signal-safe slots in the actor metadata.

##### 15.4.10.4 Dead Supervisor

If the supervisor is also dead when the notification is enqueued, the notification is silently dropped. The unwind report is still delivered to the `FailureReporter` (§15.4.13.4).

##### 15.4.10.5 Exit Reports to a Report Sink

A supervisor may name a **report sink**: an ordinary cast-only actor that receives a report of every child exit the supervisor handles. The sink is named with `call_supervisor(sup, { op: :set_report_sink, sink: actor_ref })` (§15.4.8.3).

After the supervisor has processed a child's exit notification and applied its restart decision, the runtime casts an `exit_report` to the sink:

```
exit_report ::= {
    child:          actor_ref,        -- the child that ended
    child_id:       atom,             -- its child_spec id
    failure_reason: failure_reason,   -- §15.4.11.2
    restarted:      boolean,
    new_child:      actor_ref         -- the replacement when restarted is true; equal to child otherwise
}
```

**Rules:**
- `exit_report` implements `ActorMessage`. The sink's behavior takes `exit_report` as its message type.
- Reports are cast in the order the supervisor processes its supervision ingress (§15.4.9.4). The supervisor never waits for the sink.
- A supervisor started as a child of a supervisor that has a sink **inherits** that sink, unless it names its own.
- Exits handled before any sink is named are not reported. If the sink has ended, reports are dropped.
- A report is the only way an actor other than the supervisor learns of a child's exit through supervision. It does not replace the supervision ingress, which stays runtime-internal (§15.4.9).

**Implementation status (2026-10-23).** Implemented on all four targets (trials `supervisor_exit_reports_addition`). The report is cast right after the restart decision by whichever party handles the notice (the supervisor's own dispatch or a draining caller), through the sink's identity, so an ended sink gets nothing; a call-only sink is refused by `:set_report_sink`. A child supervisor copies its supervisor's sink when it is spawned (an `init` child, an `:add_child` child, a restart), and `:set_report_sink` on it replaces the copy. A sibling stopped and restarted by a `:one_for_all` or `:rest_for_one` cascade is not reported: its own exit notice is dropped by the cascade, and only notices the supervisor matches to a row produce a report. Since 2026-10-23 a division by zero ends an actor with `:language_error` (reason tag 2) and `kill_abnormal` or a shutdown-0 stop with `(:explicit, :killed)` (tag 4, `:killed` a runtime atom), on every target, so a report carries those reasons; before, all three shared tag 1 and the FailureReporter's banner printed `reason_tag: 1` for them. The record the sink receives is freed after the sink's dispatch unless the behaviour kept it (its new state, or a word it allocated, names the record or its pair). The record is spelled by the program in the field order above (the sink's behaviour reads it by offset).

---

#### 15.4.11 Failure Payload

`failure_reason_tag`, `failure_reason_atom`, `failure_agent_type` and `failure_release` are called from an actor behavior function only, otherwise **E2091**; an argument that is not a failure reason is E2005 or E2003.

##### 15.4.11.1 Required Fields

Every failure notification delivered to a supervisor's supervision ingress carries:

| Field | Type | Description |
|-------|------|-------------|
| `child_ref` | `actor_ref` | The `actor_ref` of the child that failed. Stable for the child's lifetime; invalid after the child is dead (do not send messages to it). |
| `failure_reason` | `failure_reason` (§15.4.11.2) | Discriminated union indicating the cause. |
| `agent_type` | atom | A static discriminator identifying the child's behavior/role, set at spawn time and included in runtime metadata. Allows the supervisor to branch policy without decoding opaque state. |

##### 15.4.11.2 Failure Reason Type

The failure reason is an **inline sum type** — a built-in language construct, not defined in any module. It is written inline wherever it appears in a type signature:

```
:normal | :language_error | :memory_fault | (:explicit, atom) | :foreign_fault | :noproc | :limit_reached | :unknown
```

| Variant | Meaning |
|---------|---------|
| `:normal` | The actor ended normally, through `stop_self(:normal)` or `remove_actor` (§15.1.2.3) |
| `:language_error` | Language-level failure: pattern-match exhaustion, a type mismatch, `panic` (§22.16), or similar |
| `:memory_fault` | Hardware-detected memory fault (MTE tag mismatch, guard page violation) |
| `:foreign_fault` | A guarded foreign call faulted inside a dangerous actor (§15.4.13.5); the runtime ends that actor with this reason (reason tag 5) and sends the atom in the exit-report record (Lee, 2026-10-24) |
| `(:explicit, atom)` | Termination with a reason atom: `fail_self(reason)` or `stop_self((:explicit, reason))` (§15.1.2.3). The runtime uses `(:explicit, :killed)` for `kill_abnormal`, `(:explicit, :reservation_exceeded)` for a stack or state area that reached the cap the program lowered (`:stack_exhausted` stays in the atom table so no atom index moves, but the runtime does not report it), `(:explicit, :out_of_memory)` for a stack growth that could not get a chunk (§15.1.2.2) and `(:explicit, :stack_reserve_failed)`, a defined atom that the runtime never raises (§15.1.2.2), `(:explicit, :thread_limit)` for a spawn of a dangerous actor whose thread the host refused (§15.4.13.5), `(:explicit, :shutdown)` for a supervisor's orderly shutdown (§15.4.12.2), `(:explicit, :restart_intensity_breach)` for a supervisor that ends because it breached its restart intensity (§15.4.13.2), and `(:explicit, :identity_exhausted)` for exhausted identities (§15.1.4), and, for a runtime check that fails inside an actor (the same checks abort the process only in `main`), `(:explicit, :buf_bounds)` for a buffer index out of bounds, `(:explicit, :buf_invalid)` for an invalid buffer size, `(:explicit, :list_index)` for a list index out of range and `(:explicit, :region_alloc_failed)` for a region growth or raw allocation failure (Lee, 2026-10-22 and 2026-10-23; the access or allocation is never performed). These four are runtime atoms appended after the existing ones. `:thread_limit` is a runtime atom appended after `:restart_intensity_breach`, so no program atom moves. |
| `:noproc` | In a `DOWN` message: the monitored actor had already ended when `monitor` was called (§15.4.8.6). The `DOWN` arrives once the runtime has recorded that the actor ended, not necessarily before `monitor` returns. As `(:explicit, :noproc)`: the reason with which an actor ends when it calls `link` on an actor that had already ended (§15.4.8.5) |
| `:limit_reached` | In a `DOWN` message: the monitored actor had reached its watch limit (§15.4.8.7), so it kept no monitor and the `DOWN` was sent at once. Not an exit reason of any actor. |
| `:unknown` | Runtime could not determine the reason |

**Using a `failure_reason` value.** A `case` over a value of type `failure_reason` takes atom arms and must end with the typed catch-all arm `_: failure_reason ->` (E2008 otherwise); a reason of the form `(:explicit, atom)` takes the catch-all. The atoms `:normal`, `:language_error`, `:memory_fault`, `:foreign_fault`, `:noproc` and `:unknown` may be written as literals wherever a `failure_reason` is expected. `==` and `!=` are defined between a `failure_reason` and an atom, and between two `failure_reason` values. Two explicit reasons are equal when their atoms are equal, and an explicit reason equals no atom. The other comparison operators, and a comparison with a value that is not an atom, are E2003.

**Implementation status (2026-11-29).** The rules above are implemented on apple_silicon_mac, linux_aarch64, linux_x86_64, ESP32-S3_raw and STM32-L476RG_raw (trial `failure_reason_values_addition`).

**Note**: `:oom` is intentionally absent. Actor stacks grow without bound unless the program lowers the reserve (§15.1.2.2); successful growth does not produce a supervision notification. A growth that cannot get memory ends the actor with `(:explicit, :out_of_memory)`, which is the reason an actor reports for it, and the host's own out-of-memory handling may act first.

A `case` over a `failure_reason` has a catch-all arm that is last (E2008, §3.6.3); a value of another type where a `failure_reason` is expected is **E2003**, and a call with the wrong argument count is E2005.

##### 15.4.11.4 Unwind Report Delivery

The unwind report is generated by the runtime before the actor's stack is reclaimed (§15.4.6.4). It reaches the root `FailureReporter` actor as a `string` (and accompanying `region_dumps` list when enabled) via **`FailureReporter.handle_report`** (§15.4.13.4) using **asynchronous delivery** onto the `FailureReporter` actor—not as part of synchronous teardown code on the dead actor's thread. It is **not** included as a field in the failure notification payload sent to the supervisor's ingress; the two channels are independent.

The supervisor ingress receives the structured notification fields (§15.4.11.1, §15.4.11.2) for restart-policy decisions. The `FailureReporter` receives the human-readable report for logging and debugging.

For an actor with no supervisor, the structured notification has no recipient. Its unwind report still goes to the root `FailureReporter` like any other (§15.4.13.4), and to **stderr** only when no `FailureReporter` is running.

---

#### 15.4.12 Supervisor Restart and Coordinated Child Shutdown

##### 15.4.12.1 Restart Protocol

When a child exits and the **row** in the internal child table (§15.4.13.3) for that `child_ref` has a `restart` value that permits a restart (§15.4.13.2), the runtime:

1. Extracts the `initial_state` and `behavior` fields from the **stored** `child_spec` for that row.
2. Uses the supervisor runtime's internal child-spawn operation to create the replacement child, attach it to the same `supervisor_ref`, and record the row metadata needed for future exit notifications.
3. Updates that row in the **heap child table** with the new `actor_ref`; the old ref is permanently dead.
4. Numbers the replacement with the supervisor's next child number, so the replacement's identity differs from the old child's (§15.1.4). If the child is itself a spawner, its position and the high-water mark of its child numbering are kept in this row and handed to the replacement, so its numbering continues (§15.1.4).

`call()` to a dead `actor_ref` raises `actor_not_found`; `cast()` to one returns `false` (§16.1.4). User code is not involved in the restart; the runtime-owned supervisor behavior applies the strategy from `supervisor_flags` directly.

##### 15.4.12.2 Coordinated Shutdown of Live Children

A supervisor tears down its children when it restarts them (§15.4.12.1) and when it ends. It ends when its own supervisor terminates it, when its restart intensity is exceeded (§15.4.13.2), when its `init` fails after some children have started, when `:terminate_child` or `:restart_child` names it, and when a `:one_for_all` or `:rest_for_one` restart reaches it. In every case:

1. The children are stopped **one at a time, last child-table row first**, and the supervisor waits for each to finish before it stops the next. A child supervisor stops its own children first, by this same procedure.
2. For each live child whose `actor_ref` is held in the supervisor child table, the runtime-owned supervisor behavior applies the child row's `shutdown` policy.
3. If `shutdown` is `0`, the child is killed as by `kill_abnormal` (§22.4): `failure_reason` `(:explicit, :killed)` (reason tag 4; before 2026-10-23 the runtimes gave it tag 1 and no atom; tag 1 is no longer written).
4. If `shutdown` is greater than `0`, the runtime performs an **orderly shutdown**:
   - It stops dispatching further messages to the child.
   - It lets the dispatch in progress, if any, run to completion; a call in progress still receives its reply.
   - It then ends the child with `failure_reason` `(:explicit, :shutdown)` (reason tag 4).
   - No message is delivered to the child for this.
5. Each child that is shut down produces a failure report like any other death (§15.4.10).
6. A child's registered names are freed when it ends, before the supervisor that is stopping it is told.
7. If the child is already dead, the child is treated as successfully stopped.
8. After the affected children are stopped, the supervisor may respawn them or remove their rows according to the operation and restart strategy.
9. When a `:temporary` child ends, for any reason, its row is **removed** from the child table. Rows of `:permanent` and `:transient` children are kept.

This protocol is supervisor-runtime behavior. It does not expose public shutdown supervisor messages and does not interact with the §15.4.6 trap recovery path.

**Implementation status (2026-10-15).** The `shutdown` time limit is not enforced on any target. Nothing preempts a running message, so a child finishes its current dispatch before it stops, whatever `shutdown` says; `kill_abnormal` behaves the same way. Stopping children one at a time, last row first, the reasons, the freeing of names and the reports are implemented in all four runtimes. Enforcing the limit remains the specified design.

##### 15.4.12.3 Restart Policies

Restart policies are declared via `supervisor_flags.strategy` in the `Supervisor` trait `init` callback (§15.4.13). The runtime applies the strategy when processing a child exit notification. See §15.4.13.2 for the full strategy table and `allowed_restart_count` / `restarts_time_frame` escalation rules.

---

#### 15.4.13 Supervisor Trait

The `Supervisor` trait is the **required** mechanism for defining a supervisor implementation. A module implementing `Supervisor` defines which children to start, the restart strategy, and per-child restart behaviour through `init/1`. The runtime uses the values returned from `init` to spawn declared children and enforce restart policy. The programmer does not provide the supervisor behavior function.

**Trait errors.** A declaration of the `Supervisor` trait that does not have exactly one required method, `init`, is **E2090**; an `impl` of `Supervisor` without `fn init/1` is **E2092**. The placement and argument errors of the supervision built-ins are E2091, E2005 and E2003 (§15.1.1.3).

##### 15.4.13.1 Required Callback

```silica
trait Supervisor {
    fn init(initial_state: ActorState) -> (
        supervisor_flags,
        List[child_spec, mem(normal)]
    );
}
```

`init` is called exactly once when `spawn_registered_supervisor(supervisor_impl_type, initial_state, name, stack_policy, state_policy)` starts the supervisor. It takes the supervisor's initial state as its single parameter. It returns the supervisor's restart strategy and the list of children to start. The runtime spawns each child in the returned list using its internal supervisor child-spawn operation and appends a **row** to the **heap-allocated internal child table** (§15.4.13.3), recording the `child_ref` and the `child_spec` data needed for restarts. Additional table rows may be created later by `call_supervisor(..., { op: :add_child, child: spec })`.

`init` takes exactly one parameter of type `ActorState` and returns `(supervisor_flags, List[child_spec, ...])`, a tuple of the flags and the static child list. A declaration without `init`, with another parameter list, or with another return type is **E2092**; the `Supervisor` trait declared with other required methods is E2090 (§15.4.13).

##### 15.4.13.2 Supporting Types

```
supervisor_flags ::= {
    strategy:              restart_strategy,
    allowed_restart_count: int,
    restarts_time_frame:   int              -- seconds
}
```

```
restart_strategy ::= :one_for_one | :one_for_all | :rest_for_one
```

| Strategy | Behaviour |
|----------|-----------|
| `:one_for_one` | Restart only the failed child. |
| `:one_for_all` | Restart all children when any one fails. |
| `:rest_for_one` | Restart the failed child and all children started after it in declaration order. |

If the number of restarts within `restarts_time_frame` seconds exceeds `allowed_restart_count`, the supervisor itself terminates, propagating the failure to its own supervisor (if any) via the link established at its spawn. The breaching supervisor shuts down its live children (§15.4.12.2) and then ends with `failure_reason` `(:explicit, :restart_intensity_breach)` (§15.4.11.2), an abnormal reason: its own supervisor therefore restarts it under `:permanent` and under `:transient`, and not under `:temporary`.

**Implementation status (2026-10-17).** All runtimes end a breaching supervisor with `(:explicit, :restart_intensity_breach)` (reason tag 4), a runtime atom distinct from the `:shutdown` of orderly shutdown (§15.4.12.2). Before 2026-10-16 the breach ended with reason tag 0, which a `:transient` parent read as a normal exit and never restarted.

```
child_spec ::= {
    id:             atom,
    agent_type:     atom,
    initial_state:  ActorState,
    behavior:       fn(msg: ActorMessage, state: ActorState) -> ChildReturn,
    restart:        :permanent | :temporary | :transient,
    shutdown:       int   -- 0 = kill; >0 = orderly shutdown, milliseconds to wait
}
```

| `restart` value | Meaning |
|-----------------|---------|
| `:permanent` | Always restart, regardless of exit reason. |
| `:temporary` | Never restart. |
| `:transient` | Restart only if the child exited with a reason other than `:normal`. |

`ChildReturn` is the child behavior's return form: `(:reply, Reply, ActorState)` for a call-only child, or `(:no_reply, ActorState)` for a cast-only child. Each behavior uses exactly one form (§15.1.2).

`shutdown` controls how the runtime stops a live child before replacing it:
- `0` — kill without waiting for further messages; the child ends with `(:explicit, :killed)`, as for `kill_abnormal` (§15.4.12.2).
- `> 0` — orderly shutdown (§15.4.12.2): no further messages are dispatched, the dispatch in progress may finish for up to that many milliseconds, and the child ends with `failure_reason` `(:explicit, :shutdown)`. The time limit is not yet enforced (implementation status, §15.4.12.2).

The same policy applies when the supervisor itself ends: it shuts down every live child before it ends (§15.4.8.4, §15.4.12.2).

**Child specification errors.** `agent_type` is `:worker` or `:supervisor` (**E2093** for another value). A child with flavor `:dangerous` has an id that begins with `:dangerous_` (**E2094**) and a cast-type behavior that returns `(:no_reply, State)` (**E2095**). A `child_spec` carries a `state_policy` field after `flavor`, and the `init` return type lists `supervisor_flags` and every `child_spec` field: a missing one is **E2092**. A `child_spec` names its initial state and its behavior as the fields `initial_state` and `behavior`, wherever it is written (the `init` list, or the value given as `add_child`'s `child`, whatever expression produces it: a literal, a name, a function result); a record with the other `child_spec` fields that lacks either of them, for example one with a `start: (state, behavior)` field in their place, is **E2092**, and the message names the missing fields.

**Device children.** A child with flavor `:device` is a device worker, as `spawn_device` starts one (silica_device_actor_specification.md). It is accepted on raw targets only; on every hosted target a child spec with flavor `:device` is **E2220** from the emitter (silica_device_actor_specification.md §10): its behavior may use `register_rwr` and the device prims. Its id begins with `:device_` (**E2233**) and is registered in the device registry, where `cast_device_registered` reaches it. Its behavior is cast-type, returning `(:no_reply, State)` (**E2095**), and its message type includes the atom `:recover` (**E2094**). Every start of the child, the first and every restart, delivers `:recover` as its first message, before its id resolves for clients: the behavior resets its hardware there, since a restart does not reset the device and a crash may leave it in any state (silica_device_actor_specification.md §8). When a device worker ends, the runtime releases the device windows it mapped, so its replacement maps them again (§5.1 there). An `init` whose children include a `:device` child spells `flavor: :plain | :dangerous | :device` in its return type. `:device` children are the intended way to write a driver in Silica, as an alternative to a `:dangerous` (FFI) child; this is guidance, not a rule the compiler checks.

A `:device` child added at run time (`call_supervisor` with `op: :add_child`); the same record is an element of an `init` child list:

```silica
added: {
    tag: :child_started | :ok | :children | :count | :child_info | :error,
    child: actor_ref,
    status: atom,
    children: List[{ id: atom, agent_type: :worker | :supervisor, child: actor_ref, restart: :permanent | :temporary | :transient }, mem(normal)],
    count: int64,
    child_info: { id: atom, agent_type: :worker | :supervisor, child: actor_ref, restart: :permanent | :temporary | :transient },
    error: atom
} <- call_supervisor(sup, {
    op: :add_child,
    child: {
        id: :device_virtio_net,                 // :device_ prefix (E2233): its name in the device registry
        agent_type: :worker,
        initial_state: device_virtio_net@idle(),
        behavior: device_virtio_net@worker,     // cast-only (E2095); its messages include :recover (E2094)
        restart: :permanent,
        shutdown: 0,
        flavor: :device, state_policy: state_policy(:keep_state_area)
    }
} impl SupervisorMessage {});
```

with a behavior whose first message, on every start, is `:recover`:

```silica
fn worker(msg: :recover | :irq | (:send, string), st: S) -> (:no_reply, S) {
    sequence proc[register_rwr, concurrency]
        next: S <- case msg of {
            :recover -> bring_up();                 // reset the device and set it up from nothing
            :irq -> service(st);                    // an interrupt of a device this actor owns (device spec §9)
            (:send, frame: string) -> transmit(st, frame)
        }
    produces
        pure (:no_reply, next)
    end
}
```

(`S` stands for the worker's state type, written out in full in a program: Silica has no type aliases. The example is a virtio-net driver module, `device_virtio_net`.)

**Implementation status (2026-12-15).** `:device` children are implemented in the `x86_64-pc_uefi` emitter (the `:recover` message and the device registry) and in the shared checks; window release is in the `x86_64-pc_uefi` pack. Every hosted emitter (apple_silicon_mac, linux_aarch64, linux_x86_64) rejects a `:device` child spec with E2220, and the hosted runtimes carry no device registry. The other raw emitters (ESP32-S3_raw, STM32-L476RG_raw) accept the construct but have not ported the `:device` runtime; they treat a `:device` row as `:plain` until they are. Where it is built: the type checker's `device_child_spec_check` (`type_checker_supervisor.silica`) applies E2233, E2095 and E2094 to a child spec in an `init` list or in a `call_supervisor` `:add_child` message (`check_call_supervisor_builtin`); the runtime's `silica_rt_supervisor_spawn_child_row_by_flavor` (`prims_actors_child_table_asm.silica`), run for every start and restart of a child, enqueues `:recover` and registers the child in the device registry for a `:device` row; and `silica_rt_actor_final_release` calls the pack's `silica_plat_actor_ended` (`x86_64-pc_uefi/board/runtime/rt_uefi_device.S`), which releases the ending actor's device windows.

##### 15.4.13.3 Internal child table: heap layout, declarative and dynamic children

**Representation.** For each supervisor actor, the runtime maintains an **internal child table** that is **heap-allocated** and **growable** (explicit pointer, length, and capacity, or equivalent). The table is not required to live inside a fixed-size inline control block; the actor control block stores at least a **pointer** to the table and metadata needed to find it. Implementation may reallocate the buffer when the number of **supervised** children grows. This matches the usual Erlang/OTP model where the supervisor process holds a variable-size structure for its child specs, while still allowing a compact fixed header for schedulers and fast paths.

**Row contents.** Each row must contain at least: the current `actor_ref`; the **`child_spec` fields** required to apply the restart protocol (§15.4.12.1) — in particular `initial_state`, `behavior`, `restart`, `agent_type`, and `id` where needed for **`:rest_for_one` ordering**; **per-child** (or per-supervisor, per spec) data for `shutdown` and for restart-intensity / escalation (`allowed_restart_count` / `restarts_time_frame` are taken from `supervisor_flags` returned by `init` and apply to **all** rows unless the language adds a more granular rule later). For a child that is itself a spawner, the row also keeps the child's position and the high-water mark of its child numbering, so that both survive the child's restarts (§15.1.4). Rows of `:temporary` children are removed when those children end (§15.4.12.2).

**Declarative children.** For each `child_spec` in the list returned from **`init`**, the runtime (typically via the **supervisor start trampoline**; see implementation plan) spawns the child, **appends** a row, and records the resulting ref. The order of spawns and rows **must** match the order of the `init` list so that **`:rest_for_one`** (§15.4.13.2) is well-defined.

**Dynamic supervised children (OTP-style).** For children **not** in `init`'s list but that should still receive the **same** automatic restart, strategy, and escalation behaviour, user code calls the supervisor's built-in protocol:

```silica
reply: {
    tag: :child_started | :ok | :children | :count | :child_info | :error,
    child: actor_ref,
    status: atom,
    children: List[
        {
            id: atom,
            agent_type: atom,
            child: actor_ref,
            restart: :permanent | :temporary | :transient
        },
        mem(normal)
    ],
    count: int64,
    child_info: {
        id: atom,
        agent_type: atom,
        child: actor_ref,
        restart: :permanent | :temporary | :transient
    },
    error: atom
} <- call_supervisor(sup, {
    op: :add_child,
    child: spec
} impl SupervisorMessage {});
```

The runtime must:

1. **Append** a new row to the same internal child table, using the same `supervisor_flags` in effect for this supervisor (from `init`).
2. Spawn the child from `spec.initial_state` and `spec.behavior`, attach it to this `supervisor_ref`, and record `spec.agent_type` for exit payloads so the new child is indistinguishable from a declarative child with respect to §15.4.9–§15.4.11.
3. Store the new `child_ref` in the new row.
4. Reply with `{ tag: :child_started, child: child_ref, ... }` or `{ tag: :error, error: reason_atom, ... }`.

`call_supervisor(..., { op: :add_child, ... })` is the Silica analogue of Erlang/OTP's dynamic child-start operation: one operation records policy and spawns. There is no public `spawn_linked` path and no ad-hoc linked child that bypasses the child table.

**`:one_for_all` and `:rest_for_one`.** For strategies that require iterating or ordering children, the runtime **walks the internal child table** (in a defined order: declaration order, including `init` rows first in `init` order, then dynamic rows in append order from `:add_child`, unless an implementation document specifies a different stable ordering; **`:rest_for_one`** may require that `id` or spawn order is recorded so “started after” is defined). See the development plan for staged implementation of full strategy semantics.

`start_child`, `child_table_first_ref` and `child_table_row_ref` called outside an actor behavior function are **E2091**. A wrong argument count is E2005 and a wrong type E2003.

##### 15.4.13.4 FailureReporter Trait

`FailureReporter` is a **root trait** — it defines the system-wide delivery point for all unwind reports, analogous to OTP's Logger. There is one root `FailureReporter` actor per system, alongside the root supervisors.

`main`, which is not an actor, spawns the reporter actor and registers it before it starts any other actor:

```
register_failure_reporter(reporter: actor_ref) -> atom   proc[concurrency]
```

Registration calls `region_dump_limit()` once and caches the result.

**Handler before any start (E2236).** Because `main` keeps only a small stack and waits in `wait_for_exit()`, every failure — including the root supervisor's own — must reach a registered `FailureReporter`. The compiler therefore requires that, in `main`'s order of execution, `register_failure_reporter` runs before any actor or supervisor is started:

- A **start** is any call to a `spawn*` builtin (`spawn`, `spawn_registered`, `spawn_registered_supervisor`, `spawn_dangerous`, `spawn_device`, and their registered forms), made directly in `main` or inside any function `main` calls, transitively.
- **Registration** may likewise be done directly in `main` or inside a function `main` calls, as long as it runs before the first start.
- **Exemption:** the `spawn` that creates the reporter actor itself — the one whose `actor_ref` is passed to `register_failure_reporter` — is allowed before registration.
- A start that can run before registration is rejected with **E2236 StartBeforeFailureReporter**, reported at that start (or at the call in `main` that leads to it).
- **Branches:** after a `case`, registration counts as done only if every arm registers; a start on any path that can run unregistered is an error. The right operand of `and` / `or` is conditional, so a registration there does not count.
- **What is followed:** direct calls to named functions, in this unit and in other modules (through each module's interface). Behaviours and supervisor `init` functions passed to a spawn, and function-literal bodies, run in actors and are not followed. Calls through function values or trait dispatch are not followed.
- **The exemption's reach:** a spawn bound to a name that the same function later passes to `register_failure_reporter`, or a spawn written directly as `register_failure_reporter`'s argument. A reporter created inside a helper (`r <- make_reporter(); register_failure_reporter(r)`) is not exempt: the helper's spawn is a start.

The reporter recognises the root supervisor's report and ends the program with `cast_exit`. When a program's root supervisor fails, the conventional exit status is **70**, the fault status (§15.4.5.5).

```silica
trait FailureReporter {
    fn region_dump_limit() -> int64;
    fn handle_report(report: string, region_dumps: List[(uint64, string), mem(normal)]) -> :ok;
}
```

In `handle_report`, `report` is the formatted unwind report, and each `region_dumps` entry pairs a region identifier with that region's raw bytes, carried in a `string` (§4.1.6).

- `region_dump_limit` — required; returns the maximum number of bytes to capture per region. `0` disables region dumps entirely. The runtime calls this once at startup and caches the result.
- `handle_report` — required; **`handle_report` is invoked once on the root `FailureReporter` actor's OS thread per actor death** once the textual report (`report`) and structured `region_dumps` (if applicable) have been prepared; see **Asynchronous delivery** and **Transport vs. typed report** below. `report` is the fully-formatted unwind report string (§15.4.6.4), including the hex dump section when region dumps are enabled. `region_dumps` is a list of `(region_id, raw_bytes)` pairs — one per region handle the dying actor held — delivering the same data as raw bytes for programmatic processing (**Transport vs. typed report** milestone **(a)** may pass **`[]`**; milestone **(b)** fills **`region_dumps`** per §15.4.13.6). On AArch64 with MTE the raw bytes include the tag granule data appended after the memory data (see §15.4.13.6). On x86-64 the tag section is absent.

**Asynchronous delivery**

The runtime prepares the unwind report during trusted teardown routines (§15.4.6.4) **before** the dead actor's stack is reclaimed and **hands it off asynchronously** (bounded enqueue) so that **`handle_report` executes only within the scheduled execution of the root `FailureReporter` actor**—never as a synchronous SILICA call from the dying actor's stack and never from supervisor restart / cascade paths. The trusted runtime may use the same underlying mechanism as ordinary `cast()` / high-priority mailbox delivery to the `FailureReporter` actor, subject to the implementation's bounded-buffer policy; if enqueue fails or a policy limit is exceeded, the runtime falls back per the rules below. This separation ensures actor restart decisions (supervisor ingress) remain independent of whether `handle_report` has yet run.

**Transport vs. typed report (staged realization)**

There are **two descriptive layers**:

1. **Transport** — what the teardown path emits and enqueues: at minimum the **formatted textual report bytes** (**§15.4.6.4**); the enqueue may carry an **opaque** envelope (pointer, NUL-terminated **`char*`**, length — e.g. the **cast** mailbox node layout relied on prior to building SILICA values). This layer is deliberately **narrow** — it **does not** require constructing **`string`** or **`List[(uint64, string), mem(normal)]`** heap values **on** the exiting actor's thread: **Asynchronous delivery** plus **bounded** teardown work (**bounded** buffering and restrained allocator use until handoff enqueue completes).

2. **Typed report** — the SILICA **`handle_report(report, region_dumps)`** invocation on the **`FailureReporter` actor's OS thread**, where **`report`** becomes a **`string`** and **`region_dumps`** **`List[(uint64, string), mem(normal)]`** as defined in **`FailureReporter`**.

An implementation **may realize** the **typed** layer **in milestones**: (**a**) **`handle_report`** with a full textual **`report`** **`string`** and **`region_dumps` = `[]`** (empty list) once the **`string`** bridge from **transport** exists; (**b**) **non-empty** **`region_dumps`** per **§15.4.13.6** when the runtime **captures** region binary payloads and attaches them to the enqueue handoff. While **(`b`)** is not yet present, **(`a`)** still conforms to this section if **`report`** carries the complete **§15.4.6.4** **text**, including hex and region narratives **rendered into the string** when enabled; **`region_dumps`** then supplies **programmatic** raw bytes once **(`b`)** lands. Neither milestone **runs** **`handle_report`** **synchronously** from the dying actor's stack (**Asynchronous delivery**).

**Rules**:

- Every unwind report generated by the runtime is delivered to the root `FailureReporter` actor via `handle_report` (per **Asynchronous delivery** above). There is no distinction between supervised and unsupervised actors at the delivery level.
- **Once per actor death, whatever the cause.** A death is reported whether the actor failed, stopped itself, or was stopped by the runtime on a supervisor's behalf: the `:normal` stop of a live child by `:terminate_child`, `:terminate_actor`, `:remove_child` or `:restart_child` (§15.4.8.3); a sibling stopped by a `:one_for_all` or `:rest_for_one` restart (§15.4.12), reported with reason `:normal`; and each child an ending supervisor shuts down (§15.4.12.2), reported with `(:explicit, :killed)` or `(:explicit, :shutdown)`. The report sink of §15.4.10.5 is a separate channel with its own rule: a stop that an operation or a cascade causes is not reported to a sink (trials `supervisor_operation_reports_addition`, `failure_reason_line_addition/reason_shutdown_and_killed_children`).
- Region dumps are captured by the runtime before the dying actor's regions are reclaimed (for **non-empty** **`region_dumps`** per **§15.4.13.6** — see **Transport vs. typed report** for staged **(`b`)**). The supervisor ingress receives only structured notification fields (§15.4.11); bulk region data is never placed on the supervisor ingress.
- The root `FailureReporter` actor must be started before any other actor in the system. If no `FailureReporter` actor is running when a report is generated, the runtime falls back to writing the report to **stderr** with an empty region dump list.
- `handle_report` must not block indefinitely. A slow or stuck `FailureReporter` delays report delivery but does not affect actor restart logic, which proceeds independently via the supervisor ingress—consistent with **`handle_report` running only on the `FailureReporter` actor's thread** (see **Asynchronous delivery**).

**Implementation status (2026-10-16).**
- The reporter is an ordinary cast-only actor, not an implementation of the `FailureReporter` trait. Its behavior takes the report as its message, `fn reporter(report: string, state: S) -> (:no_reply, S)`, and `main` registers it with `register_failure_reporter(reporter: actor_ref) -> atom` (§15.4.13.4 above). The module that registers it also defines `region_dump_limit() -> int64`, which the runtime calls once at registration. The `region_dumps` argument of `handle_report` is not delivered; region data appears only in the report text. The compiler rejects a reporter whose behavior is call-only (E2237, §16.2.6.3).
- Reports are delivered asynchronously. A report block is freed once the reporter has handled it. When `main` returns, the runtime waits for reports already handed over to be handled, for at most two seconds on the hosted targets and about one second on a board (the ESP32-S3), then writes any report still pending to standard error or the console, oldest first.
- Without a registered reporter the runtime writes each report to standard error (the console, on a board such as the ESP32-S3) as it is produced.

**Trait errors (E2090).** The `FailureReporter` trait declares exactly two required methods: `region_dump_limit() -> int` (no parameters, returns `int` or `int64`) and `handle_report(report: String, region_dumps: [(atom, Bytes)]) -> :ok` (two parameters of these types, returns `:ok`). Any other shape is E2090. A module that registers a reporter defines `region_dump_limit()` itself (E2090, `register_failure_reporter needs fn region_dump_limit()`). The call and argument errors are E2005 and E2003 (§15.1.1.3).

##### 15.4.13.5 FFI Fault Containment

Outbound FFI call placement, module naming, cast-mediated worker actors, and wrapper metadata are specified in [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md). This subsection covers **fault containment** when foreign code faults during a call.

A fault that occurs inside a foreign (FFI) call is contained using platform hardware rather than the SFT-based unwind path, because foreign frames have no SFT entries and MTE tags are not maintained by foreign code.

**x86-64 — Memory Protection Keys (MPK) and CET shadow stacks: PLANNED AND NOT IMPLEMENTED**

This subsection is a design. No code implements it. A search of `compiler/src` finds no `pkru` or `wrpkru`, and none of `cet`, `endbr`, `ssp`, `rdsspq` or a shadow-stack setup (the word "shadow" occurs only in unrelated register-allocation names), so the CET shadow stack below is equally unimplemented. `linux_x86_64` does not revoke any protection key around a foreign call. What it provides today is described under "x86-64 — what `linux_x86_64` provides today" below.

Available on Intel Skylake+ and AMD Zen 2+. The runtime uses a dedicated protection key for all Silica actor stacks and managed regions. The `PKRU` register (written with a single `wrpkru` instruction from userspace, ~20 cycles, no syscall) revokes access to that key before a foreign call and restores it on return.

Protocol for each FFI call site:
1. `wrpkru` — revoke read/write access to the Silica protection key.
2. Call foreign function.
3. If foreign code accesses any Silica-managed page → synchronous `SIGSEGV` with fault address, caught by the containment gate signal handler.
4. Signal handler: generate unwind report (foreign frames omitted; the report notes the fault occurred in an FFI call), enqueue for delivery per §15.4.13.4 (`FailureReporter.handle_report` on the reporter thread), `siglongjmp` to recovery point.
5. On clean return: `wrpkru` — restore access.

CET Shadow Stack (Intel Tiger Lake+, AMD Zen 4+) is additionally enabled where available: return address corruption by foreign code is detected as a `#CP` fault before control is transferred.

**x86-64 — what `linux_x86_64` provides today**

- Foreign code runs on the actor's own foreign-call chunk (§15.1.2.2), with an inaccessible guard page below it.
- Every thread has a 64 KiB alternate signal stack, so a fault is handled even when the faulting stack is unusable.
- A fault inside a guarded foreign call is recovered, and the actor ends with reason `:foreign_fault`.
- A fault with no recovery point ends the process with status 70 (§15.4.5.5).

**Signal handlers installed by foreign code.** Foreign code that installs its own signal handler MUST install it with `SA_ONSTACK`. On the hosted targets, foreign code runs on its own guarded chunk of the actor's chain and emitted code runs on small chained stack chunks; the room kept below a chunk's limit is 2,048 bytes on AArch64 and 4,096 bytes on x86-64, which is less than a kernel signal frame, so a handler must run on the thread's alternate signal stack. The runtime installs an alternate stack on every thread that runs actors, and its own handlers use it. A foreign handler installed without `SA_ONSTACK` is outside the language's guarantees: the behaviour of the program is undefined, as with any other misuse in dangerous foreign code.

**AArch64 — Thread Isolation**

AArch64 has no userspace memory-key primitive equivalent to MPK. A foreign call is made only by a dangerous actor (§15.1.1), and a dangerous actor runs on an operating-system thread of its own for its whole life (below). There is no separate FFI worker thread: the foreign function is called on that same thread, and the calling actor waits for it to return. Foreign code runs on the actor's foreign chunk (§15.1.2.2), a guarded chunk of the actor's own chain, so foreign frames never share a chunk with Silica frames.

Protocol:
1. The guarded sequence arms a recovery point on the actor's thread, then calls the foreign function on the actor's foreign chunk.
2. If the call faults, including by running past the foreign stack into the guard page below the chunk, `SIGSEGV` or `SIGBUS` is delivered to that thread and handled on its alternate signal stack. A fault inside the guarded call is recovered; a fault anywhere else is a fatal fault (§15.4.5.5).
3. The handler records the fault address and signal and jumps back to the recovery point, which takes the sequence's fault branch.
4. The actor ends with reason `:foreign_fault` and enters the standard exit path (§15.4.10.1); its thread ends with it. Pending calls into it are answered as for any ended actor. The unwind report omits the foreign frames.
5. A guarded fault that occurs with no current actor (in `main`) has no supervisor to receive it and ends the process with fault 70.

The Silica frames and their return addresses are on the actor's own chunks, not on the foreign chunk, so the foreign function runs on a stack that holds no Silica frame.

**Dangerous actors: one thread each**

A dangerous actor (§15.1.1, `spawn_dangerous`, `spawn_dangerous_registered`, or a `:dangerous` supervisor row) runs on its own OS thread for its whole life; it is not scheduled on a carrier, so a foreign call that blocks suspends only that actor. The number of dangerous actors alive at once is therefore bounded by the host's thread limit (on macOS `kern.num_taskthreads`, 4096, so about the 4,080th `spawn_dangerous` fails; on Linux the host's thread or mapping limit).

When the host refuses to create the thread, the spawn gives back everything it took (identity, stack chunks, alternate stack, control block, the hold on the supervisor and, for a supervisor row, the row child's reference to the supervision block). The **spawning** actor then fails with `failure_reason` `(:explicit, :thread_limit)` (reason tag 4), delivered to its supervisor and to the `FailureReporter` like `(:explicit, :out_of_memory)` (§15.1.2.2). When the spawner is `main`, which is not an actor and has no supervisor, the process ends with a runtime abort, reason `the thread of a dangerous actor could not be created`, exit status 71 (§15.4.5.5). A spawn never returns a null or dead reference. A program that spawns many dangerous actors is the one that knows their number, so the failure is that program's to handle.

A hosted runtime starts a carrier's thread lazily. If the host refuses that thread because dangerous actors hold every thread, an actor adopted by that carrier goes to a carrier that runs, and the process ends only when no carrier runs at all. `migrate_actor` to such a carrier answers `:migration_blocked`.

**Unwind report for FFI faults**

The `reason` field is `:foreign_fault` (§15.4.11.2), which is what the report prints today (trials `ffi_addition/app_guarded_fault_trials`; `reason_tag` 5). The design lists a fault raised by a language-level check on the foreign call result as `:language_error`. The `stack_trace` notes the FFI boundary:

```
  [0]  <ffi call — foreign frames omitted>
       at src/my_module.silica:42
  [1]  my_module@handle_msg/2
       at src/my_module.silica:30
  [runtime dispatch frame — omitted]
```

**Limits**

- Planned, not implemented: only 16 MPK protection keys are available system-wide on x86-64; the design uses one for all Silica regions.
- AArch64 thread isolation costs one thread per dangerous actor, which is the only kind of actor that makes FFI calls. The cap on such threads is the host's; a pooled FFI worker that would lift the cap is not built.
- Faults in foreign code that corrupt the dangerous actor's thread beyond recovery end the process with a fatal fault report (§15.4.5.5, exit status 70). The report line is all that path writes (§15.4.5.5).

##### 15.4.13.6 Region Dump Format

When `FailureReporter.region_dump_limit()` returns a value greater than zero, the runtime captures all region handles held by the dying actor before their memory is reclaimed.

**Raw-byte layout in `region_dumps`**

The `string` in each `region_dumps` entry delivered to `handle_report` has the following layout:

```
[ memory data: N bytes ][ tag data: N/16 bytes (AArch64 MTE only) ]
```

- `N` is `min(region_dump_limit(), actual_region_size)` rounded down to the nearest 16-byte granule boundary.
- Tag data is present only on AArch64 with MTE enabled. Each byte of tag data encodes one MTE tag nibble (0x0–0xF) for the corresponding 16-byte granule of memory data. Tag data is absent on x86-64; the `string` contains only the memory data.
- The `uint64` in each `(uint64, string)` pair is a runtime-assigned region identifier, a monotonically increasing integer assigned at region creation time. It is an integer, not an atom, because atoms are never created at run time (§4.1.7). The report string prints it as `region:N`.

**Hex dump in the report string**

The `region_dumps` section of the unwind report string (§15.4.6.4) renders each region as a classic hex dump with an ASCII column, with MTE tags appended per row on AArch64:

```
  [0]  region:3  64 bytes captured of 4096 bytes  [MTE tags included]
       0000:  48 65 6c 6c 6f 20 57 6f  72 6c 64 0a 00 00 00 00  |Hello Wo rld.....|  [tags: 5 5 5 5 5 5 5 5]
       0010:  ...
```

Each row covers 16 bytes. The tag annotation lists the MTE tag (decimal nibble) for each byte of the row's granule — all 16 bytes of a granule share one tag, so 16 bytes per row produces one tag value per row. On x86-64 the `[tags: ...]` annotation is omitted.

---

#### 15.4.14 What Crash Containment Does NOT Guarantee

The following conditions are **not recoverable** via actor-level containment and will terminate the OS process:

- Bugs in the trusted runtime itself.
- Corruption of scheduler run queues or the actor registry.
- Faults occurring inside critical runtime sections (§15.4.2).
- Control-flow corruption (e.g. corrupted return addresses, PAC authentication failure).
- Kernel-delivered fatal signals unrelated to memory tagging (SIGKILL, SIGABRT from external sources, etc.).
- Hardware faults on the signal handling path itself.

This is the same philosophy as BEAM: recovery is permitted only when the analogue of the VM/runtime is trustworthy; otherwise the whole system stops.

---

#### 15.4.15 Development and Production Modes

##### 15.4.15.1 Development / Debug Mode

In debug builds the runtime should:

- **End** the entire process on any fault, regardless of the containment gate, with a fatal fault report (§15.4.5.5, exit status 70).
- Produce a full unwind report (§15.4.6.4) for every actor failure, including local variable values if DWARF debug info is present. A process-fatal fault writes only its report line (§15.4.5.5).
- Enqueue the report for delivery per §15.4.13.4 (`FailureReporter.handle_report` on the reporter thread); fall back to stderr if no `FailureReporter` actor is running or enqueue fails.

Rationale: in development, crashing immediately and noisily reveals bugs faster than silently recovering.

##### 15.4.15.2 Production Mode

In release builds the runtime should:

- Apply the containment gate (§15.4.4) and recover single-actor faults where invariants hold.
- Produce a full unwind report (§15.4.6.4) for every contained actor death, without local variable values. A process-fatal fault writes only its report line (§15.4.5.5).
- Enqueue the report for delivery per §15.4.13.4 (`FailureReporter.handle_report` on the reporter thread); fall back to stderr if no `FailureReporter` actor is running or enqueue fails.
- End the process with a fatal fault report (§15.4.5.5, exit status 70) when the gate fails. The report line is all that path writes (§15.4.5.5).

---

#### 15.4.16 Conflicts with the Current Specification

No conflicts remain between this section and other parts of `silica-specification.md`. The one previously listed, an example in §16.2.8 that called `recv()` from user code, has been corrected.

---

#### 15.4.17 Open Questions and Deferred Decisions

No open items. All previously deferred decisions have been resolved and their specifications incorporated into §15.4.

---

#### 15.4.18 Summary

| Layer | Mechanism | Guarantee |
|-------|-----------|-----------|
| Language | No UB, no raw pointers | No silent corruption possible from user code |
| Hardware (MTE) | Tag mismatch → synchronous SIGSEGV/SIGBUS | Memory misuse becomes deterministic signal |
| Signal handler | Containment gate (§15.4.4) | Gate passes → single actor dies, process continues; gate fails → process ends with the fatal fault report, status 70 |
| Process-fatal reports | One report line and a reserved status (§15.4.5.5) | Fault 70, runtime abort 71, the same on hosted and OS-free targets |
| Recovery (`siglongjmp`) | Non-local jump to per-actor recovery point | Mutator torn down cleanly; runtime stack intact |
| Actor isolation | Per-actor stacks (§15.1.2.2) | One actor's stack cannot corrupt another's; stack growth is transparent |
| Supervised child table | Runtime-owned rows created from `child_spec` | Supervisor notified of every child death regardless of cause; restart policy has stored spawn metadata |
| Supervision ingress | Dedicated high-priority channel per supervisor | Exit notifications arrive before ordinary `call`/`cast` backlog |
| Unified exit delivery | Runtime constructs and enqueues notification; no user code in dying actor | All failure causes covered uniformly; no double-notification race |
| Stack unwind (§15.4.6.4) | SFT-driven unwind before stack reclaim | Human-readable + LLM-parseable report enqueued to `FailureReporter` / `handle_report` (§15.4.13.4) |
| Policy | Required `Supervisor.init/1` plus runtime-owned supervisor behavior (§15.4.13) | Restart, shutdown, and escalation logic is applied by the runtime |

---

## 16. Message Passing

### 16.1 Call and cast semantics

#### 16.1.1 Synchronous Call
Messages can be sent synchronously, with the caller blocking until a reply is received:

```
call(actor: actor_ref, message: ActorMessage) -> Reply proc[concurrency]
```

**Semantics:**
- **Blocking**: The caller is suspended until the target actor returns a reply via the `(:reply, reply_value, new_state)` tuple
- **No Timeout**: `call()` has no timeout. The caller stays blocked until the target replies or ends. A caller that must stop waiting uses `call_with_timeout` (§16.1.1.2).
- **Immediate Death Detection**: If the target actor is dead, or ends before returning a reply, `call()` raises `actor_not_found` at once (§15.1.2.3).
- **Message Delivery**: The message is queued in the target actor's mailbox like any other message (if the actor is alive)
- **Reply Value**: The return type is determined by the `reply_value` in the behavior's `(:reply, reply_value, new_state)` return tuple, verified at compile time to match the `call()` return type

**Behavior Function Contract**: The target actor must be spawned with a **call-only** behavior function that returns `(:reply, Reply, State)`, where:
- `Reply` is the reply value sent back to the caller (becomes the return value of `call()`)
- `State` is the new actor state after processing the message

**Type Matching**: The type of the `call()` expression **must match** the `Reply` type from the behavior's return tuple:
```
call(actor, message) -> Reply
```

If the behavior returns `(:reply, int64, State)`, then `call()` returns `int64`.

**Type Checking Requirement**:
- The compiler **must** verify that `actor` was spawned with a call-only behavior (one that always returns `(:reply, ...)`)
- The compiler **must** verify that the Reply type in `(:reply, Reply, State)` matches the expected return type of `call()`
- If `actor` is spawned with a cast-only behavior (returns `(:no_reply, ...)`), the compiler reports a **type error** E2238 (CallToCastOnlyActor): `"cannot call() a cast-only actor"`
- If the behavior returns a union of both `(:reply, ...)` and `(:no_reply, ...)` forms, the compiler reports a **type error**: `"behavior has inconsistent return types; cannot determine if call-safe"`
- If Reply type does not match expected return type, the compiler reports a **type error**: `"reply type mismatch: expected X, got Y"`

The `message` argument must satisfy `ActorMessage` — typically `expr impl ActorMessage {}` (§3.3, §16.3.2) or a type that has `impl ConcreteType;` registered in `actormessage.silica`. The type of the message is not yet checked against the receiver's behaviour (known limitation, §16.3.2).

#### 16.1.1.1 Supervisor Call

Supervisor maintenance uses a separate synchronous builtin:

```
call_supervisor(supervisor: supervisor_ref, message: SupervisorMessage) -> {
    tag: :child_started | :ok | :children | :count | :child_info | :error,
    child: actor_ref,
    status: atom,
    children: List[
        {
            id: atom,
            agent_type: atom,
            child: actor_ref,
            restart: :permanent | :temporary | :transient
        },
        mem(normal)
    ],
    count: int64,
    child_info: {
        id: atom,
        agent_type: atom,
        child: actor_ref,
        restart: :permanent | :temporary | :transient
    },
    error: atom
} proc[concurrency]
```

`call_supervisor` accepts only `supervisor_ref`, not `actor_ref`. Its return type is the concrete record shown above; it is not inferred from the message variant. Supervisors do not accept ordinary `call()` or `cast()`.

#### 16.1.1.2 Call with a Timeout

```
call_with_timeout(actor: actor_ref, message: ActorMessage, timeout_ms: uint64)
    -> (:reply, Reply) | :timeout   proc[concurrency]
```

`call_with_timeout` is `call()` with a limit on how long the caller waits. Every type rule of §16.1.1 and §16.2.6 applies to it unchanged, including the rule against calling `self()`.

- If the reply arrives within `timeout_ms` milliseconds of the message being enqueued, the result is `(:reply, reply_value)`.
- Otherwise the result is `:timeout`. The request is not withdrawn: if it is still queued, the target still handles it. The runtime discards the reply the target returns later. That reply never reaches the caller, its mailbox, or any later call.
- If the target is dead, or ends before replying within the timeout, `call_with_timeout` raises `actor_not_found`, as `call()` does. Once `:timeout` has been returned, nothing further happens to the caller.
- A `timeout_ms` of `0` enqueues the message and returns `:timeout` without waiting.
- Time is measured on the monotonic clock (§22.14).

**Implementation status (2026-12-02).** `call_with_timeout` is implemented on all five targets (Apple Silicon, Linux AArch64, Linux x86-64, ESP32-S3, NUCLEO-L476RG; commit `5acf34150a`). The hosted runtimes arm an ordinary timer from the timer service on a 192-byte call record; the board runtimes settle the call node once, by the reply, the target's end or the timer. A late reply is discarded, a limit of 0 returns `:timeout` at once, and a caller sharing a carrier with a busy target still returns `:timeout`. Trials: `trials/call_with_timeout_addition` (7) and the rejections `error_enforcement_addition/call_with_timeout_*` (cast-only target, self call, a limit that is not `uint64`). Implementation notes: [call_with_timeout_notes.md](call_with_timeout_notes.md). The earlier status (2026-10-23) read: `call_with_timeout` was not implemented. The monotonic clock and the timers of §22.14 (`monotonic_time`, `current_time`, `send_after`, `cancel_timer`, `timer_ref`) exist on all four targets since 2026-10-23, and `monotonic_time_uint64` on all five targets since 2026-12-20, so a behaviour that must wait with a timeout arms a timer and continues when its message arrives (trials/timers_addition/receive_after_pattern).

#### 16.1.2 Asynchronous Cast
Messages can be sent asynchronously without blocking, with success/failure indication:

```
cast(actor: actor_ref, message: ActorMessage) -> boolean proc[concurrency]
```

**Semantics:**
- **Non-Blocking**: The caller returns immediately; the message is queued and processing continues without waiting for a response
- **No Reply Expected**: The target behavior must return `(:no_reply, new_state)` — no reply is sent back to the caller
- **Immediate Death Detection**: Returns `false` immediately if the actor is already dead (does not queue the message)
- **Success/Failure**: Message is successfully enqueued if the actor exists and is alive; the message is dropped and `cast` returns `false` if the actor doesn't exist or is dead. The sender is not ended and goes on
- **Result**: `true` when the message was enqueued, `false` when it was not because the actor has ended or never existed. A `cast` never raises `actor_not_found`. A sender that must know whether its message was accepted reads the result; a sender that does not care ignores it. `true` does not mean the message will be handled: the actor can end before it reaches the message (§16.1.4). No mailbox-full case exists, since mailboxes are unbounded. `cast_device` follows the same rule. `cast_registered`, `cast_dangerous_registered` and `cast_device_registered` do not: they raise `actor_not_found` when no live actor holds the name (§20.3.1). `cast_exit` also returns `false`, for its own reason (§15.1.2.5). A `cast` to a call-only actor found at run time is still a calling-convention mismatch (§16.2.6.4).

**Implementation status (2026-11-16).** Until this date a `cast` to an ended actor raised `actor_not_found` and ended its sender. The runtime entry of `cast` and `cast_device` now returns the enqueue routine's result on all five targets. Built and run: Apple Silicon macOS (trials `actors_addition/cast_to_ended_actor_returns_false`, `actors_addition/identity_dead_ref_raises` and `transport_addition/app_transport_tcp_close_after_end`). Changed but not run: Linux AArch64, Linux x86-64 and STM32-L476RG_raw (not built), and ESP32-S3_raw (the runtime was assembled into an image, which was not run); their goldens for the changed trials are not regenerated.

**Behavior Function Contract**: The target actor must be spawned with a **cast-only** behavior function that returns `(:no_reply, new_state)`.

**Type Checking Requirement**:
- The compiler **must** verify that `actor` was spawned with a cast-only behavior (one that always returns `(:no_reply, ...)`)
- If `actor` is spawned with a call-only behavior (returns `(:reply, ...)`), the compiler reports a **type error** E2237 (CastToCallOnlyActor): `"cannot cast() to a call-only actor"`
- If the behavior returns a union of both `(:reply, ...)` and `(:no_reply, ...)` forms, the compiler reports a **type error**: `"behavior has inconsistent return types; cannot determine if cast-safe"`

Mailboxes are unbounded queues that can grow without limit, so messages are never rejected due to mailbox capacity. The `message` argument must satisfy `ActorMessage` — typically `expr impl ActorMessage {}` (§3.3, §16.3.2) or a type that has `impl ConcreteType;` registered in `actormessage.silica`. The type of the message is not yet checked against the receiver's behaviour (known limitation, §16.3.2).

#### 16.1.3 Message Ordering
Each actor's mailbox is a queue containing all messages from all actors that **call** or **cast** to it. Messages are processed in standard queue ordering: first-received, first-processed (FIFO). Messages from the same origin actor maintain order relative to each other, but messages from different origin actors are interleaved in the order they arrive at the actor's mailbox. Both `call()` and `cast()` messages are interleaved in arrival order.

```
call(actor, msg1)
call(actor, msg2)
cast(actor, msg3)
// actor receives msg1, msg2, msg3 in order (FIFO)
// caller of msg1 blocks until reply; caller of msg2 blocks until msg1 replies; cast returns immediately
```

#### 16.1.4 Message Delivery
Messages are delivered exactly once, in FIFO order. The actor runtime processes messages from the mailbox queue sequentially, passing each message to the behavior function along with the current state. The behavior function returns a tagged tuple that indicates whether to return a reply (for `call()`) and what the new state should be:

- **`(:reply, reply_value, new_state)`** — For `call()` messages: return `reply_value` to the caller, update state to `new_state`
- **`(:no_reply, new_state)`** — For `cast()` messages: no reply sent, update state to `new_state`

**Message Delivery to Terminated Actors:**

When a message is sent to an actor that has terminated, the following behavior applies:

- **Messages are Dropped**: Messages sent to terminated actors are dropped (not queued) and will never be delivered
- **`call()` Raises**: `call()` raises `actor_not_found` when targeting a terminated actor (§16.1.1)
- **`cast()` Returns `false`**: `cast()` to a terminated actor returns `false` and the sender goes on (§16.1.2)

**Implementation status (2026-10-16; `cast` changed 2026-11-16).** `actor_not_found` cannot be caught: Silica has no exception handler. A `call` that raises it ends the sender. A sender that is an actor fails with `failure_reason` `(:explicit, :actor_not_found)` (reason tag 4). When the sender is `main`, which has no supervisor, the process writes `actor_not_found` to standard error and exits with status 1 (§15.4.5.5). A caller that must not fail uses a reference it knows to be alive, or learns of the end of an actor through supervision or a monitor (trial `actors_addition/identity_dead_ref_raises`). Since 2026-11-16 a `cast` does not raise it: a `cast` to an ended actor returns `false` (§16.1.2, which states what was built and run).
- **No Delivery Guarantee**: There is no guarantee that messages sent to an actor will be delivered if the actor terminates before message processing

**Termination Detection:**

An actor is considered terminated when:
- The actor stops itself with `stop_self` or `fail_self`, or another actor ends it with `remove_actor` or `kill_abnormal` (§15.1.2.3)
- The actor encounters an unrecoverable error and the runtime terminates it
- The actor is explicitly terminated by the runtime (e.g., via supervisor actions)

**Message Delivery Semantics:**

```silica
// Actor A casts a message to Actor B
actor_b_ref: actor_ref <- spawn(initial_state, behavior_fn, stack_policy(0, :keep_last_message));

// Actor B terminates (for any reason)
// ... Actor B terminates ...

// Actor A casts a message to terminated Actor B
cast(actor_b_ref, SomeMessage {});  // Returns false; Actor A goes on

// Actor A calls (expects reply) from terminated Actor B
call(actor_b_ref, SomeRequest {});  // Raises actor_not_found exception

// A cast to a terminated actor returns false; a call to one raises actor_not_found,
// which cannot be caught and ends the caller
```

**Race Conditions:**

There is a potential race condition between actor termination and message passing:

- **Message Sent Before Termination**: If a message is sent before the actor terminates, it will be delivered normally
- **Message Sent After Termination**: If a message is sent after the actor terminates, it will be dropped
- **Message Sent During Termination**: If a message is sent while the actor is terminating, delivery behavior is implementation-dependent (typically dropped)

**Best Practices:**

To avoid message loss:
- Use actor supervision and monitoring to detect actor termination
- Implement application-level acknowledgments for critical messages
- Use actor references that are known to be alive before calling or casting

### 16.2 Message Receive Semantics

#### 16.2.1 Runtime Message Reception
Message reception is handled automatically by the actor runtime system. The `recv()` operation is not available for direct use in user code:

```
recv() -> Msg proc[concurrency]  // Runtime internal function
```

User behavior functions receive messages as parameters rather than calling `recv()` directly. **Outbound messaging** (`call`, `cast`, etc.) is **allowed** inside the behavior body when effects permit; only **reception** is reserved to the runtime loop (see §15.1.2).

#### 16.2.2 Mailbox Semantics
Ordinary actors have exactly one FIFO mailbox that queues incoming messages. Runtime-managed supervisors have a supervisor-call queue for `call_supervisor` maintenance requests plus a supervision ingress — a high-priority channel drained before supervisor calls each scheduling turn. See §15.4.9.

```
Mailbox State:
┌─────────────────────────────────┐
│ Message 3 (newest)             │
├─────────────────────────────────┤
│ Message 2                      │
├─────────────────────────────────┤
│ Message 1 (oldest)             │
└─────────────────────────────────┘

recv() returns Message 1, removes it from queue
```

**Unbounded Mailbox Queues:**

Actor mailboxes are implemented as unbounded queues that can grow without limit:

- **No Size Limits**: Mailboxes have no fixed size limits and can grow to accommodate any number of messages
- **Dynamic Growth**: Mailboxes dynamically allocate memory as needed to store incoming messages
- **No Overflow**: Messages are never rejected due to mailbox capacity - all messages are accepted and queued
- **Memory Management**: The runtime manages mailbox memory allocation and deallocation automatically
- **Unlimited Capacity**: Mailbox capacity is limited only by available system memory, not by fixed queue sizes

**Memory Considerations:**

While mailboxes are unbounded, developers should be aware of memory implications:

- **Memory Consumption**: Unbounded mailboxes can consume significant memory if message production exceeds consumption
- **Memory Pressure**: Very large mailboxes may cause system memory pressure, potentially affecting other actors
- **Backpressure**: Applications should implement application-level backpressure if message production consistently exceeds consumption
- **Monitoring**: Runtime may provide monitoring capabilities to track mailbox sizes and memory usage

**Message Acceptance Guarantees:**

`cast()` operations accept the message or return `false`:

- **`cast()`** always accepts messages - never fails due to mailbox capacity
  - Messages are always queued successfully
  - No blocking - returns immediately after queuing message
  - No capacity errors - mailboxes never reject messages
  
- **`cast()` Function**: Accepts messages for existing actors or returns `false`
  - Message is successfully enqueued if actor exists and is alive
  - Returns `false` if the actor doesn't exist or has terminated
  - Never fails due to mailbox capacity - mailboxes are unbounded

**Performance Characteristics:**

Unbounded mailboxes provide predictable performance characteristics:

- **Enqueue Performance**: Message enqueueing is O(1) amortized - constant time per message
- **Memory Allocation**: Memory allocation occurs as needed, with minimal overhead per allocation
- **Queue Growth**: Queue growth is transparent to producers—no performance degradation as queue grows
- **Processing Latency**: Message processing latency may increase as queue size grows (more messages to process)

**Cross-References:**
- See Section 16.1.2 (Asynchronous Cast) for `cast()` exception handling semantics
- See Section 16.1.1 (Asynchronous cast) for `cast()` behavior
- See Section 15.1.2.4 (Message Delivery During Migration) for message delivery during migration
- See Section 12.1 (Region-Based Memory Management) for memory management details

#### 16.2.3 Message Type Validation

**Compile-Time Checking**: The compiler verifies message types match the behavior's parameter type.

**Runtime Checking**: If a message of the wrong type is sent to an actor (e.g., through indirect routing, message forwarding, or type system bypasses), the behavior receives a message that does not match the expected type. The behavior's pattern matching will fail to match any case, resulting in a **runtime error**:

```
error: message type mismatch at runtime
  - behavior expects: MessageType
  - received: DifferentType
  - no matching pattern in case expression
  - actor terminates
```

This is a **runtime error**, not a compile-time error, because type information may not be fully available until runtime in some actor routing scenarios.

#### 16.2.4 Message Patterns in Behavior Functions
Behavior functions receive messages as parameters and can use pattern matching on them:

```
fn selective_receiver(msg: msg_type, state: unit) -> (:no_reply, unit) {
    sequence proc[concurrency]
        result: unit <- case msg of {
            (:request, data: int64) -> handle_request(data)
            (:ping) -> handle_ping()
            (:shutdown) -> { shutdown_cleanup(); () }
        };
    produces pure (:no_reply, state) end
}
```

The message parameter is automatically provided by the actor runtime when a message is received. Pattern matching exhaustiveness is checked at compile time; if a message arrives that matches no pattern, it is a runtime error.

### 16.2.5 Call vs Cast

**Synchronous `call()`** and asynchronous **`cast()`** provide two message-passing patterns:

| Aspect | `call()` | `cast()` |
|--------|----------|---------|
| **Blocking** | Yes — caller blocks until reply | No — returns immediately |
| **Return Value** | Reply from behavior | `atom` (always returns unit on success) |
| **Behavior Return** | `(:reply, reply_value, new_state)` | `(:no_reply, new_state)` |
| **Use Case** | Request-reply patterns | Fire-and-forget notifications |
| **Target Has Ended** | raises `actor_not_found` | returns `false` |

**Usage Guidance:**
- Use `call()` for **request-reply** patterns where the caller needs a response before continuing
- Use `cast()` for **notifications** or **commands** where no reply is expected
- A `call()` to a terminated actor raises `actor_not_found`; a `cast()` to one returns `false` (§16.1.4)

**Outbound FFI:** Foreign library calls use cast-only client and FFI worker actors; results are delivered by cast. See [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) §4.

### 16.2.6 Compiler Type Checking for Calling Conventions

The compiler enforces strict type checking to prevent misuse of `call()` and `cast()` with incompatible actors.

#### 16.2.6.1 Behavior Return Type Consistency

**Rule**: Each behavior function must return **exactly one of**:
- `(:reply, Reply, State)` for all code paths (call-only behavior)
- `(:no_reply, State)` for all code paths (cast-only behavior)

**Compiler Error**: If any code path returns `(:reply, ...)` and any code path returns `(:no_reply, ...)`, the compiler reports a **type error**:
```
error: behavior has inconsistent return types
  - some paths return (:reply, ...)
  - some paths return (:no_reply, ...)
  - cannot determine if behavior is call-safe or cast-safe
  - split into two separate behaviors
```

#### 16.2.6.2 Call Type Checking

**Rule**: `call(actor_ref, message)` is only valid if `actor_ref` was spawned with a call-only behavior (returns `(:reply, ...)` exclusively).

**Compiler Error**: If `call()` is used on an actor spawned with a cast-only behavior, the compiler reports E2238 (CallToCastOnlyActor):
```
error: cannot call() a cast-only actor
  - actor was spawned with a behavior returning (:no_reply, ...)
  - use cast() instead, or create a separate actor with a call-only behavior
```

A `call` whose result is bound to a type other than the callee's reply type is **E2003** (`call returns int64, expected string`).

#### 16.2.6.3 Cast Type Checking

**Rule**: `cast(actor_ref, message)` is only valid if `actor_ref` was spawned with a cast-only behavior (returns `(:no_reply, ...)` exclusively).

**Compiler Error**: If `cast()` is used on an actor spawned with a call-only behavior, the compiler reports E2237 (CastToCallOnlyActor):
```
error: cannot cast() to a call-only actor
  - actor was spawned with a behavior returning (:reply, ...)
  - use call() instead to receive a reply
```

#### 16.2.6.4 Tracking Actor Calling Convention

The compiler tracks the calling convention of each `actor_ref` based on:
1. The behavior function passed to `spawn()`
2. The return type of that behavior function
3. All code paths in the behavior must consistently return one form

This information is used at call sites of `call()` and `cast()` to enforce the type checking rules above: E2237 (CastToCallOnlyActor) for a cast that reaches a call-only actor, E2238 (CallToCastOnlyActor) for a call that reaches a cast-only actor.

**Where the convention travels.** The compiler follows the convention wherever a reference flows and it can see the flow: through variables, function parameters and results, tuple and record fields, list elements, actor state and message fields. A `supervisor_ref` has no calling convention; it is used only with `call_supervisor`.

**Run-time check where the convention is unknown.** Some references reach a call site with no convention the compiler can determine: a reference returned by `whereis` (§20.3.1), a `child` field in a `call_supervisor` reply, a reference in an exit report (§15.4.10.5), or a reference read from a message or state field whose type does not record where it came from. The runtime records each actor's calling convention when the actor is spawned. A `call()`, `call_with_timeout()` or `cast()` through a reference whose convention is unknown at compile time compares that recorded convention with the operation before enqueuing anything. On a mismatch, nothing is enqueued and the calling actor fails with `failure_reason` `:language_error`. In `main`, which is not an actor, the mismatch is the language-level failure of §15.4.5.5: `language_error` on standard error and exit status 1. The same check covers `send`, `cast_registered` and `call_registered`. The runtime's own delivery of unwind reports to the `FailureReporter` (§15.4.13.4) makes the same comparison: a reporter whose behavior is call-only gets nothing enqueued, and the report falls back to standard error as for any failed enqueue. An actor whose behavior has no recorded convention (a runtime-managed behavior) is not checked.

#### 16.2.6.5 Self-Call Deadlock Prevention

**Rule**: `call(self(), message)` is a **compiler error**. An actor cannot call itself synchronously, as this would cause a deadlock.

**Compiler Error** (E2240 CallToSelf): If an actor behavior attempts `call(self(), ...)`, or a `call` whose target is a name bound from `self()`:
```
error: cannot call(self(), ...)
  - self() returns the current actor's reference
  - calling self() would deadlock (actor waits for reply from itself)
  - use cast(self(), ...) for asynchronous self-messages instead
```

**Rationale**: The calling actor is suspended waiting for a reply from the same actor that is handling the current message. The reply can never come, resulting in permanent deadlock.

**Alternative**: If an actor needs to message itself, use `cast(self(), ...)` (asynchronous), which enqueues the message for later processing after the current message completes.

**Implementation status (2026-12-02).** The compiler rejects `call(self(), ...)`, `call_with_timeout(self(), ...)` and both through aliases bound from `self()` with E2240 (trials `error_enforcement_addition/call_with_timeout_to_self_direct` and `_to_self_alias`).

#### 16.2.6.6 Migration Message Handling

**Migration Control**: Actor migration between cores is initiated only by the program, with `migrate_actor()` or a `pin_actor_to_*` helper; the runtime never starts one (Actor Pinning Policy, §15.1.2). These requests are delivered to the actor as control messages that are **handled by the runtime**, not by the behavior function.

**Semantics**:
- Migration messages are processed **outside** the normal message handler
- The behavior function does not see or handle migration messages
- During migration, the actor's state is preserved and moved to the target core
- Message ordering and reply guarantees still hold (see §15.1.2.4)

**Programmer Perspective**: Migrations appear as transparent core movements. The behavior function continues processing messages normally; state transfers are handled by the runtime.

### 16.2.7 Supervisor Actors

**Concept**: Supervisors monitor and manage child actors. A supervisor is a runtime-managed process (see §15.4.8.1) created by `spawn_registered_supervisor`; it uses the required `Supervisor` trait (§15.4.13) for restart policy and child specifications.

**Full specification**: See **§15.4 Supervision and Fault Tolerance**, which covers supervisor registration and `call_supervisor` (§15.4.8), the high-priority supervision ingress (§15.4.9), failure notification paths (§15.4.10), failure payload format (§15.4.11), restart and shutdown protocols (§15.4.12), and the `Supervisor` trait (§15.4.13).

**Note on mailbox model**: Supervisors have a runtime-owned supervisor-call queue and a supervision ingress (§15.4.9.2). The runtime drains the supervision ingress before handling `call_supervisor` maintenance calls on each scheduling turn. Ordinary actors have only the standard mailbox.

### 16.2.8 Backpressure and Mailbox Management

**No Built-in Backpressure**: The runtime does not provide automatic backpressure mechanisms. Mailboxes are unbounded and will grow indefinitely if producers vastly outpace receivers.

**Programmer Responsibility**: Applications must implement backpressure strategies suitable for their use case:

- **Request/Response Pattern**: Use `call()` instead of `cast()` to naturally slow producers (caller blocks until reply)
- **Explicit Acknowledgments**: Have receivers cast acknowledgment messages back to producers
- **Bounded Queues**: Maintain application-level message queues with size limits
- **Throttling**: Have producers monitor receiver state and throttle message rate
- **Priority Queues**: Route critical messages separately from bulk messages

**Example: Backpressure via Acknowledgments**

The producer sends the next unit of work only after the worker acknowledges the previous one. Neither behavior waits: each handles one message and returns (§16.2.1).

```silica
// actormessage.silica declares: impl (:work, int64, actor_ref); impl (:ack);

// Worker: handles one unit, then acknowledges it to the producer.
fn worker(msg: (:work, int64, actor_ref), state: int64) -> (:no_reply, int64) {
    case msg of {
        (:work, n: int64, producer: actor_ref) -> {
            sequence proc[concurrency]
                _: atom <- cast(producer, (:ack) impl ActorMessage {});
            produces pure (:no_reply, state + n) end
        }
    }
}

// Producer: state is (worker, next unit). Each :ack releases the next unit.
fn producer(msg: (:ack), state: (actor_ref, int64)) -> (:no_reply, (actor_ref, int64)) {
    case state of {
        (w: actor_ref, next: int64) -> {
            sequence proc[concurrency]
                _: atom <- cast(w, (:work, next, self()) impl ActorMessage {});
            produces pure (:no_reply, (w, next + 1)) end
        }
    }
}
```

### 16.3 Message Types and Serialization

#### 16.3.1 ActorState Trait
The `ActorState` trait is a marker trait that must be implemented by types used as actor initial state:

```
// actorstate.silica (stdlib)
export trait ActorState;

// Types used as actor initial state must declare impl:
// impl { field1: T1, field2: T2 };
```

Only the `initial_state` parameter in `spawn(initial_state, ...)` must implement `ActorState`. The trait is only implemented for **inline** composite types (records, tuples, etc.) with an explicit `impl ConcreteType;` in `actorstate.silica` — no blanket implementations for primitive types.

#### 16.3.2 ActorMessage Trait
The `ActorMessage` trait is a **marker trait** used only for type checking: it declares **no methods** and carries **no associated functions**. Mailbox delivery uses **`call()`** (synchronous) and **`cast()`** (asynchronous); implementations do not define behavior.

```
// actormessage.silica (stdlib)
export trait ActorMessage;

// Types used as messages must declare impl:
// impl (:tag, payload_type);
```

**Required explicit marker.** A type may be used as the payload of `cast()` **only** if `ActorMessage` is established by one of the forms below. The compiler **must not** infer `ActorMessage` from the structure of the payload alone (no automatic or default implementation).

**Forms** (marker only; **no trait methods** — empty `{}` when a brace body is present):

1. **In-place payload marker (usual at `cast` / `cast`):** `expr impl ActorMessage impl_marker_body` as the **message operand** (§3.3). The postfix binds to `expr` (the message value). `impl_marker_body` is empty or `{}` only. **Example:** `cast(peer, (:job, "run", 7) impl ActorMessage {})`. This is syntactic sugar that the compiler desugars to an `impl` lookup in `actormessage.silica`.
2. **Type-level (optional, for reuse):** `impl ConcreteType;` in `actormessage.silica`, where `ConcreteType` is an **inline** type expression (§3.4.2).
3. **Tagged tuple alternate spelling** (§16.3.2.1): `(:tag, T1, …, Tn) impl ActorMessage;` — equivalent to `impl (:tag, T1, …, Tn);` in `actormessage.silica`.

**Well-formedness:** For `impl (:tag, T1, …, Tn);` in `actormessage.silica` or for `expr impl ActorMessage {}` where `expr` has a tagged-tuple type, each `Ti` must already satisfy `ActorMessage` (via (1)–(2) at component use sites or type-level `impl`). Similarly for inline records `{ f1: T1, … }`. Mutual recursion is rejected unless resolved by declaration order rules defined by the implementation.

**Known limitation: the message type is not checked against the receiver.** The intent is that the compiler checks the type of the message being sent, when using `ActorMessage`, against the types of the receiving actor's behaviour. This check is not yet implemented. An `actor_ref` carries no message type, so a message whose type differs from the behaviour's message parameter type is accepted, and the receiver reads it as its own parameter type. A bare float literal in a message position is typed `float64` and a bare integer literal `int64`, whatever the receiver declares. The spawn state is checked: `spawn` checks the initial state against the behaviour's state parameter. The message check is planned as separate work; no design for it is given here.

**Identity:** There are no user-declared type names (§3.4.2). Two structurally identical inline types are the same type for matching purposes (§8.2.2). `impl ConcreteType;` in `actormessage.silica` applies to that **exact** inline type; `expr impl ActorMessage {}` establishes the marker for the static type of `expr` at that expression.

**Example (worker + client):**

```silica
fn worker(
  msg: { seq: int64, reply_to: actor_ref },
  state: int64
) -> int64 {
    sequence proc[concurrency]
        result: int64 <- case msg of {
            { seq: n, reply_to: r } -> {
                cast(r, (:job, "done", n) impl ActorMessage {});
                state + n
            }
        };
    produces
        pure result
    end
}

fn client(peer: actor_ref, reply: actor_ref) -> atom {
    sequence proc[concurrency]
        cast(peer, (:job, "run", 7) impl ActorMessage {});
        cast(peer, { seq: 1, reply_to: reply } impl ActorMessage {});
    produces
        pure ()
    end
}
```

The `impl ActorMessage {}` suffix is required on each message operand unless a matching `impl ConcreteType;` entry in `actormessage.silica` is already registered for that payload type. The `{}` is empty because `ActorMessage` defines no methods.

A message that does not satisfy `ActorMessage` is **E2005** (`message must satisfy ActorMessage (§16.3.2); use expr impl ActorMessage {}`).

#### 16.3.2.0.1 ActorMessage Marker Syntax Quick Reference

**Usual Pattern (at `call` and `cast` call sites):**
```silica
cast(actor_ref, MESSAGE_VALUE impl ActorMessage {})
cast(actor_ref, MESSAGE_VALUE impl ActorMessage {})
```

**Examples:**
```silica
// Inline record message
cast(actor, { command: "start", reply_to: self() } impl ActorMessage {})

// Tagged tuple message
cast(actor, (:ping, 42) impl ActorMessage {})

// Primitive type (if ActorMessage is implemented for it)
cast(actor, "hello" impl ActorMessage {})
```

**When Optional:** The `impl ActorMessage {}` suffix can be omitted if a type-level `impl ConcreteType;` entry in `actormessage.silica` is already registered for that payload type:
```silica
// In actormessage.silica: impl { command: string, reply_to: actor_ref };

// Now you can omit the postfix:
cast(actor, { command: "go", reply_to: self() })  // ✓ works
```

**Type-Level Declaration (for reuse — in actormessage.silica):**
```silica
// actormessage.silica — declare once
impl { seq: int64, reply_to: actor_ref };
```

```silica
// Use multiple times without postfix
cast(actor1, { seq: 1, reply_to: self() })
cast(actor2, { seq: 2, reply_to: self() })
cast(actor3, { seq: 3, reply_to: self() })
```

#### 16.3.2.1 Tagged tuple messages (user-defined inline types)

A **tagged tuple type** is written `( :tag, T1, …, Tn)` where `:tag` is an **atom literal** in the **first type position** (see §3.7). It denotes a nominal message shape: values are tuples whose first component is **exactly** the atom `:tag`, followed by components matching `T1 … Tn`. This is **not** the same as `(atom, T1, …)` (any atom in the first slot).

**Required syntax** — one of the following (no method bodies; `impl_marker_body` per §3.4.9). Component types must already have `ActorMessage` in scope:

```silica
// In actormessage.silica:
impl int64;

impl (:bob, int64);

impl string;
```

Or at call site (postfix form):
```silica
(:ping, string, int64) impl ActorMessage;
```

The second form is an **alternate spelling** of the first for tagged tuple types only (same semantics, not a separate mechanism).

Values can be sent with the **in-place** marker (usual form):

```silica
cast(actor, (:bob, 42) impl ActorMessage {})
cast(actor, (:ping, "hi", 7) impl ActorMessage {})
```

Or, if `impl (:bob, int64);` is declared in `actormessage.silica`, the operand may omit the postfix for that type.

Behavior functions use the tagged tuple type in the message parameter position:

```silica
fn worker(msg: (:bob, int64), state: int64) -> int64 proc[concurrency] {
    case msg of {
        (:bob, n: int64) -> state + n;
    }
}
```

**Well-formedness:** Each `Ti` in `( :tag, T1, …, Tn)` must satisfy `ActorMessage` (see type-level `impl` or in-place markers on subvalues where applicable) before the tagged-tuple type-level `impl` is accepted.

#### 16.3.3 Message Type Safety
Messages must satisfy `ActorMessage` through an **in-place** postfix on the operand (§3.3, §16.3.2) **or** a type-level `impl ConcreteType;` registered in `actormessage.silica`:

```silica
actor_ref: actor_ref <- spawn(0, handler, stack_policy(0, :keep_last_message))
cast(actor_ref, { data: 42, reply_to: some_actor } impl ActorMessage {})
cast(actor_ref, 42 impl ActorMessage {})
cast(actor, (1, true) impl ActorMessage {})
```

#### 16.3.4 Cast-Back Pattern
Messages can include a `reply_to` field containing an `actor_ref` for casting responses back:

```
fn handler(msg: { data: int64, reply_to: actor_ref }, state: State) -> State {
    case msg of
        {data, reply_to} ->
            // Process request and cast response back
            cast(reply_to, { result: data * 2 } impl ActorMessage {})
            // ... update state ...
    end
}
```

The `reply_to` field is optional - messages without it cannot be used for cast-back, but this is enforced at compile time through field access checks. Attempting to access `reply_to` on a message type that doesn't have it results in a compile-time error.

#### 16.3.5 Message Passing Guarantees
- **Type Safety**: Messages are type-checked at compile time — they must satisfy `ActorMessage` (§16.3.2) via `expr impl ActorMessage {}` on the payload and/or explicit `impl ConcreteType;` in `actormessage.silica`
- **Trait Checking**: All type inference and trait checking happens at compile time, not runtime
- **Compile-Time Verification**: Field access (e.g., `reply_to`) is verified at compile time - attempting to access a field that doesn't exist in the message type results in a compile-time error
- **Immutability**: Message data cannot be mutated after it is queued for delivery
- **Isolation**: Message contents are copied between actors
- **Cast to an Ended Actor**: `cast()` returns `false` if the target actor has terminated (§16.1.2)
- **Actor Reference Type**: `actor_ref` is a primitive type (like `int` or `boolean`), not parameterized by message type


### 16.4 Wire Transport

**Important: transport is a full and equal citizen of Silica.** Data transport is a full behavior of modern computing devices, so it is built into the language and its compiler and checked by the effect system (the `transport` effect, §9.1.1), as actors and regions are; it is not an add-on library.

Values cross a link as **frames**, byte strings (§4.1.6) written and read by a **wire protocol** the
language provides. Transport is three concerns: what may cross (a property of the type, read at each call),
how bytes are spelled (a wire protocol, one built-in implementation per protocol tag, a closed set), and how
bytes travel (a carrier, one built-in implementation per carrier kind, a closed set). This section is normative
for the first two; carriers and framing are specified when they are built (transport_serialization_design.md
§5 and §6). Decoding is validation: every received byte is untrusted input, and a decoder never answers
partial data.

#### 16.4.1 encode and decode

```
encode(F, x: T) -> string                                                proc[mem(<any kind>), transport]
decode(F, bytes: string) -> (:ok, T) | (:rejected, atom)                 proc[mem(<any kind>), transport]
decode(F, bytes: string, { max_bytes: N, max_depth: D, max_length: L }) -> (:ok, T) | (:rejected, atom)
decode(F, bytes: string, { ... }, r: region(L, normal)) -> (:ok, T) | (:rejected, atom)   // T with ref?(L, S, rec) slots
```

- `F` is a **protocol tag literal**, a one-atom tagged tuple such as `(:etf)`. It is never a run-time
  value: the implementation is selected at compile time. A variable, or a tag the language does not name,
  is E2408; a tag the language names but the build's target does not provide is E2410 (§16.4.6).
- `T` is static. For `encode` it is the type of `x`. For `decode` it is resolved from context as a
  `List[Collectable, S]` is (§8.2.4): the binding annotation, the parameter or return position, or the
  scrutinee of a `case`; a `decode` whose `T` cannot be resolved is E2403.
- `T` must be transportable (§16.4.2): E2401 names the first component that cannot cross, E2404 a sum whose
  variants a decoder could not tell apart.
- The **limits** are an optional third argument of `decode`: a record literal whose fields are integer
  literals, any subset of `max_bytes`, `max_depth` and `max_length`, and `utf8: true` or `false`. They
  are compile-time constants baked into the derived decoder, so one derived decoder exists per (protocol,
  type, limits). `max_bytes` is the largest frame `decode` reads (default 1 MiB); `max_depth` the deepest
  nesting it follows (tuples, records and lists count one level each; a recursive slot counts nothing of
  its own, the tuple it holds counts; default 64); `max_length` the longest list, string or buffer it
  builds (default `max_bytes`). A type whose size is not fixed (it holds a `string`, a list or a recursive
  slot) requires `max_bytes`; its absence, a limits argument that is not a literal record, a region
  argument for a type without slots, or a missing region for a type with slots, is E2402.
- A type with a `ref?(L, S, rec)` slot (§4.2.2) decodes into a **region the caller owns**: the fourth
  argument, `region(L, normal)` with the slot's lifetime; each present slot of the result is an
  `alloc_rec` cell in that region.
- Both builtins are transport operations: the sequence that calls them declares `transport` (§9.1.1, E3013
  when it is missing) beside an allocation effect of any `mem(...)` kind, `sequence proc[mem(normal), transport]`
  being the usual form. The compiler derives their bodies
  from `T`; a program never writes a protocol's bytes itself. There is nothing to declare: the earlier
  marker traits `Transportable` and `Recreatable` are not part of the language, and an `impl` of either is
  E2411. `decode` and the FFI wrapper specification's `recreate` (§7.7 there) are one mechanism: the same
  type-directed walk, the same limits, the same rejection atoms and the same call-site rule.

**Errors.** `encode`, `decode` and `recreate` take a format tag and a value, and `decode` may add a limits record as a third argument; another argument count is **E2005**. The result type of `decode` comes from its binding (E2403, §16.4.10).

An `encode` or `recreate` whose result type cannot be taken from its binding is **E2003**; give the binding a type.

#### 16.4.2 Transportable types

| Type (§4) | Crosses | On the wire |
| --- | --- | --- |
| `unit`, `boolean` | yes | the unit value; a boolean |
| `int8` … `int64`, `uint8` … `uint64` | yes | an integer; decoded in its own width, a number outside the width is `:out_of_range` |
| `float16`, `float32`, `float64` | `float64`: yes. `float16`, `float32`: only under a protocol that has a form for them | a `float64`. `(:etf)` has no form for `float16` or `float32`, so a type holding one is **E2419** at the call |
| `char` | yes | its Unicode scalar value as an integer; surrogates and values above U+10FFFF are `:out_of_range` |
| `string` | yes | a byte string; longer than `max_length` is `:too_long`; `utf8: true` rejects malformed text with `:bad_utf8` |
| `atom`, atom literal | yes | the atom's name; a name the program has no atom for is `:unknown_atom`, a literal position another name is `:bad_variant` |
| tuple, tagged tuple | yes | a tuple; a tagged tuple carries its tag atom first; wrong arity or tag is `:bad_tag` |
| record | yes | a keyed map, keys the field names in name order on encode and any order on decode; `:missing_field`, `:duplicate_field`, `:unknown_field` |
| `List[T, S]` | yes | a list; longer than `max_length` is `:too_long` |
| sum of atoms, tagged tuples and at most one record | yes | the variant's own form; a form matching no variant is `:bad_variant`; two variants with one wire form are E2404 |
| recursive tuple with `ref?(L, S, rec)` slots | yes | each slot the empty marker or the nested tuple; rebuilt in the caller's region, depth-limited |
| `actor_ref` | yes, this node only | the identity of §15.1.4 with node name and creation; a foreign node or creation is `:foreign_actor` |
| function types, `proc[...]`, `lifetime`, `region`, `ref` outside a slot, `buf`, `device_window`, `dangerous_actor_ref`, `device_actor_ref`, `supervisor_ref`, `timer_ref`, `core_id`, SIMD vectors | **no** | E2401 |

A list or scalar variant of a sum, and a record with no fields, cannot be written as a value in this
language today and are E2401 naming the component.

#### 16.4.3 Rejection atoms

`decode` answers `(:rejected, reason)` naming the first check that failed, and never partial data:
`:bad_version` (the frame does not start as the protocol requires), `:truncated`, `:trailing_bytes`,
`:bad_tag`, `:too_large` (the frame exceeds `max_bytes`), `:too_deep`, `:too_long`, `:out_of_range`,
`:bad_utf8`, `:unknown_atom`, `:bad_variant`, `:missing_field`, `:duplicate_field`, `:unknown_field`,
`:foreign_actor`, `:unsupported` (a form the protocol defines but this language does not carry).

#### 16.4.4 Where decode may be called

Anywhere the frame is not external-danger-touched. On external-danger-touched bytes `decode` is permitted
exactly where `recreate` is (FFI wrapper specification §7.7): inside a `sequence proc[external_danger]`
block or the handler that receives an FFI result cast; elsewhere it is E2406. Its `(:ok, T)` result is
structurally pure under the same rules as a re-created value: it may go into state, casts and replies, and
remains barred from `hot_swap`, command execution and code loading. Every `decode` is a point where foreign
bytes become values; the compiler reports each derived decoder as the advisory warning W2401.

#### 16.4.5 Wire protocols

A wire protocol is a numbered subsection of this section and one built-in module `wire_<tag>` shipped with
the compiler, keyed by its tag. The set is closed: `WireFormat` and `Carrier` are traits a program cannot
implement (E2409). The language names these tags: `(:etf)` (§16.4.6, the BEAM external term format) and
`(:cbor)` (reserved; no build provides it yet). A build provides the protocols and carriers its target's
transport pack lists; a tag the language names but the pack does not list is E2410 at the call, wherever
the tag appears. A `wire_<tag>` module holds one encoder and one decoder per scalar kind (`enc_int8`, `enc_int16`,
`enc_int32`, `enc_int64`, `enc_uint8`, `enc_uint16`, `enc_uint32`, `enc_uint64`, `enc_float64` and `dec_` of each, with the
char, atom, string and `actor_ref` ones); each works in its own type from first to last, and a decoder checks the width of
its type on the frame's bytes and answers `:out_of_range`. Silica has no data type conversions, so no decoder makes a wider
value and narrows it.

#### 16.4.6 The ETF binding, `(:etf)`

The BEAM external term format (OTP 26 and later; `term_to_binary` / `binary_to_term`). A frame is the
version byte 131 followed by one term. Encoding writes the smallest form that holds the value; decoding
accepts every listed form.

| Value | Encodes as | Decodes from |
| --- | --- | --- |
| unit | `SMALL_TUPLE_EXT` (104) of arity 0 | an arity-0 tuple only |
| boolean | the atoms `true` / `false` | those two atom names |
| integer | `SMALL_INTEGER_EXT` (97) for 0..255; `INTEGER_EXT` (98) for the signed 32-bit range; `SMALL_BIG_EXT` (110) with up to 8 digit bytes otherwise | 97, 98, 110; `LARGE_BIG_EXT` (111) is `:out_of_range` or `:unsupported` |
| float | `NEW_FLOAT_EXT` (70), IEEE big-endian, for a `float64`; `float32` and `float16` have no ETF form (E2419) | 70; `FLOAT_EXT` (99) is `:unsupported` |
| char | as integer | as integer, then the range check |
| string | `BINARY_EXT` (109) | 109; `STRING_EXT` (107, a byte list) and `NIL_EXT` (106) also decode into a `string` |
| atom | `SMALL_ATOM_UTF8_EXT` (119) or `ATOM_UTF8_EXT` (118) | 119, 118, `ATOM_EXT` (100), `SMALL_ATOM_EXT` (115) |
| tuple | `SMALL_TUPLE_EXT` (104) or `LARGE_TUPLE_EXT` (105); a tagged tuple's atom first | 104, 105 |
| list | `LIST_EXT` (108) with a `NIL_EXT` tail; an empty list is `NIL_EXT` alone | 108 with a `NIL_EXT` tail (an improper list is `:bad_tag`); 106; `STRING_EXT` (107) decodes into an integer list |
| record | `MAP_EXT` (116) with atom keys in field-name order | 116, keys in any order; keys must be atoms |
| recursive slot | the atom `none` when empty; the nested tuple when present | the atom `none` (any other atom is `:bad_variant`) or a tuple |
| actor reference | `NEW_PID_EXT` (88): node atom, id (child number), serial (position), creation | 88; `PID_EXT` (103) with a one-byte creation; node `nonode@nohost` and creation 0 only, else `:foreign_actor` |

Records are maps, not Erlang records: an Erlang record is a tagged tuple, and a program that must speak to one
declares a tagged tuple. Silica's unit is the empty tuple `{}`. OTP writes small maps in an undefined key
order, so a map frame from Erlang is compared by decoding, and the byte-for-byte canonical form holds for
Silica-to-Silica frames only.

#### 16.4.7 Framing

A frame is one encoded term. Carriers differ in whether they keep boundaries and how much they move at
once, so the built-in module `wireframe` sits between `encode` and a carrier. It is not a trait: there is one
framing, chosen by the carrier's properties, and protocols never see it.

```
wireframe@fresh(boundaries: atom) -> { mode: atom, expected: int64, pending: string }
wireframe@frame(frame: string, mtu: int64, boundaries: atom) -> List[string, normal]
wireframe@unframe(state: { mode: atom, expected: int64, pending: string }, segment: string, max_frame: int64)
    -> (:more, state) | (:frame, string, state) | (:rejected, atom)
```

- On a carrier whose `boundaries` are `:stream` every frame travels as a 4-byte big-endian length followed
  by the bytes, the framing of the BEAM distribution channel and of `gen_tcp` with `{packet, 4}`.
- On a `:datagram` carrier whose `mtu` holds the frame, the frame travels bare, one per segment. When the
  `mtu` is smaller, the frame is cut into segments of at most `mtu` bytes, each behind a 4-byte header
  `{ frame_seq: uint16, index: uint16 }` with bit 15 of `index` marking the last, and reassembled in order.
- `unframe` answers one frame per call and keeps what follows it; a caller drains a second frame that
  arrived in the same segment by calling again with an empty segment. A frame longer than `max_frame` is
  `:rejected` with `:too_large`; a segment out of order is `:bad_tag`.

#### 16.4.8 Carriers

A carrier is an actor the language provides, one built-in implementation per carrier kind (`:tcp`, `:udp`, `:serial`, `:ble_gatt`), installed by the
program with `spawn_dangerous_carrier` from a `carried_on` declaration (§16.4.9) or with `spawn_dangerous` (hosted carriers are Fifi wrappers over the host's sockets and serial ports)
and spoken to only through casts. `Carrier` is a closed trait (E2409); its properties are literals per tag,
read through the built-in module `carrier` by the tag's atom (the design's `Carrier@mtu((:tcp))` is the same
call: `(:tcp)` as an expression is a parenthesised atom literal):

```
Carrier@mtu(c: atom) -> int64            // largest segment in bytes; 0 means unbounded
Carrier@boundaries(c: atom) -> atom      // :stream | :datagram | :storage
Carrier@delivery(c: atom) -> atom        // :reliable_ordered | :ordered_lossy | :unreliable
Carrier@addressing(c: atom) -> atom      // :none | :endpoint | :characteristic | :block
Carrier@provides(c: atom) -> boolean     // whether the language provides the carrier tag (`provided` is a keyword); the ESP32-S3 rows `:uart1` and `:usb_serial_jtag` answer true with addressing `:none`
```

**The carrier contract.** Every message is cast-only.

| Direction | Message | Meaning |
| --- | --- | --- |
| program to carrier | `(:open, owner: actor_ref, address: string)` | bind or connect; `address` is carrier-specific text |
| program to carrier | `(:tx, segment: string, from: actor_ref)` | send one segment; consumes one send credit |
| program to carrier | `(:credit, n: int64)` | the owner will accept `n` more `:rx` messages |
| program to carrier | `:close` | orderly close; the carrier answers `:link_down` |
| carrier to owner | `(:link_up, info: string)` | connected or bound; `info` is carrier-specific |
| carrier to owner | `(:rx, segment: string)` | one received segment; consumes one receive credit |
| carrier to owner | `(:tx_credit, n: int64)` | the carrier can take `n` more `:tx` messages |
| carrier to owner | `(:tx_failed, reason: atom)` | a segment was not sent (`:no_credit`, `:link_down`, `:too_long`) |
| carrier to owner | `(:link_down, reason: atom)` | the link ended (`:closed`, `:reset`, `:timeout`, `:fault`) |
| listener to owner | `(:accepted, fd: int64, info: string)` | a listening carrier accepted a peer; `fd` is the accepted connection's descriptor and `info` is carrier-specific. The listener starts no actor. The owner starts the connection carrier from the state `{ owner: actor_ref_of_word(0), fd: <fd>, rx_credit: 0, up: false, listening: false, link_spec: "" }`, either with `spawn_dangerous` or as a `:temporary` `:dangerous` child of a supervisor (`call_supervisor(sup, { op: :add_child, ... })` with behaviour `dangerous_tcp_carrier@carrier`); that carrier waits for its own `(:open, owner, "")`, and the sender of that `:open` becomes the connection's owner and receives its `:link_up`, credits, `:rx` and `:link_down` as the owner of a connecting carrier does. **Changed 2026-11-20:** the second field was `conn: dangerous_actor_ref`, a connection carrier the listener spawned itself as an unsupervised root actor. |

Flow control is credit-based in both directions: nothing is pushed without credit. Ordering per sender is
mailbox order. Failure is the carrier actor exiting with a reason, handled by links, monitors and supervisors
like any actor. The bytes a hosted carrier delivers are external-danger-touched, so the owner's `decode` runs
in the handler that receives them, where §16.4.4 permits it.

A carrier opened to listen (`"listen:<port>"` on `:tcp`, or `"listen:any:<port>"` to bind every interface) carries no bytes itself: it answers `:link_up` once
bound and `(:accepted, fd, info)` for every peer; the owner starts a connection carrier of its own for each descriptor (2026-11-20; before then the listener started it), so a program that
serves many peers gives each connection an owner of its own. `:close` to a listener closes the listening
socket only; the connections it accepted live on.

**The hosted carriers** (Apple Silicon macOS in this phase; Linux follows):

| Tag | Module and behaviour | `address` | `mtu` | `boundaries` | `delivery` |
| --- | --- | --- | --- | --- | --- |
| `:tcp` | `dangerous_tcp_carrier@carrier` | `"host:port:timeout_ms"` connects and waits at most `timeout_ms` milliseconds for the peer to answer (the connect timeout is stated in the address, 1 to 9 decimal digits, greater than 0; there is no default, and `"host:port"` without it is a malformed address; `:link_up` carries `"host:port"`); `"listen:port"` listens on 127.0.0.1 (port 0 picks a free port; `:link_up` carries `"port:<n>"` once bound), `"listen:any:port"` the same on every IPv4 interface (0.0.0.0), and announces every accepted peer with `(:accepted, conn, "peer:accepted")`; the accepted connection's `:link_up` carries `"peer:accepted"` | 0 | `:stream` | `:reliable_ordered` |
| `:udp` | `dangerous_udp_carrier@carrier` | `"host:port@local"`: the peer of every `:tx` (the link does not restrict it), and the local address to bind (`:link_up` carries `"port:<n>"`); `local` is `<port>`, `<ipv4>:<port>` or `any:<port>`: with no link `<port>` binds 127.0.0.1, `any` 0.0.0.0, an ip that ip; under `(:loopback)` `any` is refused and an ip must lie in 127.0.0.0/8; under a named link `<port>` binds the interface's first IPv4 address, `any` is refused and an ip must be that interface's address; a refusal tells the owner `(:link_down, :fault)` and ends `(:explicit, :link_unavailable)`; a malformed peer host or local ip ends `(:explicit, :bad_address)` (strict dotted quad) | 65507 | `:datagram` | `:unreliable` |
| `:serial` | `dangerous_serial_carrier@carrier` | `""` when the port is declared (`carried_on ... (:serial_port, path, baud)`, §16.4.9), else `"path@baud"`; raw 8N1; `:link_up` carries `"path@baud"` | 0 | `:stream` | `:reliable_ordered` |
| `:ble_gatt` | `dangerous_ble_gatt_carrier@carrier` (Apple Silicon macOS only) | `"central:<uuid>"` scans for a peripheral offering the service and connects; `"peripheral:<uuid>"` advertises the service and waits for a central; `<uuid>` is the service's UUID, and nothing after the colon means the Nordic UART Service; `:link_up` carries `"mtu:<n>"`, the largest segment the link negotiated | 20 | `:datagram` | `:reliable_ordered` |

The `:ble_gatt` carrier (2026-11-10, stage 3 of [transport_ble_plan.md](transport_ble_plan.md)) moves one segment
per `:tx`: a write with response toward a peripheral, an indication toward a central, so both directions are
acknowledged. Its `mtu` row is the floor every connection has; a link that negotiated more says so in `:link_up`, and
an owner that wants larger segments passes that value to `wireframe@frame`. The service has one characteristic toward
each side. A peripheral publishes them at the service's UUID plus 1 (written by the central) and plus 2 (indicated to
the central) in the UUID's first group, as the Nordic UART Service does; a central finds them by their properties. A
segment longer than the link's mtu is `(:tx_failed, :too_long)`. `:link_down` carries `:closed` after `:close` or
when the peer ended the link, `:timeout` when the link was lost, and `:fault` for an address that names no role, an
unreadable UUID, or an adapter that is off or not permitted. Its wrapper is the dangerous module `dangerous_ble`
over `libsilica_ble.a` (Objective-C over CoreBluetooth, `compiler/stdlib/ble/`), linked with
`-framework CoreBluetooth -framework Foundation`.

A carrier's initial state is the record its module's `initial/0` spells; a program that installs a carrier through
`spawn_dangerous` writes that literal (a `dangerous_*` function cannot be called outside an `external_danger` block);
a program that declares the carrier with `carried_on` installs it with `spawn_dangerous_carrier(<name>, ...)` and the
compiler writes the literal (§16.4.9). The
socket wrappers behind the hosted carriers are the dangerous module `dangerous_sockets` over
`libsilica_sockets.a`, shipped with the compiler under `compiler/stdlib/net/`.

**Security.** The `(:tcp)` carrier is plain TCP. It provides no authentication, no encryption and no peer identity: anyone who can reach a listening port can connect and send frames, and anyone on the path can read and change the bytes. Secure interchange is being built on top of this carrier in Project BEES (https://github.com/Silica-Language-and-Compiler/project-bees): SEMP/TRUST over mutual TLS 1.3 (ALPN `trust/1`, a certificate whitelist; the TLS engine is selected: OpenSSL on macOS and Linux, Mbed TLS on the NUCLEO-L476RG and the ESP32-S3) and an Erlang-compatible BEAM mode with cookie authentication. As of 2026-11-10 BEES's TLS and TRUST code is not built yet and its cookie handshake is in progress; both build on this carrier's non-loopback support. Today BEES's BEAM-mode wire runs between BEES nodes on loopback only, without the cookie digest (test-only, unauthenticated).

**What ends a hosted carrier (as implemented, 2026-11-12).** A `(:tcp)`, `(:udp)` or `(:serial)` carrier ends with its
link. After `:close`, and after a peer closes, it answers `(:link_down, :closed)` and ends with `stop_self(:normal)`.
After a failed open it answers `(:link_down, :fault)` and ends with `stop_self((:explicit, :link_unavailable))`; after
a failed read or write, with `(:explicit, :link_lost)`, so a supervisor restarts a faulted link and leaves a closed one.
A `(:tcp)` dial never blocks in the connect: the socket is non-blocking while it connects and the carrier waits at most
the timeout its address states (`"host:port:timeout_ms"`). A peer that does not answer in that time is a timed-out
open: the carrier answers `(:link_down, :timeout)` and ends with `stop_self((:explicit, :link_timeout))`. A dial address
that states no timeout, or a malformed or zero one, is refused before anything is dialled: `(:link_down, :fault)`, then
`stop_self((:explicit, :bad_address))`, as for a host that is not a dotted quad (built 2026-11-15; not yet compiled or
run). **Status 2026-11-18: compiled and run on the hosted targets** (trial `transport_addition/app_transport_tcp_link_rules/dangerous_link_dial_timeout_missing`, goldens refreshed in commit `c063517bd9`).
`:link_down` is the last message the owner receives, and the carrier's reference is dead afterwards. A write that fails
is a link failure: the owner receives `(:tx_failed, :link_down)` and then `:link_down`. A write to a peer that has gone
fails with an error and never raises `SIGPIPE`.

A carrier can end before its owner has read its `:link_down`. A `cast` to an ended carrier returns `false` and the
owner goes on (§16.1.2, changed 2026-11-16; before that date such a `cast` ended the owner with `actor_not_found`). A
message sent after the carrier has ended is dropped, so **an owner should treat `:link_down` as the last use of that
reference**. `call`, `call_with_timeout` and the registered casts still raise `actor_not_found` for an ended actor.
The storage carriers do not end on a failure (§16.4.11): that is decided (transport design §6.2, 2026-11-16) and
no change is planned.

#### 16.4.9 Carrier links

**Status (2026-11-09).** Implemented for the Apple Silicon macOS target and the ESP32-S3_raw board (stage S-C of
[transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md), phase A and the UART part of phase B of
[transport_links_design.md](transport_links_design.md)): the declaration, the built-in module `Link`, the pack rows
and the diagnostics below. The Linux and Nucleo packs do not list any link yet, so a declaration compiled for them is
E2412 until their rows are written. The hosted `(:interface, name)`, `(:ethernet, n)` and `(:wifi, n)` links are
accepted and checked but the carrier does not yet bind its socket to the interface (it uses the host's default route);
binding, the interface-family resolution and the `(:explicit, :link_unavailable)` failure at open are the next step.

**Status 2026-11-18.** The Linux AArch64 and Linux x86-64 packs now list the hosted links (`loopback`, `interface`, `ethernet`, `wifi`, `serial_port`, `memory`, `backing`; `transport_pack.silica` of each target), and the hosted carriers now bind to the named interface and end with `(:explicit, :link_unavailable)` when it cannot be used (commits `b943620c00`, `6e3f85e229`; trials `transport_addition/app_transport_tcp_link_rules` and `app_transport_udp_link_rules`, with Linux goldens). The Nucleo pack still lists no link.

A carrier's kind names how bytes travel (`:tcp`, `:udp`, `:serial`, `:ble_gatt`). A **link** is the hardware layer under it: the OS
interface on a hosted target, or the UART, the USB-Serial-JTAG controller, a Wi-Fi station or an Ethernet MAC on a
board. A link is a tag followed by parameters, written as a tagged tuple such as `(:uart, 1, 115200)`. A link is read
by the compiler only: it is literal, never a run-time value, and a one-atom link such as `(:loopback)` is a type-level
tag like a protocol tag (§16.4.1). The language names these links:

| Link | Parameters | Carries | Meaning |
| --- | --- | --- | --- |
| `(:loopback)` | none | `:tcp`, `:udp` | hosted: the host's loopback interface |
| `(:interface, name)` | a string or atom literal | `:tcp`, `:udp` | hosted: the named OS interface |
| `(:ethernet, n)` | an integer literal | `:tcp`, `:udp` | hosted: the n-th wired interface; boards: later |
| `(:wifi, n)` | an integer literal | `:tcp`, `:udp` | hosted: the n-th wireless interface; boards: later |
| `(:uart, n, baud)` | two integer literals | `:serial` | board: UART n at the baud, 8N1, no flow control |
| `(:serial_port, path, baud)` | a string literal, an integer literal | `:serial` | hosted: a termios port |
| `(:usb_cdc, n)` | an integer literal | `:serial` | board, later |
| `(:usb_serial_jtag)` | none | `:serial` | ESP32-S3: the native USB-C jack through the USB-Serial-JTAG controller |
| `(:bluetooth, n)` | an integer literal | `:ble_gatt` | hosted: the host's n-th Bluetooth adapter; Apple Silicon macOS provides instance 0. ESP32-S3: instance 0, the chip's own radio, in a program built as a guest of ESP-IDF |

**Bluetooth (2026-11-10, stages 2 and 3 of [transport_ble_plan.md](transport_ble_plan.md)).** The carrier kind
`:ble_gatt` and the link `(:bluetooth, n)` are named by the language and checked by the compiler
(E2408, E2413, E2414, E2417), and have their rows in `Carrier` and `Link`. The Apple Silicon macOS pack
provides the kind on `(:bluetooth, 0)`, the carrier of §16.4.8; another adapter instance is E2412
there. The ESP32-S3 pack provides the kind on `(:bluetooth, 0)`, the chip's own radio, in both roles
(2026-11-14, stages 7 and 9 of the same plan), for a program built as a guest of ESP-IDF; its carrier is an
ordinary actor, so `spawn_dangerous_carrier` answers an `actor_ref` there. No other target's pack provides
the kind, so the declaration is E2410 on them.

**The carrier declaration.** A top-level form, a pure declaration with no effects; `carried_on` is a reserved word:

```
carried_on <name>: (<:kind>) (<:link>, <params>...);
```

For example `carried_on test_net: (:tcp) (:loopback);`, `carried_on board: (:serial) (:serial_port,
"/dev/cu.usbmodem101", 115200);` and, on the ESP32-S3, `carried_on usb: (:serial) (:usb_serial_jtag);` and
`carried_on host_line: (:serial) (:uart, 1, 115200);`. The declaration binds `<name>` to a carrier kind and a link.
Where an expression names the carrier, `<name>` stands for the kind's atom: `Carrier@mtu(<name>)`,
`Carrier@boundaries(<name>)` and the other properties of §16.4.8 answer the kind's row (the link narrows no property
in this phase). The declaration is local to its module. Every parameter is a literal (E2417); the word `link` is not
used in the declaration, because `link` is a keyword of actor links (§15.4), and the built-in module `Carrier` is
unaffected.

**Installing a carrier.** `spawn_dangerous_carrier(<name>, <policies>...)` starts the carrier that `<name>` declares, with
the same `stack_policy` and `state_policy` arguments as `spawn_dangerous` (§15.4.13.5), and replaces installing a
carrier through `spawn_dangerous` with the module's initial-state literal (§16.4.8). What it starts is the target's
business, spelled by the target's transport pack:

- on a hosted target, `spawn_dangerous(<initial state>, dangerous_<kind>_carrier@carrier, <policies>...)`: a
  `dangerous_actor_ref`. The `(:serial)` carrier's initial state carries the declared path and baud, so its `:open`
  address is `""` (an address `"path@baud"` still names a port directly); `:link_up` carries `"path@baud"`. The
  `(:tcp)` and `(:udp)` carriers keep their address strings at `:open` (`"listen:0"`, `"host:port:timeout_ms"`, ...), and
  `(:loopback)` is where they already bind. The module the spawn names is an implicit `use`, as `wire_etf` is for
  `(:etf)`;
- on the ESP32-S3, `spawn_device(:idle, <device worker>@<carrier behaviour>, <policies>...)`: a `device_actor_ref`,
  spoken to with `cast_device`, because the board's carriers are device workers (§20.4; a device worker cannot yet be a
  supervisor child). `(:uart, 1, baud)` starts `device_esp32s3_uart1@uart1_carrier` and `(:usb_serial_jtag)` starts
  `device_esp32s3_usb_serial_jtag@usb_serial_jtag_carrier`; the worker module is in the program's configuration.

**The built-in module `Link`** (`compiler/stdlib/Link.silica`, closed like `Carrier`, E2409 applies to neither) answers
the language-wide facts by the tag's atom: `Link@known(l) -> boolean`, `Link@arity(l) -> int64` (the parameter count,
-1 for an unknown tag), `Link@instance_indexed(l) -> boolean` (whether the first parameter is an instance number) and
`Link@carries(l, kind) -> boolean` (the pairing table above). The compiler keeps its own copy of the table.

**The transport pack.** Each target's transport pack (§16.4.8, [transport_serialization_design.md](transport_serialization_design.md) §6.0)
gains `provides_link(link: string, instance: int64) -> boolean`, `provided_links() -> string` (the list the E2412
message prints), `link_console_note(link, instance) -> string` (the note for a console instance), `link_baud_ok(link,
baud) -> boolean` and `carrier_spawn(kind, link, instance, params) -> string` with `carrier_module(kind, link) ->
string` (the spawn text above and the module it names). The hosted packs' `provides_carrier` rows now list `tcp`,
`udp` and `serial`, so the pack is the one place the compiler asks. Configuration fixed by the board (UART pins,
windows) lives in the board pack and is not a declaration parameter: pins come only from the board pack and a program
cannot pass pins. A UART link is 8N1 with no flow control; parity, stop bits and flow control are deferred.

**What the packs provide (2026-11-09).** apple_silicon_mac: `loopback`, `interface`, `ethernet n`, `wifi n`,
`serial_port` (baud 9600 to 230400, the termios speeds the wrapper sets). ESP32-S3_raw: `uart 1` at 115200 (the
worker's fixed clock divider) and `usb_serial_jtag`; `(:uart, 0, ...)` is the console and is rejected with the console
note; UART2 waits for its window. linux_aarch64, linux_x86_64, STM32-L476RG_raw: none yet. **Status 2026-11-18:** linux_aarch64 and linux_x86_64 now provide the same links as apple_silicon_mac (the pack source of each target); STM32-L476RG_raw still provides none.

**Link failure.** A link failure is a supervised actor failure, never a value the sender checks: the carrier (on a host)
or the device worker (on the board) ends with an exit reason such as `(:explicit, :link_unavailable)`, `(:explicit,
:link_lost)` or `(:explicit, :link_timeout)` after telling its owner `(:link_down, :fault)`, and the supervisor restarts
it under the ordinary policy of §15.4.11 (no link-specific backoff). The hosted `(:explicit, :link_unavailable)` for an
absent interface is not implemented yet (the interface links do not bind; **implemented 2026-11-12**, commit `b943620c00`, `dangerous_tcp_carrier.silica`). One carrier per link instance: a UART
instance, a serial port path or the USB-Serial-JTAG controller is claimed by one declaration (E2415); a loopback or
network interface is shared freely.

**Phase order.** A hosted link naming (Mac done; Linux AArch64 and Linux x86-64: pack rows pending; **Status 2026-11-18: the Linux pack rows are written**); B UART on the
ESP32-S3_raw (UART1 and USB-Serial-JTAG done through the declaration; UART2, the supervised bring-up actor pending);
C UART on the STM32-L476RG_raw; D network links on boards, later.

| Code | Check |
| --- | --- |
| E1081 | a `carried_on` line that does not have the form above (the declaration is never skipped silently), or a `spawn_dangerous_carrier` whose first argument is not a `carried_on` declaration of the module |
| E2408 | the carrier kind is not one the language names (`:tcp`, `:udp`, `:serial`, `:ble_gatt`); the same code as a misspelt protocol tag |
| E2410 | the carrier kind is not provided by the build's target (the kind row of the pack), at the declaration or at the spawn |
| E2412 | a carrier declaration names a link the target's transport pack does not provide, including a UART instance that is the target's console (the message says so and lists the links the target provides); raised wherever the declaration appears, even unused, and at a `spawn_dangerous_carrier` of it |
| E2413 | a link tag the language does not name |
| E2414 | the link cannot carry the carrier's kind (`:tcp` on `(:uart, 1, 115200)`) |
| E2415 | two carrier declarations, in one module or across the modules of a compile, claim the same exclusive hardware: a UART or USB CDC instance, a serial port path, or the USB-Serial-JTAG controller |
| E2417 | a link parameter is not a literal, is of the wrong kind, is missing or is one too many, a baud is not positive, or the pack rejects the baud |
| E2418 | a `(:tcp)` or `(:udp)` carrier on a link the target serves (`(:loopback)`, `(:interface, name)`, `(:ethernet, n)`, `(:wifi, n)`) is opened by a `cast(x, (:open, owner, "<address>"))` whose address literal the link refuses: `"listen:any:<port>"` under any of them, or `"listen:<ipv4>:<port>"` outside 127.0.0.0/8 under `(:loopback)`; for `(:udp)`, a local part `any:<port>` under any of them, or `<ipv4>:<port>` outside 127.0.0.0/8 under `(:loopback)`; a literal that is not a strict dotted quad gets no E2418 and ends `(:explicit, :bad_address)` at run time; `x` is bound in the same function by `spawn_dangerous_carrier`. An address the checker cannot see (a variable, a function's result) is refused at run time instead: the carrier tells its owner `(:link_down, :fault)` and ends `(:explicit, :link_unavailable)` **Status 2026-11-19:** IPv6 listen literals are judged as the IPv4 ones are (`bbd6eccbd1`). |

#### 16.4.10 Diagnostics

| Code | Check |
| --- | --- |
| E2401 | a component of `T` at an `encode`, `decode` or `recreate` call cannot cross; names the path. `recreate` re-creates only a scalar or a string; a record, tuple, list or sum is rejected |
| E2402 | a variable-sized `T` decoded without `max_bytes`; a limits argument that is not a literal record; a region argument for a type without slots, or none for a type with slots |
| E2403 | `decode`'s result type cannot be resolved from context |
| E2404 | two variants of a sum in `T` share one wire form |
| E2419 | a component the call's wire protocol has no form for: a `float32` or `float16` under `(:etf)`; names the path and the component |
| E2406 | `decode` on external-danger-touched bytes outside an `external_danger` block or an FFI result-cast handler |
| E2408 | a protocol tag that is not a literal, or that the language does not name |
| E2409 | a program `impl` of `WireFormat` or `Carrier` |
| E2410 | a protocol or carrier tag the build's target does not provide |
| E2411 | an `impl Transportable` or `impl Recreatable` declaration |
| E2412 to E2415, E2417, E2418 | carrier link diagnostics, with E1081 for a malformed `carried_on` line or a `spawn_dangerous_carrier` of a name that is not a `carried_on` declaration of the module: §16.4.9 |
| W2401 | advisory: a decoder was derived; foreign bytes become values here |

E2405 and E2416 are not used: the compiler does not emit them. The numbers stay unassigned. E2419 is checked per protocol: a later protocol with a `float32` form would not reject it.

#### 16.4.11 Storage carriers

**Status (2026-11-12).** Phases S0 and S1 of transport design §6.8 are implemented for the Apple Silicon macOS target and, in the source, in the two Linux transport packs (linux_aarch64, linux_x86_64; the Linux compiler build and trial runs are still pending; **Status 2026-11-18: done**, the full hosted trial runs on linux_aarch64 and linux_x86_64 passed with no failures in commit `6e3f85e229`, and the Linux goldens of `trials/transport_addition/app_transport_store_memory` and `app_transport_store_backing` were refreshed in `c063517bd9`):
the `(:store)` kind, the `(:memory, capacity, retention)` and `(:backing, path, capacity, retention)` links, the
vocabulary below, the `:storage` framing mode and the stored-frame header of §16.4.7's module, and the on-medium form
(`storelog`). The `(:sd_blocks, ...)` and `(:flash_region, ...)` links are named and checked by the language and provided
by no target yet (E2412). A `(:memory)` carrier is an ordinary actor (`actor_ref`); a `(:backing)` carrier is a dangerous
actor (`dangerous_actor_ref`), and a module that starts one is named `dangerous_` (E4021).

A program that must keep values past a restart sends them to a **storage carrier**: a carrier of kind `(:store)` whose
link is a medium that remembers. The language has no files, directories, names or paths, and no update or delete in
place: records are appended, replayed and released.

**Declaration.** `carried_on <name>: (:store) (<:medium>, <params>..., <retention>);`. Every store link has a fixed number
of parameters and ends in its retention mode, which is always written:

| Link | Parameters |
| --- | --- |
| `(:memory, capacity, retention)` | a region of `capacity` bytes of RAM; nothing survives the carrier |
| `(:backing, path, capacity, retention)` | a hosted region of `capacity` bytes; `path` ends in `.sildat` by convention |
| `(:sd_blocks, n, retention)`, `(:flash_region, n, retention)` | region `n` of a board's card or flash, from the board pack's table |

`capacity` is a positive multiple of the 4096-byte block. `retention` is `:ring` (when the region is full the oldest
block is reclaimed), `:stop` (the record is refused) or `:trim` (refused until the owner releases records). The kind's
properties are `Carrier@boundaries` `:storage`, `Carrier@delivery` `:reliable_ordered`, `Carrier@addressing` `:region`
and `Carrier@mtu` 4064, the largest record.

**Messages.** The carrier contract of §16.4.8 with these additions. Every sequence number is an `int64` and is
exclusive: it names the first record not covered. `:sync`, `:read_stop` and `:close` are bare atoms.

| Direction | Message | Meaning |
| --- | --- | --- |
| to the carrier | `(:open, owner, "")` | claim the region; answered by `:link_up`, `:log` and `(:tx_credit, n)` |
| to the carrier | `(:tx, record, from)` | append one record; it is numbered when accepted and waits in the write-behind buffer |
| to the carrier | `:sync` | make every accepted record durable; answered by `(:synced, next)` |
| to the carrier | `(:read, from)` | replay the records from `from` to the `next` of this moment, one per receive credit |
| to the carrier | `:read_stop` | end the replay in progress; answered by `(:rx_end, next)` |
| to the carrier | `(:credit, n)` | the owner accepts n more `:rx`; credit left when a replay ends is good for the next |
| to the carrier | `(:trim, upto)` | release the blocks that lie wholly below `upto`; answered by `:log` |
| to the carrier | `:close` | drain, then `(:link_down, :closed)`; the carrier ends and its reference is dead |
| to the owner | `(:link_up, info)` | the region is claimed and its log recovered |
| to the owner | `(:log, oldest, next, capacity)` | the oldest record held, the number the next accepted record gets, the region's size |
| to the owner | `(:tx_credit, n)` | n records left the buffer for the medium (written, not necessarily durable) |
| to the owner | `(:synced, next)` | every record below `next` is durable |
| to the owner | `(:rx, record)`, `(:rx_end, next)` | one replayed record; the replay is over |
| to the owner | `(:tx_failed, why)` | the record was refused and took no number: `:too_long`, `:empty`, `:no_credit`, `:full`, `:link_down` |
| to the owner | `(:read_failed, why)` | `:trimmed` (below `oldest`; a `:log` follows), `:beyond_tail`, `:busy`, `:corrupt` |
| to the owner | `(:link_down, why)` | `:closed`; `:in_use` (a second `:open`, or a backing locked by another carrier); `:mismatch` (a backing of another size); `:medium` (the backing could not be opened, read, written or flushed: the carrier stays, not open, until `:close`) |

**What ends a storage carrier.** Only its owner's `:close`: the carrier drains, answers `(:link_down, :closed)` and ends
with `stop_self(:normal)`, and its reference is dead afterwards. A refused open (`:in_use`, `:mismatch`) and a medium
failure (`:medium`) give the medium back and leave the carrier, not open; the owner may open it again or close it. This
differs from the hosted network carriers of §16.4.8, which end on a fault. It was built this way because a `cast` to an
ended actor then ended its sender, so an owner had always to find its store carrier. Since 2026-11-16 such a `cast`
returns `false` (§16.1.2) and that reason is gone. This is the decided behaviour (transport design §6.2, 2026-11-16): a store carrier that has failed stays until it is
closed, and a program may rely on that.

**What a program may rely on.** After a crash, a power loss or a restart the log holds every record below the last
`(:synced, next)` the owner saw, in order and with no holes, possibly some records after it, and never a reordered or a
partial record. Records still in the write-behind buffer are lost. A trimmed log delivers at least once: release is by
whole blocks, so `oldest` may be below the `upto` of a `:trim`.

**Stored frames.** `wireframe@frame(f, mtu, :storage)` heads every record with the segment header of §16.4.7, a frame
that fits in one record included; index 0 marks the start of a frame, and `wireframe@unframe` in `:storage` mode drops an
unfinished frame when the next frame-start record arrives and skips a record that continues nothing. A frame spans at
most 32768 records. `wireframe@record(format, schema, frame)` puts a one-byte format id and a two-byte schema version in
front of a frame and `wireframe@unrecord` answers `(:ok, format, schema, frame) | (:rejected, :truncated | :bad_format)`.
The ids are `(:etf)` 1 and `(:cbor)` 2 (`wireframe@format_id`); 0 is never a format. Every stored byte is untrusted on
every target: only the value `decode` re-creates is used (§16.4.4).

**On the medium.** A region is a run of 4096-byte blocks. A block begins with a 16-byte header, `first_seq` (8 bytes),
`state` (4 bytes: 1 in use, 0 released) and a CRC-32C of those 12 bytes (4 bytes). Records follow back to back, each
`length` (4 bytes), `seq` (8 bytes), CRC-32C over length, seq and payload (4 bytes), then the payload; a record never
spans two blocks and all integers are big-endian. A record is good when its check holds and its `seq` is the one
expected; the first position that holds no good record ends the block, after one more look at the next write-unit
boundary (512 bytes), where the record after a sync lies. A sync fills the rest of its write unit with zeros and that
unit is never written again.

**Diagnostics.** E2414 when a store link is paired with another kind or `(:store)` with another link; E2415 when two
declarations claim one backing path or one board region; E2417 for a retention that is not `:ring`, `:stop` or `:trim`,
a capacity that is not a positive multiple of 4096, a parameter that is not a literal of the right class, or a wrong
parameter count; E2412 for a medium the target does not provide.


## 17. Atomic Operations

### 17.1 Atomic Types and Memory Spaces

#### 17.1.1 Atomic references

Atomic-capable cells use **`ref(R, atomic, T)`** — the **`atomic`** memory space selects hardware atomic backing (see §4.4.5). There is no separate `atomic_ref` type.

```
ref(R, atomic, T)    // reference in atomic memory space
```

#### 17.1.2 Atomic Memory Spaces
Atomic operations work in designated memory spaces:

```
alloc_ref(r: region(L, atomic), initial_value) -> ref(L, atomic, T) proc[mem(atomic), atomic]   // no alloc_atomic (Q8)
```

Decided by Lee, 2026-10-23 (region memory safety design Q8, §9.2): `read_ref`/`write_ref` on an atomic ref mean `:seq_cst`; the four builtins are `atomic_load`, `atomic_store`, `atomic_fetch_add` (integer cells only) and `atomic_compare_exchange`; the ordering is an atom literal that must be legal for the operation. **Implementation status (2026-12-10).** The `atomic_*` built-ins and orderings are specified here but the compiler has none of them yet, so it emits neither an ordering error nor an error for an `atomic_*` call on a non-atomic ref; the codes E2315 and E2317 that an earlier design reserved for these two checks are not assigned. On the ESP32-S3, 64-bit cells take the runtime spinlock, so one program means one thing on every target. The function-level barriers formerly added by `mem(atomic)` are removed once each operation carries its ordering.

### 17.2 Memory Ordering Semantics

#### 17.2.1 Ordering Levels
Silica supports standard memory orderings that control how atomic operations synchronize memory accesses across actors:

```
order: atom literal, one of :relaxed | :acquire | :release | :acq_rel | :seq_cst   // a variable is not allowed
```

**When to Use Each Ordering:**
- **relaxed**: Counters, statistics, or when ordering doesn't matter
- **acquire/release**: Producer-consumer patterns, flag-based coordination
- **acq_rel**: Read-modify-write operations that need both acquire and release
- **seq_cst**: When you need the strongest ordering guarantees (default if unsure)

#### 17.2.2 Detailed Ordering Guarantees

**relaxed**: No ordering constraints beyond atomicity
- Provides atomicity guarantee only - no synchronization with other operations
- Fastest option, but provides no ordering guarantees
- Use for: counters, statistics, or when ordering truly doesn't matter

```silica
// Example: Simple counter (ordering doesn't matter)
counter: ref(R, atomic, int64) <- alloc_ref(r, 0);

fn increment() -> atom proc[mem(normal), atomic] {
    atomic_fetch_add(counter, 1, :relaxed)  // Fast, no ordering needed
}
```

**acquire**: Synchronizes with release operations
- Establishes happens-before relationship with prior release operations on the same atomic
- All memory operations after an acquire load are guaranteed to see effects from operations before the matching release store
- Use for: reading shared data that was published with release

```silica
// Example: Reading published data
data: ref(R, atomic, Data) <- alloc_ref(r, initial_data);
ready: ref(R, atomic, boolean) <- alloc_ref(r, false);

// Publisher (Actor A)
fn publish(new_data: Data) -> atom proc[mem(normal), atomic] {
    write_ref(data, new_data);                    // Write data
    atomic_store(ready, true, :release);           // Publish with release
}

// Consumer (Actor B)
fn consume() -> Data proc[mem(normal), atomic] {
    ready_flag: boolean <- atomic_load(ready, :acquire);
    case ready_flag of {
        true -> read_ref(data);
        false -> initial_data
    }
}
```

**release**: Synchronizes with acquire operations
- Establishes happens-before relationship with future acquire operations on the same atomic
- All memory operations before a release store are guaranteed to be visible to operations after a matching acquire load
- Use for: publishing shared data that will be read with acquire

```silica
// Example: Publishing initialization complete
init_complete: ref(R, atomic, boolean) <- alloc_ref(r, false);

// Initializer (Actor A)
fn initialize() -> atom proc[mem(normal), atomic] {
    // ... perform initialization ...
    atomic_store(init_complete, true, :release);  // Release: all prior writes visible
}

// Waiter (Actor B)
fn wait_for_init() -> atom proc[mem(normal), atomic] {
    complete: boolean <- atomic_load(init_complete, :acquire);  // Acquire: see release
    // All initialization work is now guaranteed visible
}
```

**acq_rel**: Both acquire and release semantics
- Combines acquire (for reading) and release (for writing) in a single operation
- Use for: read-modify-write operations that both read and write shared state

```silica
// Example: Atomic counter with ordering
shared_counter: ref(R, atomic, int64) <- alloc_ref(r, 0);

fn increment_with_ordering() -> int64 proc[mem(normal), atomic] {
    // acq_rel ensures this operation synchronizes both ways
    old_value: int64 <- atomic_fetch_add(shared_counter, 1, :acq_rel);
    // All prior increments are visible (acquire)
    // This increment is visible to future operations (release)
    old_value
}
```

**seq_cst**: Sequential consistency (strongest ordering)
- All seq_cst operations appear in a single total order visible to all actors
- Provides the strongest ordering guarantees - easiest to reason about
- Slightly slower than acquire/release, but provides global ordering
- Use when: you need the strongest guarantees or are unsure which ordering to use

```silica
// Example: Global flag coordination
global_flag: ref(R, atomic, boolean) <- alloc_ref(r, false);

// Actor A
fn set_flag() -> atom proc[mem(normal), atomic] {
    atomic_store(global_flag, true, :seq_cst);  // Participates in global order
}

// Actor B
fn check_flag() -> boolean proc[mem(normal), atomic] {
    atomic_load(global_flag, :seq_cst)  // Sees all seq_cst operations in order
}
```

#### 17.2.3 Practical Examples

**Producer-Consumer Pattern:**
```silica
// Shared buffer with atomic head/tail pointers (inline record type repeated at each use; §3.4.2)
// Producer: publish items
fn produce(
    buffer: { data: buf(R, normal, int64, 100), head: ref(R, atomic, int64), tail: ref(R, atomic, int64) },
    item: int64
) -> boolean proc[mem(normal), atomic] {
    head: int64 <- atomic_load(buffer.head, :acquire);
    tail: int64 <- atomic_load(buffer.tail, :relaxed);
    
    next_head: int64 <- (head + 1) % 100;
    case next_head == tail of {
        true -> false;
        false -> {
            write_buf(buffer.data, head, item);
            atomic_store(buffer.head, next_head, :release);
            true
        }
    }
}

// Consumer: consume items
fn consume(
    buffer: { data: buf(R, normal, int64, 100), head: ref(R, atomic, int64), tail: ref(R, atomic, int64) }
) -> Some(int64) | None proc[mem(normal), atomic] {
    tail: int64 <- atomic_load(buffer.tail, :acquire);  // Acquire: see producer releases
    head: int64 <- atomic_load(buffer.head, :relaxed);
    
    case tail == head of {
        true -> None;
        false -> {
            item: int64 <- read_buf(buffer.data, tail);
            next_tail: int64 <- (tail + 1) % 100;
            atomic_store(buffer.tail, next_tail, :release);
            Some(item)
        }
    }
}
```

**Flag-Based Coordination:**
```silica
// Coordination flag between actors
ready_flag: ref(R, atomic, boolean) <- alloc_ref(r, false);
data: ref(R, normal, SharedData) <- alloc_ref(r, initial_data);

// Actor A: Prepare and signal
fn prepare_and_signal(new_data: SharedData) -> atom proc[mem(normal), atomic] {
    write_ref(data, new_data);                    // Prepare data
    atomic_store(ready_flag, true, :release);      // Signal with release
    // All writes before release are visible to acquire loads
}

// Actor B: Wait and read
fn wait_and_read() -> SharedData proc[mem(normal), atomic] {
    ready: boolean <- atomic_load(ready_flag, :acquire);
    case ready of {
        true -> read_ref(data);
        false -> initial_data
    }
}
```

**Actor Synchronization with Atomics:**
```silica
// Shared counter accessed by multiple actors
shared_count: ref(R, atomic, int64) <- alloc_ref(r, 0);

// Actor behavior that increments counter
fn counter_actor(msg: IncrementMsg, state: unit) -> atom proc[mem(normal), atomic] {
    // Use seq_cst for global ordering across all actors
    atomic_fetch_add(shared_count, 1, :seq_cst);
    ()
}

// Reader actor that reads the counter
fn reader_actor(msg: ReadMsg, state: unit) -> int64 proc[mem(normal), atomic] {
    // seq_cst ensures we see all increments in order
    atomic_load(shared_count, :seq_cst)
}
```

#### 17.2.4 Actor and Atomic Interaction

Atomic operations provide synchronization between actors, complementing message passing:

**When to Use Atomics vs Messages:**
- **Use atomics**: Shared counters, flags, lock-free data structures, performance-critical shared state
- **Use messages**: Most actor communication, complex state updates, when you need backpressure

**Combining Both:**
```silica
// Use atomics for fast shared state, messages for coordination
shared_stats: ref(R, atomic, Stats) <- alloc_ref(r, initial_stats);

// Fast path: atomic update
fn update_stats_fast(increment: int64) -> atom proc[mem(normal), atomic] {
    atomic_fetch_add(shared_stats.count, increment, :relaxed);
}

// Coordination path: message passing
fn request_detailed_report(reply_to: actor_ref) -> atom proc[concurrency] {
    current_stats: Stats <- atomic_load(shared_stats, :acquire);
    cast(reply_to, ReportMsg {stats: current_stats});
}
```

**Happens-Before with Actors:**
```silica
// Atomic release in one actor, message cast, atomic acquire in another
flag: ref(R, atomic, boolean) <- alloc_ref(r, false);

// Actor A
fn actor_a_behavior(msg: StartMsg, state: unit) -> atom proc[mem(normal), atomic, concurrency] {
    // Prepare data
    prepare_data();
    
    // Release: all prior writes visible
    atomic_store(flag, true, :release);
    
    // Cast message (happens after release)
    cast(actor_b_ref, DataReadyMsg {});
    ()
}

// Actor B
fn actor_b_behavior(msg: DataReadyMsg, state: unit) -> atom proc[mem(normal), atomic] {
    // Acquire: guaranteed to see release from Actor A
    ready: boolean <- atomic_load(flag, :acquire);
    // All data prepared by Actor A is now visible
    process_data();
    ()
}
```

#### 17.2.5 Performance Characteristics

**Ordering Performance (fastest to slowest):**
1. **relaxed**: Fastest - no memory barriers, just atomicity
2. **acquire/release**: Fast - minimal barriers, one-way synchronization
3. **acq_rel**: Moderate - combines acquire and release barriers
4. **seq_cst**: Slowest - requires global ordering, more barriers

**Performance Guidelines:**
- Use `relaxed` when ordering doesn't matter (counters, statistics)
- Use `acquire/release` pairs for producer-consumer patterns (optimal performance with correct ordering)
- Use `seq_cst` when you need global ordering or are unsure (safest, slightly slower)
- Avoid `seq_cst` in hot paths if `acquire/release` is sufficient

**AArch64 Performance Notes:**
- AArch64's acquire/release operations map efficiently to hardware
- `seq_cst` may require additional barriers compared to acquire/release
- Modern AArch64 processors optimize atomic operations well

#### 17.2.6 AArch64 Implementation Details

**Instruction Mapping:**

Each ordering level maps to specific AArch64 instructions:

**relaxed:**
- Load: `LDR <Rt>, [<Xn|SP>, #<imm>]` (regular load)
- Store: `STR <Rt>, [<Xn|SP>, #<imm>]` (regular store)
- RMW: `LDXR <Rt>, [<Xn|SP>]` / `STXR <Ws>, <Rt>, [<Xn|SP>]` loop without barriers
- **Hardware guarantee**: Atomicity only, no ordering guarantees
- **Instruction encoding**: Standard load/store instructions, no special ordering semantics

**acquire:**
- Load: `LDAR <Rt>, [<Xn|SP>]` (load-acquire)
  - Acquire semantics: All subsequent memory operations are ordered after this load
  - Instruction variant: `LDARB` (byte), `LDARH` (halfword), `LDAR` (word/doubleword)
- Store: `STLR <Rt>, [<Xn|SP>]` (store-release) - release semantics for stores
  - Release semantics: All prior memory operations are ordered before this store
  - Instruction variant: `STLRB` (byte), `STLRH` (halfword), `STLR` (word/doubleword)
- RMW: `LDAXR <Rt>, [<Xn|SP>]` / `STLXR <Ws>, <Rt>, [<Xn|SP>]` loop
  - Load-acquire-exclusive / Store-release-exclusive
  - Retry loop: `STLXR` returns status in `Ws` register (0 = success, 1 = failure)
- **Hardware guarantee**: All memory operations after the load-acquire see effects from operations before matching release stores
- **Synchronization**: One-way synchronization barrier (acquire barrier)

**release:**
- Load: `LDAR <Rt>, [<Xn|SP>]` (load-acquire) - acquire semantics for loads
  - When used for release ordering on the read side, acquire ensures visibility
- Store: `STLR <Rt>, [<Xn|SP>]` (store-release)
  - Release semantics: All prior memory operations are ordered before this store
- RMW: `LDAXR <Rt>, [<Xn|SP>]` / `STLXR <Ws>, <Rt>, [<Xn|SP>]` loop
  - Combines acquire (read) and release (write) semantics
- **Hardware guarantee**: All memory operations before the store-release are visible to operations after matching acquire loads
- **Synchronization**: One-way synchronization barrier (release barrier)

**acq_rel:**
- Load: `LDAR <Rt>, [<Xn|SP>]` (acquire)
  - Acquire semantics on the read side
- Store: `STLR <Rt>, [<Xn|SP>]` (release)
  - Release semantics on the write side
- RMW: `LDAXR <Rt>, [<Xn|SP>]` / `STLXR <Ws>, <Rt>, [<Xn|SP>]` loop with both acquire and release semantics
  - Load-acquire-exclusive provides acquire semantics
  - Store-release-exclusive provides release semantics
- **Hardware guarantee**: Combines acquire (read-side) and release (write-side) guarantees
- **Synchronization**: Two-way synchronization barrier (acquire + release)

**seq_cst:**
- Load: `DMB ISH` + `LDAR <Rt>, [<Xn|SP>]` (memory barrier before load-acquire)
  - `DMB ISH` (Inner Shareable domain barrier) ensures ordering
  - `LDAR` provides acquire semantics
- Store: `DMB ISH` + `STLR <Rt>, [<Xn|SP>]` (memory barrier before store-release)
  - `DMB ISH` ensures all prior operations complete
  - `STLR` provides release semantics
- RMW: `DMB ISH` + `LDAXR <Rt>, [<Xn|SP>]` / `STLXR <Ws>, <Rt>, [<Xn|SP>]` + `DMB ISH` loop with full barriers
  - Barriers before and after the RMW operation
- **Hardware guarantee**: All seq_cst operations participate in a single total order visible to all cores
- **Synchronization**: Full memory barrier (both acquire and release, plus global ordering)

**Memory Barrier Instructions:**

AArch64 provides several memory barrier instructions:

- **DMB (Data Memory Barrier)**: Ensures memory operations complete in order
  - `DMB ISH` (Inner Shareable): Barrier for inner shareable domain (all cores)
  - `DMB OSH` (Outer Shareable): Barrier for outer shareable domain (includes I/O)
  - `DMB SY` (Full System): Full system barrier
  - Variants: `DMB LD` (load barrier), `DMB ST` (store barrier), `DMB` (full barrier)

- **DSB (Data Synchronization Barrier)**: Stronger than DMB, ensures completion
  - `DSB ISH`, `DSB OSH`, `DSB SY` variants
  - Used when completion (not just ordering) is required

- **ISB (Instruction Synchronization Barrier)**: Flushes pipeline, ensures instruction fetch
  - Used when code modification requires visibility

**Atomic RMW Instruction Details:**

The `LDXR`/`STXR` (Load-Exclusive/Store-Exclusive) pair provides atomic read-modify-write:

```
LDXR <Rt>, [<Xn|SP>]     // Load-exclusive: marks memory location as exclusive
// ... modify <Rt> ...
STXR <Ws>, <Rt>, [<Xn|SP>] // Store-exclusive: stores if location still exclusive
```

- **Exclusive Monitor**: Hardware tracks exclusive access per core
- **Store Success**: `STXR` sets `Ws = 0` if store succeeds (location still exclusive)
- **Store Failure**: `STXR` sets `Ws = 1` if store fails (another core modified location)
- **Retry Loop**: Compiler generates retry loop on failure:
  ```
  loop:
      LDXR Rt, [Xn]
      // modify Rt
      STXR Ws, Rt, [Xn]
      CBNZ Ws, loop  // retry if Ws != 0
  ```

**Instruction Variants:**

AArch64 provides size-specific variants for all atomic operations:

- **Byte**: `LDARB`, `STLRB`, `LDAXRB`, `STLXRB`
- **Halfword**: `LDARH`, `STLRH`, `LDAXRH`, `STLXRH`
- **Word**: `LDAR`, `STLR`, `LDAXR`, `STLXR` (32-bit)
- **Doubleword**: `LDAR`, `STLR`, `LDAXR`, `STLXR` (64-bit, register size determines)

**AArch64 Hardware Guarantees:**

1. **Cache Coherency**: AArch64 provides cache-coherent shared memory via MESI/MOESI protocols - atomic operations work correctly across cores
2. **Load-Acquire/Store-Release**: Hardware-supported acquire/release semantics, very efficient (single instruction, no barrier overhead)
3. **Memory Barriers**: `DMB` (Data Memory Barrier) instructions provide explicit ordering control with configurable scope (ISH/OSH/SY)
4. **Atomic RMW**: `LDXR`/`STXR` (Load-Exclusive/Store-Exclusive) provide atomic read-modify-write with hardware-managed exclusive monitor and automatic retry on conflict
5. **Total Store Ordering**: AArch64 provides TSO-like guarantees for store-release operations - stores to the same location are observed in the same order by all cores
6. **Weakly Ordered Model**: AArch64 uses a weakly ordered memory model - only explicit synchronization (acquire/release, barriers) provides ordering guarantees

**Compiler Optimizations:**

- The compiler may optimize atomic operations based on ordering requirements
- Redundant barriers may be removed when ordering is already guaranteed by acquire/release semantics
- Acquire/release pairs are optimized to use efficient AArch64 instructions (`LDAR`/`STLR`) without additional barriers
- Sequential consistency operations may be optimized to use acquire/release when total ordering is not strictly required
- The compiler generates efficient retry loops for `LDXR`/`STXR` operations, minimizing overhead on contention

### 17.3 Atomic Primitives

#### 17.3.1 Load and Store
```
atomic_load(aref, order) -> T proc[mem(Space), atomic]
atomic_store(aref, value, order) -> atom proc[mem(Space), atomic]
```

#### 17.3.2 Read-Modify-Write Operations
```
atomic_fetch_add(aref, delta, order) -> T proc[mem(Space), atomic]
```

#### 17.3.3 Compare and Exchange
```
atomic_compare_exchange(aref, expected, new_val, order)
 -> (:ok, T) | (:fail, T) proc[mem(Space), atomic]
```

Returns `(:ok, old_value)` if successful, `(:fail, current_value)` if the value wasn't expected.

### 17.4 Lock-Free Data Structures

#### 17.4.1 SPSC Queue Example
```
// Example element type int64, fixed capacity 1024; queue value is an inline record (§3.4.2)
fn spsc_enqueue(
    queue: { buf: buf(R, normal, int64, 1024), capacity: int, head: ref(R, atomic, int), tail: ref(R, atomic, int) },
    item: int64
) -> boolean proc[mem(normal), atomic] {
    tail: int <- atomic_load(queue.tail, :acquire);
    head: int <- atomic_load(queue.head, :acquire);
    next_tail: int <- (tail + 1) % queue.capacity;
    case next_tail == head of {
        true -> false;
        false -> {
            write_buf(queue.buf, tail, item);
            atomic_store(queue.tail, next_tail, :release);
            true
        }
    }
}

fn spsc_recv(
    queue: { buf: buf(R, normal, int64, 1024), capacity: int, head: ref(R, atomic, int), tail: ref(R, atomic, int) }
) -> Some(int64) | None proc[mem(normal), atomic] {
    head: int <- atomic_load(queue.head, :acquire);
    tail: int <- atomic_load(queue.tail, :acquire);
    case head == tail of {
        true -> None;
        false -> {
            item: int64 <- read_buf(queue.buf, head);
            next_head: int <- (head + 1) % queue.capacity;
            atomic_store(queue.head, next_head, :release);
            Some(item)
        }
    }
}
```

## 18. Synchronization Guarantees

### 18.1 Happens-Before Relationships

#### 18.1.1 Actor Message Ordering
```
cast(actorA, msg1)
cast(actorA, msg2)
```
establishes: `msg1` happens-before `msg2` in actorA

#### 18.1.2 Atomic Synchronization
```
atomic_store(ref, value, :release)  // in actor A
atomic_load(ref, :acquire)          // in actor B
```
establishes: store happens-before load

#### 18.1.3 Transitive Ordering
Happens-before is transitive:
```
A → B and B → C implies A → C
```

### 18.2 Memory Consistency Models

#### 18.2.1 Per-Actor Sequential Consistency
Within a single actor, all operations appear sequentially consistent:

```
// Inside actor, this appears atomic to external observers
x: int <- read_ref(ref1)
y: int <- read_ref(ref2)
write_ref(ref3, x + y)
```

#### 18.2.2 Cross-Actor Ordering
Between actors, only explicit synchronization establishes ordering:

```
// Actor 1
atomic_store(flag, true, :release)
cast(actor2, data)

// Actor 2 behavior function
fn process_message(msg: Data, state: unit) -> atom {
    flag_value: boolean <- atomic_load(flag, :acquire)
    // flag_value is guaranteed to be true
}
```

#### 18.2.3 AArch64 Memory Model Mapping

Silica's memory consistency model maps directly to the AArch64 weakly ordered memory model. The following table shows how Silica guarantees map to AArch64 hardware guarantees:

**AArch64 Memory Model Characteristics:**

- **Weakly Ordered**: AArch64 uses a weakly ordered memory model - memory operations can be reordered unless explicitly synchronized
- **Cache Coherent**: AArch64 provides cache-coherent shared memory via MESI/MOESI protocols
- **Acquire/Release Semantics**: Hardware-supported via `LDAR` (load-acquire) and `STLR` (store-release) instructions
- **Total Store Ordering**: Store-release operations provide TSO-like guarantees (stores to same location observed in same order)

**Silica-to-AArch64 Mapping:**

| Silica Guarantee | AArch64 Hardware Guarantee | Implementation |
|------------------|---------------------------|-----------------|
| Per-actor sequential consistency | Single-core sequential consistency | Natural single-core ordering |
| Cross-actor ordering via acquire/release | Load-acquire/store-release ordering | `LDAR`/`STLR` instructions |
| Cross-actor ordering via seq_cst | Global ordering with barriers | `LDAR`/`STLR` + `DMB ISH` barriers |
| Actor message ordering | Per-actor sequential consistency + message queue ordering | Single-core ordering + FIFO queue |
| Atomic operation ordering | Hardware atomic ordering | `LDXR`/`STXR` with acquire/release |

**Weak Ordering Implications:**

AArch64's weak ordering means:

1. **No Guaranteed Ordering**: Without synchronization, memory operations can be reordered:
   ```
   // These may be reordered on AArch64:
   write_ref(x, 1)  // May appear after write_ref(y, 2) to other cores
   write_ref(y, 2)
   ```

2. **Acquire/Release Ordering**: Acquire/release pairs establish ordering:
   ```
   // Actor 1: Release
   write_ref(data, value)
   atomic_store(flag, true, :release)  // STLR ensures prior writes visible
   
   // Actor 2: Acquire
   ready: boolean <- atomic_load(flag, :acquire)  // LDAR ensures sees release
   value: int <- read_ref(data)  // Guaranteed to see write_ref(data, value)
   ```

3. **Sequential Consistency**: Sequential consistency requires full barriers:
   ```
   // seq_cst operations use DMB ISH + LDAR/STLR
   atomic_store(x, 1, :seq_cst)  // DMB ISH + STLR
   atomic_load(y, :seq_cst)      // LDAR + DMB ISH
   ```

**Cache Coherency Guarantees:**

AArch64 provides cache-coherent shared memory:

- **MESI Protocol**: Modified/Exclusive/Shared/Invalid states ensure cache coherency
- **MOESI Extensions**: Some AArch64 implementations use MOESI (adds Owned state)
- **Automatic Coherency**: Cache coherency is automatic - no explicit cache flushing required for normal memory
- **Cross-Core Visibility**: Writes become visible to other cores via cache coherency protocols

**Release Consistency Model:**

AArch64 implements a release consistency model:

- **Acquire Operations**: `LDAR` (load-acquire) ensures all subsequent memory operations see effects from operations before matching release stores
- **Release Operations**: `STLR` (store-release) ensures all prior memory operations are visible before the store completes
- **Acquire-Release Pairs**: Establish happens-before relationships between cores
- **One-Way Synchronization**: Acquire/release provides efficient one-way synchronization (no full barrier required)

**Silica Guarantees on AArch64:**

1. **Per-Actor Sequential Consistency**: 
   - Guaranteed by single-core sequential consistency (natural AArch64 behavior)
   - No explicit synchronization required within an actor

2. **Cross-Actor Ordering**:
   - Requires explicit synchronization (acquire/release or seq_cst)
   - Implemented via `LDAR`/`STLR` instructions
   - Hardware ensures ordering guarantees

3. **Actor Message Ordering**:
   - Per-actor sequential consistency (single-core ordering)
   - Message queue FIFO ordering (runtime guarantee)
   - Combined: Messages are processed in order within each actor

4. **Atomic Operation Ordering**:
   - Hardware atomic operations via `LDXR`/`STXR`
   - Acquire/release semantics via `LDAXR`/`STLXR`
   - Hardware ensures atomicity and ordering

**Example: AArch64 Ordering Guarantees**

```silica
// Actor 1: Producer
fn producer_behavior(msg: unit, state: ProducerState) -> ProducerState proc[mem(normal), atomic] {
    // Prepare data
    write_ref(state.data, 42);
    
    // Release: ensures data write is visible before flag write
    atomic_store(state.ready_flag, true, :release);  // STLR instruction
    
    // Cast message (happens after release)
    cast(consumer_ref, DataReadyMsg {});
    state
}

// Actor 2: Consumer
fn consumer_behavior(msg: DataReadyMsg, state: ConsumerState) -> ConsumerState proc[mem(normal), atomic] {
    // Acquire: guaranteed to see release from producer
    ready: boolean <- atomic_load(shared_flag, :acquire);  // LDAR instruction
    
    // All data prepared by producer is now visible
    // This read is guaranteed to see write_ref(state.data, 42)
    value: int <- read_ref(shared_data);
    
    state
}
```

The AArch64 hardware guarantees:
- `STLR` in producer ensures `write_ref(state.data, 42)` is visible before `atomic_store(state.ready_flag, true, :release)`
- `LDAR` in consumer ensures it sees the `STLR` and all prior writes
- `read_ref(shared_data)` is guaranteed to see `write_ref(state.data, 42)`

#### 18.2.3.1 Memory Barrier Instruction Mapping

Silica's memory ordering guarantees are implemented using AArch64 memory barrier instructions. The compiler maps language-level memory orderings to specific AArch64 barrier instructions and atomic instruction variants.

**Memory Ordering to AArch64 Instruction Mapping:**

| Silica Ordering | AArch64 Instructions | Barrier Type | Description |
|----------------|---------------------|--------------|-------------|
| `relaxed` | `LDXR`/`STXR` (no barriers) | None | Atomic operations only, no ordering guarantees |
| `acquire` | `LDAR` or `LDAXR` | Load-acquire | Ensures subsequent operations see prior release stores |
| `release` | `STLR` or `STLXR` | Store-release | Ensures prior operations visible before store completes |
| `acq_rel` | `LDAXR`/`STLXR` | Load-acquire + Store-release | Combines acquire and release in RMW operations |
| `seq_cst` | `LDAR`/`STLR` + `DMB ISH` | Full barrier | Global ordering with full memory barrier |

**AArch64 Memory Barrier Instructions:**

**DMB (Data Memory Barrier):**

The `DMB` instruction ensures memory operations before the barrier complete before operations after the barrier:

- **DMB SY**: Full system barrier (all memory operations)
- **DMB ISH**: Inner Shareable domain barrier (all cores in inner shareable domain)
- **DMB ISHST**: Inner Shareable domain store barrier (stores only)
- **DMB ISHLD**: Inner Shareable domain load barrier (loads only)
- **DMB OSH**: Outer Shareable domain barrier
- **DMB OSHST**: Outer Shareable domain store barrier
- **DMB OSHLD**: Outer Shareable domain load barrier

**DSB (Data Synchronization Barrier):**

The `DSB` instruction ensures all memory operations complete before subsequent instructions execute:

- **DSB SY**: Full system synchronization barrier
- **DSB ISH**: Inner Shareable domain synchronization barrier
- **DSB ISHST**: Inner Shareable domain store synchronization barrier
- **DSB ISHLD**: Inner Shareable domain load synchronization barrier

**ISB (Instruction Synchronization Barrier):**

The `ISB` instruction ensures all previous instructions complete before subsequent instructions are fetched:

- **ISB**: Instruction synchronization barrier (flushes pipeline)

**Atomic Instruction Variants:**

AArch64 provides atomic instruction variants with built-in acquire/release semantics:

- **LDAR** (Load-Acquire Register): Load with acquire semantics
- **STLR** (Store-Release Register): Store with release semantics
- **LDAXR** (Load-Acquire Exclusive Register): Load-acquire for atomic RMW operations
- **STLXR** (Store-Release Exclusive Register): Store-release for atomic RMW operations
- **LDXR** (Load Exclusive Register): Load for atomic RMW (no ordering)
- **STXR** (Store Exclusive Register): Store for atomic RMW (no ordering)

**Compiler Code Generation Strategy:**

The compiler generates AArch64 instructions based on memory ordering requirements:

**1. Relaxed Ordering (`relaxed`):**

```silica
atomic_store(ptr, value, :relaxed)
```

Generated code:
```assembly
// No barriers, just atomic store
LDXR  W0, [X1]      // Load exclusive (no ordering)
STXR  W2, W0, [X1]  // Store exclusive (no ordering)
CBNZ  W2, retry      // Retry if store failed
```

**2. Acquire Ordering (`acquire`):**

```silica
value: int <- atomic_load(ptr, :acquire)
```

Generated code:
```assembly
// Load-acquire instruction provides acquire semantics
LDAR  W0, [X1]      // Load-acquire: ensures subsequent operations see prior releases
```

**3. Release Ordering (`release`):**

```silica
atomic_store(ptr, value, :release)
```

Generated code:
```assembly
// Store-release instruction provides release semantics
STLR  W0, [X1]      // Store-release: ensures prior operations visible before store
```

**4. Acquire-Release Ordering (`acq_rel`):**

```silica
old_value: int <- atomic_fetch_add(ptr, 1, :acq_rel)
```

Generated code:
```assembly
loop:
  LDAXR W0, [X1]    // Load-acquire: see prior releases
  ADD   W0, W0, #1  // Modify value
  STLXR W2, W0, [X1] // Store-release: make modification visible
  CBNZ  W2, loop     // Retry if store failed
```

**5. Sequential Consistency (`seq_cst`):**

```silica
atomic_store(ptr, value, :seq_cst)
```

Generated code:
```assembly
// Full barrier before store-release for global ordering
DMB   ISH           // Ensure all prior operations complete
STLR  W0, [X1]      // Store-release with global ordering
DMB   ISH           // Ensure store completes before subsequent operations
```

For `atomic_load` with `seq_cst`:

```assembly
LDAR  W0, [X1]      // Load-acquire
DMB   ISH           // Ensure load completes before subsequent operations
```

**Barrier Selection Guidelines:**

The compiler selects barriers based on:

1. **Ordering Requirements**: `seq_cst` requires full barriers (`DMB ISH`), while `acquire`/`release` use instruction semantics
2. **Domain Scope**: Inner Shareable (`ISH`) for normal multi-core systems, Outer Shareable (`OSH`) for system-level synchronization
3. **Performance**: Minimize barriers - use instruction semantics (`LDAR`/`STLR`) when possible instead of explicit barriers
4. **Correctness**: Always ensure ordering guarantees match language semantics

#### 18.2.3.2 Memory Barrier Instruction Selection Strategy

The compiler implements a sophisticated strategy for selecting appropriate memory barrier instructions based on synchronization requirements, performance constraints, and AArch64 hardware characteristics.

**DMB vs DSB vs ISB Selection:**

The compiler selects between DMB (Data Memory Barrier), DSB (Data Synchronization Barrier), and ISB (Instruction Synchronization Barrier) based on synchronization requirements:

- **DMB (Data Memory Barrier)**: Used when ordering memory operations is required but subsequent instructions can execute before memory operations complete
  - **Use Case**: Ordering memory operations for acquire/release semantics, sequential consistency
  - **Performance**: Minimal overhead - allows instruction execution to continue while memory operations complete
  - **When to Use**: Most common barrier type for memory ordering in multi-core systems
  
- **DSB (Data Synchronization Barrier)**: Used when all memory operations must complete before subsequent instructions execute
  - **Use Case**: Ensuring memory operations complete before device access, cache maintenance, or system configuration
  - **Performance**: Higher overhead - blocks instruction execution until memory operations complete
  - **When to Use**: Device driver code, cache maintenance operations, system configuration changes
  
- **ISB (Instruction Synchronization Barrier)**: Used when instruction fetch must see effects of prior operations
  - **Use Case**: Ensuring instruction fetch sees memory writes (e.g., self-modifying code, code loading)
  - **Performance**: Highest overhead - flushes instruction pipeline
  - **When to Use**: Code loading (`hot_swap` effect), self-modifying code, security-sensitive instruction updates

**Effect-to-Barrier Mapping:**

- `device_io` (print, file I/O, console read): Syscall-based I/O; kernel handles ordering; typically no explicit barriers required in user space
- `network_io`: Network communications; kernel handles device access; typically no explicit barriers required in user space
- `hot_swap`: Code loading requires `ISB` to ensure instruction fetch sees code writes
- `register_rwr`: Direct device register access via mmap requires `DSB SY` before and `ISB` after for device ordering

**Barrier Scope Selection:**

The compiler selects barrier scope based on synchronization domain requirements:

- **SY (System)**: Full system barrier - synchronizes with all system components (cores, devices, DMA)
  - **Use Case**: System-level synchronization, device driver code, DMA synchronization
  - **Performance**: Highest overhead - synchronizes with entire system
  - **When to Use**: Device access, DMA operations, system configuration
  
- **ISH (Inner Shareable)**: Inner shareable domain barrier - synchronizes with cores in inner shareable domain (typical multi-core systems)
  - **Use Case**: Most common barrier scope for application-level synchronization
  - **Performance**: Moderate overhead - synchronizes with cores in inner shareable domain
  - **When to Use**: Normal multi-core synchronization, actor message passing, atomic operations
  
- **OSH (Outer Shareable)**: Outer shareable domain barrier - synchronizes with cores in outer shareable domain (system-level)
  - **Use Case**: System-level synchronization, hypervisor coordination
  - **Performance**: Higher overhead - synchronizes with outer shareable domain
  - **When to Use**: System-level coordination, hypervisor interactions
  
- **NSH (Non-Shareable)**: Non-shareable domain barrier - synchronizes within single core
  - **Use Case**: Single-core synchronization, instruction ordering
  - **Performance**: Lowest overhead - synchronizes within single core only
  - **When to Use**: Single-core instruction ordering, rarely used in multi-core systems

**Barrier Type Selection (Load/Store):**

The compiler selects barrier type based on operation direction:

- **Full Barrier (DMB SY/ISH/OSH)**: Orders both loads and stores
  - **Use Case**: General memory ordering, sequential consistency
  - **Performance**: Moderate overhead - orders all memory operations
  - **When to Use**: When both load and store ordering is required
  
- **Store Barrier (DMB SYST/ISHST/OSHST)**: Orders stores only
  - **Use Case**: Ensuring stores are visible before subsequent operations
  - **Performance**: Lower overhead - orders stores only
  - **When to Use**: When only store ordering is required (less common)
  
- **Load Barrier (DMB SYLD/ISHLD/OSHLD)**: Orders loads only
  - **Use Case**: Ensuring loads see prior stores
  - **Performance**: Lower overhead - orders loads only
  - **When to Use**: When only load ordering is required (less common)

**Memory Ordering to Barrier Mapping:**

The compiler maps Silica memory orderings to specific barrier instructions:

- **relaxed**: No barriers - uses `LDXR`/`STXR` without ordering guarantees
- **acquire**: No explicit barriers - uses `LDAR`/`LDAXR` with built-in acquire semantics
- **release**: No explicit barriers - uses `STLR`/`STLXR` with built-in release semantics
- **acq_rel**: No explicit barriers - uses `LDAXR`/`STLXR` with built-in acquire-release semantics
- **seq_cst**: Full barriers - uses `DMB ISH` + `LDAR`/`STLR` for global ordering

**Barrier Selection for Different Use Cases:**

The compiler selects barriers based on specific use cases:

- **Actor Message Passing**: Uses `LDAR`/`STLR` (acquire/release) for efficient one-way synchronization
- **Atomic Operations**: Uses `LDAXR`/`STLXR` (acquire-release) for read-modify-write operations
- **Sequential Consistency**: Uses `DMB ISH` + `LDAR`/`STLR` for global ordering
- **Device Access**: Uses `DSB SY` to ensure device writes complete before subsequent operations
- **Cache Maintenance**: Uses `DSB ISH` to ensure cache operations complete before memory access
- **Code Loading**: Uses `ISB` to ensure instruction fetch sees code writes

**Performance Optimization Strategies:**

The compiler optimizes barrier usage for performance:

- **Barrier Elimination**: Eliminates redundant barriers when ordering is already guaranteed by instruction semantics
- **Barrier Fusion**: Combines multiple barriers into single barrier when possible
- **Barrier Hoisting**: Moves barriers outside loops when ordering requirements permit
- **Barrier Scope Minimization**: Uses narrowest scope (ISH) when possible instead of system scope (SY)

**Barrier Selection Best Practices:**

The compiler follows best practices for barrier selection:

- **Minimize Barriers**: Use instruction semantics (`LDAR`/`STLR`) instead of explicit barriers when possible
- **Narrow Scope**: Use inner shareable (ISH) scope instead of system (SY) scope when possible
- **Correct Ordering**: Ensure barrier ordering matches language semantics requirements
- **Performance Awareness**: Consider performance impact when selecting barrier type and scope

**Detailed Barrier Selection Tables:**

The following tables provide comprehensive guidance for selecting appropriate barrier instructions based on synchronization requirements:

**Table 1: Barrier Type Selection**

| Synchronization Requirement | Barrier Type | Instruction | Use Case | Performance Impact |
|---------------------------|--------------|------------|---------|-------------------|
| Order memory operations, allow instruction execution to continue | DMB | `DMB ISH` | Normal acquire/release semantics, actor message passing | ~10-50 cycles |
| Ensure all memory operations complete before continuing | DSB | `DSB ISH` | Device access, cache maintenance, system configuration | ~50-200 cycles |
| Ensure instruction fetch sees prior memory writes | ISB | `ISB` | Code loading, self-modifying code, security updates | ~100-500 cycles (pipeline flush) |
| Acquire semantics (load ordering) | Load-Acquire | `LDAR`, `LDAXR` | Read synchronization, actor message reception | Minimal (hardware-supported) |
| Release semantics (store ordering) | Store-Release | `STLR`, `STLXR` | Write synchronization, actor message casting | Minimal (hardware-supported) |

**Table 2: Barrier Scope Selection**

| Synchronization Domain | Scope | Instruction Variant | Use Case | Performance Impact |
|----------------------|-------|-------------------|---------|-------------------|
| Full system (cores, devices, DMA) | SY | `DMB SY`, `DSB SY` | Device drivers, DMA synchronization, system configuration | Highest overhead |
| Inner shareable (typical multi-core) | ISH | `DMB ISH`, `DSB ISH` | Application-level synchronization, actors, atomics | Moderate overhead (most common) |
| Outer shareable (system-level) | OSH | `DMB OSH`, `DSB OSH` | Hypervisor coordination, system-level synchronization | Higher overhead |
| Single core only | NSH | `DMB NSH` | Single-core instruction ordering | Lowest overhead (rarely used) |

**Table 3: Barrier Direction Selection**

| Operation Direction | Barrier Variant | Instruction | Use Case | Performance Impact |
|-------------------|----------------|-------------|---------|-------------------|
| Both loads and stores | Full barrier | `DMB ISH` | General memory ordering, sequential consistency | Moderate overhead |
| Stores only | Store barrier | `DMB ISHST` | Ensure stores visible before subsequent operations | Lower overhead |
| Loads only | Load barrier | `DMB ISHLD` | Ensure loads see prior stores | Lower overhead |

**Table 4: Memory Ordering to Barrier Mapping**

| Silica Memory Ordering | AArch64 Instruction Sequence | Barrier Requirements | Performance Characteristics |
|----------------------|----------------------------|---------------------|--------------------------|
| `relaxed` | `LDXR`/`STXR` | No barriers | Minimal overhead, no ordering guarantees |
| `acquire` | `LDAR`/`LDAXR` | No explicit barriers (built-in acquire) | Minimal overhead, hardware-supported |
| `release` | `STLR`/`STLXR` | No explicit barriers (built-in release) | Minimal overhead, hardware-supported |
| `acq_rel` | `LDAXR`/`STLXR` | No explicit barriers (built-in acquire-release) | Minimal overhead, hardware-supported |
| `seq_cst` | `DMB ISH` + `LDAR`/`STLR` | Full barrier for global ordering | Moderate overhead (~10-50 cycles for barrier) |

**Table 5: Use Case to Barrier Selection**

| Use Case | Recommended Barrier | Alternative | Rationale |
|---------|-------------------|-------------|----------|
| Actor message passing | `LDAR`/`STLR` | `DMB ISH` | Hardware-supported acquire/release, minimal overhead |
| Atomic read-modify-write | `LDAXR`/`STLXR` | `DMB ISH` + `LDXR`/`STXR` | Hardware-supported acquire-release semantics |
| Sequential consistency | `DMB ISH` + `LDAR`/`STLR` | `DSB ISH` + `LDAR`/`STLR` | Full ordering with minimal barrier overhead |
| Device register access | `DSB SY` | `DMB SY` | Ensure device writes complete before continuing |
| Cache maintenance | `DSB ISH` | `DMB ISH` | Ensure cache operations complete before memory access |
| Code loading (`hot_swap` effect) | `ISB` | `DSB SY` + `ISB` | Ensure instruction fetch sees code writes |
| Cross-NUMA synchronization | `DMB ISH` | `DMB SY` | Inner shareable sufficient for NUMA domains |
| Single-core ordering | `DMB NSH` | No barrier (if ordering not required) | Minimal overhead for single-core scenarios |

**Table 6: Barrier Performance Characteristics**

| Barrier Instruction | Typical Latency | Pipeline Impact | Cache Impact | When to Use |
|-------------------|----------------|----------------|--------------|-------------|
| `LDAR`/`STLR` | 1-2 cycles | None | Minimal | Most common synchronization |
| `DMB ISH` | 10-50 cycles | Pipeline stall | Cache coherency | General memory ordering |
| `DSB ISH` | 50-200 cycles | Pipeline stall until memory completes | Cache coherency | Device access, cache maintenance |
| `ISB` | 100-500 cycles | Full pipeline flush | Instruction cache | Code loading, security updates |
| `DMB SY` | 20-100 cycles | Pipeline stall | System-wide coherency | Device drivers, DMA |
| `DSB SY` | 100-500 cycles | Pipeline stall until system memory completes | System-wide coherency | Critical device operations |

**Table 7: Barrier Elimination Opportunities**

| Scenario | Can Eliminate Barrier? | Reason | Alternative |
|---------|----------------------|--------|------------|
| `LDAR` followed by `LDAR` | Yes | Second `LDAR` already has acquire semantics | Use single `LDAR` |
| `STLR` followed by `STLR` | Yes | First `STLR` already provides release ordering | Use single `STLR` |
| `LDAR` followed by `DMB ISH` | Yes | `LDAR` already provides acquire ordering | Remove `DMB ISH` |
| `DMB ISH` followed by `LDAR` | Partial | `LDAR` provides acquire, but `DMB ISH` may be needed for store ordering | Evaluate if store ordering needed |
| `STLR` followed by `DMB ISH` | Yes | `STLR` already provides release ordering | Remove `DMB ISH` |
| `DMB ISH` followed by `STLR` | Partial | `STLR` provides release, but `DMB ISH` may be needed for load ordering | Evaluate if load ordering needed |

**Cross-References:**
- See Section 17.2.1 (Ordering Levels) for memory ordering semantics
- See Section 17.2.6 (AArch64 Implementation Details) for atomic instruction mapping
- See Section 18.2.3.1 (Memory Barrier Instruction Mapping) for instruction mapping details
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for memory space configuration
- See Section 15.1.2.1 (AArch64 Runtime Integration) for actor synchronization barrier usage
- See Section 16.1.1 (Asynchronous cast) for message passing barrier requirements

**Example: Producer-Consumer with Barriers**

```silica
// Producer (Actor 1)
fn producer(msg: unit, state: ProducerState) -> ProducerState proc[mem(normal), atomic] {
    write_ref(state.data, 42);
    atomic_store(state.ready_flag, true, :release);  // STLR instruction
    state
}
```

Generated code for producer:
```assembly
// write_ref(state.data, 42)
STR   W2, [X1]      // Store data (normal store, no ordering)

// atomic_store(state.ready_flag, true, :release)
MOV   W0, #1
STLR  W0, [X3]      // Store-release: ensures data store visible before flag store
```

```silica
// Consumer (Actor 2)
fn consumer(msg: unit, state: ConsumerState) -> ConsumerState proc[mem(normal), atomic] {
    ready: boolean <- atomic_load(state.ready_flag, :acquire);
    case ready of {
        true -> {
            value: int <- read_ref(state.data);
            state
        };
        false -> state
    }
}
```

Generated code for consumer:
```assembly
// atomic_load(state.ready_flag, :acquire)
LDAR  W0, [X3]      // Load-acquire: ensures sees producer's release
CBNZ  W0, read_data // Branch if ready

read_data:
// read_ref(state.data)
LDR   W1, [X1]      // Load data (guaranteed to see producer's write due to LDAR)
```

**Performance Considerations:**

- **LDAR/STLR Overhead**: Minimal overhead compared to explicit barriers (hardware-supported)
- **DMB ISH Overhead**: ~10-50 cycles per barrier (pipeline flush)
- **Barrier Minimization**: Compiler optimizes by using instruction semantics instead of explicit barriers when possible
- **Cache Effects**: Barriers ensure cache coherency but may cause cache line invalidation

### 18.3 Race Condition Prevention

#### 18.3.1 Atomic Operations
Atomic operations prevent data races:

```
counter: ref(R, atomic, int) <- alloc_ref(r, 0)

// Multiple actors can safely increment
fn increment_counter() {
    atomic_fetch_add(counter, 1, :seq_cst)
}
```

#### 18.3.2 Actor Isolation
Actors cannot directly share mutable state:

```
// This is not possible in Silica
actor1_state = actor2.state.field  // ✗ No shared state access
```

#### 18.3.3 Message Immutability
Messages cannot be mutated after they are queued for delivery:

```
mutable_data = {value: 42}
cast(actor, mutable_data)
// Cannot modify mutable_data.value here
// Actor receives immutable copy
```

### 18.4 Deadlock Freedom

#### 18.4.1 Non-blocking `cast()` enqueue
`cast()` does not block when enqueueing—mailboxes are unbounded, so there are no enqueue-side deadlocks waiting for capacity. (`call()` blocks until a reply, by design.)

#### 18.4.2 Actor Autonomy
Actors process messages independently - no circular wait conditions.

#### 18.4.3 Atomic Operation Atomicity
Atomic RMW operations are indivisible - no partial update deadlocks.

### 18.5 Performance Guarantees

#### 18.5.1 Lock-Free Algorithms
Atomic operations enable lock-free data structures:

```
// SPSC queue: no locks, wait-free for single producer/consumer
// MPSC queue: lock-free, wait-free for producers
```

#### 18.5.2 Composable Concurrency
Actors compose without synchronization overhead:

```
// Independent actors scale linearly
// No global locks or shared state bottlenecks
```

#### 18.5.3 Hardware Utilization
On AArch64 the ports map the ordering guarantees directly onto the hardware's concurrency features (§18.2.3):

```
load acquire  → LDAR (load-acquire)
store release → STLR (store-release)
RMW operations → LDXR/STXR loops with barriers
```

## 19. Module System

### 19.1 Module Structure

#### 19.1.1 Filename-Based Modules
Modules are implicitly created from source file names. A file named `math_utils.silica` automatically creates a module named `math_utils`. No explicit module declarations are required in the source code.

#### 19.1.2 Module Naming
- Module names are derived from the filename (without the `.silica` extension)
- Files must have the `.silica` extension
- Module names follow identifier rules: letters, digits, underscores, starting with a letter
- Examples:
  - `math_utils.silica` → module `math_utils`
  - `collections.silica` → module `collections`
  - `io_network.silica` → module `io_network`

#### 19.1.3 File Organization
Modules are organized through file system structure and search paths:

```
project/
├── main.silica          // module 'main'
├── math_utils.silica    // module 'math_utils'
└── utils/
    ├── string.silica    // module 'string'
    └── list.silica      // module 'list'
```

### 19.2 Export System

#### 19.2.1 Export Declarations
Functions are exported using the `export` keyword with function name and arity:

```
export add/2, multiply/2, factorial/1;
```

- Functions must be defined in the same module to be exported
- Arity specifies the number of parameters (e.g., `add/2` for binary addition)
- Only exported functions are visible to importing modules
- All exported symbols are available to importers (no selective imports)

#### 19.2.2 Export Validation
The compiler validates that:
- All exported symbols exist in the module
- Arities match the actual function definitions
- No duplicate exports in the same module

### 19.3 Import System

#### 19.3.1 Module Imports
Import modules using the `use` keyword with comma-separated module names:

```
use math_utils;                    // import single module
use collections, io, string;      // import multiple modules
```

- Importing a module makes its exported functions available for qualified calls
- No selective imports - all exports are imported
- Imports must appear at the top level of a module (before any function definitions)
- A module name may appear only once in a file's `use` declarations, across all of its `use` lines: `use alpha; use alpha;` and `use alpha, alpha;` are both a compile error at the second occurrence (E4009, "module alpha is already used by this file"). Different modules that happen to export the same function name may still be imported together (§19.3.3).
- Two different files in one build may not share a module name, because a module's name is its file name without the `.silica` extension and the name must identify exactly one file. A build whose `silica.config` lists, say, `a/alpha.silica` and `b/alpha.silica` is rejected before compilation with E4012 ("two modules named alpha: a/alpha.silica and b/alpha.silica"), whether or not any file uses that module. Listing the same path twice is not a conflict.

#### 19.3.2 Name Resolution

**Local functions** (defined in the same file) are called directly by name:

```silica
fn double(x: int) -> int { x + x }

fn main() -> int {
    double(21)
}
```

**Imported functions** (from another module) are called with module-qualified syntax using the `@` operator: `module_name@function_name(args)`:

```silica
use math_utils;

fn main() -> int {
    sequence
        result:int <- math_utils@add(3, 4);
    produces pure math_utils@multiply(result, 2)
    end
}
```

The `@` operator separates the module name (which matches the filename without the `.silica` extension) from the function name. The module must be imported with a `use` declaration before its functions can be called.

#### 19.3.3 Name Disambiguation

Because imported functions are always called with module-qualified syntax (`module_name@function_name(args)`), multiple modules may export functions with the same name without conflict. The module name in the call unambiguously identifies which function is being invoked. `use alpha, beta;` is legal even when both modules export the same name; the calls `alpha@area(4)` and `beta@area(4)` stay distinct.

```silica
// math.silica
export add/2, multiply/2;
fn add(x: int, y: int) -> int { x + y }
fn multiply(x: int, y: int) -> int { x * y }

// collections.silica
export add/2, remove/1;
fn add(list: List[int64, normal], item: int64) -> List[int64, normal] { ... }
fn remove(list: List[int64, normal]) -> List[int64, normal] { ... }

// main.silica (both modules export add/2; every call is qualified)
use math, collections;

fn main() -> int {
    sequence
        sum: int <- math@add(3, 4);             // calls add from math
        list: List[int64, normal] <- collections@add(my_list, sum);  // calls add from collections
    produces pure sum
    end
}
```

**Builtin name overlap:**

If there is a builtin that has the same name as a module's function, and the module calls the function without qualifying it, this is a compile error (E2020). Modules that want to have a function with the same name as a builtin must call it qualified (`module@name(...)`), even within the same module. If no builtin matches a module's function name, the module can call that function without qualifying it.

In other words: a module may define a function named like a builtin; a builtin is always called unqualified; a qualified call `m@name(...)` always means module `m`'s function, never a builtin; and an unqualified call to a function defined only in another module is E2007 (imported functions are always called module-qualified).

```silica
// mymod.silica
export peek/1;
fn peek(q: List[int64, normal]) -> int64 { ... }

fn first(q: List[int64, normal]) -> int64 {
    mymod@peek(q)      // accepted: qualified, even inside mymod itself
}

fn bad(q: List[int64, normal]) -> int64 {
    peek(q)            // rejected: unqualified call to a function whose name is also a builtin
}
```

The rejected call reports E2020 (`AmbiguousBuiltinCallName`): ``call to `peek` is ambiguous: `peek` is a builtin and a function of this module; call the module's function as `mod@peek(...)` ``

**Local vs. imported name overlap:**

If a local function has the same name as an exported function in an imported module, and the name is not a builtin, there is no ambiguity:
- An unqualified call (`function_name(args)`) always refers to the local function.
- A qualified call (`module_name@function_name(args)`) always refers to the imported function.

```silica
use math;

fn add(a: int, b: int) -> int { a + b + 1 }

fn main() -> int {
    sequence
        local_result: int <- add(3, 4);       // calls local add (returns 8)
        imported_result: int <- math@add(3, 4); // calls math module's add (returns 7)
    produces pure imported_result
    end
}
```

**Validation errors related to qualified calls:**

- **Unknown module**: Using `module_name@function_name(args)` where `module_name` has not been imported with `use` is a compilation error
- **Unknown function**: Using `module_name@function_name(args)` where `function_name` is not exported by `module_name` is a compilation error

#### 19.3.4 Module System Design Principles
Silica's module system is designed to be:
- **Simple**: Flat, filename-based modules with no hierarchical namespaces or selective imports
- **Explicit**: Every cross-module call names its source module at the call site via `module@function`
- **Unambiguous**: Qualified calls make name conflicts impossible; any number of modules may export the same function name
- **Scalable**: Modules compile separately with dependency-ordered compilation and parallel codegen

### 19.4 Module Dependencies

#### 19.4.1 Dependency Resolution
Modules can depend on other modules through imports:

```
// math_utils.silica (module name: math_utils)
export add/2, multiply/2;

fn add(x: int, y: int) -> int { x + y }
fn multiply(x: int, y: int) -> int { x * y }

// main.silica (module name: main)
use math_utils;

fn main() -> int {
    sequence
        sum:int <- math_utils@add(3, 4);
        product:int <- math_utils@multiply(sum, 2);
    produces pure product
    end
}
```

#### 19.4.2 Compilation Process
The compiler handles multi-module programs as follows:

1. **Module Discovery**: Scan all source files and extract module names from filenames
2. **Import Resolution**: For each `use` declaration, locate the corresponding `.silica` file in search paths
3. **Dependency Analysis**: Build a dependency graph from import relationships
4. **Type Checking**: Check all modules together to resolve cross-module references
5. **Code Generation**: Generate LLVM IR for all modules with proper function linkages

#### 19.4.3 Example Project Structure
```
my_project/
├── silica-comp -I modules -I stdlib main.silica
├── main.silica           // Entry point module
├── modules/
│   ├── math_utils.silica // Math utilities
│   └── collections.silica // Data structures
└── stdlib/
    ├── io.silica         // Input/output
    └── string.silica     // String operations
```

#### 19.4.4 Compilation Order
Modules are compiled in dependency order:
1. Build the **use-tree**: lex each module file and parse only top-level declarations through the first function (spec §19.3.1). Function bodies are not parsed on this pass.
2. Build the dependency graph from those `use` declarations
3. Compile modules with no dependencies first (each compile does a full lex/parse of that unit)
4. Compile dependent modules after their dependencies

#### 19.4.5 Module Dependency Resolution Algorithm

The compiler uses a topological sorting algorithm to determine module compilation order:

**Algorithm:**
1. **Build Dependency Graph**: For each module, create edges from the module to all modules it imports (`use` declarations)
2. **Topological Sort**: Order modules such that dependencies come before dependents
3. **Cycle Detection**: If a cycle is detected, report an error (circular dependencies are not allowed)
4. **Compilation Order**: Compile modules in topological order (leaves first, roots last)

**Example:**
```
Module dependencies:
  main.silica → math.silica
  main.silica → io.silica
  math.silica → utils.silica
  io.silica → utils.silica

Dependency graph:
  utils.silica (no dependencies)
    ↓
  math.silica, io.silica (depend on utils)
    ↓
  main.silica (depends on math and io)

Compilation order:
  1. utils.silica
  2. math.silica, io.silica (can be compiled in parallel)
  3. main.silica
```

**Implementation Details:**
- The algorithm uses depth-first search (DFS) with cycle detection
- Modules with no dependencies are compiled first
- Parallel compilation is possible for modules at the same level in the dependency tree
- A **batch** (`silica.config`) is the ordered list of **compilation units**; each compilation unit is one `.silica` file. Units in a batch are compiled separately and linked together for cross-module checking.
- **Phase 2 compiler (use-tree first pass):** the first process of a multi-unit batch lexes each file and parses only declarations through the first function, then Kahn-sorts. It does not parse function bodies. Each later compile process full-parses that unit. See [Phase2_TODO/use_tree_first_pass.md](./Phase2_TODO/use_tree_first_pass.md).

**Parallel Compilation Strategy:**

The compiler supports parallel compilation of independent modules while maintaining correctness through phase-based execution. Parallelization is constrained by data dependencies between compilation phases.

**Compilation Phases:**

The compilation process consists of three sequential phases:

1. **Parse Phase**: Use-tree prefix (lex + declarations through the first function), then a full lex/parse per unit at compile time
2. **Type Check Phase**: Type checking and effect checking (requires all module ASTs)
3. **Codegen Phase**: LLVM IR generation and optimization

**Phase-by-Phase Parallelization Rules:**

**Phase 1: Parse Phase (Fully Parallelizable)**

- **Parallelization**: All modules can be parsed in parallel
- **Dependencies**: No dependencies between modules for parsing
- **Constraints**: Each module file can be parsed independently
- **Implementation**: Parse all modules concurrently using thread pool

```pseudocode
// Parse phase: fully parallel
for each module_file in parallel:
    ast = parse(module_file)
    module_asts[module_name] = ast
```

**Phase 2: Type Check Phase (Sequential, Cross-Module Dependencies)**

- **Parallelization**: Cannot be parallelized - requires all module ASTs
- **Dependencies**: Type checking requires:
  - All module ASTs (from parse phase)
  - Cross-module type information (imports, exports)
  - Trait implementations across modules
  - Effect declarations across modules
- **Constraints**: Must process all modules together for cross-module type checking
- **Implementation**: Single-threaded type checking with access to all module ASTs

```pseudocode
// Type check phase: sequential (cross-module dependencies)
type_check_all_modules(module_asts, dependency_graph):
    // Build global type environment from all modules
    global_env = build_global_type_environment(module_asts)
    
    // Type check each module (can access all module types)
    for each module in topological_order(dependency_graph):
        type_check_module(module, global_env)
    
    // Verify cross-module type consistency
    verify_cross_module_types(global_env)
```

**Phase 3: Codegen Phase (Parallelizable with Constraints)**

- **Parallelization**: Can be parallelized for modules at the same dependency level
- **Dependencies**: Codegen requires:
  - Type-checked ASTs from all modules
  - Cross-module function signatures (for calls)
  - Trait method dispatch information
- **Constraints**: 
  - Modules at the same dependency level can be codegen'd in parallel
  - Modules with dependencies must wait for dependent modules to complete codegen
- **Implementation**: Parallel codegen for modules at same level, sequential for dependencies

```pseudocode
// Codegen phase: parallel with dependency constraints
codegen_all_modules(type_checked_asts, dependency_graph):
    // Process modules level by level
    for each level in dependency_levels(dependency_graph):
        // Parallel codegen for modules at this level
        for each module in level in parallel:
            llvm_module = codegen_module(module, type_checked_asts[module])
            llvm_modules[module] = llvm_module
        
        // Wait for all modules at this level to complete
        synchronize()
    
    // Link all LLVM modules together
    final_module = link_llvm_modules(llvm_modules)
```

**Parallel Compilation Timeline Example:**

Given the dependency graph:
```
utils.silica (no dependencies)
  ↓
math.silica, io.silica (depend on utils)
  ↓
main.silica (depends on math and io)
```

**Timeline:**

```
Time →
Parse Phase (parallel):
  [utils] [math] [io] [main]  (all parsed concurrently)
  └───────────────┘
  
Type Check Phase (sequential):
  [utils] → [math, io] → [main]  (sequential, uses all ASTs)
  └───────────────┘
  
Codegen Phase (parallel by level):
  Level 0: [utils]              (parallel)
  Level 1: [math] [io]          (parallel)
  Level 2: [main]                (sequential)
```

**Parallelization Constraints:**

1. **Parse Phase**: No constraints - fully parallel
2. **Type Check Phase**: Must be sequential - cross-module type checking requires all module information
3. **Codegen Phase**: Parallel within dependency levels, sequential across levels

**Performance Characteristics:**

- **Parse Phase**: Linear speedup with number of cores (up to number of modules)
- **Type Check Phase**: No parallelization benefit (sequential requirement)
- **Codegen Phase**: Partial parallelization (modules at same level)

**Example: 4-core system with 8 modules:**

- **Parse Phase**: 8 modules parsed in parallel (4 cores) → ~2x speedup
- **Type Check Phase**: Sequential → no speedup
- **Codegen Phase**: Modules at same level codegen'd in parallel → ~2-4x speedup (depends on dependency structure)

**Cross-Module Optimization:**

After codegen, all LLVM modules are linked together for cross-module optimization:

```pseudocode
// Cross-module optimization (sequential)
optimized_module = link_and_optimize(llvm_modules)
```

This phase:
- Links all module LLVM IR into single module
- Performs cross-module optimizations (inlining, dead code elimination)
- Generates final optimized LLVM IR

**Thread Safety:**

- **Parse Phase**: Thread-safe (each thread parses different file)
- **Type Check Phase**: Single-threaded (no thread safety concerns)
- **Codegen Phase**: Thread-safe (each thread generates different module)
- **Shared Data**: Module ASTs and type environments are read-only after construction

#### 19.4.6 Cyclic Dependencies
Cyclic module dependencies are not allowed:

```
// a.silica
use b;        // A depends on B

// b.silica
use a;        // B depends on A (creates cycle)
```
This results in a compilation error.

### 19.5 Module Search Paths

#### 19.5.1 Search Path Configuration
Module files are located using configurable search paths:

```
silica-comp --search-path ./modules --search-path ./stdlib main.silica
```

- Search paths are specified with `--search-path` or `-I` flags
- Multiple paths can be specified
- Paths are searched in the order given
- Default search path is the current directory (`.`)

#### 19.5.2 Module Resolution Algorithm
When resolving a module import:
1. Extract module name from `use module_name;` declaration
2. For each search path in order:
   - Check if `path/module_name.silica` exists
   - If found, load and parse the module
3. If not found in any search path, report compilation error

#### 19.5.3 Search Path Examples
```
Project structure:
project/
├── main.silica
├── modules/
│   ├── math.silica
│   └── io.silica
└── stdlib/
    └── collections.silica

Compilation:
cd project
silica-comp -I modules -I stdlib main.silica
```

### 19.6 Module Validation and Errors

#### 19.6.1 Module Resolution Errors
- **Module Not Found** (E1009): A `use module_name;` declaration cannot locate `module_name.silica` in any search path
- **Invalid Module Name**: Module names must be valid identifiers
- **Circular Dependencies**: Import cycles between modules
- **E4005**: a `use` appears after a function definition. All `use` declarations come first (§19.3.1).
- **E4006**: a `module` declaration does not match the file's module name (§19.1.2).
- **E4007**: a file declares its module twice (§19.1).
- **E4008**: a module imports itself (§19.4).
- **E4009**: a file names the same module in two `use` declarations (§19.3.1).
- **E4012**: two files of one build have the same module name (§19.3.1): `two modules named <name>: <file> and <file>`. Rename one of the files (§1.6.5).
- **E4016**: a module defines no `main/0`, exports no function and exports no trait (§19.1, §3.4.8).
- **E4019**: a file listed in `silica.config` does not exist: `File not found: <file>. Check silica.config - the file listed does not exist.` Every line of `silica.config` names an existing file (§19.4.5). The message locates the missing file at line 0.

#### 19.6.2 Export Validation Errors
- **Undefined Export** (E4010): Exporting a function that doesn't exist in the module
- **Wrong Arity** (E4010): Export arity doesn't match the actual function definition
- **Duplicate Exports** (E4013): Same function exported multiple times
- **E4014**: an export arity is not a non-negative decimal number.
- **E4015**: two functions of one module have the same name and arity.
- **E4011**: a function definition has the name of an imported or earlier function (§19.3.2).
- **E4017**: the name of an exported trait differs from the file's name (§3.4.8).
- **E4018**: a module has more than one `export trait` declaration (§19.2.2).

#### 19.6.3 Import Validation Errors
- **Unknown Module in `use`** (E1009): `use name;` names a module that does not exist (`unknown module in use: name`).
- **Unknown Module in Qualified Call** (E1010): Using `module_name@function_name(args)` where `module_name` has not been imported with `use`
- **Unknown Function in Qualified Call** (E1011): Using `module_name@function_name(args)` where `function_name` is not exported by `module_name`
- **Invalid Module Reference**: Importing a module that fails to parse or type-check

#### 19.6.4 Error Examples
```
// Error: module 'nonexistent' not found in search paths
use nonexistent;

// Error: function 'divide' not defined in this module
export divide/2;

// Error: module 'utils' not imported (no 'use utils;' declaration)
fn main() -> int { utils@helper(42) }

// Error: function 'divide' not exported by module 'math'
use math;
fn main() -> int { math@divide(10, 2) }
```

## 20. Standard Library

### 20.1 Core Types

#### 20.1.1 Optional values (inline sum types)

Optional values are written as **inline** sums `Some(T) | None` (§3.4.2, §4.2.5)—there is no `Option<T>` and no separate option **type name** per `T`.

```
// optionlike.silica (stdlib)
export trait OptionLike;
export is_some/1;
export is_none/1;

required {
    fn is_some(o: OptionLike) -> boolean;
    fn is_none(o: OptionLike) -> boolean;
}

// Example: one element type; the library may repeat the same pattern for other `T` as separate impl fn
impl fn is_some(o: Some(int) | None) -> boolean {
    case o of {
        Some(_: int) -> true;
        None -> false
    }
}
impl fn is_none(o: Some(int) | None) -> boolean {
    case o of {
        Some(_: int) -> false;
        None -> true
    }
}
```

```silica
fn unwrap_int(opt: Some(int) | None) -> int {
    case opt of {
        Some(value: int) -> value;
        None -> panic("unwrap on None")
    }
}

fn find_index_int(list: List[int, normal], item: int) -> Some(int) | None {
    // returns Some(index) or None
}
```

**Note:** There are no user-defined aliases such as `OptionInt`; the shape `Some(int) | None` appears **inline** in signatures and variables. `OptionLike` is implemented per concrete inline sum as needed.

#### 20.1.2 Fallible results (inline sum types)

Results use **inline** sums such as `Ok(T) | Error(E)` (§4.2.5)—there is no `Result<T, E>`.

```
// resultlike.silica (stdlib)
export trait ResultLike;
export is_ok/1;
export is_error/1;

required {
    fn is_ok(r: ResultLike) -> boolean;
    fn is_error(r: ResultLike) -> boolean;
}

impl fn is_ok(r: Ok(int) | Error(string)) -> boolean {
    case r of {
        Ok(_: int) -> true;
        Error(_: string) -> false
    }
}
impl fn is_error(r: Ok(int) | Error(string)) -> boolean {
    case r of {
        Ok(_: int) -> false;
        Error(_: string) -> true
    }
}
```

```silica
fn unwrap_ok_int_string(result: Ok(int) | Error(string)) -> int {
    case result of {
        Ok(value: int) -> value;
        Error(_: string) -> panic("unwrap on Error")
    }
}

fn parse_int(s: string) -> Ok(int) | Error(string) {
    // returns Ok(value) or Error("invalid number")
}
```

**Note:** Each distinct pair of success and error payload types is expressed as its own **inline** sum in API signatures, not as a named `Result…` alias.

#### 20.1.3 List types

Lists are the built-in types `List[ElementType]` / `List[ElementType, Space]` (§4.2.4). Elements must be `Collectable` (§8.2.4). Operations are provided per element type; signatures use the **full** list type inline, for example:

```
fn length_int64(list: List[int64, normal]) -> int64
fn is_empty_int64(list: List[int64, normal]) -> boolean
fn cons_int64(list: List[int64, normal], item: int64) -> List[int64, normal] proc[mem(normal)]
fn head_int64(list: List[int64, normal]) -> int64
fn tail_int64(list: List[int64, normal]) -> List[int64, normal]
```

**Note:** There is no separate `ListInt` / `Cons` / `Nil` variant family in the surface language; immutability and structural sharing follow §4.2.4.

#### 20.1.4 Collection Declarations and Support Built-ins

The standard collection modules (ordered sets, ordered maps, heaps and graphs) and list indexing use a few built-ins whose types the compiler checks. A program that writes its own collection module uses the same rules.

- **`list_at(list, index)` and `list_nth`.** They take two arguments, the list and an `int64` index, and return the element type. A call with another argument count is **E2005** (`list_at expects 2 arguments`); a result bound to a type other than the element type is **E2003** (`list_at yields <type>`). An out-of-range index ends the actor with `(:explicit, :list_index)` (§12.3.3).
- **`fast_map(list, function)`.** It takes two arguments, the list and a function of type `fn(T) -> T`, and returns a list of the same type. A call with another argument count is **E2005** (`fast_map expects 2 arguments (list, function)`); an element type other than the integer types, `float32` and `float64` is **E2022**. The SIR stage checks that the function is visible and lane-pure (**E4059**). A target that has no vector lowering (STM32-L476RG_raw, x86_64-pc_uefi), or ESP32-S3_raw for a 64-bit or floating-point element type, a multiplication over 32-bit elements or a kernel deeper than four values, rejects the call with **E2220**; `map` works on every target. On ESP32-S3_raw a signed add, subtract or negate in `fast_map` clamps instead of being cut to the type's width (§5.6.4, "Overflow on the ESP32-S3"). The element types, the target conditions and the comparison with `map` are in §5.6.4.
- **`map[T, U, S](list, function)` and `map[T, S](list, function)`.** They take two arguments, the list and a function of type `fn(T) -> U` (`fn(T) -> T` in the short form), and return a `List[U, S]`. The compiler expands each call before parsing into a call to a generated function `__silica_map_K`, so an argument count, argument type or result type error is reported at the call and names `map`. A `map` call needs `mem(S)` of the enclosing sequence (E3002 without it, E3001 outside any sequence, E3011 for a different space). The loop in the generated function allocates the result once and nothing per element. There is no restriction on the function or the element types, and it works on every target. The rules are in §5.6.5; the comparison with `fast_map` is in §5.6.4.
- **`filter[T, S](list, function)` and `fast_filter[T, S](list, function)`.** They take two arguments, the list and a function of type `fn(T) -> boolean`, and return a `List[T, S]` of the elements for which the function is true, in order. A call with another argument count is **E2005**; a wrong argument or result type is **E2003**. `filter` has no restriction on the function or the element types and works on every target. `fast_filter` has the rules of `fast_map`: an element type other than the integer types, `float32` and `float64` is **E2022**; the SIR stage checks that the function is visible and lane-pure (**E4059**); a target without a vector lowering (STM32-L476RG_raw, x86_64-pc_uefi), or ESP32-S3_raw for a 64-bit or floating-point element type, a multiplication over 32-bit elements or a kernel deeper than four values, rejects it with **E2220**. The rules are in §5.6.6.
- **List operations on `List[Collectable, Space]`.** A list operation whose element type is the placeholder `Collectable` needs a concrete `List` type in context, from a typed binding, a parameter or a return type; if there is none, the operation is **E2016** (`cannot resolve List[Collectable, Space] for length without a concrete List type in context`).
- **List element type.** A `List` holds values of one `Collectable` type. `discard`, or an effect such as `mem(normal)` written as the element type, is **E2023** (`List element type discard is not the type of a value: ...`), at the list type annotation where it is written and at the bracket arguments of a list builtin at the call (§8.2.4).
- **Collection declarations.** `OrderedSet[ItemType, mem(Space)]` and `OrderedMap[KeyType, ValueType, mem(Space)]` are written with exactly those bracket arguments; another count, or a last argument that is not `mem(Space)`, is **E2015** where the type is written (`OrderedSet type must be written ...`, `OrderedSet requires mem(Space): ...`). The collection's constructor record has exactly the fields its declaration names, and its comparison function's type witnesses the item type; a lookup returns the status atoms `:not_found | :found`. A violation is **E2017** (`constructor record has unexpected field extra_field`, `collection lookup status must be :not_found | :found`, `module <m> does not match collection binding type <t>`).
- **Comparator results.** `comparator_result_validate(r: atom) -> atom` and `comparator_result_valid(r: atom) -> boolean` check the atom a comparison function returns. The argument is an atom. A result position of another type is **E2003** (`comparator_result_valid returns boolean, got <type>`), and any other name in this family is **E2005** (`unknown collection result built-in`).
- **Ordering identities.** `ordering_identity_fresh_env() -> int64`, `ordering_identity_materialize(f) -> int64`, `ordering_identity_same(a, b) -> boolean` and the bundle built-ins give a comparison function an identity that two collections can compare. The identity is an `int64`; a result position of another type is **E2003**; the argument of `ordering_identity_materialize` must be a function value, otherwise **E2010** (`ordering_identity_materialize: argument must be a function value`); an unknown name in this family is **E2005**.

### 20.2 Core Functions

#### 20.2.1 Arithmetic Functions
```
fn abs(x: int) -> int
fn min(a: int, b: int) -> int
fn max(a: int, b: int) -> int
fn pow(base: int, exp: int) -> int
```

#### 20.2.2 String Functions
```
fn concat(s1: string, s2: string) -> string
fn substring(s: string, start: int, len: int) -> string
fn contains(s: string, substr: string) -> boolean
```

#### 20.2.3 List Functions

List functions are overloaded or suffixed per **element type**; parameters use explicit `List[ElementType, Space]` (§4.2.4). Examples for `int64` / `normal`:

```
fn length_int(list: List[int64, normal]) -> int64
fn is_empty_int(list: List[int64, normal]) -> boolean
fn nth_int(list: List[int64, normal], index: int64) -> Some(int64) | None
fn append_int(list1: List[int64, normal], list2: List[int64, normal]) -> List[int64, normal]
fn map_int_int(list: List[int64, normal], f: fn(int64) -> int64) -> List[int64, normal]
fn map_int_string(list: List[int64, normal], f: fn(int64) -> string) -> List[string, normal]
fn filter_int(list: List[int64, normal], pred: fn(int64) -> boolean) -> List[int64, normal]
fn fold_int_int(list: List[int64, normal], init: int64, f: fn(int64, int64) -> int64) -> int64
```

#### 20.2.4 IO Functions
```
fn print(s: string) -> atom proc[device_io]
fn println(s: string) -> atom proc[device_io]
fn read_line() -> string proc[device_io]
```

#### 20.2.5 Debug and Assertion Functions
```
fn debug_print(value: T) -> atom proc[]        // Print any value for debugging
fn debug_println(value: T) -> atom proc[]     // Print any value with newline
fn assert(condition: boolean, message: string)  // Terminate process if condition false
    -> atom proc[]
```

**Assertion Semantics:**
Assertions check for programming errors during development and testing. When an assertion fails:
- The current process/actor terminates with an `AssertionError`
- Runtime-managed supervisors can apply their restart strategy or escalate
- Failed assertions should not occur in production code
- Unlike exceptions, assertions are for catching logic errors, not recoverable runtime conditions

### 20.3 Actor Utilities

#### 20.3.1 Actor Registry

```
register(name: atom, actor: actor_ref)
    -> :ok | :name_taken | :already_registered | :actor_not_found   proc[concurrency]
whereis(name: atom) -> Some(actor_ref) | None                        proc[concurrency]
unregister(name: atom) -> :ok | :not_registered                      proc[concurrency]
cast_registered(name: atom, message: ActorMessage) -> boolean        proc[concurrency]
call_registered(name: atom, message: ActorMessage) -> Reply          proc[concurrency]
```

The **ordinary registry** maps a name to a live ordinary actor. Names are atoms, and atoms are fixed when the program is built (§4.1.7), so every name a program can use is known at build time. FFI workers and device workers have their own registries, with their own rules ([silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md) §4.9, [silica_device_actor_specification.md](silica_device_actor_specification.md)). Names held by supervisors, through `spawn_registered_supervisor`, are in the same namespace.

- **`register`** names an actor that is already running, whether it was started by `spawn` or a supervisor.
  - `:name_taken`: the name is held by a live actor or supervisor.
  - `:already_registered`: the actor already holds a name. An actor holds at most one name in the ordinary registry.
  - `:actor_not_found`: the actor has ended.
  - A name whose spelling begins with `dangerous_` is a compile-time error (FFI wrapper specification §4.9.4).
- **`spawn_registered`** (§15.1.1) is `spawn` followed by `register`, done as one step. If the name is taken, no actor is spawned and the calling actor fails with `failure_reason` `:language_error`.
- **`whereis`** returns the actor that holds the name, or `None`. It never returns a supervisor. The calling convention of the reference it returns is checked at run time (§16.2.6.4).
- **`unregister`** removes a name. It returns `:not_registered` when no actor holds the name.
- **`cast_registered`** and **`call_registered`** send to the actor that holds the name when the message is sent. They raise `actor_not_found` when no actor holds it, as `call()` does for an ended actor. `cast_registered` therefore returns `true` whenever it returns; it never returns `false`. In this it differs from `cast()`, which since 2026-11-16 returns `false` for an ended actor (§16.1.2) (trial `cast_registered_unheld_name_addition/cast_registered_unheld_name_fails`: main casts to an unheld name and ends with `actor_not_found`, status 1; earlier hosted runtimes answered `false` silently).

**Removal when an actor ends.** When an actor ends for any reason, its name is removed as part of its teardown (§15.1.2.3), before its supervisor handles the exit. A name therefore never refers to an ended actor.

**Implementation status (2026-10-16).** On every target a name given at `spawn_registered` (and a registry `:insert`) is released when the actor ends, on every ending path; the name can then be taken again, and `whereis` and `cast_registered` see `actor_not_found` until it is.

**Table size.** The registry has one slot per atom of the application, so a lookup is a direct index and a registration never fails for lack of room.

**Implementation status (2026-10-16).** `register`, `whereis` and `unregister` are not implemented. A name is bound only at spawn, with `spawn_registered` and the other registered spawn forms, or as a supervised child's `id`; `cast_registered` and `call_registered` send by name.

The registry is reachable today through `get_pid_registry() -> actor_ref`, the registry actor, used with `call`: `call(reg, { op: :insert | :lookup | :update | :delete, name: <atom>, pid: <actor_ref> } impl ActorMessage {})` returns `(atom, actor_ref)`. In the trials (`actor_registration_addition`), `:insert` answers `:ok`, `:name_taken` or `:already_registered`, `:lookup` answers `:found` or `:not_found`, and `:delete` removes a name; `:update` is not exercised by any trial. `spawn_registered`, `cast_registered` and `call_registered` are the name-based forms.

**Names across restarts.** When a supervisor restarts a child that held a name at the moment it ended, the runtime registers the replacement under the same name before the replacement handles its first message. A name reaches the replacement, but a reference to the old actor never equals the replacement (§15.1.4).


**Supervised children with the same id.** A child is registered under its child-spec `id`, in the same namespace. An `id`
that appears twice in one supervisor's `init` child list is a compile-time error, **E2235**
`DuplicateChildId`, reported at the second occurrence. At run time, a child whose `id` is already held by a live actor
or supervisor (for example a child of another supervisor) is not started, and the supervisor's `init` fails with
`failure_reason` `:language_error`, as `spawn_registered` does when its name is taken.
Adding a child (`:add_child`) whose `id` is already held by a live actor or supervisor, and restarting a child whose
name another actor took between the child's end and its restart, are run-time errors with the same duplicate-child
indicator: the actor that asked for the add, or the supervisor doing the restart, fails with `failure_reason`
`(:explicit, :duplicate_child_id)`. No child is started under a name it does not hold.

#### 20.3.2 Actor Monitoring
```
monitor(target: actor_ref) -> monitor_ref   proc[concurrency]
demonitor(ref: monitor_ref) -> :ok          proc[concurrency]
```

Monitors are specified in §15.4.8.6, §15.4.8.7 and §15.4.8.8. When the target ends, the monitoring actor receives `(:down, monitor_ref, actor_ref, failure_reason)`. Links (`link`, `unlink`) are specified in §15.4.8.5.

**Implementation status (2026-11-29).** `monitor`, `demonitor`, `link` and `unlink` are implemented on all five targets (details in §15.4.8.5 and §15.4.8.6).

### 20.4 Networking

Networking is not part of the Silica language. There are no built-in network types, operations, namespaces or runtime support for it. A program that needs sockets, TCP, UDP or any other network access reaches the host's networking through the Foreign Function Interface, Fifi (§26.3), exactly as it reaches any other foreign library: the foreign calls run inside guarded regions in dangerous actors (§15.4.13), and carry the effects the wrapper declares, which for network access include `network_io` (§9). The section number is kept so that existing references resolve; it has no further content.

Transport is part of the language even though sockets are not: the preparation of values for a link, the
wire protocols and the carrier contract are defined in §16.4 and shipped with the compiler. A new wire
protocol or carrier is an addition to this specification and to the compiler, never a program library.

## 21. Architecture-Specific Modules

### 21.0 Feature Detection and Capabilities

Silica provides runtime capability detection for optional AArch64 hardware features. Programs that use optional features must check availability at runtime before use.

#### 21.0.1 Capability Query Functions

The runtime provides functions to query AArch64 hardware capabilities:

```
// Query SVE/SVE2 availability
has_sve() -> boolean
has_sve2() -> boolean

// Query NEON availability
has_neon() -> boolean

// Query Memory Tagging Extensions availability
has_mte() -> boolean

// Query Pointer Authentication availability
has_pac() -> boolean

// Query Apple-specific features
has_amx() -> boolean  // Apple Matrix Engine
```

**Capability Detection Mechanism:**

The runtime detects CPU features using AArch64 system registers:

- **ID_AA64PFR0_EL1** (Processor Feature Register 0): Contains feature bits for SVE, PAC, and other architectural features
- **ID_AA64PFR1_EL1** (Processor Feature Register 1): Contains additional feature bits
- **ID_AA64ZFR0_EL1** (SVE Feature Register 0): Contains SVE-specific feature information
- **ID_AA64MMFR0_EL1** (Memory Model Feature Register 0): Contains MTE feature bits
- **ID_AA64MMFR1_EL1** (Memory Model Feature Register 1): Contains additional memory model features

For detailed information about system register access patterns, privilege requirements, and fallback strategies, see Section 21.0.2 (AArch64 System Register Access).

**Runtime Feature Detection:**

Feature detection occurs during program initialization:

1. **Startup Detection**: Runtime queries system registers at program startup to determine available features
2. **Feature Caching**: Detected features are cached for the lifetime of the program
3. **Privilege Requirements**: Feature detection requires appropriate privilege level (typically EL1 or EL0 with kernel support)
4. **Fallback Mechanisms**: If register access fails, features are assumed unavailable (fail-safe behavior)

**Graceful Degradation:**

Programs using optional features must check availability:

```silica
use arch.sve

fn vector_operation(data: *int32, len: int) -> atom proc[mem(normal)] {
    case has_sve() of {
        true -> {
            pred: Pred <- sve.create_pred_true(len);
            vec: VecInt32 <- sve.load_vector_int32(data, Some(pred));
            // ... SVE operations ...
            :ok
        };
        false -> {
            // Fallback to scalar operations
            // ... scalar implementation ...
            :ok
        }
    }
}
```

**Compile-Time vs Runtime Availability:**

- **Compile-Time**: Compiler assumes all optional features may be available and generates code accordingly
- **Runtime**: Programs must check feature availability before using optional features
- **Error Handling**: Attempting to use unavailable features results in runtime errors

**Feature Requirements:**

- **SVE/SVE2**: Optional - programs using SVE must check `has_sve()` or `has_sve2()` before use
- **NEON**: Optional - programs using NEON must check `has_neon()` before use (though NEON is widely available on AArch64)
- **MTE**: Optional - programs using MTE must check `has_mte()` before use
- **PAC**: Optional - programs using PAC must check `has_pac()` before use
- **AMX**: Optional and Apple-specific - programs using AMX must check `has_amx()` before use

**Cross-References:**
- See Section 21.0.2 (AArch64 System Register Access) for system register access patterns and privilege requirements
- See Section 21.0.3 (SVE2-Specific Feature Detection) for SVE2 feature detection details
- See Section 21.1 (SVE) for SVE-specific feature requirements
- See Section 21.2 (NEON) for NEON-specific feature requirements
- See Section 21.3 (MTE) for MTE-specific feature requirements
- See Section 21.4 (PAC) for PAC-specific feature requirements
- See Section 21.5 (Apple Silicon Extensions) for Apple-specific feature requirements

#### 21.0.2 AArch64 System Register Access

AArch64 system registers are accessed at different privilege levels, and Silica's runtime must handle both direct access (when available) and fallback strategies (when direct access requires higher privileges).

**AArch64 Privilege Levels:**

AArch64 defines four exception levels (EL0 through EL3) that control access to system registers:

- **EL0 (User Mode)**: Lowest privilege level, limited system register access
- **EL1 (Kernel Mode)**: Operating system kernel level, full system register access
- **EL2 (Hypervisor Mode)**: Virtualization hypervisor level
- **EL3 (Secure Monitor Mode)**: Highest privilege level, secure monitor

**System Register Access Requirements:**

Different system registers require different privilege levels:

| Register | Required EL | Purpose | Direct Access Available |
|----------|-------------|---------|------------------------|
| `MAIR_EL1` | EL1 | Memory Attribute Indirection | No (kernel configures) |
| `MPIDR_EL1` | EL1 | Multiprocessor Affinity | No (via system calls) |
| `CLIDR_EL1` | EL1 | Cache Level ID | No (via system calls) |
| `CCSIDR_EL1` | EL1 | Cache Size ID | No (via system calls) |
| `ID_AA64PFR0_EL1` | EL1 | Processor Feature Register 0 | No (via system calls) |
| `ID_AA64PFR1_EL1` | EL1 | Processor Feature Register 1 | No (via system calls) |
| `ID_AA64ZFR0_EL1` | EL1 | SVE Feature Register | No (via system calls) |
| `ID_AA64MMFR0_EL1` | EL1 | Memory Model Feature Register 0 | No (via system calls) |
| `ID_AA64MMFR1_EL1` | EL1 | Memory Model Feature Register 1 | No (via system calls) |
| `ZCR_EL1` | EL1 | SVE Control Register | No (via system calls) |
| `MIDR_EL1` | EL1 | Main ID Register | No (via system calls) |

**User-Space Access Patterns:**

Silica runtime runs in user space (EL0) and cannot directly access EL1 registers. Instead, it uses:

1. **Kernel-Provided Interfaces**: 
   - `/proc/cpuinfo` for CPU topology and feature information
   - `/sys/devices/system/cpu/` (sysfs) for detailed CPU and cache information
   - `/sys/devices/system/node/` (sysfs) for NUMA topology

2. **System Calls**:
   - `sched_getaffinity()` for CPU affinity queries
   - `getcpu()` for current CPU identification
   - `pthread_getaffinity_np()` for thread affinity
   - `numa_available()` and `numa_node_of_cpu()` for NUMA queries

3. **Library Functions**:
   - POSIX and Linux-specific APIs for hardware feature detection
   - Architecture-specific libraries (e.g., libnuma for NUMA)

**Fallback Strategies:**

When direct register access is unavailable, the runtime uses fallback mechanisms:

- **Kernel Interface Queries**: Query `/proc/cpuinfo` and sysfs interfaces for hardware information
- **System Call Fallbacks**: Use system calls and library functions to query hardware capabilities
- **Conservative Defaults**: Assume single-core configuration, uniform cache hierarchy, and disabled optional features until proven available

**Register Usage Throughout Specification:**

The following sections reference specific system registers:

- **Section 12.1.1.1** (MAIR_EL1 Memory Attribute Mapping): Uses `MAIR_EL1` for memory attribute configuration
- **Section 15.1.2.1** (AArch64 Runtime Integration): Uses `MPIDR_EL1`, `CLIDR_EL1`, `CCSIDR_EL1` for CPU topology detection
- **Section 21.0.1** (Capability Query Functions): Uses `ID_AA64PFR0_EL1`, `ID_AA64PFR1_EL1`, `ID_AA64ZFR0_EL1`, `ID_AA64MMFR0_EL1`, `ID_AA64MMFR1_EL1` for feature detection
- **Section 21.1.3.1** (SVE Runtime Behavior): Uses `ID_AA64ZFR0_EL1` and `ZCR_EL1` for SVE configuration

**Cross-References:**
- See Section 12.1.1.1 (MAIR_EL1 Memory Attribute Mapping) for memory attribute register usage
- See Section 15.1.2.1 (AArch64 Runtime Integration) for topology register usage
- See Section 21.0.1 (Capability Query Functions) for feature detection register usage
- See Section 26.1.5 (System Register Access Patterns and Privilege Levels) for additional access pattern details

#### 21.0.3 SVE2-Specific Feature Detection

SVE2 extends SVE with additional instructions and capabilities. The runtime provides detailed SVE2 feature detection beyond the basic `has_sve2()` check.

**SVE2 Feature Register Queries:**

SVE2 capabilities are detected via `ID_AA64ZFR0_EL1` (SVE Feature Register 0):

```
// Query SVE2-specific features
has_sve2_bf16() -> boolean        // BFloat16 support
has_sve2_i8mm() -> boolean        // Int8 matrix multiplication
has_sve2_f32mm() -> boolean       // Float32 matrix multiplication
has_sve2_f64mm() -> boolean       // Float64 matrix multiplication
has_sve2_sme() -> boolean         // Scalable Matrix Extension (SME)
```

**SVE2 Feature Detection Mechanism:**

The runtime queries `ID_AA64ZFR0_EL1` register bits:

- **BFloat16 Support** (`ID_AA64ZFR0_EL1.BF16`): Indicates BFloat16 arithmetic support
- **Int8 Matrix Operations** (`ID_AA64ZFR0_EL1.I8MM`): Indicates Int8 matrix multiplication support
- **Float32 Matrix Operations** (`ID_AA64ZFR0_EL1.F32MM`): Indicates Float32 matrix multiplication support
- **Float64 Matrix Operations** (`ID_AA64ZFR0_EL1.F64MM`): Indicates Float64 matrix multiplication support
- **SME Support** (`ID_AA64PFR1_EL1.SME`): Indicates Scalable Matrix Extension support

**Runtime Detection Process:**

1. **SVE2 Base Check**: First checks `has_sve2()` to ensure SVE2 is available
2. **Feature-Specific Checks**: Queries `ID_AA64ZFR0_EL1` for specific SVE2 extensions
3. **Feature Caching**: Detected SVE2 features are cached for program lifetime
4. **Fallback Behavior**: If feature-specific checks fail, assumes feature unavailable

**SVE2 Feature Usage:**

Programs should check for specific SVE2 features before use:

```silica
use arch.sve

fn matrix_operation(data: *int8, len: int) -> atom proc[mem(normal)] {
    case (has_sve2() and has_sve2_i8mm(), has_sve()) of {
        (true, _: boolean) -> {
            // Use SVE2 Int8 matrix multiplication
            // ... SVE2 I8MM operations ...
            :ok
        };
        (false, true) -> {
            // Fallback to SVE operations
            // ... SVE operations ...
            :ok
        };
        (false, false) -> {
            // Fallback to scalar operations
            // ... scalar implementation ...
            :ok
        }
    }
}
```

**SVE vs SVE2 Fallback Strategy:**

When SVE2 features are unavailable:

1. **SVE2 → SVE Fallback**: If SVE2-specific features unavailable, fall back to SVE equivalents
2. **SVE → Scalar Fallback**: If SVE unavailable, fall back to scalar operations
3. **Graceful Degradation**: Programs continue to function with reduced performance

**SVE2 Extension Availability:**

SVE2 extensions have varying availability:

- **BFloat16**: Available on some SVE2 implementations (e.g., Neoverse V2)
- **Int8 Matrix Operations**: Available on some SVE2 implementations
- **Float32/Float64 Matrix Operations**: Available on some SVE2 implementations
- **SME**: Separate extension, requires `has_sve2_sme()` check

**Cross-References:**
- See Section 21.1 (SVE) for SVE base feature requirements
- See Section 21.0.1 (Capability Query Functions) for basic feature detection

### 21.1 SVE (Scalable Vector Extension)

#### 21.1.1 Vector Types
```
module arch.sve {

    // Concrete SVE vector types (no generics)
    pub type VecInt8       // Scalable vector of int8
    pub type VecInt16      // Scalable vector of int16
    pub type VecInt32      // Scalable vector of int32
    pub type VecInt64      // Scalable vector of int64
    pub type VecFloat16    // Scalable vector of float16
    pub type VecFloat32    // Scalable vector of float32
    pub type VecFloat64    // Scalable vector of float64
    pub type VecBoolean       // Scalable boolean vector
    pub type Pred          // predicate mask for conditional operations

    // Marker trait for SVE-supported element types is defined in vecelement.silica (stdlib)
    // with: impl int8; impl int16; impl int32; impl int64; impl float16; impl float32; impl float64;
}
```

**Note**: Silica uses concrete vector types rather than generic types. Each element type has its own vector type (e.g., `VecInt8` for `int8` elements, `VecInt32` for `int32` elements). The `VecElement` trait marks types that can be used as SVE vector elements.

#### 21.1.2 Vector Operations
```
module arch.sve {

    // Concrete load/store operations for each vector type
    pub fn load_vector_int32(ptr: *int32, pred: OptionPred) -> VecInt32
    pub fn store_vector_int32(ptr: *int32, vec: VecInt32, pred: OptionPred) -> atom
    pub fn add_vectors_int32(a: VecInt32, b: VecInt32) -> VecInt32
    pub fn mul_vectors_int32(a: VecInt32, b: VecInt32) -> VecInt32
    
    // Repeat for other types: int8, int16, int64, float16, float32, float64
    pub fn load_vector_int8(ptr: *int8, pred: OptionPred) -> VecInt8
    pub fn load_vector_int64(ptr: *int64, pred: OptionPred) -> VecInt64
    pub fn load_vector_float32(ptr: *float32, pred: OptionPred) -> VecFloat32
    // ... (similar for all element types)

    // Predicate operations
    pub fn create_pred_true(len: int) -> Pred
    pub fn create_pred_from_mask(mask: VecBoolean) -> Pred
    pub fn test_any_true(pred: Pred) -> boolean
    pub fn test_all_true(pred: Pred) -> boolean
}
```

**Note**: All SVE vector operations are pure runtime functions (no effects required). All vector operations use concrete types. For each element type, there are corresponding operations (e.g., `load_vector_int32` for `VecInt32`, `load_vector_float32` for `VecFloat32`). 

The `OptionPred` type is a variant type (not a generic) defined as `OptionPred = Some(Pred) | None`. This allows SVE operations to work with optional predicates - when `Some(pred)` is provided, only elements where the predicate is true are processed; when `None` is provided, all elements are processed.

#### 21.1.2.1 SVE Code Generation Strategy

The compiler generates AArch64 SVE instructions for vector and predicate operations. This section describes the code generation strategy for SVE operations.

**Register Allocation:**

AArch64 SVE provides:
- **Vector Registers**: Z0-Z31 (32 scalable vector registers, 128-2048 bits each)
- **Predicate Registers**: P0-P15 (16 predicate registers, scalable width matching vector length)

**Predicate Register Allocation:**

Predicate operations use predicate registers (P0-P15):

```silica
pred: Pred <- sve.create_pred_true(len)
```

Generated code:
```assembly
// create_pred_true(len) generates:
MOV   X0, len              // Load length to general register
WHILELT P0.B, XZR, X0      // Generate predicate: P0 = (0..len-1) < len
```

**Predicate Operation Code Generation:**

**create_pred_true(len):**
```assembly
// Generates WHILELT instruction
WHILELT P0.B, XZR, X0      // P0 = active elements for length len
```

**create_pred_from_mask(mask: VecBoolean):**
```assembly
// Converts VecBoolean vector to predicate
MOV    Z0, mask            // Load boolean vector
CMPNE  P0.B, Z0/Z, #0      // Generate predicate from non-zero elements
```

**test_any_true(pred: Pred):**
```assembly
// Tests if any predicate bit is set
PTEST  P0, P0.B            // Test predicate
CSET   W0, NE               // Set result if any bit is true
```

**test_all_true(pred: Pred):**
```assembly
// Tests if all predicate bits are set
PTEST  P0, P0.B            // Test predicate
CSET   W0, EQ               // Set result if all bits are true
```

**Vector Register Allocation:**

Vector operations use vector registers (Z0-Z31):

```silica
vec: VecInt32 <- sve.load_vector_int32(ptr, Some(pred))
```

Generated code:
```assembly
// load_vector_int32 with predicate
LD1W   {Z0.S}, P0/Z, [X0]  // Load int32 vector with predicate P0
```

**Register Pressure Considerations:**

The compiler manages register pressure for SVE operations:

1. **Predicate Registers**: P0-P15 (16 registers) - typically sufficient for nested loops
2. **Vector Registers**: Z0-Z31 (32 registers) - compiler allocates based on live ranges
3. **Spilling Strategy**: When register pressure is high, compiler spills to stack using `STR/STP` instructions
4. **Predicate Spilling**: Predicate registers can be spilled to general-purpose registers or stack

**Interaction Between Vector and Predicate Registers:**

Predicate registers control vector operations:

```silica
// Conditional vector operation
vec: VecInt32 <- sve.load_vector_int32(ptr, Some(pred))
```

Generated code:
```assembly
LD1W   {Z0.S}, P0/Z, [X0]  // P0 controls which elements are loaded
                          // Elements where P0 is false are set to zero
```

**Code Generation Examples:**

**Example 1: Simple Vector Load**
```silica
vec: VecInt32 <- sve.load_vector_int32(ptr, None)
```

Generated code:
```assembly
MOV    P0.B, #-1           // All-true predicate (None case)
LD1W   {Z0.S}, P0/Z, [X0]  // Load all elements
```

**Example 2: Predicated Vector Load**
```silica
pred: Pred <- sve.create_pred_true(len)
vec: VecInt32 <- sve.load_vector_int32(ptr, Some(pred))
```

Generated code:
```assembly
WHILELT P0.B, XZR, X1      // Generate predicate for length
LD1W   {Z0.S}, P0/Z, [X0]  // Load with predicate
```

**Example 3: Vector Arithmetic**
```silica
result: VecInt32 <- sve.add_vectors_int32(a, b)
```

Generated code:
```assembly
ADD    Z0.S, Z0.S, Z1.S    // Vector addition (Z0 = a, Z1 = b)
```

**Cross-References:**
- See Section 27.1.1 (Region-Aware Code Generation) for register allocation strategies
- See Section 21.1.3.1 (SVE Runtime Behavior) for vector length runtime behavior

#### 21.1.3 Scalable Width
SVE vectors automatically scale with hardware vector length:

```
use module arch.sve

fn vector_add(a: *int32, b: *int32, len: int) -> atom proc[] {
    pred: Pred <- sve.create_pred_true(len)
    pred_opt: OptionPred <- Some(pred)
    va: VecInt32 <- sve.load_vector_int32(a, pred_opt)
    vb: VecInt32 <- sve.load_vector_int32(b, pred_opt)
    result: VecInt32 <- sve.add_vectors_int32(va, vb)
    sve.store_vector_int32(a, result, pred_opt)  // a = a + b
}
```

**Note**: All operations use concrete types (`VecInt32`, `OptionPred`, etc.). Type inference occurs at compile time.

#### 21.1.3.1 SVE Runtime Behavior

SVE vectors have scalable width determined at runtime based on hardware capabilities. The runtime queries and manages vector length throughout program execution.

**Vector Length Query:**

The runtime provides functions to query SVE vector length:

```
// Query vector length in bytes (VL_B)
get_sve_vector_length_bytes() -> int

// Query vector length in bits (VL_B * 8)
get_sve_vector_length_bits() -> int

// Query number of elements for a specific type
get_sve_elements_int32() -> int  // Returns VL_B / 4 for int32
get_sve_elements_int64() -> int  // Returns VL_B / 8 for int64
get_sve_elements_float32() -> int  // Returns VL_B / 4 for float32
```

**Vector Length Characteristics:**

- **Hardware-Dependent**: Vector length is determined by hardware (typically 128, 256, 512, or 1024 bits)
- **Runtime Constant**: Vector length is constant for the lifetime of the program (queried once at startup)
- **Element Count**: Number of elements per vector depends on element size:
  - `int8`: `VL_B` elements
  - `int16`: `VL_B / 2` elements
  - `int32`: `VL_B / 4` elements
  - `int64`: `VL_B / 8` elements
  - `float32`: `VL_B / 4` elements
  - `float64`: `VL_B / 8` elements

**Predicate Handling:**

SVE predicates (`Pred` type) are scalable masks that match the vector length:

```
// Create predicate for all elements
create_pred_true(len: int) -> Pred

// Create predicate from boolean vector
create_pred_from_mask(mask: VecBoolean) -> Pred

// Test predicate conditions
test_any_true(pred: Pred) -> boolean  // Returns true if any element is active
test_all_true(pred: Pred) -> boolean  // Returns true if all elements are active
```

**Predicate Semantics:**

- **Predicate Width**: Predicates have the same width as vectors (one bit per vector element)
- **Active Elements**: Elements where predicate bit is `1` are processed
- **Inactive Elements**: Elements where predicate bit is `0` are not modified (for stores) or set to zero (for some operations)
- **Predicate Operations**: All SVE operations respect predicates - only active elements are processed

**Scalable Vector Operations:**

All SVE vector operations automatically adapt to hardware vector length:

```
// Load operation processes VL_B / sizeof(T) elements
load_vector_int32(ptr: *int32, pred: OptionPred) -> VecInt32

// Arithmetic operations process all active elements
add_vectors_int32(a: VecInt32, b: VecInt32) -> VecInt32

// Store operation writes only active elements (per predicate)
store_vector_int32(ptr: *int32, vec: VecInt32, pred: OptionPred) -> atom
```

**Interaction with Fixed-Size Buffers:**

When working with fixed-size buffers (`buf(R, Space, T, N)`), SVE operations handle remainder elements:

```
fn process_buffer(buf: buf(R, normal, int32, 100), len: int) -> atom proc[mem(normal)] {
    elements_per_vector: int <- get_sve_elements_int32();
    full_vectors: int <- len / elements_per_vector;
    remainder: int <- len % elements_per_vector;
    process_full_vectors(buf, 0, full_vectors, elements_per_vector);
    case remainder > 0 of {
        false -> :ok;
        true -> {
            remainder_pred: Pred <- create_pred_true(remainder);
            vec: VecInt32 <- sve.load_vector_int32(&buf[full_vectors * elements_per_vector], Some(remainder_pred));
            // ... process remainder ...
            :ok
        }
    }
}

fn process_full_vectors(buf: buf(R, normal, int32, 100), i: int, count: int, elems: int) -> atom proc[mem(normal)] {
    case i < count of {
        false -> :ok;
        true -> {
            offset: int <- i * elems;
            vec: VecInt32 <- sve.load_vector_int32(&buf[offset], Some(create_pred_true(elems)));
            // ... process vector ...
            process_full_vectors(buf, i + 1, count, elems)
        }
    }
}
```

**Runtime Vector Length Detection:**

At program startup, the runtime:

1. **Hardware Detection**: Checks `ID_AA64ZFR0_EL1` register for SVE support
2. **Vector Length Query**: Reads `ZCR_EL1.LEN` to determine maximum vector length
3. **Vector Length Configuration**: Configures `ZCR_EL1` to enable SVE with desired vector length
4. **Predicate Length**: Sets predicate length to match vector length
5. **Runtime Constants**: Caches vector length values for efficient queries

**SVE Register Specifications:**

**ID_AA64ZFR0_EL1 (AArch64 SVE Feature Register 0):**

The `ID_AA64ZFR0_EL1` register provides information about SVE feature support:

```
ID_AA64ZFR0_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:60 │ 59:56 │ 55:52 │ 51:48 │ 47:44 │ 43:40 │ 39:36 │ 35:32 │
│ SVEVer│ F64MM │ F32MM │ I8MM  │ SM4   │ SM3   │ SHA3  │ BF16  │
└─────────────────────────────────────────────────────────────┘
┌─────────────────────────────────────────────────────────────┐
│ 31:28 │ 27:24 │ 23:20 │ 19:16 │ 15:12 │ 11:8  │ 7:4   │ 3:0   │
│ BitPerm│ BF16  │ AES   │ SVE2  │ SVE   │ Reserved │ Reserved │ Reserved │
└─────────────────────────────────────────────────────────────┘
```

**Key Fields:**

- **SVE [3:0]**: SVE architecture version (0x1 = SVE supported)
- **SVE2 [19:16]**: SVE2 architecture version (0x1 = SVE2 supported)
- **F64MM [59:56]**: F64MM (64-bit floating-point matrix multiplication) support
- **F32MM [55:52]**: F32MM (32-bit floating-point matrix multiplication) support
- **I8MM [51:48]**: I8MM (8-bit integer matrix multiplication) support

**SVE Detection Pseudocode:**

```pseudocode
// Read ID_AA64ZFR0_EL1 register
MRS ID_AA64ZFR0_EL1, ID_AA64ZFR0_EL1

// Check if SVE is supported (bits [3:0] != 0)
if (ID_AA64ZFR0_EL1[3:0] != 0) then
    SVE_SUPPORTED = true
    SVE_VERSION = ID_AA64ZFR0_EL1[3:0]
    
    // Check SVE2 support (bits [19:16] != 0)
    if (ID_AA64ZFR0_EL1[19:16] != 0) then
        SVE2_SUPPORTED = true
        SVE2_VERSION = ID_AA64ZFR0_EL1[19:16]
    end if
else
    SVE_SUPPORTED = false
    // SVE not available, fall back to NEON
end if
```

**ZCR_EL1 (SVE Control Register for EL1):**

The `ZCR_EL1` register controls SVE vector length configuration:

```
ZCR_EL1 Register Layout:
┌─────────────────────────────────────────────────────────────┐
│ 63:4  │ 3:0 │
│ Reserved│ LEN │
└─────────────────────────────────────────────────────────────┘
```

**LEN Field (bits [3:0]):**

The LEN field specifies the maximum vector length:

| LEN Value | Vector Length (bits) | Vector Length (bytes) | Description |
|-----------|---------------------|----------------------|-------------|
| 0b0000 | 128 | 16 | Minimum vector length (always supported) |
| 0b0001 | 256 | 32 | 256-bit vectors |
| 0b0010 | 512 | 64 | 512-bit vectors |
| 0b0011 | 1024 | 128 | 1024-bit vectors |
| 0b0100 | 2048 | 256 | 2048-bit vectors (future) |
| 0b0101-0b1111 | Reserved | - | Reserved for future use |

**Vector Length Configuration:**

The runtime configures SVE vector length as follows:

```pseudocode
// Read current ZCR_EL1 configuration
MRS ZCR_EL1, ZCR_EL1

// Query maximum supported vector length
MAX_LEN = ZCR_EL1[3:0]

// Configure vector length (use maximum supported)
// This enables SVE and sets vector length
ZCR_EL1[3:0] = MAX_LEN

// Write ZCR_EL1 register
MSR ZCR_EL1, ZCR_EL1

// Vector length is now configured
// VL_B (vector length in bytes) = 16 * (2^MAX_LEN)
VL_B = 16 * (1 << MAX_LEN)
```

**Vector Length Query Functions:**

The runtime provides functions to query configured vector length:

```pseudocode
// Query vector length in bytes
function get_sve_vector_length_bytes() -> int:
    // Read ZCR_EL1.LEN
    MRS ZCR_EL1, ZCR_EL1
    LEN = ZCR_EL1[3:0]
    // Return VL_B = 16 * (2^LEN)
    return 16 * (1 << LEN)

// Query vector length in bits
function get_sve_vector_length_bits() -> int:
    return get_sve_vector_length_bytes() * 8

// Query number of elements for int32
function get_sve_elements_int32() -> int:
    VL_B = get_sve_vector_length_bytes()
    // int32 is 4 bytes, so elements = VL_B / 4
    return VL_B / 4
```

**Hardware Constraints:**

- **Minimum Vector Length**: All SVE implementations support at least 128-bit vectors (LEN=0)
- **Maximum Vector Length**: Hardware-dependent, determined by reading ZCR_EL1.LEN
- **Vector Length Granularity**: Vector length must be a multiple of 128 bits
- **Runtime Constant**: Vector length cannot be changed after program startup
- **Per-Core Configuration**: ZCR_EL1 is per-core, but Silica runtime ensures consistent configuration across all cores

**SVE2 Feature Support:**

SVE2 extends SVE with additional features. The runtime detects SVE2 support and exposes SVE2-specific features:

**SVE2 Detection:**

```pseudocode
// Read SVE feature register
MRS ID_AA64ZFR0_EL1, ID_AA64ZFR0_EL1
SVE2_FIELD = ID_AA64ZFR0_EL1[19:16]

// Check SVE2 support
if SVE2_FIELD != 0:
    SVE2_SUPPORTED = true
    SVE2_VERSION = SVE2_FIELD
else:
    SVE2_SUPPORTED = false
end if
```

**SVE2 Features Exposed:**

When SVE2 is supported, Silica exposes the following SVE2-specific features:

- **SVE2 Crypto Extensions**: Hardware-accelerated cryptographic operations (if supported via `ID_AA64ZFR0_EL1` crypto fields)
- **SVE2 Bitwise Operations**: Enhanced bitwise manipulation operations
- **SVE2 Integer Operations**: Additional integer arithmetic operations
- **SVE2 Permutation Operations**: Advanced data permutation and rearrangement operations

**Hardware Variation:**

Different AArch64 implementations may have varying SVE/SVE2 support:

- **SVE Only**: Some implementations support SVE but not SVE2
- **SVE2 Full**: Some implementations support full SVE2 feature set
- **SVE2 Partial**: Some implementations support SVE2 with limited feature subsets
- **Vector Length Variation**: Maximum vector length varies (128, 256, 512, or 1024 bits)

**Fallback Strategy:**

If SVE is not available:
- The runtime falls back to NEON (fixed-width SIMD) operations
- SVE vector types are emulated using NEON 128-bit vectors
- Scalable operations are implemented using fixed-width NEON operations with loop unrolling

**Vector Length Constraints:**

- **Minimum**: 128 bits (16 bytes) - all SVE implementations support at least 128-bit vectors
- **Maximum**: Hardware-dependent (typically 256, 512, or 1024 bits)
- **Granularity**: Vector length must be a multiple of 128 bits
- **Runtime Limit**: Program cannot change vector length after startup

**Vector Length Change Behavior:**

SVE vector length is determined at program startup and remains constant throughout program execution. However, programs must handle scenarios where vector length may vary between different program runs or different hardware platforms.

**Vector Length Stability:**

Once a program starts, the vector length is fixed:

- **Startup Configuration**: Vector length is configured once at program startup via `ZCR_EL1.LEN`
- **Runtime Constant**: Vector length does not change during program execution
- **Per-Program**: Each program instance has its own vector length configuration
- **Cross-Core Consistency**: All cores in a program use the same vector length (runtime ensures consistency)

**Vector Length Variation Between Runs:**

Different program runs may have different vector lengths:

- **Hardware Variation**: Different hardware platforms may support different maximum vector lengths
- **OS Configuration**: Operating system may configure different vector lengths for different programs
- **Runtime Detection**: Program must query vector length at runtime, not assume a specific value
- **Adaptive Code**: Programs should be written to adapt to any supported vector length

**Handling Variable Vector Lengths:**

Programs must be written to handle variable vector lengths gracefully:

```silica
use module arch.sve

fn adaptive_vector_processing(data: *int32, len: int) -> atom proc[mem(normal)] {
    elements_per_vector: int <- get_sve_elements_int32();
    full_vectors: int <- len / elements_per_vector;
    remainder: int <- len % elements_per_vector;
    process_vectors(data, 0, full_vectors, elements_per_vector);
    process_remainder(data, full_vectors, elements_per_vector, remainder)
}

fn process_vectors(data: *int32, i: int, count: int, elems: int) -> atom proc[mem(normal)] {
    case i < count of {
        false -> :ok;
        true -> {
            offset: int <- i * elems;
            vec: VecInt32 <- sve.load_vector_int32(&data[offset], Some(create_pred_true(elems)));
            // ... process vector ...
            process_vectors(data, i + 1, count, elems)
        }
    }
}

fn process_remainder(data: *int32, full_vectors: int, elems: int, remainder: int) -> atom proc[mem(normal)] {
    case remainder > 0 of {
        false -> :ok;
        true -> {
            remainder_pred: Pred <- create_pred_true(remainder);
            vec: VecInt32 <- sve.load_vector_int32(&data[full_vectors * elems], Some(remainder_pred));
            // ... process remainder ...
            :ok
        }
    }
}
```

**Vector Length Query Performance:**

Querying vector length has minimal overhead:

- **Cached Value**: Runtime caches vector length at startup, queries are O(1) lookups
- **No Register Access**: Queries do not require reading `ZCR_EL1` register (cached value used)
- **Fast Lookup**: Vector length queries typically take < 1 cycle (cached value access)

**Vector Length Impact on Program Behavior:**

Vector length affects program behavior in predictable ways:

- **Element Count**: Number of elements processed per vector operation scales with vector length
- **Remainder Handling**: Remainder size varies with vector length (smaller remainders for larger vectors)
- **Performance**: Larger vector lengths provide better performance for data-parallel operations
- **Memory Alignment**: Programs should align data to vector length boundaries for optimal performance

**Vector Length Change Detection:**

Programs can detect if vector length changes between runs:

```silica
use module arch.sve

// Store expected vector length (from previous run or configuration)
expected_elements: int <- 16;  // Expected elements per vector

fn check_vector_length() -> boolean proc[] {
    actual_elements: int <- get_sve_elements_int32();
    case actual_elements != expected_elements of {
        true -> false;
        false -> true
    }
}
```

**Vector Length Adaptation Strategies:**

Programs should use adaptive strategies to handle variable vector lengths:

- **Runtime Query**: Always query vector length at runtime, never assume a specific value
- **Dynamic Calculation**: Calculate element counts and remainders dynamically based on queried vector length
- **Predicate-Based Remainder**: Use predicates to handle remainder elements regardless of remainder size
- **Cache-Aware Alignment**: Align data to vector length boundaries for optimal cache performance

**Vector Length Performance Characteristics:**

| Vector Length | Elements (int32) | Performance Impact | Cache Alignment | Remainder Handling |
|--------------|-----------------|-------------------|----------------|-------------------|
| 128 bits | 4 elements | Baseline | 16-byte aligned | Common (small vectors) |
| 256 bits | 8 elements | ~2x improvement | 32-byte aligned | Less common |
| 512 bits | 16 elements | ~4x improvement | 64-byte aligned (cache line) | Rare |
| 1024 bits | 32 elements | ~8x improvement | 128-byte aligned | Very rare |

**Performance Characteristics:**

- **Vectorization Efficiency**: Larger vector lengths provide better performance for data-parallel operations
- **Predicate Overhead**: Predicate operations have minimal overhead (hardware-supported)
- **Remainder Handling**: Processing remainder elements requires additional predicate operations
- **Cache Effects**: Vector operations benefit from cache line alignment (64-byte cache lines)
- **Vector Length Scaling**: Performance scales approximately linearly with vector length for data-parallel workloads

**Example: Vector Length Query**

```silica
use module arch.sve

fn demonstrate_vector_length() -> atom proc[] {
    // Query vector length (runtime values, not compile-time constants)
    vl_bytes: int <- get_sve_vector_length_bytes();
    vl_bits: int <- get_sve_vector_length_bits();
    elements_int32: int <- get_sve_elements_int32();
    
    // Use vector length for processing
    // elements_int32 elements are processed per vector operation
    // Program adapts to any supported vector length
}
```

**Cross-References:**
- See Section 21.0.1 (Capability Query Functions) for SVE feature detection
- See Section 21.1.1 (Vector Types) for SVE vector type definitions
- See Section 21.1.2 (Vector Operations) for SVE operation semantics
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for memory alignment requirements

### 21.2 NEON (Fixed-Width SIMD)

#### 21.2.1 Fixed-Width Vectors
```
module arch.neon {

    // Concrete NEON vector types (no generics)
    pub type Vec128Int8    // 128-bit vector of int8
    pub type Vec128Int16   // 128-bit vector of int16
    pub type Vec128Int32   // 128-bit vector of int32
    pub type Vec128Int64   // 128-bit vector of int64
    pub type Vec128Float32 // 128-bit vector of float32
    pub type Vec128Boolean    // 128-bit boolean vector
    pub type Vec64Int8     // 64-bit vector of int8 (limited use)
    pub type Vec64Int16    // 64-bit vector of int16 (limited use)
    pub type Vec64Int32    // 64-bit vector of int32 (limited use)
    pub type Vec64Float32  // 64-bit vector of float32 (limited use)

    // Marker trait for NEON-supported element types is defined in vec128element.silica (stdlib)
    // with: impl int8; impl int16; impl int32; impl int64; impl float32;
}
```

**Note**: Silica uses concrete NEON vector types rather than generic types. Each element type has its own vector type (e.g., `Vec128Int8` for 128-bit vectors of `int8` elements). The `Vec128Element` trait marks types that can be used as NEON vector elements.

#### 21.2.2 NEON Operations
```
module arch.neon {

    // Concrete operations for each vector type
    pub fn load_128_int32(ptr: *int32) -> Vec128Int32
    pub fn store_128_int32(ptr: *int32, vec: Vec128Int32) -> atom
    pub fn add_128_int32(a: Vec128Int32, b: Vec128Int32) -> Vec128Int32
    pub fn mul_128_int32(a: Vec128Int32, b: Vec128Int32) -> Vec128Int32
    
    // Repeat for other types: int8, int16, int64, float32
    pub fn load_128_int8(ptr: *int8) -> Vec128Int8
    pub fn load_128_float32(ptr: *float32) -> Vec128Float32
    // ... (similar for all element types)

    // Lane access (type-specific)
    pub fn extract_lane_128_int32(vec: Vec128Int32, lane: int) -> int32
    pub fn insert_lane_128_int32(vec: Vec128Int32, lane: int, value: int32) -> Vec128Int32
    // ... (similar for all element types)
}
```

**Note**: All NEON operations are pure runtime functions (no effects required). All NEON operations use concrete types. For each element type, there are corresponding operations (e.g., `load_128_int32` for `Vec128Int32`, `load_128_float32` for `Vec128Float32`).

### 21.3 Memory Tagging Extensions (MTE)

#### 21.3.1 Tagged Types and Trait
Memory Tagging Extensions (MTE) provide hardware-accelerated memory safety through tagged pointers. Types that can be used with MTE must implement the `tagged` trait.

```
// tagged.silica — marker trait for types that can be used with MTE
export trait Tagged;

// Example: declare impl for an inline struct type
impl { value: int64, next: int64 };
```

#### 21.3.2 Tagged Pointer Operations
Tagged pointer operations work with any type that implements the `tagged` trait. Since Silica does not support generics, separate functions are provided for each concrete type that implements the `tagged` trait:

```
// Allocate tagged pointer (type must implement tagged trait)
// For NodeData type (example):
alloc_tagged_nodedata(r: region(R, normal), size: int) -> ref(R, normal, NodeData) proc[mem(normal)]

// Free tagged pointer
free_tagged_nodedata(ptr: ref(R, normal, NodeData)) -> atom proc[mem(normal)]

// Tag operations
set_tag_nodedata(ptr: ref(R, normal, NodeData), tag: int) -> ref(R, normal, NodeData)
get_tag_nodedata(ptr: ref(R, normal, NodeData)) -> int
check_tag_nodedata(ptr: ref(R, normal, NodeData)) -> boolean
```

**Note**: For each type that implements the `tagged` trait, the compiler generates type-specific versions of these functions. The function names follow the pattern `alloc_tagged_<typename>`, `free_tagged_<typename>`, etc.

**Note**: The `tagged` trait can only be implemented for **inline** composite types (not for primitive types), with an explicit `impl tagged for …` in scope. This ensures type safety and prevents misuse of MTE features.

#### 21.3.3 MTE Runtime Integration

Memory Tagging Extensions (MTE) are always available in Silica. The runtime automatically checks MTE hardware support at program startup and enables MTE features throughout program execution.

**Runtime Initialization:**

At program startup, the runtime performs the following MTE initialization:

1. **Hardware Detection**: Check if MTE is supported via `ID_AA64PFR1_EL1.MTE` register
2. **MTE Enablement**: If supported, enable MTE via `TCO` (Tag Check Override) bit in `TCR_EL1` and configure tag allocation
3. **Tag Granularity**: Configure tag granularity (16-byte granules) via `TCR_EL1.TCMA0` and `TCR_EL1.TCMA1`
4. **Tag Allocation**: Initialize tag allocation via `GCR_EL1` (Tag Control Register)

**Hardware Variation and Limitations:**

Different AArch64 implementations may have varying MTE support:

- **Full MTE Support**: Some implementations support full 4-bit tagging (tags 0-15)
- **Limited MTE Support**: Some implementations may only support top-byte tagging (using only the top byte of the pointer, not all 4 tag bits)
- **Tag Storage**: Tag storage capacity may vary between implementations
- **Performance Characteristics**: MTE performance overhead varies by implementation (typically 1-5% for tag checking)

**Hardware Detection and Fallback:**

The runtime detects MTE capabilities at startup:

```pseudocode
// Read MTE feature register
MRS ID_AA64PFR1_EL1, ID_AA64PFR1_EL1
MTE_FIELD = ID_AA64PFR1_EL1[11:8]

// Check MTE support level
if MTE_FIELD == 0b0001:
    // MTE supported with full features
    MTE_SUPPORTED = true
    MTE_FULL_FEATURES = true
else if MTE_FIELD == 0b0010:
    // MTE supported with limited features (top-byte only)
    MTE_SUPPORTED = true
    MTE_FULL_FEATURES = false
else:
    // MTE not supported
    MTE_SUPPORTED = false
    // Fall back to software-based memory safety
end if
```

**Fallback Strategy:**

If MTE is not available or has limited support:
- The runtime falls back to software-based bounds checking
- Tagged pointer operations are emulated using software checks
- Memory safety is maintained through compiler-generated bounds checks

**Tag Allocation Semantics:**

When allocating tagged memory:

```
alloc_tagged_nodedata(r: region(R, normal), size: int) -> ref(R, normal, NodeData) proc[mem(normal)]
```

The runtime:
1. Allocates memory aligned to 16-byte boundaries (MTE tag granularity)
2. Generates a random 4-bit tag value (0-15) for the allocation
3. Stores the tag in the top 4 bits of the pointer (bits 56-59 on AArch64)
4. Initializes memory tags in the tag storage (separate from data memory)
5. Returns a tagged pointer with the allocation tag embedded

**Tag Checking Semantics:**

MTE hardware automatically validates tags on memory access. Tag checking occurs synchronously with memory operations and provides hardware-accelerated memory safety.

**Load Operations:**

When loading from a tagged pointer, hardware performs the following validation:

1. **Extract Pointer Tag**: Hardware extracts tag from pointer (bits 56-59)
2. **Read Memory Tag**: Hardware reads tag from tag storage (4 bits per 16-byte granule)
3. **Compare Tags**: Hardware compares pointer tag with memory tag
4. **Tag Match**: If tags match, load proceeds normally
5. **Tag Mismatch**: If tags mismatch, hardware generates tag fault

**Tag Checking Process:**

```pseudocode
function hardware_tag_check_load(pointer, address):
    // Extract pointer tag (bits 56-59)
    pointer_tag = (pointer >> 56) & 0x0F
    
    // Calculate tag storage address (16-byte aligned)
    tag_storage_addr = address & ~0x0F  // Align to 16-byte boundary
    tag_index = (address >> 4) & 0xFFFFFFFF
    
    // Read memory tag from tag storage
    memory_tag = read_tag_storage(tag_storage_addr, tag_index)
    
    // Compare tags
    if pointer_tag != memory_tag:
        // Generate tag fault
        raise_tag_fault(address, pointer_tag, memory_tag)
    else:
        // Tags match, proceed with load
        return load_data(address)
    end if
end function
```

**Store Operations:**

When storing to a tagged pointer, hardware validates tags before allowing the write:

1. **Tag Validation**: Same process as load operations
2. **Write Proceeds**: If tags match, store proceeds normally
3. **Tag Fault**: If tags mismatch, store is prevented and fault is generated

**Tag Mismatch Detection:**

MTE hardware detects tag mismatches with minimal overhead:

- **Synchronous Detection**: Tag checking occurs during memory access (no separate check step)
- **Hardware Acceleration**: Tag comparison is performed by hardware (no software overhead)
- **Granularity**: Tag checking is per-16-byte granule (not per-byte)

**Tag Fault Generation:**

When a tag mismatch is detected:

1. **Fault Exception**: Hardware generates tag fault exception
2. **Signal Delivery**: OS delivers `SIGSEGV` signal with `SEGV_MTESERR` code
3. **Fault Information**: Fault includes:
   - Fault address (memory address accessed)
   - Pointer tag (tag from pointer)
   - Memory tag (tag from tag storage)
   - Access type (load or store)

**Tag Fault Handling:**

```pseudocode
function handle_tag_fault(fault_info):
    // Extract fault information
    fault_address = fault_info.address
    pointer_tag = fault_info.pointer_tag
    memory_tag = fault_info.memory_tag
    access_type = fault_info.access_type
    
    // Log fault information
    log_tag_fault(fault_address, pointer_tag, memory_tag, access_type)
    
    // Default behavior: terminate program
    // (Runtime can provide custom fault handlers)
    terminate_program("MTE tag mismatch detected")
end function
```

#### 21.3.3.1 Tag Storage Capacity and Limits

MTE tag storage has capacity limits that affect memory allocation and runtime behavior. This section documents tag storage capacity, exhaustion handling, and error reporting.

**Tag Storage Capacity:**

MTE tag storage capacity is hardware-dependent:

- **Tag Granularity**: 4 bits per 16-byte memory granule
- **Tag Storage Overhead**: ~3.125% additional memory (4 bits per 128 bits of data)
- **Tag Storage Location**: Separate from data memory, uses dedicated tag storage
- **Capacity Limits**: Tag storage capacity varies by hardware implementation

**Tag Storage Architecture:**

Tag storage is organized as:

1. **Granule-Based**: Each 16-byte memory granule has a 4-bit tag
2. **Separate Storage**: Tag storage is separate from data memory
3. **Cache Hierarchy**: Tag storage participates in cache hierarchy
4. **Hardware-Managed**: Tag storage is managed by hardware, not directly accessible to software

**Tag Storage Capacity Limits:**

Different AArch64 implementations have varying tag storage capacity:

- **Full Tag Storage**: Some implementations provide tag storage for all memory
- **Limited Tag Storage**: Some implementations provide tag storage for a subset of memory
- **Tag Storage Pool**: Tag storage may be allocated from a fixed-size pool
- **Dynamic Allocation**: Tag storage may be dynamically allocated as needed

**Tag Storage Exhaustion:**

When tag storage is exhausted:

1. **Allocation Failure**: `alloc_tagged_*()` functions fail when tag storage is unavailable
2. **Error Reporting**: Tag storage exhaustion is reported via error return values
3. **Fallback Behavior**: Runtime may fall back to non-tagged allocation if tag storage unavailable
4. **Recovery**: Tag storage becomes available when tagged memory is freed

**Tag Storage Exhaustion Handling:**

The runtime handles tag storage exhaustion:

```silica
// Attempt tagged allocation
result: result<ref(R, normal, NodeData), alloc_error> <- 
    alloc_tagged_nodedata(r, size);

case result of {
    {ok, ptr} -> // Tagged allocation succeeded
        // Use tagged pointer
    {fail, error: alloc_error} -> // Allocation failed
        case error of {
            TagStorageExhausted -> // Tag storage is full
                // Fallback to non-tagged allocation or report error
            _ -> // Other allocation errors
                // Handle other errors
        }
}
```

**Tag Storage Usage Tracking:**

The runtime tracks tag storage usage:

- **Usage Monitoring**: Runtime monitors tag storage usage throughout program execution
- **Usage Reporting**: Runtime may provide tag storage usage statistics
- **Warning Thresholds**: Runtime may warn when tag storage usage exceeds thresholds
- **Exhaustion Prediction**: Runtime may predict tag storage exhaustion before it occurs

**Tag Storage Capacity Queries:**

Programs can query tag storage capacity:

```
// Query tag storage capacity (if supported by runtime)
get_tag_storage_capacity() -> Some(int64) | None // Returns Some(capacity) or None
get_tag_storage_usage() -> Some(int64) | None     // Returns Some(usage) or None
get_tag_storage_available() -> Some(int64) | None  // Returns Some(available) or None
```

**Note**: Tag storage capacity queries are optional and may not be available on all implementations. Programs should handle `None` return values gracefully.

**Tag Storage Exhaustion Prevention:**

To prevent tag storage exhaustion:

1. **Free Tagged Memory**: Free tagged memory when no longer needed using `free_tagged_*()`
2. **Limit Tagged Allocations**: Use tagged allocations only when MTE safety is required
3. **Monitor Usage**: Monitor tag storage usage and adjust allocation strategies
4. **Batch Operations**: Batch tagged allocations and frees to reduce fragmentation

**Tag Storage Fragmentation:**

Tag storage may become fragmented:

- **Fragmentation Impact**: Fragmented tag storage may reduce effective capacity
- **Fragmentation Mitigation**: Runtime may defragment tag storage periodically
- **Allocation Strategies**: Contiguous allocations reduce fragmentation

**Error Reporting for Tag Storage Exhaustion:**

When tag storage is exhausted:

```
❌ Runtime error: TagStorageExhausted at example.silica:15:10

Tag storage capacity exhausted
Tag storage usage: 95% of capacity
Consider freeing tagged memory or reducing tagged allocations
See specification: spec:sect21.3.3.1
```

**Cross-References:**
- See Section 21.3.3 (MTE Runtime Integration) for MTE initialization and tag checking
- See Section 21.3.2 (Tagged Pointer Operations) for tagged allocation functions

**Performance Implications:**

MTE tag checking has minimal performance impact:

- **Tag Check Overhead**: < 1% for most workloads
  - Hardware-accelerated tag comparison
  - No software overhead for tag checking
  - Tag storage uses separate memory (doesn't compete with data cache)
- **Tag Storage Overhead**: ~3.125% additional memory
  - 4 bits per 16-byte granule
  - Tag storage is separate from data memory
  - Tag storage participates in cache hierarchy
- **Cache Effects**: Tag checking uses same cache hierarchy as data
  - Tag storage cache hits: minimal overhead
  - Tag storage cache misses: additional memory access (~50-100 nanoseconds)

**Tag Checking Performance Characteristics:**

| Operation | Overhead | Description |
|-----------|----------|-------------|
| **Tag Check (cache hit)** | < 1 cycle | Tag comparison in hardware |
| **Tag Check (cache miss)** | +50-100ns | Tag storage memory access |
| **Tag Fault** | ~1-10μs | Fault handling overhead |
| **Tag Allocation** | ~10-50ns | Tag generation and storage |

**Tag Propagation Rules:**

Tags propagate through reference operations:

1. **Reference Creation**: New references inherit tags from source
2. **Reference Copying**: Copied references maintain tags
3. **Reference Passing**: Tags preserved when passing references between functions
4. **Region Operations**: Tags preserved across region operations

**Tag Isolation:**

MTE provides hardware-enforced isolation between regions:

- **Region Tagging**: Each region can have distinct tag values
- **Cross-Region Access**: Accessing one region's memory with another region's tag causes fault
- **Isolation Guarantee**: Tags prevent accidental cross-region access

**Error Handling for Tag Violations:**

Tag violations indicate memory safety issues:

- **Use-After-Free**: Tag mismatch when accessing freed memory
- **Buffer Overflow**: Tag mismatch when accessing out-of-bounds memory
- **Double-Free**: Tag mismatch when freeing already-freed memory
- **Memory Corruption**: Tag mismatch when accessing corrupted memory

**Runtime Tag Management:**

The runtime manages tags automatically:

```pseudocode
function allocate_tagged_memory(region, size):
    // Allocate memory (16-byte aligned)
    address = allocate_aligned_memory(size, 16)
    
    // Generate random tag (4-bit value: 0-15)
    tag = generate_random_tag()
    
    // Store tag in tag storage
    store_tag_in_storage(address, tag)
    
    // Embed tag in pointer (bits 56-59)
    tagged_pointer = address | (tag << 56)
    
    return tagged_pointer
end function

function free_tagged_memory(tagged_pointer):
    // Extract address (clear tag bits)
    address = tagged_pointer & 0x00FFFFFFFFFFFFFF
    
    // Clear tag in tag storage (set to invalid tag)
    clear_tag_in_storage(address)
    
    // Free memory
    free_memory(address)
end function
```

**Tag Checking Behavior Summary:**

| Aspect | Behavior | Performance Impact |
|--------|----------|-------------------|
| **Tag Check Timing** | Synchronous with memory access | < 1% overhead |
| **Tag Storage** | Separate from data memory | ~3.125% memory overhead |
| **Tag Fault Latency** | Immediate detection | ~1-10μs fault handling |
| **Cache Effects** | Tag storage uses cache hierarchy | Minimal (cache hits) |
| **Hardware Acceleration** | Tag comparison in hardware | No software overhead |

**Tag Management:**

Tags are managed automatically by the runtime:

- **Tag Allocation**: Tags are allocated when memory is allocated via `alloc_tagged_*` functions
- **Tag Deallocation**: Tags are cleared when memory is freed via `free_tagged_*` functions
- **Tag Preservation**: Tags are preserved across region operations (tags move with data when regions are copied)
- **Tag Isolation**: Tags are isolated per region - tags from one region cannot be used to access another region's memory

#### 21.3.4 MTE Tag Allocation Strategies and Management

The runtime implements sophisticated tag allocation strategies to maximize security while minimizing tag space exhaustion and performance overhead.

**Tag Allocation Policies:**

The runtime supports multiple tag allocation policies, each optimized for different use cases:

- **Per-Region Tagging**: Each region receives a unique tag value, providing strong isolation between regions
  - **Security**: Maximum isolation - cross-region access is prevented by tag mismatch
  - **Tag Space Usage**: Efficient tag usage - one tag per region regardless of region size
  - **Use Case**: General-purpose memory allocation with strong isolation guarantees
  
- **Per-Allocation Tagging**: Each allocation within a region receives a unique tag value
  - **Security**: Fine-grained isolation - each allocation is protected from other allocations
  - **Tag Space Usage**: Higher tag usage - one tag per allocation
  - **Use Case**: High-security scenarios requiring per-allocation protection
  
- **Per-Type Tagging**: All allocations of the same type receive the same tag value
  - **Security**: Type-based isolation - allocations of different types are isolated from each other
  - **Tag Space Usage**: Efficient tag usage - one tag per type
  - **Use Case**: Type-safe memory management with reduced tag space usage

**Tag Generation Strategies:**

Tag values are generated using different strategies based on security requirements:

- **Random Tag Generation**: Tags are generated using cryptographically secure random number generation
  - **Security**: Maximum security - unpredictable tag values prevent tag guessing attacks
  - **Performance**: Minimal overhead - random generation is hardware-accelerated on many AArch64 implementations
  - **Use Case**: High-security scenarios requiring maximum protection
  
- **Sequential Tag Generation**: Tags are generated sequentially, wrapping around when tag space is exhausted
  - **Security**: Moderate security - predictable tag values but still provide isolation
  - **Performance**: Minimal overhead - simple counter increment
  - **Use Case**: Performance-critical scenarios with moderate security requirements
  
- **Hash-Based Tag Generation**: Tags are generated by hashing allocation metadata (address, size, type)
  - **Security**: Good security - deterministic but hard to predict without allocation metadata
  - **Performance**: Moderate overhead - hash computation required
  - **Use Case**: Balanced security and performance requirements

**Tag Checking Overhead and Optimization:**

Tag checking overhead is minimized through hardware acceleration and optimization strategies:

- **Hardware Tag Checking**: MTE hardware performs tag checking synchronously with memory access, adding minimal overhead (< 1% for most workloads)
- **Tag Storage Caching**: Tag storage participates in the cache hierarchy, minimizing tag storage access latency
- **Tag Check Elimination**: The compiler eliminates redundant tag checks when tag values are statically known
- **Tag Check Hoisting**: Tag checks are hoisted outside loops when possible, reducing per-iteration overhead

**Tag Propagation Rules:**

Tags propagate through reference operations according to specific rules:

- **Reference Creation**: When a new reference is created from an existing reference, the new reference inherits the tag from the source reference
- **Reference Copying**: When a reference is copied (e.g., passed as function parameter), the copied reference maintains the same tag as the original
- **Reference Passing**: When references are passed between functions or actors, tags are preserved to maintain isolation guarantees
- **Region Operations**: When regions are copied or moved, tags are preserved to maintain isolation across region operations
- **Tag Modification**: Tags can be explicitly modified using `set_tag_*` functions, but this breaks isolation guarantees and should be used with caution

**Tag Space Exhaustion Handling:**

The runtime handles tag space exhaustion gracefully with sophisticated tag management strategies:

- **Tag Space Limits**: MTE provides 4-bit tags (values 0-15), providing 16 distinct tag values
- **Tag Reuse**: When tag space is exhausted, the runtime reuses tags from deallocated memory
- **Tag Validation**: Before reusing a tag, the runtime validates that all memory with that tag has been deallocated
- **Tag Space Monitoring**: The runtime monitors tag space usage and warns when tag space is approaching exhaustion
- **Fallback Strategies**: When tag space is exhausted, the runtime can fall back to software-based bounds checking

**Tag Allocation Failure Scenarios:**

The runtime handles various tag allocation failure scenarios:

**Scenario 1: Tag Space Exhaustion**

When all 16 tag values are in use and a new allocation requires a tag:

```pseudocode
function allocate_with_tag_exhaustion(region, size):
    // Attempt to allocate tag
    available_tag = find_available_tag()
    
    if available_tag == NO_TAG_AVAILABLE:
        // Tag space exhausted
        // Strategy 1: Wait for tag reuse (if memory is being freed)
        // Strategy 2: Reuse tag from deallocated memory (after validation)
        // Strategy 3: Fall back to software bounds checking
        
        // Try to reuse tag from deallocated memory
        reused_tag = find_reusable_tag()
        
        if reused_tag != NO_TAG_AVAILABLE:
            // Validate tag is safe to reuse
            if validate_tag_reuse(reused_tag):
                // Reuse tag
                tag = reused_tag
            else:
                // Tag still in use, cannot reuse
                // Fall back to software bounds checking
                return allocate_with_software_bounds_checking(region, size)
            end if
        else:
            // No tags available for reuse
            // Fall back to software bounds checking
            return allocate_with_software_bounds_checking(region, size)
        end if
    else:
        // Tag available, use it
        tag = available_tag
    end if
    
    // Allocate memory with tag
    return allocate_tagged_memory(region, size, tag)
end function
```

**Scenario 2: Tag Reuse Validation Failure**

When attempting to reuse a tag, validation may fail:

```pseudocode
function validate_tag_reuse(tag):
    // Check if any memory with this tag is still allocated
    allocated_memory = find_memory_with_tag(tag)
    
    if allocated_memory != EMPTY:
        // Tag still in use, cannot reuse
        return false
    else:
        // Tag is safe to reuse
        return true
    end if
end function
```

**Scenario 3: Tag Allocation Performance Degradation**

When tag space is nearly exhausted, tag allocation performance may degrade:

- **Tag Search Overhead**: Finding available tags requires scanning tag space (O(n) where n is number of tags)
- **Tag Validation Overhead**: Validating tag reuse requires checking allocated memory (O(m) where m is number of allocations)
- **Performance Impact**: Tag allocation time increases from ~10-50ns to ~100-500ns when tag space is exhausted

**Tag Allocation Failure Recovery Strategies:**

The runtime implements multiple recovery strategies:

**Strategy 1: Tag Reuse with Validation**

When tag space is exhausted, the runtime attempts to reuse tags from deallocated memory:

```pseudocode
function recover_via_tag_reuse():
    // Find tags from deallocated memory
    deallocated_tags = find_deallocated_tags()
    
    for each tag in deallocated_tags:
        // Validate tag is safe to reuse
        if validate_tag_reuse(tag):
            // Tag is safe to reuse
            return tag
        end if
    end for
    
    // No reusable tags found
    return NO_TAG_AVAILABLE
end function
```

**Strategy 2: Software-Based Bounds Checking Fallback**

When tag reuse is not possible, the runtime falls back to software-based bounds checking:

```pseudocode
function allocate_with_software_bounds_checking(region, size):
    // Allocate memory without MTE tagging
    address = allocate_memory(region, size)
    
    // Use software bounds checking instead of hardware tagging
    // Compiler generates bounds checks for all memory accesses
    // Runtime tracks allocation bounds in software metadata
    
    // Store bounds in software metadata
    store_allocation_bounds(address, size)
    
    // Return untagged pointer (bounds checked in software)
    return address
end function
```

**Strategy 3: Tag Space Monitoring and Prevention**

The runtime monitors tag space usage to prevent exhaustion:

```pseudocode
function monitor_tag_space():
    // Track tag usage
    used_tags = count_used_tags()
    total_tags = 16  // MTE provides 16 tag values
    
    // Calculate usage percentage
    usage_percentage = (used_tags / total_tags) * 100
    
    // Warn when approaching exhaustion
    if usage_percentage > 75:
        log_warning("Tag space usage high: " + usage_percentage + "%")
    end if
    
    if usage_percentage > 90:
        log_error("Tag space nearly exhausted: " + usage_percentage + "%")
        // Suggest tag reuse or software fallback
    end if
end function
```

**Tag Allocation Failure Behavioral Guarantees:**

The runtime provides the following behavioral guarantees for tag allocation failures:

1. **Correctness**: Memory allocation always succeeds, even when tag allocation fails (falls back to software bounds checking)
2. **Memory Safety**: Memory safety is maintained regardless of tag allocation success or failure
3. **Performance Degradation**: Tag allocation failures may cause performance degradation (software bounds checking is slower than hardware tagging)
4. **Transparency**: Tag allocation failures are transparent to user code (no exceptions raised, graceful fallback)

**Tag Allocation Failure Handling Examples:**

**Example 1: Tag Exhaustion with Reuse**

```silica
fn allocate_with_tag_reuse() -> ref(R, normal, NodeData) proc[mem(normal)] {
    sequence proc[mem(normal)]
        r: region(R, normal) <- alloc_region(normal);
        
        // Attempt allocation (may trigger tag reuse if tag space exhausted)
        node: ref(R, normal, NodeData) <- alloc_tagged_nodedata(r, 1);
        // Runtime handles tag exhaustion internally:
        // 1. Attempts to reuse tags from deallocated memory
        // 2. Validates tag reuse safety
        // 3. Falls back to software bounds checking if reuse fails
        
    produces pure node
    end
}
```

**Example 2: Tag Exhaustion Detection**

```silica
fn check_tag_space_usage() -> boolean proc[] {
    // Runtime monitors tag space usage internally
    // Programs can query tag space status (runtime provides API)
    // Tag exhaustion is handled transparently by runtime
    // Allocation always succeeds (may use software fallback)
    true
}
```

**Tag Allocation Failure Performance Characteristics:**

| Failure Scenario | Allocation Time | Memory Safety | Performance Impact |
|-----------------|----------------|---------------|-------------------|
| Normal allocation | ~10-50ns | Hardware tagging | Minimal overhead |
| Tag exhaustion with reuse | ~100-300ns | Hardware tagging (reused tag) | Moderate overhead (tag search) |
| Tag exhaustion without reuse | ~500-1000ns | Software bounds checking | Higher overhead (software checks) |
| Tag space monitoring | ~1-5ns | Hardware tagging | Minimal overhead (monitoring) |

**Tag Allocation Failure Best Practices:**

Developers should be aware of tag allocation failure scenarios:

- **Tag Space Management**: Be aware that MTE provides limited tag space (16 values)
- **Tag Reuse**: Runtime automatically reuses tags from deallocated memory when possible
- **Software Fallback**: Runtime falls back to software bounds checking when tag reuse is not possible
- **Performance Impact**: Tag exhaustion may cause performance degradation (software bounds checking)
- **Transparency**: Tag allocation failures are handled transparently - no code changes required

**Cross-References:**
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for memory space configuration and tag support
- See Section 12.1.1.2 (Memory Space Runtime Guarantees) for tag checking guarantees in different memory spaces
- See Section 12.2 (Reference Semantics) for tag propagation through reference operations
- See Section 12.4.1 (Region Isolation) for tag-based region isolation guarantees
- See Section 21.3.4 (MTE Tag Allocation Strategies and Management) for tag allocation strategies

**Tag Allocation for Different Memory Spaces:**

Different memory spaces use different tag allocation strategies:

- **normal**: Uses per-region tagging by default, providing strong isolation between regions
- **normal_writethrough**: Uses per-region tagging, tags checked on write-through operations
- **normal_noncacheable**: Uses per-allocation tagging for maximum isolation of non-cacheable memory
- **atomic**: Uses per-region tagging, tags checked before atomic operations
- **device**: Does not use MTE tagging (device memory does not support MTE)

**Tag Allocation Performance Characteristics:**

Tag allocation performance varies based on allocation policy:

- **Per-Region Tagging**: O(1) tag allocation, typically 10-20 nanoseconds per region allocation
- **Per-Allocation Tagging**: O(1) tag allocation, typically 10-30 nanoseconds per allocation
- **Per-Type Tagging**: O(1) tag lookup, typically 5-10 nanoseconds per allocation
- **Tag Space Exhaustion Handling**: O(n) tag validation, typically 100-500 nanoseconds when tag space is exhausted

**Tag Management Best Practices:**

The runtime provides guidance for effective tag management:

- **Tag Policy Selection**: Choose tag allocation policy based on security requirements and tag space constraints
- **Tag Space Monitoring**: Monitor tag space usage to avoid exhaustion in long-running programs
- **Tag Reuse**: Allow tag reuse when security requirements permit to maximize tag space utilization
- **Tag Isolation**: Use per-region or per-allocation tagging when strong isolation is required
- **Tag Performance**: Use per-type tagging when performance is critical and security requirements are moderate

**Cross-References:**
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for memory space configuration and tag support
- See Section 12.1.1.2 (Memory Space Runtime Guarantees) for tag checking guarantees in different memory spaces
- See Section 12.2 (Reference Semantics) for tag propagation through reference operations
- See Section 12.4.1 (Region Isolation) for tag-based region isolation guarantees

**Interaction with Region-Based Memory:**

MTE integrates seamlessly with Silica's region-based memory model:

1. **Region Tagging**: Each region can optionally use MTE tagging (determined by the memory space type)
2. **Reference Tagging**: References allocated in tagged regions automatically receive tags
3. **Tag Propagation**: Tags propagate through reference operations (`read_ref`, `write_ref`)
4. **Region Isolation**: MTE tags provide additional hardware-enforced isolation between regions

**Tag Operations:**

```
set_tag_nodedata(ptr: ref(R, normal, NodeData), tag: int) -> ref(R, normal, NodeData)
```
Sets the tag in the pointer (bits 56-59). The tag value must be in range 0-15. This operation does not modify memory tags, only the pointer tag.

```
get_tag_nodedata(ptr: ref(R, normal, NodeData)) -> int
```
Extracts the tag value from the pointer (bits 56-59).

```
check_tag_nodedata(ptr: ref(R, normal, NodeData)) -> boolean
```
Checks if the pointer tag matches the memory tag at the pointer's address. Returns `true` if tags match, `false` if mismatch (without generating a fault). This is a software check that does not trigger hardware tag faults.

**Hardware Tag Fault Handling:**

When MTE detects a tag mismatch:
1. Hardware generates a tag fault exception
2. Runtime receives `SIGSEGV` with `SEGV_MTESERR` code
3. Runtime can optionally provide fault handlers, but by default terminates the program
4. Tag faults indicate memory safety violations (use-after-free, buffer overflow, etc.)

**Performance Characteristics:**

- **Tag Checking Overhead**: Hardware tag checking adds minimal overhead (< 1% for most workloads)
- **Tag Storage**: MTE uses separate tag storage (4 bits per 16-byte granule), requiring ~3.125% additional memory
- **Tag Allocation**: Tag allocation is automatic and transparent to the programmer
- **Cache Effects**: Tag checking uses the same cache hierarchy as data, with minimal impact on cache performance

**MTE and Memory Spaces:**

MTE tagging is available for all memory spaces:
- `normal`: Tagged by default for memory safety
- `normal_writethrough`: Tagged, tags checked on write-through operations
- `normal_noncacheable`: Tagged, tags checked even for non-cacheable accesses
- `atomic`: Tagged, tags checked before atomic operations
- `device`: Not tagged (device memory does not support MTE)

**Example Usage:**

```silica
// tagged.silica declares: impl { value: int64, next: int64 };

fn example() -> atom {
    sequence proc[mem(normal)]
        r: region(R, normal) <- alloc_region(normal);
        // Allocate tagged memory
        node: ref(R, normal, { value: int64, next: int64 }) <- alloc_tagged_nodedata(r, 1);
        
        // Tag is automatically set and checked by hardware
        data: { value: int64, next: int64 } <- read_ref(node);  // Hardware validates tag
        
        // Get tag value
        tag: int <- get_tag_nodedata(node);
        
        // Set new tag (pointer tag only, not memory tag)
        new_ptr: ref(R, normal, NodeData) <- set_tag_nodedata(node, 5);
        
        // Check tag match
        matches: boolean <- check_tag_nodedata(new_ptr);
        
        // Free tagged memory (clears tags)
        free_tagged_nodedata(node);
    produces pure ()
    end
}
```

### 21.4 Pointer Authentication (PAC)

#### 21.4.1 Authenticated Types and Trait
Pointer Authentication Codes (PAC) provide cryptographic signing of pointers for security. Types that can be used with PAC must implement the `authenticated` trait.

```
// authenticated.silica — marker trait for types that can be used with PAC
export trait Authenticated;

// Example: declare impl for an inline struct type
impl { value: int64, metadata: string };
```

#### 21.4.2 Authenticated Pointer Operations
Authenticated pointer operations work with any type that implements the `authenticated` trait. Since Silica does not support generics, separate functions are provided for each concrete type that implements the `authenticated` trait:

```
// Sign pointer with context (type must implement authenticated trait)
// For SecureData type (example):
sign_ptr_securedata(ptr: ref(R, Space, SecureData), context: int) -> ref(R, Space, SecureData)

// Authenticate pointer - hardware validates signature
auth_ptr_securedata(ptr: ref(R, Space, SecureData), context: int) -> ref(R, Space, SecureData) proc[mem(Space)]

// Check if authentication would fail (without dereferencing)
auth_fail_securedata(ptr: ref(R, Space, SecureData), context: int) -> boolean
```

**Note**: For each type that implements the `authenticated` trait, the compiler generates type-specific versions of these functions. The function names follow the pattern `sign_ptr_<typename>`, `auth_ptr_<typename>`, `auth_fail_<typename>`, etc.

**Note**: The `authenticated` trait can only be implemented for **inline** composite types (not for primitive types), with an explicit `impl` in scope. This ensures type safety and prevents misuse of PAC features.

#### 21.4.3 PAC Runtime Integration

Pointer Authentication Codes (PAC) provide cryptographic signing of pointers for security. The runtime manages PAC keys and authentication throughout program execution.

**Key Management:**

PAC uses cryptographic keys stored in AArch64 system registers:

- **APIAKey** (Instruction Key A): Used for instruction pointer authentication
- **APIBKey** (Instruction Key B): Used for instruction pointer authentication (alternative)
- **APDAKey** (Data Key A): Used for data pointer authentication
- **APDBKey** (Data Key B): Used for data pointer authentication (alternative)
- **APGAKey** (Generic Key A): Used for generic pointer authentication

The runtime:
1. **Key Initialization**: Keys are initialized at program startup (typically random values)
2. **Key Storage**: Keys are stored in `APIAKey_EL1`, `APIBKey_EL1`, `APDAKey_EL1`, `APDBKey_EL1`, `APGAKey_EL1` registers
3. **Key Protection**: Keys are protected by privilege level (EL1 for user-space, EL2/EL3 for kernel/hypervisor)
4. **Key Rotation**: Keys can be rotated for enhanced security (requires re-signing all pointers)

#### 21.4.4 PAC Key Selection Strategies

The runtime implements sophisticated key selection strategies to maximize security while maintaining performance and compatibility.

**Key Selection Policies:**

The runtime supports multiple key selection policies for different use cases:

- **Instruction Pointer Keys (APIAKey, APIBKey)**: Used for authenticating instruction pointers (function return addresses, indirect jumps)
  - **APIAKey**: Primary instruction pointer key, used for most instruction pointer authentication
  - **APIBKey**: Alternative instruction pointer key, used for additional security layers or key rotation
  - **Use Case**: Protecting return addresses and indirect control flow transfers
  
- **Data Pointer Keys (APDAKey, APDBKey)**: Used for authenticating data pointers (references, function pointers)
  - **APDAKey**: Primary data pointer key, used for most data pointer authentication
  - **APDBKey**: Alternative data pointer key, used for additional security layers or key rotation
  - **Use Case**: Protecting data references and function pointers passed as data
  
- **Generic Key (APGAKey)**: Used for generic pointer authentication when specific key type is not required
  - **Use Case**: Generic pointer authentication for compatibility or when key type is not critical

**Key Initialization Strategies:**

Keys are initialized using different strategies based on security requirements:

- **Random Key Generation**: Keys are generated using cryptographically secure random number generation
  - **Security**: Maximum security - unpredictable keys prevent key guessing attacks
  - **Performance**: Minimal overhead - random generation is hardware-accelerated on many AArch64 implementations
  - **Use Case**: High-security scenarios requiring maximum protection
  
- **Derived Key Generation**: Keys are derived from a master key using key derivation functions
  - **Security**: Good security - keys are unpredictable but reproducible from master key
  - **Performance**: Moderate overhead - key derivation requires computation
  - **Use Case**: Scenarios requiring key recovery or key synchronization across processes
  
- **Fixed Key Generation**: Keys are set to fixed values (for testing or compatibility)
  - **Security**: Low security - predictable keys provide minimal protection
  - **Performance**: Minimal overhead - no key generation required
  - **Use Case**: Testing, debugging, or compatibility scenarios

**Key Selection for Different Pointer Types:**

Different pointer types use different keys based on their usage patterns:

- **Function Return Addresses**: Use APIAKey (instruction pointer key) for authenticating return addresses
- **Indirect Function Calls**: Use APIAKey for authenticating function pointers used in indirect calls
- **Data References**: Use APDAKey (data pointer key) for authenticating data references
- **Function Pointers as Data**: Use APDAKey for authenticating function pointers stored as data
- **Generic Pointers**: Use APGAKey for generic pointer authentication when key type is not critical

**Key Rotation Strategies:**

Keys can be rotated for enhanced security:

- **Periodic Rotation**: Keys are rotated periodically (e.g., every hour, every day) to limit exposure window
- **Event-Based Rotation**: Keys are rotated based on security events (e.g., suspected compromise, privilege escalation)
- **Gradual Rotation**: Keys are rotated gradually using alternative keys (APIBKey, APDBKey) to minimize disruption
- **Rotation Overhead**: Key rotation requires re-signing all pointers, which can be expensive for large programs

**Key Selection Performance Implications:**

Key selection affects performance characteristics:

- **Key Access**: Key access from system registers is fast (~1-2 cycles) but requires privilege level access
- **Key Switching**: Switching between keys (e.g., APIAKey vs APIBKey) requires minimal overhead
- **Key Derivation**: Key derivation adds overhead (~100-500 cycles) but is only performed during initialization
- **Key Storage**: Keys are stored in system registers, providing fast access without memory overhead

#### 21.4.5 PAC Authentication Failure Handling

The runtime provides comprehensive handling of PAC authentication failures, balancing security requirements with program recovery capabilities.

**Authentication Failure Detection:**

Authentication failures are detected by AArch64 hardware during pointer authentication:

- **Hardware Detection**: AArch64 hardware automatically detects authentication failures during `AUTDA`, `AUTDB`, `AUTIA`, `AUTIB` instruction execution
- **Failure Indication**: Authentication failures are indicated by hardware exception generation, not by return value
- **Failure Timing**: Authentication failures are detected synchronously with authentication instruction execution
- **Failure Information**: Hardware provides failure information including fault address and authentication error code

**Authentication Failure Causes:**

Authentication failures can occur due to various causes:

- **Pointer Corruption**: Pointer value has been modified, invalidating the embedded PAC
- **Context Mismatch**: Context value used for authentication differs from context value used for signing
- **Key Mismatch**: Key used for authentication differs from key used for signing (e.g., after key rotation)
- **Memory Corruption**: Memory containing pointer has been corrupted, modifying the pointer value
- **Attack Attempt**: Malicious modification of pointer or context to bypass authentication (ROP/JOP attack)

**Authentication Failure Handling Strategies:**

The runtime supports multiple strategies for handling authentication failures:

- **Termination Strategy**: Program terminates immediately on authentication failure (default behavior)
  - **Security**: Maximum security - prevents any execution after authentication failure
  - **Recovery**: No recovery - program cannot continue after authentication failure
  - **Use Case**: High-security scenarios where authentication failures indicate security violations
  
- **Fault Handler Strategy**: Custom fault handlers are invoked on authentication failure
  - **Security**: Moderate security - allows program to handle authentication failures
  - **Recovery**: Limited recovery - program can attempt recovery but should be cautious
  - **Use Case**: Scenarios requiring graceful error handling or logging
  
- **Logging Strategy**: Authentication failures are logged but program continues (not recommended)
  - **Security**: Low security - allows execution after authentication failure
  - **Recovery**: Full recovery - program continues execution after logging failure
  - **Use Case**: Debugging or testing scenarios (not recommended for production)

**Authentication Failure Recovery:**

Recovery from authentication failures is limited due to security implications:

- **Pointer Validation**: Failed pointers cannot be validated - authentication failure indicates pointer is invalid
- **Context Correction**: Context mismatches can be corrected by using correct context value
- **Key Synchronization**: Key mismatches can be resolved by synchronizing keys (requires re-signing pointers)
- **Attack Mitigation**: Authentication failures indicating attacks should trigger security responses (termination, logging, alerting)

**Authentication Failure Performance Impact:**

Authentication failures have significant performance impact:

- **Fault Handling Overhead**: Authentication failure handling adds ~1-10 microseconds overhead per failure
- **Exception Processing**: Hardware exception processing adds ~100-500 nanoseconds overhead
- **Security Response**: Security responses (termination, logging) add additional overhead
- **Recovery Attempts**: Recovery attempts add overhead but may not succeed

**Authentication Failure Best Practices:**

The runtime provides guidance for effective authentication failure handling:

- **Default Termination**: Use default termination strategy unless specific recovery requirements exist
- **Fault Handler Design**: Design fault handlers carefully - authentication failures typically indicate security violations
- **Context Management**: Ensure context values are consistent between signing and authentication
- **Key Management**: Manage keys carefully - key mismatches cause authentication failures
- **Security Monitoring**: Monitor authentication failures - high failure rates may indicate attacks

**Cross-References:**
- See Section 21.4.4 (PAC Key Selection Strategies) for key selection and management
- See Section 12.2 (Reference Semantics) for pointer authentication in reference operations
- See Section 15.2.1 (Behavior Function Signature) for function pointer authentication
- See Section 25.1.1 (Runtime Errors) for authentication failure error handling

**Authentication Code Generation:**

When signing a pointer:

```
sign_ptr_securedata(ptr: ref(R, Space, SecureData), context: int) -> ref(R, Space, SecureData)
```

The runtime:
1. **Extracts Pointer Value**: Gets the 64-bit pointer value
2. **Computes PAC**: Uses QARMA64 cryptographic algorithm with:
   - Pointer value (64 bits)
   - Context value (provided as parameter, typically function address or constant)
   - Appropriate key (APDAKey for data pointers)
3. **Embeds PAC**: Inserts PAC into top bits of pointer:
   - Bits 63-56: PAC value (8 bits, truncated from 64-bit PAC)
   - Bits 55-48: Reserved (must be sign extension of bit 55)
   - Bits 47-0: Original pointer value
4. **Returns Signed Pointer**: Returns pointer with embedded PAC

**Authentication Validation:**

When authenticating a pointer:

```
auth_ptr_securedata(ptr: ref(R, Space, SecureData), context: int) -> ref(R, Space, SecureData) proc[mem(Space)]
```

The runtime:
1. **Extracts PAC**: Extracts PAC from pointer bits 63-56
2. **Recomputes PAC**: Computes expected PAC using same algorithm and context
3. **Compares PACs**: Compares extracted PAC with recomputed PAC
4. **Hardware Validation**: Uses AArch64 `AUTDA` (Authenticate Data Address) instruction:
   - If PAC matches: Pointer is authenticated, original pointer value is restored
   - If PAC mismatches: Hardware generates authentication fault (`SIGSEGV` with authentication error)
5. **Returns Authenticated Pointer**: Returns pointer with PAC removed (original pointer value)

**Authentication Failure Handling:**

When authentication fails:
1. **Hardware Fault**: AArch64 hardware generates authentication fault exception
2. **Runtime Handling**: Runtime receives `SIGSEGV` with authentication error code
3. **Security Violation**: Authentication failure indicates:
   - Pointer corruption
   - Memory corruption attack
   - Return-oriented programming (ROP) attack attempt
4. **Default Behavior**: By default, program terminates on authentication failure
5. **Optional Handlers**: Runtime can provide fault handlers, but authentication failures typically indicate security violations

**Context Values:**

Context values provide additional security by binding pointers to specific contexts:

- **Function Address**: Use function's address as context to bind pointers to specific functions
- **Constant Values**: Use constant values to distinguish different pointer uses
- **Call Site**: Use call site address to bind pointers to specific call locations

**Example Context Usage:**

```silica
// Sign pointer with function address as context
fn create_secure_ptr(data: SecureData) -> ref(R, normal, SecureData) proc[mem(normal)] {
    ptr: ref(R, normal, SecureData) <- alloc_ref(r, data);
    // Sign with function address as context
    fn_addr: int <- get_function_address(create_secure_ptr);
    sign_ptr_securedata(ptr, fn_addr)
}

// Authenticate pointer with same context
fn use_secure_ptr(signed_ptr: ref(R, normal, SecureData)) -> SecureData proc[mem(normal)] {
    fn_addr: int <- get_function_address(use_secure_ptr);
    // Authenticate before use
    authenticated_ptr: ref(R, normal, SecureData) <- auth_ptr_securedata(signed_ptr, fn_addr);
    read_ref(authenticated_ptr)
}
```

**PAC and Region-Based Memory:**

PAC integrates with Silica's region-based memory model:

1. **Region Isolation**: PAC provides additional security for region isolation
2. **Reference Authentication**: References can be authenticated before use
3. **Cross-Region Protection**: PAC prevents pointers from one region being used to access another region
4. **Lifetime Security**: PAC can encode lifetime information in the context value

**Performance Characteristics:**

- **Signing Overhead**: Pointer signing adds minimal overhead (~10-20 cycles per sign operation)
- **Authentication Overhead**: Pointer authentication adds minimal overhead (~10-20 cycles per auth operation)
- **Hardware Acceleration**: PAC uses dedicated AArch64 cryptographic instructions (`PACDA`, `AUTDA`)
- **Cache Effects**: PAC operations have minimal impact on cache performance

**Security Guarantees:**

- **Cryptographic Security**: PAC uses QARMA64 cryptographic algorithm (64-bit block cipher)
- **Tamper Detection**: Any modification to pointer or context invalidates authentication
- **Attack Prevention**: PAC prevents:
  - Return-oriented programming (ROP) attacks
  - Jump-oriented programming (JOP) attacks
  - Pointer corruption attacks
  - Memory corruption exploits

**Example: Secure Pointer Usage**

```silica
// authenticated.silica declares: impl { value: int64, metadata: string };

fn secure_operation(data: { value: int64, metadata: string }) -> atom proc[mem(normal)] {
    sequence proc[mem(normal)]
        // Allocate secure data
        ptr: ref(R, normal, { value: int64, metadata: string }) <- alloc_ref(r, data);
        
        // Sign pointer with context
        context: int <- 0x1234;  // Context value
        signed_ptr: ref(R, normal, { value: int64, metadata: string }) <- sign_ptr_securedata(ptr, context);
        
        // Later: authenticate before use
        authenticated_ptr: ref(R, normal, { value: int64, metadata: string }) <- auth_ptr_securedata(signed_ptr, context);
        
        // Use authenticated pointer
        data: { value: int64, metadata: string } <- read_ref(authenticated_ptr);
    produces pure ()
    end
}
```

### 21.5 Apple Silicon Extensions

#### 21.5.1 AMX (Apple Matrix Engine)
The Apple Matrix Engine (AMX) provides hardware-accelerated matrix operations. Types that can be used with AMX must implement the `apple_matrix` trait.

```
module arch.apple.amx {

    // apple_matrix is a marker trait defined in applematrix.silica
    // (export trait AppleMatrix; impl { values: buf(R, normal, float32, 16) };)

    // Example struct (value type, not a named type declaration):
    // { values: buf(R, normal, float32, 16) }
    // impl is declared in applematrix.silica

    // AMX matrix operations (type must implement apple_matrix trait)
    // For each type that implements the apple_matrix trait, the compiler generates
    // type-specific versions of these functions. The function names follow the pattern
    // load_matrix_<typename>, store_matrix_<typename>, matmul_<typename>, etc.
    --
    // Example for MatrixData type:
    pub fn load_matrix_matrixdata(data: ref(R, Space, MatrixData), rows: int, cols: int) -> ref(R, Space, MatrixData)
    pub fn store_matrix_matrixdata(matrix: ref(R, Space, MatrixData), data: ref(R, Space, MatrixData)) -> atom
    pub fn matmul_matrixdata(a: ref(R, Space, MatrixData), b: ref(R, Space, MatrixData)) -> ref(R, Space, MatrixData)
    --
    // Similar functions are generated for all types that implement apple_matrix
}
```

**Note**: The `apple_matrix` trait can only be implemented for **inline** composite types (not for primitive types), with an explicit `impl` in scope. This ensures type safety and prevents misuse of AMX features.

**Note**: For each type that implements the `apple_matrix` trait, the compiler generates type-specific versions of these functions. The function names follow the pattern `load_matrix_<typename>`, `store_matrix_<typename>`, `matmul_<typename>`, etc. This approach maintains consistency with Silica's no-generics design principle, matching the pattern used for SVE, NEON, MTE, and PAC operations.

## 22. Built-in Functions

This section documents all built-in functions and primitives available in Silica. These are always available without requiring imports. A builtin is always called unqualified; a module function with a builtin's name is called only as `module@name(...)` (§19.3.3).

**Implementation status (2026-10-16).** Not every function in this section exists in the compilers. Checked against the type checker, the SIR generator and the emitters, these are absent: `panic`, `assert`, `unreachable` (§22.16; `stop_self` and `fail_self` of §15.1.2.3 exist since 2026-10-23); `register`, `whereis`, `unregister` (§20.3.1); (`call_with_timeout`, `monotonic_time`, `monotonic_time_uint64`, `current_time`, `send_after`, `cancel_timer` and the `timer_ref` type of §22.14 exist: the timers since 2026-10-23, `call_with_timeout` since 2026-12-02, `monotonic_time_uint64` since 2026-12-20); `random_int` and `hash` (§22.14); `read_file`, `write_file`, `get_file_size` and the directory operations (§22.6); `program_args` and `exec_command` (§22.8; `program_args` is in progress, 2026-12-07); `get_cpu_topology_info` (§22.9); `get_sve_vector_length` (§22.11); the atomic operations (§22.12; `alloc_atomic` is not added, Q8); `size_of`, `align_of`, `buffer_length`, `buffer_capacity`; `string_slice`; and `int_to_string` and `string_to_int`. The compilers also provide functions this section does not list, among them `println_stderr`, `heap_used`, `get_actor_memory_usage`, `peek`, `poke`, `map_device`, `actor_ref_bits`, `atom_bits` and `supervisor_get_child`. A name listed here is part of the language design; only the entries named above are known to be missing.

### 22.1 Memory Management Primitives

**Lifetime Factory:**
```
fresh_lifetime() -> lifetime
```
Returns a unique lifetime value. Each call produces a distinct lifetime. Use when allocating multiple regions in the same scope to avoid lifetime collisions. See §4.4.1, §12.1.4.

**Region Allocation:**
```
alloc_region(space: memory_space) -> region(L, space) proc[mem(space)]
alloc_ref(r, initial_value) -> ref(L, space, T) proc[mem(space)]
alloc_buf(r, capacity) -> buf(L, space, T, capacity) proc[mem(space)]
alloc_region_on_numa_node(numa_node: int, space: memory_space) -> region(L, space) proc[mem(space)]
```
The lifetime L is taken from the binding's explicit type annotation (e.g. `region(L1, Space)`). L is typically obtained from `fresh_lifetime()`. Region allocation is permitted only within sequence blocks.

**Memory Space Types:**
- `normal` or `normal_writeback` - Write-back cacheable memory (default)
- `normal_writethrough` - Write-through cacheable memory
- `normal_noncacheable` - Non-cacheable memory
- `atomic` - Atomic memory for concurrent access
- `device` - Device memory (reserved for driver library)

**NUMA-Aware Allocation:**
The `alloc_region_on_numa_node()` function allocates a memory region on a specific NUMA node, optimizing memory access latency for NUMA-aware applications.

**Example Usage:**
```silica
sequence proc[mem(normal)]
    L1: lifetime <- fresh_lifetime();
    L2: lifetime <- fresh_lifetime();
    L3: lifetime <- fresh_lifetime();
    L4: lifetime <- fresh_lifetime();
    // Standard write-back cacheable memory (most common)
    region1: region(L1, normal) <- alloc_region(normal);
    // Write-through for immediate visibility
    region2: region(L2, normal_writethrough) <- alloc_region(normal_writethrough);
    // Non-cacheable for DMA buffers
    dma_region: region(L3, normal_noncacheable) <- alloc_region(normal_noncacheable);
    dma_buffer: buf(L3, normal_noncacheable, uint8, 4096) <- alloc_buf(dma_region, 4096);
    // Atomic memory for shared counters
    atomic_region: region(L4, atomic) <- alloc_region(atomic);
    counter: ref(L4, atomic, int64) <- alloc_ref(atomic_region, 0);
produces pure () end
```

**Errors.** A region or reference built-in called with the wrong number of arguments is **E2005**; an argument or result of the wrong type is **E2003**; a malformed `region`, `ref` or `buf` type is **E2010** (§4.4).

### 22.2 Reference Operations
```
read_ref(reference) -> T proc[mem(space)]
write_ref(reference, value) -> atom proc[mem(space)]
```

### 22.3 Buffer Operations
```
read_buf(buffer, index) -> T proc[mem(space)]
write_buf(buffer, index, value) -> atom proc[mem(space)]
buffer_length(buffer) -> int
buffer_capacity(buffer) -> int
alloc_buf_checked(region, n) -> buffer proc[mem(space)]
alloc_buf_checked(n) -> buffer proc[mem(space)]     // bare buffer for a foreign function; E2323 as for alloc_buf(n)
random_bytes(region, buffer, n) -> atom proc[mem(space), entropy]
zeroize(region, buffer) -> atom proc[mem(space)]
con_time_buf_eq(region, buffer_a, buffer_b) -> uint64 proc[mem(space)]
read_buf_le16(buffer, offset) -> uint16 proc[mem(space)]
read_buf_le32(buffer, offset) -> uint32 proc[mem(space)]
read_buf_le64(buffer, offset) -> uint64 proc[mem(space)]
read_buf_be16(buffer, offset) -> uint16 proc[mem(space)]
read_buf_be32(buffer, offset) -> uint32 proc[mem(space)]
read_buf_be64(buffer, offset) -> uint64 proc[mem(space)]
write_buf_le16(buffer, offset, value) -> atom proc[mem(space)]
write_buf_le32(buffer, offset, value) -> atom proc[mem(space)]
write_buf_le64(buffer, offset, value) -> atom proc[mem(space)]
write_buf_be16(buffer, offset, value) -> atom proc[mem(space)]
write_buf_be32(buffer, offset, value) -> atom proc[mem(space)]
write_buf_be64(buffer, offset, value) -> atom proc[mem(space)]
copy_buf(dst, src) -> atom proc[mem(space_dst), mem(space_src)]
fill_buf(buffer, value) -> atom proc[mem(space)]
xor_buf(dst, src) -> atom proc[mem(space_dst), mem(space_src)]
view_buf(buffer, offset, N) -> buf_view(R, space, T, N) proc[mem(space)]
view_view(view, offset, N) -> buf_view(R, space, T, N) proc[mem(space)]
read_view(view, index) -> T proc[mem(space)]
write_view(view, index, value) -> atom proc[mem(space)]
read_view_le16(view, offset) -> uint16 proc[mem(space)]     // also le32, le64, be16, be32, be64
write_view_le16(view, offset, value) -> atom proc[mem(space)]     // also le32, le64, be16, be32, be64
copy_view(dst, src) -> atom proc[mem(space_dst), mem(space_src)]
xor_view(dst, src) -> atom proc[mem(space_dst), mem(space_src)]
fill_view(view, value) -> atom proc[mem(space)]
con_time_view_eq(region, view_a, view_b) -> uint64 proc[mem(space)]
random_bytes_view(region, view, n) -> atom proc[mem(space), entropy]
```

`random_bytes` is described in §22.3.3, `zeroize` in §22.3.4, `con_time_buf_eq` in §22.3.5, the byte-order loads and stores in §22.3.6, the bulk buffer operations in §22.3.7 and buffer views, with the `*_view` forms of the operations above, in §22.3.8.

#### 22.3.3 Random Bytes

```
random_bytes(r: region(R, Space), b: buf(R, Space, uint8, N), n: int64) -> atom proc[mem(Space), entropy]
```

`random_bytes(r, b, n)` fills the first `n` bytes of the buffer `b` with bytes from the system entropy source and leaves the rest of the buffer unchanged. The region argument types as `region(R, Space)` for the region and space of the buffer. The result is an atom that signals completion and carries no information; bind it as `_: atom` and do not use its value.

```silica
fn fresh_key() -> int64 {
    sequence proc[mem(normal), entropy]
        L1: lifetime <- fresh_lifetime();
        r: region(L1, normal) <- alloc_region(normal);
        key: buf(L1, normal, uint8, 32) <- alloc_buf(r, 32);
        _: atom <- random_bytes(r, key, 32)
    produces
        pure 0
    end
}
```

- **Count.** `n` is an `int64` with `0 <= n <= N`. A literal `n` larger than a literal `N` is E2314 at compile time. A run-time `n` out of range ends the actor with `(:explicit, :buf_bounds)` (in `main`, the process abort of §12.3.3), as for an out-of-range index. `n = 0` writes nothing.
- **Effects.** The sequence declares `mem(Space)` of the buffer and `entropy` (§9.1.1): a missing `entropy` is E3014, a missing `mem` is E3002, an unused `entropy` is E3010.
- **Source failure.** When the entropy source fails, the actor whose code made the call ends with `(:explicit, :entropy_unavailable)`, which its supervisor sees like any other failure; in `main` the process aborts with the message "the random source is unavailable". No weak or partial bytes are ever returned.
- **Sources.** The bytes come from the operating system's entropy source on a hosted target and from the chip's hardware random number generator on a board. By port: macOS: `getentropy`; Linux, AArch64 and x86-64: the `getrandom` system call; STM32-L476RG_raw: the RNG peripheral, clocked at 48 MHz from PLLSAI1, which is started on the first use, with the data-ready flag polled, and the seed and clock error flags, a timeout, and two equal consecutive words from the continuous test counted as source failures; ESP32-S3_raw: the RNG data register `RNG_DATA_REG`.
- **Known limitation, ESP32-S3_raw.** The ESP32-S3 RNG data register has no status or health bit, so the runtime cannot detect a failure of the source: `random_bytes` there never ends the actor with `:entropy_unavailable`. The register is a hardware random number generator only while the RF subsystem (Wi-Fi or Bluetooth) or the SAR ADC entropy source is enabled; otherwise it delivers pseudo-random values. The Silica runtime does not yet enable either source, so on that board `random_bytes` must not be relied on for keys or other secrets. This limitation is accepted and documented (Lee, 2026-12-08); a program that needs key-grade randomness on the ESP32-S3 must enable the RF subsystem or the SAR ADC entropy source itself.

**Errors.** `random_bytes` takes three arguments, `(region, buf, n)`: another count is **E2005**. A result bound to another type than an atom is **E2003**. The buffer argument is a `buf(R, Space, uint8, N)`: any other is **E2010**. A literal `n` larger than the buffer's literal length is **E2314**.

#### 22.3.4 Zeroize

```
zeroize(r: region(R, Space), b: buf(R, Space, T, N)) -> atom proc[mem(Space)]
```

`zeroize(r, b)` sets every element of the buffer `b` to zero, for a buffer of any element type `T` and any capacity `N`. It always clears the whole buffer; there is no count. The result is an atom that signals completion and carries no information; bind it as `_: atom`.

```silica
fn wipe_key() -> int64 {
    sequence proc[mem(normal)]
        L1: lifetime <- fresh_lifetime();
        r: region(L1, normal) <- alloc_region(normal);
        key: buf(L1, normal, uint8, 32) <- alloc_buf(r, 32);
        _: atom <- zeroize(r, key)
    produces
        pure 0
    end
}
```

- **Effects.** The sequence declares the `mem(Space)` of the buffer, as `write_buf` does; a missing `mem` is E3002. There is no other effect.
- **Argument types.** The second argument must be a buffer; any other type is E2010. The region argument types as `region(R, Space)` for the region and space of the buffer.
- **Never removed.** The compiler never removes, merges, reorders away or shortens a `zeroize` call, including a call whose buffer is not read afterwards (the purpose of the call is to leave no secret behind in memory). The compiler's work-avoidance rules never apply to it: a call is not a redundant store, a dead write or a repeated computation of the same value (the rules of `silica-specification-additional.md` 3.2 to 3.8, none of which is implemented yet, are to treat `zeroize` as exempt when they are).
- `zeroize` clears the buffer's elements only. It does not clear copies the program has already made, such as values read into variables, registers or other buffers.

**Errors.** `zeroize` takes two arguments, `(region, buf)`: another count is **E2005**. A result bound to another type than an atom is **E2003**. An argument that is not a `buf(R, Space, T, N)` (a `buf_view` included) is **E2010**.

#### 22.3.5 Constant-Time Buffer Comparison

```
con_time_buf_eq(r: region(R, Space), a: buf(R, Space, T, N), b: buf(R, Space, T, M)) -> uint64 proc[mem(Space)]
```

`con_time_buf_eq(r, a, b)` compares the two whole buffers `a` and `b` in constant time and returns a `uint64` mask: all ones (18446744073709551615) when every element of `a` equals the element of `b` at the same index, otherwise 0. The mask feeds `con_time_select` (§7.3.2) directly. Intended uses are the re-encryption check of ML-KEM decapsulation and the checking of MACs and tags. See also §7.3.2.

```silica
fn tags_match(r: region(L1, normal), a: buf(L1, normal, uint8, 16), b: buf(L1, normal, uint8, 16)) -> uint64 {
    sequence proc[mem(normal)]
        m: uint64 <- con_time_buf_eq(r, a, b)
    produces
        pure m
    end
}
```

- **Argument types.** Both buffers are `buf(R, Space, T, N)` in the region passed as the first argument, and `T` is `uint8`, `uint16`, `uint32` or `uint64`, the same for both. Any other element type, signed or unsigned-mismatched, is E2003: "con_time_buf_eq works on two buffers of uint8, uint16, uint32 or uint64 elements, both of one element type; got <Ta> and <Tb>". An argument that is not a buffer is E2010; a wrong number of arguments is E2005. The result binds only to `uint64`; any other bound type is E2003.
- **Lengths.** Two buffers whose literal lengths differ are E2313: "buffer length mismatch: con_time_buf_eq compares buffers of different lengths: 32 and 16". When the lengths are known only at run time and differ, the result is 0 and neither buffer is read past its length. Two buffers of length zero compare equal (all ones).
- **Effects.** The sequence declares the `mem(Space)` of the buffers, as `read_buf` does; a missing `mem` is E3002. There is no other effect.
- **Timing.** The loop always walks the full length of the buffers, which is public, with no early exit. Each element pair is combined by XOR and the differences are accumulated by OR; the mask is then formed without a branch. The only branches depend on the lengths, never on element values, so the running time does not depend on where, or whether, the buffers differ.
- **Context.** The call needs a sequence, so it cannot be held by a `con_time_fn` (E4056, as for `zeroize`, §3.4.1.3).

#### 22.3.6 Byte-Order Loads and Stores

```
read_buf_le16(b, offset) -> uint16 proc[mem(Space)]     read_buf_be16(b, offset) -> uint16 proc[mem(Space)]
read_buf_le32(b, offset) -> uint32 proc[mem(Space)]     read_buf_be32(b, offset) -> uint32 proc[mem(Space)]
read_buf_le64(b, offset) -> uint64 proc[mem(Space)]     read_buf_be64(b, offset) -> uint64 proc[mem(Space)]
write_buf_le16(b, offset, value) -> atom proc[mem(Space)]     write_buf_be16(b, offset, value) -> atom proc[mem(Space)]
write_buf_le32(b, offset, value) -> atom proc[mem(Space)]     write_buf_be32(b, offset, value) -> atom proc[mem(Space)]
write_buf_le64(b, offset, value) -> atom proc[mem(Space)]     write_buf_be64(b, offset, value) -> atom proc[mem(Space)]
```

Each `read_buf_leW` / `read_buf_beW` reads the W/8 bytes of the `uint8` buffer `b` that start at byte `offset` as one little-endian or big-endian word and returns it as a `uint16`, `uint32` or `uint64`. Each `write_buf_leW` / `write_buf_beW` stores a word of that width into those bytes and returns an atom that signals completion; bind it as `_: atom`. Hashes read message words big-endian (SHA-2) or little-endian (Keccak), and ML-KEM and ML-DSA pack coefficients to and from bytes. One call and one bounds check replace two, four or eight `read_buf` calls with shifts. Like `read_buf` and `write_buf` (§12.3.2) the builtins take no region argument.

```silica
fn word_round_trip(r: region(L1, normal), src: buf(L1, normal, uint8, 16), dst: buf(L1, normal, uint8, 16)) -> uint32 {
    sequence proc[mem(normal)]
        w: uint32 <- read_buf_be32(src, 4);
        _: atom <- write_buf_le64(dst, 8, 1099511627776)
    produces
        pure w
    end
}
```

- **Argument types.** The buffer is `buf(R, Space, uint8, N)`. Another element type is E2003: "read_buf_be32 works on a buffer of uint8 elements; got buf(...)". A first argument that is not a buffer is E2010: "read_buf_be16: first argument must have buf(R, Space, uint8, N) type". A wrong argument count is E2005: "read_buf_le16 requires 2 arguments: (buffer, offset)".
- **Offset and width.** `offset` is a byte offset. The word of width W (2, 4 or 8 bytes) occupies the bytes `offset` to `offset + W - 1`. Any offset is allowed; there is no alignment requirement.
- **Byte order.** The order is that of the bytes in the buffer and is the same on every target. With the bytes `[0x01, 0x02]` at `offset`, `read_buf_le16` gives `0x0201` and `read_buf_be16` gives `0x0102`. The result type is exactly the width of the word; nothing is extended.
- **Bounds.** The access is valid when `offset + W <= N`, checked once per word. A literal offset out of range for a literal length is E2314: "buffer offset out of range: read_buf_le32 at literal offset 13 needs bytes 13 to 16 but buf(L1, normal, uint8, 16) holds 16". A run-time offset out of range ends the actor with `(:explicit, :buf_bounds)` (abort 71 in `main`), as `read_buf` does (§12.3.3), and the access is never performed. A negative run-time offset is out of range.
- **Value and result types.** The value of a write has exactly the type `uint16`, `uint32` or `uint64` of its width; any other type is E2003, a type mismatch on the value, and nothing is truncated silently. A read bound to a different type is E2003: "read_buf_le64 returns uint64, got uint32".
- **Effects.** The sequence declares the `mem(Space)` of the buffer, as `read_buf` and `write_buf` do; a missing `mem` is E3002. There is no other effect.
- **Context.** The calls need a sequence with `mem`, so a `con_time_fn` cannot hold them (E4056, as for `read_buf`).

#### 22.3.7 Bulk Buffer Operations

```
copy_buf(dst: buf(R1, Space1, T, N), src: buf(R2, Space2, T, N)) -> atom proc[mem(Space1), mem(Space2)]
xor_buf(dst: buf(R1, Space1, T, N), src: buf(R2, Space2, T, N)) -> atom proc[mem(Space1), mem(Space2)]
fill_buf(b: buf(R, Space, T, N), value: T) -> atom proc[mem(Space)]
```

`copy_buf(dst, src)` gives every element of `dst` the value of the same element of `src`. `xor_buf(dst, src)` sets `dst[i]` to `dst[i] bxor src[i]` for every element. `fill_buf(b, value)` gives every element of `b` the value `value`. Each returns an atom that signals completion; bind it as `_: atom`. They serve for copying keys and seeds, clearing or presetting working buffers, and XORing a block into a hash state (Keccak absorb, HMAC pads, AES-CTR keystream). One call and one length check replace a loop of `read_buf` / `write_buf` calls. The operations take whole buffers only, with no offsets and no count: an offset or count that is in range but wrong gives a silently partial copy, fill or XOR, so a sub-range is to be formed in one place, a later buffer-view feature. Like `read_buf` and `write_buf` (§12.3.2) the builtins take no region argument.

```silica
fn absorb_block(r: region(L1, normal), state: buf(L1, normal, uint64, 25), block: buf(L1, normal, uint64, 25)) -> int {
    sequence proc[mem(normal)]
        _: atom <- xor_buf(state, block)
    produces
        pure 0
    end
}
```

- **Argument types.** `dst` and `src` have exactly the same element type. For `copy_buf` and `fill_buf` it is `uint8`, `uint16`, `uint32`, `uint64`, `int8`, `int16`, `int32` or `int64`. For `xor_buf` it is `uint8`, `uint16`, `uint32` or `uint64` only, the rule of the `bxor` operator; otherwise E2003: "xor_buf works on two buffers of uint8, uint16, uint32 or uint64 elements, both of one element type; got int8 and int8". An argument that is not a buffer is E2010: "copy_buf: both arguments must have buf(R, Space, T, N) type". A wrong argument count is E2005: "copy_buf requires 2 arguments: (dst, src)".
- **Regions and spaces.** `dst` and `src` may be in different regions and different spaces.
- **Lengths.** The two buffers have equal lengths. Two different literal lengths are E2313: "buffer length mismatch: copy_buf copies between buffers of different lengths: 32 and 16" (for `xor_buf`: "xor_buf combines buffers of different lengths: 32 and 16"). Lengths that differ only at run time end the actor with `(:explicit, :buf_bounds)` (abort 71 in `main`), as `read_buf` does (§12.3.3). The length is checked once per call. A zero-length buffer is valid and nothing is done.
- **Value of fill_buf.** The value has exactly the element type of the buffer; any other type is E2003, a type mismatch on the value, and nothing is truncated silently.
- **Same buffer.** `dst` and `src` may be the same buffer: `copy_buf` then changes nothing and `xor_buf` clears it.
- **Effects.** The sequence declares `mem(Space)` for each buffer's space, one `mem` if both are in one space; a missing one is E3002. There is no other effect.
- **Timing.** The running time depends only on the length of the buffers, never on their contents.
- **Zeroizing.** `fill_buf(b, 0)` is an ordinary write that an optimiser may remove if the buffer is not read again. To wipe secrets use `zeroize` (§22.3.4), which is never removed.
- **Context.** The calls need a sequence with `mem`, so a `con_time_fn` cannot hold them (E4056, as for `read_buf`).

#### 22.3.8 Buffer Views

```
buf_view(L, Space, T, N)
view_buf(b: buf(R, Space, T, M), offset: int64, N) -> buf_view(R, Space, T, N) proc[mem(Space)]
view_view(v: buf_view(R, Space, T, M), offset: int64, N) -> buf_view(R, Space, T, N) proc[mem(Space)]
```

A buffer view is a window of `N` consecutive elements of a buffer. It names part of a buffer without copying it. The type is `buf_view(L, Space, T, N)`: the lifetime `L`, the memory space and the element type are those of the buffer, and `N` is the length of the window. `N` is a non-negative integer literal and is part of the type; a view's length is always known at compile time. `buf_view` is a keyword.

`view_buf(b, offset, N)` makes a view of `N` elements of the buffer `b` that starts at element `offset`. `view_view(v, offset, N)` makes a view inside the view `v` in the same way; the offset counts from the first element of `v`. `N` is written as an integer literal in the call. `offset` is an `int64` and may be a run-time value. The call needs `mem(Space)` of its parent: it can end the actor with a bounds failure and it reads the buffer's length, so a `con_time_fn` cannot make a view (E4056, §3.4.1.3).

```silica
fn first_word(r: region(L1, normal), b: buf(L1, normal, uint8, 64)) -> uint32 {
    sequence proc[mem(normal)]
        w: buf_view(L1, normal, uint8, 8) <- view_buf(b, 16, 8);
        x: uint32 <- read_view_be32(w, 0)
    produces
        pure x
    end
}
```

**Bounds are checked once, when the view is made.** The compiler rejects a view that cannot lie inside its parent when the parent's length is a literal: `N` larger than the parent's length, or a literal `offset` with `offset + N` beyond it, is E2314 (`buffer view out of range: view_buf asks for 20 elements but buf(L1, normal, uint8, 16) has length 16`). A negative literal `offset` is E2314 too (`buffer view out of range: view_buf at literal offset -1 starts before element 0 of buf(L1, normal, uint8, 16)`). When the parent's length is a name or the offset is a run-time value, the check runs when the view is made: a view that does not fit, or a negative run-time offset, ends the actor with `(:explicit, :buf_bounds)` (abort 71 in `main`), as an out-of-range `read_buf` does (§12.3.3). A later access through the view is checked against `N`.

**Accessing a view.** The `*_view` built-ins act on a view the way their `*_buf` counterparts act on a buffer. Each takes one kind of value: a `*_buf` built-in takes a buffer and a `*_view` built-in takes a view. Giving a view to any `*_buf` built-in is E2010 and cites this section (`read_buf: first argument must have buf(R, Space, T, N) type; the argument is a buf_view, which read_view takes`), and the reverse is E2010 too. A built-in's other rules (element types, argument counts, effects) are those of its counterpart; a wrong argument count is E2005 and a wrong result type E2003.

| View built-in | Buffer counterpart | Section of the counterpart |
| --- | --- | --- |
| `read_view(v, i)` | `read_buf` | §12.3.2 |
| `write_view(v, i, x)` | `write_buf` | §12.3.2 |
| `read_view_le16`, `le32`, `le64`, `be16`, `be32`, `be64` | `read_buf_le16` and the others | §22.3.6 |
| `write_view_le16`, `le32`, `le64`, `be16`, `be32`, `be64` | `write_buf_le16` and the others | §22.3.6 |
| `copy_view(dst, src)` | `copy_buf` | §22.3.7 |
| `xor_view(dst, src)` | `xor_buf` | §22.3.7 |
| `fill_view(v, x)` | `fill_buf` | §22.3.7 |
| `con_time_view_eq(r, a, b)` | `con_time_buf_eq` | §22.3.5 |
| `random_bytes_view(r, v, n)` | `random_bytes` | §22.3.3 |
| none | `zeroize` | §22.3.4 |

An index outside the view's `N` elements, even when the buffer has an element there, is a bounds failure at run time (`(:explicit, :buf_bounds)`, abort 71 in `main`). `copy_view`, `xor_view` and `con_time_view_eq` require two views of the same length: two different literal lengths are E2313 (`buffer length mismatch: copy_view ...`). The byte-order forms read and write a whole word in a view of `uint8` elements.

**No `zeroize` for views.** `zeroize` takes a whole buffer only. A wipe of a window would leave the rest of the buffer, which may hold the same secret, unwiped. To wipe, call `zeroize` on the buffer; `zeroize` given a view is E2010 (`zeroize: second argument must have buf(R, Space, T, N) type; the argument is a buf_view and zeroize takes whole buffers only`).

**Overlap in `copy_view` and `xor_view`.** The two windows may be the same window, in which case `copy_view` changes nothing and `xor_view` clears the window. Two windows of one buffer that overlap in part are not allowed: the call ends with a bounds failure at run time, `(:explicit, :buf_bounds)` in an actor and abort 71 in `main`. The compiler does not detect a partial overlap at compile time; the run-time check is the only check. Windows that do not overlap, or windows of different buffers, copy normally.

**Where a view may go.** A view lives in the sequence that makes it and in the functions it is passed to. It may be bound to a name of its own (`w: buf_view(L1, normal, uint8, 8) <- view_buf(b, 0, 8);`) and may be a parameter of a named function, as the whole type of the parameter. It may be passed as an argument and made in the call: `bump(r, view_buf(b, 6, 4))`. A function that takes a view carries the region of the view's buffer as a `region(L, Space)` parameter of the same signature. Nothing else is allowed:

- **E2324.** A view is returned from a function, alone or inside another value; is a field of a record, an element of a tuple, list or sum, the target of a `ref` or an element of a buffer; is part of a function type; is a parameter of a foreign function (a foreign function declared with a view parameter); is an element of a tuple pattern or a parameter of a function literal; or is used as a type argument or part of a literal's type. The message states which. Bind a view to a name of its own, or pass it to a named function, and return the buffer or the numbers you read from it.
  The type checker also reports E2324 for a tuple, list or record literal that holds a view, even when no type is written. The message is `this <tuple|list|record> literal is a value that holds a view: a buf_view cannot be stored inside another value (a record, a tuple, a list, a sum, a ref or a buffer element); a view may only be bound to a name of its own or be passed whole to a named function`, located at the literal. The rule holds for a literal given as an argument, bound to a name (including `_`), used as a case-arm value or used as a function's tail expression. When a call passes its own check with such a literal as an argument, the message is `<callee>: an argument is a literal that holds a view: a buf_view cannot be stored inside another value (...); a view may only be bound to a name of its own or be passed whole to a named function`, located at the call.
- **E2326.** A view, or a value that holds one, is an argument to a foreign function: `<callee>: an argument is a view or holds one; a buf_view cannot be passed to foreign code: it has no length word and foreign code could reach outside the window; pass the whole buffer`. A pointer-plus-length pair is no exception. A foreign function declared with a view parameter is E2324, not E2326 (§26.3.6). A helper may take a view and pass something else to foreign code, for example an element read from the view with `read_view`, or the whole buffer.
- **E2003.** A view name where a type that is not a view is expected: the value given to `write_buf`, `write_ref`, `alloc_ref` or `prepend`, or a tail expression or case-arm value of a function that does not return a view. A view given as a field value in a record literal is E2324, reported at the literal, as for any literal that holds a view. The message is `type mismatch: <name> is a buf_view and <expected type> is expected here; a view is not a buffer and cannot be stored inside another value (a record, a tuple, a list, a sum, a ref or a buffer element): it may only be bound to a name of its own or be passed whole to a named function that takes a buf_view`, and it cites this section.
- **E2003 (lifetime).** A view travels with the region it was made in. A view of lifetime `L1` where lifetime `L2` is expected is E2003 and cites this section: `type mismatch: v is a view of lifetime L1, but parameter 1 of first belongs to lifetime L2 in this call (the lifetime of the region or of another argument passed with it); a buffer, view or reference travels with the region it was made in: pass v together with that region`. Outside a call argument the text is `type mismatch: v is a view of lifetime L1, but lifetime L2 is expected here; ...`. Pass the view together with the region it was made in (§10.3.1).
- **E2325.** A view or a value that holds one is an argument to an actor built-in (`cast`, `call`, `send`, `spawn`, `spawn_*`, `move`): a view cannot be sent in a message, be a spawn's initial state or cross to another actor. Send the buffer's contents or send the buffer with its region (§12.1.6).
- **E2323.** The signature of a function has `buf_view(L, ...)` but no `region(L, S)` parameter. Add the region to the same signature as a parameter `r: region(L, S)`. A bare buffer made with `alloc_buf(n)` or `alloc_buf_checked(n)` that is not passed to a foreign function is E2323 as well.
- **E2318.** Two views are compared with `==` or another comparison operator: `comparison operator == is not defined on ...: region, ref, ref?, buf, buf_view and device_window values have no equality or ordering` (§12.2.4).
- **E2100.** A nested `sequence` block produces a view. A view cannot leave the sequence that made it (§12.1.4).
- **E1072.** A function literal captures a name that is a view. A literal captures only names bound to integer literals (§3.3.6).
- **E2010.** A `buf_view` type with other than four parameters, an empty region or element type, a length that is not a non-negative integer literal, or an `offset` or `length` of `view_buf` or `view_view` that is not accepted: `view_buf: the length must be a non-negative integer literal; a view's length is part of its type`.
- **E2005**, **E2003.** `view_buf` and `view_view` take three arguments, `(buffer|view, offset, length)`, and return a `buf_view`; another argument count is E2005 and a result bound to another type is E2003.

A view does not exist after its sequence ends: its buffer's region may be released, and a view holds no length word of its own. Make the view where you use it.

### 22.4 Actor Operations

#### Spawning Actors
```
spawn(initial_state, behavior, stack_policy, state_policy [, core_id]) -> actor_ref proc[concurrency]
```

Creates a new actor with the given initial state and behavior function. The behavior function has type `(Msg, State) -> (:reply, Reply, State) | (:no_reply, State)`.

#### Synchronous Call (Request-Reply)
```
call(actor: actor_ref, message: ActorMessage) -> Reply proc[concurrency]
```

**Calls** an actor with a message and **blocks** until a reply is received. The target behavior must return `(:reply, reply_value, new_state)`. Returns the `reply_value` from the behavior. There is no timeout (§16.1.1). Raises `actor_not_found` if the actor has terminated or terminates before replying.

```
call_with_timeout(actor: actor_ref, message: ActorMessage, timeout_ms: uint64)
    -> (:reply, Reply) | :timeout   proc[concurrency]
```

As `call()`, but returns `:timeout` if no reply arrives within `timeout_ms` milliseconds. A reply that arrives later is discarded (§16.1.1.2).

#### Asynchronous Cast (Fire-and-Forget)
```
cast(actor: actor_ref, message: ActorMessage) -> boolean proc[concurrency]
```

**Casts** a message to an actor and **returns immediately** without waiting for a response. The target behavior should return `(:no_reply, new_state)`. Returns `true` when the message was enqueued and `false` if the actor doesn't exist or has terminated (§16.1.2).

#### Runtime Message Reception
```
recv([actor]) -> Msg proc[concurrency]          // Runtime internal
```

The `recv()` operation is a **runtime internal function** and cannot be called directly from user code. The runtime uses `recv()` internally to dequeue messages from the actor's mailbox.

#### Actor Self-Reference
```
self() -> actor_ref proc[concurrency]
```

Returns the current actor's reference. Can be used to `call` or `cast` back to the caller (for reply patterns in behaviors, or to include in message payloads).

```
actor_id(ref: actor_ref | dangerous_actor_ref | device_actor_ref | supervisor_ref) -> uint64   proc[concurrency]
```

Returns the 64-bit identity (§15.1.4) of the actor any reference type denotes.

```
get_actor_memory_usage(ref: actor_ref) -> { reserved: int64, committed: int64, retained: int64, high_water: int64 }   proc[concurrency]
```

Reports the actor's stack in bytes: its cap (0 when there is none), the stack chunks and state segments it holds now, what its release algorithm keeps of the stack while it is idle, and the most it has ever held (§15.1.2.2).

#### Actor Reference Identity Comparison
```
actor_ref_equal(left, right) -> boolean         // []
actor_ref_not_equal(left, right) -> boolean     // []
```

`actor_ref_equal` returns `true` when `left` and `right` denote the same actor, comparing the 64-bit identity of §15.1.4; it is equivalent to `left == right`. `actor_ref_not_equal` returns the negation, equivalent to `left != right`. Both arguments must have the **same** reference type: `actor_ref`, `dangerous_actor_ref`, `device_actor_ref`, or `supervisor_ref`. Mixing reference types is an error (`E2003`), and so is passing a value that is not a reference.

Both functions are **pure**. They carry effect `[]`, may be called anywhere an expression is allowed, and do not require `concurrency`. They read only the reference words the caller already holds; they do not contact the actors and do not report whether either actor is still alive.

Because an identity is never reused (§15.1.4), a reference to an actor that has ended never equals a reference to its replacement. A supervisor that restarts a child therefore produces a reference for which `actor_ref_not_equal(new_ref, old_ref)` is `true` (§15.4.12.2).

```
first: actor_ref <- ...;
second: actor_ref <- ...;
restarted: boolean <- actor_ref_not_equal(second, first);
```

#### Ending Actors
```
stop_self(reason: :normal | (:explicit, atom)) -> :ok   proc[concurrency]
fail_self(reason: atom) -> !                            proc[concurrency]
kill_abnormal(target: actor_ref | atom) -> :ok          proc[concurrency]
```

- `stop_self` ends the calling actor once its current dispatch returns (§15.1.2.3).
- `fail_self` ends the calling actor at once, with `failure_reason` `(:explicit, reason)`.
- `kill_abnormal` ends `target` at once, with `failure_reason` `(:explicit, :killed)`. The target's supervisor, if any, applies its restart policy. It returns `:ok` whether or not the target was still alive. `target` may be a registered name, resolved in the ordinary registry (§20.3.1); `:ok` is returned when no actor holds the name. `target` must not be the calling actor (§15.1.2.3).

**Note**: `call()` and `cast()` may be used from within actor behavior functions (and elsewhere) when the enclosing `sequence` declares the required effects (see §15.1.2, §16.1).

**Core id parameter:**
The `spawn()` function accepts an optional last argument, after the stack policy and the state policy: a **`uint64`** logical core id, or **`core_id(n)`** with **`n: uint64`**. Lists of ids, `performance_cores`, and `efficiency_cores` are not accepted; use topology builtins to pick an id, then pass it here.

**Stack policy parameter:**
Every spawn form takes a `stack_policy(reserve, release)` value (§15.1.2.2) as its last required argument, before the optional core id. `reserve` is an optional cap on the bytes of the actor's stack chunks and state segments; `0` means no cap, and no size is declared for the default. `release` names one of the five release algorithms of §15.1.2.2, which decide how many chunks the actor keeps while idle. There is no spawn without a stack policy.

### 22.5 Print Functions

All print functions require the `device_io` effect.

#### 22.5.1 String Printing
```
print(value: string) -> atom proc[device_io]
println(value: string) -> atom proc[device_io]
```

#### 22.5.2 Numeric Printing
```
print_int8(value: int8) -> atom proc[device_io]
print_int16(value: int16) -> atom proc[device_io]
print_int32(value: int32) -> atom proc[device_io]
print_int64(value: int64) -> atom proc[device_io]
```

#### 22.5.3 Floating-Point Printing
```
print_float16(value: float16) -> atom proc[device_io]
print_float32(value: float32) -> atom proc[device_io]
print_float64(value: float64) -> atom proc[device_io]
```

#### 22.5.4 Other Type Printing
```
print_boolean(value: boolean) -> atom proc[device_io]
print_char(value: char) -> atom proc[device_io]
```

### 22.6 File I/O Functions

All file I/O functions require the `device_io` effect.

#### 22.6.1 File Reading
```
read_file(path: string) -> string proc[device_io]
read_lines(path: string) -> list<string> proc[device_io]
```

#### 22.6.2 File Writing
```
write_file(path: string, content: string) -> atom proc[device_io]
append_file(path: string, content: string) -> boolean proc[device_io]
```

#### 22.6.3 File Operations
```
file_exists(path: string) -> boolean proc[device_io]
delete_file(path: string) -> boolean proc[device_io]
get_file_size(path: string) -> int64 proc[device_io]
```

#### 22.6.4 Directory Operations
```
create_directory(path: string) -> atom proc[device_io]
remove_directory(path: string) -> atom proc[device_io]
list_directory(path: string) -> list<string> proc[device_io]
```

### 22.7 String Operations

String operations are pure functions (no effects required).

#### 22.7.1 String Length
```
length_bytes(s: string) -> int64           // exact byte count, including 0x00
length_chars(s: string) -> int64           // UTF-8 characters; a byte outside a
                                           // well-formed sequence counts as one
```

These are the only user-available functions for finding the length of strings.

#### 22.7.2 String Manipulation
```
concat(a: string, b: string) -> string
substring(s: string, start: int64, end: int64) -> string   // character-based indices;
                                                           // byte offsets when not
                                                           // valid UTF-8 (see 5.3.2)
substring_until_char(s: string, start: int64, char: char) -> string
```

#### 22.7.3 String Predicates
```
starts_with(s: string, prefix: string) -> boolean
ends_with(s: string, suffix: string) -> boolean
contains(s: string, substr: string) -> boolean
```

### 22.8 Process Execution

```
program_args() -> List[string, mem(normal)] proc[device_io]
```

Return the arguments the program was started with, without the program's name. Callable only in the body of
`main` (§5.4.1).

```
exec_command(command: string, args: list<string>) -> string proc[device_io]
```

Execute a system command and return its output.

### 22.9 System Information

```
get_cpu_topology_info() -> string proc[device_io]
```

Get CPU topology information as a JSON string.

### 22.10 CPU Affinity Operations

**Note.** Moving an actor to another core is `migrate_actor` (§15.1.2) or a `pin_actor_to_*` helper. The older three-argument builtin `move` was removed from the compilers on 2026-10-16; it is not part of the language, and a call such as `move(w, 0, 0)` is an unknown function (E2007).

**CPU Affinity Types:**
```
type numa_info = {
    id: int,
    cores: List[uint64,normal],
    memory_ranges: List[memory_range,normal]
}

type memory_range = {
    start_address: int,
    size: int,
    latency: int  // relative latency to this NUMA node
}

type cache_info = {
    levels: List[cache_level,normal]
}

type cache_level = {
    level: int,  // L1, L2, L3
    size_kb: int,
    line_size: int,
    associativity: int,
    shared_cores: List[uint64,normal]
}

type cpu_topology = {
    cores: List[core_info,normal],
    numa_nodes: List[numa_info,normal],
    cache_hierarchy: cache_info
}

type core_info = {
    id: uint64,
    core_type: core_type,  // efficiency | performance
    capabilities: List[string,normal],
    frequency_mhz: int
}

type core_type = efficiency | performance

type affinity_error =
    InvalidCoreId
  | CoreUnavailable
  | PermissionDenied
  | ResourceExhausted

type priority_level = :low | :normal | :high
```

**CPU Affinity Functions:**
These built-ins are part of the actor runtime and scheduler surface. **Every function listed below requires `proc[concurrency]`**, consistent with §22.4 Actor Operations and with how the self-hosted compiler classifies actor runtime helpers (topology discovery, pinning, removal, and priority). They are not pure, effect-free operations.

```
// CPU topology and status discovery
get_cpu_topology() -> cpu_topology
get_efficiency_cores() -> List[uint64,normal]
get_performance_cores() -> List[uint64,normal]
get_core_capabilities(core_id: uint64) -> :no_such_core | core_info

// Actor placement. Every actor is pinned from spawn until it terminates (§15.1.2).
// Each of the following moves the actor to another core; none of them unpins it.
// migrate_actor: moves the actor from whatever core it is on to target_core; returns :ok or an error atom
migrate_actor(actor: actor_ref, target_core: uint64) -> :ok | :invalid_target | :actor_not_found | :migration_blocked
// pin_actor_* helpers return (int64, affinity_error): (1, _) on success, (0, error) on failure
pin_actor_to_core(actor: actor_ref, core_id: uint64) -> (int64, affinity_error)     // move to core_id
pin_actor_to_efficiency_core(actor: actor_ref) -> (int64, affinity_error)          // move to an efficiency core
pin_actor_to_performance_core(actor: actor_ref) -> (int64, affinity_error)         // move to a performance core
pin_actor_realtime(actor: actor_ref, priority: int) -> (int64, affinity_error)     // real-time priority on its current core

// Actor removal: terminates the actor normally; its pinning ends with it
remove_actor(actor: actor_ref) -> (int64, affinity_error)

// Advanced scheduling hints
set_actor_priority(actor: actor_ref, priority: priority_level) -> :ok | :actor_not_found

// Scheduler policy: one policy in force for the whole program, applied by each core's (hosted: each carrier's) scheduler to its own ready actors
set_scheduler_policy(policy: atom) -> :ok | :invalid_policy

// Placement query: the index of the carrier an actor is bound to (hosted targets)
actor_carrier_index(actor: actor_ref) -> int64
```

**Error Handling:**
The `pin_actor_*` helpers and `remove_actor` return a tuple `(int64, affinity_error)` (`migrate_actor` returns `:ok` or one of the error atoms listed in §15.1.2). `remove_actor` must not name the calling actor (§15.1.2.3).
- On success: `(1, affinity_error)` where `affinity_error` is empty/unused
- On failure: `(0, affinity_error)` where `affinity_error` indicates the failure reason

**Priority levels.** `priority_level` is a hint to the per-core scheduler (§23.1.1). Among the actors on one core that have messages waiting, the scheduler starts dispatches for `:high` actors before `:normal` ones, and `:normal` before `:low`. It must still start a dispatch for every actor with a waiting message within a bounded number of dispatches, so no priority starves another. Every actor starts at `:normal`. A priority changes which actor runs next, never how an actor's own messages are ordered, and never interrupts a dispatch.

**Scheduler policy.** `set_scheduler_policy(policy)` selects how each core's scheduler orders the actors that have messages waiting. The program names one of four atoms, and the answer is `:ok`; any other atom is rejected with `:invalid_policy` and the policy in force does not change. The call names no core: one policy is in force for the whole program, and every core, on a hosted target every carrier, applies it to its own ready actors. A change takes effect at the next push or pop of each ready queue and leaves queued actors where they are. The default is `:priority_fifo`. None of the policies preempts a dispatch (§15.1.2).

- `:priority_fifo`: the waiting actor of the highest `priority_level` runs next, and actors of one level run in arrival order. Strict: a program whose `:high` actors always have messages waiting starves the lower levels, and a program that cannot allow that selects `:weighted_fair` or `:lottery`.
- `:round_robin`: priority levels are ignored and the waiting actors run in strict arrival order.
- `:weighted_fair`: deficit round robin over the three levels with quanta of 4 dispatches for `:high`, 2 for `:normal` and 1 for `:low`; an empty level forfeits its quantum. No level starves: a `:low` actor waits at most 4 + 2 dispatches.
- `:lottery`: a level is drawn at random in proportion to its weight (4, 2, 1) times the number of its waiting actors, and the head of that level runs. No level starves in expectation; there is no hard bound.

**Carrier query.** `actor_carrier_index(actor)` returns the zero-based index of the carrier thread the actor is bound to, as an `int64`. It takes exactly one argument of type `actor_ref` (any other count or type is E2005) and requires `proc[concurrency]`. It returns `-1`, and does not fail, for a dangerous actor (which has a thread of its own and no carrier) and for a reference that names no actor. A migration that has been requested but not yet applied (§15.1.2, dispatch boundary) is not reported: the result is the carrier the actor is bound to now. On a hosted target an actor placed on core `c` is bound to carrier `c mod N`, where `N` is the carrier count.

**Implementation status (2026-10-21).** The four scheduler policies are implemented on the ESP32-S3 and on the three hosted targets (on each carrier, as above). `actor_carrier_index` is implemented on the three hosted targets only; the ESP32-S3 emitter has no lowering for it.

**`get_core_capabilities(core_id)` result contract:**

The static return type is `:no_such_core | core_info`, an inline sum (§3.4.2). The atom `:no_such_core` is the answer when `core_id` names no logical core of this machine or the host cannot answer the query; otherwise the `core_info` record describes that core, its `id` equal to `core_id`, consistent with `get_cpu_topology().cores` and with `get_efficiency_cores()` / `get_performance_cores()`. The result is matched with a `case` (a record arm and an atom arm); binding it directly to the record type is a type error (E2003). No record with a sentinel `id` exists. Implementations **must** distinguish success from query failure without relying on effects or exceptions:

- **Success (the `core_info` record):** `id` equals `core_id`. `core_type` is `efficiency` or `performance`. **`capabilities`** lists implementation-defined feature **strings** (for example sysctl-derived **`optional.*`** / **`optional.arm.FEAT_*`** tokens on **Apple Silicon + macOS**—see [`cpu_topology_implementation_plan.md`](./Phase1_TODOs/cpu_topology_implementation_plan.md)). **`frequency_mhz`** is the nominal or max clock in **MHz** when the host reports it; **`0`** means **not reported** by that implementation’s discovery path (distinct from failure, which is the atom `:no_such_core`).
- **Failure (the atom `:no_such_core`):** the result carries no `core_type`, `capabilities` or `frequency_mhz`; a program reads those fields only in the record arm of its `case`. Typical failure conditions include an invalid or out-of-range `core_id` (any `uint64` that names no core, including the largest, `18446744073709551615`), host query failure, or unsupported platform for structured discovery.
- **Allocation failure:** If the runtime cannot allocate memory for the `core_info` record, behavior is **implementation-defined** (for example a null or invalid reference where the ABI returns a pointer).

Platform-specific sysctl keys, NUMA layout, and cache-level details for **Apple Silicon on macOS** are described in [`cpu_topology_implementation_plan.md`](./Phase1_TODOs/cpu_topology_implementation_plan.md) (that document is scoped to that runtime; other platforms need their own notes).

**Actor Pinning Behavior:**
All actors are pinned from spawn until they terminate (Actor Pinning Policy, §15.1.2). A pinned actor:
- Runs only on its core on an OS-free target, or only on the carrier thread for its core on an OS-hosted target (where the OS may still share or move that thread)
- Changes core only when the program calls `migrate_actor` or a `pin_actor_to_*` helper, after which it is pinned to the new core
- Is never moved by the runtime: not for thermal management, power optimization, load, or NUMA locality
- Stops being pinned only by terminating (normal exit, `remove_actor`, `kill_abnormal`, supervisor termination, or failure)

`unpin_actor` is not part of the language: an actor has no unpinned state.

Example usage:
```silica
// Move the actor to core 2 (it is pinned there afterwards)
(result: int64, error: affinity_error) <- pin_actor_to_core(actor_ref, 2);
case result of {
    1 -> // Success, actor now pinned to core 2
    0 -> // Failure, check error for reason
}

// Terminate the actor normally (its pinning ends with it)
(remove_result: int64, remove_error: affinity_error) <- remove_actor(actor_ref);
case remove_result of {
    1 -> // Success, actor removed
    0 -> // Failure, check error for reason
}
```

### 22.11 SVE Vector Length Queries

SVE vector length query functions are built-in runtime functions (no effects required):

```
// Get SVE vector length in bytes (hardware vector length)
get_sve_vector_length() -> int
```

**Note**: This function queries the runtime SVE vector length in bytes. To determine how many elements of a specific type fit in one SVE vector, divide the vector length by the size of the element type using `size_of()`.

Example usage:
```silica
vector_bytes: int <- get_sve_vector_length();
int32_size: int <- size_of<int32>();
int32_elements: int <- vector_bytes / int32_size;
// int32_elements indicates how many int32 values fit in one SVE vector
```

### 22.12 Atomic Operations
```
atomic_load(ref, order) -> T proc[mem(space), atomic]
atomic_store(ref, value, order) -> atom proc[mem(space), atomic]
atomic_fetch_add(ref, delta, order) -> T proc[mem(space), atomic]
atomic_compare_exchange(ref, expected, new_val, order)
    -> (:ok, T) | (:fail, T) proc[mem(space), atomic]
```

### 22.13 Type Operations
```
size_of<T>() -> int                    // size in bytes
align_of<T>() -> int                   // alignment requirement
type_name<T>() -> string               // type name as string
```

**Note**: The `size_of<T>()`, `align_of<T>()`, and `type_name<T>()` functions use generic-like syntax for documentation purposes, but Silica requires concrete type arguments at compile time. For example, `size_of<int64>()` or `size_of<Point>()` where `Point` is a concrete struct type.

### 22.14 Runtime Operations
```
random_int(min: int, max: int) -> int proc[]
hash<T>(value: T) -> int               // stable hash function
```

A runtime operation called with the wrong number of arguments is **E2005**, with an argument or result of the wrong type **E2003**. A `call_with_timeout`, `call` or `cast` to an actor whose calling convention does not match is E2237 or E2238 (§16.2.6).

#### 22.14.1 Clocks
```
monotonic_time() -> int64   proc[concurrency]   // nanoseconds since an arbitrary origin
monotonic_time_uint64() -> uint64   proc[concurrency]   // the same clock, typed uint64
current_time() -> int64     proc[concurrency]   // milliseconds since the Unix epoch
```

- `monotonic_time` never decreases while the program runs. Its origin is fixed when the program starts, and the value means nothing across program runs. All timeouts and timers use it.
- `monotonic_time_uint64` reads the same clock as `monotonic_time` and returns the same value typed `uint64`, so a reading can be compared with, or subtracted from, other `uint64` values (such as a `send_after` delay) without a conversion. There is no conversion between the two result types; each is used with values of its own type.
- `current_time` is wall-clock time. It can jump forwards or backwards when the system clock is set, so it is never used to measure intervals.
- All three read state outside the actor, so all three need `concurrency`.

#### 22.14.2 Timers
```
send_after(delay_ms: uint64, target: actor_ref, message: ActorMessage) -> timer_ref   proc[concurrency]
cancel_timer(timer: timer_ref) -> :cancelled | :not_found                             proc[concurrency]
```

- `send_after` casts `message` to `target` once `delay_ms` milliseconds have passed on the monotonic clock. The message is delivered no earlier than that, and may be later. The type rules for `cast()` apply at the `send_after` call (§16.2.6.3). A `delay_ms` of `0` enqueues the message at once.
- If `target` has ended when the timer fires, the message is dropped and nothing is raised. A timer is cancelled automatically when its target ends.
- `cancel_timer` returns `:cancelled` when the message had not yet been delivered; it then never will be. It returns `:not_found` when the timer has already fired or been cancelled. Any actor holding the `timer_ref` may cancel it.
- There is no `sleep`. Nothing blocks a dispatch waiting for time to pass (§15.1.2); an actor that must wait ends its dispatch and continues when a timer's message arrives.

**Note**: The `hash<T>()` function uses generic-like syntax for documentation, but requires concrete type arguments at compile time.

### 22.15 String Operations
```
length_bytes(s: string) -> int64            // byte length; one of two user-available string length functions
length_chars(s: string) -> int64           // character count; one of two user-available string length functions
string_concat(s1: string, s2: string) -> string
string_slice(s: string, start: int, end: int) -> string
string_to_int(s: string) -> Some(int) | None
int_to_string(n: int) -> string
```

### 22.16 Control Flow
```
panic(message: string) -> ! proc[]          // terminate with error
assert(condition: boolean, message: string) -> atom proc[]
unreachable() -> ! proc[]                   // mark unreachable code
```

### 22.17 Networking Operations

There are none. Networking is reached through Fifi (§20.4, §26.3). The number is kept so that existing references resolve.

### 22.18 Checked Integer Arithmetic
```
checked_int64_add(a: int64, b: int64) -> (boolean, int64)
checked_int64_mul(a: int64, b: int64) -> (boolean, int64)
checked_int64_add1(a: int64) -> (boolean, int64)
checked_int64_byte_size(count: int64, element_size: int64) -> (boolean, int64)
```

Pure. `(true, result)` when the result fits in `int64`; `(false, _)` on overflow (§5.7).


### 22.19 Wire Transport Builtins

Shared by every target; `encode` and `decode` themselves are §16.4.1. The byte-string builtins `byte_at`, `byte_slice`, `bytes_of` and `join_bytes` are transport operations: they are called inside a sequence that declares `transport` (§9.1.1), beside a `mem(...)` effect of any kind for the three that build a string (`byte_at` needs `transport` alone). The bit, atom and char built-ins below are pure.

```
byte_at(s: string, i: int64) -> int64                       // the byte at i, 0 to 255; out of range is a run-time failure. Inside the built-in wire modules (compiler/stdlib/wire_*) only: any integer type T the context names, `b: uint8 <- byte_at(s, i)`
byte_slice(s: string, start: int64, end: int64) -> string    // bytes start..end-1
bytes_of(parts: List[int64, S]) -> string                    // a string from byte values. Inside the built-in wire modules only: a List of any integer type, the low byte of each element
join_bytes(parts: List[string, S]) -> string                 // one-allocation concatenation
atom_name(a: atom) -> string                                 // the name without its colon
atom_index_of_name(s: string) -> int64                       // the atom's index, or -1
atom_of_bits(i: int64) -> atom                               // the atom at index i
float64_bits(f: float64) -> int64,  float64_of_bits(b: int64) -> float64
float32_bits(f: float32) -> int64,  float32_of_bits(b: int64) -> float32
char_code(c: char) -> int64,  char_of_code(n: int64) -> char
actor_ref_bits(a: actor_ref) -> int64,  actor_ref_of_word(w: int64) -> actor_ref
```

Silica has no data type conversions. In user code `byte_at` answers `int64` and `bytes_of` takes a `List[int64, S]`;
using `byte_at` with another integer type expected, or `bytes_of` over a list of another element type, is **E2003**. The
built-in wire modules (`compiler/stdlib/wire_*`) alone have the typed forms: there `byte_at` answers the byte in the
integer type its context expects (0 to 255, and for `int8` the byte's two's complement value, so 128 to 255 are -128 to -1)
and `bytes_of` takes a list of any integer type and writes the low byte of each element. A value therefore goes to and
from bytes in its own type, inside the wire module, and no built-in turns a value of one type into a value of another.

**Errors.** A call with another argument count than the signature has is **E2005** (`byte_at expects 2 argument(s)`). A call to `to_int8`, `to_int16`, `to_int32`, `to_int64`, `to_uint8`, `to_uint16`, `to_uint32` or `to_uint64`, or to `float32_to_float64`, `float64_to_float32`, `float16_to_float32` or `float32_to_float16`, is **E2007**: those built-ins do not exist. A result position of another type than the built-in returns is **E2003** (`byte_at returns int64, got expected type string`). The `con_time_*` built-ins have their own rules in §7.3.2.
## 23. Runtime System

### 23.1 Execution Environment

#### 23.1.1 Process Scheduler
The runtime provides a scheduler for process execution:

- **Fair Scheduling**: Actors on each core are scheduled fairly, one dispatch at a time
- **Switching at yield points only**: The scheduler switches to another actor only at a scheduler yield point: when a behavior returns, or when the running actor suspends to wait, for example for a call's reply (§15.1.2). It never preempts computation in the middle of a dispatch. Fairness is therefore between yield points: an actor with work waiting runs within a bounded number of other actors' turns, and long computation shares its core by splitting itself into several dispatches with `cast(self(), …)`
- **Priority Support**: `priority_level` hints (§22.10) choose which waiting actor is dispatched next
- **Placement**: Each actor runs on the core it is pinned to (§15.1.2); the scheduler shares a core's time among its actors and never balances load by moving actors between cores

#### 23.1.2 Actor Runtime
Actors are managed by the runtime:

- **Mailbox Management**: Each actor has a dedicated message queue
- **Message Delivery**: Asynchronous message delivery with ordering guarantees
- **Failure Isolation**: Actor failures don't affect the runtime or other actors
- **Resource Limits**: An implementation may limit an actor's memory. Mailboxes are unbounded (§16.2.2): no message is ever rejected because a queue is long

#### 23.1.3 CPU Scheduling and Affinity
The runtime provides intelligent CPU scheduling with optional affinity controls:

- **NUMA-Aware Scheduling**: Initial scheduling considers memory locality to minimize cross-NUMA communication latency
- **Core Affinity Control**: Developers pass a single **`uint64`** core id (or `core_id(...)`) at `spawn` time; the actor is pinned there until the program migrates it (`migrate_actor()` or a `pin_actor_to_*` helper) or it terminates
- **Core Type Awareness**: Distinguishes between efficiency cores (power-optimized) and performance cores (speed-optimized)
- **Program Migration**: Application code migrates actors with `migrate_actor()` to respond to thermal or load conditions; the runtime never does so on its own
- **Monitoring Support**: Runtime provides temperature and load information for application-driven optimization decisions
- **Real-Time Scheduling**: Optional real-time priority scheduling for latency-critical actors with CPU affinity guarantees

#### 23.1.4 Memory Manager
Region-based memory management:

- **Region Tracking**: Runtime tracks region lifetimes and ownership
- **Garbage-Free**: No garbage collection - explicit region deallocation
- **Safety Checks**: Bounds checking and region isolation enforcement
- **Optimization**: Region coalescing and memory layout optimization

### 23.2 Capability System

#### 23.2.1 Effect Capabilities
Runtime enforces effect capabilities:

- **Capability Tokens**: Processes carry capability tokens for allowed effects
- **Stack Inspection**: Runtime checks capabilities on effectful operations
- **Dynamic Checking**: Effect violations caught at runtime with clear errors
- **Performance**: Capability checks optimized for common cases

#### 23.2.2 Memory Capabilities
Memory access requires appropriate capabilities:

```
Memory Spaces:
- normal / normal_writeback: General-purpose memory allocation (write-back cacheable)
- normal_writethrough: Write-through cacheable memory (immediate visibility)
- normal_noncacheable: Non-cacheable memory (for DMA buffers, shared memory)
- atomic: Memory for atomic operations
- device: Memory-mapped device access (reserved for future driver library)
```

**Memory Space Characteristics:**

**Normal Memory (write-back):**
- Cached with write-back policy
- Best performance for most use cases
- Writes cached, flushed on eviction
- Use for: Application data, actor state, general buffers

**Normal Memory (write-through):**
- Cached with write-through policy
- Writes update cache and memory immediately
- Slightly slower but ensures immediate visibility
- Use for: Data shared with DMA devices, when coherency is critical

**Normal Memory (non-cacheable):**
- No caching, direct memory access
- Bypasses cache entirely
- Use for: DMA buffers, network packet buffers, shared memory with devices

**Atomic Memory:**
- Supports hardware atomic operations
- Required for atomic references
- Use for: Shared counters, lock-free data structures

**Device Memory:**
- Memory-mapped I/O space
- Reserved for future device driver library
- Application code should not use this directly

#### 23.2.3 Concurrency Capabilities
Concurrency operations require capabilities:

- `concurrency`: Actor spawning, message passing, and management
- `atomic`: Atomic memory operations
- `cpu_affinity`: CPU pinning and affinity controls
- `network_io`: Network communication: sockets, TCP, UDP, name resolution (core language, §20.4)

### 23.3 Error Handling and Recovery

#### 23.3.1 Runtime Errors
Runtime catches and reports errors:

- **Effect Violations**: Missing capability for operation
- **Memory Errors**: Bounds violations, invalid references
- **Type Errors**: Pattern match failures, invalid operations
- **Resource Exhaustion**: Out of memory, too many actors

#### 23.3.2 Error Propagation
Errors propagate through the process system:

```
fn safe_divide(x: int, y: int) -> Ok(int) | Error(string) {
    case y == 0 of {
        true -> Error("division by zero");
        false -> Ok(x / y)
    }
}

// Usage
sequence proc[device_io]
    result: Result<int, string> <- safe_divide(10, 0)
produces pure case result of {
        Ok(value) -> print(value);
        Error(msg) -> print("Error: " + msg);
    }
end
```

## 24. Implementation Requirements

### 24.1 Compiler Obligations

#### 24.1.1 Type Safety
The compiler must ensure:

- **Type Soundness**: Well-typed programs don't go wrong
- **Effect Tracking**: All effects properly tracked and enforced
- **Memory Safety**: No dangling pointers or use-after-free
- **Concurrency Safety**: No data races or invalid message casts

#### 24.1.2 Optimization Requirements
The compiler should perform:

- **Effect Checking**: Verify all effects are explicitly declared
- **Region Optimization**: Minimize region allocation overhead
- **Actor Optimization**: Optimize message passing and actor scheduling
- **Vectorization**: Automatic vectorization for suitable loops (when safe)

#### 24.1.3 Code Generation
Generated code must:

- **Preserve Semantics**: Maintain operational semantics of the specification
- **Runtime Integration**: Properly interface with the Silica runtime
- **Platform Specific**: Generate optimal AArch64 code
- **Debuggable**: Support debugging with source-level information

### 24.2 Runtime Requirements

#### 24.2.1 Memory Management
The runtime must provide:

- **Region Allocation**: Safe region creation and deallocation
- **Reference Tracking**: Valid reference checking
- **Bounds Checking**: Array and buffer bounds validation
- **Atomic Operations**: Hardware-accelerated atomic primitives

#### 24.2.2 Concurrency Management
The runtime must support:

- **Actor Scheduling**: Fair and efficient actor execution
- **Message Delivery**: Reliable, ordered message passing
- **Synchronization**: Proper happens-before relationships
- **Failure Handling**: Graceful actor failure and cleanup

#### 24.2.3 Effect Enforcement
The runtime must enforce:

- **Capability Checking**: Effect capability validation
- **Isolation**: Actor and process isolation
- **Resource Limits**: Prevent resource exhaustion attacks
- **Performance**: Efficient capability checking

### 24.3 Conformance Testing

#### 24.3.1 Language Conformance
Implementations must pass:

- **Type Checking Tests**: All examples in specification type-check
- **Execution Tests**: Programs execute with expected results
- **Safety Tests**: No memory corruption or race conditions
- **Performance Tests**: Reasonable performance characteristics

#### 24.3.2 Runtime Conformance
Runtime implementations must:

- **Preserve Semantics**: Match operational semantics
- **Handle Errors**: Proper error reporting and recovery
- **Scale**: Support reasonable numbers of actors and processes
- **Stability**: No crashes under normal operation

## 25. Error Handling

### 25.1 Error Types

#### 25.1.1 Runtime Errors
```
type runtime_error =
    EffectViolation(string)        // missing capability
  | MemoryError(string)           // memory corruption
  | BoundsError(string)           // array bounds violation
  | TypeError(string)             // type mismatch at runtime
  | ActorError(string)            // actor failure
```

#### 25.1.2 Compilation Errors
```
type compile_error =
    TypeError(string)             // static type error
  | EffectError(string)           // effect mismatch
  | SyntaxError(string)           // parse error
  | ModuleError(string)           // module resolution error
```

### 25.2 Error Propagation

#### 25.2.1 Result-Based Error Handling
Functions return results to indicate success or failure:

```
fn parse_number(s: string) -> result<int, string> {
    // attempt parsing, return Ok(value) or Error(message)
}

fn safe_operation() -> result<atom, runtime_error> proc[] {
    // operations that might fail at runtime
}
```

#### 25.2.2 Panic Mechanism
For unrecoverable errors:

```
fn panic(message: string) -> ! {
    // ends the current actor with failure_reason :language_error (§15.4.11.2);
    // the message goes into the unwind report
    // '!' indicates this function never returns normally
}
```

#### 25.2.3 Actor Failure
An actor that fails is reported to its supervisor (§15.4.10) and to any actor monitoring it, which receives `(:down, monitor_ref, actor_ref, failure_reason)` (§15.4.8.6):

```
fn failing_actor(msg: unit, state: unit) -> atom proc[concurrency] {
    case msg of
        () -> panic("intentional failure")
    end
}
```

When an actor executes guarded FFI, a platform runtime may be able to convert a recognized native fault into ordinary actor failure so that monitors and supervisors observe the usual failure/exit path. This is not a general guarantee for arbitrary C corruption. On macOS, the same-process guarded-FFI model, signal/Mach exception caveats, and the rule that signal handlers must not perform actor lifecycle work are described in [macos_crash_handling_for_silica.md](macos_crash_handling_for_silica.md). Other hosted or OS-free platforms need their own documents as support is added.

### 25.3 Error Recovery

#### 25.3.1 Supervision
Supervisors are runtime-managed and are created with `spawn_registered_supervisor`:

```silica
sup: supervisor_ref <- spawn_registered_supervisor(MySup, initial_state, :my_sup, stack_policy(0, :keep_last_message), state_policy(:keep_state_area));

reply: {
    tag: :child_started | :ok | :children | :count | :child_info | :error,
    child: actor_ref,
    status: atom,
    children: List[
        {
            id: atom,
            agent_type: atom,
            child: actor_ref,
            restart: :permanent | :temporary | :transient
        },
        mem(normal)
    ],
    count: int64,
    child_info: {
        id: atom,
        agent_type: atom,
        child: actor_ref,
        restart: :permanent | :temporary | :transient
    },
    error: atom
} <- call_supervisor(sup, {
    op: :add_child,
    child: {
        id: :worker,
        agent_type: :worker,
        initial_state: 0,
        behavior: worker_fn,
        restart: :permanent,
        shutdown: 0
    }
} impl SupervisorMessage {});
```

#### 25.3.2 Try-Catch Style
Monadic error handling:

```
sequence
    x: Result<T, Error> <- operation_that_might_fail()
produces pure case x of {
        Ok(result) -> continue_with(result);
        Error(err) -> handle_error(err);
    }
end
```

## 26. Platform Integration

### 26.1 AArch64 Architecture Support

#### 26.1.0 Hardware Architecture Integration

Silica's design fundamentally aligns with modern AArch64 chip architectures, providing optimizations that traditional languages cannot achieve.

**Cache Hierarchy Utilization:**
Silica's region-based memory model is designed to work optimally with modern CPU cache hierarchies (L1/L2/L3). Regions are allocated and managed to minimize cache thrashing and maximize cache locality:

- **Region Placement**: Runtime allocates regions to optimize for specific cache levels based on access patterns
- **Cache-Aware Scheduling**: Actor scheduling considers cache affinity to reduce cross-cache communication
- **Memory Layout**: Region-based allocation enables optimal memory layout for cache line utilization

**Cache Hierarchy Mapping:**
The compiler and runtime work together to map regions to cache levels:

1. **L1 Cache (Per-Core)**: Frequently accessed, small regions are placed to maximize L1 cache hits
2. **L2 Cache (Per-Core or Shared)**: Medium-sized regions with moderate access frequency target L2 cache
3. **L3 Cache (Shared)**: Large regions or infrequently accessed data are placed to utilize L3 cache
4. **Main Memory**: Very large regions or cold data are placed in main memory with cache line alignment

**Cache-Aware Region Allocation:**
```silica
// Runtime queries cache hierarchy
cache_info: cache_info <- get_cache_hierarchy()
// Returns cache levels with sizes, line sizes, and associativity

// Regions are automatically aligned to cache line boundaries
r: region(R, normal) <- alloc_region(normal)
// Compiler ensures region data structures align to cache lines (typically 64 bytes on AArch64)
```

**Cache Line Optimization:**
- Struct fields are arranged to minimize cache line false sharing
- Buffer allocations are aligned to cache line boundaries
- Region metadata is placed to avoid cache conflicts with region data

**Asymmetric Multiprocessing Support:**
AArch64's big.LITTLE and similar asymmetric designs are leveraged through Silica's actor model:

- **Core Type Awareness**: Runtime distinguishes between performance cores (high-speed) and efficiency cores (power-optimized)
- **Initial Task Placement**: An actor spawned without a core id is placed on an appropriate core type at spawn, and stays pinned there
- **Program-Driven Migration**: Programs migrate actors between core types with `migrate_actor()` in response to load and thermal conditions; the runtime never moves them on its own

**Memory Coherence and Interconnects:**
Silica's message-passing concurrency aligns with AArch64's cache-coherent interconnects:

- **Hardware-Assisted Messaging**: Actor communication leverages hardware message passing primitives where available
- **Coherence Protocol Optimization**: Region ownership reduces unnecessary coherence traffic
- **NUMA Optimization**: Cross-NUMA communication is minimized through intelligent actor placement

#### 26.1.1 Performance Guarantees

Silica provides formal performance guarantees that surpass traditional systems languages on AArch64 platforms.

**Memory Performance:**
- **Zero GC Overhead**: Region-based memory management eliminates garbage collection pauses
- **Hardware-Accelerated Safety**: MTE and PAC provide memory safety without software overhead
- **Optimal Cache Utilization**: Region-based allocation maximizes cache hit rates compared to stack-based approaches

**Concurrency Performance:**
- **Lock-Free Actor Communication**: Message passing eliminates locking overhead
- **NUMA-Aware Scheduling**: Automatic optimization for multi-socket systems
- **Hardware-Assisted Atomics**: Direct mapping to AArch64 atomic instructions

**Vector Performance:**
- **Native SVE Support**: Automatic scaling with hardware vector length
- **Hardware SIMD Acceleration**: Direct utilization of NEON and SVE instructions
- **Compiler Vectorization**: Automatic generation of vectorized code for suitable operations

**Comparative Performance Claims:**
Silica is designed to achieve C-level performance while providing memory safety and concurrency guarantees that C cannot offer:

- **Memory Safety Overhead**: ≤5% compared to unsafe C code
- **Concurrency Overhead**: ≤10% compared to hand-optimized thread-based C code
- **Vector Performance**: Equivalent to or better than C with hand-tuned SIMD intrinsics
- **Real-World Performance**: Silica applications typically outperform equivalent safe Rust code by 15-25% on AArch64

**Performance Benchmarks:**
Implementations must provide benchmarks demonstrating:
- Memory allocation/deallocation performance vs. C malloc/free
- Actor message passing throughput vs. thread-based communication
- Vector operation performance vs. C SIMD intrinsics
- Overall application performance vs. equivalent C and Rust implementations

#### 26.1.2 Instruction Selection
The compiler generates optimal AArch64 code:

- **Load/Store**: Efficient memory access patterns
- **Atomic Operations**: Direct mapping to LDXR/STXR instructions
- **Vector Instructions**: SVE/NEON code generation
- **Branch Prediction**: Optimal branch patterns

#### 26.1.3 Memory Model Mapping
Direct mapping to AArch64 memory model:

```
Silica Ordering    AArch64 Instruction
relaxed            LDR/STR
acquire            LDAR
release            STLR
acq_rel            LDAXR/STLXR + barriers
seq_cst            DMB + LDAR/STLR
```

#### 26.1.4 Hardware Features
Utilization of AArch64 hardware features:

- **Large Address Space**: 64-bit addressing
- **Memory Tagging**: Hardware-assisted bounds checking (MTE)
- **Pointer Authentication**: Code pointer protection (PAC)
- **Scalable Vectors**: SVE for data parallelism

#### 26.1.5 System Register Access Patterns and Privilege Levels

For comprehensive information about AArch64 system register access patterns, privilege levels, and fallback strategies, see Section 21.0.2 (AArch64 System Register Access).

**Register Access Examples Throughout Specification:**

The following sections document register access patterns:

- **Section 12.1.1.1 (AArch64 Memory Attribute Mapping)**: Documents `MAIR_EL1` configuration via kernel interfaces
- **Section 15.1.2.1 (AArch64 Runtime Integration)**: Documents `MPIDR_EL1`, `CLIDR_EL1`, `CCSIDR_EL1` access via system calls and kernel interfaces
- **Section 21.1.3.1 (SVE Runtime Behavior)**: Documents `ID_AA64ZFR0_EL1` and `ZCR_EL1` access via feature detection APIs
- **Section 26.1.0 (Hardware Architecture Integration)**: Documents cache hierarchy detection via kernel interfaces

**Error Handling:**

When register access fails:

1. **Non-Critical Information**: Runtime logs a warning and uses conservative defaults
   - Example: Cache size detection fails → assume standard cache sizes
   
2. **Critical Information**: Runtime reports an error and may abort initialization
   - Example: CPU topology detection fails → cannot schedule actors correctly

3. **Graceful Degradation**: Runtime disables features that require unavailable information
   - Example: SVE feature detection fails → disable SVE vectorization

**Cross-References:**
- See Section 12.1.1.1 (AArch64 Memory Attribute Mapping) for `MAIR_EL1` access patterns
- See Section 15.1.2.1 (AArch64 Runtime Integration) for CPU topology register access
- See Section 21.1.3.1 (SVE Runtime Behavior) for SVE feature register access
- See Section 26.1.0 (Hardware Architecture Integration) for cache hierarchy detection

### 26.2 Operating System Integration

#### 26.2.1 Thread Management
Runtime integrates with OS threading:

- **Native Threads**: On a hosted target the runtime's carrier threads (one per logical core by default) schedule the actors, and a dangerous actor (§15.4.13.5) is an operating-system thread of its own
- **CPU Affinity**: Optional thread pinning to CPU cores
- **Priority Mapping**: Maps Silica priorities to OS priorities
- **Signal Handling**: Proper signal handling for runtime control

#### 26.2.2 Memory Management
Integration with OS memory facilities:

- **Virtual Memory**: Uses OS virtual memory for regions
- **Huge Pages**: Support for large page sizes
- **Memory Locking**: Optional memory locking for real-time use
- **NUMA Awareness**: NUMA-aware memory allocation

<a id="spec-fifi"></a>

### 26.3 Foreign Function Interface (Fifi)

The Silica compiler's outbound foreign-function interface layer is named **Fifi**. Think of Fifi as a cute, cuddly-looking poodle that will bite you when you try to pet it: **non-Silica code loaded and run by Silica applications** looks approachable from the outside, but it remains outside Silica's memory and type guarantees and can fail in ways pure Silica cannot. The language and compiler surface that risk through the wrapper-first contract below rather than pretending the boundary is safe to touch casually.

The rules the compiler enforces for foreign code, with the error code of each, are in §26.3.3 (dangerous modules and declarations), §26.3.4 (FFI worker actors), §26.3.5 (sidecar files and the link manifest), §26.3.6 (types and adapters), §26.3.7 (external-danger taint) and §26.3.8 (pinned actors and retained buffers). Outbound calls to C-compatible wrapper libraries are specified in full in [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md). That document covers:

- `dangerous_*` modules and `foreign c_wrapper` declarations
- Explicit `wrapper_meta` sidecar references and link-time symbol validation
- Cast-mediated FFI worker actors, `spawn_dangerous`, `dangerous_actor_ref`, and the `external_danger` effect (install vs execute separation)
- Two-layer string marshaling (Silica `string` in adapters; pointer-plus-length at the raw ABI boundary)
- Ownership and clearing of foreign strings: a string argument is copied into the caller's frame and a string result is built there, the span a wrapper returns is released and cleared by the runtime, and both copies are zeroed on claim and on release (§12.4.4; FFI wrapper specification §11.1 and §11.1.1)
- Prebuilt wrapper static libraries under `dangerous_exposure_source/`

Compiler rollout status is recorded in [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md). Inbound interop (C or another language calling into Silica) is not part of the language and is not planned: Silica programs call out through Fifi, and nothing outside calls in.

Crash/fault handling for guarded FFI is platform-specific. For Apple Silicon and other macOS-hosted execution, see [macos_crash_handling_for_silica.md](macos_crash_handling_for_silica.md). That document explains why same-process recovery from arbitrary C faults is not guaranteed, and how a recognized guarded-FFI fault may be converted into actor failure only after control returns to a safe runtime boundary. Equivalent notes for Linux, Windows, bare-metal, and other runtimes will be added as Silica expands to support those platforms.

#### 26.3.1 C Interoperability (Future — dynamic linking)

The following remain future work beyond [silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md):

- **Dynamic linking**: Runtime compilation and loading of wrapper sources (spec §14.3)
- **Error Propagation**: Additional standardized C error-code to Silica result conventions at the language level

#### 26.3.2 Runtime Linking
Dynamic loading of Silica modules:

- **Module Loading**: Runtime module loading and linking
- **Version Compatibility**: Module version checking
- **Dependency Resolution**: Automatic dependency loading
- **Security**: Module signature verification

#### 26.3.3 Dangerous Modules and Foreign Declarations

A foreign function is declared in a module whose name begins with `dangerous_`. The requirement propagates: a module that uses a `dangerous_*` module is itself named `dangerous_*`, up to the application root. A module with no `dangerous_*` module among its dependencies keeps any name.

A foreign binding has the form

```silica
wrapper_meta "dangerous_exposure_source/legacy/silica_legacy_math_wrapper.meta";

foreign c_wrapper "silica_legacy_math_add_int64" [meta "path"]
fn add_raw(left: int64, right: int64) -> int64;
```

The `wrapper_meta` path (or a `meta` path on the binding) names the sidecar file of §26.3.5. A binding is never exported. The module exports ordinary Silica functions with bodies (adapters) that call the bindings.

- **W4001 (warning).** Every module that uses a foreign wrapper prints a security warning naming the wrapper and the foreign symbol. It is not an error; it records that the program leaves Silica's memory and type guarantees at this boundary.
- **E1080.** A `foreign c_wrapper` declaration is malformed. The form is `foreign c_wrapper "symbol" [meta "path"] fn name(...) -> Type;`.
- **E4020.** A module that declares or exposes foreign functions does not begin with `dangerous_`. Rename it.
- **E4021.** A module imports or uses a `dangerous_*` module but does not begin with `dangerous_`. Rename it, or stop using the module.
- **E4022.** A raw `foreign c_wrapper` binding is exported. Export an adapter instead.
- **E4025.** An exported function of a `dangerous_*` module has no body. Only an ordinary function with a body is a valid export.
- **E4023.** A module that declares foreign bindings gives no `wrapper_meta` path, and its bindings carry no `meta` path.
- **E4024.** A `wrapper_meta` or `meta` path is not under `dangerous_exposure_source` at the root of the Silica project.
- **E2326.** A call to a foreign function passes a view, or a value that holds one (§22.3.8, §26.3.6).
- **E4026.** `spawn_dangerous`, `spawn_dangerous_registered` or `dangerous_actor_ref` appears in a module that does not begin with `dangerous_`.

A module that uses both `dangerous_*` and `device_*` modules is E2231 (§9.2.2.1).

#### 26.3.4 FFI Worker Actors

Foreign calls run only in an FFI worker: a cast-only actor started by `spawn_dangerous` (or `spawn_dangerous_registered`) whose behavior holds a `sequence proc[external_danger] ... produces pure ... end` block. Application actors do not call foreign code; they send the worker a `cast`, and the worker casts its result to the receiver named in the request. The worker's reference has the type `dangerous_actor_ref`, distinct from `actor_ref` (§4.5.1).

- **E4040.** An actor that initiates foreign work uses a behavior that is not cast-only. A call to a foreign adapter needs a cast-only behavior.
- **E4041.** An `external_danger` sequence is not directly in the cast-only behavior installed by `spawn_dangerous`.
- **E4042.** A call to a function of a `dangerous_*` module is not in the sequence portion of an `external_danger` block inside an FFI worker behavior.
- **E4043.** `spawn_registered` starts a behavior that uses dangerous code. Use `spawn_dangerous_registered` with an atom that begins with `dangerous_`.
- **E4044.** `spawn` starts a behavior that uses `external_danger` or `dangerous_*` code. Use `spawn_dangerous` and bind the result as `dangerous_actor_ref`.
- **E4045.** `spawn_dangerous` starts a behavior that uses neither `external_danger` nor `dangerous_*` code. Use `spawn`.
- **E4046.** `spawn_dangerous_registered` is given an atom that does not begin with `:dangerous_`.
- **E4047.** A sequence block that calls `spawn_dangerous` declares `external_danger`. The effect is valid only inside the worker behavior.
- **E4048.** `cast_registered` names a registry name that begins with `:dangerous_`. Use `cast_dangerous_registered`. The dangerous registry is separate from the ordinary one.
- **E4049.** `cast_dangerous_registered` is given a name that does not begin with `:dangerous_`.
- **E3012.** An `external_danger` sequence is nested. It is valid only as the root body of a function (§9.3.1).

A worker never uses `register_rwr` or the device prims (E2223 and E2224 in §9.2.2.4 are the matching errors for the device side).

#### 26.3.5 Sidecar Metadata and the Link Manifest

Each foreign binding is described by a sidecar file, read when the compiler runs. It names the C wrapper symbol, its result convention (`scalar`, `tagged_result` or `struct`), the library to link (`link_library`), the parameters the wrapper retains, and an error domain. The archive for a `link_library` named `<name>` is `dangerous_exposure_source/lib/lib<name>.a`. After all units compile, the compiler writes `silica.link` with the libraries, archives and symbols of the program. The linker resolves the symbols; the compiler does not run it.

- **E4030.** A sidecar file named by `wrapper_meta` or `meta` does not exist.
- **E4031.** The sidecar has no wrapper entry for the foreign symbol of a binding.
- **E4032.** The sidecar lacks a required field such as `link_library`.
- **E4033.** A sidecar wrapper entry retains a parameter that the foreign binding does not have.
- **E4034.** A prebuilt archive named by the manifest does not exist under `dangerous_exposure_source/lib/`. `silica.link` is not written.

#### 26.3.6 Foreign Declaration Types and Adapters

A raw binding crosses the C boundary with fixed-width scalars, `boolean`, and inline non-recursive records. A Silica `string` does not cross: the raw binding takes a pointer and a length (a `uint8` pointer and a `uint64`), and the exported adapter takes and returns `string`.

- **E2110.** A raw binding takes or returns a Silica `string`. Use a pointer-plus-length argument pair, and a result record with pointer and length fields.
- **E2111.** A raw binding has more than eight Silica-level arguments after lowering.
- **E2112.** A raw binding uses a type that does not cross: only fixed-width scalars, `boolean` and inline non-recursive records do.
- **E2113.** The sidecar's result convention does not match the binding's return type: `scalar` needs a scalar return type, `tagged_result` needs `{ tag: int64, value: int64, error_code: int64 }`, `struct` needs an inline record.
- **E2114.** An adapter that takes or returns a `string` calls a raw binding that does not use the pointer-plus-length form.
- **E2326.** A view, or a value that holds one, is an argument to a foreign function. A foreign function takes whole buffers only: a view has no length word and foreign code could reach outside the window. Pass the whole buffer. The rule and the message are in §22.3.8. A foreign function declared with a view parameter is E2324 (§22.3.8).

#### 26.3.7 External-Danger Taint

Data touched inside a `sequence proc[external_danger]` block is tainted: the foreign code may have made it. Tainted data leaves the worker only in a form the compiler can prove safe.

- **E2100.** A `sequence proc[external_danger]` produces a value that holds tainted data. The block must produce only pure Silica values. (The same number is also used for a reference that outlives its region, §12.1.4.)
- **E2101.** A region created, changed or used inside an `external_danger` block appears, at any depth, in an ordinary call reply or cast payload. Only an FFI result cast from the worker to its designated receiver carries such a region.
- **E2102.** A region from an `external_danger` block moves out of the worker behavior, other than as an actor-state-owned region reference returned as state or delivered by an FFI result cast.
- **E2103.** Tainted data is used inside a sequence that declares `device_io`, `network_io`, `hot_swap` or `register_rwr`.
- **E2406.** `decode` is applied to tainted bytes outside an `external_danger` block or the handler that receives an FFI result cast (§16.4.4, §16.4.10).

#### 26.3.8 Pinned FFI Actors and Retained Buffers

A foreign function that keeps a pointer to a Silica buffer past the call needs a buffer that does not move. The buffer is made with `alloc_buf_retained`, and the actor that owns it is pinned: its state area is never compacted or moved.

- **E2300.** A buffer lives in a frame, but a foreign function retains its parameter past the call. Allocate it with `alloc_buf_retained`.
- **E2327.** `alloc_buf_retained(n)` is bound to a literal-length buffer type and `n` is not a literal. `alloc_buf_retained` has no checked form (there is no `alloc_buf_checked` for a retained buffer): write the count's name as the length in the buffer type (§4.4.4, §12.3.3).
- **E4036.** A behavior allocates a buffer a foreign function keeps, and its `spawn_dangerous` does not write `state_policy(:keep_state_area)`.
- **E4038.** The initial state given to `spawn_dangerous` holds a buffer. The child creates its own buffers inside its own dangerous sequence.
- **E4037** and **E4039**: the state release proof a pinned behavior needs (§15.1.1.2).

### 26.4 Performance Characteristics

#### 26.4.1 Memory Efficiency
- **Zero GC Overhead**: No garbage collection pauses
- **Compact Representations**: Efficient type representations
- **Cache-Friendly**: Optimized data layout for cache performance
- **Memory Reuse**: Region-based memory reuse patterns

#### 26.4.2 Concurrency Performance
- **Lock-Free Operations**: Where possible, lock-free algorithms
- **Message Batchinge**: Optimized message passing
- **Actor Locality**: NUMA-aware actor scheduling
- **Vector Acceleration**: Hardware vector utilization

#### 26.4.3 Startup and Compilation
- **Fast Compilation**: Incremental compilation support
- **Small Binaries**: Efficient code generation
- **Quick Startup**: Minimal runtime initialization
- **Cross-Compilation**: Support for cross-compiling to AArch64

#### 26.4.4 Performance Characteristics Summary

This section provides a quick reference for performance characteristics documented throughout the specification. For detailed explanations, see the referenced sections.

**Memory Space Latency Guarantees:**

| Memory Space | Write Visibility Latency | Cache Coherency | DMA Visibility Latency | Read Latency (Cache Hit) | Read Latency (Cache Miss) |
|--------------|-------------------------|-----------------|------------------------|-------------------------|---------------------------|
| `normal` | 10-100ns (cache-to-cache) | Yes (MESI/MOESI) | 100-500ns (with flush) | 1-5ns (L1), 5-15ns (L2), 15-50ns (L3) | 50-300ns |
| `normal_writethrough` | 50-200ns (memory write) | Yes (Shared/Exclusive) | 50-200ns (immediate) | 1-5ns (L1), 5-15ns (L2) | 50-200ns |
| `normal_noncacheable` | 100-300ns (memory access) | N/A (no cache) | 100-300ns (immediate) | N/A (no cache) | 100-300ns |
| `atomic` | 100-200ns (acquire/release) | Yes (MESI/MOESI) | 150-300ns (coherency) | 1-5ns (L1), 5-15ns (L2) | 50-300ns |
| `device` | Device-dependent | N/A | Direct | Device-dependent | Device-dependent |

**Cross-Reference**: See Section 12.1.1.2 (Memory Space Runtime Guarantees) for detailed explanations.

**Atomic Operation Performance:**

| Operation Type | Ordering | Typical Latency | Contention Impact | Hardware Instruction |
|----------------|----------|-----------------|-------------------|---------------------|
| Load | relaxed | 1-5ns (L1 cache) | Minimal | `LDR` |
| Load | acquire | 5-10ns (L1 cache) | Minimal | `LDAR` |
| Store | relaxed | 1-5ns (L1 cache) | Minimal | `STR` |
| Store | release | 5-10ns (L1 cache) | Minimal | `STLR` |
| RMW | relaxed | 50-100ns | Low: 50-100ns<br>High: 100-500ns | `LDXR`/`STXR` loop |
| RMW | acq_rel | 50-200ns | Low: 50-150ns<br>High: 150-500ns | `LDAXR`/`STLXR` + barriers |
| RMW | seq_cst | 150-300ns | Low: 150-250ns<br>High: 250-600ns | `DMB` + `LDAXR`/`STLXR` + `DMB` |

**Cross-Reference**: See Section 17.2 (Memory Ordering Semantics) for detailed ordering guarantees.

**Actor Message Passing Performance:**

| Operation | Typical Latency | Throughput | Notes |
|-----------|-----------------|-------------|-------|
| `cast()` message enqueue | 10-50ns | 10-50M messages/sec | Unbounded mailbox, O(1) enqueue; returns `false` if target terminated |
| Message delivery (same core) | 50-200ns | 5-20M messages/sec | Includes actor scheduling overhead |
| Message delivery (cross-core) | 100-500ns | 2-10M messages/sec | Includes cache coherency and scheduling |
| Message delivery (cross-NUMA) | 200-1000ns | 1-5M messages/sec | Includes NUMA access latency |

**Cross-Reference**: See Section 16.1 (Call and cast semantics) and Section 15.1.2.1 (AArch64 Runtime Integration) for detailed message passing semantics.

**Pattern Matching Performance:**

| Pattern Type | Typical Latency | Optimization Strategy |
|--------------|-----------------|----------------------|
| Literal match | 1-2 cycles | Direct branch (`B.cond`) |
| Integer range | 2-5 cycles | Conditional compare (`CCMP`) |
| Enum/variant | 2-10 cycles | Jump table (dense) or decision tree (sparse) |
| Record pattern | 5-20 cycles | Load-pair (`LDP`) + field comparison |
| Tuple pattern | 3-15 cycles | Load-pair (`LDP`) + element comparison |
| Guard evaluation | 1-50 cycles | Conditional instructions (`CSET`, `CCMP`) |
| Nested pattern | 10-100 cycles | Decision tree with register allocation |

**Cross-Reference**: See Section 3.6.5 (AArch64-Specific Pattern Matching Optimizations) for detailed code generation strategies.

**Vector Operation Performance:**

| Operation Type | SVE Latency | NEON Latency | Throughput | Notes |
|----------------|-------------|--------------|------------|-------|
| Load vector | 10-50ns | 5-20ns | 10-50M ops/sec | Depends on vector length |
| Store vector | 10-50ns | 5-20ns | 10-50M ops/sec | Depends on vector length |
| Add vectors | 5-20ns | 3-10ns | 50-200M ops/sec | Per vector operation |
| Multiply vectors | 10-30ns | 5-15ns | 30-100M ops/sec | Per vector operation |
| Fused multiply-add | 15-40ns | 8-20ns | 25-80M ops/sec | Per vector operation |

**Cross-Reference**: See Section 21.1 (SVE - Scalable Vector Extensions) and Section 21.2 (NEON - Fixed-Width SIMD) for detailed vector operation semantics.

**Region Allocation Performance:**

| Operation | Typical Latency | Notes |
|-----------|-----------------|-------|
| Region allocation (`normal`) | 100-500ns | Includes memory mapping and MTE tag allocation |
| Region allocation (`atomic`) | 100-500ns | Same as `normal` with atomic guarantees |
| Reference allocation | 10-50ns | Within existing region |
| Buffer allocation | 20-100ns | Depends on buffer size |
| Region deallocation | 50-200ns | Includes tag cleanup |

**Cross-Reference**: See Section 12.1 (Region-Based Memory Management) for detailed allocation semantics.

**Performance Notes:**

- **Latency Ranges**: All latency ranges represent typical/average latencies under normal system load. Actual latencies may vary based on:
  - System load and contention
  - Cache state and pressure
  - NUMA topology and distance
  - Hardware-specific optimizations (e.g., Apple Silicon M-series typically 2-3x faster)
  
- **Best-Case Scenarios**: Latencies may be faster than lower bounds in optimal conditions (cache hits, low contention, optimal alignment).

- **Worst-Case Scenarios**: Latencies may be slower than upper bounds under adverse conditions (cache pressure, high contention, cross-NUMA access).

**Cross-References:**
- See Section 12.1.1.2 (Memory Space Runtime Guarantees) for memory space latency details
- See Section 17.2 (Memory Ordering Semantics) for atomic operation details
- See Section 16.1 (Call and cast semantics) for message passing details
- See Section 3.6.5 (AArch64-Specific Pattern Matching Optimizations) for pattern matching details
- See Section 21.1 (SVE) and Section 21.2 (NEON) for vector operation details

## 27. Compilation and Linking

### 27.1 Chip-Centric Compilation Strategy

Silica's compilation process is fundamentally different from traditional compilers, designed specifically for AArch64 chip architectures rather than retrofitted from x86-era tools.

#### 27.1.1 Region-Aware Code Generation

**Memory Layout Optimization:**
The compiler analyzes region lifetimes and access patterns to optimize memory placement:
- **NUMA-Optimal Allocation**: Places frequently accessed data in the same NUMA node as the actor
- **Cache-Aware Layout**: Structures data to maximize cache line utilization
- **TLB Optimization**: Minimizes page table walks through intelligent address space layout

**Region-Based Register Allocation:**
Traditional register allocation is stack-centric. Silica's approach:
- **Region Lifetime Tracking**: Registers are allocated based on region lifetimes, not function scopes
- **Cross-Actor Optimization**: Register allocation considers actor message patterns
- **Hardware Register Utilization**: Leverages AArch64's larger register set (32 general-purpose registers)

**AArch64 Register Allocation Strategy:**

The compiler implements a sophisticated register allocation strategy specifically designed for AArch64's register architecture, which provides 32 general-purpose registers (X0-X31) plus additional floating-point and SIMD registers.

**Register Set Overview:**

AArch64 provides the following register sets for register allocation:
- **General-Purpose Registers (X0-X31)**: 32 64-bit registers used for integer values, pointers, and addresses
- **Floating-Point Registers (V0-V31)**: 32 128-bit SIMD/floating-point registers used for floating-point values and vector operations
- **Special Registers**: XZR (zero register), SP (stack pointer), and platform-specific registers

**Register Allocation Policies:**

The compiler uses different allocation policies for different register classes:

- **Callee-Saved Registers (X19-X28)**: Preserved across function calls, allocated to values with long lifetimes spanning multiple function calls
- **Caller-Saved Registers (X0-X7, X9-X15)**: Not preserved across function calls, allocated to temporary values within function scopes
- **Argument Registers (X0-X7)**: Used for function arguments and return values, allocated first for function parameters
- **Scratch Registers (X16-X17, X29-X30)**: Platform-specific uses (X16-X17 for linker, X29-X30 for frame pointer and link register), avoided for general allocation

**Region Lifetime-Based Allocation:**

Register allocation considers region lifetimes rather than lexical scopes:

- **Region Creation**: When a region is created, registers are allocated for region metadata and initial references
- **Reference Lifetime**: References within a region are allocated to registers based on their usage frequency and lifetime
- **Region Deallocation**: Registers allocated to region data are freed when the region is deallocated, not when lexical scope ends
- **Cross-Region Optimization**: Registers are reused across different regions when lifetimes don't overlap

**Actor Message Passing Optimization:**

Register allocation considers actor message passing patterns:

- **Message Arguments**: Message arguments are allocated to argument registers (X0-X7) when possible, reducing memory traffic
- **Message Return Values**: Return values from actor behavior functions use return registers (X0-X7) for efficient value passing
- **Message Buffering**: Frequently accessed message fields are kept in registers across message processing
- **Cross-Actor Register Reuse**: Registers are reused across different actors when actor execution doesn't overlap

**Register Pressure Management:**

The compiler manages register pressure to minimize register spills:

- **Spill Threshold**: When register pressure exceeds available registers, values are spilled to stack memory
- **Spill Selection**: Values with lowest usage frequency and longest time until next use are selected for spilling
- **Spill Optimization**: Spilled values are reloaded only when needed, using AArch64's efficient load/store instructions
- **Register Renaming**: The compiler leverages AArch64's register renaming capabilities to reduce false dependencies

**Floating-Point Register Allocation:**

Floating-point and SIMD values use separate register allocation:

- **Floating-Point Registers (V0-V31)**: Allocated to float16, float32, float64, and SIMD vector types
- **Register Pairing**: Floating-point register pairs (V0-V1, V2-V3, etc.) are used for 128-bit SIMD operations
- **Mixed Allocation**: General-purpose and floating-point registers are allocated independently, maximizing register utilization
- **SIMD Optimization**: SIMD operations use consecutive floating-point registers when possible, enabling efficient SIMD instruction generation

**Register Allocation for Pattern Matching:**

Pattern matching code receives special register allocation treatment:

- **Pattern Variables**: Variables bound in patterns are allocated to registers immediately after pattern matching succeeds
- **Guard Evaluation**: Guard expressions use temporary registers that are freed after guard evaluation
- **Pattern Result Values**: Values computed in pattern branches are allocated to registers for efficient value passing
- **Decision Tree Optimization**: Decision tree code uses registers for intermediate pattern matching results

**Register Allocation for Actor State:**

Actor state receives optimized register allocation:

- **State Fields**: Frequently accessed actor state fields are allocated to callee-saved registers (X19-X28)
- **State Updates**: State updates use registers to minimize memory writes, leveraging AArch64's write-back addressing modes
- **State Preservation**: Actor state is preserved in registers across message processing when possible
- **State Migration**: When actors migrate between cores, register-allocated state is efficiently transferred

**Register Allocation Performance:**

Register allocation on AArch64 provides significant performance benefits:

- **Register Utilization**: Typical programs use 20-25 of 32 general-purpose registers, minimizing spills
- **Spill Reduction**: Region-based allocation reduces spills by 30-40% compared to stack-based allocation
- **Memory Traffic Reduction**: Register allocation reduces memory traffic by 20-30% compared to naive allocation
- **Instruction Count Reduction**: Efficient register allocation reduces instruction count by 10-15% through better instruction selection

**Cross-References:**
- See Section 3.6.5 (AArch64-Specific Pattern Matching Optimizations) for register allocation in pattern matching
- See Section 15.1.2.1 (AArch64 Runtime Integration) for actor state register allocation
- See Section 27.1.2 (Effect-Driven Optimization) for effect-aware register allocation
- See Section 21.1.3.1 (SVE Runtime Behavior) for SIMD register allocation

#### 27.1.2 Effect-Driven Optimization

**Capability-Aware Code Generation:**
The compiler uses effect information to generate hardware-optimized code:
- **Memory Barrier Insertion**: Automatic generation of appropriate barriers based on effect annotations
- **Atomic Operation Selection**: Chooses optimal AArch64 atomic instructions based on ordering requirements
- **Cache Coherency Hints**: Uses AArch64 cache maintenance instructions for effect-tracked operations

**Memory Barrier Insertion Based on Effects:**

The compiler automatically inserts memory barriers based on effect annotations. The following examples illustrate barrier insertion for different effect combinations:

**Example 1: Atomic Operations with Acquire Semantics**

```silica
// Source code
fn load_shared_data(r: ref(R, atomic, Data)) -> Data proc[mem(atomic), atomic] {
    atomic_load(r, :acquire)  // acquire ordering
}
```

**Generated AArch64 Code (Before Optimization):**
```assembly
// Load with acquire semantics
LDAR X0, [X1]  // Load-acquire: X0 = result, X1 = address
// LDAR provides acquire semantics automatically
```

**Barrier Insertion**: `LDAR` instruction provides acquire semantics, so no additional barrier is needed. The compiler recognizes that `LDAR` already includes the necessary ordering guarantees.

**Example 2: Sequential Consistency Operations**

```silica
// Source code
fn seq_cst_load(r: ref(R, atomic, int64)) -> int64 proc[mem(atomic), atomic] {
    atomic_load(r, :seq_cst)  // sequential consistency
}
```

**Generated AArch64 Code:**
```assembly
// Sequential consistency requires full memory barrier
DMB ISH        // Data Memory Barrier, Inner Shareable domain
LDAR X0, [X1]  // Load-acquire after barrier
// DMB ensures all prior operations complete before LDAR
// LDAR ensures all subsequent operations see the load result
```

**Barrier Insertion**: For `seq_cst` ordering, the compiler inserts `DMB ISH` before `LDAR` to ensure global ordering. This provides the strongest ordering guarantee required by sequential consistency.

**Example 3: Release Store Followed by Normal Store**

```silica
// Source code
fn publish_data(data_ref: ref(R, normal, Data), atomic_flag: ref(R, atomic, boolean)) -> atom proc[mem(normal), mem(atomic), atomic] {
    write_ref(data_ref, new_data);                    // Normal store
    atomic_store(atomic_flag, true, :release);        // Release store
}
```

**Generated AArch64 Code:**
```assembly
// Store data
STR X2, [X3]        // Normal store: X2 = new_data, X3 = data_ref address
// Release store ensures all prior stores are visible
STLR X4, [X5]       // Store-release: X4 = true, X5 = atomic_flag address
// STLR provides release semantics automatically
```

**Barrier Insertion**: `STLR` provides release semantics, ensuring all prior stores (including the normal store) are visible before the release store completes. No additional barrier needed.

**Example 4: Cross-Actor Memory Visibility**

```silica
// Source code (Actor A)
fn actor_a_behavior(msg: Message, state: State) -> State proc[mem(normal), mem(atomic), atomic, concurrency] {
    // Prepare shared data
    write_ref(shared_data_ref, prepared_data);
    // Publish with release semantics
    atomic_store(publish_flag, true, :release);
    state
}

// Source code (Actor B)
fn actor_b_behavior(msg: Message, state: State) -> State proc[mem(normal), mem(atomic), atomic, concurrency] {
    ready: boolean <- atomic_load(publish_flag, :acquire);
    case ready of {
        true -> {
            data: Data <- read_ref(shared_data_ref);
            state
        };
        false -> state
    }
}
```

**Generated AArch64 Code (Actor A):**
```assembly
// Prepare data
STR X2, [X3]        // Store shared data
// Publish with release
STLR X4, [X5]       // Store-release: publish_flag = true
// STLR ensures all prior stores (including shared_data) are visible
```

**Generated AArch64 Code (Actor B):**
```assembly
// Wait for publication
LDAR X0, [X5]       // Load-acquire: X0 = publish_flag
CBNZ X0, data_ready // Branch if flag is set
// Load-acquire ensures we see all stores before the release store
data_ready:
LDR X1, [X3]        // Load shared data (guaranteed to see Actor A's store)
```

**Barrier Insertion**: The acquire-release pair (`LDAR`/`STLR`) provides the necessary synchronization. The compiler recognizes this pattern and ensures proper ordering without additional barriers.

**Example 5: Multiple Atomic Operations with Different Orderings**

```silica
// Source code
fn complex_atomic_operation(
    counter: ref(R, atomic, int64),
    flag: ref(R, atomic, boolean)
) -> int64 proc[mem(atomic), atomic] {
    // Relaxed increment (no ordering needed)
    old_count: int64 <- atomic_fetch_add(counter, 1, :relaxed);
    
    // Sequential consistency store (needs full ordering)
    atomic_store(flag, true, :seq_cst);
    
    old_count
}
```

**Generated AArch64 Code:**
```assembly
// Relaxed increment (no barrier needed)
LDXR X0, [X1]      // Load-exclusive: X0 = counter value
ADD X0, X0, #1     // Increment
STXR W2, X0, [X1]  // Store-exclusive: W2 = success flag
CBNZ W2, retry     // Retry if store failed
retry:
// Sequential consistency store (needs barrier)
DMB ISH            // Full memory barrier before seq_cst store
STLR X3, [X4]      // Store-release: X3 = true, X4 = flag address
DMB ISH            // Full memory barrier after seq_cst store
```

**Barrier Insertion**: For `seq_cst` operations, the compiler inserts `DMB ISH` barriers before and after the operation to ensure global ordering. The relaxed operation uses `LDXR`/`STXR` without barriers.

**Effect-Based Barrier Selection Algorithm:**

```pseudocode
function insert_barriers_for_effects(operation, effects, ordering):
    barriers = []
    
    // Check if operation requires barriers based on effects
    if "atomic" in effects:
        case ordering:
            relaxed:
                // No barriers needed for relaxed ordering
                barriers = []
            
            acquire:
                // Load-acquire provides acquire semantics
                if operation.type == "load":
                    barriers = []  // LDAR provides acquire
                else:
                    barriers = []  // No barrier needed for acquire load
            
            release:
                // Store-release provides release semantics
                if operation.type == "store":
                    barriers = []  // STLR provides release
                else:
                    barriers = []  // No barrier needed for release store
            
            acq_rel:
                // RMW operations use LDAXR/STLXR which provide acq_rel
                if operation.type == "rmw":
                    barriers = []  // LDAXR/STLXR provide acq_rel
                else:
                    // Need both acquire and release
                    barriers = [DMB_ISH]  // Barrier for cross-operation ordering
            
            seq_cst:
                // Sequential consistency requires full barriers
                barriers = [DMB_ISH_BEFORE, DMB_ISH_AFTER]
        end case
    end if
    
    // Insert barriers in generated code
    insert_barriers(operation, barriers)
end function
```

**Performance Impact of Barrier Insertion:**

Barrier insertion has measurable performance impact:

- **No Barrier** (relaxed ordering): Baseline performance (~1-5ns per operation)
- **Acquire/Release Barriers** (`LDAR`/`STLR`): Minimal overhead (~5-10ns vs. normal load/store)
- **Full Barriers** (`DMB ISH`): Moderate overhead (~10-50ns per barrier)
- **Sequential Consistency** (`DMB` + `LDAR`/`STLR` + `DMB`): Higher overhead (~50-150ns per operation)

The compiler minimizes barrier overhead by:
- Using acquire/release instructions (`LDAR`/`STLR`) instead of barriers when possible
- Eliminating redundant barriers when multiple operations share ordering requirements
- Hoisting barriers outside loops when safe

**Cache Coherency Hints:**

For effect-tracked memory operations, the compiler inserts cache maintenance instructions:

```silica
// Source code
fn flush_cache_line(ptr: ref(R, normal, Data)) -> atom proc[mem(normal)] {
    // Write data that needs to be visible to other cores
    write_ref(ptr, new_data);
    // Compiler inserts cache flush for cross-core visibility
}
```

**Generated AArch64 Code:**
```assembly
STR X0, [X1]        // Store data
DC CIVAC, X1        // Data Cache Clean and Invalidate by Virtual Address to Point of Coherency
// Ensures data is visible to other cores and DMA devices
```

**Speculative Execution Control:**

Modern AArch64 chips have sophisticated speculative execution. Silica controls this through effects:

- **Speculation Barriers**: Automatic insertion for security-sensitive operations
- **Branch Prediction Hints**: Compiler hints based on actor behavior patterns
- **Memory Ordering**: Hardware memory model exploitation for actor communication

**Speculation Barrier Example:**

```silica
// Source code with security-sensitive operation
fn secure_operation(secret: ref(R, normal, Secret)) -> atom proc[mem(normal)] {
    // Access secret data
    secret_data: Secret <- read_ref(secret);
    // Compiler inserts speculation barrier to prevent speculative leaks
    process_secret(secret_data);
}
```

**Generated AArch64 Code:**
```assembly
LDR X0, [X1]        // Load secret data
DSB SY              // Data Synchronization Barrier (full system)
ISB                 // Instruction Synchronization Barrier
// Barriers prevent speculative execution from leaking secret data
BL process_secret   // Call processing function
```

**Cross-References:**
- See Section 17.2 (Memory Ordering Semantics) for detailed ordering guarantees
- See Section 12.1.1.2 (Memory Space Runtime Guarantees) for memory visibility semantics
- See Section 9.4 (Effect System) for effect declaration and checking

### 27.2 AArch64-Specific Optimizations

#### 27.2.1 Asymmetric Core Utilization

**Big.LITTLE Optimization:**
The compiler generates code optimized for heterogeneous core architectures:
- **Performance Core Targeting**: Latency-critical actor code optimized for high-performance cores
- **Efficiency Core Targeting**: Background tasks optimized for power-efficient cores
- **Dynamic Code Paths**: Code paths suited to each core type, for actors a program moves between core types

**Custom Instruction Utilization:**
Direct exploitation of AArch64-specific instructions:
- **MTE Integration**: Memory tagging operations built into region allocation
- **PAC Integration**: Pointer authentication in effect-tracked code
- **SVE Conditional Execution**: Vector operations with hardware predication

#### 27.2.2 Hardware-Assisted Concurrency

**Message Passing Optimization:**
Actor communication leverages AArch64 hardware:
- **Cache-Coherent Interconnects**: Optimized message routing across CPU clusters
- **Hardware Lock Elision**: Automatic use of transactional memory where available
- **Atomic Operation Fusion**: Combines multiple atomics into single hardware operations

**Interrupt and Signal Handling:**
Modern chips have advanced interrupt controllers. Silica uses these for:
- **Timer Ticks**: Hardware timers drive the monotonic clock, timeouts and `send_after` (§22.14). They never preempt a dispatch (§23.1.1)
- **Real-Time Guarantees**: Direct hardware timer integration
- **Power Management**: Chip-level sleep state coordination

### 27.3 Linking and Module Resolution

#### 27.3.1 Module Linking Process

**Multi-Module Compilation:**
Silica compiles all modules in a program together:
1. **Dependency Ordering**: Modules are compiled in dependency order (leaves first)
2. **Cross-Module Optimization**: All modules are visible during optimization passes
3. **Unified Binary**: All modules are linked into a single executable

**Symbol Resolution:**
- **Global Symbol Table**: All exported functions are collected into a global namespace
- **Import Resolution**: `use` declarations register modules for qualified calls (`module_name@function_name`); the linker verifies that all referenced module/function pairs can be satisfied
- **Link-Time Verification**: Ensures all qualified calls resolve to valid exported functions

#### 27.3.2 Hardware-Aware Linking

**Address Space Optimization:**
Traditional linkers focus on symbol resolution. Silica's linker:
- **NUMA-Aware Placement**: Places code and data to minimize cross-NUMA communication
- **Cache Line Alignment**: Aligns functions and data structures for optimal cache utilization
- **TLB Efficiency**: Minimizes virtual-to-physical address translations

**Effect-Based Linking:**
Modules are linked based on their effect profiles:
- **Capability Verification**: Ensures linked modules have compatible effect requirements
- **Optimization Across Boundaries**: Inter-module optimizations based on shared effects
- **Security Isolation**: Hardware-enforced boundaries between modules with different trust levels

#### 27.3.3 Runtime Linking

**Dynamic Module Loading:**
Runtime module loading leverages AArch64 capabilities:
- **Just-In-Time Compilation**: Chip-specific optimizations at load time
- **Relocation Optimization**: Hardware-assisted address relocation
- **Security Validation**: PAC and MTE verification during loading

### 27.4 Performance Profiling and Adaptation

#### 27.4.1 Hardware Performance Counters

**PMU Integration:**
Direct access to AArch64 Performance Monitoring Unit:
- **Cache Hit/Miss Tracking**: Automatic optimization based on cache performance
- **Branch Prediction Analysis**: Dynamic recompilation for mispredicted branches
- **Memory Bandwidth Monitoring**: NUMA optimization based on bandwidth usage

**Adaptive Compilation:**
Runtime performance feedback drives recompilation:
- **Hot Path Identification**: Hardware counters identify frequently executed code
- **Specialized Code Generation**: Recompile hot paths with chip-specific optimizations
- **Actor Behavior Learning**: Adjust scheduling based on observed communication patterns

#### 27.4.2 Thermal and Power Awareness

**Chip Temperature Integration:**
Compiler adapts to thermal conditions:
- **Dynamic Voltage Scaling**: Code generation considers power states
- **Core Migration Planning**: Topology and temperature data a program can use to plan its own moves for thermal events
- **Workload Balancing**: Distribute computation to avoid thermal hotspots

### 27.5 Compilation Phases

#### 27.5.1 Frontend: Language-Centric

1. **Module Resolution**: Locate and parse module dependencies using search paths
2. **Parsing**: UTF-8 aware, AI-assisted error recovery for all modules
3. **Import/Export Validation**: Verify module interfaces and resolve cross-module references
4. **Type Checking**: Effect-aware type system with hardware capability validation across all modules
5. **Region Analysis**: Lifetime and ownership verification across module boundaries
6. **Effect Checking**: Verify all effects are explicitly declared

#### 27.5.2 Middle-End: Architecture-Aware

1. **Region Optimization**: NUMA and cache-aware memory layout
2. **Actor Optimization**: Message passing and scheduling optimization
3. **Effect Lowering**: Translation of high-level effects to hardware primitives
4. **Vectorization**: Automatic SVE code generation

#### 27.5.3 Backend: Chip-Native

1. **Instruction Selection**: AArch64-specific instruction choice
2. **Register Allocation**: Region-lifetime aware register assignment
3. **Code Layout**: Cache and TLB optimized code placement
4. **Link-Time Optimization**: Cross-module hardware-aware optimization

### 27.6 Build System Integration

#### 27.6.1 Hardware-Aware Build Configuration

**Target Detection:**
Automatic detection and optimization for specific AArch64 variants:
- **CPU Feature Detection**: Runtime feature detection with compile-time fallbacks
- **Cache Hierarchy Discovery**: Automatic adaptation to different cache configurations
- **NUMA Topology Mapping**: Build-time optimization based on system topology

**Cross-Compilation Support:**
Native cross-compilation for different AArch64 targets:
- **Feature Matrix Compilation**: Generate code for multiple feature sets
- **Runtime Feature Selection**: Dynamic dispatch based on detected capabilities
- **Binary Compatibility**: Hardware-aware ABI compatibility

---

*Phase 6 Extended: Complete Compilation and Linking*

*Extended Phase 6 deliverables achieved:*
- Runtime system with scheduler, actor management, and memory management
- Implementation requirements for compilers and runtimes
- Error handling with types, propagation, and recovery mechanisms
- Platform integration for AArch64, OS interaction, and performance
- **NEW**: Comprehensive compilation process focused on AArch64 chip capabilities
- **NEW**: Hardware-aware linking and module resolution
- **NEW**: Performance profiling and adaptive compilation
- **NEW**: Debug and assertion facilities

*Phase 7: Module System Implementation*

*Module system deliverables completed:*
- Filename-based module naming (no explicit module declarations)
- Export syntax: `export func/arity, func/arity;`
- Import syntax: `use module1, module2;`
- Configurable search paths via `--search-path`/`-I` command line options
- Cross-module type checking and symbol resolution
- Multi-module compilation with dependency ordering
- Module validation with comprehensive error reporting

## 28. Compiler Infrastructure

### 28.1 Incremental Compilation

#### 28.1.1 Dependency Tracking
Only recompiling changed modules and their dependents:

```
main.silica ──┐
              ├── math.silica (changed) ──┐
              │                           ├── utils.silica (recompile)
              └── io.silica ────┘
```

#### 28.1.2 Module Caching
Persistent caching of compiled modules:

```silica
// Module cache structure
.cache/
├── math.silica.bc       // Compiled bytecode
├── math.silica.deps     // Dependency information
└── math.silica.types    // Type information
```

**Cache Structure Details:**

The module cache stores compiled artifacts to enable incremental compilation:

- **Bytecode Files** (`.bc`): Compiled module bytecode ready for linking
- **Dependency Files** (`.deps`): Module dependency graph and interface information
- **Type Files** (`.types`): Type information for type checking dependent modules

**Cache Invalidation Strategy:**

The compiler invalidates cached modules when:

1. **Source File Changes**: Source file modification time is newer than cache timestamp
2. **Dependency Changes**: Any dependency module has been recompiled
3. **Interface Changes**: Exported interface of a dependency module has changed
4. **Compiler Version Mismatch**: Cache was created with a different compiler version
5. **Manual Invalidation**: User explicitly requests cache clearing

**Cache Persistence and Recovery:**

- **Persistent Storage**: Cache persists across compiler invocations in `.cache/` directory
- **Cache Recovery**: Compiler checks cache validity before recompiling
- **Cache Corruption Handling**: Corrupted cache files are automatically regenerated
- **Cache Size Management**: Old cache entries are evicted when cache size exceeds limits

### 28.2 Multiple-Pass Architecture

The Silica compiler uses a **multiple-pass** architecture rather than a single-pass descent-based design. This choice affects parsing, type checking, and optimization.

#### 28.2.1 Rationale

- **Separation of concerns**: Each pass has a single responsibility. Parsing produces structure; type checking validates semantics; optimization improves performance. Keeping these phases distinct simplifies reasoning, testing, and incremental development.
- **Cross-module analysis**: Type checking and effect checking require visibility into all declarations before validating bodies. A two-pass approach (add declarations, then check bodies) enables forward references and cross-module resolution without ad-hoc workarounds.
- **Optimization flexibility**: SIR (Silica Intermediate Representation) optimization applies a fixed sequence of passes (constant folding, constant propagation, CSE, dead code elimination, inlining, etc.). Multiple passes allow each optimization to run to a fixed point and to depend on the results of earlier passes.

#### 28.2.2 Parser: Constraint Propagation

The parser does **not** use conventional recursive descent. It uses **constraint propagation**:

- Each token starts with a set of possible roles; grammar rules are expressed as constraints between adjacent tokens.
- Parsing iterates until each token has exactly one role (or a contradiction is found).
- Structure emerges from the final role sequence; there is no explicit recursive descent.

This design supports incremental capability addition and strong modularity. See [parser_design.md](parser_design.md) for details.

#### 28.2.3 Type Checker: Two-Pass

The type checker runs in two passes:

1. **Declaration pass**: Add all function and effect declarations to the symbol table.
2. **Body pass**: Check all function bodies against the populated context.

This ordering allows functions to reference each other and enables cross-module type resolution before any body is validated.

#### 28.2.4 Pipeline Overview

The full compilation pipeline consists of sequential phases:

1. **Lexer** → token stream
2. **Parser** → AST (via constraint propagation)
3. **Type checker** → type-checked AST (two-pass)
4. **Effect checker** → effect-validated AST
5. **SIR generator** → SIR
6. **Optimization** → optimized SIR (multiple passes: constant folding, propagation, CSE, DCE, inlining, etc.)
7. **Code generation** → assembly

Each phase consumes the output of the previous phase. Parallelization is possible within phases (e.g., parsing multiple modules concurrently) but not across phases. See [silica-compiler-creation-order.md](../silica-compiler-creation-order.md) for the complete data flow.

## 29. IDE & Developer Experience

### 29.1 Language Server

#### 29.1.1 Syntax Highlighting
Editor integration for Silica syntax highlighting:

```silica
keywords: fn, if, case, actor, effect, type
types: int, boolean, string, actor_ref
effects: [mem(normal)], [concurrency]
```

#### 29.1.2 Go to Definition
Navigate to symbol definitions across modules:

```
fn main() {
    result: int <- add(1, 2)  // Ctrl+click on 'add' jumps to math.silica
}
```

#### 29.1.3 Hover Information
Display type and documentation information:

```silica
fn add(x: int, y: int) -> int  // Hover shows signature
```

#### 29.1.4 Auto-completion
Context-aware code completion:

```silica
use math_
      // Suggests: math_utils
```

### 29.2 Debugging Support

#### 29.2.1 Source-Level Debugging
Step through Silica code with source line mapping:

```silica
fn factorial(n: int) -> int {
    case n <= 1 of {
        true -> 1;                    // Breakpoint here
        false -> n * factorial(n - 1)
    }
}
```

#### 29.2.2 Actor State Inspection
Examine actor internal state during debugging:

```silica
actor counter {
    state: int = 0

    increment() -> atom {
        state = state + 1  // Inspect 'state' variable
    }
}
```

#### 29.2.3 Message Tracing
Trace message passing between actors:

```
Actor A casts: increment()
  ↓
Actor B receives: increment()
  ↓
Actor B state: 0 → 1
```

## 30. Advanced Type System

---

*Phase 9: Advanced Language Features*

*Advanced features deliverables completed:*
- Advanced pattern matching with records and variants
- Structured exception handling
- Advanced effect system with composition
- Compiler optimizations and incremental compilation
- IDE support with language server and debugging
- Advanced type system with traits

*Specification Complete: All Major Features Specified*

The Silica programming language specification now includes comprehensive coverage of:
- Core language features (Phases 1-7)
- Advanced language features and type system (Phase 8)
- Compiler infrastructure and tooling (Phase 9)

This specification serves as the definitive reference for Silica implementation and usage.
