---
title: Direct vector functions
layout: default
permalink: /direct-vector-functions/
---

# Direct vector functions

**Calling a chip's vector instructions yourself: one function, one instruction, 16, 8, 4 or 2 lanes at a time**

Copyright © 2026 Lee Scott Barney

A vector instruction does the same operation on several values at once. A 128-bit register holds sixteen 8-bit values, eight 16-bit values, four 32-bit values or two 64-bit values, and one instruction adds, compares or combines all of them. A **direct vector function** is a Silica function that stands for exactly one such instruction. `neon_add_int32x4(a, b)` is one NEON `ADD` on four `int32` lanes; `sse2_saturating_add_uint8x16(a, b)` is one SSE2 `PADDUSB` on sixteen `uint8` lanes; `pie_min_int16x8(a, b)` is one ESP32-S3 `EE.VMIN.S16` on eight `int16` lanes.

This page says when to use them, what they are good for today, and how to write programs that use them. The normative text is the [language specification](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/silica-specification.md) §4.7 and §21.2; the reasons for each choice are in [direct_vector_functions_design.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/direct_vector_functions_design.md). **Status:** the first slice is written and not yet verified by trials (the trials are written: `trials/neon_vector_addition`, `trials/sse2_vector_addition`, `trials/pie_vector_addition`). Every code block below is also a trial in the suite of its instruction set, named `<set>_doc_example_<topic>`, so the page cannot show code that does not build once those suites pass.

## When to use them, and when not to

