# Direct vector functions

Status: the first slice (§1 to §11) is built; the memory functions (§12) are written and not yet built or run. Decided 2026-12-26 (ROADMAP chunk 13; target_platform_packs_design.md
§4.3). This note records the surface, the names, the inventory of the first slice, how a vector value is represented,
and what is not yet implemented.

## 1. The rule

A program may call a chip's vector instructions directly, through vector value types and functions. The functions
differ from chip to chip, and that is expected: every function name and every vector type name starts with the
indicator of its instruction set. No function is lowered to scalar code, and no function of one set is lowered to
another set. A function whose instruction set the compiler's target does not have is a compile error raised through
the emitter (E2220, §8).

Three sets are implemented, because these are the chips there are devices to test on:

| Indicator | Instruction set | Compilers that lower it |
| --- | --- | --- |
| `neon_` | AArch64 Advanced SIMD (NEON) | `apple_silicon_mac`, `linux_aarch64` |
| `sse2_` | SSE2, the x86-64 baseline | `linux_x86_64` |
| `pie_` | The ESP32-S3's vector instructions (Espressif's Processor Instruction Extensions) | `ESP32-S3_raw` |

`STM32-L476RG_raw` has no vector unit and rejects every vector function. `x86_64-pc_uefi` has SSE2 but no lowering
is written for it, so it rejects every vector function too. AVX2, AVX-512 and SVE have no names and no code: see §10.

## 2. Names

Decided by the owner: the prefix form.

```
<set>_<operation>_<lane type>x<lane count>        neon_add_int32x4(a, b)
                                                  sse2_add_int32x4(a, b)
                                                  pie_add_int16x8(a, b)
```

- `<set>` is `neon`, `sse2` or `pie`.
- `<operation>` is a full word in the style of the saturating builtins: `add`, `subtract`, `multiply`, `and`, `or`,
  `xor`, `not`, `equal`, `greater`, `min`, `max`, `saturating_add`, `saturating_subtract`, `select`, `broadcast`,
  `extract`. Two words were added while writing the slice: `insert` (the counterpart of `extract`; without it a
  program cannot build a vector whose lanes differ) and `andnot` (SSE2 has no NOT instruction; its PANDN is the one
  instruction it has in that place).
- `<lane type>x<lane count>` is `int8x16`, `int16x8`, `int32x4`, `int64x2`, `uint8x16`, `uint16x8`, `uint32x4`,
  `uint64x2`. Every vector is 128 bits.

A vector type is named `<set>_<lane type>x<lane count>`: `neon_int32x4`, `sse2_uint8x16`, `pie_int16x8`.

Alternatives that were considered and not taken: a module-qualified form (`neon@add_int32x4`), which reads as a
library module and collides with a program's own module of that name; and names that mirror the mnemonic
(`sse2_paddd`, `neon_cmhi_uint32x4`), which are exact but unreadable, and on NEON the mnemonic does not carry the
lane type. `esp32s3_` was considered as the third indicator; `pie_` is the instruction set's own name.

Every name is spelled in one module, `compiler/src/sir_generator/terms/direct_vector_builtins.silica`. The type
checker, the effect checker, the SIR lowering, the pre-emit check and the emitters read the parts of a name
(set, operation, lanes) through that module, so a rename is a change to that file.

A function is a builtin: it is called unqualified, and the rule for a function that shares a builtin's name
(specification §19.3.3, E2020) applies unchanged.

## 3. Types

Each set has its own types. `neon_int32x4` and `sse2_int32x4` are different types, although both are four `int32`
lanes in 128 bits, for two reasons: the functions differ from chip to chip, so a program written for one set is not a
program for another; and the language has no data type conversions, so a shared type would let a value cross from
one set's functions to another's only by an implicit reinterpretation.

For the same reason no function changes a value's lane type or lane count, and there is no reinterpreting function.
A comparison therefore returns a vector of its operands' type, each lane all ones or all zeros (-1 or 0 in a signed
lane, the largest value or 0 in an unsigned one), so that it can be an operand of `and`, `or`, `xor`, `andnot` and
`select` with values of the same type.

| Set | Vector types |
| --- | --- |
| NEON | `neon_int8x16` `neon_int16x8` `neon_int32x4` `neon_int64x2` `neon_uint8x16` `neon_uint16x8` `neon_uint32x4` `neon_uint64x2` |
| SSE2 | `sse2_int8x16` `sse2_int16x8` `sse2_int32x4` `sse2_int64x2` `sse2_uint8x16` `sse2_uint16x8` `sse2_uint32x4` `sse2_uint64x2` |
| PIE | `pie_int8x16` `pie_int16x8` `pie_int32x4` |

The specification's §4.7 and §21.2 names (`Vec128Int32`, `load_128_int32`, `add_128_int32` and the rest) were never
implemented: nothing in the compiler knew them before this work. They are replaced by the names above (§11).

A vector type is not in the type interner as a kind of its own. The type checker already treats a type name it does
not know as an opaque named type, equal only to itself, and that is exactly a vector type's behaviour, so the names
need no entry there.

## 4. Type and effect rules

- Every vector operand and the vector result of a function have the vector type of the function's name. The lane
  value of `broadcast` and `insert`, and the result of `extract`, have the lane type. Nothing is widened, narrowed or
  reinterpreted. A wrong operand type is E2003, a wrong argument count E2005, as for every builtin.
- The lane index of `extract` and `insert` is an integer literal from 0 to the lane count minus 1. Lane 0 is the lowest
  lane. Any other index is E2229.
- A name with the three parts of a vector function's name whose set has no such instruction
  (`sse2_multiply_int32x4`, `pie_add_int64x2`, `sse2_not_int8x16`) is not a function: E2234, with the reason. Nothing
  is built from other instructions.
- The functions are pure: they need no effect and can be called anywhere.

## 5. Inventory of the first slice

Each row is one function per lane type listed. "all" means the eight NEON or SSE2 lane types, or the three PIE lane
types. `arr` is the NEON arrangement (16B, 8H, 4S, 2D) and `b/w/d/q` the SSE2 width letter, by the lane width.

### NEON (130 functions)

