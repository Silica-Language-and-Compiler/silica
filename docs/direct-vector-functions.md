---
title: Direct vector functions
layout: default
permalink: /direct-vector-functions/
---

# Direct vector functions

**Calling a chip's vector instructions yourself: one function, one instruction, 16, 8, 4 or 2 lanes at a time**

Copyright © 2026 Lee Scott Barney

A vector instruction does the same operation on several values at once. A 128-bit register holds sixteen 8-bit values, eight 16-bit values, four 32-bit values or two 64-bit values, and one instruction adds, compares or combines all of them. A **direct vector function** is a Silica function that stands for exactly one such instruction. `neon_ram_add_int32x4(a, b)` is one NEON `ADD` on four `int32` lanes; `sse2_ram_saturating_add_uint8x16(a, b)` is one SSE2 `PADDUSB` on sixteen `uint8` lanes; `pie_ram_min_int16x8(a, b)` is one ESP32-S3 `EE.VMIN.S16` on eight `int16` lanes.

This page says when to use them, what they are good for, and how to write programs that use them. The recommended way is to work through data in memory, a vector at a time ("Working through data in memory"); the lane-by-lane examples after it show what each instruction does. The normative text is the [language specification](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/silica-specification.md) §4.7 and §21.2; the reasons for each choice are in [direct_vector_functions_design.md](https://github.com/Silica-Language-and-Compiler/silica/blob/main/compiler/design_documents/direct_vector_functions_design.md). **Status:** implemented and verified by trials. The suites pass on Apple silicon (NEON), Linux ARM64 (NEON), Linux x86-64 (SSE2) and real ESP32-S3 boards (PIE): `trials/neon_vector_addition`, `trials/sse2_vector_addition`, `trials/pie_vector_addition` for the arithmetic, `trials/neon_vector_memory_addition`, `trials/sse2_vector_memory_addition`, `trials/pie_vector_memory_addition` for the memory functions, and `trials/neon_vector_register_addition`, `trials/sse2_vector_register_addition`, `trials/pie_vector_register_addition` for the `register_` forms, with the rejection trials in `trials/error_enforcement_addition`. `x86_64-pc_uefi`, the Nucleo and every other target reject direct vector functions with E2220, which trials also verify. Not implemented: `register_reduce_buffer`, other instruction sets, and the lowering on `x86_64-pc_uefi`. Every code block below is also a trial in the suite of its instruction set, named `<set>_doc_example_<topic>`, so the page cannot show code that does not build.

## Reading the names

Every vector function name carries one marker right after the instruction-set prefix. The marker says where the vector lives while the function works, so the cost is visible in the name:

- **`ram_`**: the vector is a value held in memory. `neon_ram_add_int32x4(a, b)` takes two vector values and returns a vector value; each call may load its operands from memory and store its result back. These are the functions the sections "The names" to "Saturation on the ESP32-S3" describe.
- **`register_`**: the work stays in the vector registers. These are the **whole-loop functions** (`neon_register_map_buffer_int8x16`, `neon_register_map2_buffer_int8x16`), the **fused functions** (`neon_register_add_buffers_int32x4`) and the **kernel operations** (`neon_register_add_int8x16`) you write inside the function a whole-loop function runs. "Whole loops over buffers" and "One operation between buffers" describe them.

The memory functions (`<set>_load_buffer_<lanes>`, `<set>_store_buffer_<lanes>`, `<set>_load_list_<lanes>`, `<set>_drop_list_<lanes>`, `<set>_to_list_<lanes>`) and the vector type names (`neon_int32x4`) carry no marker and keep their names. A bare name such as `neon_add_int8x16` is not a function: the compiler says so (E2234) and names both `neon_ram_add_int8x16` and `neon_register_add_int8x16`. The marker exists so that you can pick the form that matches the cost you want and read that choice back in the code. (The list built-ins `fast_map`, `fast_filter` and `fast_reduce` are a different feature, described below.)

## Choosing between `ram_` and `register_`

There are three ways to use a vector instruction, and the name says which one you are using. Pick by what you need to do with the data.

| You want to | Use | What it costs |
| --- | --- | --- |
| Do work over a block of data: scale it, mix two blocks, threshold it, clamp it, one chain of operations on every vector of a buffer | **`register_` whole-loop functions**: `neon_register_map_buffer_int8x16(out, src, n, f)` and `neon_register_map2_buffer_int8x16(out, a, b, n, f)` | **The fastest form.** The loop is generated code: per 16 bytes one load, your operations on registers, one store and the loop's count and branch. No call, no allocation, no frame block; nothing touches memory but the buffers. |
| Do one operation between buffers at positions you choose | **`register_` fused functions**: `neon_register_add_buffers_int32x4(out, oi, a, ai, b, bi)` | One call: two 16-byte loads, the instruction, one 16-byte store, and three range checks. No frame block and no call to the runtime. Used in a loop of your own, each step also pays your own function call and the range checks. |
| Hold a vector as a value: pass it to a function, return it, keep it in a binding, look at single lanes, or combine a few values outside a loop | **`ram_` functions**: `neon_ram_add_int32x4(a, b)` | Each call loads its operands from memory and stores its result into a new 16-byte block in the frame, so every function costs a load and a store beside its instruction. |

The rule of thumb: **write the loop with `register_`, and reach for `ram_` only when you need the vector itself.** A `ram_` function is the right tool for a constant mask, a lane-by-lane look at what an instruction does, or the last few elements of a block; it is the wrong tool for a loop over a megabyte, because the loop then pays the load and store of every function on every vector. The `register_` forms never give you a vector value: a kernel operation (`neon_register_add_int8x16`) works only inside the function passed to a whole-loop function, and a vector that should live outside a loop is a `ram_` value. The memory functions (`load_buffer`, `store_buffer`, `load_list`, `drop_list`, `to_list`) belong to the `ram_` side: they move data in and out of vector *values*.

(The list built-ins `fast_map`, `fast_filter` and `fast_reduce` are a different feature. `fast_map` lets the compiler pick the instructions, so the same program runs on every target, and it works on lists. The `register_` whole-loop functions let you name the exact instructions, so the program is tied to one chip family, and they work on buffers.)

## Whole loops over buffers

```
<set>_register_map_buffer_<lanes>(out, src, n, f[, values...])      -> int64
<set>_register_map2_buffer_<lanes>(out, a, b, n, f[, values...])    -> int64
```

`f` is the **kernel**: a function that is given one vector (two for `map2`) and returns one vector. The whole-loop function runs it on every whole vector of the first `n` elements of the buffers, in the vector registers, and **returns the number of elements it processed** (`n - n % lanes`). `out`, `src`, `a` and `b` are buffers or buffer views whose element type is the lane type, exactly (E2003 otherwise); `n` is an `int64`. The effect is `mem(S)` of each buffer's space, so the caller is a `sequence proc[mem(normal)]` for ordinary buffers.

### Scale and offset a block of samples

`x * 3 + 1` on every element of an `int8` buffer, sixteen elements at a time (NEON):

```silica
fn scale_and_offset(n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_int8x16(out, src, n, fn(v: neon_int8x16) -> neon_int8x16 {
            neon_register_add_int8x16(neon_register_multiply_int8x16(v, neon_register_broadcast_int8x16(3)), neon_register_broadcast_int8x16(1))
        })
    produces
        pure done
    end
}
```

`neon_register_multiply_int8x16` and `neon_register_add_int8x16` are **kernel operations**: the same instructions as `neon_ram_multiply_int8x16` and `neon_ram_add_int8x16`, but working on registers, legal only inside the kernel. `neon_register_broadcast_int8x16(3)` is a constant: the 3 is put in a register once, before the loop. With a 40-element `src` holding `0 1 2 3` and then 7s, and an `out` filled with 99, the call returns 32 and `out` is

```
processed: 32
out: 1 4 7 10 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 22 99 99 99 99 99 99 99 99
```

The first 32 elements are `x * 3 + 1` (7 becomes 22); elements 32 to 39 are the tail and were not touched (see "The tail"). The kernel's arithmetic wraps like `neon_ram_add`: an element of 100 gives 45.

**On SSE2** there is no 8-bit multiply, so the example uses 16-bit lanes (eight at a time, `int16x8`); the function is the same with the names changed:

```silica
fn scale_and_offset(n: int64, src_pair: (region(LM, normal), buf(LM, normal, int16, n)), out_pair: (region(LM, normal), buf(LM, normal, int16, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int16, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int16, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- sse2_register_map_buffer_int16x8(out, src, n, fn(v: sse2_int16x8) -> sse2_int16x8 {
            sse2_register_add_int16x8(sse2_register_multiply_int16x8(v, sse2_register_broadcast_int16x8(3)), sse2_register_broadcast_int16x8(1))
        })
    produces
        pure done
    end
}
```

**On the ESP32-S3** the instructions are the chip's: `pie_register_add` saturates (it is the chip's only add), and the multiply keeps the low bits of the product:

