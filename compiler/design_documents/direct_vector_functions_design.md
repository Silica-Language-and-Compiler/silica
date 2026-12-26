# Direct vector functions

Status: first slice written, not yet built or run. Decided 2026-12-26 (ROADMAP chunk 13; target_platform_packs_design.md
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

Not in the first slice: a vector literal, a constructor from all lane values at once, and loading from and storing to
memory (a list's 16-byte chunks, a `buf`, a region). Loading and storing need a decision on which memory a vector may
be read from, and with which bounds and alignment rules; nothing here depends on that decision.

## 7. Where a vector value may live, and how it is represented

In the first slice a vector value may be:

- bound to a name,
- passed as an argument to a function of the program,
- returned from a function of the program,
- the result of a `case` arm or a block.

A vector type inside another type is rejected with E2228: a tuple element, a record field, a list element, a sum's
variant, a function type. So a vector cannot be actor state, and it cannot be part of a message. Sending a bare vector
as a message, and comparing two vectors with `==`, are not part of the slice and have no trial; use `equal` and
`extract`.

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
| Loading a vector from and storing it to memory (list chunks, `buf`, regions); vector literals; a constructor from all lanes | Not yet implemented. Needs the decision of §6. |
| Vectors in records, tuples, lists, actor state and messages | Not yet implemented: rejected with E2228. |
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