| Function | Lane types | Instruction | Operands, result |
| --- | --- | --- | --- |
| `neon_add_<lanes>(a, b)` | all | `ADD Vd.arr` (wraps) | vector, vector → vector |
| `neon_subtract_<lanes>(a, b)` | all | `SUB Vd.arr` (wraps) | vector, vector → vector |
| `neon_multiply_<lanes>(a, b)` | 8-, 16-, 32-bit lanes | `MUL Vd.arr` (low bits) | vector, vector → vector |
| `neon_and_<lanes>(a, b)` | all | `AND Vd.16B` | vector, vector → vector |
| `neon_or_<lanes>(a, b)` | all | `ORR Vd.16B` | vector, vector → vector |
| `neon_xor_<lanes>(a, b)` | all | `EOR Vd.16B` | vector, vector → vector |
| `neon_not_<lanes>(a)` | all | `MVN Vd.16B` | vector → vector |
| `neon_equal_<lanes>(a, b)` | all | `CMEQ Vd.arr` | vector, vector → vector of all-ones or zero lanes |
| `neon_greater_<lanes>(a, b)` | all | `CMGT` (signed lanes), `CMHI` (unsigned lanes) | the same |
| `neon_min_<lanes>(a, b)` | 8-, 16-, 32-bit lanes | `SMIN` / `UMIN` | vector, vector → vector |
| `neon_max_<lanes>(a, b)` | 8-, 16-, 32-bit lanes | `SMAX` / `UMAX` | vector, vector → vector |
| `neon_saturating_add_<lanes>(a, b)` | all | `SQADD` / `UQADD` | vector, vector → vector |
| `neon_saturating_subtract_<lanes>(a, b)` | all | `SQSUB` / `UQSUB` | vector, vector → vector |
| `neon_select_<lanes>(mask, a, b)` | all | `BSL Vd.16B`: each bit from `a` where the mask bit is 1, else from `b` | vector, vector, vector → vector |
| `neon_broadcast_<lanes>(x)` | all | `DUP Vd.arr, Wn` (`Xn` for 64-bit lanes) | lane value → vector |
| `neon_insert_<lanes>(v, i, x)` | all | `INS Vd.<B/H/S/D>[i], Wn` | vector, literal, lane value → vector |
| `neon_extract_<lanes>(v, i)` | all | one load of lane `i` (see §6) | vector, literal → lane value |

NEON has no 64-bit `MUL`, `SMIN`/`UMIN` or `SMAX`/`UMAX`, so those functions do not exist.

### SSE2 (95 functions)

| Function | Lane types | Instruction | Operands, result |
| --- | --- | --- | --- |
| `sse2_add_<lanes>(a, b)` | all | `PADDB/W/D/Q` (wraps) | vector, vector → vector |
| `sse2_subtract_<lanes>(a, b)` | all | `PSUBB/W/D/Q` (wraps) | vector, vector → vector |
| `sse2_multiply_<lanes>(a, b)` | `int16x8`, `uint16x8` | `PMULLW` (low bits) | vector, vector → vector |
| `sse2_and_<lanes>(a, b)` | all | `PAND` | vector, vector → vector |
| `sse2_or_<lanes>(a, b)` | all | `POR` | vector, vector → vector |
| `sse2_xor_<lanes>(a, b)` | all | `PXOR` | vector, vector → vector |
| `sse2_andnot_<lanes>(a, b)` | all | `PANDN`: (not `a`) and `b` | vector, vector → vector |
| `sse2_equal_<lanes>(a, b)` | 8-, 16-, 32-bit lanes | `PCMPEQB/W/D` | vector, vector → vector of all-ones or zero lanes |
| `sse2_greater_<lanes>(a, b)` | `int8x16`, `int16x8`, `int32x4` | `PCMPGTB/W/D` | the same |
| `sse2_min_<lanes>(a, b)` | `int16x8`, `uint8x16` | `PMINSW`, `PMINUB` | vector, vector → vector |
| `sse2_max_<lanes>(a, b)` | `int16x8`, `uint8x16` | `PMAXSW`, `PMAXUB` | vector, vector → vector |
| `sse2_saturating_add_<lanes>(a, b)` | 8- and 16-bit lanes | `PADDSB/W` (signed), `PADDUSB/W` (unsigned) | vector, vector → vector |
| `sse2_saturating_subtract_<lanes>(a, b)` | 8- and 16-bit lanes | `PSUBSB/W` (signed), `PSUBUSB/W` (unsigned) | vector, vector → vector |
| `sse2_broadcast_<lanes>(x)` | all | moves only (see §6) | lane value → vector |
| `sse2_insert_<lanes>(v, i, x)` | all | moves only (see §6) | vector, literal, lane value → vector |
| `sse2_extract_<lanes>(v, i)` | all | one load of lane `i` (see §6) | vector, literal → lane value |

SSE2 has no NOT, no select, no 8-, 32- or 64-bit multiply, no 64-bit compare, no unsigned greater-than, and min and
max only for `int16` and `uint8` lanes. Those functions do not exist.

### PIE (41 functions)

| Function | Lane types | Instruction | Operands, result |
| --- | --- | --- | --- |
| `pie_add_<lanes>(a, b)` | all | `EE.VADDS.S8/S16/S32` (saturates) | vector, vector → vector |
| `pie_subtract_<lanes>(a, b)` | all | `EE.VSUBS.S8/S16/S32` (saturates) | vector, vector → vector |
| `pie_multiply_<lanes>(a, b)` | `int8x16`, `int16x8` | `EE.VMUL.S8/S16` with the shift register SAR set to 0 (low bits) | vector, vector → vector |
| `pie_and_<lanes>(a, b)` | all | `EE.ANDQ` | vector, vector → vector |
| `pie_or_<lanes>(a, b)` | all | `EE.ORQ` | vector, vector → vector |
| `pie_xor_<lanes>(a, b)` | all | `EE.XORQ` | vector, vector → vector |
| `pie_not_<lanes>(a)` | all | `EE.NOTQ` | vector → vector |
| `pie_equal_<lanes>(a, b)` | all | `EE.VCMP.EQ.S8/S16/S32` | vector, vector → vector of all-ones or zero lanes |
| `pie_greater_<lanes>(a, b)` | all | `EE.VCMP.GT.S8/S16/S32` | the same |
| `pie_min_<lanes>(a, b)` | all | `EE.VMIN.S8/S16/S32` | vector, vector → vector |
| `pie_max_<lanes>(a, b)` | all | `EE.VMAX.S8/S16/S32` | vector, vector → vector |
| `pie_broadcast_<lanes>(x)` | all | moves only (see §6) | lane value → vector |
| `pie_insert_<lanes>(v, i, x)` | all | moves only (see §6) | vector, literal, lane value → vector |
| `pie_extract_<lanes>(v, i)` | all | one load of lane `i` (see §6) | vector, literal → lane value |