```silica
fn scale_and_offset(n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- pie_register_map_buffer_int8x16(out, src, n, fn(v: pie_int8x16) -> pie_int8x16 {
            pie_register_add_int8x16(pie_register_multiply_int8x16(v, pie_register_broadcast_int8x16(3)), pie_register_broadcast_int8x16(1))
        })
    produces
        pure done
    end
}
```

The three give the same answer for small values (the 40-element example above returns 32 on NEON and PIE and 40 on SSE2, because SSE2 has eight lanes). They differ at the edges exactly as the `ram_` functions do: for an `int8` element of -43, NEON and SSE2 give -128 (the product -129 wraps to 127, and 127 + 1 wraps to -128) and the ESP32-S3 gives 127 (the product wraps to 127 and the add stops there).

### Mix two buffers of samples without wrap-around

A `map2` kernel takes one vector from each source. Adding two blocks of `int8` samples so that a loud sum stops at the maximum instead of wrapping (NEON):

```silica
fn mix(n: int64, a_pair: (region(LM, normal), buf(LM, normal, int8, n)), b_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n))) -> int64 {
    (_: region(LM, normal), a: buf(LM, normal, int8, n)) <- a_pair;
    (_: region(LM, normal), b: buf(LM, normal, int8, n)) <- b_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map2_buffer_int8x16(out, a, b, n, fn(x: neon_int8x16, y: neon_int8x16) -> neon_int8x16 { neon_register_saturating_add_int8x16(x, y) })
    produces
        pure done
    end
}
```

With `a` = `100 50 20 120 0 1 2 3 4 5 6 7 8 9 10 11` and `b` = `100 50 30 20 0 1 2 3 4 5 6 7 8 9 10 11` the call returns 16 and `out` is

```
processed: 16
out: 127 100 50 127 0 2 4 6 8 10 12 14 16 18 20 22
```

`100 + 100` and `120 + 20` stop at 127. On SSE2 the kernel is `sse2_register_saturating_add_int8x16(x, y)` (`PADDSB`); on the ESP32-S3 it is `pie_register_add_int8x16(x, y)`, because the chip's add already saturates, and the ESP32-S3 has no `saturating_add`.

### Threshold pixels: compare, then mask

A comparison gives all ones in the lanes where it holds and zero elsewhere; `and` with a constant turns that into whatever you want, here a 1 (NEON, unsigned pixels):

```silica
fn threshold(n: int64, src_pair: (region(LM, normal), buf(LM, normal, uint8, n)), out_pair: (region(LM, normal), buf(LM, normal, uint8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, uint8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, uint8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_uint8x16(out, src, n, fn(v: neon_uint8x16) -> neon_uint8x16 {
            neon_register_and_uint8x16(neon_register_greater_uint8x16(v, neon_register_broadcast_uint8x16(100)), neon_register_broadcast_uint8x16(1))
        })
    produces
        pure done
    end
}
```

For the sixteen pixels `0 99 100 101 127 5 200 255 50 150 10 20 30 40 60 70` the result is

```
processed: 16
out: 0 0 0 1 1 0 1 1 0 1 0 0 0 0 0 0
```

(a pixel above 100 becomes 1). SSE2 has no unsigned compare, and the ESP32-S3's lanes are signed, so on those two the example uses `int8` lanes and signed values (`sse2_register_greater_int8x16`, `pie_register_greater_int8x16`).

### Clamp readings to a range

`min` then `max` with two constants (NEON, `uint8` readings between 20 and 200):

```silica
fn clamp(n: int64, src_pair: (region(LM, normal), buf(LM, normal, uint8, n)), out_pair: (region(LM, normal), buf(LM, normal, uint8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, uint8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, uint8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_uint8x16(out, src, n, fn(v: neon_uint8x16) -> neon_uint8x16 {
            neon_register_max_uint8x16(neon_register_min_uint8x16(v, neon_register_broadcast_uint8x16(200)), neon_register_broadcast_uint8x16(20))
        })
    produces
        pure done
    end
}
```

For `0 5 10 11 20 50 99 100 101 127 150 200 201 255 30 40` the result is

```
processed: 16
out: 20 20 20 20 20 50 99 100 101 127 150 200 200 200 30 40
```

SSE2 has `min` and `max` for `uint8` and `int16` lanes only; the same example works there with `sse2_` names. The ESP32-S3 has them for its signed lanes, so there the example clamps `int8` readings to 10 and 100.

### Update a buffer in place

`out` may be the same buffer as `src`: each vector is loaded before it is stored at the same index, so the loop reads and writes one buffer. Brightening every pixel without wrap-around (NEON, `uint8`):

```silica
fn brighten(n: int64, b_pair: (region(LM, normal), buf(LM, normal, uint8, n))) -> int64 {
    (_: region(LM, normal), b: buf(LM, normal, uint8, n)) <- b_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_uint8x16(b, b, n, fn(v: neon_uint8x16) -> neon_uint8x16 { neon_register_saturating_add_uint8x16(v, neon_register_broadcast_uint8x16(100)) })
    produces
        pure done
    end
}
```

For twenty pixels `0 100 155 200 250 255 27 28 1 2 3 4 5 6 7 8 9 10 11 12` the call returns 16 and the buffer becomes

```
processed: 16
b: 100 200 255 255 255 255 127 128 101 102 103 104 105 106 107 108 9 10 11 12
```

The last four were the tail and are unchanged. The in-place rule is exact: `out` and `src` must be the same buffer (or the same view), or at least `n` elements apart (see "In place and overlap").

### A value from the enclosing function

A kernel may use a name of the function it is written in, if that name has the lane type. The compiler passes the value after the function, and the loop loads it once, before the first vector:

```silica
fn add_offset(n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n)), offset: int8) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_int8x16(out, src, n, fn(v: neon_int8x16) -> neon_int8x16 { neon_register_add_int8x16(v, neon_register_broadcast_int8x16(offset)) })
    produces
        pure done
    end
}
```

With `offset` = 100 and a source `0 1 2 ... 15` the call returns 16 and `out` is

```
processed: 16
out: 100 101 102 103 104 105 106 107 108 109 110 111 112 113 114 115
```

A **named** kernel takes such values as further parameters after its vector parameters, and the call gives them after the function: for `fn scale_and_shift(v: neon_int8x16, k: int8, c: int8) -> neon_int8x16` the call is `neon_register_map_buffer_int8x16(out, src, n, scale_and_shift, k, c)`. A name that holds a **vector** cannot be captured (E4059): vectors of the enclosing function are `ram_` values, and a kernel works on registers.

### Finishing the tail

The whole-loop function processes whole vectors only and returns how many elements it did. The elements from that index to `n - 1` are neither read nor written; finish them with ordinary code (here the scalar `x * 3 + 1` with `read_buf` and `write_buf`, which is what `neon_register_map_buffer_int8x16` did to the first 32):

```silica
fn finish_from(rm: region(LM, normal), n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n)), i: int64) -> int64 {
    case i >= n of {
        true -> n;
        false -> finish_step(rm, n, src_pair, out_pair, i)
    }
}

fn finish_step(rm: region(LM, normal), n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n)), i: int64) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        x: int8 <- read_buf(src, i);
        _: atom <- write_buf(out, i, x * 3 + 1);
        done: int64 <- finish_from(rm, n, (rm, src), (rm, out), i + 1)
    produces
        pure done
    end
}

fn scale_all(rm: region(LM, normal), n: int64, src_pair: (region(LM, normal), buf(LM, normal, int8, n)), out_pair: (region(LM, normal), buf(LM, normal, int8, n))) -> int64 {
    (_: region(LM, normal), src: buf(LM, normal, int8, n)) <- src_pair;
    (_: region(LM, normal), out: buf(LM, normal, int8, n)) <- out_pair;
    sequence proc[mem(normal)]
        done: int64 <- neon_register_map_buffer_int8x16(out, src, n, fn(v: neon_int8x16) -> neon_int8x16 {
            neon_register_add_int8x16(neon_register_multiply_int8x16(v, neon_register_broadcast_int8x16(3)), neon_register_broadcast_int8x16(1))
        });
        total: int64 <- finish_from(rm, n, (rm, src), (rm, out), done)
    produces
        pure total
    end
}
```

