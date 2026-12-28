# Transport serialization: the derived `encode`/`decode` and the `WireFormat` and `Carrier` traits

**Status (2026-11-05): phases 0 and 1 implemented on Apple Silicon; see §14. Since then (§14, 2026-11-09 to 2026-11-10):
the ESP32-S3 `(:uart1)` and `(:usb_serial_jtag)` carriers, the `carried_on` link declaration, and stage S-D of
[transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md): ETF readings and LED commands exchanged end to end
between the board and the Mac over USB-C, with a Silica peer and with an Erlang peer.** **Designed 2026-11-11, not built: §6.8, storage carriers (durable logs as transport through time).** **Status 2026-11-18: phases S0 and S1 of §6.8 are built and verified on Apple Silicon (§6.8.9, §6.8.10), S2 is in the Linux packs' source and, by the full hosted trial runs of `6e3f85e229` (2026-11-13; not a separate S2 gate run), green on Linux (§6.8 status note), S3 is not built.** The rest of this document is
the design that controls the addition of wire transport to Silica: how a Silica value is
prepared for transport over TCP/IP and other links, in a form that lets the BEAM External Term Format (ETF) be
the language's first wire protocol, lets the hardware of the ESP32-S3 port test board and Bluetooth carry the
same frames, and lets other common protocols be added to the language in the same way. Branch:
`binary-transport-support`.

**Transport is part of the language (Lee, 2026-11-05).** Serialization, the wire protocols and the carrier
contract are defined by the specification and shipped with the compiler, like actors, regions and the device
prims. They are not libraries a program adds on, and a new protocol is an addition to the language: a
specification section, an implementation in the compiler's shared tree, trials and a roadmap chunk, never a
program-level trait implementation. Specification §20.4 still keeps the host's sockets outside the language,
reached through Fifi; what crosses them is the language's business.

**Not every transport is in every compiler (Lee, 2026-11-05).** The language defines the vocabulary of wire
protocols and carriers; which of them a given compiler build provides is decided per target, board or hosted
environment, and recorded in that target's transport pack (§6.0). A program that names a carrier or protocol its
target does not provide is rejected by that target's emitter, as a hosted emitter rejects `peek` and `poke`.

**Authority.** The language specification wins where this document differs from it; the sections this design
relies on are named in §11. The device-actor specification governs every carrier that is hardware
([silica_device_actor_specification.md](silica_device_actor_specification.md)); the FFI wrapper specification
governs every carrier that is a foreign socket or a foreign Bluetooth stack
([silica_ffi_wrapper_specification.md](silica_ffi_wrapper_specification.md)). The board networking plan is
[esp32s3_board_peripherals_plan.md](esp32s3_board_peripherals_plan.md) §4.4 and §4.6, whose decision of
2026-10-01 ("connections and endpoints are actors; no sockets; credit-based flow control") this design adopts
unchanged.