The chip's only add and subtract saturate, so `pie_add` and `pie_subtract` saturate where `neon_add` and `sse2_add`
wrap: a lane overflow gives what the chip's instruction gives (target_platform_packs_design.md §4.3). There is
therefore no `pie_saturating_add`: it would be a second name for the same instruction. The chip's lane arithmetic and
compares are signed, so the first slice has the three signed lane types only. It has no 32-bit multiply and no select.

## 6. Getting values in and out

The smallest sound first step is taken: a vector is made from lane values and read back a lane at a time.

- `broadcast(x)` makes a vector with `x` in every lane.
- `insert(v, i, x)` returns `v` with lane `i` replaced by `x`. Lane values that differ are built with `broadcast` and
  `insert`.
- `extract(v, i)` returns lane `i`.

These three move lane values and compute nothing. On NEON `broadcast` and `insert` are one instruction each. SSE2
and PIE have no single instruction for them, so there they are a short run of moves (SSE2: `MOVD`/`MOVQ`, then
`PUNPCKLBW`, `PUNPCKLWD`, `PSHUFD` or `PUNPCKLQDQ`; PIE: the lane value repeated over a word, then `EE.MOVI.32.Q`
into the four words). `extract` is one load of the lane on every set, because the value is in memory (§7).

Loading from and storing to memory (buffers, views and lists) is §12. Not offered: a vector literal and a constructor
from all lane values at once.

## 7. Where a vector value may live, and how it is represented

In the first slice a vector value may be:

- bound to a name,
- passed as an argument to a function of the program,
- returned from a function of the program,
- the result of a `case` arm or a block.

A vector type inside another type is rejected with E2228: a tuple element, a record field, a list element, a sum's
variant, a function type. So a vector cannot be actor state, and it cannot be part of a message. Sending a bare vector
as a message, and comparing two vectors with `==`, are not part of the slice and have no trial; use `equal` and
`extract`. §13 says which of these are refused on purpose and which are not yet implemented.

**Representation.** A vector value is a block of 16 bytes in the frame of the function that made it, lane 0 at the
lowest address, and the value a register holds is the block's address. That is exactly how a pair `(int64, int64)`
is held, and the emitters handle a vector as one: just before emit, `sir_generator/direct_vector_lower.silica`
rewrites every vector type name in the verified SIR to `(int64, int64)`. Until that point the names are kept, so the
type checker keeps the sets and lane types apart, the interface of a unit publishes the vector types, and the
pre-emit check names the function as it was written.

Each function is then: the operand blocks loaded into vector registers, the function's one instruction, and the
result stored to a fresh 16-byte frame allocation. The load and the store are moves; the lane computation is done by
the vector instruction and by nothing else.

This choice was made because it adds no new value class to any emitter. Bindings, spills, arguments, results (the
result buffer of a call, adoption, evacuation), frame clearing on release and `case` results are those of a pair,
which every emitter already handles and which the trials cover. A vector register never holds a value across a
call, a spill or a yield point, so nothing has to be saved. The cost is a load and a store per function. Holding
vectors in vector registers (a new register class in each emitter's allocator, callee-saved vector state, a calling
convention with vector arguments) is the later step (§10); it changes no name and no rule of this note.

## 8. Calling convention, spills and preemption

| | NEON | SSE2 | PIE |
| --- | --- | --- | --- |
| A vector argument or result | the address of its 16-byte block, passed and returned as a pair is | the same | the same |
| Scratch vector registers inside one function | V16, V17, V18 | xmm8, xmm9 | q1, q2 |
| Why those | caller-saved; never the home of a float binding or parameter (D8 to D15 or a frame slot), and not V0 to V7, where float parameters arrive | helper scratch in which nothing is live between helpers; float values are in xmm0 to xmm7 or frame slots | the runtime uses q0 only (zeroing loops), which is left alone |
| General registers | X9, X10 (operands), X16 (the new block) | r10, r11 (operands), rax (the new block) | a4, a6 (operands), a8, a9 (scratch) |

Operands are evaluated one at a time into X9 and parked on the stack, the rule the emitters already follow for
`substring`: an argument register is never written while a later operand may still read a parameter from it. The
vector registers are loaded only after the frame allocation, so no call lies between a load and its use. No
callee-saved vector register is used, and no vector register is live across a call. The Microsoft-free internal
convention of the UEFI target is not involved: no lowering is written for it.

Preemption: nothing preempts an actor between yield points on any target (specification §15; the board runtime
states the same), and a yield point is never inside one function's sequence, so no context switch has to save vector
state. On the ESP32-S3 both cores enable the PIE at start-up.

## 9. Errors

**E2220** (emitter, through the pre-emit pass `sir_target_verify` and each emitter's `unsupported_prim_reason`, the
channel that rejects `peek` and `poke` on hosted targets): a function of an instruction set the compiler's target
does not lower. The message:

```
module '<module>', function '<function>': the vector function '<name>' cannot be compiled for <target>: <name> is a|an <SET> function and <what the target has>. <SET> functions compile for <targets>. A vector function is never lowered to another instruction set or to scalar code
```

`<SET>` is NEON, SSE2 or PIE. `<what the target has>` is:

| Target | Text |
| --- | --- |
| `apple_silicon_mac`, `linux_aarch64` | `this compiler's instruction set is NEON` |
| `linux_x86_64` | `this compiler's instruction set is SSE2` |
| `ESP32-S3_raw` | `this compiler's instruction set is PIE (the ESP32-S3's vector instructions)` |
| `STM32-L476RG_raw` | `this target's processor has no vector unit` |
| `x86_64-pc_uefi` | `the x86_64-pc_uefi compiler has no lowering for vector functions yet (its processor has SSE2)` |