For a 40-element buffer `scale_all` returns 40 (the function `finish_from` handles the elements the loop left) and `out` is the same on every element: `1 4 7 10` and then `22`s.

```
elements finished: 40
out: 1 4 7 10, then 36 22s
```

Two other ways to finish: when `n >= lanes`, call the whole-loop function again on views shifted by `n - lanes` (it recomputes some elements, which is harmless for a function of one element); or round the buffer up to a whole number of vectors and let the extra elements be padding.

### The rules of a kernel

A kernel is checked when the program is compiled, not when it runs. It may use:

- its vector parameters (one for `map`, two for `map2`);
- **kernel operations** of the same set and lane type, `<set>_register_<operation>_<lanes>`: `add`, `subtract`, `multiply`, `and`, `or`, `xor`, `not`, `andnot` (SSE2), `equal`, `greater`, `min`, `max`, `saturating_add`, `saturating_subtract`, `select` (NEON), `broadcast`. Each exists where the `ram_` function of that operation exists, and stands for the same one instruction. `extract` and `insert` have no register form;
- constants: `<set>_register_broadcast_<lanes>(c)` where `c` is a literal or a value of the lane type given after the function;
- bindings of those, and calls to functions of the same module or `inline_fn` functions of other modules whose bodies are built the same way.

The kernel itself must be visible where it is passed: a function literal, a function of the same module, or an `inline_fn` of another module. A function held in a binding or a parameter cannot be seen through (E4059). Nothing else is allowed, and the error says what it found. Writing the `ram_` form inside a kernel:

```
function 'bad': neon_register_map_buffer_int8x16: the kernel uses 'neon_ram_add_int8x16', which keeps its vector in memory; inside a kernel write neon_register_add_int8x16. It is not allowed in a whole-loop kernel: a kernel is built from the neon_register_ operations of int8x16 on its parameters and on neon_register_broadcast_int8x16 constants (a literal, or a value given after the function)
```

(E4059; the same text names `extract`, a memory function, a `case`, a scalar operation, a kernel operation of another set or lane type, or a call that cannot be seen through, in place of the `ram_` function.) And the other direction, a kernel operation outside a kernel, is E2234:

```
function 'bad': 'neon_register_add_int8x16' is a register form: it works in the vector registers and can only be used inside the function passed to a neon_register_ whole-loop function; outside one, write neon_ram_add_int8x16, which keeps its vector in memory
```

An ordinary function that calls a function whose body is built from `register_` operations is also E2234 ("... is a kernel: its body is built from neon_register_ operations, so it can only be passed to a whole-loop function (or called by another kernel)"). A bare name with no marker, `neon_add_int8x16`, is not a function: E2234, and the error names both `neon_ram_add_int8x16` and `neon_register_add_int8x16`.

### The tail, in place and overlap, bounds

- **The tail.** The loop runs `n / lanes` times and returns `n - n % lanes`. The remaining `n % lanes` elements are neither read nor written (a buffer with exactly `n` elements is safe).
- **In place and overlap.** `out` may be the same buffer or view as a source (the same address): each vector is loaded before it is stored. Otherwise `out` must lie at least `n` elements away from each source, in either direction; if it does not, the call fails like an out-of-range access, before anything is written. `out` a view of `src` shifted by one element is the failure.
- **Bounds.** `0 <= n <= count` of every buffer, checked once before the loop (one unsigned compare each, so a negative `n` fails). A failure is the failure of an out-of-range `read_buf`: in an actor the actor ends with `:buf_bounds`; in `main` the program aborts with status 71. Nothing is written first.
- **Constants are loaded once.** Every constant, including a value given after the function, is put in a register before the loop; identical constants share one register; the loop changes none.

### How many values a kernel can hold

A kernel works in the vector registers of the chip, and it holds its loaded vectors, its constants and its intermediate values there together:

| Set | Registers for a kernel |
| --- | --- |
| NEON | 16 (`V16` to `V31`) |
| SSE2 | 8 (`xmm8` to `xmm15`) |
| PIE | 7 (`q1` to `q7`) |

A kernel that needs more is E2220 (the message says how many it holds and how many the set has: "use fewer different constants, or split the work into two whole-loop calls"). `x * 3 + 1` needs one loaded vector and two constants. A result overwrites a register only when nothing reads that register afterwards, so a chain of operations does not hold every intermediate value; a kernel with many different constants does.

### On the ESP32-S3

The whole-loop and fused functions use the chip's 128-bit load and store (`ee.vld.128.ip`, `ee.vst.128.ip`) **only when the buffer addresses are on a 16-byte boundary**, which is tested once before the loop. When they are not (a buffer view that starts at element 3, for example), the loop moves the 16 bytes between each buffer and its vector register in units of the lane width with ordinary instructions; **the arithmetic is still done on the vector unit**, so the answer is the same and only the data movement is slower. The same applies to each address of a fused function.

### Not implemented: `reduce_buffer`

A function that reduces a buffer to one vector (a sum or a maximum over the whole buffer, `<set>_register_reduce_buffer_<lanes>`) is designed and **not implemented**: calling it is an ordinary unknown function (E2007). Today a reduction is a loop of `ram_` functions, as in "The buffer loop" below.

## One operation between buffers

```
<set>_register_<operation>_buffers_<lanes>(out, oi, a, ai, b, bi)     -> atom
<set>_register_not_buffers_<lanes>(out, oi, a, ai)                    (NEON and PIE)
```

One instruction on the vector of `a` starting at element `ai` and the vector of `b` starting at element `bi`, stored in `out` at element `oi`. A fused function exists for every two-operand operation that has a `ram_` function in that set and lane type (and `not` where the set has it); any other name of this shape is E2234. The three ranges must lie inside their buffers (`count >= lanes` and `index <= count - lanes`, so a negative index fails too), and **all three are checked before anything is written**. `out` may be `a` or `b`: both operands are loaded before the store, so any overlap, whole or partial, gives the result of the operands as they were. The result is an `atom`; the effect is `mem(S)` of each buffer's space.

```silica
fn add_block(n: int64, a_pair: (region(LM, normal), buf(LM, normal, int32, n)), b_pair: (region(LM, normal), buf(LM, normal, int32, n)), out_pair: (region(LM, normal), buf(LM, normal, int32, n)), i: int64) -> atom {
    (_: region(LM, normal), a: buf(LM, normal, int32, n)) <- a_pair;
    (_: region(LM, normal), b: buf(LM, normal, int32, n)) <- b_pair;
    (_: region(LM, normal), out: buf(LM, normal, int32, n)) <- out_pair;
    sequence proc[mem(normal)]
        r: atom <- neon_register_add_buffers_int32x4(out, i, a, i, b, i)
    produces
        pure r
    end
}
```

With `a` = `1 2 3 4 5 6 7 8`, `b` = `10 11 12 13 14 15 16 17` and `out` filled with 99, the call at index 0 and then the call at index 3 (an unaligned index, which is fine) leave

```
out: 11 13 15 17 19 21 23 99
```

The second call overwrote element 3 and wrote elements 4 to 6. Use a fused function for a single operation between buffers; for a chain of operations over a whole buffer the whole-loop function is faster, because the chain stays in registers between steps.

## When to use them, and when not to