**Related.** [ROADMAP.md](../../ROADMAP.md) chunks 9 (networking through Fifi), 10 (actor identity), 13 (byte
buffers and re-creation); specification §4 (types), §3.4.8 to §3.4.13 (traits), §12.1.6 (what may cross a
message), §15.1.4 (actor identity on the wire), §16.3 (message types), §20.4 (networking is not in the
language); [region_memory_safety_design.md](region_memory_safety_design.md) §18.7 and
[chunk15_stack_memory_design.md](chunk15_stack_memory_design.md) §3.6 (the type descriptors and the
type-directed walk this design reuses); the ETF reference,
[erl_ext_dist.html](https://www.erlang.org/doc/apps/erts/erl_ext_dist.html).

---

## 0. Summary

Transport is three separable concerns, two of them traits, and one compiler derivation:

| Concern | Trait | Who implements it | What it answers |
| --- | --- | --- | --- |
| What may cross | none: the derivation itself | the compiler, from the static type at each `encode` and `decode` call; the limits of a decode are its third argument | which values can be encoded and decoded, and how large a decoded value may be |
| How bytes are spelled | `WireFormat` | the language: one built-in implementation per wire protocol, each a numbered subsection of the specification, ETF first; a program cannot add one | the byte encoding of every primitive and container |
| How bytes travel | `Carrier` | the language and its ports: one built-in implementation per carrier tag such as `(:tcp)`, `(:uart1)` or `(:ble_gatt)`, hosted carriers in the compiler's shared tree, hardware carriers in the port's board tree; a program cannot add one | message boundaries, size limit, delivery guarantees, addressing |

The compiler derives, for every type `T` and format tag `F` a program's `encode` and `decode` calls use (and, for `decode`, every set of limits),

```
encode(F, x: T) -> string
decode(F, bytes: string) -> (:ok, T) | (:rejected, atom)
decode(F, bytes: string, { max_bytes: N, max_depth: D, max_length: L }) -> (:ok, T) | (:rejected, atom)
decode(F, bytes: string, { ... }, r: region(L, normal)) -> (:ok, T) | (:rejected, atom)    // T with ref?(L, S, rec) slots
```

by walking the type, exactly as the message copier, the planned `recreate` and the planned `copy_to` walk it. The
walk calls the `WireFormat` implementation for the tag at every leaf and container boundary. `decode` is a
validator in the sense of the FFI wrapper specification §7.7: it checks the declared limits before it reads,
rebuilds every value from the type's own literals, and returns either a structurally pure value or a rejection
atom, never partial data.

An encoded value is a **frame**: a `string`, which in Silica is an arbitrary byte sequence with an explicit
length (specification §4.1.6). A frame is a message part on every target and crosses the Fifi boundary as a
pointer plus a length (FFI wrapper specification §6.1), so no new value type is introduced. A `Carrier` moves
frames; a small framing module puts a length prefix on byte-stream carriers and splits frames into segments on
carriers with a maximum transfer unit.

Nothing here changes an emitter's code generation. The derivation and the protocols are in the shared front end
and the compiler's built-in modules, so every port gets them at once; the one per-port element is which carriers
a port can actually provide, and that is already decided by the device-actor and FFI rules (a hosted port rejects
`peek` and `poke`; a raw port has no sockets).

---

## 1. Requirements

1. **Prepare Silica values for transport over TCP/IP** on the hosted paths, where the socket is reached through
   Fifi inside a dangerous actor (specification §20.4, ROADMAP chunk 9), and over the board's links on the raw
   path, where the link is a device worker (board plan §4.6).
2. **Support the eventual BEAM ETF protocol trait.** A Silica program must be able to exchange terms with an
   Erlang or Elixir node: `term_to_binary` output decodes in Silica, and Silica's output decodes with
   `binary_to_term`. The full distribution protocol (handshake, control messages, node names) is a later design
   that must need nothing from the compiler beyond what this one provides (§7).
3. **Support traits for the hardware found on the ESP32-S3 BYU-Idaho board, and Bluetooth.** Every link the
   board has must be expressible as a carrier of the same frames, under the device-actor rules: USB-UART (the
   CP2102N bridge on UART0), USB-Serial-JTAG, **USB CDC on the dual-role USB OTG controller, in both the device
   and the host role** (Lee, 2026-11-05), UART1, SPI2, SPI3, I2C0, the SD card as storage, and Bluetooth Low
   Energy; with the board's sensors and actuators as sources and sinks of transportable values (§6).
4. **Support expansion to other common protocols, as language.** CBOR, MessagePack, JSON, Protocol Buffers and
   a Silica-native compact format must each be addable to the language as one more built-in `WireFormat`
   implementation and one more specification subsection, with no change to the derivation or to any program's
   `encode` and `decode` calls (§8).

---

## 2. Principles

1. **Transport is part of the language.** The three traits, the derivation, every wire protocol and the carrier
   contract are specified in the language specification and implemented in the compiler and its built-in
   modules. A program declares what it transports; it does not define how bytes are spelled or how a link
   behaves. A new protocol or carrier is a change to the language, made in the compiler's tree with its own
   specification text, trials and roadmap chunk. The surface this adds to the language is small: no new value
   types, no new effects, and no new syntax: `encode` and `decode` are builtin calls, and the limits of a
   `decode` are an argument of the call, exactly as the FFI wrapper specification's derived `recreate` takes
   them (§7.7). Decided 2026-11-05 (§12): there is no marker trait to declare; what a program transports is
   read from the types at its calls.
2. **Three concerns, two traits, chosen independently.** A program picks a format and a carrier separately:
   ETF over TCP, ETF over UART1, CBOR over BLE. Nothing in a format knows about carriers, and nothing in a
   carrier knows about formats.
3. **The frame is a `string`.** It is the one value kind that is a message part everywhere (§12.1.6 bars `buf`
   from messages), crosses Fifi already, and is `Collectable`. Zero-copy owned-buffer frames on the board are an
   option recorded in §12, not the base design.
4. **Decoding is validation.** Every received byte is untrusted input (ROADMAP chunk 9). The derived `decode` is
   the only path from wire bytes to a Silica value, it is written by the compiler and never by the program, and
   it follows the re-creation rules of the FFI wrapper specification §7.7 step for step. A type that can be
   decoded without a size bound is rejected at compile time.
5. **The receiving type is static.** A frame carries whatever the format carries (ETF carries full tags; a
   native format may carry nothing) but Silica never discovers a type at run time: `decode` builds the type the
   binding names, and anything else is `(:rejected, _)`. This is specification §1.3.1 (explicit annotations) and
   §16.3 (messages are typed statically) applied to the wire.
6. **Formats and carriers are built-in tags.** A format is a one-atom tagged tuple type `(:etf)`, a carrier
   `(:uart1)`, exactly as a board-pack device is `(:esp32s3_uart)` (device specification §4.7, §4.9.1), and like a
   board-pack device tag the set is the language's: a program names a tag the language provides and cannot
   describe one of its own (E2409, §9.3), as it cannot describe a board-pack device (E2239). The implementation
   for a tag is selected at compile time, so there is no run-time dispatch in the encoder.
7. **Hardware stays behind device workers; sockets stay behind dangerous actors.** A carrier is an actor the
   program talks to with messages (§6.2). The `Carrier` trait describes the carrier's properties for the framing
   layer; it never touches a register or a socket itself.
8. **Shared front end, per-target transport set.** The derivation, every protocol's implementation and every
   compile-time check live in the shared compiler, so a program is accepted or rejected for the same language
   reasons on every port. Which carriers and protocols a build actually provides is the target's decision,
   listed in its transport pack (§6.0) and enforced by its emitter: a tag the pack does not list is a
   compile-time error on that target (E2410), exactly as the device prims are on a hosted target (device
   specification §10). A hosted compiler need not carry UART1; a board cross compiler need not carry JSON.

---

## 3. Architecture

```
  program value  x : T
        |
        v
  encode((:etf), x)            compiler-derived walk over T  (§4.4)
        |   calls wireformat@encode_int64((:etf), ...), wireformat@begin_tuple((:etf), ...), ...
        v
  frame : string               the encoded term, version prefix included
        |
        v
  wireframe@frame(frame, Carrier@mtu((:uart1)), Carrier@boundaries((:uart1)))   framing: length prefix, segmentation (§5)
        |
        v
  cast(carrier_actor, (:tx, segment, self()))        the carrier actor contract (§6.2)
        |
        v
  device worker (UART1 FIFO, SPI2 data words, BLE characteristic)   or   dangerous actor (socket send)
  ==================================================== link =====================================================
  device worker / dangerous actor receives bytes  ->  (:rx, segment)  ->  wireframe@unframe  ->  frame : string
        |
        v
  decode((:etf), frame)        compiler-derived walk over T, limits checked first (§4.5)
        |
        v
  (:ok, x : T) | (:rejected, reason : atom)
```

The two walks are the same walk the message copier performs today (`terms/term_message_copy.silica`, KIND 0 to
7 descriptors) and the walk `recreate` and `copy_to` are designed to perform: type-directed, driven by a
descriptor built at compile time from the type string, following only references the type names. This design
adds two consumers of that descriptor, it does not add a second descriptor.

---

## 4. What may cross

### 4.1 The call, and its limits

Nothing is declared. A program calls `encode` and `decode` on its own inline types; the compiler reads the type
at the call (§4.3) and derives the walk. A `decode` whose type is variable-sized carries its limits as a third
argument, a record literal of integer literals:

```silica
// A sensor reading: fixed-size, so decode needs no limits.
r: (:ok, (:reading, { x: int16, y: int16, z: int16, at_ms: uint64 })) | (:rejected, atom) <- decode((:etf), frame);

// A command with a variable-sized payload: limits are required (E2402 without them).
c: (:ok, { op: :set | :get | :clear, key: string, values: List[int64, normal] }) | (:rejected, atom)
    <- decode((:etf), frame, { max_bytes: 4096, max_depth: 4, max_length: 256 });
```

- `max_bytes`: the largest frame `decode` will read, in bytes. `encode` never produces a larger frame; if the
  value would exceed it, `encode` fails (§4.4).
- `max_depth`: the deepest nesting `decode` will follow (tuples, records and lists count one level each; a
  recursive slot counts nothing of its own, the tuple it holds counts).
- `max_length`: the longest list, string or buffer `decode` will build.
- Any subset may be given; the defaults are 1 MiB, depth 64, and `max_length` equal to `max_bytes`. A fixed-size
  type (no `string`, no list, no recursive slot) needs no limits: its bounds are its own. A variable-sized type
  without `max_bytes` is a compile-time error (E2402 below), as is a limits argument that is not a record literal
  of literals: the limits are compile-time constants, baked into the derived decoder, so each distinct
  (format, type, limits) triple is one derived function, selected at compile time like the format tag.

**A recursive type decodes into the caller's region.** When `T` holds a `ref?(L, S, rec)` slot, `decode`
takes a fourth argument, a `region(L, normal)` the caller allocated with the slot's lifetime, and every
present slot of the result is an `alloc_rec` cell in that region; the caller owns the region and its
lifetime as it owns any region it allocates (specification §12). A fourth argument to the decode of any
other type is E2402, as is its absence for a recursive type. The limits stay the third argument.

**`decode` and `recreate` are one mechanism.** `decode` is the `recreate` of the FFI wrapper specification §7.7
applied to bytes rather than to a tainted in-memory value: the same type-directed walk, the same limits spelled
the same way at the call, the same rejection atoms, and the same call-site rule for external-danger-touched
input. Neither has a declaration; neither has a marker trait. When chunk 13 builds `recreate`, it is derived by
the generator that derives `decode`, and §7.7 is kept in step with this section.

**Why no declaration.** The earlier draft of this design declared each transported type once
(`impl Transportable for T { limits }`) as the FFI draft declared `Recreatable`. The declaration gave the
derivation nothing it could not read from the call; its only contents were the limits and an audit point, and
it could be forgotten (then every call failed) or duplicated. The limits now live where they are used, the call
site is the audit point (W2401), and a leftover `impl Transportable` or `impl Recreatable` is E2411 with the new
spelling.

### 4.2 Which types are transportable

The whole of specification §4, type by type. "Encodes as" names the abstract wire form; §4.6 and each format
binding say how the format spells it.

| Type (spec section) | Crosses | Encodes as | Decoding rule |
| --- | --- | --- | --- |
| `unit` (§4.1.1) | yes | the unit value | accept only the unit form |
| `boolean` (§4.1.2) | yes | boolean | accept only the two booleans |
| `int8` to `int64`, `uint8` to `uint64` (§4.1.3) | yes | an integer; the format has an encoder per width and takes the value in its own type (no widening: Silica has no data type conversions, 2026-12-15) | decode in the declared width, range-checked on the frame's bytes; out of range is `:out_of_range` |
| `float16`, `float32`, `float64` (§4.1.4) | yes | `float64`: a `float64`. `float16`, `float32`: only under a protocol with a form for them; `(:etf)` has none, so a type holding one is E2419 at the call (2026-12-15, replacing the widen-and-narrow rule of decision 4, §12) | `float64` as written |
| `char` (§4.1.5) | yes | an integer, the Unicode scalar value | reject surrogates and values above U+10FFFF: `:out_of_range` |
| `string` (§4.1.6) | yes | a byte sequence, length explicit | `max_length` applies; `utf8: true` on the declaration adds a validity check (`:bad_utf8`) |
| `atom` (§4.1.7) | yes | the atom's name | the name must be in the program's atom table (`:unknown_atom`); if the position's type is an atom union such as `:ok \| :error`, the name must be one of its literals (`:bad_variant`) |
| function types (§4.2.1) | **no** | | E2401 |
| tuple `(T1, ..., Tn)` (§4.2.2) | yes | a tuple of arity n | arity must match (`:bad_tag`) |
| tagged tuple `(:tag, T1, ..., Tn)` (§3.7) | yes | a tuple whose first element is the atom `:tag` | first element must decode to exactly `:tag` |
| recursive tuple with `ref?(L, S, rec)` slots (§4.2.2) | yes | the tuple, each slot either the empty marker or the nested tuple | rebuilt in a region the caller owns, depth-limited by `max_depth`; a cycle cannot occur because the slot is a tree (immutable regions, no back edges) |
| record `{ f1: T1, ..., fn: Tn }` (§4.2.3) | yes | a keyed record: n (name, value) pairs, names as atoms, in name order | every declared field exactly once (`:missing_field`, `:duplicate_field`), no others (`:unknown_field`); order on the wire is free |
| `List[T, S]` (§4.2.4) | yes | a sequence of elements | `max_length` applies; the result is a list in the caller's space `S` |
| inline sum types `A \| B \| ...` (§4.2.5, §3.7) | yes | the active variant, as itself | variants must be distinguishable by wire kind and, for tuples, by tag or arity: the same distinction a `case` makes (§3.4.2); otherwise E2404 at the declaration |
| `proc[...] T` (§4.3) | **no** | | E2401 |
| `lifetime`, `region(L, S)`, `ref(L, S, T)` outside a recursive slot, `buf(L, S, T, N)` (§4.4) | **no** | owned memory does not cross a wire | E2401. A buffer's bytes cross as a `string` built by the program |
| `device_window(L, D)` (§4.4.6) | **no** | | E2401 |
| `actor_ref` (§4.5.1) | yes, outbound | the 64-bit identity of §15.1.4 as two 32-bit fields, plus the node's name and creation (§4.6) | decodes only when the node and creation are this program's: otherwise `:foreign_actor`. A remote actor reference type is a decision for the distribution design (§7), not this one |
| `dangerous_actor_ref`, `device_actor_ref`, `supervisor_ref` (§4.5.1) | **no** | capabilities never leave the program | E2401 |
| `timer_ref` (§4.5.2) | **no** | | E2401 |
| `core_id` (§4.6) | **no** | | E2401 |
| SIMD vector types and `Pred` (§4.7) | **no** at first | | E2401; decision 6 in §12 records the fixed-width option |

A type is transportable when every component of it is. The error for a non-transportable component names the
path to it (`.values[]` or `.2`), as the lifetime errors name their path.

### 4.3 Derived functions

```
encode(F, x: T) -> string                                          proc[mem(<any kind>), transport]
decode(F, bytes: string) -> (:ok, T) | (:rejected, atom)           proc[mem(<any kind>), transport]
```

- `F` is a format tag literal, `(:etf)`. A variable is a compile-time error: the implementation is selected at
  compile time, as a register name is in `peek` (device specification §4.7).
- `T` is static. For `encode` it is the argument's type. For `decode` it is resolved from context exactly as
  `List[Collectable, S]` is (specification §8.2.4): the binding annotation, the parameter or return position, or
  the scrutinee of a `case`. A `decode` whose `T` cannot be resolved is E2403.
- `T` must be able to cross (E2401, E2404 at the call) and, when it is variable-sized, the call must give limits (E2402).
- Both are transport operations (decided 2026-11-07): the sequence that calls them declares the `transport`
  effect beside its allocation effect, `sequence proc[mem(normal), transport]`. The allocation effect may be
  any `mem(...)` kind the language has; `mem(normal)` is not special. A call in a sequence without
  `transport` is E3013; without any `mem(...)` the ordinary E3002; a `transport` nothing in the block needs
  is the ordinary E3010. Effects stay local (specification §9.3.1 rule 4): a caller of a function that
  encodes declares nothing. The same rule covers the byte-string builtins of §9.2 (`byte_at`, `byte_slice`,
  `bytes_of`, `join_bytes`); the scalar bit and width conversions of §9.2 stay pure.
- `decode` never returns partial data, and `(:rejected, reason)` names the first check that failed.

**Rejection atoms** (a superset of §7.7's, fixed so trials can name them):

| Atom | Meaning |
| --- | --- |
| `:bad_version` | the frame does not start as the format requires (ETF: no 131 byte) |
| `:truncated` | the frame ended inside a term |
| `:trailing_bytes` | bytes remain after the term |
| `:bad_tag` | a wire tag that cannot inhabit the expected position (a float where an integer is expected, a tuple of the wrong arity, the wrong atom in a tagged tuple's first slot) |
| `:too_large`, `:too_deep`, `:too_long` | `max_bytes`, `max_depth`, `max_length` exceeded |
| `:out_of_range` | an integer or char outside its type |
| `:bad_utf8` | a string declared `utf8: true` is not valid UTF-8 |
| `:unknown_atom` | an atom name the program's atom table does not contain |
| `:bad_variant` | an atom or tuple that is none of the declared variants |
| `:missing_field`, `:duplicate_field`, `:unknown_field` | record key errors |
| `:foreign_actor` | an actor reference from another node or creation |
| `:unsupported` | a wire construct the binding does not implement (ETF: compressed terms, atom cache references, bit binaries, funs, ports, references, big integers wider than 64 bits) |

### 4.4 The derived encoder

For each `(F, T)` pair the compiler emits one function. In outline, for the record type of §4.1:

```
encode_etf_cmd(x) =
    parts <- [ wireformat@begin_term((:etf)) ]                       // "\x83" for ETF
    parts <- wireformat@begin_record((:etf), 3) : parts
    // fields in name order: key, op, values
    parts <- wireformat@record_key((:etf), :key) : parts
    parts <- wireformat@encode_string((:etf), x.key) : parts
    parts <- wireformat@record_key((:etf), :op) : parts
    parts <- wireformat@encode_atom((:etf), x.op) : parts
    parts <- wireformat@record_key((:etf), :values) : parts
    parts <- wireformat@begin_list((:etf), length(x.values)) : parts
    for each v in x.values: parts <- wireformat@encode_int64((:etf), v) : parts
    parts <- wireformat@end_list((:etf)) : parts
    parts <- wireformat@end_record((:etf)) : parts
    join_bytes(reverse(parts))
```

- The encoder accumulates **fragments** in a prepend-only list and joins them once (`join_bytes`, a builtin this
  design adds, §9.2). One allocation per fragment and one for the result: O(n) total, not the O(n²) of repeated
  `concat`. A `WireFormat` implementation therefore returns a `string` from every method and keeps no state; it is
  pure Silica and trivially testable.
- A later optimisation may let the derived code size the frame with a measuring pass and write into one buffer
  (chunk 15's `L_mc_measure` is the precedent). The trait does not change for that.
- Encoding is canonical: record fields in byte order of their names, no optional forms. Two equal values encode
  to equal frames, so a frame can be compared, hashed and used as a golden.
- `max_bytes` is checked on the result; exceeding it is a run-time failure of the calling actor with reason
  `(:explicit, :frame_too_large)`, since the program declared a bound its own value broke.

### 4.5 The derived decoder

The decoder is the same walk driven by a cursor over the input string:

1. `length_bytes(bytes) <= max_bytes`, else `:too_large`. Then `wireformat@begin_decode(F, bytes)` checks the
   version prefix and returns the first position.
2. Each container boundary reads its arity or length from the format, checks it against the limits before any
   element is read, and checks `max_depth` before descending.
3. Each leaf asks the format for the widest value (`decode_int64`, `decode_float64`, `decode_atom_name`) and the
   derived code narrows, range-checks, resolves the atom name through the program's table (§9.2), or matches the
   tagged tuple's tag.
4. For a keyed record the derived code reads n keys and, for each, dispatches on the field name to that field's
   decoder, keeping a seen-set in registers (a record has a bounded, known field count).
5. For a sum type the derived code calls `wireformat@peek_kind` and selects the variant by kind, then by tag or
   arity for tuples. E2404 guarantees at compile time that the selection is unambiguous.
6. `wireformat@end_decode(F, bytes, pos)` rejects trailing bytes.
7. The value is built directly in a fresh region the caller owns (recursive slots) or on the actor's stack
   (everything else), as `recreate` builds its result. No part of it refers to the input string.

**Where `decode` may be called.** Anywhere the input string is not external-danger-touched (bytes from a device
worker, from a file, from another actor). Where the input is external-danger-touched (the handler that receives an
FFI result cast, or an `external_danger` sequence), `decode` is permitted exactly where `recreate` is (FFI
wrapper specification §7.7), and its `(:ok, T)` result is structurally pure under the same rules: it may go into
state, casts and replies; it remains barred from `hot_swap`, command execution and code loading. Calling `decode`
on tainted bytes anywhere else is E2406.

### 4.6 The abstract wire forms

The walk speaks to a format in these forms only. A format binding (§4.7 for ETF, §8 for others) maps each form
to its own bytes.

| Form | Produced by the walk for |
| --- | --- |
| term prefix, term end | the whole frame |
| unit, boolean, integer (`int64`/`uint64`), float (`float64`), char, byte string, atom name | the primitives, each in its own type |
| actor reference: `{ node: string, creation: uint32, id: uint32, serial: uint32 }` | `actor_ref`, with `id` the child number and `serial` the position (specification §15.1.4 names this mapping) |
| tuple begin (arity) / end | tuples and tagged tuples |
| list begin (length) / end | lists |
| record begin (field count) / key (atom) / end | records, keyed layout |
| record begin (field count) / end, no keys | records, positional layout, when `record_layout(F)` is `:positional` |
| slot empty / slot present | `ref?(L, S, rec)` positions |

### 4.7 The ETF binding

`(:etf)` is the language's first wire protocol, built in. Encoding follows `term_to_binary/1` in OTP 26 and
later with no options (no compression, no atom cache, the newest tag of every family); decoding accepts
everything `binary_to_term/1` produces for the same values, including the older tags, so a frame from any
supported OTP release decodes.

| Silica form | Encode (tag) | Decode accepts |
| --- | --- | --- |
| term prefix | `131` | `131`; `131 80` (compressed) is `:unsupported`; a distribution header (`131 68/69/70`) is `:unsupported` here and handled by the distribution layer (§7) |
| unit | `SMALL_TUPLE_EXT` (104) arity 0, Erlang `{}` | arity-0 tuple only |
| boolean | `SMALL_ATOM_UTF8_EXT` (119) `true` / `false` | any atom tag spelling `true` or `false` |
| integer | `SMALL_INTEGER_EXT` (97) for 0..255; `INTEGER_EXT` (98) for the signed 32-bit range; `SMALL_BIG_EXT` (110) with up to 8 digit bytes otherwise (needed for `uint64` above `int64` max and for `int64` below the 32-bit range) | 97, 98, 110 with the value in the target's range; a 110 wider than 8 digit bytes is decoded by value (high zero digits are accepted, a value outside the width is `:out_of_range`); `LARGE_BIG_EXT` (111) is `:unsupported` |
| float | `NEW_FLOAT_EXT` (70), IEEE big-endian | 70; `FLOAT_EXT` (99, 31-byte text) `:unsupported` |
| char | as integer | as integer, then the char range check |
| byte string | `BINARY_EXT` (109) | 109; `STRING_EXT` (107, a byte list) and `NIL_EXT` (106, the empty list) also decode into a `string`, so an Erlang charlist arrives as bytes; `BIT_BINARY_EXT` (77) `:unsupported` |
| atom name | `SMALL_ATOM_UTF8_EXT` (119) when the name is at most 255 bytes, else `ATOM_UTF8_EXT` (118) | 118, 119, and the deprecated 100 (`ATOM_EXT`, Latin-1) and 115 (`SMALL_ATOM_EXT`); `ATOM_CACHE_REF` (82) `:unsupported` here |
| actor reference | `NEW_PID_EXT` (88): node as an atom, id, serial, creation | 88; `PID_EXT` (103) with its 1-byte creation. The node atom must equal this program's node name and the creation this run's, else `:foreign_actor` |
| tuple begin / end | `SMALL_TUPLE_EXT` (104) for arity <= 255, else `LARGE_TUPLE_EXT` (105); no end bytes | 104, 105 |
| list begin / end | `LIST_EXT` (108) with the length, then elements, then `NIL_EXT` (106) as the tail; an empty list is `NIL_EXT` alone | 108 with a `NIL_EXT` tail (an improper list is `:bad_tag`); 106; `STRING_EXT` (107) decodes into `List[uint8, S]` and `List[int64, S]` and the other integer lists, element by element |
| record begin / key / end | `MAP_EXT` (116) with atom keys; `record_layout((:etf))` is `:keyed` | 116; any key order; keys must be atoms |
| slot empty / present | the atom `none` / nothing (the nested tuple follows) | the atom `none`, or a tuple |
| not produced | `PORT_EXT` family, `REFERENCE_EXT` family, `NEW_FUN_EXT`, `EXPORT_EXT`, `LOCAL_EXT`, `RECORD_EXT` | all `:unsupported` |

Notes.

- **Records are maps, not Erlang records.** An Erlang record is a tagged tuple `{name, F1, F2}`; a Silica record
  has field names and no tag, so the map is the faithful form, and `#{x => 1}` in Elixir or Erlang round-trips
  into `{ x: int64 }`. A program that must speak to an Erlang record declares a tagged tuple
  `(:name, T1, T2)` instead; that is what the receiving Erlang code pattern-matches anyway.
- **`unit` is `{}`.** Silica's unit is the empty tuple `()` (§4.2.2), so the empty Erlang tuple is its image.
  The alternative, the atom `undefined`, would collide with a legitimate atom.
- **Atoms are names on the wire and indices in memory.** Silica interns atoms at build time and creates none at run
  time (§4.1.7). Decoding therefore needs a run-time name-to-index table; §9.2 adds it, built only for programs that
  decode into an atom-typed position.
- **PIDs.** The program's node name and creation come from the distribution layer when there is one, and are
  `nonode@nohost` and 0 otherwise, which is what a standalone BEAM uses. Specification §15.1.4 already defines the
  two 32-bit halves for exactly this use.
- **Interoperability goldens.** The trials carry ETF byte goldens generated once with `erl` (`term_to_binary`) and
  checked in with the OTP version recorded; the Silica encoder must produce those bytes and the decoder must read
  them. A loopback trial with a live BEAM node runs only when `erl` is on the path and is not part of `make
  integrate`.

---

## 5. Framing

A frame is one encoded term. Carriers differ in whether they preserve boundaries and how much they move at
once, so a small built-in module, `WireFrame`, sits between `encode` and the carrier:

- **Length prefix.** On a carrier whose `boundaries` are `:stream` (TCP, UART, USB-Serial-JTAG), every frame is
  sent as a 4-byte big-endian length followed by the bytes. This is the framing of the BEAM distribution channel
  and of `gen_tcp` with `{packet, 4}`, so a Silica program and an Erlang program agree on it with no
  negotiation. The receiver's reassembly state is `{ expected: uint64, parts: List[string, normal] }`, bounded by
  the carrier owner's declared `max_frame`.
- **Segmentation.** On a carrier whose `mtu` is smaller than the frame (BLE GATT at 20 to 244 bytes, I2C
  transactions), the frame is split into segments of at most `mtu` bytes, each with a 4-byte header
  `{ frame_seq: uint16, index: uint16 (bit 15: last) }`, and reassembled in order. A carrier with
  `delivery` `:unreliable` cannot carry a segmented frame; `frame` rejects the combination at run time with
  `:frame_exceeds_mtu`, and the compile-time check of §9.3 rejects it when both sides are literals.
- **Datagram carriers** with a sufficient `mtu` (`:datagram` boundaries, as UDP or a BLE characteristic holding a
  whole frame) send the frame bare.

```
wireframe@fresh(boundaries: atom, delivery: atom) -> FrameState
wireframe@frame(frame: string, mtu: uint64, boundaries: atom) -> List[string, normal]
wireframe@unframe(state: FrameState, segment: string, max_frame: uint64)
    -> (:more, FrameState) | (:frame, string, FrameState) | (:rejected, atom, FrameState)
```

`fresh` makes the empty state from the carrier's `boundaries` and `delivery`. A `:datagram` carrier whose
`delivery` is `:unreliable` (UDP) cannot carry a segmented frame, so its state has the mode `:datagram_bare`:
every datagram is one bare frame, with no segment header looked for and no reassembly. A rejection carries the
state to go on with, which holds nothing of the rejected input. In the `:datagram`, `:datagram_bare` and
`:storage` modes it is the empty state of the same mode, so a reassembly in progress is dropped; in `:lines`
it is the state after the rejected line; in `:stream` it is the empty state, but the stream is not back in step
with its frames, so the owner closes the link.

`WireFrame` is pure Silica over `byte_at` and `join_bytes` (§9.2). It is not a trait: there is one framing,
chosen by the carrier's properties, and formats never see it.

---

## 6. `Carrier`: how bytes travel

### 6.0 The transport pack: what a target provides

Each target has a **transport pack**, a per-target module beside its board pack
(`emitter/<TARGET>/transport_pack.silica`), of flat tables the compiler reads as data, maintained with the
compiler and never supplied by a program. It lists:

- the **carrier tags** the target provides, each with the `Carrier` property values of §6.1 and the module that
  implements the carrier actor;
- the **wire protocol tags** the target provides (§8), each with its implementing module;
- the per-target ceiling on `max_bytes` (decision 12, §12), if the target sets one.

The language's vocabulary of tags is the union of every target's pack and is what the specification documents;
the pack is the subset a given compiler version ships for a given environment. Adding a carrier or protocol to a
target is a row in its pack plus the implementation; removing one is deleting the row. The shared front end checks
every program against the full vocabulary (so a misspelt tag is E2408 everywhere), and the target's emitter
rejects a tag its pack does not list (E2410) with an error naming the module, the function, the tag and the
target, through the ordinary diagnostics, never a silent fall-through. The tables in §6.3 and §6.4 are the
carriers each path **may** provide; a path's port notes and its pack say which it **does**.

### 6.1 The trait

```silica
// Carrier.silica (built in): the properties the framing layer needs, one built-in implementation per carrier tag.
export trait Carrier;
export mtu/1;
export boundaries/1;
export delivery/1;
export addressing/1;

required {
    fn mtu(c: Carrier) -> uint64;            // largest segment, in bytes; 0 means unbounded
    fn boundaries(c: Carrier) -> atom;       // :stream | :datagram | :storage
    fn delivery(c: Carrier) -> atom;         // :reliable_ordered | :ordered_lossy | :unreliable
    fn addressing(c: Carrier) -> atom;       // :none | :endpoint | :characteristic | :block | :region (§6.8)
}
```

`Carrier` is a **closed tag-keyed trait** (§9.1): its implementations are the language's, one per carrier tag,
written in the compiler's tree (hosted carriers) or the port's board tree (hardware carriers), and the body of each
method is a literal. A program names a tag; it cannot implement one. `WireFormat` is closed in the same way. The
tag identifies the carrier: `(:tcp)`, `(:uart1)`, `(:ble_gatt)`. As an expression, `(:tcp)` is a parenthesised
atom literal and denotes the atom `:tcp`, so a program writes the tag as the design does, `Carrier@mtu((:tcp))`,
and the bare atom `Carrier@mtu(:tcp)` names the same row (§14).

### 6.2 The carrier actor contract

A carrier is an actor. The program never calls a carrier function; it casts frames to the carrier actor and
receives frames from it. The vocabulary is fixed so that a program written against one carrier runs against
another, which is the board plan's "programs look identical on every target; only the board has actors all the
way down" (§4.6) made concrete. All messages are cast-only (`:no_reply`), as device workers require.

| Direction | Message | Meaning |
| --- | --- | --- |
| program to carrier | `(:open, owner: actor_ref, address: string)` | bind or connect; `address` is carrier-specific text (`"10.0.0.2:4369"`, `"listen:4369"` to listen on 127.0.0.1, `"listen:any:4369"` to listen on every interface, `""` for a UART, a characteristic UUID for BLE). On a connection a listener accepted (next table) `address` is ignored: the peer is already there, and the sender becomes the connection's owner |
| program to carrier | `(:tx, segment: string, from: actor_ref)` | send one segment; consumes one send credit |
| program to carrier | `(:credit, n: int64)` | the owner will accept n more `:rx` messages |
| program to carrier | `:close` | orderly close; the carrier ends after `:link_down`. A bare atom: a one-atom tuple is not a run-time value |
| carrier to owner | `(:link_up, info: string)` | connected or bound; `info` is carrier-specific (negotiated MTU for BLE, peer address for TCP) |
| carrier to owner | `(:rx, segment: string)` | one received segment; consumes one receive credit |
| carrier to owner | `(:tx_credit, n: int64)` | the carrier can take n more `:tx` messages |
| carrier to owner | `(:tx_failed, reason: atom)` | a segment was not sent (`:no_credit`, `:link_down`, `:too_long`) |
| carrier to owner | `(:link_down, reason: atom)` | the link ended (`:closed`, `:reset`, `:timeout`, `:fault`) |

Flow control is credit-based in both directions (board plan §4.6, decided 2026-10-01): nothing is pushed without
credit, and the receive window a TCP carrier advertises follows the owner's `:credit` messages. Ordering per
sender is mailbox order. Failure is the carrier actor exiting with a reason, handled by links, monitors and
supervisors like any actor; a program that needs the link back restarts the carrier under its supervisor.

**What ends a carrier, as built (2026-11-12).** The two families differ today, and the difference is to be removed by the
upgrade below.

| Carriers | `:close` | A fault (failed open, read, write or flush) | A peer that closes |
| --- | --- | --- | --- |
| hosted `(:tcp)`, `(:udp)`, `(:serial)` | `(:link_down, :closed)`, then the carrier ends, `stop_self(:normal)` | `(:link_down, :fault)`, then the carrier ends with `stop_self((:explicit, :link_unavailable))` for a failed open and `(:explicit, :link_lost)` for a failed read or write; a `(:tcp)` dial whose peer does not answer within the connect timeout its address states answers `(:link_down, :timeout)` and ends with `(:explicit, :link_timeout)` (built 2026-11-15; **status 2026-11-18: compiled and run**, trials `transport_addition/app_transport_tcp_link_rules/dangerous_link_dial_timeout_*`, see [transport_hosted_status.md](transport_hosted_status.md)); in each case its supervisor restarts it | `(:link_down, :closed)`, then the carrier ends, `stop_self(:normal)` |
| `(:store)` on `(:memory)` and `(:backing)` (§6.8) | the same | `(:link_down, :medium)` (or `:in_use`, `:mismatch` for a refused open); the backing is closed and **the carrier stays**, not open, until its owner sends `:close` | does not apply |

**The hazard (removed for `cast`, 2026-11-16).** Until 2026-11-16 a `cast` to an actor that had ended ended the sender
with `actor_not_found`. A carrier that ends on its own can end before its owner has read `:link_down`, and an owner that
then sent a `:tx`, a `:credit` or a `:close` it had already decided on was ended too. Nothing the owner did closed that
window. The hosted network carriers had it on every fault and on a peer's close; the store carriers did not, because only
their owner's `:close` ends them. For a store the owner is usually the actor that holds the application's unsaved data,
which is why the store carriers were built the safe way first. A `cast` to an ended actor now returns `false` and the
sender goes on (specification §16.1.2 and §16.1.4), so such a `:tx`, `:credit` or `:close` is dropped and the owner is
not ended. `call`, `call_with_timeout` and the registered casts still raise `actor_not_found`.

**Upgrade note: end on failure everywhere, and change the language (decided in direction, Lee, 2026-11-12; item 1
built for `cast` 2026-11-16, items 2 to 4 not built).**
The intended rule is the one this section states: every carrier ends when its link fails, with an exit reason, and its
supervisor decides what happens next. Making that safe is a change to the language, not to the carriers:

1. **The language (done for `cast`, 2026-11-16).** A `cast` to an ended carrier must not end its sender. A `cast` or a
   `cast_device` to an actor that has ended, or never existed, now returns `false` and the sender goes on. It holds for
   every actor reference, not only a carrier's. It is stated in specification §16.1.2, §16.1.4 and §15.1.2.3 and made in
   the runtime of every target. Built and run on Apple Silicon; changed but not run on Linux AArch64, Linux x86-64,
   STM32-L476RG_raw; run on the ESP32-S3 board on 2026-11-16 (the trial `cast_to_ended_actor_returns_false` as a board
   app: its output matched). `call`, `call_with_timeout` and the registered casts are unchanged and still raise
   `actor_not_found`: **decided (Lee, 2026-11-16), they keep raising.** The legacy builtin `send` also still raises;
   what becomes of it is not decided.
2. **The store carriers: not to be changed (decided, Lee, 2026-11-16).** `store_memory_carrier` and
   `dangerous_store_backing_carrier` keep ending only on their owner's `:close`, and stay, not open, after a medium
   failure or a refused open. The exception of §6.8.2 and §6.8.10 stands as the design, not as an interim state. (The
   note first said they would end on failure as the network carriers do.)
3. **Owners.** With item 2 decided as it is, an owner of a store carrier is unchanged: it sends `:close` after
   `(:link_down, :medium)` to be rid of the carrier, or opens it again. An owner of a hosted network carrier that sends
   after the carrier has ended gets `false` and goes on.
4. **Trials.** A trial in which an owner sends to a carrier that has already ended, for each carrier kind; the
   `ethernet_direct` example's dial retry, which closes a carrier that a refused dial has already ended, is the case
   that exists today. The `(:tcp)` carrier has its trial (2026-11-16,
   `transport_addition/app_transport_tcp_close_after_end`, run on Apple Silicon);
   the other carrier kinds have none yet.

What remains is the trials of item 4 for the other carrier kinds. A program that owns a store carrier must send
`:close` to be rid of it. A program that owns a hosted network carrier should still
treat `:link_down` as the last use of that reference: a message sent after it is dropped.

**Listeners.** A carrier whose `addressing` is `:endpoint` and whose `boundaries` are `:stream` may be opened to
listen instead of connect (`(:tcp)`: `"listen:<port>"` binds 127.0.0.1 only; `"listen:any:<port>"` binds every IPv4
interface, 0.0.0.0, and is otherwise the same; the full address forms and the link rules are in the `(:tcp)` row of §6.3). A listener carries no bytes itself: it answers
`(:link_up, info)` once bound, and for every peer it accepts it spawns **one connection carrier** holding that
peer, a carrier actor like any other, and tells its owner about it. The owner decides who owns each connection
by opening it, the way `gen_tcp:controlling_process/2` hands an accepted socket to the process that will read
it, so a program that serves many peers gives each one an actor of its own and never has to tell their `:rx`
messages apart.

| Direction | Message | Meaning |
| --- | --- | --- |
| listener to owner | `(:accepted, fd: int64, info: string)` | a peer was accepted; `fd` is the accepted connection's descriptor and `info` is carrier-specific (`"peer:<ipv4>:<port>"` for TCP). The listener starts no actor: the owner starts the connection carrier from the state `{ owner: actor_ref_of_word(0), fd: <fd>, rx_credit: 0, up: false, listening: false, link_spec: "" }` (`spawn_dangerous`, or a `:temporary` `:dangerous` supervisor child). **Changed 2026-11-20:** the second field was `conn: dangerous_actor_ref`, a carrier the listener spawned as an unsupervised root actor, which no program could put under a supervisor. |
| program to connection | `(:open, owner: actor_ref, "")` | the sender adopts the connection carrier the owner started for an accepted descriptor: it receives the connection's `(:link_up, info)` and `(:tx_credit, n)` at once, then its `:rx`, `:tx_credit`, `:tx_failed` and `:link_down`, exactly as the owner of a connecting carrier does |
| program to listener | `:close` | closes the listening socket only, answered by `(:link_down, :closed)`; the connections it spawned live on until each is closed or its peer goes away |

Until a connection is opened it polls nothing and the peer's bytes wait in the socket. A connection a listener
spawned is a dangerous actor the program did not spawn (the listener's `spawn_dangerous`, not linked to the
listener); a `:close` to it, or its peer closing, ends it like a connecting carrier.

The ETF frames of §4 and the segments of §5 are `string`s, so every message above is `ActorMessage` by a
type-level `impl` in the built-in `actormessage.silica`, and a program writes no marker for them.

### 6.3 Carriers the hosted paths may provide

Each hosted target's pack lists which of these its build includes; a macOS build and a Linux server build need
not list the same rows (BLE on a headless server, for instance).

| Tag | Provided by | `mtu` | `boundaries` | `delivery` | Notes |
| --- | --- | --- | --- | --- | --- |
| `(:tcp)` | a dangerous actor over the chunk 9 Fifi socket wrappers | 0 | `:stream` | `:reliable_ordered` | the connection actor of board plan §4.6, hosted form. One actor per connection; a listener actor announces each accepted peer with `(:accepted, fd, "peer:<ipv4>:<port>")` and the owner starts the connection carrier from the descriptor (§6.2; changed 2026-11-20, the listener used to spawn it). Address forms (hosted Ethernet plan stage E2, built 2026-11-12; verified by real runs 2026-11-13/14 on the three hosted targets: loopback, refusals, E2418, the classifier, real non-loopback binds, real Wi-Fi on pix; not verified: wireless on nix and the Mac, two addresses on one interface): with no link declared, `"listen:<port>"` binds 127.0.0.1, `"listen:any:<port>"` binds 0.0.0.0 and `"listen:<ipv4>:<port>"` binds that address; under `(:loopback)`, `"listen:<port>"` binds 127.0.0.1, `"listen:any:<port>"` is refused and `"listen:<ipv4>:<port>"` is allowed only inside 127.0.0.0/8; under `(:interface, name)`, `(:ethernet, n)` or `(:wifi, n)`, `"listen:<port>"` binds that interface's first IPv4 address, `"listen:any:<port>"` is refused and `"listen:<ipv4>:<port>"` is allowed only for one of that interface's addresses, and a dial leaves from the interface's address (dials under `(:loopback)` are unchanged). A refusal makes the carrier tell its owner `(:link_down, :fault)` and end `(:explicit, :link_unavailable)`; a malformed IPv4 ends `(:explicit, :bad_address)`. `(:ethernet, n)` and `(:wifi, n)` count only interfaces holding an IPv4 address. Where the checker sees the spawn and a refused address literal in one function it is E2418 (specification §16.4.9). IPv4 literals, including a TCP dial host, use a strict dotted-quad parse (no leading zeros except a bare `0`); a malformed one ends `(:explicit, :bad_address)`. A dial address is `"host:port:timeout_ms"` (hosted Ethernet plan stage E8; built 2026-11-15; **status 2026-11-18: compiled and run, verified on the Mac, pix and nix**, see [transport_hosted_status.md](transport_hosted_status.md)): the connect timeout in whole milliseconds, 1 to 9 decimal digits, greater than 0, stated by the program; there is no default, and an address without it, or with a malformed or zero one, ends `(:explicit, :bad_address)` with nothing dialled. The connect is non-blocking and the carrier waits at most that long; a peer that does not answer in time gives the owner `(:link_down, :timeout)` and ends the carrier `(:explicit, :link_timeout)`; a refused connection is a failed open as before. `:link_up` of a dialled connection carries `"host:port"`. UDP binds the same way (see the `(:udp)` row; verified by trials 2026-11-13/14, and by the example `ethernet_direct_udp` Mac to nix over the LAN). **Plain TCP: no authentication, no encryption, no peer identity** (see the security note under this table) |
| `(:udp)` | the same wrappers | 65507 | `:datagram` | `:unreliable` | an endpoint actor per bound port; the open string is `"host:port@local"`, `local` being `<port>`, `<ipv4>:<port>` or `any:<port>`: no link `<port>` 127.0.0.1, `any` 0.0.0.0, ip that ip; `(:loopback)` `<port>` 127.0.0.1, `any` refused, ip only in 127.0.0.0/8; a named link `<port>` the interface's first IPv4, `any` refused, ip only that interface's address; datagrams leave from the bound address; refusal `(:link_down, :fault)` then `(:explicit, :link_unavailable)`; malformed host or ip `(:explicit, :bad_address)`; the link does not restrict the peer (built; **status 2026-11-18: trials run**, `transport_addition/app_transport_udp_link_rules` and `app_transport_tcp_loopback_link/dangerous_udp_loopback_link`, with goldens) |
| `(:serial)` | a dangerous actor over a Fifi wrapper of the host's serial port (termios on macOS and Linux) | 0 | `:stream` | `:reliable_ordered` | the port and line speed come from the carrier's declaration, `carried_on <name>: (:serial) (:serial_port, "/dev/cu.usbmodem101", 115200);` (§6.7; `spawn_dangerous_carrier(<name>, ...)` puts them in the initial state and `:open`'s `address` is `""`); an `address` `"path@baud"` still names a port directly. This is the host end of the board's USB-UART, USB-Serial-JTAG and USB CDC carriers, so a Mac and the board exchange frames Silica to Silica with no Erlang in between. The wrapper does not flush the port's input at open, which this path needs (§14, board carrier notes) |
| `(:ble_gatt)` | a dangerous actor over a Fifi wrapper of the host's Bluetooth stack (CoreBluetooth on macOS, BlueZ D-Bus on Linux) | negotiated ATT_MTU minus 3 (20 by default, up to 244 after MTU exchange; a characteristic value is at most 512 bytes) | `:datagram` | `:ordered_lossy` for notifications, `:reliable_ordered` for indications and writes with response | `address` names the role and the service, `"central:<uuid>"` or `"peripheral:<uuid>"` (the service has one characteristic toward each side; [transport_ble_plan.md](transport_ble_plan.md) §4 and stage 3); `:link_up` carries the negotiated MTU as `"mtu:<n>"`. Built on macOS (2026-11-10): `dangerous_ble_gatt_carrier`, writes with response and indications only, so its row in `Carrier` is `:reliable_ordered` with `mtu` 20. One program holds up to four sessions, each a carrier of its own, opened one after another. Encryption is as §6.5 says. Not built on Linux (the plan's stage 11, deferred) |
| `(:unix_dgram)` | later, if [IPC_OS.md](IPC_OS.md) is ever built | per OS | `:datagram` | `:reliable_ordered` | cross-process actors on one host |

**`(:tcp)` over IPv6, and a listener bound by name (requests SR-1 and SR-2; built 2026-11-17, hosted targets only; checked on the Mac by scratch runs over ::1 (listen, dial, peer texts, link rules, refusals, a name bind of `localhost`); no trials yet, the Linux hosts not run). **Status 2026-11-18: the trials exist** (`transport_addition/app_transport_tcp_link_rules/dangerous_link_dial_ip6_*`, `dangerous_link_listen_ip6_*`, `dangerous_link_listen_name_*`, `dangerous_link_ip6_echo`, with `.scout` and the three hosted assembly goldens, goldens refreshed from matching runs in `c063517bd9`).** Decisions:

- **Forms.** Dial `"[<ipv6>]:<port>:<timeout_ms>"`; listen `"listen:[<ipv6>]:<port>"`; listen by name `"listen:name:<name>:<port>:<timeout_ms>"`. The IPv4 forms are unchanged, and `"listen:<ipv4>:<port>"` was already the bind to one IPv4 address.
- **Brackets always.** An IPv6 address is written between brackets in every form, because every form ends with `:<port>` and an address made of colons has no other unambiguous end. An unbracketed one is never accepted (`"::1:80:3000"` is `(:explicit, :bad_address)`).
- **One text per address.** As the IPv4 parser accepts one text for each address (no leading zeros), the IPv6 parser (`ipv6_strict` in `silica_sockets.c`, `dangerous_sockets@parse_ipv6`; no libc parser) accepts only the canonical text of RFC 5952: lowercase hexadecimal, no leading zeros in a group, `::` for the longest run of two or more zero groups (the first when two are equally long). Uppercase, a leading zero, an uncompressed zero run, a dotted-quad tail (`::ffff:1.2.3.4`) and a zone (`%en0`) are `(:explicit, :bad_address)`. So is a link-local address (fe80::/10): it needs the zone the forms do not carry, and is not served yet. The port of the new forms is 1 to 5 digits, no leading zero, at most 65535 (the IPv4 forms read their port as before).
- **Families never mix.** Every IPv6 socket is `IPV6_V6ONLY`: `"listen:[::]:<port>"` is every IPv6 interface and never IPv4, `"listen:any:<port>"` every IPv4 interface and never IPv6. A program that wants both opens two listeners. A bare `"listen:<port>"` still binds IPv4 (127.0.0.1, or a named link's first IPv4 address).
- **Link rules** are those of IPv4: `(:loopback)` allows only `"listen:[::1]:<port>"`; a named link allows only an address its interface holds (so `[::]` is refused under every link); a refusal is `(:link_down, :fault)` then `(:explicit, :link_unavailable)`. An IPv6 dial under a named link leaves from the interface's first IPv6 address that is not link-local (none: `(:explicit, :link_unavailable)`). `(:ethernet, n)` and `(:wifi, n)` still count only interfaces holding an IPv4 address. `E2418` does not yet look at IPv6 literals: the carrier's refusal at `:open` is the guard. **Status 2026-11-19:** superseded; `bbd6eccbd1` makes E2418 judge IPv6 listen literals as it does IPv4 ones (trials `link_loopback_listen_ipv6_any_trial`, `link_loopback_listen_ipv6_global_trial` and `link_interface_listen_ipv6_any_trial` in `error_enforcement_addition`).
- **Peers.** `:accepted` and an accepted connection's `:link_up` carry `"peer:[<ipv6>]:<port>"` for an IPv6 peer, in the canonical text; a dialled connection's `:link_up` carries `"[<ipv6>]:<port>"`. The IPv4 texts are unchanged.
- **A name binds, a name is not dialled.** A listener's name is resolved once at `:open` by the system resolver (`getaddrinfo`); its addresses are taken in the resolver's order, both families, link-local IPv6 ones and those the link does not allow are passed over, and the first that binds is the listener's one address. The resolver is the only thing a listener waits for, so the address states the wait, with the dial's rules (no default): no answer in time is `(:link_down, :timeout)` then `(:explicit, :link_timeout)`; a name that does not resolve or binds nowhere is `(:explicit, :link_unavailable)`. A name is letters, digits, hyphens and dots whose last label starts with a letter, so no numeric form reaches the resolver; anything else is `(:explicit, :bad_address)`. A dial takes an address only: choosing among a peer's addresses, their order and the retries is the program's own (Project BEES resolves its peers itself, by ruling).

**Security.** The `(:tcp)` carrier is plain TCP. It provides no authentication, no encryption and no peer identity: anyone who can reach a listening port can connect and send frames, and anyone on the path can read and change the bytes. Secure interchange is being built on top of this carrier in Project BEES (https://github.com/Silica-Language-and-Compiler/project-bees): SEMP/TRUST over mutual TLS 1.3 (ALPN `trust/1`, a certificate whitelist; the TLS engine is selected: OpenSSL on macOS and Linux, Mbed TLS on the NUCLEO-L476RG and the ESP32-S3) and an Erlang-compatible BEAM mode with cookie authentication. As of 2026-11-10 BEES's TLS and TRUST code is not built yet and its cookie handshake is in progress; both build on this carrier's non-loopback support. Today BEES's BEAM-mode wire runs between BEES nodes on loopback only, without the cookie digest (test-only, unauthenticated). The `"listen:any:<port>"` form and direct (non-loopback) TCP are the prerequisite BEES milestone N1 (non-loopback addresses) needs.

Hosted carriers are all Fifi, as specification §20.4 requires; the bytes they deliver are external-danger-touched,
so the owner's `decode` runs in the FFI result-cast handler and is the de-taint point (§4.5).

### 6.4 Carriers the ESP32-S3 path may provide

The ESP32-S3 cross compiler's pack lists which of these a given board release includes; a release built for a
badge without an SD card or a BLE module omits those rows. Every row is a device worker under the device-actor specification (one worker per controller, exclusive window,
`peek`/`poke` only inside the worker), over the board pack's generated register descriptions. Bytes a device worker
reads are not external-danger-touched, so `decode` may run anywhere the frame reaches.

| Tag | Hardware (board doc) | `mtu` | `boundaries` | `delivery` | State of the worker | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `(:uart0)` | **USB-UART**: the CP2102N bridge on the USB-UART jack to UART0 (GPIO43/44); the host sees a USB serial device | 0 | `:stream` | `:reliable_ordered` (no flow control: lossy under sustained load) | exists (`device_esp32s3_uart.silica`, `:puts`) | shared with the runtime console; frames interleave with prints, documented not prevented (plan principle 4). For bring-up and for programs that give up the console |
| `(:uart1)` | UART1 header (TX GPIO35, RX GPIO36) | 0 | `:stream` | `:reliable_ordered` | exists (`device_esp32s3_uart1.silica`, stage 1 of [transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md), 2026-11-09; plan item N); declared as `carried_on host_line: (:serial) (:uart, 1, 115200);` since stage S-C (§6.7) | **the first board carrier.** The pack row `provides_carrier "uart1"` and the window `:esp32s3_uart1` are in the ESP32-S3 pack; the board sends (`silica_32_transport_uart1_etf`), the Mac peer is `programmer_tools/transport_uart1_demo` (the hosted `(:serial)` carrier, or the Erlang peer behind `serial_to_tcp_bridge.py`). A host bridges it to its network, or an Erlang port program reads it directly: the ETF-over-UART demo (§10) |
| `(:usb_serial_jtag)` | the native USB-C jack through the fixed-function USB-Serial-JTAG controller | 0 | `:stream` | `:reliable_ordered` | exists, both directions (`device_esp32s3_usb_serial_jtag.silica` `usb_serial_jtag_carrier`, beside the item F console worker in the same module; stage S-A of [transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md) §8, 2026-11-09); declared as `carried_on usb: (:serial) (:usb_serial_jtag);` since stage S-C (§6.7) | **the first board carrier with a peer on the wire:** the pack row `provides_carrier "usb_serial_jtag"` is in the ESP32-S3 pack; `silica_33_transport_usb_serial_jtag_etf` sends an accelerometer frame and decodes the LED reply, `examples/transport_pairs/usb_accel_led_erlang_and_silica` sends a sequence of readings and drives the LED each reply names (stage S-D; the board demos are now in `examples/transport_pairs/`, `silica_33` as `usb_basic_exchange`), the Mac peer is `programmer_tools/transport_usb_serial_jtag_demo` (the hosted `(:serial)` carrier, or the Erlang peer behind `serial_to_tcp_bridge.py`), seen on the board both ways. The second console; enumerates as 303A:1001; no line speed (the host's baud is ignored). Device role only; shares GPIO19/20 and the internal PHY with the OTG controller (next row), so a program owns one of the two. The host must not toggle DTR/RTS on the port ((0, 1) resets the chip) and must not flush its input at open (the board's frame is already in the driver) |
| `(:usb_cdc)` | **USB CDC, dual role (DRD)**: the native USB-C jack through the USB OTG controller, CDC-ACM class. Device role: the board enumerates as a CDC-ACM serial port on a host. Host role: the board is the USB host and talks to an attached CDC-ACM device (another board, a modem). The role is chosen at `:open` (`address` is `"device"` or `"host"`, optionally with a VID:PID to accept) and reported in `:link_up` | 0 (CDC-ACM is a byte stream; the stack packs it into 64-byte full-speed bulk packets below the carrier) | `:stream` | `:reliable_ordered` | not started: plan items K (interrupts), H (DMA) and L (the USB OTG stack: enumeration, descriptors, endpoints, control transfers, and the host-side enumeration for DRD) | the PHY is routed to the OTG controller instead of USB-Serial-JTAG by a board-pack register (eFuse `USB_PHY_SEL` 0 leaves it on USB-Serial-JTAG at reset), and the two controllers' windows are owned by different workers, so a program maps one, never both. Host role may need GPIO control of the board's `pd_switch` / `dm_pd_switch` power-role lines (plan §6, open). The carrier is the CDC-ACM layer of the item L stack; CDC-NCM/ECM over the same stack is the network link of plan §4.6, not this carrier |
| `(:spi2)`, `(:spi3)` | SPI2 (display) and SPI3 (SD card) controllers, both as master | 64 (the controller's data buffer) | `:datagram` | `:reliable_ordered` | SPI2 driver exists (item A) | a carrier only toward an SPI peer that speaks the §5 segment protocol; the display and the SD card are not peers (next row) |
| `(:sd_blocks)` | SD card on SPI3 | 512 | `:storage` | `:reliable_ordered` | plan item I | a **storage carrier**: `:tx` appends a frame to the block log, `:rx` replays frames from it. `address` is a block range. Logging ETF-encoded readings to the card is the use | **Superseded by §6.8 (2026-11-11): `(:sd_blocks, n)` is a link of the `(:store)` kind.**
| `(:i2c0)` | I2C0 (SCL GPIO42, SDA GPIO41) as master | 32 | `:datagram` | `:reliable_ordered` | plan item G | `address` is the 7-bit peer address; the accelerometer (0x1C) is a sensor, not a carrier (§6.6) |
| `(:ble_gatt)` | the chip's own radio, see §6.5 | 20 to 244 | `:datagram` | per §6.3 | both roles, in a program built as a guest of ESP-IDF (transport_ble_plan.md stages 7, 9 and 10) | same tag and contract as on the hosted paths. Not a device worker: `dangerous_ble_gatt_board_carrier`, an ordinary actor above the radio actor that alone calls the Bluetooth host. The board holds one link at a time: the first carrier a program opens takes the radio, and an `:open` to another answers `(:link_down, :fault)` |

Not carriers: GPIO, LEDC (buzzer), RMT (the 24 addressable LEDs), the display on SPI2, the buttons, the joystick
and battery analog inputs, the accelerometer. They are sources and sinks of transportable values (§6.6).

### 6.5 Bluetooth

Bluetooth Low Energy is a carrier with one tag, `(:ble_gatt)`, and one contract (§6.2), whatever provides it:

1. **Hosted paths:** a Fifi wrapper of the OS stack (§6.3). Built on macOS over CoreBluetooth; the Linux wrapper
   over BlueZ is deferred.
2. **The board, through the chip's own radio.** The ESP32-S3's controller is a closed ESP-IDF library written
   for FreeRTOS, so a program that declares the carrier is built as a guest of ESP-IDF: ESP-IDF owns the chip,
   and Silica's two schedulers run as its tasks, one per core. The host is NimBLE, foreign code behind a Fifi
   wrapper. One radio actor owns the wrapper, and the carrier is an ordinary actor above it. Built in both roles.
3. **The board, through an external module** on the UART1 header (an HM-10 class module, or a second ESP32
   running Espressif's AT firmware). Not built, and dropped once the chip's own radio worked.

[transport_ble_plan.md](transport_ble_plan.md) is the plan these were built to, and its §6 records what each
stage measured.

**The service.** A link is one GATT service with one characteristic toward each side: the peripheral indicates
on one, and the central writes with response on the other. The `:open` address names the role and the service,
`"central:<uuid>"` or `"peripheral:<uuid>"`; with no UUID the service is the Nordic UART Service, which phone
test applications know. A phone is therefore a peer with no Silica on it.

**What BLE asks of the `Carrier` properties.** The 20-byte default payload makes segmentation (§5) the normal
case. Notifications are `:ordered_lossy`, so the carriers use indications and writes with response, which the
peer confirms one by one; `:tx_credit` comes back when the peer has taken the segment. The MTU is known only
after `:link_up`, which carries it as `"mtu:<n>"`, and the owner passes that figure to `wireframe@frame`. One
frame is in flight on a link at a time, so `frame_seq` is 0.

**Pairing and encryption: the peripheral decides.**

- A board as peripheral requires an encrypted link. It asks its central to pair when the central connects, and
  `:link_up` comes when the central has paired and subscribed.
- A central pairs when its peripheral requires it. macOS and iOS do so by themselves; the board does so when its
  subscription is refused for want of encryption.
- A Mac program as peripheral has an open link. macOS lets a peripheral pair only from an application with a
  window, so a command-line program cannot require it.
- The pairing is LE Secure Connections with no code. It keeps a listener out and does not prove who the peer
  is: any nearby device can pair. No keys are kept, so every link pairs afresh, and a phone asks its user each
  time.

**How many links.** A Mac program holds up to four sessions, each a carrier of its own. The board holds one
link; it reaches several peers in turn by closing and opening again.

### 6.6 The board's sensors and actuators as transportable values

The board's hardware that is not a link appears in transport as typed values. The port documents, beside its
board pack, a small vocabulary of board value types and the limits a decoder of each should use, so that a BEAM
node and a Silica program agree on them:

| Hardware | Value type | Direction |
| --- | --- | --- |
| accelerometer (MMA8452Q over I2C0) | `(:accel, { x: int16, y: int16, z: int16, at_ms: uint64 })` | board to peer |
| buttons (Left, Right, Down, Up, A, B, Point) | `(:buttons, { mask: uint8, at_ms: uint64 })` | board to peer |
| joystick and battery (analog) | `(:analog, { x: uint16, y: uint16, battery_mv: uint16 })` | board to peer |
| single LED, RGB LED | `(:led, { which: :single \| :red \| :green \| :blue, on: boolean })` | peer to board |
| the 24 addressable LEDs | `(:led_row, List[{ r: uint8, g: uint8, b: uint8 }, normal])` with `max_length: 24` | peer to board |
| buzzer | `(:tone, { hz: uint32, ms: uint32 })` | peer to board |
| display | `(:text, { row: uint8, text: string })` with `max_length: 64` | peer to board |

These are inline types written out in the port's `board_values.silica` as documentation and trial fixtures (there is nothing to declare, §4.1); a program may ignore them and use its own types.

### 6.7 Links: the hardware under a carrier

A carrier names how bytes travel (its kind: `:tcp`, `:udp`, `:serial`). The **link** is the hardware layer under it:
the OS interface on a host, or the UART, the USB-Serial-JTAG controller, a Wi-Fi station or an Ethernet MAC on a board.
The carrier declaration names the link, in the top-level form `carried_on name: (:kind) (:link, params...);`, for
example `carried_on host_line: (:serial) (:uart, 1, 115200);` on the ESP32-S3 and `carried_on board: (:serial)
(:serial_port, "/dev/cu.usbmodem101", 115200);` on the Mac (the head `carried_on` leaves the built-in module `Carrier`
unaffected and is a reserved word). `Carrier@mtu(name)` and the other properties answer the kind's row; the link
narrows nothing in this phase. `spawn_dangerous_carrier(name, policies...)` installs the carrier and replaces
`spawn_dangerous` with the module's initial-state literal: the target's transport pack (§6.0) spells what it starts (a
`dangerous_` actor on a host, the device worker on the board). Each pack lists the links the target provides, as it
lists carriers (`provides_link`, with `provided_links`, `link_console_note`, `link_baud_ok`, `carrier_spawn` and
`carrier_module`), and a link the target cannot provide is a compile-time error (E2412; E2413, E2414, E2415 and E2417
for the language-level checks; E1081 for a malformed line). The built-in module `Link` (`compiler/stdlib/Link.silica`,
closed like `Carrier`) answers the language-wide link facts. A link failure is a supervised actor failure, not a value
the sender checks. **Implemented 2026-11-09 (stage S-C of [transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md))
on the Apple Silicon Mac and the ESP32-S3_raw board**; the Linux packs list no link yet. The design is
[transport_links_design.md](transport_links_design.md) and the normative text is specification §16.4.9.


### 6.8 Storage carriers: durable logs, transport through time

**Status: design, 2026-11-11 (Lee's decisions are recorded at the end). Phases S0 and S1 are implemented on Apple
Silicon (2026-11-12; §6.8.9 and §6.8.10 say what was built and where it differs from the text below). S2 is implemented in
the source of the Linux packs (the storage carriers are in all three hosted packs); the Linux packs are built and run in
the next trial pass, so S2 is not yet verified on Linux. S3 is not built.** Status 2026-11-18: S2 is verified on Linux by the full hosted trial runs recorded in commit `6e3f85e229` (2026-11-13: green on host, linux_aarch64 and linux_x86_64, 35296 / 35305 / 35305 passed, 0 failed), in which `app_transport_store_memory` and `app_transport_store_backing` were already in `SUB_TRIALS` with Linux goldens and both Linux packs already had the `"store"`, `"memory"` and `"backing"` rows; this is the full hosted run, not a separate S2 gate run. (The sentences above were written on 2026-11-12, a day before that run, and are superseded by this note.) A program
that must keep values past a restart sends them to a **storage carrier**. The peer is the program's own future
self (or another program that opens the same medium afterwards; one owner at a time, §6.8.2). Everything else is the transport the rest of §6 already
describes: the same `carried_on` declaration, the same pack rows, the same `WireFormat` traits, the same
`wireframe` framing, the same actor contract with credit-based flow control. A storage carrier adds a medium that
remembers and a few messages that say so.

**What this is not.** There are no files, directories, names or paths in the language. There is no random-access
update or delete: data is appended, replayed and released, which is also how immutable values behave. There is no
in-memory database inside the carrier. The only data held in memory is the **write-behind buffer**, the analog of
a TCP send buffer, so the memory a store costs is its declared window, never the size of the data. A keyed
in-memory store (configuration, an actor's checkpoint) can be built later as a library that replays a log into a
map; it is not part of the carrier. Logging large volumes, far past the size of RAM, is a first use, not an
afterthought.

#### 6.8.1 The declaration: kind `(:store)`, links name the medium

```silica
carried_on audit:  (:store) (:sd_blocks, 0, :ring);          // board: region 0 of the SD card, oldest records overwritten
carried_on config: (:store) (:flash_region, 1, :stop);       // board: region 1 of the internal flash, refuse when full
carried_on trace:  (:store) (:backing, "/var/lib/app/trace.sildat", 67108864, :trim);   // hosted: where the bytes live and how many; the path appears only here
carried_on scratch:(:store) (:memory, 65536, :stop);         // any target: RAM medium, nothing survives; for trials
```

The links are the medium under the carrier (§6.7), the same way `(:uart, 1, 115200)` and `(:serial_port, path,
baud)` are. Every store link takes a fixed number of parameters, as `Link@arity` requires, and the retention mode is
always written (decided 2026-11-12: there is no default): `(:memory, capacity, retention)`, `(:backing, path, capacity,
retention)`, `(:sd_blocks, n, retention)`, `(:flash_region, n, retention)`. A **region** is a span of the medium that
one declaration owns: the board pack names the regions of the card and of the flash (a static table, the way it names
register windows), and the hosted `(:backing, path, capacity, retention)` is one region of `capacity` bytes, created at
that size by the first open. A backing that already exists at another size is not resized: the open ends with
`(:link_down, :mismatch)`. The write-behind buffer's size is the pack's number, not a link parameter (§6.8.2).
**A backing's name ends in `.sildat`** (Lee, 2026-11-12): every hosted example, trial and document names its storage
location that way (`"/var/lib/app/trace.sildat"`), so a Silica data file is recognisable on a host and can be kept out of a
repository by one ignore rule.

**The medium decides the kind of actor.** The `(:memory)` carrier touches nothing foreign, so it is an ordinary actor and
not a dangerous one: `spawn_dangerous_carrier(<name>, ...)` answers an `actor_ref` for a `(:memory)` store. The hosted
`(:backing)` carrier goes through a C sidecar, so it is a dangerous actor and the same call answers a
`dangerous_actor_ref` for it. A program that holds the carrier's reference in a typed binding therefore names the
reference type of its medium.

The declaration needs no new diagnostic. A region claimed by two declarations in one build is E2415, exactly as one
UART or one serial path is; an unknown link tag is E2413; a link the target does not provide is E2412, a region number
the pack does not list included (as `(:uart, 3)` is); a parameter that fails the link's rules is E2417 (a retention not
in `:ring | :stop | :trim`, a capacity that is not a literal or not a multiple of the block size, a wrong parameter
count); a link that cannot carry the kind is E2414. The hosted port's C sidecar is the only place a host file exists
(`pwrite` and a full flush); the word is not part of the language.

**The kind's row.** `Carrier@boundaries(store)` is `:storage`: a record is the unit, and records keep their
boundaries and their order. `Carrier@delivery(store)` is `:reliable_ordered` with the loss window of §6.8.5.
`Carrier@addressing(store)` is `:region`, a value this kind adds to the list of §6.1. `Carrier@mtu` is the largest
record payload: the medium's block size less the block header and the record envelope (§6.8.4), because a record never
spans two blocks. The block size is the pack's number for each medium, so for a store `Carrier@mtu(<name>)` answers
from the link; this is the first kind whose link narrows the row (§6.7). `wireframe` gains a `:storage` mode (§6.8.3)
that cuts a bigger frame into records and puts it back.

#### 6.8.2 The vocabulary

The §6.2 messages carry over unchanged where the meaning fits. The additions are marked. Every sequence number in a
message is **exclusive**: it names the first record *not* covered, so an empty log has an answer for each of them.
Sequence numbers and counts are `int64` in messages; a sequence number is 8 bytes on the medium. `:sync` and
`:read_stop` are bare atoms, as `:close` is, because a one-atom tagged tuple is not a run-time value.

| Direction | Message | Meaning |
| --- | --- | --- |
| program to carrier | `(:open, owner: actor_ref, address: string)` | claim the region; `address` is `""` (the stores take no address; reserved) |
| program to carrier | `(:tx, segment: string, from: actor_ref)` | append one record to the write-behind buffer; consumes one send credit; the carrier numbers it. A record that is not accepted takes no number |
| program to carrier | `:sync` **new** | make everything accepted so far durable; answered by `(:synced, next)` |
| program to carrier | `(:read, from: int64)` **new** | replay the records from sequence number `from`, in order, as `:rx`, under receive credit |
| program to carrier | `:read_stop` **new** | end the replay in progress; answered by `(:rx_end, next)` with the number of the first record not delivered |
| program to carrier | `(:credit, n: int64)` | the owner will accept n more `:rx` messages (replay is paced by this, as a TCP receive window is). The credit is the carrier's, not one replay's: credit left over when a replay ends is still good for the next replay |
| program to carrier | `(:trim, upto: int64)` **new** | release every record with a sequence number below `upto`; answered by `:log` once the release is durable |
| program to carrier | `:close` | drain the buffer to the medium, make it durable, then `(:link_down, :closed)` |
| carrier to owner | `(:link_up, info: string)` | the region is claimed and its log recovered (§6.8.4); `info` names the medium, for people to read. It is followed at once by `:log` |
| carrier to owner | `(:log, oldest: int64, next: int64, capacity: int64)` **new** | the state of the log: the oldest record held, the number the next accepted record will get, the region's capacity in bytes. Sent after `:link_up`, after a `:trim` has become durable, and after `(:read_failed, :trimmed)` |
| carrier to owner | `(:tx_credit, n: int64)` | n buffer slots were freed: those records have reached the medium (written, not necessarily durable) |
| carrier to owner | `(:synced, next: int64)` **new** | every record numbered below `next` is durable (the medium's flush has returned); `next` is also the number the next accepted record will get |
| carrier to owner | `(:rx, segment: string)` | one replayed record; the owner counts from `from` to know its number |
| carrier to owner | `(:rx_end, next: int64)` **new** | the replay is over: it reached the `next` that held when the `:read` was accepted, or a `:read_stop` ended it at `next` |
| carrier to owner | `(:tx_failed, reason: atom)` | a record was not accepted and took no number: `:no_credit`, `:too_long`, `:full` (a `:stop` or `:trim` region with no room) |
| carrier to owner | `(:read_failed, reason: atom)` **new** | `:trimmed` (the cursor is below `oldest`, at the `:read` or because a `:ring` writer overtook the replay; a `:log` follows), `:beyond_tail`, `:busy` (a replay is already in progress), `:corrupt` (a record failed its check; the replay stopped before it) |
| carrier to owner | `(:link_down, reason: atom)` | `:closed`, `:fault`, `:medium` (the backing could not be opened, or a read, a write or a flush failed: the medium is given back and the carrier stays, not open, until its owner sends `:close`; what the log holds is what the next open's `:log` reports. §6.2 says why it stays and what is to change), `:in_use` (the region was already open), `:mismatch` (a backing of another size) |

**Two acknowledgements.** `:tx_credit` and `:synced` are the two levels, as a TCP program has the window space and the
peer's acknowledgement. The carrier numbers records in acceptance order, the first accepted record after an open taking
the `next` of that open's `:log`, and the owner counts its own accepted `:tx` from there. A program that must not lose a
record waits for a `(:synced, next)` with `next` above that record's number. A program that only wants room to keep
writing waits for `:tx_credit`. An owner that has lost count (a `:tx_failed` does not say which record it refused) sends
`:sync`: the `next` of the answer is exactly the number of records accepted so far.

**Write-behind.** The carrier drains its buffer when it is full to a threshold, when the carrier is idle, on `:sync` and
on `:close`, in units the medium likes (a card block of 512 bytes, a flash page), so lazy writing is what keeps a flash
alive. The buffer is counted in **slots**: one slot holds one record of up to `mtu` bytes with its envelope, and one
send credit is one slot, so credit and buffer space are the same count. This is worst-case sizing: short records leave
part of their slot unused in RAM, and are still packed back to back on the medium. The slot count is the pack's number
for the target. The buffer lives on the carrier actor's own stack, and the compile-time check of its size arrives with
the per-target ceiling of §12 item 12. A `:read` first drains the buffer, so a replay sees every record accepted before
it.

**Replay.** One replay runs at a time; a `:read` during one is answered `(:read_failed, :busy)`. A replay covers the
records from `from` up to the `next` that held when the `:read` was accepted and ends there with `(:rx_end, next)`.
Records the owner appends meanwhile are not part of it: an owner that follows the tail reads again from that `next`.
Appending during a replay is allowed. Receive credit outlives a replay: credit left over when a replay ends, at its
`next` or by `:read_stop`, is still good for the next replay, because the credit of §6.2 belongs to the carrier and not
to one replay.

**Exclusive.** One owner per region, and so one reader: a consumer in another actor is served by the owner. The
compile-time claim is above; at run time a second open of an open region ends with `(:link_down, :in_use)`. On a host
the sidecar holds an exclusive lock on the backing (`flock`), so a second process gets the same answer. Another program
may open the region after the first has closed it.

#### 6.8.3 Records, framing and the codecs

All codecs are available: a record is `encode(<any WireFormat>, value)`, framed like every other frame. Two layers add
what a medium needs, and neither touches the derivation.

1. **Frame header (program level, in `wireframe`).** `wireframe@record(format: atom, schema: int64, frame: string)
   -> string` puts a one-byte format id and a two-byte
   schema version the program chooses in front of the encoded frame, and `wireframe@unrecord` takes them off,
   answering `(:ok, format, schema, frame) | (:rejected, atom)`. Records in different formats and versions can share a
   region, and a program reads an old version with `decode` for the old type and migrates in its own code. The id is a
   column of the `WireFormat` table, `WireFormat@id(tag)`: `(:etf)` is 1, `(:cbor)` 2 (fixed before the build order was settled, so it stays 2 although `(:silica_shape)` lands first), `(:silica_shape)` 3, further ids as protocols land,
   and 0 is never a format, so a zero-filled medium is `(:rejected, _)`. The ids are normative (§11).
2. **Record envelope (carrier level).** The carrier writes `{ length, seq, crc32c, payload }` and nothing else is the
   program's business: the sequence number and the check belong to the medium, which has to find the end of the
   log after a crash. A payload larger than `mtu` is segmented by `wireframe` (§5) into a run of records.

**How large.** One value is one frame, and a frame is held whole in memory by `encode` and by `unframe`: it is bounded
by the `max_bytes` of its `decode`, by the target's ceiling (§12 item 12) and by the 32768 segments of `mtu - 4` bytes
the 15-bit segment index allows. Data larger than that is a **stream of values**, one frame each; the owner feeds
records as credit arrives, and that is what keeps RAM use flat however long the log is.

**The `:storage` framing mode (decided 2026-11-12).** A log can hold the front of a frame whose rest never arrived: a
crash in the middle of a frame, a `:ring` reclaim or a `:trim` that removed its first records, a `(:read, from)` that
lands inside it. So in `:storage` mode every record carries the §5 segment header, a frame that fits in one record
included (index 0 with the last bit set), and index 0 is the frame-start marker `unframe` resynchronises on:

- a record with index 0 that arrives while a reassembly is in progress drops the unfinished frame and starts the new one;
- a record with a non-zero index that arrives when no reassembly is in progress, or out of order, is skipped with
  `(:more, state)` and the state emptied, and the next index 0 starts a frame.

A replay therefore never fails on an orphaned segment and never joins two frames; the orphan is dropped without a
report. `frame` takes the mode from `Carrier@boundaries`, as it does for `:stream` and `:datagram`; `unframe` takes it from the
state, which `fresh` makes from `Carrier@boundaries` and `Carrier@delivery` (§5). The carrier itself still knows nothing
about frames.

Everything read from the medium goes through `decode` before use, and `decode` is where the danger is resolved, exactly
as for every other carrier (§4.5; decided 2026-11-12): the bytes of a record are untrusted whatever the medium and
whatever the target, a card that another machine wrote included, and only the value `decode` re-creates is used.

#### 6.8.4 The layout and recovery

The region is divided into blocks. The block size is the pack's number for the medium: a multiple of its write unit
(the 512-byte sector of a card or of a backing) and of its erase size where it has one. A record never spans two
blocks, which is what makes `mtu` the block size less the header and the envelope, and a block whose remaining space
cannot take the next record is closed with a pad marker. Each block begins with a header
`{ first_seq, state, crc32c }`; records follow it back to back. A `:ring` region reuses blocks in order, a `:stop` or
`:trim` region leaves blocks free until released. This is the standard log-structured layout and it is why open and
seek are cheap on a log of any size. A block header that fails its own check is a block that is not part of the log.

**Open** reads only the block headers to find `oldest` and the tail block, then scans the tail block record by record,
checking each envelope. The log ends at the first record that fails its length or its CRC, **or whose sequence number
is not the one after the record before it** (the first record of a block must carry the header's `first_seq`). The
sequence test is what stops the scan at the tail of a reused block: on a medium that is not erased, the records of
the previous lap are still there after the tail with good CRCs, and only their numbers show they are old (decided
2026-11-12). The tail is logically truncated there (a torn write is expected after a power loss) and `next` is the
number after the last good record.

**A sync pads; synced bytes are never rewritten (decided 2026-11-12).** `:sync` writes the buffered records, then a
pad marker (a zero length) that fills the rest of the medium's write unit: the 512-byte sector of a card or of a host
backing, nothing on a flash that programs single bytes into an erased page. The next record starts on the next write
unit. A torn write after a sync can then only damage bytes that were never reported as `:synced`, which is what the
contract of §6.8.5 needs. A scan that meets a pad marker goes on at the next write unit. A `:sync` with nothing
accepted since the last one writes nothing. The cost is the program's to choose: a sync after every small record spends
a write unit on each, a sync after a batch spends at most one.
`(:link_up, info)` reports `oldest` and `next`. **A seek** by `(:read, from)` is a binary search over the block headers
and a scan inside one block. A record that fails its check in the middle of a replay stops the replay with
`(:read_failed, :corrupt)`; the carrier never skips a bad record, because the rest of the log after it is not trusted.

An unfinished segmented frame, at the tail or anywhere else in the log, is dropped by `wireframe@unframe` in `:storage`
mode (§6.8.3): the next frame-start record begins a fresh frame, in this replay and in every later one.

#### 6.8.5 What a program may rely on

After a crash, a power loss or a restart, the log holds **every record below the last `(:synced, next)` it saw**, in order,
with no holes, plus possibly some of the records after it and never a reordered or a partial one. Records still in the
write-behind buffer at the time are lost. Nothing is flushed on a low-power signal in this design: that needs the
interrupt support the ESP32-S3 port does not have yet (peripherals plan item K). A medium that cannot honour its flush
is a defect of its worker, not a weaker contract.

**Retention.** The link's last parameter picks one of three, because each has a different failure story:

| Mode | When the region is full | A reader behind `oldest` |
| --- | --- | --- |
| `:ring` | the oldest block is reclaimed and `oldest` advances; writing never stops | `(:read_failed, :trimmed)` |
| `:stop` | `:tx_credit` stops, further `:tx` fail with `(:tx_failed, :full)`; nothing is ever overwritten | none |
| `:trim` | as `:stop`, until the owner sends `(:trim, upto)`, which releases the blocks that lie wholly below `upto` (a durable queue: a consumer reads, then trims) | `(:read_failed, :trimmed)` |

The mode is always written; there is no default (§6.8.1). `(:trim, upto)` is accepted in every mode (a `:ring` program
may release early), and is answered by `:log` once the release is durable.

**A trimmed queue delivers at least once.** Release is by whole blocks, so after a `(:trim, upto)` the `oldest` of the
`:log` can be below `upto`, and a consumer that restarts and reads from `oldest` sees those records again. A consumer
that cannot tolerate a repeat keeps its own position as a record.

#### 6.8.6 What each target provides

| Link | Target | State |
| --- | --- | --- |
| `(:memory, capacity, retention)` | every target | the test medium: the region is a RAM buffer, nothing survives; it makes every trial of the contract run without hardware, as `(:loopback)` does for TCP. Its carrier is an ordinary actor and its reference an `actor_ref` (§6.8.1) |
| `(:backing, path, capacity, retention)` | the hosted paths | a sidecar over `pwrite` and a full flush (`F_FULLFSYNC` on macOS, `fdatasync` on Linux); one backing object per declaration, claimed once per path and held under an exclusive `flock` while open. Its carrier is a dangerous actor and its reference a `dangerous_actor_ref` (§6.8.1) |
| `(:sd_blocks, n, retention)` | the ESP32-S3 | needs the SPI3 block worker (peripherals plan item I, not built) |
| `(:flash_region, n, retention)` | the ESP32-S3, the STM32 | needs a flash controller worker; which medium comes first is open (§6.8.8) |

The row `(:sd_blocks)` of §6.4 is superseded by this section: it is a link of the `(:store)` kind, not a carrier tag of its own.

#### 6.8.7 Trials and phases

Trials, on `(:memory)` first so they run everywhere: append and replay of every row of §4.2 under `(:etf)` and, once
they land, `(:silica_shape)` and `(:cbor)`; two acknowledgement levels (`:tx_credit` before `:synced`); credit-paced replay of a log many times
the buffer; a value larger than `mtu` across records and back; `:ring` wrap with a reader behind `oldest`; `:stop` and
`:trim` full and release, with the `:log` answer; `:in_use`; `:busy` and `:read_stop`; a replay across an orphaned
partial frame and a `(:read, from)` that lands inside a frame (§6.8.3). Failure trials for each declaration error above.
The trials that need a medium that survives are on `(:backing)`, since `(:memory)` keeps nothing: a second program run
that reads what the first wrote, a torn tail (a backing truncated mid-record), a flipped byte (`:corrupt`), stale
records after the tail of a reused block, a sync's padding, `:mismatch`, and a restart of the carrier actor that finds
its log again. The board adds the medium's own trials.

| Phase | Delivers | Closes when |
| --- | --- | --- |
| S0 | the §6.8.2 vocabulary, the envelope, `wireframe@record` and `unrecord`, the `(:store)` kind and `Link.silica` rows, `(:memory)`; Apple Silicon | every `(:memory)` trial above passes; failure trials green; goldens regenerated |
| S1 | `(:backing, path)` with its sidecar; restart trials across two program runs | every `(:backing)` trial above passes on a real backing |
| S2 | Linux AArch64 and x86-64 lock-step (implemented in the packs' source; built and run in the next trial pass; superseded 2026-11-18: green on both in the full hosted run of `6e3f85e229`, 2026-11-13, not a separate S2 gate run; Linux goldens refreshed in `c063517bd9`) | the suite is green on both; goldens regenerated on a Linux host |
| S3 | the board medium and its worker (flash or SD), `:ring` wear behaviour measured | the board trials of §6.8.7 pass on the real board |
| later | the keyed in-memory library over a replay; BEES's ETS and DETS substrate; a hash chain or encryption at rest | their own designs |

#### 6.8.8 Decisions and open questions

**Decided (Lee, 2026-11-11).** (1) Two acknowledgement levels: `:tx_credit` for buffer space and `:synced` for durability.
(2) Cursor reads and replay are in the first version. (3) The retention modes are `:ring`, `:stop` and `:trim`. (4) The
loss window of §6.8.5 is accepted: the unsynced tail is lost on power loss. Also decided: storage is built inside
transport as a carrier kind, the data held in memory is the write-behind buffer (the analog of a TCP send buffer), and
logging of large volumes is a requirement.

**Decided (Lee, 2026-11-12).** (5) `wireframe` has a `:storage` mode in which every record carries the segment header and
index 0 is the frame-start marker a replay resynchronises on (§6.8.3). (6) Recovery ends the log at a break in the
sequence numbers as well as at a bad length or CRC, and the block header carries its own check (§6.8.4). (7) A sync pads
to the medium's write unit, so synced bytes are never rewritten (§6.8.4). (8) `decode` is where the danger of stored
bytes is resolved, on every target, as for every other carrier (§6.8.3).

(9) One value is one frame and is bounded by RAM; large data is a stream of values (§6.8.3). (10) `:log` carries the
log's numbers as typed values, every sequence number is exclusive, a refused record takes no number and a medium failure
answers `(:link_down, :medium)` (§6.8.2; as built the carrier then stays until `:close`, and ends on the failure once
the upgrade of §6.2 is made). (11) One send credit is one buffer slot of `mtu` bytes plus the envelope; the slot count is
the pack's and the buffer is on the carrier actor's stack (§6.8.2). (12) Store links take fixed parameters with the
retention always written and a capacity on `(:backing)`; a host backing is locked while open (§6.8.1). (13) One replay
at a time, ending at the `next` of its `:read`, with `:read_stop` and `:busy` (§6.8.2). (14) `:trim` is answered by
`:log` and a trimmed queue delivers at least once (§6.8.5). (15) Format ids are `WireFormat@id`, 0 reserved (§6.8.3).
(16) A record never spans two blocks; the block size is the pack's number and gives the `mtu` (§6.8.4).

(17) Sequence numbers and counts in messages are `int64`; a sequence number is 8 bytes on the medium (§6.8.2). (18)
`:sync` and `:read_stop` are bare atoms, as `:close` is (§6.8.2). (19) The `(:memory)` carrier is an ordinary actor and
its reference an `actor_ref`; a hosted `(:backing)` carrier is a dangerous actor (§6.8.1). (20) Receive credit outlives
a replay (§6.8.2).

**Decided (Lee, 2026-11-16).** Three points that were written into this section during the review without a ruling are
accepted as written: (21) `:trim` is answered by `:log` and a trimmed queue delivers at least once (§6.8.5, decision 14);
(22) a record never spans two blocks, and the block size gives the `mtu` (§6.8.4, decision 16); (23) the recovery
trials run on `(:backing)` and not on `(:memory)` (§6.8.7). (24) The store carriers end only on their owner's `:close`
and stay, not open, after a failure (§6.2, upgrade note item 2).

**Open.**
1. (Closed 2026-11-12: there is no default retention.)
2. Which medium comes first on the board, internal flash or the SD card, and the board pack's region table.
3. The record envelope's exact layout: sequence number width (settled: 8 bytes on the medium, `int64` in messages;
   §6.8.9), CRC-32C proposed, the block header, the largest record per medium. (Status 2026-11-18: settled for `(:memory)` and `(:backing)` in §6.8.9: 16-byte envelope, CRC-32C, 16-byte block header, 4064-byte largest record; the largest record for a board medium waits for that medium.)
4. Whether `:close` implies `:sync` (proposed yes: it drains and makes durable before `:link_down`). (Status 2026-11-18: built as proposed, in `store_memory_carrier.silica` and `dangerous_store_backing_carrier.silica`, and stated in specification §16.4.11.)
5. Whether a replay sees records that are only in the buffer (proposed yes, by draining first, §6.8.2). (Status 2026-11-18: built as proposed; `:read` drains first in both store carriers.)
6. Hash chain or MAC per record for tamper evidence, and encryption at rest: not in this design; the CRC detects accidents
   and not an adversary.
7. Whether a named-stream scheme (several logs in one region found by atom) is ever needed; the declared regions avoid
   a run-time directory, and the answer waits for a use.
8. The tag `(:store)` and the retention atoms' spelling (provisional).

**Follow-ups when it is built.** `Carrier.silica` gains the `(:store)` row; `Link.silica` the links and their parameters;
each pack lists the links it provides; a new subsection of specification §16.4 carries the vocabulary and the loss
window as normative text, with the `:region` addressing value and the `WireFormat@id` column; §10 gains one row for phases S0 to S3 (detailed in §6.8.7); the diagnostics table keeps E2412 to E2415 and E2417 as they
are.

#### 6.8.9 Implementation status: phase S0 (2026-11-12, Apple Silicon)

*Update:* the `(:memory)` link is since ported to the linux_aarch64 and linux_x86_64 packs (source only; built and run in the next trial pass). Status 2026-11-18: the Linux packs were built and run in the full hosted trial runs of `6e3f85e229` (2026-11-13: 35296 / 35305 / 35305 passed, 0 failed on host, linux_aarch64 and linux_x86_64), which include `app_transport_store_memory` and `app_transport_store_backing`; this is not a separate S2 gate run. The text below is the Apple Silicon record.

**Built.**

| Piece | Where |
| --- | --- |
| the `:storage` framing mode, `record`, `unrecord`, `format_id`, `format_of` | `compiler/stdlib/wireframe.silica` |
| the on-medium form: CRC-32C, block header, record envelope, `scan`, pending writes | `compiler/stdlib/storelog.silica` (new) |
| the `(:memory)` carrier with the whole §6.8.2 vocabulary | `compiler/stdlib/store_memory_carrier.silica` (new) |
| the `(:store)` row and the four store links | `compiler/stdlib/Carrier.silica`, `Link.silica`, `type_checker/type_checker_links.silica` |
| `(:store)` and `(:memory)` provided, with the spawn text | `emitter/apple_silicon_mac/transport_pack.silica` |
| normative text | specification §16.4.11 |
| trials | `trials/transport_addition/transport_storage_framing`, `transport_storelog`, `app_transport_store_memory/` (seven programs), `trials/error_enforcement_addition/store_*` (eight) |

**Settled while building (open question 3).** The block is 4096 bytes and the write unit 512 on every medium built so
far. The block header is 16 bytes: `first_seq` (8), `state` (4: 1 in use, 0 released), CRC-32C of those 12 bytes (4). The
record envelope is 16 bytes: `length` (4), `seq` (8), CRC-32C over length, seq and payload (4). All integers are
big-endian. The largest record is therefore 4064 bytes.

**How a block is read.** One rule serves recovery and replay: a record is good when its length is not zero, it lies
inside the block, its check holds and its `seq` is the expected one. When the bytes at a position are not a good record
and the position is not on a write-unit boundary, the reader looks once more at the next boundary, where the record
after a sync lies; when that is not a good record either, the block has no more records. No pad marker is needed on the
medium beyond the zeros a sync writes, and stale records of an earlier lap, a torn write and a flipped byte all end a
block the same way.

**Where the implementation differs from the text above.**

- **`Carrier@mtu(<name>)` answers the kind's row, 4064,** for every store: the name is resolved to the kind's atom, as for
  every other carrier, and every medium built so far has the 4096-byte block. A medium with another block size needs the
  link-aware answer §6.8.1 describes.
- **The format ids are `wireframe@format_id(tag)` and `wireframe@format_of(id)`,** not a `WireFormat@id` column:
  `WireFormat` is a trait of required functions with no table of its own.
- **`(:tx_failed, :empty)`** refuses a record of no bytes (a zero length cannot be told from unwritten space), and
  `:link_down` one sent before `:open`. `:no_credit` cannot happen on `(:memory)`: its buffer drains the moment it fills.
- **`:read_stop` with no replay in progress is ignored.** `(:synced, next)` answers a `:sync` only; a drain alone does
  not send it.
- **The write-behind buffer is 8 slots,** drained when it fills, 50 ms after its first record, and on `:sync`, `:read`,
  `:trim` and `:close`.

**Not exercised in S0** (they need a medium that survives; S1): recovery at open, a torn tail and a flipped byte through
a carrier, a restart that finds its log, `:mismatch`. The scan those rest on is tried without a carrier in
`transport_storelog`.

#### 6.8.10 Implementation status: phase S1 (2026-11-12, Apple Silicon)

*Update:* the `(:backing)` link is since ported to the linux_aarch64 and linux_x86_64 packs (source only; built and run in the next trial pass). Status 2026-11-18: the Linux packs were built and run in the full hosted trial runs of `6e3f85e229` (2026-11-13: 35296 / 35305 / 35305 passed, 0 failed on host, linux_aarch64 and linux_x86_64), which include `app_transport_store_memory` and `app_transport_store_backing`; this is not a separate S2 gate run. The text below is the Apple Silicon record.

**Built.**

| Piece | Where |
| --- | --- |
| the backing's Fifi wrappers: open under an exclusive lock, read, write a list of pending writes, full flush, close | `compiler/stdlib/net/silica_store.c`, `silica_store_wrapper.meta` (archive `libsilica_store.a`) |
| their bindings | `compiler/stdlib/dangerous_store.silica` (new) |
| the `(:backing)` carrier, a dangerous actor, with recovery at open | `compiler/stdlib/dangerous_store_backing_carrier.silica` (new) |
| reading a record through numbers, and counting a tail block | `compiler/stdlib/storelog.silica` (`env_len`, `env_seq`, `env_crc`, `env_check`, `tail_next`, `tail_at`) |
| `(:backing)` provided, with the spawn text | `emitter/apple_silicon_mac/transport_pack.silica` |
| trials | `trials/transport_addition/app_transport_store_backing/` (six programs, a second process run, `make_backings.py`) |

**What closes S1, and how each was tried.**

| Gate | Trial | Result |
| --- | --- | --- |
| a second program run reads the first one's log | the restart program run a second time, as a second process, on the backing the first run left | it reports `(:log, 0, 6, ...)` and replays the first run's records |
| a restarted carrier finds its log | `dangerous_store_backing_restart`: `:close`, then a new carrier on the same declaration | `(:log, 0, 5, ...)`, five records replayed, a sixth appended |
| a sync's padding is read across | the same trial: two syncs, the second pair of records at the next write unit | replayed in order |
| a torn tail | `dangerous_store_backing_torn`: three records and 20 bytes of a fourth | `(:log, 0, 3, ...)`; the next record is written past the torn bytes and replayed |
| a flipped byte | `dangerous_store_backing_flipped`: one payload byte of record 1 wrong | record 0, then `(:read_failed, :corrupt)`; the next block is still readable from 3 |
| stale records after the tail of a reused block | `dangerous_store_backing_stale`: records 10 and 11, then whole records 2 and 3 of the lap before | `(:log, 10, 12, ...)`; only 10 and 11 replayed |
| a backing of another size | `dangerous_store_backing_mismatch` | `(:link_down, :mismatch)` |
| a locked backing | `dangerous_store_backing_in_use`: a second carrier on the same declaration while the first is open | `(:link_down, :in_use)` |

The damaged backings are written by `make_backings.py`, in Python and independently of the Silica code, from the
on-medium form of §6.8.9; that the carrier reads them is a second check of that form.

**The taint rules decide the carrier's shape.** Bytes a foreign call reads are external-danger-touched (FFI wrapper
specification §7.4, §7.6): they may not enter the state of the actor that read them, and they may not be cast to that
actor either. Composite `recreate` is not built. So the backing carrier keeps no byte of the log:

- It takes **numbers** from what it reads, with `storelog`'s functions, inside the root block of its behaviour, and
  re-creates each number (`recreate`) before it relies on it: a block header gives a first sequence number; a record's
  envelope gives a length, a sequence number and a check; the check computed over the payload is compared with the
  stored one.
- A record's **payload** leaves the block one way only: as the foreign result `(:rx, payload)` cast to the owner, whose
  `decode` re-creates the value. This is decision 8 of §6.8.8 enforced by the compiler.
- A foreign call may be made only in the root block of a dangerous behaviour, and a block has no loop. A dispatch
  therefore makes a fixed run of calls, each only when wanted: the open; eight block headers; the tail block; one write
  of the pending bytes; the flush; a record's reads; the close. Longer work continues by a message the carrier sends
  itself: recovery reads eight headers to a dispatch (`:recover`), a replay one record (`:step`).
- A replay reads a record in two parts, its 16-byte envelope and then its payload, and makes the same two reads once
  more at the next write-unit boundary when the first position does not hold the record expected.

**Where the implementation differs from the text above.**

- **A medium failure does not end the carrier (now the documented behaviour, §6.2 and §6.8.2; to change with the upgrade
  note of §6.2).** A write, a flush or a read that fails answers `(:link_down, :medium)`
  and closes the backing; the carrier stays, not open, until its owner sends `:close`. An owner that sends a late message
  then finds an actor: until 2026-11-16 a cast to an ended actor ended its sender with `actor_not_found` (it now returns
  `false`, §6.2). Only `:close` ends the carrier.
- **A refused open leaves the carrier too:** `(:link_down, :in_use)`, `(:link_down, :mismatch)` or `(:link_down, :medium)`,
  and the owner may open again or close.
- **`(:tx_credit, n)` and `(:synced, next)` follow the write and the flush** they report, in the same dispatch.
- **A program that starts a `(:backing)` carrier is itself named `dangerous_`** (E4021: a module that uses a dangerous
  module carries the prefix), and its carrier reference is a `dangerous_actor_ref`.
- **The sidecar has one call beyond `pwrite` and the flush that is more than a plain read:** it reads the 16-byte headers
  of several blocks into one buffer. It interprets nothing.

**Not built, not tried.**

- **Only the tail block is checked at open.** A hole between two blocks (the header of a new block written, the last
  records of the block before it not) is found by a replay, as `:corrupt`, not by the open. A process that dies leaves no
  such hole (the writes of one drain are made in order); a power loss that reorders writes can.
- **`(:link_down, :medium)` has no trial:** there is no way yet to make a write or a flush fail on demand.
- **The lock across two processes** rests on the same `flock` the in-process trial exercises, and has no trial of its own.
- **Linux** (S2): the wrappers use `fdatasync` and `flock` there. The `(:store)` kind with `(:memory)` and `(:backing)` is implemented in the linux_aarch64 and linux_x86_64 packs; the Linux compiler build and trial runs are pending, so nothing is verified on Linux yet. Status 2026-11-18: superseded; the full hosted trial runs of `6e3f85e229` (2026-11-13) were green on linux_aarch64 and linux_x86_64 (35305 passed each, 0 failed) with both store trials in `SUB_TRIALS` and Linux goldens present, so the store kinds are verified on Linux by that run, not by a separate S2 gate run.

---

## 7. Toward the BEAM distribution protocol

The distribution protocol is a later design (`beam_distribution_protocol_design.md`), built entirely above this
one: a `Distribution` protocol actor over a `(:tcp)` carrier with the `(:etf)` format. This design provides, and
the distribution design must not need more than:

| Distribution needs | Provided here |
| --- | --- |
| terms with and without the 131 prefix (after a distribution header, terms are bare) | `wireformat@begin_term` is a separate method, so the walk can be invoked without it; the distribution layer parses the header (`131 68`, `131 69/70` fragments) itself |
| 4-byte length framing on the channel | §5, the `:stream` framing |
| PIDs with node name and creation | §4.6 actor-reference form; the distribution layer supplies the name and creation and owns the mapping of foreign PIDs |
| atoms by name, including atom cache references | §9.2's name table; the atom cache (`ATOM_CACHE_REF`) is a per-connection table the distribution layer keeps and resolves before handing the term to `decode`, or declines in the handshake flags |
| control messages (`LINK`, `SEND`, `EXIT`, `UNLINK`, `REG_SEND`, `MONITOR_P`, `DEMONITOR_P`, `MONITOR_P_EXIT`, `SEND_SENDER`, `PAYLOAD_EXIT`, `ALIAS_SEND`, ...) as tagged tuples | ordinary tagged-tuple `Transportable` types declared in the distribution module |
| `REG_SEND` to a registered name | the atom-keyed registry (`cast_registered`, ROADMAP chunk 10) |
| the handshake (versions 5 and 6, capability flags, MD5 challenge over the cookie), EPMD (`ALIVE2_REQ`, `PORT_PLEASE2_REQ` on port 4369), tick heartbeats | pure Silica in the distribution module; MD5 is a small pure function; the random challenge needs an entropy source (an open point for that design) |
| remote actor references | a decision that design must make: a `remote_actor_ref` type, or a mapping of foreign PIDs onto local proxy actors. This design rejects foreign PIDs (`:foreign_actor`) until then |

---

## 8. Expansion to other protocols

A new wire protocol is an addition to the language. It consists of: a numbered subsection of specification
§16.4 giving its tag and its mapping table in the form of §4.7; one built-in `WireFormat` implementation in the
compiler's tree; its byte goldens and round-trip and rejection trials; and a roadmap chunk that closes when those
are green on every path. The abstract forms of §4.6 were chosen so that the common protocols map without a
change to the derivation, which is what keeps each such addition small:

| Format | Tag | Record layout | Fit | Notes |
| --- | --- | --- | --- | --- |
| CBOR (RFC 8949) | `(:cbor)` | `:keyed`, text-string keys | direct | definite lengths only at first (indefinite is `:unsupported`); tags 2/3 for 64-bit values outside the int range; `unit` as `null`, slot-empty as `null`; atoms as text strings |
| MessagePack | `(:msgpack)` | `:keyed`, string keys | direct | `bin` for byte strings, `str` for `utf8: true` strings; atoms as `str` |
| JSON (RFC 8259) | `(:json)` | `:keyed`, string keys | direct, with losses | text; byte strings as base64 text; integers above 2^53 lose precision in most readers, so encoding one fails the calling actor with `(:explicit, :json_precision)`; tuples as arrays; atoms as strings; `unit` as `null` |
| Protocol Buffers | `(:protobuf)` | `:numbered` | needs one addition | fields are numbered, not named: the `encode` and `decode` calls gain an optional `fields: [...]` entry in the limits record assigning numbers, and `record_layout` gains `:numbered`, under which the walk passes the number instead of the name. Tuples encode as nested messages with fields 1..n. Decision 7 in §12 |
| Silica shape | `(:silica_shape)` | `:positional` | direct | the fastest Silica-to-Silica form: no keys, no tags for scalars, a 64-bit structural hash of the type string as the term prefix so that a mismatched type is `:bad_version` rather than garbage. The shape word of §3.7 is **not** used: it is numbered per build |
| ASN.1 DER, Cap'n Proto, FlatBuffers | | | not planned | schema-driven formats with their own type languages; adding one would mean a translator in the language, not a `WireFormat` |

A protocol that is not a serialization of Silica values (a text line protocol, HTTP, MQTT's fixed headers) is
outside `WireFormat`: a program builds its strings and casts them to a carrier, and its payloads can be `(:etf)`
or `(:cbor)` frames. Whether such a protocol later becomes a language carrier or protocol of its own (an `(:mqtt)`
carrier over `(:tcp)`, say) is a roadmap decision taken protocol by protocol, under the same rule: in the
language, or not at all.

The test of the expansion requirement is concrete: the second protocol in the tree (`(:silica_shape)`, §10 phase 6) must be
added without a change to the derivation or to any trial program's `encode` and `decode` calls.
Its whole cost must be its specification subsection, its implementation module and its trials.

---

## 9. Compiler work

### 9.1 Language rule: tag-keyed traits

`DeviceDescription` already breaks the rule that `impl fn` appears only in the trait's own file (specification
§3.4.9, device specification §4.9 rule 1), and the board pack already closes a set of tags against program
descriptions (§4.9 rule 5, E2239). This design names both as one rule and applies it to three built-in traits:

> A **tag-keyed trait** is a built-in trait whose required methods take a one-atom tagged tuple type `(:tag)` as
> their first parameter, with one implementation per tag per program (a second is a compile-time error). A
> tag-keyed trait is **open** when a program may implement it for tags the language does not provide, and
> **closed** when every tag and implementation is the language's and a program `impl fn` for it is a compile-time
> error. `DeviceDescription` (device specification §4.9) is open for programmer-described devices and closed for
> board-pack devices; `WireFormat` and `Carrier` are closed: their implementations live in the compiler's shared
> tree and, for hardware carriers, in the port's board tree, and are maintained with the compiler.

The "data only" clause of the device description stays with that trait and with `Carrier`; `WireFormat`
implementations are ordinary code, because an encoder is code. The implementations being closed is what makes
transport part of the language rather than of a program: a format or carrier exists when the specification
defines it and the compiler ships it, and not otherwise. This goes into specification §3.4.9 as one paragraph,
replacing the `DeviceDescription`-specific sentence.

### 9.2 Builtins this design adds

All in the shared front end and the runtime of every port; none change an emitter's model.

| Builtin | Why |
| --- | --- |
| `byte_at(s: string, i: int64) -> int64` | a string has no byte accessor today (the UART worker spells characters through a `case` table). Every decoder needs it. Bounds-checked; out of range is a run-time failure. Inside the built-in wire modules only, the result is the integer type the context expects (`b: uint8 <- byte_at(s, i)`; for `int8` the two's complement value); in user code it is `int64` |
| `join_bytes(parts: List[string, S]) -> string` | one-allocation concatenation for the fragment lists of §4.4 and §5 |
| `bytes_of(parts: List[int64, S]) -> string` | building a short fragment from computed bytes (a tag byte and a big-endian length). Inside the built-in wire modules only, a list of any integer type, the low byte of each element; decision 8 in §12 |
| `float64_bits(f: float64) -> int64`, `float64_of_bits(b: int64) -> float64` | IEEE bytes on the wire, for a `float64` only |
| `char_code(c: char) -> int64`, `char_of_code(n: int64) -> char` | a `char` crosses as its Unicode scalar value; the decoder range-checks the integer before `char_of_code` |
| `atom_name(a: atom) -> string` | encode atoms by name. The runtime already keeps the names for printing; this exposes the table |
| `atom_of_name(s: string) -> (:ok, atom) \| :none` | decode atoms by name. The compiler emits a sorted name table with binary search only for programs that decode into an atom-typed position, so programs that never do pay nothing |

Byte order: ETF, CBOR and the native format are big-endian, every port is little-endian, and the bindings assemble
bytes explicitly. No byte-swap builtin is added.

### 9.3 Compile-time checks (numbers provisional, assigned by the diagnostics table at implementation)

| Code | Check |
| --- | --- |
| E2401 NotTransportable | a component of the `T` at an `encode` or `decode` call cannot cross (§4.2); names the path |
| E2402 DecodeLimitRequired | `T` at a `decode` (or `recreate`) call is variable-sized and the call gives no `max_bytes`, or the limits argument is not a record literal of literals; also a recursive `T` without its region argument, or a region argument for a type without slots |
| E2403 DecodeTargetUnresolved | `decode`'s result type cannot be resolved from context |
| E2404 SumVariantsIndistinguishable | two variants of a sum in `T` share wire kind and tag or arity |
| E2405 TagKeyedDuplicate / E2408 TagKeyedUnknown | two implementations for one format or carrier tag; a format or carrier tag with no implementation visible from the calling module |
| E2406 DecodeOnTaintedOutsideHandler | `decode` on external-danger-touched bytes outside an FFI result-cast handler or `external_danger` sequence |
| E2407 FrameExceedsMtu | `encode` of a type whose fixed size exceeds a literal carrier's `mtu` on an `:unreliable` carrier |
| E2409 ClosedTraitImplemented | a program `impl fn` for `WireFormat` or `Carrier`, whatever the tag; the counterpart of E2239 for board-pack devices |
| E2410 NotProvidedOnTarget | a carrier or protocol tag the target's transport pack does not list; raised by the target's emitter, as the device-prim rejection of device specification §10 is, wherever the tag appears, including in a function nothing calls |
| W2401 | every `decode` call is reported as an advisory warning, as every `recreate` call is (§7.7 auditability), because each is a point where foreign bytes become values |
| E2411 MarkerTraitDeclared | a leftover `impl Transportable` or `impl Recreatable` declaration; the message gives the call form |

### 9.4 Where the work lands

| Area | Work |
| --- | --- |
| lexer, parser | nothing: `encode` and `decode` are builtin calls, and the limits are an ordinary record literal argument |
| trait checker (`trait_checker_core.silica`, `type_checker/traits/`) | the tag-keyed rule of §9.1 with its open and closed cases; `WireFormat` and `Carrier` as closed built-in traits beside `DeviceDescription`; E2409 |
| type checker | `encode` / `decode` as context-typed builtins (`type_checker_builtin_signatures.silica`, the `Collectable` resolution path in `type_checker_lists.silica` as the model); E2401 to E2408 |
| SIR generator | the derivation of §4.4 and §4.5 as ordinary SIR, driven by the type descriptor of `terms/term_message_copy.silica`; shared with the `recreate` derivation of chunk 13 and the `copy_to` of chunk 15 when they are built, so that one walker serves all three |
| emitters | no code-generation change: the derived code is ordinary functions. Each emitter reads its target's transport pack and rejects tags the pack does not list (E2410), the same shape as its device-prim rejection. The runtime of each port gains the six builtins of §9.2 (small; `byte_at` and `join_bytes` are a few instructions each) |
| per-target transport packs (`emitter/<TARGET>/transport_pack.silica`) | one per target, flat tables (§6.0); the port notes record what each build provides; the porting checklists gain a "transport pack" item |
| built-in modules (`compiler/stdlib/`, the language's modules shipped with the compiler, as `Supervisor.silica` and `DeviceDescription.silica` are today) | `WireFormat.silica`, `Carrier.silica`, `WireFrame.silica`, `wire_etf.silica` (the ETF protocol, pure Silica), `actormessage.silica` entries for the §6.2 vocabulary. Each later protocol is one more `wire_<tag>.silica` here |
| hosted carriers (the compiler's shared tree) | `(:tcp)` and `(:udp)` connection and endpoint actors over the chunk 9 wrappers; `(:ble_gatt)` over a CoreBluetooth wrapper on macOS and a BlueZ wrapper on Linux, each a `dangerous_` module with its sidecar and exposure source (FFI wrapper specification §13, §14), maintained with the compiler |
| board carriers (the port's board tree, beside the board pack) | the `(:uart1)` worker (plan item N) with the carrier contract; the contract retrofitted onto the existing UART0 and USB-Serial-JTAG workers; `(:i2c0)` and `(:sd_blocks)` as plan items G and I are done; `board_values.silica` (§6.6) |

---

## 10. Order of work and what closes each phase

Apple Silicon first, Linux in lock-step, the board when its path gets there (ROADMAP rule). Each phase ends green
on every suite with goldens refreshed under the usual rule, and a hosted phase ends in a fixed point.

| Phase | Delivers | Closes when |
| --- | --- | --- |
| 0 | the builtins of §9.2; the tag-keyed rule of §9.1; the `WireFormat` and `Carrier` trait files; an empty transport pack per target and the E2410 rejection in each emitter | trials for each builtin (byte access, join, float bits, atom names both ways); error trials for E2405, E2408 and E2410 (a tag absent from the target's pack) |
| 1 | the derivation for every type of §4.2 with the `(:etf)` binding, scalars and containers, on Apple Silicon; the ETF byte goldens generated with `erl` | `transport_addition` suite: every row of §4.2 round-trips (`decode(encode(x)) == x`); every rejection atom of §4.3 has an error trial; the `term_to_binary` goldens match byte for byte; E2401 to E2404 and E2406 trials |
| 2 | `WireFrame`; the carrier contract; `(:tcp)`, `(:udp)` and `(:serial)` carriers over chunk 9 (its prerequisite); the hosted BEAM demo: a Silica program connects to a BEAM node's `gen_tcp` listener with `{packet, 4}` and exchanges terms | loopback trials Silica-to-Silica; a scripted `erl` peer trial run outside `make integrate` |
| 3 | Linux AArch64 and x86-64 lock-step | the same suite green on both; fixed points |
| 4 | the board: `(:uart1)` carrier worker, the contract on the existing console workers, `board_values.silica`; the ETF-over-UART demo: accelerometer and button readings arrive in an Erlang shell through a port program on the host | board suite trials for the worker; the demo recorded in `board/README.md` as the other apps are |
| 5 | `(:ble_gatt)` on macOS through Fifi and on the board through the chip's own radio (§6.5), by [transport_ble_plan.md](transport_ble_plan.md); Linux deferred (its stage 11) | a Silica peripheral on one machine and a Silica central on another exchange segmented frames; the board's readings reach a phone or laptop over BLE. Met on 2026-11-14 between the Mac, the board and a phone, in both roles |
| 6 | `(:silica_shape)` as the second protocol (decided 2026-11-12, ahead of CBOR): its §16.4 subsection, `wire_silica_shape.silica`, goldens; the first `:positional` record layout | added without a change to the derivation or the trait; the `transport_addition` suite runs its round-trip rows under both tags from one source |
| 7 | `(:cbor)` as the third protocol: its §16.4 subsection, `wire_cbor.silica`, goldens | added without a change to the derivation or the trait; the round-trip rows run under all three tags from one source |
| S0 to S3 | storage carriers (§6.8): the `(:store)` kind, the vocabulary and record envelope on `(:memory)`, the hosted `(:backing)` sidecar, Linux lock-step, then the board medium | the trials of §6.8.7 pass; see §6.8.7 for each phase's gate |
| later | `(:msgpack)`, `(:json)`, `(:protobuf)` after decision 7; the distribution protocol design (§7); `(:usb_cdc)` in the device role when plan item L lands and in the host role when its host-side enumeration does; `(:sd_blocks)` and `(:i2c0)` carriers when plan items I and G land; `(:unix_dgram)` if IPC_OS is built | each with its own trials; `(:usb_cdc)` device role proven by the Mac's `(:serial)` carrier against `/dev/cu.usbmodem*`, host role by two boards back to back |

**Proposed ROADMAP row** (for Lee to place; chunk numbers are identifiers, not an order):

> | 16 | **Transport serialization.** The compiler-derived `encode` and `decode` with call-site limits,
> the `WireFormat` trait with the ETF binding, the `Carrier` trait and actor contract with framing, hosted
> TCP/UDP/BLE carriers through Fifi and the board's UART1 carrier worker; `(:silica_shape)` as the second protocol. All of
> it language, specified in §16.4 and shipped with the compiler.
> **Prerequisites:** chunk 9 (sockets) for the hosted carriers; chunk 13 shares the derivation.
> | [transport_serialization_design.md](compiler/design_documents/transport_serialization_design.md) | Every
> type round-trips through ETF against `term_to_binary` goldens; every rejection atom has a trial; a Silica
> program exchanges terms with a BEAM node over TCP; the board's readings reach an Erlang shell over UART1; a
> second protocol lands as a specification subsection and one module, with no change to the derivation. |

---

## 11. Specification changes

| Section | Change |
| --- | --- |
| §3.4.9 | the tag-keyed trait paragraph of §9.1, replacing the `DeviceDescription`-only sentence |
| §4.1.6 | `byte_at` beside `length_bytes` as a user-available byte operation; §5.3 and §22.7 list the new string builtins |
| §4.1.7 | `atom_name` and `atom_of_name`; the sentence "No atom is created at run time" stands: `atom_of_name` only finds existing ones |
| §15.1.4 | already names the two 32-bit halves for the wire; add that `actor_ref` encodes as (node, creation, child number, position) and decodes only for this node |
| new §16.4 "Wire transport" | normative: the `encode` and `decode` signatures with the limits argument, the rejection atoms, where `decode` may be called, the abstract wire forms of §4.6, the `Carrier` trait and actor contract of §6, and the framing of §5. One numbered subsection per wire protocol, §16.4.1 being ETF with the table of §4.7; each later protocol adds the next subsection. One subsection on the transport pack (§6.0): the full vocabulary of carrier and protocol tags, the rule that a target provides a subset chosen per board or hosted environment, and E2410 |
| [porting_for_os_free_targets.md](porting_for_os_free_targets.md) §10 and the hosted porting checklists | the transport pack as part of the board-pack contract and of a hosted port |
| §20.4 | sockets stay outside the language, reached through Fifi, as written. Add: "Transport is part of the language: the preparation of values for a link, the wire protocols and the carrier contract are defined in §16.4 and shipped with the compiler. A new wire protocol is an addition to this specification, not a library." |
| §1.2 design principles | one line: transport and its protocols are language, as actors and regions are |
| §22 | the builtins of §9.2 |
| FFI wrapper specification §7.7 | `decode` and `recreate` are one mechanism (§4.1): no marker trait, limits as a call argument, one derivation, the same rejection atoms and call-site rule; `decode` is listed as the second validator |
| device specification §5.2 | client messages to a carrier worker follow the §6.2 contract |
| §16.4 (storage subsection, when built) | the `(:store)` kind, its links and retention parameters, the vocabulary of §6.8.2, the loss window of §6.8.5, the `:region` addressing value and the format ids (`WireFormat@id`, §6.8.3) as normative text |

---

## 12. Decisions proposed for Lee, and open questions

**Decided (Lee, 2026-11-05): transport is part of the language, not a library.** New protocols are added to the
language, in the compiler and the specification, never as program-level implementations. §1, §8, §9.1 and §11
carry this decision; `WireFormat` and `Carrier` are closed traits because of it.

**Decided (Lee, 2026-11-05): no marker traits.** `Transportable` and `Recreatable` are dropped; `encode`,
`decode` and the future `recreate` are derived calls whose limits are an argument (§4.1), and §4.1 here and
§7.7 of the FFI wrapper specification are kept as one mechanism.

**Decided (Lee, 2026-11-05): the hosted carriers come before the Linux lock-step.** Phase 2 of §10 is
`WireFrame`, the carrier contract and the TCP, UDP and serial carriers with the BEAM demo; phase 3 is the Linux
AArch64 and x86-64 lock-step. Nothing in the carriers needs Linux, and the demo is wanted sooner; the Linux
catch-up then covers the prims and the carriers together.

**Decided (Lee, 2026-11-05): the transport set is per target.** Support for each transport type need not be in
every compiler version; what a build includes is decided by its board or hosted environment and recorded in its
transport pack (§6.0), with E2410 for anything else. The tables of §6.3 and §6.4 are menus, not promises.

**Decided (Lee, 2026-11-11): storage is a carrier kind, built inside transport (§6.8).** The data held in memory is the
write-behind buffer, the analog of a TCP send buffer; there are two acknowledgement levels (`:tx_credit` and
`:synced`); cursor reads and replay are in the first version; retention is `:ring`, `:stop` or `:trim`; the unsynced tail
is lost on power loss; logging of large volumes is a requirement.

1. **Frames are `string`s on every target (proposed).** The alternative, owned `buf` regions moved between actors
   on the board (board plan §4.6 "buffers move, never copy"), saves a copy per hop on the board but is barred from
   messages by specification §12.1.6 as written and does not cross Fifi. Proposed: strings now; an owned-buffer
   frame variant for the board when chunk 13 and chunk 15 have settled what a moved buffer in a message means.
2. **Records encode as ETF maps, not tagged tuples (proposed, §4.7).** A program that must match an Erlang record
   declares a tagged tuple.
3. **`unit` is the empty tuple `{}` (proposed, §4.7).**
4. **Narrowing floats round, never reject (proposed, §4.2).** Rejecting would make a float32 field unable to
   receive most doubles, which is useless; range overflow becomes infinity under IEEE and is accepted.
5. **Unknown atoms are rejected, not created (required by §4.1.7).** A program that must accept open-ended atom
   vocabularies declares the field `string` and converts explicitly. This is the one visible difference from
   `binary_to_term`, which creates atoms (and is why Erlang offers `safe`).
6. **SIMD vectors are not transportable at first.** The fixed-width NEON types could encode as tuples of their
   elements; the scalable SVE types have no wire-stable width. Deferred.
7. **Protocol Buffers need field numbers.** Add `fields: [...]` to the limits record of the call and `:numbered` to
   `record_layout` when `(:protobuf)` is taken up (§8), not before.
8. **The spelling of a computed-bytes fragment builtin (§9.2).** `bytes_of(List[uint8, S])` is simplest and
   costs a list per fragment; a fixed-arity `byte_string(n, b0, b1, ...)` form is cheaper for the common one-to-nine-byte
   fragments. The ETF binding needs one of them before phase 1.
9. **Error-code numbers** (§9.3) are provisional until the diagnostics table assigns them.
10. **Open: the node name and creation of a standalone program** (`nonode@nohost`, 0 proposed), and where a
    program that is also a distribution node sets them (the distribution design). The ETF binding uses the
    proposed pair since 2026-11-05: an `actor_ref` encodes as `NEW_PID_EXT` with that node and creation, and a
    frame naming any other node or creation decodes to `:foreign_actor`.
11. **Open: whether `encode` may be called on external-danger-touched data.** Proposed no: a tainted value is
    re-created first, then encoded, so taint never reaches the wire unexamined.
12. **Open: the maximum `max_bytes` on the board.** A frame and its decoded value both live in the roughly 170 KB
    heap ([actor_memory_budget_plan.md](actor_memory_budget_plan.md)); a per-target ceiling checked at the
    declaration (as the board checks stack budgets) would turn a run-time heap exhaustion into a compile-time
    error.

---

## 13. Worked example: readings to a BEAM node, commands back

A hosted Silica program streams accelerometer readings to an Erlang shell over TCP as ETF, and accepts LED
commands from it. The same owner actor runs on the board over UART1 with a two-line change (§13.5).

**Security.** The `(:tcp)` carrier is plain TCP. It provides no authentication, no encryption and no peer identity: anyone who can reach a listening port can connect and send frames, and anyone on the path can read and change the bytes. Secure interchange is being built on top of this carrier in Project BEES (https://github.com/Silica-Language-and-Compiler/project-bees): SEMP/TRUST over mutual TLS 1.3 (ALPN `trust/1`, a certificate whitelist; the TLS engine is selected: OpenSSL on macOS and Linux, Mbed TLS on the NUCLEO-L476RG and the ESP32-S3) and an Erlang-compatible BEAM mode with cookie authentication. As of 2026-11-10 BEES's TLS and TRUST code is not built yet and its cookie handshake is in progress; both build on this carrier's non-loopback support. Today BEES's BEAM-mode wire runs between BEES nodes on loopback only, without the cookie digest (test-only, unauthenticated).

### 13.1 The shared vocabulary

```silica
// The values both ends agree on, spelled at each encode and decode call. Both are fixed-size, so
// no decode needs limits:
//   (:accel, { x: int16, y: int16, z: int16, at_ms: uint64 })
//   (:led, { which: :single | :red | :green | :blue, on: boolean })
```

### 13.2 The owner actor

The root module carries the `dangerous_` prefix because the program depends on the TCP carrier, which is a
Fifi wrapper (FFI wrapper specification §3.1). Nothing else about it is dangerous: the owner is an ordinary
actor and never touches the socket.

```silica
// dangerous_telemetry.silica
use carrier;        // the Carrier trait and its (:tcp) implementation
use wireframe;      // length-prefix framing for :stream carriers
use wire_etf;       // the (:etf) WireFormat implementation
use tcp_carrier;    // the (:tcp) connection actor (a dangerous_ module behind it)

export owner/2;

// State: the carrier actor, the send credits it has granted, and the framing reassembly state.
// Messages: the carrier contract of §6.2, plus (:sample, ...) from whoever produces readings.
fn owner(msg: (:link_up, string) | (:tx_credit, int64) | (:rx, string) | (:link_down, atom)
            | (:sample, int16, int16, int16, uint64),
         state: { link: dangerous_actor_ref, credits: int64,
                  rx: { expected: uint64, parts: List[string, normal] } })
    -> { link: dangerous_actor_ref, credits: int64,
         rx: { expected: uint64, parts: List[string, normal] } } {
    case msg of {
        (:link_up, _info: string) -> state;
        (:tx_credit, n: int64) -> { link: state.link, credits: state.credits + n, rx: state.rx };
        (:sample, x: int16, y: int16, z: int16, at: uint64) if state.credits > 0 -> send_reading(state, x, y, z, at);
        (:sample, _x: int16, _y: int16, _z: int16, _at: uint64) -> state;   // no credit: the reading is dropped
        (:rx, segment: string) -> receive_segment(state, segment);
        (:link_down, reason: atom) -> fail_self((:explicit, reason))
    }
}
```

**Sending.** `encode` builds the frame; `wireframe@frame` puts the 4-byte length in front because `(:tcp)` is a
`:stream` carrier with `mtu` 0, so there is exactly one segment; the cast moves it to the carrier.

```silica
fn send_reading(state: { link: dangerous_actor_ref, credits: int64,
                         rx: { expected: uint64, parts: List[string, normal] } },
                x: int16, y: int16, z: int16, at: uint64)
    -> { link: dangerous_actor_ref, credits: int64,
         rx: { expected: uint64, parts: List[string, normal] } } {
    sequence proc[mem(normal), concurrency, transport]
        frame: string <- encode((:etf), (:accel, { x: x, y: y, z: z, at_ms: at }));
        segments: List[string, normal] <- wireframe@frame(frame, Carrier@mtu((:tcp)), Carrier@boundaries((:tcp)));
        cast_dangerous(state.link, (:tx, head(segments), self()));
    produces
        pure { link: state.link, credits: state.credits - 1, rx: state.rx }
    end
}
```

**Receiving.** The carrier's bytes come from Fifi, so this handler is the FFI result-cast handler in which `decode`
is permitted (§4.5); its `(:ok, ...)` result is pure and may go anywhere. The binding annotation on `decoded` is
what tells the compiler which type to build.

```silica
fn receive_segment(state: { link: dangerous_actor_ref, credits: int64,
                            rx: { expected: uint64, parts: List[string, normal] } },
                   segment: string)
    -> { link: dangerous_actor_ref, credits: int64,
         rx: { expected: uint64, parts: List[string, normal] } } {
    sequence proc[mem(normal), concurrency]
        unframed: (:more, { expected: uint64, parts: List[string, normal] })
                | (:frame, string, { expected: uint64, parts: List[string, normal] })
                | (:rejected, atom, { expected: uint64, parts: List[string, normal] })
            <- wireframe@unframe(state.rx, segment, 4096);
        next: { link: dangerous_actor_ref, credits: int64,
                rx: { expected: uint64, parts: List[string, normal] } } <- case unframed of {
            (:more, rx2: { expected: uint64, parts: List[string, normal] }) ->
                { link: state.link, credits: state.credits, rx: rx2 };
            (:frame, frame: string, rx2: { expected: uint64, parts: List[string, normal] }) ->
                apply_command(frame, { link: state.link, credits: state.credits, rx: rx2 });
            (:rejected, reason: atom, _rx3: { expected: uint64, parts: List[string, normal] }) -> fail_self((:explicit, reason))
        };
        cast_dangerous(state.link, (:credit, 1));     // one segment consumed, one more welcome
    produces
        pure next
    end
}

fn apply_command(frame: string,
                 state: { link: dangerous_actor_ref, credits: int64,
                          rx: { expected: uint64, parts: List[string, normal] } })
    -> { link: dangerous_actor_ref, credits: int64,
         rx: { expected: uint64, parts: List[string, normal] } } {
    sequence proc[mem(normal), concurrency, transport]
        decoded: (:ok, (:led, { which: :single | :red | :green | :blue, on: boolean })) | (:rejected, atom)
            <- decode((:etf), frame);
        case decoded of {
            (:ok, (:led, cmd: { which: :single | :red | :green | :blue, on: boolean })) ->
                cast_registered(:led_driver, (:led, cmd));      // on the board, a cast_device_registered
            (:rejected, reason: atom) ->
                print_atom(reason)       // :bad_variant for {led, #{which => purple}}, :unknown_atom, ...
        };
    produces
        pure state
    end
}
```

### 13.3 Starting it

```silica
fn main() -> int64 {
    sequence proc[mem(normal), concurrency]
        sup: supervisor_ref <- spawn_registered_supervisor(:root, ...);
        me: actor_ref <- spawn({ link: link, credits: 0, rx: wireframe@fresh(Carrier@boundaries((:tcp)), Carrier@delivery((:tcp))) }, owner,
                               stack_policy(0, :keep_last_message), 0);
        link: dangerous_actor_ref <- tcp_carrier@start(me, "127.0.0.1:4040");   // casts (:open, me, address) for us
        cast(me, (:sample, 1, -2, 512, 1000) impl ActorMessage {});
        wait_for_exit();
    produces
        pure 0
    end
}
```

(The owner needs the link and the link needs the owner; the real program hands the link to the owner in an
`(:open, ...)`-style first message, or starts both under the supervisor. The sketch above elides that.)

### 13.4 The Erlang end, and the bytes

```erlang
{ok, L} = gen_tcp:listen(4040, [binary, {packet, 4}, {active, false}, {reuseaddr, true}]),
{ok, S} = gen_tcp:accept(L),
{ok, Bin} = gen_tcp:recv(S, 0),
{accel, #{x := X, y := Y, z := Z, at_ms := T}} = binary_to_term(Bin),
ok = gen_tcp:send(S, term_to_binary({led, #{which => red, on => true}})).
```

`{packet, 4}` is the §5 length prefix, so the Erlang side never sees framing. The frame for
`(:accel, { x: 1, y: -2, z: 512, at_ms: 1000 })` is 48 bytes, and `term_to_binary({accel, #{...}})` produces the
same 48 (Erlang orders a small map's keys in term order, which for atoms is by name, the order §4.4 encodes):

```
83                         version
68 02                      SMALL_TUPLE_EXT arity 2
77 05 61 63 63 65 6C       SMALL_ATOM_UTF8_EXT "accel"
74 00 00 00 04             MAP_EXT, 4 pairs, keys in name order
77 05 61 74 5F 6D 73       "at_ms"
62 00 00 03 E8             INTEGER_EXT 1000
77 01 78                   "x"
61 01                      SMALL_INTEGER_EXT 1
77 01 79                   "y"
62 FF FF FF FE             INTEGER_EXT -2
77 01 7A                   "z"
62 00 00 02 00             INTEGER_EXT 512
```

On the wire it is preceded by `00 00 00 30`. The reply `{led, #{which => red, on => true}}` decodes into
`(:led, { which: :red, on: true })`; `#{which => purple, on => true}` is `(:rejected, :bad_variant)` because
`purple` is not one of the four literals, and `#{which => red}` is `(:rejected, :missing_field)`.

### 13.5 The same owner on the board

Replace the carrier: `use uart1_carrier;` for `use tcp_carrier;`, `(:uart1)` for `(:tcp)` in the two
`Carrier@` calls, and `device_actor_ref` with `cast_device` for the link's type and casts. The module loses its
`dangerous_` prefix and gains the `device_` prefix, since the carrier is now a device worker and no Fifi is
involved. The frames are the same bytes, and on the host an Erlang port program reading the serial line with
`{packet, 4}` receives them unchanged. The readings themselves come from the I2C0 worker (plan item G) as
`(:sample, ...)` casts instead of from a test cast in `main`.

---

## 14. Implementation status (2026-11-05, Apple Silicon)

Phases 0 and 1 of §10 are in the tree and green on the Apple Silicon path; Linux lock-step (phase 3, after the hosted carriers of phase 2 by decision of 2026-11-05) is
not started, and the other three targets' transport packs provide no protocol, so they answer E2410.

**Status 2026-11-08 (all targets).** The §9.2 builtins and the derived `encode`/`decode` are now emitted on the
two Linux targets (`emitter/linux_*/terms/prims/prims_transport.silica`) and on both boards
(`emitter/ESP32-S3_raw` and `emitter/STM32-L476RG_raw`: `terms/prims/prims_transport.silica` for the scalar
builtins, `board/runtime/rt_transport.S` for the ones that touch a string or a list). Every target's transport
pack provides the `etf` format; the ESP32-S3 pack provides one carrier, `(:uart1)` (stage 1 of the Wi-Fi plan,
2026-11-09: a device worker, not a `dangerous_` actor, so a board program reaches it with `spawn_device` and
`cast_device`), the Nucleo none; the hosted carrier modules are `dangerous_` FFI actors the boards cannot build, and
the carrier loopback apps are not run on boards (a board runs one application at a time, and there is no TX-to-RX
jumper to rely on, per the links design). The ETF format
module is reached only by an explicit `use wire_etf;`; nothing adds it implicitly. Derived transport source is
numbered separately from the user's source: its case labels carry a per-declaration tag (`d<index>`) so a derived
label can never collide with a user label at the same byte offset (trial `transport_derived_case_label_collision`).
The trials `transport_addition` and the `transport_err_*` family run on the hosted targets; the boards skip them
until board carriers exist (`trials/targets/<board>.skip`). The carrier module's file is `Carrier.silica`
(`Carrier@mtu(...)`), spelled with a capital everywhere, because the case-sensitive Linux hosts cannot resolve the
lowercase spelling.

**The `transport` effect (2026-11-07, Lee).** `encode`, `decode`, `recreate` and the byte-string builtins
`byte_at`, `byte_slice`, `bytes_of`, `join_bytes` require the new built-in effect `transport` on the sequence
that calls them, beside an allocation effect of any `mem(...)` kind (`effect_checker_core@builtin_fn_effects`
answers `[mem(any), transport]`, where the internal `mem(any)` parameter is matched by
`effect_checker_capabilities@is_mem_subeffect` against every declared kind in both directions; a program cannot
write `mem(any)`). A missing `transport` is E3013 (`effect_checker_capabilities`), a missing allocation effect
stays E3002, an unneeded `transport` stays E3010; effects stay local. `wire_etf`, `wireframe` and the three
carriers declare it (their pure decoders reach the byte builtins through one-binding `transport` sequences,
`tag_at` / `slice` / `at`), and the derived encoders (`transport_derive`) declare it where they call
`join_bytes` and `byte_at`. The scalar built-ins of §9.2 (`atom_name`, `float64_bits`, ...) stay
pure; `recreate` keeps its allocation classification (none) and needs `transport` alone.

**Builtins (§9.2), all pure, Apple Silicon emission in `emitter/apple_silicon_mac/terms/prims/prims_transport.silica`:**
`byte_at`, `byte_slice`, `bytes_of` (a `List[int64, mem(normal)]` of byte values to a string),
`join_bytes`, `atom_name`, `atom_index_of_name` (-1 when the program has no such atom) and `atom_of_bits`
(these two replace the design's `atom_of_name`: a builtin answers a scalar, and the decoder turns the
index into the atom), `float64_bits` / `float64_of_bits`, `float32_bits` / `float32_of_bits`,
`char_code` / `char_of_code`. The float width builtins (`float32_to_float64`, `float64_to_float32`, `float16_to_float32`,
`float32_to_float16`) and the integer width builtins (`to_int8` ... `to_uint64`) were removed on 2026-12-15: Silica has no
data type conversions, and a call to one is E2007. The wire module has an encoder and a decoder per integer width
(`enc_int8` ... `enc_uint32`, `dec_int8` ... `dec_uint32`, beside the 64-bit pair and `float64`), each working in its
own type. In user code the byte builtins answer `int64` and `bytes_of` takes a `List[int64]`; only the built-in wire
modules (`compiler/stdlib/wire_*`) have the typed forms, `b: uint8 <- byte_at(s, i)` and `bytes_of` over a list of any
integer type. The atom helpers read the runtime unit's
program-wide atom table, since a per-module table misses the atoms of units compiled later. Trial:
`trials/transport_addition/transport_builtins`.

**Declarations (§4.1):** none, since the decision of 2026-11-05. `type_checker_transport.silica` now only
rejects a leftover `impl Transportable` or `impl Recreatable` (E2411). The checks on the type (E2401, E2404)
and on the limits (E2402) happen at each call (`type_checker_expressions_wire.silica`); the limits travel to
the derivation in the call's marker as the text `max_bytes,max_depth,max_length,utf8`, and one decode family
is derived per (format, type, limits), named `__tr_decode_<fmt>_<type id>_l<limits>`. Defaults 1 MiB / 64 /
`max_bytes`.

**Calls (§4.3):** `encode(F, x)` and `decode(F, frame)` (`type_checker/expressions/type_checker_expressions_wire.silica`),
E2403, E2408. F is the literal `(:etf)`; it is never a run-time value (a one-atom tagged tuple is
not a usable value in the compilers today). `(:etf)` is an implicit `use wire_etf;` added by the parser,
so the build order and the link see the dependency; a configuration must list
`compiler/stdlib/wire_etf.silica` (the trial makefiles link it beside `Supervisor.silica`).

**Derivation (§4.4, §4.5):** pass 1 lowers each call to `__tr_encode_<fmt>_<id>` / `__tr_decode_<fmt>_<id>`
with a `tr_type_marker` prim naming the (format, type); `transport_pipeline.silica` then generates the
family's source (`sir_generator/transport_derive.silica`), parses it, appends it to the unit and compiles
the unit again. The source is kept beside the unit as `<unit>.derived`. Record fields decode in any key
order through one slot parameter per field; an Erlang list of small integers (STRING_EXT) decodes into an
integer list. Since 2026-11-05 the derivation also covers `char` (its scalar value as an integer; surrogates and
values above U+10FFFF are `:out_of_range`), `actor_ref` (`NEW_PID_EXT` with node `nonode@nohost` and
creation 0 through the pure `actor_ref_bits` / `actor_ref_of_word`; any other node or creation is
`:foreign_actor`), one record variant of a sum (the map among the atoms and tuples; the compiler was taught
on the same day to let a variable of variant type flow into a binding of any inline sum, not only when the
record is the first variant), and recursive slots (`ref?(L, S, rec)` inside a tuple: the atom `none` or the
nested tuple on the wire; `decode` takes the caller's region as its fourth argument and rebuilds each
present slot with `alloc_rec`; one family per (format, type, limits) carries the region through every
decoder it derives). Not derived, because the language has no such value: a list or scalar variant of a
sum (a binding cannot be annotated with one, E1040 at the parser) and a record with no fields (there is no
empty record literal); both are E2401 naming the component. Trials: `transport_etf_scalars`,
`transport_etf_list_sum` (`show_mixed`), `transport_etf_recursive`, and the rejections of
`transport_etf_rejections`.

**Specification text (§11):** landed 2026-11-05 in silica-specification.md: §1.2 (one principle line), §4.1.6
(byte access), §4.1.7 (names at run time), §15.1.4 (the reference on the wire), the new §16.4 "Wire
Transport" (§16.4.1 to §16.4.6 and §16.4.10: the calls and limits, the transportable types, the rejection atoms, the
call-site rule and W2401, the closed protocol set and E2410, the ETF binding, the diagnostics), §20.4 (one
paragraph) and §22.19 (the builtins). The carrier contract and framing (§5, §6) enter the specification
with phase 2.

**Phase 2, complete (2026-11-05), Apple Silicon** (closed by the §10 rule: the TCP and UDP loopback trials pass under `make integrate`, the BEAM demo runs outside it, the full tree is green but for the pre-existing failures noted above, and gen3 is byte-identical to gen2):

- `WireFrame` (§5) is `compiler/stdlib/wireframe.silica`: `fresh(boundaries, delivery)`, `frame(frame, mtu, boundaries)`
  and `unframe(state, segment, max_frame)`. The reassembly state is `{ mode: atom, expected: int64,
  pending: string }` (the carrier's boundaries, or `:datagram_bare`; the frame length once its prefix is known; the
  bytes so far),
  not the `parts` list of §5; `unframe` answers one frame per call and is called again with an empty segment
  to drain a second frame that arrived in the same segment. Segmentation uses frame_seq 0 (one frame in
  flight per link in this phase).
- The carrier properties (§6.1) are `compiler/stdlib/Carrier.silica`: `mtu`, `boundaries`, `delivery`,
  `addressing` and `provides` (renamed from `provided` on 2026-11-09: `provided` is a keyword, so the
  call could never be parsed), each a `case` over the tag's atom. The parameter type is `atom` because a
  one-atom tagged tuple is not a run-time value in this language; the design's spelling `Carrier@mtu((:tcp))`
  works all the same, since the parser reads `(:tcp)` as a parenthesised atom literal (expression kind 2)
  whose value is the atom `:tcp`, and the bare `Carrier@mtu(:tcp)` names the same row. Both forms compile to
  the same code (checked 2026-11-09 with no compiler change; trial `transport_addition/transport_carrier_tags`
  reads every property of every hosted tag both ways and frames with them). The tag-keyed trait dispatch of
  §9.1 is not built; the module is the closed set.
- The socket wrappers (ROADMAP chunk 9, the part this phase needs) are `compiler/stdlib/net/silica_sockets.c`
  with `silica_sockets_wrapper.meta` and the dangerous module `dangerous_sockets.silica`: TCP connect /
  listen / accept, UDP bind / send / receive, a termios serial port, and read / write / close over any
  descriptor, every call bounded by a timeout. Two FFI facts shaped them: a raw binding carries a
  pointer-plus-length pair only as its sole parameters, so a wrapper that needs a string and scalars takes
  the scalars first through `set_args` / `set_host`, kept per thread (a dangerous actor is its own thread);
  and a receive is two calls, `recv_bytes` for the status and `take` for the bytes, because a string
  result cannot carry a status. The trials build `libsilica_sockets.a` from the compiler tree as a fixture
  (`trials/ffi_addition/fixtures.mk`) and a project places the sidecar under
  `dangerous_exposure_source/sockets/`.
- The carriers are library FFI workers: `dangerous_tcp_carrier`, `dangerous_udp_carrier` and
  `dangerous_serial_carrier`, each one exported cast-only behaviour `carrier/2` that a program installs
  with `spawn_dangerous` and opens with `(:open, owner, address)`: `"host:port:timeout_ms"` connects, waiting at most the stated `timeout_ms`
  milliseconds (no default; an address without it is refused, `(:explicit, :bad_address)`), `"listen:port"`
  listens on 127.0.0.1 (port 0 picks a free port; `:link_up` carries `"port:<n>"` once bound), `"listen:any:port"`
  listens on every IPv4 interface (2026-11-10, `silica_sockets_tcp_listen_any`; trial
  `transport_addition/app_transport_tcp_listen_any`),
  `"host:port@local"` for a UDP endpoint (`local` is `<port>`, `<ipv4>:<port>` or `any:<port>`), `"path@baud"` for a serial port. The contract of §6.2 is
  spoken as written, with `int64` counts; a carrier polls its descriptor between mailbox messages with a
  20 ms timeout and delivers `:rx` only against the owner's `:credit`. Because the language allows a
  `sequence proc[external_danger]` only as a function's root body, each carrier is one sequence that
  chooses its work by the message and calls each wrapper at most once per message; a descriptor it keeps
  in state crosses the taint boundary through `recreate`.
- The listener behaviour of §6.2 (2026-11-09; until then a listening carrier served the first peer
  only and then became that connection): a `(:tcp)` listener keeps listening, and on each accept it
  calls `spawn_dangerous` on its own behaviour with a state holding the accepted descriptor (the
  placement checker allows the call inside an FFI worker's `external_danger` body) and casts
  `(:accepted, conn, "peer:accepted")` to its owner. The spawned connection's state is told apart by
  `fd >= 0` with neither `up` nor `listening`; its `(:open, owner, _)` sets the owner, answers
  `:link_up` and `(:tx_credit, 8)` and starts its polling. The initial-state record is unchanged, so
  programs spawn a carrier as before. The peer address is not yet reported (the wrappers have no
  `getpeername`), hence `"peer:accepted"` in both messages. (Status 2026-11-18: reported since stage E2, as `"peer:<ipv4>:<port>"` from `getpeername`, §6.3.) Trials: `transport_addition/app_transport_tcp_listener`
  (one listener, two peers in turn, a session actor per connection) and the loopback trial below, whose
  server now opens the accepted connection through a session actor.
  **Status 2026-11-20:** the spawning described in this bullet is superseded. A `(:tcp)` listener now casts `(:accepted, fd: int64, "peer:<ipv4>:<port>")` and starts no actor; the owner starts the connection carrier itself from the state `{ owner: actor_ref_of_word(0), fd: <fd>, rx_credit: 0, up: false, listening: false, link_spec: "" }`, with `spawn_dangerous` or as a `:temporary` `:dangerous` child of a supervisor, so each connection can sit in the owner's supervision tree. The connection carrier behaves as described here once started (its `(:open, owner, _)` answers `:link_up` and `(:tx_credit, 8)`). The examples `transit_mesh_tcp`, `transit_hub_spoke_tcp` and `transit_two_hubs_tcp` use the supervised form.
- Four compiler changes the carriers needed, all general: `recreate(x)` exists for scalar types (one
  mechanism with `decode`; a derived `(:ok, x)` whose result the taint checker treats as pure, E2406 on a
  tainted input outside an `external_danger` block); an exported cast-only behaviour of a `dangerous_`
  module counts as an FFI worker for the placement rules (§4.6 of the FFI wrapper specification), and a
  worker body may be a `case` whose arms hold the blocks; and a foreign call that returns a struct by
  value now gets its sret buffer from the binding's declared return type and answers a Silica record
  (shape word first) built from the C struct; before, the return type was inferred from the parameters and
  a tagged result of a scalar-argument wrapper faulted; and a `case` expression now carries its inferred
  result type in the SIR when no expected type reaches it (`terms_helpers@sir_infer_case_type`), so a
  cast whose tuple literal holds `(:link_up, case bound of { ... })` describes the string element to the
  message copier as a string and not as a bare word. Before, the receiver read the sender's frame after
  the carrier had reused it: the TCP loopback trapped in `starts_with` on most runs.
- Trials: `trials/ffi_addition/app_transport_tcp_loopback` (`dangerous_tcp_loopback`: a listening and a
  connecting carrier in one program exchange `(:ping, 7)` and `(:pong, 8)` as length-prefixed ETF frames;
  `dangerous_udp_loopback`: two endpoints, a bare datagram one way). The serial carrier is compiled, not
  run (no device on the integrate host). The BEAM demo of §13 is `programmer_tools/transport_beam_demo`
  (`run_demo.sh`, outside `make integrate`): the Erlang peer receives the 48-byte `{accel, #{...}}` frame
  of §13.4 and the program decodes the `{led, #{which => red, on => true}}` it answers. The specification
  text is §16.4.7 (framing) and §16.4.8 (carriers). Deferred, each to the phase that first needs it: E2407 and the
  `WireFrame` segmentation under a real BLE mtu to phase 5 (the first `:unreliable` carrier whose `mtu` a
  fixed-size frame can exceed), and the Linux emitters' side of the FFI struct-result fix to phase 3.

**Checks of §9.3 beyond the type walk:** E2406 (`decode` on external-danger-touched bytes outside a
`sequence proc[external_danger]` block, in `ffi/ffi_taint_checker.silica`; trial
`error_enforcement_addition/ffi_addition/error_app_ffi_result_cast/dangerous_decode_outside_external_danger`),
E2409 (a program `impl WireFormat` or `impl Carrier`; trial `transport_err_closed_trait`), E2410 (a wire
protocol the language names but this build's pack does not provide: `(:cbor)` is such a tag until phase 7,
so `transport_err_not_on_target` exercises the rejection on Apple Silicon), and W2401 (printed once per
decode family by `transport_pipeline`, naming the unit and the type; the derived calls carry no source
position). Not checked: the handler that receives an FFI result cast is not yet a taint source
(FFI wrapper specification §7.6 is open), so E2406 fires today only for a nested plain sequence inside an
external-danger block.

**ETF (§4.7):** `compiler/stdlib/wire_etf.silica`, pure Silica. Integers, floats, atoms, strings, tuples
and lists encode byte for byte as `term_to_binary` writes them (checked against OTP 27 in the trials'
goldens). Maps are written with keys in name order; OTP 26 and later write small maps in an undefined
order, so map frames are compared by decoding, not byte for byte, and §4.4's "canonical" claim holds for
Silica-to-Silica frames only. `WireFormat.silica` and `Carrier.silica` state the traits; the tag-keyed
closed-trait rule (§9.1) is not enforced by the trait checker yet.

**Packs (§6.0):** `emitter/<TARGET>/transport_pack.silica` with `provides_format` / `provides_carrier`;
`sir_target_verify` answers E2410 for a protocol the pack does not list.

**Trials:** `trials/transport_addition` (builtins, scalars, record, list and sum, rejections: every atom of
§4.3 that phase 1 can produce; `transport_carrier_tags` for the carrier properties and framing by tag; the
sub-trial `app_transport_tcp_listener` for the listener of §6.2) and the seven `transport_err_*` trials in
`error_enforcement_addition`.
Two language facts the trials met: a relational compare of two `uint64` values inside a let body
compiled as a signed compare (the bound-let compare path of every emitter chose LT/GT/LE/GE for any
integer; fixed 2026-11-05 with `cc_int_cond`, trial `uint64_addition/comparator_high_bit`, and
wire_etf now compares plainly), and `rec` is a keyword, so a binding named `rec` is mis-typed.

**Implementation notes: the ESP32-S3 serial carriers (2026-11-09).** Learned building the `(:uart1)` carrier (stage 1) and the
`(:usb_serial_jtag)` carrier (stage S-A) of [transport_esp32s3_wifi_plan.md](transport_esp32s3_wifi_plan.md), and run on a
real board with both Mac peers. They bind later work on any serial-like carrier.

- **A host tool must not flush its input at open.** The board sends its frame before the Mac opens the port, and the
  frame is already in the macOS driver's buffer. pyserial 3.5's `open()` ends with `tcflush(TCIFLUSH)` and silently
  drops it: the first Erlang run read 0 bytes while the Silica peer read the same frame. The hosted `(:serial)` C
  wrapper does not flush, so the Silica peer needed no change; `serial_to_tcp_bridge.py` opens in two steps with the
  flush disabled. Any new host-side tool for this path follows the same rule (§6.3 `(:serial)` row, §6.4 USB rows).
- **The board may send first.** A `:tx` of at most 64 bytes (the controller's IN FIFO) completes with no host reading
  and waits in the FIFO until the Mac opens the port. A frame over 64 bytes needs a reading host: with the port closed
  the carrier waits about 10 s (tunable, `tx_wait_polls`), then reports `(:tx_failed, :link_down)`,
  `(:link_down, :fault)` and exits with `(:explicit, :link_lost)`. The bound is long on purpose, so a Mac peer started
  seconds after the board still gets the frame.
- **A host closing the port is not a `:link_down`.** DTR state and USB suspend are not visible in the USB-Serial-JTAG
  register set, so the carrier cannot tell. Detection of a vanished host needs an application-level frame or timeout.
- **A device worker cannot be a supervisor child** (`flavor` has no `:device`), so the board carriers are spawned by
  their owner and restarted by the program, not by a supervisor policy (links design §6.4 describes the supervised
  form; it waits for a `:device` flavor).
- **Golden fragility.** Atom indices in a board assembly golden are assigned across a suite's whole compile set, so
  adding a module to a suite renumbers `movi` immediates in every `.esp32_s3.ascomp` of that suite. Adding the USB
  modules regenerated the UART1 golden. Goldens come from the compiler's own output; expect a regeneration whenever a
  suite stages another driver.
- **Done 2026-11-09 (stage S-C):** the `carried_on` link declaration (links design phase A on the Mac, the UART part of
  phase B on the board; specification §16.4.9), the built-in `Link.silica`, the pack `provides_link` rows and
  `carrier_spawn` texts, `spawn_dangerous_carrier`, E1081 and E2412 to E2415 and E2417, and the `Carrier.silica` rows
  for `(:uart1)` and `(:usb_serial_jtag)` (`provides` true, `addressing` `:none`). `Carrier.silica` is a Linux golden
  of `trials/ffi_addition/app_transport_tcp_loopback` (`Carrier.linux_aarch64.ascomp`, `Carrier.linux_x86_64.ascomp`),
  so those two goldens are stale until regenerated on a Linux host. (The x86-64 ones were regenerated on 2026-11-10;
  see the Linux x86-64 entry below.) The serial carrier's state gained `path` and
  `baud` (the declared port; `:open` with `""`), and the loopback apps were copied onto declarations as
  `transport_addition/app_transport_tcp_loopback_link` (the originals keep their Linux goldens). Still not done: the
  `(:uart0)` carrier (the console shares UART0), UART2, the hosted interface binding for `(:interface, name)`,
  `(:ethernet, n)` and `(:wifi, n)`. (Status 2026-11-18: the hosted interface binding is done, stage E2, §6.3 and [transport_hosted_status.md](transport_hosted_status.md); the `(:uart0)` carrier and UART2 are still not done.)
- **Linux x86-64, 2026-11-10.**
  - **Compiler.** silica-999958-linux-x86_64 is built from this tree on a Linux x86-64 host (16 GB RAM). Its
    `linux_x86_64/transport_pack.silica` has the Mac's carrier and link rows (links design §5.1), so it accepts
    `carried_on`.
  - **Trials.** The whole linux_x86_64 trial tree ran with it, and no result is worse than with silica-999959. The
    hosted transport apps (`app_transport_tcp_loopback`, `_link`, `_listener` and `_listen_any`) print their
    `.scout` output there.
  - **Goldens.** Their `.linux_x86_64.ascomp` goldens were refreshed from that run: 8 changed, plus 22 new for the
    `transport_addition` apps and for `transport_carrier_tags` and `transport_link_tags`.
  - **Still stale.** Seven `transport_addition` single-file goldens (`transport_any_mem_kind`,
    `transport_derived_case_label_collision`, `transport_etf_list_sum`, `transport_etf_record`,
    `transport_etf_recursive`, `transport_etf_rejections` and `transport_etf_scalars`) and two
    `recursive_function_addition` ackermann goldens. silica-999959 emits the same bytes for them as the new compiler,
    so they were stale before.
  - **Linux AArch64.** Its goldens were not touched.
- **Done 2026-11-10 (stage S-D):** end to end over the native USB-C jack, as the examples in `examples/transport_pairs/`
  (one directory per board/Mac pair, each with a `run.sh` that checks both ends; `run_all.sh` runs them all).
  - In `usb_accel_led_erlang_and_silica`, the board sends four accelerometer readings, `(:accel, { x, y, z, at_ms })`
    as ETF behind the length prefix. One is in flight at a time: each frame is 46 to 52 bytes, under the 64-byte IN
    FIFO, and the next waits for the reply.
  - The Mac peer answers each with `(:led, { which: :red, on: z > 256 })`. The board drives the pin `which` names
    through the GPIO device worker (RGB red GPIO2, green GPIO4, blue GPIO5, LED1 GPIO6), holding each state about
    1 s.
  - The board ends the stream with `(:done, n)`. A peer cannot see the board close the link (the point above), so this
    application-level frame is what ends the peers; a 3 s idle stop is their fallback.
  - The readings are **synthetic** (a fixed table): the I2C0 worker for the board's MMA8452Q is not built. (Status 2026-11-18: built, `device_esp32s3_i2c0.silica` and `device_mma8452q.silica`, commit `de4a10e6c2`.)
  - The Silica `(:serial)` peer and the Erlang peer send byte-identical replies (35- and 36-byte terms). The Erlang peer
    encodes with `term_to_binary(T, [deterministic])`, so the map keys go out in the order Silica writes a record's
    fields.
  - The other pairs are `usb_basic_exchange` (the S-A exchange) and `usb_silica_pair`. In `usb_silica_pair` Silica runs
    on both ends and requests go both ways. Its first run found a code generation defect: a conversion call as an
    argument clobbered the first argument. It is worked around in the source; see the plan's stage log.