`<targets>` is `apple_silicon_mac and linux_aarch64` for NEON, `linux_x86_64` for SSE2, `ESP32-S3_raw` for PIE. The
specification section cited is §4.7.

**E2228** (pre-emit pass, every target): `the vector type '<type>' is part of the type '<whole type>': in this
version a vector value can only be bound to a name, passed as an argument and returned from a function`.

**E2229** (pre-emit pass, every target): `<name>: the lane index must be an integer literal from 0 to <last lane>`.

**E2234** (type checker, every target): `'<name>' is not a vector function: <SET> has no single instruction for
<operation> on <lanes> lanes, and a vector function is never built from other instructions`, or
`... <SET> has no <lanes> vectors`.

E2228 and E2229 are reported at the function's declaration, as the other pre-emit diagnostics are.

## 10. Not yet implemented

| Item | State |
| --- | --- |
| AVX2 functions (`avx2_`), 256-bit types | Not yet implemented. No names are registered. Waits on the Linux x86-64 AVX2 chip-group compiler. |
| AVX-512 functions (`avx512_`), 512-bit types and mask registers | Not yet implemented. No names are registered. Waits on the AVX-512 chip-group compiler. |
| SVE functions (`sve_`), scalable types and predicates | Not yet implemented. No names are registered. Waits on the Apple Silicon M4-and-later chip-group compiler. |
| SSE2 functions on `x86_64-pc_uefi` | Not yet implemented: rejected with E2220. The SSE2 lowering of `linux_x86_64` is the starting point. |
| Float lanes: `float32x4` and `float64x2` on NEON and SSE2 | Not yet implemented. The vector instructions are simple; passing a float lane value in and out of `broadcast`, `insert` and `extract` needs each emitter's float register rules. |
| PIE unsigned lanes (`EE.VMUL.U8/U16` and the unsigned forms) | Not yet implemented. |
| Vector literals; a constructor from all lanes | Not yet implemented. |
| Loading from and storing to a buffer of the `atomic` or `device` space | Not offered: refused by the type checker (E2003). Those spaces have access rules of their own. |
| On PIE, the chip's 128-bit load and store instructions for a buffer or list position that is 16-byte aligned | Not yet implemented: loads and stores there are moves in units of the lane width (§12.5). |
| A list builder filled a vector at a time, and a function that maps a list through a program function from vector to vector | Not yet implemented (§12.4 says why `to_list` was chosen). |
| The result of `to_list` in several frame blocks on the boards, as `map` makes its result | Not yet implemented: one frame block, as `fast_map` makes its result. |
| A memory operand that is not a name (the result of a call used directly as the buffer or list) | The type checker needs the operand's type: bind it to a typed name first. |
| Vectors in tuples and records, in actor state and in messages | Not yet implemented: rejected with E2228 (§13). |
| A vector as the element type of a list | Refused on purpose (§13). |
| Vector values held in vector registers (a vector register class, callee-saved vector state, vector arguments in registers) | Not yet implemented. Today every value is a 16-byte block in the frame (§7). |
| Further instructions of the three sets: shifts, widening and narrowing, pairwise and across-lane adds, shuffles and table lookups, absolute value and negate, NEON `BIC`, `ORN`, `CMGE`, `CMTST`, SSE2 `PMULHW`, `PMULUDQ`, `PMADDWD`, `PAVGB`, `PSADBW`, `PMOVMSKB`, PIE `EE.VMULAS`, `EE.VRELU`, `EE.VZIP`, `EE.VUNZIP`, shifts | Not yet implemented. Each is one row of the table module and one line of an emitter. |
| The startup check that stops with abort 71 on a chip lacking an instruction set the image uses | Not needed for the three baseline sets (every chip a baseline compiler serves has its set). Needed with the first chip-group compiler. |
| AES, SHA and carry-less multiply functions | Open question in target_platform_packs_design.md §4.3. |

## 11. Where the code is

| File | What it holds |
| --- | --- |
| `compiler/src/sir_generator/terms/direct_vector_builtins.silica` | The one table of names: sets, operation words, lane suffixes, which instruction exists, operand and result types, the message texts, the vector type names. |
| `compiler/src/sir_generator/terms/transport_calls.silica` | The functions join the builtins checked and lowered by this machinery; `build_direct_vector` builds the SIR prim, named as the function is written. |
| `compiler/src/type_checker/expressions/type_checker_expressions_transport.silica` | E2234; the section cited for these builtins. |
| `compiler/src/effect_checker/effect_checker_core.silica` | The functions need no effect. |
| `compiler/src/sir_generator/terms/terms_helpers.silica` | The result type of a call, for inference. |
| `compiler/src/sir_generator/sir_target_verify.silica` | E2220 wording for vector functions; E2228; E2229. |
| `compiler/src/sir_generator/direct_vector_lower.silica`, `compiler/src/main_emit.silica` | The vector type names become the 16-byte pair just before emit. |
| `compiler/src/emitter/<target>/emitter_core.silica` (all six) | `unsupported_prim_reason` answers for vector functions; in the four lowering emitters a vector result counts as a frame allocation. |
| `compiler/src/emitter/<target>/terms/prims/prims_direct_vector.silica`, `terms/term_emit_kind_compound.silica` (`apple_silicon_mac`, `linux_aarch64`, `linux_x86_64`, `ESP32-S3_raw`) | The lowering. |