**Prefer `fast_map`, `fast_filter` and `fast_reduce` for lists.** They are the same on every target, they choose the instructions themselves, and the program that uses them runs on every compiler that has a vector lowering. The `register_` whole-loop functions are the other side of that choice: the programmer names the exact instructions, the program is tied to one chip family, and they work on buffers. See [Mapping a list]({{ '/learn-silica/' | relative_url }}#mapping-a-list-fast_map-and-map).

**Reach for a direct function** when you need an exact instruction or a combination the fast forms cannot express: a saturating add, an unsigned minimum, a blend of two vectors by a mask, a compare that yields a mask you then use. The price is that the code is tied to one chip family. A program that calls a `neon_` function is rejected with E2220 by the x86-64 and ESP32-S3 compilers, and the other way round (see "Keeping chip-specific code in one place").

## The names

```
<set>_ram_<operation>_<lane type>x<lane count>         neon_ram_add_int32x4(a, b)
<set>_register_<operation>_<lane type>x<lane count>    neon_register_add_int8x16(a, b)     (in a kernel)
```

| Set | Chip | Compilers |
| --- | --- | --- |
| `neon_` | AArch64 Advanced SIMD | `apple_silicon_mac`, `linux_aarch64` |
| `sse2_` | x86-64 SSE2 | `linux_x86_64` |
| `pie_` | ESP32-S3 Processor Instruction Extensions | `ESP32-S3_raw` |

The `ram_` operations (every function of this section is a `ram_` function unless it says otherwise): `add`, `subtract`, `multiply`, `and`, `or`, `xor`, `not`, `andnot` (SSE2 only), `equal`, `greater`, `min`, `max`, `saturating_add`, `saturating_subtract`, `select` (NEON only), `broadcast`, `insert`, `extract`. Lane types: `int8x16`, `int16x8`, `int32x4`, `int64x2` and the `uint` forms on NEON and SSE2; `int8x16`, `int16x8` and `int32x4` on PIE. A vector value has the type `<set>_<lane type>x<lane count>`, for example `neon_int32x4`. A function exists only where the chip has that one instruction: `sse2_ram_multiply_int32x4` is E2234, because SSE2 has no 32-bit multiply. The complete inventory is in specification §21.2. Nothing is ever built from other instructions and nothing falls back to scalar code.

Direct functions need no effect and can be called anywhere.

## Getting values in and out

A vector is made from lane values and read back one lane at a time:

- `neon_ram_broadcast_int32x4(7)` is a vector with 7 in every lane.
- `neon_ram_insert_int32x4(v, 2, 9)` is `v` with lane 2 replaced by 9. The index must be an integer literal (E2229 otherwise).
- `neon_ram_extract_int32x4(v, 2)` is lane 2 as an `int32`.

**Lane 0 is the lowest lane.** `insert(insert(insert(broadcast(1), 1, 2), 2, 3), 3, 4)` on `int32x4` has lanes 1, 2, 3, 4, and `extract(v, 0)` is 1.

Be clear about what lane-by-lane building means: **`broadcast` and `insert` cost about as much as the arithmetic you do with a vector**, so a program that builds a vector from a few scalars, adds once and reads one lane gains nothing over scalar code. That is still true. The answer is not to build vectors from scalars but to load them: `neon_load_buffer_int32x4(b, i)` reads four `int32` elements of a buffer into a vector in one move, and `neon_store_buffer_int32x4(b, i, v)` writes one back. The next section is about that, and it is how these functions are meant to be used. Building a vector with `broadcast` and `insert` stays useful for constants (a threshold, a mask, a limit) and for learning what each instruction does, which is what the examples after it do. Vector literals and a constructor from all lanes are not yet implemented.

A comparison returns a vector of its operands' own type, each lane all ones (`-1` in a signed lane, the largest value in an unsigned lane) where the comparison holds and zero where it does not. There is no separate mask type; the result goes into `and`, `or`, `xor`, `not`, `andnot` or `select`.

The examples print a vector with a small helper such as `show_int16x8` (it prints the eight lanes through `extract`, then a newline); it is in each trial.

## Working through data in memory

**This is the recommended way to use direct vector functions.** A vector instruction pays for itself when it works on data that is already in memory, sixteen bytes at a time: load a vector, compute, store the result, move on by one vector. Five functions per instruction set do the moving. The NEON names are shown; `sse2_` and `pie_` have the same five for their lane types (`int8x16` to `uint64x2` on NEON and SSE2, `int8x16`, `int16x8` and `int32x4` on PIE).

| Function | Does | Result |
| --- | --- | --- |
| `neon_load_buffer_int32x4(b, i)` | reads elements `i` to `i + 3` of a buffer or a buffer view | the vector |
| `neon_store_buffer_int32x4(b, i, v)` | writes the four lanes of `v` to elements `i` to `i + 3` | `atom` |
| `neon_load_list_int32x4(xs)` | reads the first four elements of a list; lanes past the end of the list are 0 | the vector |
| `neon_drop_list_int32x4(xs)` | the list without its first four elements (empty if it had four or fewer); `xs` is unchanged | a list |
| `neon_to_list_int32x4(b, n)` | a new list of the first `n` elements of a buffer or view (a copy) | a list |

Four rules cover all of them.

- **The element type is the lane type, exactly.** `neon_load_buffer_int32x4` needs a buffer of `int32`; a buffer of `uint32` or `int16` is E2003. Nothing is converted. The same goes for a list: `List[int32, mem(normal)]`.
- **They have the effect of the memory they touch**, like `read_buf` and `write_buf`: use them in a `sequence proc[mem(normal)]` (or the space of your buffer or list). The arithmetic functions still need no effect.
- **The buffer or the list is a name with a declared type.** `neon_load_list_int32x4(neon_drop_list_int32x4(xs))` is refused; bind the dropped list to a name first, as the examples do.
- **Buffers are passed the way every buffer function takes them**: a region and a pair `(region, buffer)` whose length is a name, `buf(LM, normal, int32, n)`, so a function works on a buffer of any length. A function unpacks the pair with `(_: region(LM, normal), b: buf(LM, normal, int32, n)) <- b_pair;` and passes `(rm, b)` on. A list is passed as it is.

### The buffer loop

Load a vector, compute, store the result or add it to an accumulator, then advance the index by the lane count (four for `int32x4`). A function in Silica loops by calling itself, so the loop is a pair of functions: one tests whether a whole vector is left, one does the work and calls the first with the next index.

**Adding up a buffer.** The accumulator is a vector whose four lanes each hold a quarter of the sum; the four lanes are added at the end.

```silica
fn sum_from(rm: region(LM, normal), n: int64, b_pair: (region(LM, normal), buf(LM, normal, int32, n)), i: int64, acc: neon_int32x4) -> neon_int32x4 {
    case i + 4 > n of {
        true -> acc;
        false -> sum_step(rm, n, b_pair, i, acc)
    }
}

fn sum_step(rm: region(LM, normal), n: int64, b_pair: (region(LM, normal), buf(LM, normal, int32, n)), i: int64, acc: neon_int32x4) -> neon_int32x4 {
    (_: region(LM, normal), b: buf(LM, normal, int32, n)) <- b_pair;
    sequence proc[mem(normal)]
        v: neon_int32x4 <- neon_load_buffer_int32x4(b, i);
        out: neon_int32x4 <- sum_from(rm, n, (rm, b), i + 4, neon_ram_add_int32x4(acc, v))
    produces
        pure out
    end
}

fn buffer_sum(rm: region(LM, normal), n: int64, b_pair: (region(LM, normal), buf(LM, normal, int32, n))) -> int32 {
    s: neon_int32x4 <- sum_from(rm, n, b_pair, 0, neon_ram_broadcast_int32x4(0));
    neon_ram_extract_int32x4(s, 0) + neon_ram_extract_int32x4(s, 1) + neon_ram_extract_int32x4(s, 2) + neon_ram_extract_int32x4(s, 3)
}
```

For a buffer of 16 elements holding 1 to 16, `buffer_sum(r, 16, (r, b))` is 136. The loop stops when fewer than four elements are left, so `n` is a multiple of four in this example; a remainder is added by a scalar loop with `read_buf`.

**Adding two buffers into a third.** Two loads, one add, one store, per four elements:

```silica
fn add_into(rm: region(LM, normal), n: int64, a_pair: (region(LM, normal), buf(LM, normal, int32, n)), b_pair: (region(LM, normal), buf(LM, normal, int32, n)), out_pair: (region(LM, normal), buf(LM, normal, int32, n)), i: int64) -> int64 {
    case i + 4 > n of {
        true -> i;
        false -> add_step(rm, n, a_pair, b_pair, out_pair, i)
    }
}

fn add_step(rm: region(LM, normal), n: int64, a_pair: (region(LM, normal), buf(LM, normal, int32, n)), b_pair: (region(LM, normal), buf(LM, normal, int32, n)), out_pair: (region(LM, normal), buf(LM, normal, int32, n)), i: int64) -> int64 {
    (_: region(LM, normal), a: buf(LM, normal, int32, n)) <- a_pair;
    (_: region(LM, normal), b: buf(LM, normal, int32, n)) <- b_pair;
    (_: region(LM, normal), out: buf(LM, normal, int32, n)) <- out_pair;
    sequence proc[mem(normal)]
        va: neon_int32x4 <- neon_load_buffer_int32x4(a, i);
        vb: neon_int32x4 <- neon_load_buffer_int32x4(b, i);
        _: atom <- neon_store_buffer_int32x4(out, i, neon_ram_add_int32x4(va, vb));
        done: int64 <- add_into(rm, n, (rm, a), (rm, b), (rm, out), i + 4)
    produces
        pure done
    end
}
```

With `a` holding 1 to 8 and `b` holding 10 to 17, `out` read back with `read_buf` holds `11 13 15 17 19 21 23 25`. All three buffers have the length name `n`, so the types force the three lengths to be the same.

### The list loop

A list is read from its head, so it is walked a vector at a time: `load_list` takes the first vector's worth, `drop_list` moves past it, and the loop repeats until the list is empty. Both are O(1) (`drop_list` shares the list's storage and writes nothing), so the whole walk takes time proportional to the length of the list, and it works the same on a list built by `prepend`, `map`, `filter`, a literal or `to_list`.