**Prefer `fast_map`, `fast_filter` and `fast_reduce`.** They are the same on every target, they choose the instructions themselves, and the program that uses them runs on every compiler that has a vector lowering. See [Mapping a list]({{ '/learn-silica/' | relative_url }}#mapping-a-list-fast_map-and-map).

**Reach for a direct function** when you need an exact instruction or a combination the fast forms cannot express: a saturating add, an unsigned minimum, a blend of two vectors by a mask, a compare that yields a mask you then use. The price is that the code is tied to one chip family. A program that calls a `neon_` function is rejected with E2220 by the x86-64 and ESP32-S3 compilers, and the other way round (see "Keeping chip-specific code in one place").

## The names

```
<set>_<operation>_<lane type>x<lane count>        neon_add_int32x4(a, b)
```

| Set | Chip | Compilers |
| --- | --- | --- |
| `neon_` | AArch64 Advanced SIMD | `apple_silicon_mac`, `linux_aarch64` |
| `sse2_` | x86-64 SSE2 | `linux_x86_64` |
| `pie_` | ESP32-S3 Processor Instruction Extensions | `ESP32-S3_raw` |

Operations: `add`, `subtract`, `multiply`, `and`, `or`, `xor`, `not`, `andnot` (SSE2 only), `equal`, `greater`, `min`, `max`, `saturating_add`, `saturating_subtract`, `select` (NEON only), `broadcast`, `insert`, `extract`. Lane types: `int8x16`, `int16x8`, `int32x4`, `int64x2` and the `uint` forms on NEON and SSE2; `int8x16`, `int16x8` and `int32x4` on PIE. A vector value has the type `<set>_<lane type>x<lane count>`, for example `neon_int32x4`. A function exists only where the chip has that one instruction: `sse2_multiply_int32x4` is E2234, because SSE2 has no 32-bit multiply. The complete inventory is in specification §21.2. Nothing is ever built from other instructions and nothing falls back to scalar code.

Direct functions need no effect and can be called anywhere.

## Getting values in and out

A vector is made from lane values and read back one lane at a time:

- `neon_broadcast_int32x4(7)` is a vector with 7 in every lane.
- `neon_insert_int32x4(v, 2, 9)` is `v` with lane 2 replaced by 9. The index must be an integer literal (E2229 otherwise).
- `neon_extract_int32x4(v, 2)` is lane 2 as an `int32`.

**Lane 0 is the lowest lane.** `insert(insert(insert(broadcast(1), 1, 2), 2, 3), 3, 4)` on `int32x4` has lanes 1, 2, 3, 4, and `extract(v, 0)` is 1.

Be clear about what this means today: **loading a vector from memory and storing one are not yet implemented**, and neither are vector literals. A vector is built lane by lane, so building one costs about as much as the arithmetic you do with it, and a program that builds a vector, adds once and reads one lane gains nothing over scalar code. The first version is good for learning the instructions, for exact behaviours (saturation, unsigned minimum, mask blends) on a handful of values, for trials that pin down what each instruction does, and as the base the loads and stores will be added to. For long lists use `fast_map`, which loads 16 bytes at a time itself.

A comparison returns a vector of its operands' own type, each lane all ones (`-1` in a signed lane, the largest value in an unsigned lane) where the comparison holds and zero where it does not. There is no separate mask type; the result goes into `and`, `or`, `xor`, `not`, `andnot` or `select`.

The examples print a vector with a small helper such as `show_int16x8` (it prints the eight lanes through `extract`, then a newline); it is in each trial.

## What they are for

### Mixing two blocks of audio without wrap-around

**The problem.** Two blocks of 16-bit samples are added together. A plain add wraps: 20000 + 20000 becomes -25536, a loud click. Saturating, the sum stops at 32767.

NEON, with the two input blocks (eight lanes each; lanes 4 to 7 keep the broadcast value):

```silica
fn mix(a: neon_int16x8, b: neon_int16x8) -> neon_int16x8 {
    neon_saturating_add_int16x8(a, b)
}

fn block_a() -> neon_int16x8 {
    neon_insert_int16x8(neon_insert_int16x8(neon_insert_int16x8(neon_broadcast_int16x8(1000), 1, 20000), 2, 30000), 3, 32767)
}

fn block_b() -> neon_int16x8 {
    neon_insert_int16x8(neon_insert_int16x8(neon_insert_int16x8(neon_broadcast_int16x8(500), 1, 20000), 2, 5000), 3, 1)
}
```

On SSE2 only the function changes: `sse2_saturating_add_int16x8`. On the ESP32-S3 it is `pie_add_int16x8`, because the chip's add **is** the saturating add:

**SSE2 (`linux_x86_64`)**

```silica
fn mix(a: sse2_int16x8, b: sse2_int16x8) -> sse2_int16x8 {
    sse2_saturating_add_int16x8(a, b)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn mix(a: pie_int16x8, b: pie_int16x8) -> pie_int16x8 {
    pie_add_int16x8(a, b)
}
```

**What each line does.** `mix` is one instruction on all eight samples. `block_a` and `block_b` build the inputs: `broadcast` fills every lane, each `insert` replaces one lane (index 1, 2, 3 and so on).

**The result**, the same on all three chips:

```
1500 32767 32767 32767 1500 1500 1500 1500
```

Lane 0 is 1000 + 500 = 1500; lanes 1, 2 and 3 would overflow `int16` and stop at 32767; lanes 4 to 7 are 1500 again.

### Brightening or thresholding a row of 8-bit pixels

**The problem.** A row of sixteen pixels, each 0 to 255. Add 100 to every pixel without wrapping (255 + 100 must stay 255, not become 99), then force every pixel above 150 to full white.

On NEON `greater` compares unsigned lanes:

```silica
fn brighten(row: neon_uint8x16) -> neon_uint8x16 {
    neon_saturating_add_uint8x16(row, neon_broadcast_uint8x16(100))
}

fn whiten_above(row: neon_uint8x16) -> neon_uint8x16 {
    neon_or_uint8x16(row, neon_greater_uint8x16(row, neon_broadcast_uint8x16(150)))
}
```

SSE2 has no unsigned compare and its `greater` is signed, so the test "at or above 151" is written with `max` and `equal`: `max(row, 151)` equals `row` exactly where `row` is at least 151.

```silica
fn brighten(row: sse2_uint8x16) -> sse2_uint8x16 {
    sse2_saturating_add_uint8x16(row, sse2_broadcast_uint8x16(100))
}

fn whiten_above(row: sse2_uint8x16) -> sse2_uint8x16 {
    sse2_or_uint8x16(row, sse2_equal_uint8x16(sse2_max_uint8x16(row, sse2_broadcast_uint8x16(151)), row))
}
```

The ESP32-S3's vector instructions have signed lanes only in this version, so this example has no PIE form.

**What each line does.** `brighten` is one saturating add of a broadcast 100. `whiten_above` builds a mask (`255` where the pixel qualifies, `0` elsewhere) and `or`s it into the row: an `or` with all ones gives 255, an `or` with zero changes nothing. The input row is `10 100 156 200 255 0 10 10 10 10 10 10 10 10 10 10`.

**The results**, the same on NEON and SSE2:

```
brighten:      110 200 255 255 255 100 110 110 110 110 110 110 110 110 110 110
whiten_above:  10 100 255 255 255 0 10 10 10 10 10 10 10 10 10 10
```

### Clamping sensor readings to a range

**The problem.** Eight 16-bit readings must lie between 0 and 1023, a 10-bit converter's range. Clamp is `max(low, min(v, high))`.

**NEON (`apple_silicon_mac`, `linux_aarch64`)**

```silica
fn clamp(v: neon_int16x8, low: neon_int16x8, high: neon_int16x8) -> neon_int16x8 {
    neon_max_int16x8(low, neon_min_int16x8(v, high))
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn clamp(v: sse2_int16x8, low: sse2_int16x8, high: sse2_int16x8) -> sse2_int16x8 {
    sse2_max_int16x8(low, sse2_min_int16x8(v, high))
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn clamp(v: pie_int16x8, low: pie_int16x8, high: pie_int16x8) -> pie_int16x8 {
    pie_max_int16x8(low, pie_min_int16x8(v, high))
}
```

The `min` and `max` of 16-bit signed lanes exist on all three chips. The readings are `500, -300, 1500, 4000, 0, 500, 500, 500`; `clamp` is called as `clamp(readings(), neon_broadcast_int16x8(0), neon_broadcast_int16x8(1023))`.

**The result**, the same on all three chips:

```
500 0 1023 1023 0 500 500 500
```

### Comparing two blocks of bytes and counting the matches

**The problem.** Compare two 16-byte blocks. Which bytes are equal, and how many?

`equal` gives `-1` in each lane that matches and 0 elsewhere. `and` with a broadcast 1 turns that into 1 or 0, which can be added up lane by lane through `extract`.

**NEON (`apple_silicon_mac`, `linux_aarch64`)**

```silica
fn match_flags(a: neon_int8x16, b: neon_int8x16) -> neon_int8x16 {
    neon_and_int8x16(neon_equal_int8x16(a, b), neon_broadcast_int8x16(1))
}

fn match_count(a: neon_int8x16, b: neon_int8x16) -> int8 {
    f: neon_int8x16 <- match_flags(a, b);
    neon_extract_int8x16(f, 0) + neon_extract_int8x16(f, 1) + neon_extract_int8x16(f, 2) + neon_extract_int8x16(f, 3) + neon_extract_int8x16(f, 4) + neon_extract_int8x16(f, 5) + neon_extract_int8x16(f, 6) + neon_extract_int8x16(f, 7) + neon_extract_int8x16(f, 8) + neon_extract_int8x16(f, 9) + neon_extract_int8x16(f, 10) + neon_extract_int8x16(f, 11) + neon_extract_int8x16(f, 12) + neon_extract_int8x16(f, 13) + neon_extract_int8x16(f, 14) + neon_extract_int8x16(f, 15)
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn match_flags(a: sse2_int8x16, b: sse2_int8x16) -> sse2_int8x16 {
    sse2_and_int8x16(sse2_equal_int8x16(a, b), sse2_broadcast_int8x16(1))
}

fn match_count(a: sse2_int8x16, b: sse2_int8x16) -> int8 {
    f: sse2_int8x16 <- match_flags(a, b);
    sse2_extract_int8x16(f, 0) + sse2_extract_int8x16(f, 1) + sse2_extract_int8x16(f, 2) + sse2_extract_int8x16(f, 3) + sse2_extract_int8x16(f, 4) + sse2_extract_int8x16(f, 5) + sse2_extract_int8x16(f, 6) + sse2_extract_int8x16(f, 7) + sse2_extract_int8x16(f, 8) + sse2_extract_int8x16(f, 9) + sse2_extract_int8x16(f, 10) + sse2_extract_int8x16(f, 11) + sse2_extract_int8x16(f, 12) + sse2_extract_int8x16(f, 13) + sse2_extract_int8x16(f, 14) + sse2_extract_int8x16(f, 15)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn match_flags(a: pie_int8x16, b: pie_int8x16) -> pie_int8x16 {
    pie_and_int8x16(pie_equal_int8x16(a, b), pie_broadcast_int8x16(1))
}

fn match_count(a: pie_int8x16, b: pie_int8x16) -> int8 {
    f: pie_int8x16 <- match_flags(a, b);
    pie_extract_int8x16(f, 0) + pie_extract_int8x16(f, 1) + pie_extract_int8x16(f, 2) + pie_extract_int8x16(f, 3) + pie_extract_int8x16(f, 4) + pie_extract_int8x16(f, 5) + pie_extract_int8x16(f, 6) + pie_extract_int8x16(f, 7) + pie_extract_int8x16(f, 8) + pie_extract_int8x16(f, 9) + pie_extract_int8x16(f, 10) + pie_extract_int8x16(f, 11) + pie_extract_int8x16(f, 12) + pie_extract_int8x16(f, 13) + pie_extract_int8x16(f, 14) + pie_extract_int8x16(f, 15)
}
```

The first block is `0 1 2 ... 15`; the second is the same with lanes 4 and 7 changed to 9. `match_flags` is one compare and one `and`; `match_count` adds the sixteen flags in an `int8`, which cannot overflow (the sum is at most 16).

**The results**, the same on all three chips:

```
match_flags:  1 1 1 1 0 1 1 0 1 1 1 1 1 1 1 1
match_count:  14
```

### Choosing per lane between two values by a mask

**The problem.** Four 32-bit values. Replace every value above 2 by 100 and keep the others.

On NEON `select(mask, a, b)` takes each bit from `a` where the mask bit is 1 and from `b` where it is 0, in one instruction:

```silica
fn limit_above(v: neon_int32x4, threshold: neon_int32x4) -> neon_int32x4 {
    m: neon_int32x4 <- neon_greater_int32x4(v, threshold);
    neon_select_int32x4(m, neon_broadcast_int32x4(100), v)
}
```

SSE2 has no select. The same blend is `(mask and a) or (not mask and b)`, and SSE2's `andnot(x, y)` is `(not x) and y`, one instruction:

```silica
fn limit_above(v: sse2_int32x4, threshold: sse2_int32x4) -> sse2_int32x4 {
    m: sse2_int32x4 <- sse2_greater_int32x4(v, threshold);
    sse2_or_int32x4(sse2_and_int32x4(m, sse2_broadcast_int32x4(100)), sse2_andnot_int32x4(m, v))
}
```

The ESP32-S3 has `not` but no `andnot` and no select:

```silica
fn limit_above(v: pie_int32x4, threshold: pie_int32x4) -> pie_int32x4 {
    m: pie_int32x4 <- pie_greater_int32x4(v, threshold);
    pie_or_int32x4(pie_and_int32x4(m, pie_broadcast_int32x4(100)), pie_and_int32x4(pie_not_int32x4(m), v))
}
```

The values are `1 2 300 400` and the threshold is 2, so the mask is `0 0 -1 -1`. **The result**, the same on all three chips:

```
1 2 100 100
```

### A checksum-style xor fold

**The problem.** Fold three blocks of four 32-bit words into one by `xor`, then fold the four lanes of the result into one 32-bit checksum.

**NEON (`apple_silicon_mac`, `linux_aarch64`)**

```silica
fn fold3(a: neon_uint32x4, b: neon_uint32x4, c: neon_uint32x4) -> neon_uint32x4 {
    neon_xor_uint32x4(neon_xor_uint32x4(a, b), c)
}

fn checksum(v: neon_uint32x4) -> uint32 {
    neon_extract_uint32x4(v, 0) bxor neon_extract_uint32x4(v, 1) bxor neon_extract_uint32x4(v, 2) bxor neon_extract_uint32x4(v, 3)
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn fold3(a: sse2_uint32x4, b: sse2_uint32x4, c: sse2_uint32x4) -> sse2_uint32x4 {
    sse2_xor_uint32x4(sse2_xor_uint32x4(a, b), c)
}

fn checksum(v: sse2_uint32x4) -> uint32 {
    sse2_extract_uint32x4(v, 0) bxor sse2_extract_uint32x4(v, 1) bxor sse2_extract_uint32x4(v, 2) bxor sse2_extract_uint32x4(v, 3)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn fold3(a: pie_int32x4, b: pie_int32x4, c: pie_int32x4) -> pie_int32x4 {
    pie_xor_int32x4(pie_xor_int32x4(a, b), c)
}

fn checksum(v: pie_int32x4) -> int32 {
    pie_extract_int32x4(pie_xor_int32x4(pie_xor_int32x4(pie_broadcast_int32x4(pie_extract_int32x4(v, 0)), pie_broadcast_int32x4(pie_extract_int32x4(v, 1))), pie_xor_int32x4(pie_broadcast_int32x4(pie_extract_int32x4(v, 2)), pie_broadcast_int32x4(pie_extract_int32x4(v, 3)))), 0)
}
```

`fold3` is two `xor` instructions on four lanes. On NEON and SSE2 the lanes are unsigned (`uint32x4`), because the scalar `bxor` takes operands of one unsigned type (E2003 on a signed one), and `checksum` reads the four lanes through `extract` and combines them with `bxor`. The ESP32-S3 has signed lanes only, so there `checksum` broadcasts each extracted lane and folds them with the vector `xor`, then reads lane 0. The blocks are `1 2 4 8`, `16 32 64 128` and `255 255 3 7`.

**The results**, the same on all three chips:

```
fold3:     238 221 71 143
checksum:  251
```

## Saturation on the ESP32-S3

`neon_add` and `sse2_add` wrap: 100 + 100 in an `int8` lane is -56. The ESP32-S3's vector add and subtract are the saturating forms and it has no wrapping add, so **`pie_add` and `pie_subtract` saturate**: 100 + 100 in an `int8` lane is 127, and -100 - 100 is -128. There is no `pie_saturating_add`; it would be a second name for the same instruction. A program that needs the wrapped result on the ESP32-S3 has to use the scalar `+` on one lane at a time. Code that must give the same answer on every chip should use values that cannot overflow, or use the saturating forms on NEON and SSE2 and `pie_add` on the ESP32-S3, as the audio example does.

## Where a vector may live

A vector can be bound to a name, passed as an argument to a function of your program, returned from a function, and be the result of a `case` arm or a block. A vector type inside a tuple, a record field, a list, a sum or a function type is E2228, so a vector cannot be actor state or part of a message, and two vectors cannot be compared with `==` (use `equal` and `extract`). A vector is a 16-byte block in the frame of the function that made it, so it is still there after a call or a print.

## Keeping chip-specific code in one place

A program that calls `neon_` functions cannot be compiled by the x86-64 or ESP32-S3 compiler, and the compiler says so, before it writes any assembly:

```
module 'mixer', function 'mix': the vector function 'neon_saturating_add_int16x8' cannot be compiled for linux_x86_64: neon_saturating_add_int16x8 is a NEON function and this compiler's instruction set is SSE2. NEON functions compile for apple_silicon_mac and linux_aarch64. A vector function is never lowered to another instruction set or to scalar code
```

So keep the vector code in one module per instruction set, with functions of your own that have the same names and the same types, and choose the module in one place, the `use` line of the module that calls them: `mixer_neon`, `mixer_sse2` and `mixer_pie`, each exporting `mix`. The rest of the program calls `mix` and never sees a `neon_` name. The error above is also what you see if the wrong module is chosen for a chip, and `STM32-L476RG_raw` (no vector unit) and `x86_64-pc_uefi` (no lowering yet) reject every vector function, so a program for them has a fourth module with a plain scalar `mix`.

| Compiler | `neon_` | `sse2_` | `pie_` |
| --- | --- | --- | --- |
| `apple_silicon_mac`, `linux_aarch64` | accepted | E2220 | E2220 |
| `linux_x86_64` | E2220 | accepted | E2220 |
| `ESP32-S3_raw` | E2220 | E2220 | accepted |
| `STM32-L476RG_raw`, `x86_64-pc_uefi` | E2220 | E2220 | E2220 |

## Errors you will meet

| Code | Cause |
| --- | --- |
| E2003, E2005 | A wrong operand type (a `neon_int16x8` given to `neon_add_int32x4`) or a wrong number of arguments. |
| E2220 | The function belongs to an instruction set the compiler does not have (above). |
| E2228 | A vector type inside a tuple, record, list, sum or function type. |
| E2229 | The lane index of `insert` or `extract` is not an integer literal from 0 to the last lane. |
| E2234 | The name looks like a vector function but the chip has no such instruction or no such lanes (`sse2_multiply_int32x4`, `pie_add_int64x2`). |

## Not yet implemented

- AVX2 functions and 256-bit vectors; AVX-512 functions, 512-bit vectors and mask registers (each waits on its own compiler for chips that have it).
- SVE (waits on the Apple Silicon M4-and-later compiler).
- SSE2 vector functions on `x86_64-pc_uefi`.
- Floating-point lanes (`float32x4`, `float64x2`) and, on the ESP32-S3, unsigned lanes.
- Loading a vector from memory and storing it, and vector literals. Until these exist, a vector is built lane by lane.
- Vectors inside records, tuples, lists, actor state and messages.
- Vectors kept in vector registers between operations (today each value is a 16-byte block in the frame, so every function loads and stores).
- Further instructions: shifts, widening and narrowing, pairwise adds, shuffles, absolute value, negate and others.

Specification §4.7 and §21.2 list the same items.