Specification statements to change when the slice is built and passing: §4.7 (the marker traits and the `Vec128`,
`Vec64`, `Vec` and `Pred` types are replaced by §3 of this note), §21.1 and §21.2 (the `arch.sve` and `arch.neon`
modules and their `load_128_`, `add_128_`, `extract_lane_128_` functions are replaced by §5; SVE becomes a "not yet
implemented" entry), the error table (E2228, E2229, E2234 added; E2220 gains the vector-function case), and §5 of the
specification's builtin list.

## 12. Memory functions: buffers, views and lists

Written 2026-12-26, not yet built or run. Five operation words join the table, for every lane type of each set
(95 more names: 40 for NEON, 40 for SSE2, 15 for PIE).

| Function | Operands | Result | Effect |
| --- | --- | --- | --- |
| `<set>_load_buffer_<lanes>(b, i)` | `b`: `buf(L, S, T, N)` or `buf_view(L, S, T, N)`; `i`: `int64` | the vector type | `mem(S)`, as `read_buf` |
| `<set>_store_buffer_<lanes>(b, i, v)` | the same `b` and `i`; `v`: the vector type | `atom`, as `write_buf` | `mem(S)`, as `write_buf` |
| `<set>_load_list_<lanes>(xs)` | `xs`: `List[T, mem(S)]` | the vector type | `mem(S)` |
| `<set>_drop_list_<lanes>(xs)` | `xs`: `List[T, mem(S)]` | `List[T, mem(S)]` | `mem(S)` |
| `<set>_to_list_<lanes>(b, n)` | `b`: a buffer or view; `n`: `int64` | `List[T, mem(S)]`, `S` the buffer's space | `mem(S)` |

`T` must be the lane type of the name, exactly: `neon_load_buffer_int32x4` needs `int32` elements. Nothing is
converted. Any other element type, and an operand that is neither a buffer, a view nor a list, is E2003. A buffer of
the `atomic` or `device` space is refused (E2003): those spaces have their own access rules (barriers, register
access), which a 16-byte access does not keep. The index and the count are ordinary `int64` expressions.

### 12.1 Buffers and views

`load_buffer(b, i)` is the vector of elements `i` to `i + lanes - 1`; `store_buffer(b, i, v)` writes the lanes of `v`
to those elements. Lane 0 is element `i`. Both work on a view exactly as on a buffer: a view is the address of its
first element like a buffer, and only where the element count comes from differs (a buffer's length word, a view's
literal length), which is the one difference the existing buffer built-ins have too.

Bounds. The whole vector must lie inside the buffer or view: the access is in range when
`count >= lanes` and `i <= count - lanes`, both compared unsigned, so a negative index is refused with the rest. This
is the check the byte-order word built-ins (`read_buf_le32` and the others) make for their width. A failure takes
the path of an out-of-range `read_buf` or `write_buf`: the actor ends with `:buf_bounds`, and in `main` it is the
existing abort. The check is made before anything is allocated or written.

### 12.2 Lists: loading

A list's elements are packed into chunks of 16 data bytes, so one vector's worth of elements is exactly one chunk's
worth of bytes. Two functions walk a list a vector at a time, and neither depends on how the list was built:

- `load_list(xs)` is the vector of the first `lanes` elements of `xs`. Lane 0 is the first element. A lane past the
  end of the list is 0; the empty list gives the zero vector.
- `drop_list(xs)` is `xs` without its first `lanes` elements, and the empty list when `xs` has that many or fewer.

Both are O(1). A loop that loads and drops walks the list in time proportional to its length; `length(xs)` says
how many of the last vector's lanes are elements. Loading by element index was not chosen: a list is reached from
its head, so a load at index `i` walks `i / lanes` chunks and a loop over it is quadratic.

How it works. A list handle is (length, first chunk, cursor): the cursor is the byte offset of the first element in
the first chunk. Only the first chunk may start late (a list built by `prepend`, or by `map`), and only the last may
end early (a list built by `filter`, `fast_filter` or `to_list`). The first 16 bytes of the list therefore lie in at
most two chunks: bytes `cursor` to 15 of the first, then bytes 0 to `cursor - 1` of the second. `load_list` reads the
16 data bytes of the first chunk and, when there is one, of the second, and nothing else: never a chunk's link words
and never past a chunk. `drop_list` makes a new 32-byte handle: the length less `lanes`, the next chunk, and the same
cursor (16 bytes further on is the same offset in the next chunk). It shares the chunks with `xs` as a tail does and
writes nothing of `xs`, so `xs` is unchanged. A later `prepend` to the dropped list does not write into the shared
chunk: the chunk's claim word is not the dropped list's cursor unless the cursor is 0, and at cursor 0 there is no
free slot.

Worked example: `xs = [1, 2, 3, 4, 5]` of `int32`, built by five prepends (5 first). A chunk holds four elements and
is filled from the back. The first four prepends fill chunk B: 5 at bytes 12 to 15, then 4, 3 and 2 down to byte 0.
The fifth prepend (1) starts chunk A, at bytes 12 to 15, with B as its next chunk. The handle is (5, A, 12).

| Call | What is read | Result |
| --- | --- | --- |
| `load_list(xs)` | A's bytes 12 to 15 (1), then B's bytes 0 to 11 (2, 3, 4) | (1, 2, 3, 4) |
| `drop_list(xs)` | nothing but the handle and A's link | the handle (1, B, 12) |
| `load_list(drop_list(xs))` | B's bytes 12 to 15 (5); the list ends there | (5, 0, 0, 0) |
| `drop_list(drop_list(xs))` | | the empty list |

The same five elements in a list made by `filter` or `to_list` lie as chunk A = 1, 2, 3, 4 and chunk B = 5 at bytes 0
to 3, with the handle (5, A, 0). The four calls give the same four results.

### 12.3 Lists: building

`to_list(b, n)` is a new list of the first `n` elements of the buffer or view `b`. `n` must not exceed the element
count of `b` (the out-of-range path of §12.1; a negative `n` is refused by the same unsigned compare); `n = 0` is the
empty list. The list is new memory, a frame allocation of the function that calls `to_list` like every list result,
and it shares nothing with `b`: writing `b` afterwards does not change the list. So a program fills a list with vector
results by storing the results into a buffer with `store_buffer` and calling `to_list` once.

The result is one frame block: a 32-byte handle and one 32-byte chunk per 16 bytes of elements, as `fast_map` and
`fast_filter` make their results. It is filled from byte 0 of its first chunk (cursor 0), so only its last chunk may
be partly filled. Each whole chunk is one vector load from the buffer and one store. The bytes of a last partial
chunk are moved one at a time into a zeroed chunk, so nothing past element `n - 1` of the buffer is read.

### 12.4 Why a buffer and `to_list`, and not a builder or a mapping function

Three forms were weighed for filling a list.

- A builder value (`new`, `append` a vector, `finish`). A list under construction is mutable memory. The existing
  `map` builds its result that way, but privately: its loop is generated by the compiler, the unfinished list never
  escapes, and the emitters exempt that loop from the frame reclaim of loops and never copy the unfinished list
  (on the ESP32-S3 its unused chunks hang off it by a private chain that a copy would lose). A builder in a
  program's hands is filled in a loop, and a loop in Silica is a function calling itself, so the builder is passed,
  returned and evacuated between frames as a value of its type. Typed as a list it would be copied as the list of
  what is stored so far, losing the room for the rest; typed as a word its frame block would be released under it.
  It cannot be made sound without a new kind of value in every runtime's copier, so it is not offered.
- A function that maps a list through a program function from vector to vector. That is a higher-order builtin:
  the lowering would call a program function, with a 16-byte argument and result, once per chunk from inside a
  prim. It needs the whole call convention (result buffer, adoption, evacuation) inside the prim's code in each
  emitter. Heavier, and `fast_map` already covers the lane-pure case without a call.
- A buffer and `to_list` (chosen). A buffer is the language's mutable memory already, with its effect, its bounds
  check and its failure reason. Vector results are stored into it, and one function makes a list of it. Nothing
  visible as a list is ever written, and nothing new has to be copied or reclaimed. The cost is one pass of 16-byte
  moves at the end.

### 12.5 What is emitted

Register discipline is that of §8: operands are evaluated into X9 one at a time and parked; the bounds check is made
before the allocation; vector registers are loaded only after it.

| Function | NEON | SSE2 | PIE |
| --- | --- | --- | --- |
| `load_buffer` | bounds check; 16-byte block; `LDR Q16, [b + i * size]`; `STR Q16` to the block | bounds check; block; `movdqu xmm8, [r10 + r11*size]`; `movdqu` to the block | bounds check; block; the 16 bytes moved to the block in units of the lane width |
| `store_buffer` | bounds check; `LDR Q16` from the value's block; `STR Q16, [b + i * size]` | bounds check; `movdqu` from the block; `movdqu [r13 + r10*size], xmm8` | bounds check; the 16 bytes moved from the block in units of the lane width |
| `load_list` | a 48-byte block whose middle 16 bytes are the value: zeros stored; the first chunk's data (`LDR Q`) stored at value minus cursor; the second chunk's data stored 16 bytes after that; zeros stored from the list's last byte when the list is shorter than a vector | the same with `movdqu` and `pxor` | a zeroed 16-byte block; the bytes the first chunk holds from the cursor on, then the bytes still wanted from the second chunk, moved a byte at a time |
| `drop_list` | no vector instruction: a 32-byte handle (length less lanes, next chunk, cursor) | the same | the same |
| `to_list` | bounds check; one frame block; per whole chunk `LDR Q16, [b], #16` and `STR Q16` to the chunk; last partial chunk byte by byte into a zeroed chunk; chunks linked as they are filled | the same with `movdqu` | the same block; per whole chunk 16 bytes moved in units of the lane width; last partial chunk byte by byte |

NEON's `LDR Q`/`STR Q` and SSE2's `movdqu` take any address, so no alignment is assumed anywhere on those targets.
The three stores of `load_list` overlap on purpose: each is a whole 16-byte store, and the 48-byte block gives every
one of them room whatever the cursor is, so the load has no loop and no byte moves.

PIE alignment. The chip's 128-bit load (`EE.VLD.128.IP`) and store (`EE.VST.128.IP`) force the address down to a
16-byte boundary, and its unaligned load sequence reads the two aligned blocks around the address, which may lie
outside the buffer. Neither an element of a buffer nor a position in a list is 16-byte aligned by construction. A
vector value is 16 bytes of memory in this version, so on the ESP32-S3 a load from a buffer or list and a store to a
buffer are moves between the two memories, in units of the lane width (`l32i`/`s32i`, `l16ui`/`s16i`, `l8ui`/`s8i`: an
element is aligned to its own size), or a byte at a time where a list position may be at any byte. No 128-bit load
or store is emitted on an address that may be unaligned; the only 128-bit store emitted remains the one to a result
block, which is a frame allocation and 16-byte aligned. The vector instructions then work on the loaded value as
every other `pie_` function does. Using the aligned instructions where the address is tested and found aligned is
listed in §10.

### 12.6 Examples

These are written to the surface as this note defines it and have not been through a compiler. `n` is a multiple of
the lane count in the buffer examples; a remainder is handled by the scalar built-ins.

Summing a buffer with vector adds:

```
fn sum_from(b: buf(L, normal, int32, N), i: int64, n: int64, acc: neon_int32x4) -> neon_int32x4 {
    case i >= n of {
        true -> acc;
        false -> {
            next: neon_int32x4 <- sequence proc[mem(normal)]
                v: neon_int32x4 <- neon_load_buffer_int32x4(b, i)
            produces
                pure neon_add_int32x4(acc, v)
            end;
            sum_from(b, i + 4, n, next)
        }
    }
}

fn sum(b: buf(L, normal, int32, N), n: int64) -> int32 {
    s: neon_int32x4 <- sum_from(b, 0, n, neon_broadcast_int32x4(0));
    neon_extract_int32x4(s, 0) + neon_extract_int32x4(s, 1) + neon_extract_int32x4(s, 2) + neon_extract_int32x4(s, 3)
}
```

Adding two buffers into a third:

```
fn add_into(a: buf(L, normal, int32, N), b: buf(L, normal, int32, N), out: buf(L, normal, int32, N), i: int64, n: int64) -> int64 {
    case i >= n of {
        true -> n;
        false -> {
            _: atom <- sequence proc[mem(normal)]
                va: neon_int32x4 <- neon_load_buffer_int32x4(a, i);
                vb: neon_int32x4 <- neon_load_buffer_int32x4(b, i);
                done: atom <- neon_store_buffer_int32x4(out, i, neon_add_int32x4(va, vb))
            produces
                pure done
            end;
            add_into(a, b, out, i + 4, n)
        }
    }
}
```

Mapping a list to a new list (every element doubled). `out` has room for the list's length rounded up to a whole
vector; the lanes past the end of the list are zeros from `load_list` and are not taken by `to_list`:

```
fn double_into(xs: List[int32, mem(normal)], out: buf(L, normal, int32, N), i: int64) -> int64 {
    case xs.is_nil of {
        true -> i;
        false -> {
            rest: List[int32, mem(normal)] <- sequence proc[mem(normal)]
                v: neon_int32x4 <- neon_load_list_int32x4(xs);
                _: atom <- neon_store_buffer_int32x4(out, i, neon_add_int32x4(v, v));
                r: List[int32, mem(normal)] <- neon_drop_list_int32x4(xs)
            produces
                pure r
            end;
            double_into(rest, out, i + 4)
        }
    }
}

fn doubled(xs: List[int32, mem(normal)], out: buf(L, normal, int32, N)) -> List[int32, mem(normal)] {
    sequence proc[mem(normal)]
        n: int64 <- length[int32, mem(normal)](xs);
        _: int64 <- double_into(xs, out, 0);
        ys: List[int32, mem(normal)] <- neon_to_list_int32x4(out, n)
    produces
        pure ys
    end
}
```

## 13. A vector inside another type

| Where | State | Why |
| --- | --- | --- |
| The element type of a list (`List[neon_int32x4, mem(S)]`) | Refused on purpose, E2228 | A list holds a tuple or record element as one pointer per element, so it would be a list of pointers to 16-byte blocks and not packed lanes. The packed form is a list of the lane type, loaded and stored a vector at a time (§12). The message says so and names the `load_list` function to use. |
| A tuple element, a record field (nested too), and so actor state and a message | Not yet implemented, E2228 | See below. |
| A variant of a sum type | Not offered in this version, E2228 | It does not fall out of the tuple and record work: a sum's layout is decided by its variants' shapes. |
| A function type (a function value that takes or returns a vector) | Not offered in this version, E2228 | The call through a function value takes its convention from the type text. |

What a vector in a tuple or record needs, as far as it was established by reading (2026-12-26). It was not implemented
in this pass, because the remaining unknowns produce wrong memory layouts rather than compile errors and could not be
closed without building.

- In the emitters a tuple element and a record field are one word each, and a nested tuple is held as a pointer to
  it. After the lowering a vector element is exactly a nested pair, and the lowering pass already rewrites a vector
  name wherever it stands inside a type text (it works by whole names), so the emitters would see a consistent type.
- The open part is the SIR generator, which decides shapes from type text while the type is still the vector's name:
  tuple decomposition (`tuple_decompose` writes the type of a nested tuple element with an extra pair of
  parentheses, which a vector name would not get), tuple-pattern bindings, the `(`-prefixed tests in
  `terms_sequence_lowering`, `terms_tuple_lowering`, `terms_case_lowering` and `terms_helpers`. Each must treat a
  vector name as it treats a nested pair, or the lowering must run before SIR generation, in which case the type
  texts SIR generation takes from other units' declarations and from its own inference must be lowered at the same
  point, and E2228 must move in front of it.
- Messages and actor state copy a value by its type text, so a nested pair is copied by value; that part follows
  once the type text is right. It was not verified in the runtimes' copiers.
- Transports: a vector type belongs to one chip family, so a message type that contains one must be refused where
  a message can cross to another machine (carrier links and wire formats). Not written.
- Equality: `==` on a tuple or record that contains a vector should be refused with a clear message, as `==` on a
  vector has no instruction; `equal` and `extract` compare lanes. Not written.

## 14. Register forms: fused functions and whole-loop functions (designed 2026-12-26; not implemented)

The value-producing functions of §5 and §12 hold every vector as 16 bytes of memory, so each one costs a load and a
store beside its instruction. Two further kinds keep the lanes in vector registers. They are named differently, so the
programmer picks. Nothing in this section is written in the compiler yet; §14.5 says what the implementation needs.

| Kind | Use it when | Shape |
| --- | --- | --- |
| Value-producing (§5, §12) | a vector is needed as data: bound, passed, returned, inspected a lane at a time | `neon_add_int32x4(a, b)` |
| Fused | one operation over memory, at chosen positions | `neon_add_buffers_int32x4(out, oi, a, ai, b, bi)` |
| Whole-loop | speed over a block: a chain of operations on every vector of a buffer | `neon_map_buffer_int8x16(out, src, n, f)` |

### 14.1 Fused functions

`<set>_<operation>_buffers_<lanes>(out, oi, a, ai, b, bi)` for the two-operand operations the set has for that lane type
(add, subtract, multiply, and, or, xor, andnot on SSE2, equal, greater, min, max, saturating_add, saturating_subtract),
and `<set>_not_buffers_<lanes>(out, oi, a, ai)`. The inventory is exactly that of §5: a function exists where its
value-producing twin exists. `out`, `a` and `b` are buffers or views whose element type is the lane type; the indexes
are `int64`. The result is `atom`, as `write_buf`. Effect: `mem(S)` of each buffer's space. Atomic and device buffers
are refused as in §12.

Semantics: lanes of `a` from element `ai`, lanes of `b` from element `bi`, the one instruction, the result to `out` from
element `oi`. All three ranges are checked (the rule of §12.1) before anything is written; a failure is the
out-of-range path of `read_buf`. `out` may be `a` or `b`: both operands are loaded before the store, so any overlap,
whole or partial, gives the result of the operands as they were.

Emitted: the bounds checks; two loads into scratch vector registers (V16, V17; xmm8, xmm9; q1, q2); the instruction; one
store. No frame allocation and no call, so nothing is live in a vector register across anything. On PIE the loads and
the store are the lane-width moves of §12.5 between the buffers and a 16-byte aligned frame slot pair, unless all three
addresses are tested and found 16-byte aligned, in which case `EE.VLD.128.IP` and `EE.VST.128.IP` are used.

### 14.2 Whole-loop functions

```
<set>_map_buffer_<lanes>(out, src, n, f)        f: fn(v) -> vector          returns int64
<set>_map2_buffer_<lanes>(out, a, b, n, f)      f: fn(x, y) -> vector       returns int64
<set>_reduce_buffer_<lanes>(src, n, init, f)    f: fn(acc, v) -> vector     returns the vector
```

The loop is generated code: for each whole vector of the first `n` elements, the lanes are loaded into a register, the
kernel `f` runs with every value in a vector register, and the result is stored (map, map2) or kept as the next `acc`
(reduce). No Silica recursion, no frame block, no call inside the loop.

- **Tail.** The loop processes `n / lanes` whole vectors and the function returns the number of elements processed,
  `n - n % lanes`. The elements after that are neither read nor written. The caller finishes them with the scalar
  built-ins, or with one more step at `n - lanes` when `n >= lanes`. This is exact, touches nothing outside the first
  `n` elements, and never applies the kernel twice to an element. `reduce_buffer` returns the accumulator vector; the
  processed count is `n - n % lanes` by the same rule.
- **Bounds.** `0 <= n <= count` of every buffer, checked once before the loop, else the out-of-range path.
- **Overlap.** `out` may be the same buffer or view as a source: each vector is loaded before it is stored at the same
  index. Two different views of one buffer that overlap partly are refused at run time by the distance test `copy_buf`
  already makes (the out-of-range path), because a later vector would read what an earlier one stored.
- **Element types.** `out` and the sources have the lane type of the name. No function changes a lane type (a
  comparison returns its operands' type), so the kernel's parameter and result types are the vector type of the name.
- **Effects.** `mem(S)` of each buffer. Atomic and device buffers are refused.

The kernel `f` must be visible where the function is called: a function literal, a function of the same module, or an
`inline_fn` of another module, as `fast_map` requires. It may contain only:

- its parameters;
- direct vector functions of the same set and lane type that have two vector operands or one (`not`), applied to
  parameters, constants and each other;
- `select` on NEON;
- constants: `<set>_broadcast_<lanes>(c)` where `c` is a literal, or a scalar parameter or binding of the enclosing
  function (a captured scalar). Every constant is loaded into a register once, before the loop;
- bindings of the above.

Anything else is a compile error that names the operation and says what is allowed: a call that cannot be seen
through, a scalar operation, a function of another set or lane type, a memory function, `extract`, `insert`, a
captured vector (bind it outside and pass its lanes as a scalar constant, or use `reduce_buffer`'s `init`). The code is
E4059, the code of `fast_map`'s kernel errors, with the wording
`<function>: the kernel uses '<operation>', which is not allowed in a whole-loop kernel: a kernel is built from <set> vector functions of <lanes> on its parameters and on <set>_broadcast_<lanes> constants`.
Each kernel step is the instruction the programmer named: `neon_add` is `ADD`, `neon_saturating_add` is `SQADD`,
`sse2_min_uint8x16` is `PMINUB`, `pie_add` is `EE.VADDS`. Nothing is chosen by the compiler and nothing is synthesised.

### 14.3 What the loop is

Registers: the kernel is a postfix program over a register stack, as `fast_map`'s is (`sir_inline` `kern_*`), on V16 up
(NEON), xmm8 up (SSE2: xmm8 to xmm15 are saved in a frame block before the loop and restored after it, as the
`fast_map` lowering does), q1 up (PIE: q0 is the runtime's, and the depth limit is that of the `fast_map` lowering,
with E2220 for a kernel too deep for the chip's registers). Constants take the registers above the stack limit.

```
    bounds checks, overlap test
    constants into their registers
    count = n / lanes;  if count = 0 goto done
loop:
    load 16 bytes of src (and of b) at the cursor
    the kernel's instructions, in order
    store 16 bytes to out at the cursor
    advance the cursors; count - 1; if count != 0 goto loop
done:
    result = n - n % lanes
```

NEON uses `LDR Q` with post-index and `STR Q` with post-index; SSE2 `movdqu`. On PIE alignment is tested once before
the loop: when every buffer address is 16-byte aligned (the element addresses then stay aligned, a vector being 16
bytes), the loop uses `EE.VLD.128.IP` and `EE.VST.128.IP` with post-increment; otherwise it uses the lane-width moves
of §12.5 through a 16-byte aligned frame slot. No aligned access is emitted on an address that was not tested.

Projection for `x * 3 + 1` on `int8x16`, per 16 elements, NEON: `LDR Q` + `MUL` + `ADD` + `STR Q` + count and branch =
6 instructions. `fast_map`'s loop for the same kernel does one load, the same two operations and one store per chunk,
plus the chunk link, claim and cursor bookkeeping of a list (about 10 more instructions per chunk and a 32-byte chunk
per 16 elements). The buffer loop should therefore run at roughly the memory-bandwidth limit for large buffers, with
half the memory traffic of the list form. This is a projection from the designed loop, not a measurement.

### 14.4 Example, in the buffer syntax the trials use

```
fn times3_plus1(n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_map_buffer_int8x16(out, src, n, fn(v: neon_int8x16) -> neon_int8x16 {
            neon_add_int8x16(neon_multiply_int8x16(v, neon_broadcast_int8x16(3)), neon_broadcast_int8x16(1))
        })
    produces
        pure done
    end
}
```

The caller finishes elements `done` to `n - 1` with `read_buf` and `write_buf`.

### 14.5 What the implementation needs

- The builtin machinery these functions share with the saturating builtins takes at most three arguments. The fused
  functions take four or six and the whole-loop functions four or five, one of them a function. They need their own
  call checking and lowering (as `fast_map` has in the list primitives), not the three-argument path.
- The kernel pass: a sibling of `sir_inline`'s map-kernel pass that sees through the visible function and writes a
  postfix kernel whose tokens are the vector functions' own names, constants as `c<lexeme>` or as captured-scalar
  slots, and rejects everything else with E4059.
- Each lowering emitter: the loop of §14.3 with a token-to-instruction step that reuses the first slice's
  `binary_instruction` tables, and the fused sequences of §14.1.
- The effect rule: `mem(S)` of every buffer argument, not only the first (`copy_buf` has the two-buffer form).
- E2220 for a target without the set is unchanged: the prim carries the function's name.