A loop over a list that produces a list stores each result vector into a buffer and makes the list with one call to `to_list`, because a list is not written to while it is read. The buffer needs room for the length of the list rounded up to a whole vector (the last vector's lanes past the end are zeros, and `to_list(out, n)` takes only the first `n`):

```silica
fn double_into(rm: region(LM, normal), m: int64, out_pair: (region(LM, normal), buf(LM, normal, int32, m)), xs: List[int32, mem(normal)], i: int64) -> int64 {
    case xs.is_nil of {
        true -> i;
        false -> double_step(rm, m, out_pair, xs, i)
    }
}

fn double_step(rm: region(LM, normal), m: int64, out_pair: (region(LM, normal), buf(LM, normal, int32, m)), xs: List[int32, mem(normal)], i: int64) -> int64 {
    (_: region(LM, normal), out: buf(LM, normal, int32, m)) <- out_pair;
    sequence proc[mem(normal)]
        v: neon_int32x4 <- neon_load_list_int32x4(xs);
        _: atom <- neon_store_buffer_int32x4(out, i, neon_ram_add_int32x4(v, v));
        rest: List[int32, mem(normal)] <- neon_drop_list_int32x4(xs);
        done: int64 <- double_into(rm, m, (rm, out), rest, i + 4)
    produces
        pure done
    end
}

fn doubled(rm: region(LM, normal), m: int64, out_pair: (region(LM, normal), buf(LM, normal, int32, m)), xs: List[int32, mem(normal)]) -> List[int32, mem(normal)] {
    (_: region(LM, normal), out: buf(LM, normal, int32, m)) <- out_pair;
    sequence proc[mem(normal)]
        n: int64 <- length[int32, mem(normal)](xs);
        _: int64 <- double_into(rm, m, (rm, out), xs, 0);
        ys: List[int32, mem(normal)] <- neon_to_list_int32x4(out, n)
    produces
        pure ys
    end
}
```

`doubled` called on `[1, 2, 3, 4, 5]` with an `out` of 8 elements returns `[2, 4, 6, 8, 10]`; on a list of 37 elements 1 to 37 with an `out` of 40 it returns 2, 4, ..., 74. The list `xs` is not changed by the walk, and the result list shares nothing with `out`: writing `out` afterwards does not change it.

Why a buffer and `to_list`, and not a function that appends vectors to a list? A list under construction would be mutable memory that has to survive being passed, returned and copied between frames; a buffer already is the language's mutable memory, with its effect, its bounds check and its failure reason. The cost of the choice is one pass of 16-byte moves at the end, in `to_list`.

### When a load or a store is out of range

The whole vector must lie inside the buffer: a load or a store at index `i` is in range when the buffer has at least four elements and `i` is at most `count - 4`. Index 3 of a 6-element buffer fails (it would need element 6); so does a negative index, and so does every index of a 3-element buffer. A view is checked against its own length, not the buffer's. `to_list(b, n)` fails when `n` is more than the element count. A failure is the failure of an out-of-range `read_buf`: inside an actor the actor ends with `:buf_bounds` and its supervisor sees it; in `main` the program aborts with status 71. The check is made before anything is read, written or allocated.

### The end of a list: the zero lanes

When the length of a list is not a multiple of the lane count, the last vector `load_list` returns has real elements in its first lanes and zeros in the rest. What that means depends on the operation:

- **A sum is unaffected**: adding zero changes nothing. `[1, 2, 3, 4, 5]` loads `(1, 2, 3, 4)` and `(5, 0, 0, 0)`; the lanes add up to 15.
- **A minimum is wrong** if every element is positive: the zero lanes win. The last vector `(3, 0, 0, 0)` of the list below has a minimum of 0, but the list's minimum is 3. Take only the lanes that are elements; `length(xs)` before the drop says how many there are.
- **A count of matches is wrong** if the value looked for is 0: the padding lanes match. Subtract the number of padding lanes, four minus `length(xs)` for the last vector.
- **A comparison or a mask** over the last vector covers the padding lanes too; use the length the same way.

Both fixes in one program, for the minimum of `[9, 4, 7, 5, 8, 6, 3]` (3) and the number of zeros in `[4, 0, 2, 0, 0]` (3):

```silica
fn smaller(a: int32, b: int32) -> int32 {
    case a < b of {
        true -> a;
        false -> b
    }
}

fn lane_min(v: neon_int32x4) -> int32 {
    smaller(smaller(neon_ram_extract_int32x4(v, 0), neon_ram_extract_int32x4(v, 1)), smaller(neon_ram_extract_int32x4(v, 2), neon_ram_extract_int32x4(v, 3)))
}

fn tail_min(v: neon_int32x4, n: int64) -> int32 {
    case n of {
        1 -> neon_ram_extract_int32x4(v, 0);
        2 -> smaller(neon_ram_extract_int32x4(v, 0), neon_ram_extract_int32x4(v, 1));
        _: int64 -> smaller(smaller(neon_ram_extract_int32x4(v, 0), neon_ram_extract_int32x4(v, 1)), neon_ram_extract_int32x4(v, 2))
    }
}

fn vector_min(v: neon_int32x4, n: int64) -> int32 {
    case n >= 4 of {
        true -> lane_min(v);
        false -> tail_min(v, n)
    }
}

fn list_min(xs: List[int32, mem(normal)], best: int32) -> int32 {
    case xs.is_nil of {
        true -> best;
        false -> min_step(xs, best)
    }
}

fn min_step(xs: List[int32, mem(normal)], best: int32) -> int32 {
    sequence proc[mem(normal)]
        n: int64 <- length[int32, mem(normal)](xs);
        v: neon_int32x4 <- neon_load_list_int32x4(xs);
        rest: List[int32, mem(normal)] <- neon_drop_list_int32x4(xs);
        out: int32 <- list_min(rest, smaller(best, vector_min(v, n)))
    produces
        pure out
    end
}

fn padding(n: int64) -> int32 {
    case n of {
        1 -> 3;
        2 -> 2;
        3 -> 1;
        _: int64 -> 0
    }
}

fn zero_padding(target: int32, n: int64) -> int32 {
    case target == 0 of {
        true -> padding(n);
        false -> 0
    }
}

fn lane_sum(v: neon_int32x4) -> int32 {
    neon_ram_extract_int32x4(v, 0) + neon_ram_extract_int32x4(v, 1) + neon_ram_extract_int32x4(v, 2) + neon_ram_extract_int32x4(v, 3)
}

fn count_matches(xs: List[int32, mem(normal)], target: int32, acc: int32) -> int32 {
    case xs.is_nil of {
        true -> acc;
        false -> count_step(xs, target, acc)
    }
}

fn count_step(xs: List[int32, mem(normal)], target: int32, acc: int32) -> int32 {
    sequence proc[mem(normal)]
        n: int64 <- length[int32, mem(normal)](xs);
        v: neon_int32x4 <- neon_load_list_int32x4(xs);
        rest: List[int32, mem(normal)] <- neon_drop_list_int32x4(xs);
        flags: neon_int32x4 <- neon_ram_and_int32x4(neon_ram_equal_int32x4(v, neon_ram_broadcast_int32x4(target)), neon_ram_broadcast_int32x4(1));
        out: int32 <- count_matches(rest, target, acc + lane_sum(flags) - zero_padding(target, n))
    produces
        pure out
    end
}
```

(The other way to avoid the tail is to loop only while `length(xs) >= 4` and finish the remaining one to three elements with `list_at`.)

### On the ESP32-S3

`pie_load_buffer`, `pie_store_buffer`, `pie_load_list` and `pie_to_list` move the sixteen bytes **without a vector instruction**: they copy in units of the lane width (the chip's 128-bit load and store force their address down to a 16-byte boundary, and an element of a buffer or a position in a list is not 16-byte aligned), and only the arithmetic on the loaded value uses the chip's vector unit. The programs are the same as on NEON and SSE2. `pie_drop_list` is a handle copy on every chip.

## What they are for

The examples below build their small inputs lane by lane so that every value is visible. Real data comes from memory, as in the section above.

### Mixing two blocks of audio without wrap-around

**The problem.** Two blocks of 16-bit samples are added together. A plain add wraps: 20000 + 20000 becomes -25536, a loud click. Saturating, the sum stops at 32767.

NEON, with the two input blocks (eight lanes each; lanes 4 to 7 keep the broadcast value):

```silica
fn mix(a: neon_int16x8, b: neon_int16x8) -> neon_int16x8 {
    neon_ram_saturating_add_int16x8(a, b)
}

fn block_a() -> neon_int16x8 {
    neon_ram_insert_int16x8(neon_ram_insert_int16x8(neon_ram_insert_int16x8(neon_ram_broadcast_int16x8(1000), 1, 20000), 2, 30000), 3, 32767)
}

fn block_b() -> neon_int16x8 {
    neon_ram_insert_int16x8(neon_ram_insert_int16x8(neon_ram_insert_int16x8(neon_ram_broadcast_int16x8(500), 1, 20000), 2, 5000), 3, 1)
}
```

On SSE2 only the function changes: `sse2_ram_saturating_add_int16x8`. On the ESP32-S3 it is `pie_ram_add_int16x8`, because the chip's add **is** the saturating add:

**SSE2 (`linux_x86_64`)**

```silica
fn mix(a: sse2_int16x8, b: sse2_int16x8) -> sse2_int16x8 {
    sse2_ram_saturating_add_int16x8(a, b)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn mix(a: pie_int16x8, b: pie_int16x8) -> pie_int16x8 {
    pie_ram_add_int16x8(a, b)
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
    neon_ram_saturating_add_uint8x16(row, neon_ram_broadcast_uint8x16(100))
}

fn whiten_above(row: neon_uint8x16) -> neon_uint8x16 {
    neon_ram_or_uint8x16(row, neon_ram_greater_uint8x16(row, neon_ram_broadcast_uint8x16(150)))
}
```

SSE2 has no unsigned compare and its `greater` is signed, so the test "at or above 151" is written with `max` and `equal`: `max(row, 151)` equals `row` exactly where `row` is at least 151.

```silica
fn brighten(row: sse2_uint8x16) -> sse2_uint8x16 {
    sse2_ram_saturating_add_uint8x16(row, sse2_ram_broadcast_uint8x16(100))
}

fn whiten_above(row: sse2_uint8x16) -> sse2_uint8x16 {
    sse2_ram_or_uint8x16(row, sse2_ram_equal_uint8x16(sse2_ram_max_uint8x16(row, sse2_ram_broadcast_uint8x16(151)), row))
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
    neon_ram_max_int16x8(low, neon_ram_min_int16x8(v, high))
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn clamp(v: sse2_int16x8, low: sse2_int16x8, high: sse2_int16x8) -> sse2_int16x8 {
    sse2_ram_max_int16x8(low, sse2_ram_min_int16x8(v, high))
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn clamp(v: pie_int16x8, low: pie_int16x8, high: pie_int16x8) -> pie_int16x8 {
    pie_ram_max_int16x8(low, pie_ram_min_int16x8(v, high))
}
```

The `min` and `max` of 16-bit signed lanes exist on all three chips. The readings are `500, -300, 1500, 4000, 0, 500, 500, 500`; `clamp` is called as `clamp(readings(), neon_ram_broadcast_int16x8(0), neon_ram_broadcast_int16x8(1023))`.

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
    neon_ram_and_int8x16(neon_ram_equal_int8x16(a, b), neon_ram_broadcast_int8x16(1))
}

fn match_count(a: neon_int8x16, b: neon_int8x16) -> int8 {
    f: neon_int8x16 <- match_flags(a, b);
    neon_ram_extract_int8x16(f, 0) + neon_ram_extract_int8x16(f, 1) + neon_ram_extract_int8x16(f, 2) + neon_ram_extract_int8x16(f, 3) + neon_ram_extract_int8x16(f, 4) + neon_ram_extract_int8x16(f, 5) + neon_ram_extract_int8x16(f, 6) + neon_ram_extract_int8x16(f, 7) + neon_ram_extract_int8x16(f, 8) + neon_ram_extract_int8x16(f, 9) + neon_ram_extract_int8x16(f, 10) + neon_ram_extract_int8x16(f, 11) + neon_ram_extract_int8x16(f, 12) + neon_ram_extract_int8x16(f, 13) + neon_ram_extract_int8x16(f, 14) + neon_ram_extract_int8x16(f, 15)
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn match_flags(a: sse2_int8x16, b: sse2_int8x16) -> sse2_int8x16 {
    sse2_ram_and_int8x16(sse2_ram_equal_int8x16(a, b), sse2_ram_broadcast_int8x16(1))
}

fn match_count(a: sse2_int8x16, b: sse2_int8x16) -> int8 {
    f: sse2_int8x16 <- match_flags(a, b);
    sse2_ram_extract_int8x16(f, 0) + sse2_ram_extract_int8x16(f, 1) + sse2_ram_extract_int8x16(f, 2) + sse2_ram_extract_int8x16(f, 3) + sse2_ram_extract_int8x16(f, 4) + sse2_ram_extract_int8x16(f, 5) + sse2_ram_extract_int8x16(f, 6) + sse2_ram_extract_int8x16(f, 7) + sse2_ram_extract_int8x16(f, 8) + sse2_ram_extract_int8x16(f, 9) + sse2_ram_extract_int8x16(f, 10) + sse2_ram_extract_int8x16(f, 11) + sse2_ram_extract_int8x16(f, 12) + sse2_ram_extract_int8x16(f, 13) + sse2_ram_extract_int8x16(f, 14) + sse2_ram_extract_int8x16(f, 15)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn match_flags(a: pie_int8x16, b: pie_int8x16) -> pie_int8x16 {
    pie_ram_and_int8x16(pie_ram_equal_int8x16(a, b), pie_ram_broadcast_int8x16(1))
}

fn match_count(a: pie_int8x16, b: pie_int8x16) -> int8 {
    f: pie_int8x16 <- match_flags(a, b);
    pie_ram_extract_int8x16(f, 0) + pie_ram_extract_int8x16(f, 1) + pie_ram_extract_int8x16(f, 2) + pie_ram_extract_int8x16(f, 3) + pie_ram_extract_int8x16(f, 4) + pie_ram_extract_int8x16(f, 5) + pie_ram_extract_int8x16(f, 6) + pie_ram_extract_int8x16(f, 7) + pie_ram_extract_int8x16(f, 8) + pie_ram_extract_int8x16(f, 9) + pie_ram_extract_int8x16(f, 10) + pie_ram_extract_int8x16(f, 11) + pie_ram_extract_int8x16(f, 12) + pie_ram_extract_int8x16(f, 13) + pie_ram_extract_int8x16(f, 14) + pie_ram_extract_int8x16(f, 15)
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
    m: neon_int32x4 <- neon_ram_greater_int32x4(v, threshold);
    neon_ram_select_int32x4(m, neon_ram_broadcast_int32x4(100), v)
}
```

SSE2 has no select. The same blend is `(mask and a) or (not mask and b)`, and SSE2's `andnot(x, y)` is `(not x) and y`, one instruction:

```silica
fn limit_above(v: sse2_int32x4, threshold: sse2_int32x4) -> sse2_int32x4 {
    m: sse2_int32x4 <- sse2_ram_greater_int32x4(v, threshold);
    sse2_ram_or_int32x4(sse2_ram_and_int32x4(m, sse2_ram_broadcast_int32x4(100)), sse2_ram_andnot_int32x4(m, v))
}
```

The ESP32-S3 has `not` but no `andnot` and no select:

```silica
fn limit_above(v: pie_int32x4, threshold: pie_int32x4) -> pie_int32x4 {
    m: pie_int32x4 <- pie_ram_greater_int32x4(v, threshold);
    pie_ram_or_int32x4(pie_ram_and_int32x4(m, pie_ram_broadcast_int32x4(100)), pie_ram_and_int32x4(pie_ram_not_int32x4(m), v))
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
    neon_ram_xor_uint32x4(neon_ram_xor_uint32x4(a, b), c)
}

fn checksum(v: neon_uint32x4) -> uint32 {
    neon_ram_extract_uint32x4(v, 0) bxor neon_ram_extract_uint32x4(v, 1) bxor neon_ram_extract_uint32x4(v, 2) bxor neon_ram_extract_uint32x4(v, 3)
}
```

**SSE2 (`linux_x86_64`)**

```silica
fn fold3(a: sse2_uint32x4, b: sse2_uint32x4, c: sse2_uint32x4) -> sse2_uint32x4 {
    sse2_ram_xor_uint32x4(sse2_ram_xor_uint32x4(a, b), c)
}

fn checksum(v: sse2_uint32x4) -> uint32 {
    sse2_ram_extract_uint32x4(v, 0) bxor sse2_ram_extract_uint32x4(v, 1) bxor sse2_ram_extract_uint32x4(v, 2) bxor sse2_ram_extract_uint32x4(v, 3)
}
```

**PIE (`ESP32-S3_raw`)**

```silica
fn fold3(a: pie_int32x4, b: pie_int32x4, c: pie_int32x4) -> pie_int32x4 {
    pie_ram_xor_int32x4(pie_ram_xor_int32x4(a, b), c)
}

fn checksum(v: pie_int32x4) -> int32 {
    pie_ram_extract_int32x4(pie_ram_xor_int32x4(pie_ram_xor_int32x4(pie_ram_broadcast_int32x4(pie_ram_extract_int32x4(v, 0)), pie_ram_broadcast_int32x4(pie_ram_extract_int32x4(v, 1))), pie_ram_xor_int32x4(pie_ram_broadcast_int32x4(pie_ram_extract_int32x4(v, 2)), pie_ram_broadcast_int32x4(pie_ram_extract_int32x4(v, 3)))), 0)
}
```

`fold3` is two `xor` instructions on four lanes. On NEON and SSE2 the lanes are unsigned (`uint32x4`), because the scalar `bxor` takes operands of one unsigned type (E2003 on a signed one), and `checksum` reads the four lanes through `extract` and combines them with `bxor`. The ESP32-S3 has signed lanes only, so there `checksum` broadcasts each extracted lane and folds them with the vector `xor`, then reads lane 0. The blocks are `1 2 4 8`, `16 32 64 128` and `255 255 3 7`.

**The results**, the same on all three chips:

```
fold3:     238 221 71 143
checksum:  251
```

## Saturation on the ESP32-S3

`neon_ram_add` and `sse2_ram_add` wrap: 100 + 100 in an `int8` lane is -56. The ESP32-S3's vector add and subtract are the saturating forms and it has no wrapping add, so **`pie_ram_add` and `pie_ram_subtract` saturate**: 100 + 100 in an `int8` lane is 127, and -100 - 100 is -128. There is no `pie_ram_saturating_add`; it would be a second name for the same instruction. A program that needs the wrapped result on the ESP32-S3 has to use the scalar `+` on one lane at a time. Code that must give the same answer on every chip should use values that cannot overflow, or use the saturating forms on NEON and SSE2 and `pie_ram_add` on the ESP32-S3, as the audio example does.

## Where a vector may live

A vector can be bound to a name, passed as an argument to a function of your program, returned from a function, and be the result of a `case` arm or a block. It can be **loaded from a buffer, a buffer view or a list and stored to a buffer or a view** (the section above), and a list can be made from a buffer of results with `to_list`. A vector is a 16-byte block in the frame of the function that made it, so it is still there after a call or a print.

A vector can also be **an element of a tuple or a field of a record**, nested to any depth: a record that holds a tuple that holds a record that holds a vector is fine. A tuple or record that holds a vector is built with a literal (a vector function call may stand directly in the literal, `(neon_ram_add_int32x4(a, b), 7)`), taken apart with a tuple pattern, a `case` pattern or a field read, and passed and returned like any other tuple or record. Because of that a vector can be **kept in the state of an actor** and **sent in a message to another actor on the same machine**; the vector is copied with the rest of the message, as any value is.

What a vector still cannot be:

| Not allowed | What you see | What to do |
| --- | --- | --- |
| The element type of a list, or a tuple or record holding a vector as the element type of a list or of another collection | E2228 (below) | Keep the lanes in a `List[int32, mem(S)]` and load it a vector at a time |
| A variant of a sum type | E2228 | Put the vector in a record that holds the tag beside it |
| Part of a function type | E2228 | Pass the vector as an argument of an ordinary function |
| The type argument of `ref(..)`, `ref?(..)` or `buf(..)` | E2228 | Keep the vector in a record or tuple in actor state, or store its lanes in a buffer of the lane type |
| Part of a message that can reach another machine (`encode` and `decode` of a wire format) | E2401 | Send the lanes |
| Compared with `==`, `!=`, `<` and the other comparison operators, alone or inside a tuple or record | E2003 | Compare the lanes |

A vector in the signature of a trait method, in an FFI signature and in the state of a Supervisor is not offered yet.

### A vector kept in a record in actor state

An actor keeps its state between messages, and the state may hold a vector. This actor's state is a record with a vector and a count; each message adds a vector to the one in the state and the actor replies with the new count, and the message 0 makes it print the lanes (the whole program is `trials/neon_vector_aggregate_addition/neon_actor_state.silica`, with the twins `sse2_actor_state` and `pie_actor_state`):

```silica
fn start_state() -> { v: neon_int32x4, count: int64 } {
    { v: base(), count: 0 }
}

fn accumulate(msg: int64, state: { v: neon_int32x4, count: int64 }) -> (:reply, int64, { v: neon_int32x4, count: int64 }) {
    next: { v: neon_int32x4, count: int64 } <- { v: vadd(state.v, delta(msg)), count: state.count + 1 };
    sequence
        _: atom <- case msg == 0 of {
            true -> show_v(state.v);
            false -> :ok
        }
    produces
        pure (:reply, next.count, next)
    end
}
```

The state is made once and given to `spawn`; each `call` sends a message and gets the reply:

```silica
                s0: { v: neon_int32x4, count: int64 } <- start_state();
                w: actor_ref <- spawn(s0, accumulate, stack_policy(0, :keep_last_message), state_policy(:keep_state_area));
                r1: int64 <- call(w, 1 impl ActorMessage {});
                r2: int64 <- call(w, 2 impl ActorMessage {});
                r3: int64 <- call(w, 1 impl ActorMessage {});
```

The state is the record, so `state.v` is the vector the last message left, and `next` is a new record with a new vector: nothing is changed in place.

### A vector cannot cross to another machine

A vector type belongs to one instruction set: a NEON vector means nothing on an x86-64 chip. A message that can reach another machine, one that is passed to `encode` for a wire format or carried over a link, is therefore refused when it holds a vector. The type checker reports it at the `encode` call (E2401):

```
encode of (neon_int32x4, int64): component neon_int32x4 at () is a NEON vector type: a vector belongs to one instruction set, so a message that can reach another machine cannot carry it. Send its lanes as int32 values, or as a List[int32, mem(S)] (direct_vector_functions_design.md §13)
```

Send the lanes instead: four `int32` values in the tuple, or a `List[int32, mem(normal)]`, and make the vector again on the other side with `broadcast` and `insert` or with `load_list`. A message to an actor on the same machine may carry the vector (the example above keeps one in its state).

### A vector is not compared with `==`

No instruction of any set compares two vectors to one boolean, so `a == b` on two vectors is E2003, and so is the comparison of a tuple or record that holds a vector (a tuple or record is not compared as a whole):

```
comparison operator == is not defined on the vector type neon_int32x4: a vector function is one instruction, and no instruction of NEON compares two vectors to one boolean. Compare the lanes with neon_ram_equal_int32x4, which gives a vector with each lane all ones or zero, and read them with neon_ram_extract_int32x4
```

Write the comparison on the lanes: `neon_ram_equal_int32x4(a, b)` gives a vector in which each lane is all ones where the lanes were equal and zero where not, and `neon_ram_extract_int32x4(mask, 0)` reads one lane of it. A tuple or record is compared by comparing its other parts one by one.

A vector is **never** the element type of a list, and neither is a tuple or record that holds one; that is refused on purpose and will stay refused.

## Why a vector cannot be a list element

`List[neon_int32x4, mem(normal)]` is rejected, and it will not become legal. A list holds an element that is a tuple or a record as **one pointer per element**, so a list of vectors would be a list of pointers, each to a separate 16-byte block somewhere in memory. That is not packed lanes, and packed lanes are exactly what a vector instruction wants to read: it gives up the one thing a vector load is for. The packed form already exists: it is a list of the lane type, `List[int32, mem(normal)]`, whose elements lie side by side in memory, loaded a vector at a time with `load_list` and advanced with `drop_list`.

The error you will see:

```
the vector type 'neon_int32x4' is part of the type 'List[neon_int32x4, mem(normal)]': a vector is never the element type of a list. A list holds a tuple or record element as one pointer per element, so this would be a list of pointers to 16-byte blocks and not packed lanes. Use a List[int32, mem(S)] and load it a vector at a time with neon_load_list_int32x4
```

The same holds for a tuple or a record that holds a vector, `List[(neon_int32x4, int64), mem(normal)]` or a list of `{ v: neon_int32x4, n: int64 }`, for the same reason: each element would be a pointer to a block that holds a vector somewhere else in memory. The error says so:

```
the vector type 'neon_int32x4' is part of the type 'List[(neon_int32x4, int64), mem(normal)]': a tuple or record that holds a vector is not offered as the element type of a list or of another collection in this version. Keep the lanes in a List[int32, mem(S)] and load it a vector at a time with neon_load_list_int32x4
```

What to write instead of a `List[neon_int32x4, mem(normal)]` or a list of tuples or records that hold a vector: keep the data in a `List[int32, mem(normal)]` and take a vector off its front in the loop, as in "The list loop" and "The end of a list" above:

```silica
        v: neon_int32x4 <- neon_load_list_int32x4(xs);
        rest: List[int32, mem(normal)] <- neon_drop_list_int32x4(xs);
```

and when the results are wanted as a list, store each result vector into a buffer with `store_buffer` and call `to_list` once.

## Keeping chip-specific code in one place

A program that calls `neon_` functions cannot be compiled by the x86-64 or ESP32-S3 compiler, and the compiler says so, before it writes any assembly:

```
module 'mixer', function 'mix': the vector function 'neon_ram_saturating_add_int16x8' cannot be compiled for linux_x86_64: neon_ram_saturating_add_int16x8 is a NEON function and this compiler's instruction set is SSE2. NEON functions compile for apple_silicon_mac and linux_aarch64. A vector function is never lowered to another instruction set or to scalar code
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
| E2003, E2005 | A comparison (`==`, `!=`, `<`, ...) of two vectors, or of tuples or records that hold a vector ("A vector is not compared with `==`"); a wrong operand type (a `neon_int16x8` given to `neon_ram_add_int32x4`) or a wrong number of arguments (for the register forms: `neon_register_map_buffer_int8x16 expects 4 arguments (out, src, n, function), then one value for each further parameter of the function`; a buffer whose element type is not the lane type is the same E2003 as for the memory functions). For the memory functions: `<name> takes a buf or a buf_view of <lane> elements: the element type is the lane type, exactly; got <type>` (a buffer of another element type, or a list, given to `load_buffer`, `store_buffer` or `to_list`), `<name> takes a List[<lane>, mem(S)]: the element type is the lane type, exactly; got <type>` (a list of another element type, or a buffer, given to `load_list` or `drop_list`), `<name> is not offered on a buffer of the atomic|device space in this version`, and a memory operand that is not a name with a declared type. |
| E2220 | The function belongs to an instruction set the compiler does not have (above); or a kernel needs more vector registers than the set has for one ("How many values a kernel can hold"). |
| E2228 | A vector type inside a sum or function type, behind `ref`, `ref?` or `buf`, as the element type of a list, or a tuple or record holding a vector as the element type of a list or another collection (never allowed: "Why a vector cannot be a list element"). A vector in a tuple or a record field is accepted. |
| E2401 | A message type that can reach another machine holds a vector: reported at the `encode` or `decode` call ("A vector cannot cross to another machine"). |
| E2229 | The lane index of `insert` or `extract` is not an integer literal from 0 to the last lane. |
| E2234 | The name looks like a vector function but the chip has no such instruction or no such lanes (`sse2_ram_multiply_int32x4`, `pie_ram_add_int64x2`, `sse2_register_not_buffers_int8x16`); a bare name with no marker (`neon_add_int8x16`); a `register_` kernel operation outside a kernel; an ordinary function that calls a kernel function. |
| E4059 | The function passed to a whole-loop function cannot be a kernel: it uses something a kernel may not (a `ram_` function, a memory function, `extract`, `insert`, a scalar operation, `case`, a vector of the enclosing function, a call that cannot be seen through, a kernel operation of another set or lane type), or it cannot be seen from the call (held in a binding or a parameter). |
| E2007 | `<set>_register_reduce_buffer_<lanes>`: not implemented, so not a name. |

## Not yet implemented

- AVX2 functions and 256-bit vectors; AVX-512 functions, 512-bit vectors and mask registers (each waits on its own compiler for chips that have it).
- SVE (waits on the Apple Silicon M4-and-later compiler).
- SSE2 vector functions on `x86_64-pc_uefi`.
- Floating-point lanes (`float32x4`, `float64x2`) and, on the ESP32-S3, unsigned lanes.
- Vector literals and a constructor from all lanes at once. Until these exist, a constant vector is built with `broadcast` and `insert`.
- A vector behind `ref`, `ref?` or `buf`; vectors in trait method signatures, in FFI signatures and in a Supervisor's state. A vector, or a tuple or record holding one, as the element type of a list is not on this list: it is refused by design.
- On the ESP32-S3, the chip's aligned 128-bit load and store in the **memory functions** (`pie_load_buffer` and the others move the data in units of the lane width; the `register_` loop and fused functions do use the aligned access when the addresses are aligned).
- A result of `to_list` in several memory blocks on the boards, as `map` builds its result (it is one block, as `fast_map`'s is).
- A list builder filled a vector at a time, and a function that maps a list through a function from vector to vector (`fast_map` covers the lane-pure case, and a buffer with `to_list` the rest).
- The memory functions on a buffer of the `atomic` or `device` space (E2003), and with a buffer or list operand that is not a name with a declared type (bind it to a name first).
- Vector **values** held in vector registers outside a kernel: a vector register class, vector arguments in registers and vectors kept between statements (today every `ram_` value is a 16-byte block in the frame, so every `ram_` function loads and stores; inside a kernel the values are in registers).
- A reducing whole-loop function, `<set>_register_reduce_buffer_<lanes>` (designed, not implemented).
- Whole-loop functions over lists (the `register_` forms take buffers).
- Kernel operations that change the lane type (widening, narrowing, a compare that gives a different type): a kernel's vectors all have the vector type of the function's name.
- Further instructions: shifts, widening and narrowing, pairwise adds, shuffles, absolute value, negate and others.

Specification §4.7 and §21.2 list the same items.
