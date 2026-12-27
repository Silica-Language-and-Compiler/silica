# List Implementation Design (silica-compiler)

## 1. Purpose and scope

This document specifies how **immutable, Erlang-style lists** (`List[T, S]`) are implemented in the **Phase 2 self-hosted compiler** (`silica-compiler`): representation, **early desugaring** to regions and buffers, **linear region** ownership with a **bundle** model, **memory space** `S` (aligned with `alloc_region(S)` and `mem(S)`), and the **v1** operation set. It is a **compiler implementation** design; it does not replace the **language** definition in [silica-specification.md](silica-specification.md), but where this doc is more specific (e.g. ownership), implementation follows this document.

**In scope**

- Parser, types, lowering, **SIR** (or intermediate chosen by the project), and **codegen** paths for lists **only** in `silica-compiler`.
- **Trials** under `silica-compiler/trials/list_addition/` (and extensions of that directory).
- Integration with the **memory region** model as described in region tutorials and region-related design notes.

**Out of scope**

- **silica-bootstrap-compiler**: no list implementation work there for this effort.
- **`AArch64/Apple_Silicon/experiments/`**: bootstrap-specific; **no** new list material there.
- **Slices, views, and streams** as separate user-facing types for list-like data in this implementation pass.
- **User-visible** reference counting or explicit `retain`/`release` in the language.
- **Tracing** **GC** or **reference** **counting** **for** **list** **spine** **chunks** (**§9.4**): **reclamation** **follows** **region** **semantics** **only**.

---

## Implementation status (2026-10-16)

The design is implemented for the v1 kernel: `map`, `filter` and `reduce` are implemented on every target; `fast_map`, `fast_filter` and `fast_reduce` are implemented on the two AArch64 hosted targets, Linux x86-64, `x86_64-pc_uefi` and (for 8-, 16- and 32-bit integers) ESP32-S3_raw, and are rejected with E2220 on `STM32-L476RG_raw` and on the ESP32-S3 cases its vector instructions cannot do (see the items below). Facts that differ from, or refine, the text below:

- **Surface syntax in code.** The space is written with the effect wrapper: `List[int64, mem(normal)]`, `empty[int64, mem(normal)]()`, `length[int64, mem(normal)](xs)`. The shorter `List[int64, normal]` in the examples below is prose shorthand (the tutorials say the same). List values are consumed with the fields `.is_nil`, `.head`, `.tail` in `case`, and `list_at[T, S](xs, i)` (also `list_nth`) reads the i-th element without a `.tail` walk. Compiler-known primitives: `list_nil`, `list_cons` (`prepend`), `list_length`, `list_head`, `list_remove_head`, `list_at`.
- **Representation (all four backends; Apple Silicon reference in `emitter/apple_silicon_mac/terms/prims/prims_list.silica`, runtime in `rt_list.S` per target).** A list value is a 24-byte handle (`length`, `chunk_ptr`, `cursor`); the empty list is 0. A chunk is `[element slots, filled back to front][next chunk][claim]`, so the allocation is `CDATA + 16` bytes, with `CDATA = max(16, elem_slot_bytes)`. Chunks and handles are allocated with `_silica_rt_region_alloc`. The handle is immutable; chunk slots are written once.
- **Copy-on-write prepend.** The claim word records the lowest data offset already handed out; a prepend onto a list whose cursor is not the chunk's frontier copies the live part of the chunk into a fresh chunk, so two prepends onto one list no longer overwrite each other (persistence; AArch64, x86-64 and ESP32-S3 runtimes). This replaces the "mutable chunks" wording of the emitter header.
- **Boxed elements.** Since the uniform boxed record layout, every record field is one word, and list cells of record/tuple/string/list/fn elements hold pointers to a copy made in the region before the prepend; the only inline exceptions are runtime-built records (child-spec lists, `which_children` cells; `element_type_is_runtime_inline_record`).
- **Cursors and the bundle.** There is no separate cursor set: each `List[T, S]` value is its own handle (head cursor), `.tail` allocates a new 24-byte handle, and a name that ends with its scope releases nothing separately. The unbounded cursor set of section 9.1 and the scope-exit cursor drop of 9.7 are realized by handle values and region lifetime, not by bundle metadata.
- **Early desugaring.** List operations lower in SIR to prims (`list_*`) that the emitters expand directly; there is no retained `List` IR node beyond that prim set.
- **Space checking.** The `mem(S)` agreement of 9.8 is enforced by the effect checker (`E3011 ListMemorySpaceMismatch`); allocation of every space is treated alike today: in the stack frame on the hosted Mac targets since chunk 15 phase 4e (Lee, 2026-11-01), from the same heap arena on Linux and ESP32-S3 until chunk 15 phases 8 and 9 (see `memory-effects-aarch64-implementation-plan.md` implementation status). **Status 2026-11-18:** phase 8 (Linux x86-64 and AArch64, commits `5614f4bb09` and `f81d3e136e`) and phase 9 (ESP32-S3, commit `029447ad31`) are done, so compiled code on those targets no longer uses the heap arena either.
- **`fast_map` (implemented on macOS Apple Silicon, Linux AArch64, Linux x86-64, `x86_64-pc_uefi` and, for 8-, 16- and 32-bit integers, ESP32-S3_raw).** `fast_map[T, S](xs, f)` with `f: fn(T) -> T` returns a list of the same length and element type; the language rules and error codes are in `silica-specification.md` §5.6.4. `T` is one of the ten integer and float types with vector lanes. Mechanism: the type checker checks that `f` is `fn(T) -> T` and the element type (E2005, E2022). The SIR generator emits `prim(list_map)` whose value is `<element type>;@<function name>`. `sir_inline.silica` ("map kernels") checks that the function is visible and lane-pure (E4059), looks through calls to other visible functions, and replaces the value with `<element type>;<kernel>`, where the kernel is the body in postfix form with the tokens `x`, `c<constant>`, `t`, `f`, `add sub mul div neg band bor bxor bnot eq nq lt le gt ge and or not sel`. The AArch64 emitters (`emitter/apple_silicon_mac` and `emitter/linux_aarch64`, `terms/prims/prims_list.silica`, `emit_list_map`) allocate the result (the handle plus one 32-byte chunk per source chunk) as one frame block and run the kernel on each 16-byte chunk with one 128-bit load, vector instructions and one 128-bit store. The whole first chunk is computed, and only the part above the cursor is ever read. A 64-bit integer multiply goes lane by lane through general registers, because NEON has no 64-bit multiply. Chunks are still 16 bytes of data, so a chunk is one vector operation (2 x 64-bit, 4 x 32-bit, 8 x 16-bit or 16 x 8-bit lanes); wider chunks remain open in `list_chunk_vector_alignment_todo.md`. Linux x86-64 (`emitter/linux_x86_64`) lowers it with SSE2 only. SSE2 lacks 64-bit compares, 8-, 32- and 64-bit multiplies and unsigned compares, and each is built from SSE2 instructions. The kernel's working registers `xmm0` to `xmm7` are also where float values live on that target, so the ones a kernel uses are saved and restored around the loop in a save area at the end of the result's frame block. `x86_64-pc_uefi` lowers it the same way (SSE2; the suites pass in QEMU). ESP32-S3_raw lowers it with the PIE vector instructions for 8-, 16- and 32-bit integer elements. STM32-L476RG_raw (no vector unit), and ESP32-S3_raw for 64-bit and float elements, a multiplication over 32-bit elements or a function that needs more than the chip's eight vector registers, reject a `fast_map` call with E2220 before any assembly is written, by the existing pre-emit target check also used for device constructs on OS-hosted targets; the message points to `map`. The four suites `trials/list_addition`, `trials/list_fast_map_addition`, `trials/error_enforcement_addition/list_fast_map_errors_trial` and `trials/error_enforcement_addition/list_map_errors_trial` pass on macOS (Apple Silicon), Linux AArch64 and Linux x86-64; the E2220 rejections are covered by `trials/error_enforcement_addition/fast_map_unsupported_target_trial`. Trials: `trials/list_fast_map_addition/list_fast_map_*` and `trials/error_enforcement_addition/list_fast_map_errors_trial/`.
- **`map` (implemented on every target).** `map[T, U, S](xs, f)` and `map[T, S](xs, f)` (`U = T`) apply any function value `f: fn(T) -> U` to one element at a time, first element first, and return a `List[U, S]`; the rules are in `silica-specification.md` §5.6.5. `map` does not use the vector unit; `fast_map` does, so there are two builtins: `map` (element at a time, any function, any element types, all targets) and `fast_map` (vector unit, lane-pure function, ten numeric element types, AArch64 hosted). Mechanism: a token-level expansion before parsing, `parser/list_map_expand.silica`, called from `parser/parser_runner.silica`. Each distinct `map[T, U, S]` call in a unit becomes a call to a generated function `__silica_map_K`, and two ordinary functions are added to the unit: `__silica_map_K` (the call) and `__silica_map_K_run` (the loop). The loop is one tail call to itself for each element: on its first turn it makes the result list with room for every element in one block and a private copy of the source handle, and each turn calls `f` on the next element, stores the result in place and steps the copy to its tail in place, using builtins only a generated function can name. The stack does not grow with the list. No later stage knows `map`, so nothing in the type checker, SIR generator or emitters is specific to it, and a type error in a `map` call is reported at the call and names `map`. A `map` or `filter` call needs `mem(S)` of the enclosing `sequence proc[...]` block like `prepend`: E3002 when the sequence lacks it, E3001 outside any sequence, E3011 when the call's space differs from the sequence's first declared `mem` space; a sequence that declares `mem(S)` only for such a call is accepted. On the raw board targets (ESP32-S3_raw and STM32-L476RG_raw) the result of a scalar `map` is not required to fit in one contiguous block of the actor's memory: it is built from several frame blocks (STM32-L476RG_raw: pieces of 896 bytes, the first holding 52 int64 or 416 int8 elements, each further one 56 int64; ESP32-S3_raw: pieces of 1920 bytes, 116 int64 or 928 int8, then 120 int64 per block); `fast_map` on the ESP32-S3 keeps the one-block limit. Hosts are unchanged. A list element type that is not the type of a value (`discard`, an effect) is rejected with E2023 (`silica-specification.md` §8.2.4; trials `trials/error_enforcement_addition/list_element_errors_trial`). Multi-block trials: `trials/list_addition/list_map_multi_block_*`, `list_map_block_boundary_sizes`, `list_filter_multi_block`. Trials: `trials/list_addition/list_map_*` and `trials/error_enforcement_addition/list_map_errors_trial/`.
- **`filter` and `fast_filter` (implemented).** `filter[T, S](xs, f)` with `f: fn(T) -> boolean` returns a `List[T, S]` of the elements for which `f` is true, in order; the rules and error codes are in `silica-specification.md` §5.6.6. `filter` is generated by the compiler as an in-place scalar loop over the list's chunks, one element at a time, like `map`, and works for every element type and any function value on every target. Like `map`, it needs `mem(S)` of the enclosing sequence (E3002, E3001, E3011 as for `map`). `fast_filter[T, S](xs, f)` gives the same result on the vector unit, with the requirements of `fast_map`: for each 16-byte chunk of the source the function is evaluated for all lanes at once, which gives a mask, and the kept lanes are copied to the next free slots of the result. The function must be visible and lane-pure and must produce its boolean from comparisons (combined with `and`, `or`, `not` if needed): otherwise E4059, whose message names `fast_filter` and suggests `filter`. Target support is that of `fast_map`: NEON on macOS Apple Silicon and Linux AArch64, SSE2 on Linux x86-64 and `x86_64-pc_uefi`, 8-, 16- and 32-bit integer elements on ESP32-S3_raw; STM32-L476RG_raw rejects it with E2220; `x86_64-pc_uefi` compiles it with SSE2. There is no scalar fallback. It is faster than `filter` because the test runs for a whole chunk per step with no call and no branch per element on AArch64 and x86-64; the gain is smaller than `fast_map`'s because the kept elements are still copied lane by lane. No measurements are recorded yet. On the raw board targets (ESP32-S3_raw and STM32-L476RG_raw) the result of a scalar `filter` is not required to fit in one contiguous block of the actor's memory: it is built from several frame blocks (STM32-L476RG_raw: pieces of 896 bytes, the first holding 52 int64 or 416 int8 elements, each further one 56 int64; ESP32-S3_raw: pieces of 1920 bytes, 116 int64 or 928 int8, then 120 int64 per block); `fast_filter` on the ESP32-S3 keeps the one-block limit (its result block is sized for the whole source). Hosts are unchanged. A list element type that is not the type of a value (`discard`, an effect) is rejected with E2023 (`silica-specification.md` §8.2.4; trials `trials/error_enforcement_addition/list_element_errors_trial`). Multi-block trials: `trials/list_addition/list_map_multi_block_*`, `list_map_block_boundary_sizes`, `list_filter_multi_block`. **Layout of the result.** A list built by `filter` or `fast_filter` is filled from the front of its storage, so its last chunk may be partly filled; lists built by prepend have a partly filled first chunk, located by the cursor field. Every list walker is driven by the length field, so both shapes are valid. The `fast_filter` result block is sized for the whole source (the handle plus as many chunks as the source has), and an empty result is the empty list (handle 0). Trials: `trials/list_addition/list_filter_*`, `trials/list_fast_filter_addition`, `trials/list_fast_filter_narrow_addition`, `trials/error_enforcement_addition/list_fast_filter_errors_trial` and `trials/error_enforcement_addition/fast_filter_unsupported_target_trial`.
- **`reduce` and `fast_reduce` (implemented).** `reduce[T, A, S](xs, init, f)` and `reduce[T, S](xs, init, f)` (`A = T`) fold a list first element to last with any function `f: fn(A, T) -> A` on every target; `fast_reduce[T, S](xs, init, f)` with `f: fn(T, T) -> T` does it on the vector unit for integer elements and one order-independent operation. The rules and error codes are in `silica-specification.md` §5.6.7. **`reduce`** is expanded like `map`, on the tokens before parsing (`parser/list_map_expand.silica`): each distinct `reduce` instance in a unit becomes a call to a generated function `__silica_reduce_K` (the instance is marked by a `u` that starts with `%`, then the accumulator type), and two ordinary functions are added, `__silica_reduce_K` and `__silica_reduce_K_run(st, f, acc, started)`. The loop builds no list: it walks a private copy of the source handle (the `map%begin` and `map%next` builtins), binds the result of `f(acc, x)` to a name before stepping the copy, and calls itself with the new value as a tail call; an empty list gives `init`. No later stage knows `reduce`, so a type error is reported at the call and names `reduce` (E2005, E2003, E2001, E2007 for one type argument), and `mem(S)` is checked as for `map` (E3001, E3002, E3010). **`fast_reduce`** is a builtin of the type checker (`type_checker_expressions_list_primitives.silica`: three arguments E2005, integer element types only E2022, `f` of type `fn(T, T) -> T` E2003) that the SIR generator emits as `prim(list_reduce)`, with the list as inner, the initial value as right operand and the value `<element type>;@<function name>` (`list_terms@build_list_reduce_prim`). The kernel pass in `sir_inline.silica` ("fast_reduce") then looks through the function (visible, lane-pure, value so far as the token `a`) and requires one of the shapes that give the same result in any order: `a op G` or `G op a` for add, mul, band, bor and bxor, `a - G`, the minimum or the maximum of `a` and `G`, or a conditional contribution folded into `G`, where `G` is a `fast_map` kernel of the element alone; anything else is E4059 with a pointer to `reduce`. It replaces the value with `<element type>;<op>;<kernel>`. The emitters (`emit_list_reduce` in each `terms/prims/prims_list.silica`: NEON on the two AArch64 hosts, SSE2 on Linux x86-64 and `x86_64-pc_uefi`, PIE on ESP32-S3_raw) combine the elements lane by lane, one 16-byte chunk per step, and the lanes at the end; the ESP32-S3 rejects `int64`/`uint64` elements, a multiplication over 32-bit elements and a function needing more vector registers than the chip's eight (E2220, `list_reduce_pie_reason`), and `STM32-L476RG_raw` rejects every `fast_reduce`. Trials: `trials/list_addition/list_reduce_*`, `trials/list_fast_reduce_addition`, `trials/list_fast_reduce_narrow_addition`, `trials/error_enforcement_addition/list_reduce_errors_trial`, `list_fast_reduce_errors_trial` and `fast_reduce_unsupported_target_trial`.
- **Not implemented.** SIMD-width chunks (`list_chunk_vector_alignment_todo.md`). The standard collections use fold-style modules in `stdlib/data_structures` as well.
- **Trials.** `trials/list_addition/` now holds 537 `.silica` files (the inventory in section 8 lists the original design trials; later additions include `list_at_*`, the record and tuple element trials and the generated `train_list_*` sets). Tree and trial paths below written as `silica-compiler/...` are `compiler/...` and `trials/...` in the current layout.

---

## 2. Goals (semantic)

| Goal | Description |
|------|-------------|
| **Immutability** | List operations do not mutate existing abstract list values; **prepend** and related operations yield new logical lists while **reusing** shared suffix storage where defined by the representation. |
| **Head-oriented API** | Construction and observation align with **head** operations (as in the language spec); **no** middle/end removal in v1 unless the spec already commits otherwise. |
| **Erlang-like sharing** | Multiple **names** for prefixes over the same storage are **supported** without duplicating the suffix, subject to the **ownership model** in §6. |
| **Vector chunks (day 1)** | Chunks are sized to **vector-processing width** on the target (e.g. 128-bit / 256-bit on AArch64); **pack** multiple elements per chunk when `sizeof(T)` allows **and** alignment rules permit. |
| **Region integration (day 1)** | Lists **desugar** to **allocated buffers** tied to **Silica memory regions**; no “floating” pointers without region authority. |
| **Early desugaring** | The long-lived **primary** representation in the compiler pipeline is **not** a bespoke high-level “list IR” that survives to codegen; lists become **regions + buffers + linkage + metadata** as early as is practical. |
| **Kernel operations (v1)** | **Compiler-known** primitives include at least: **empty**, **prepend**, **remove_head** (or equivalent), **length** (O(1), **memoized**), **map**, **filter**, **reduce**, and **full** **`case`** on lists including **`_`** and **cons**. |
| **Materialized map/filter/reduce** | **No** separate slice/view/stream types in this pass; **map** and **filter** produce **new** `List` materializations; **reduce** is a fold. **Chained** map/filter may allocate **intermediate** lists). |

---

## 3. Surface language (reference)

The **authoritative** surface syntax and typing rules remain in [silica-specification.md](silica-specification.md), including:

- `List[ElementType, Space]` with **Collectable** on the element type (or **`Collectable`** as the element **placeholder** — §8.2.4 silica-spec) and a **memory space** `Space` from the same vocabulary as **`alloc_region(Space)`** (e.g. **`normal`**, **`atomic`**, **`normal_writethrough`** — see [memory_region_types.md](../tutorials_and_howtos/memory_region_types.md)).
- **Element type:** either a **concrete** inline `T` or **`Collectable`** resolved to concrete `T` per value flow from bindings, parameters, returns, or scrutinee types (silica-spec §8.2.4). The compiler does **not** infer element type from literal elements alone without an annotation.
- **Space `S`:** remains explicit in `List[T, S]` for a value flow; the compiler does **not** infer `S` from the enclosing `sequence` effect alone; **`S`** must **agree** with **`sequence proc[mem(S)]`** wherever list storage is **allocated** or **accessed** (§9.8).
- **List literals** and **pattern matching** use the **resolved** `List[ElementType, Space]` in patterns and annotations (same **`Space`** as the scrutinee).

**Uniformity (spec):** [silica-specification.md](silica-specification.md) §4.2.4 requires the **same** list type (after placeholder resolution) across parameters, locals, returns, literals, and patterns for one data flow. **Standard data structures** (graphs, trees, heaps, sets, maps) now use trait-oriented constructor function records for their public construction model; their generated representation records should store concrete **`List[T, S]`** fields once the collection type and constructor record have been checked. The `List[Collectable, S]` placeholder rule remains list/compiler machinery, not the standard-structure constructor strategy.

**Compile-time list data** (literals, static initialization) is handled by **ordinary compiler lowering**, not user-level macros (Silica does not have macros).

### 3.5 Memory space `S` in the list type

- **`S`** is a **type-level** (or otherwise **statically explicit**) **memory space**; **runtime** does **not** infer or dispatch on `S` for **semantics** (no **runtime** **space** inference).
- **`List[T, S]`** **carries** **`S`** across **move** and **return** so **callers** and **callees** keep a **single** **consistent** **story** with **`region(L1, S)`** for the **list’s** **owning** **region**.
- **List primitives** (`empty`, **`prepend`**, **`length`**, …): support **`List[Collectable, S]`** in their declared result/parameter types; resolve to concrete **`T`** from context when the call appears under a typed binding or argument (silica-spec §8.2.4). **Explicit** bracket instantiation at the call site (e.g. **`empty[int64, normal]()`**) remains valid when context resolution is not used. **`S`** is still not inferred from **`sequence proc[mem(S)]`** alone (see §7).

---

## 4. Physical representation (conceptual)

### 4.1 Chunks and buffers

- A **logical list** is an **ordered spine** of **chunks**.
- **All chunks of one spine** live in **one** **Silica memory region** (see §9.2). **Inter-chunk** links are **in-region** (or use handles **scoped** to that region); spines **do not** span **multiple** owning regions.
- Each **chunk** is a **fixed-capacity** buffer aligned to the **vector width** (e.g. 128 bits); **capacity in elements** depends on `T` and **packing** (§4.2).
- Chunks are **linked** (e.g. **next** pointer or handle) so traversal **stops** at the **end** of the chain **for every** `List[T, S]` that reaches that far. **Different** `List[T, S]` “views” are **different entry points** into the **same** linked structure when sharing applies.
- **Within** each **chunk**, **prepend** **fills** **from** **the** **back** **toward** **the** **front** **until** **full**, then **continues** **in** **the** **next** **chunk** (§9.5).

### 4.2 Packed scalars

- When **more than one** element of type `T` fits in a chunk **according to** `sizeof` and **alignment** rules, **pack** them in a **deterministic** order consistent with **§9.5** (exact **slot** **indices** **from** **back** **forward** **per** **chunk** must be **fixed** for vectorized access and codegen).
- **Scalar `T`** includes all primitive **`Collectable`** types in silica-spec §8.2.4, including **`uint8`–`uint64`** as well as signed integers and floats.

### 4.3 Empty list

- An **empty** list has **no** allocated chunk buffer **or** is represented by a **sentinel** empty state **without** a region-backed buffer, consistent with region and trial conventions.

### 4.4 Non-primitive elements

- Where the spec places **region references** into buffers for non-primitive `T`, follow that **indirection** model; **provenance** for pointed-to regions follows existing region rules.

### 4.5 Emitter alignment (current silica-compiler)

Sections **§2** (“**Vector chunks (day 1)**”) and **§4.1** describe chunks as **aligned to vector width on the target** (with **AArch64 examples** such as **128-bit** or **256-bit**), **packing** multiple elements per chunk when **`sizeof`**/**alignment** permit. That wording is **normative for representation goals**—slabs should eventually support **straightforward SIMD** traversal where the ISA allows.

The **living Apple Silicon emitter** (`emitter/apple_silicon_mac/terms/prims/prims_list.silica`) implements a **narrower**, **partial** slice of that intent:

| Concern | In this document | In the emitter today |
|--------|---------------------|----------------------|
| **Chunk data bytes** \(**`CDATA`**\) | Vector width × packing rules (**§4.1**, **§4.2**) | **`CDATA = max(16, elem_slot_bytes)`**, where **`elem_slot_bytes`** is derived from **`T`** only (**`chunk_elem_slot_bytes`** / **`chunk_data_bytes`**). **`16`** matches **Neon’s 128-bit lane bundle** commonly used as a “minimum vector slab,” but **is not derived from ISA / `-mcpu` / feature-matrix selection** (**fixed constant today**). |
| **Full chunk allocation** | **Chunk buffer** + linkage | **`CDATA`** bytes for **filled-back-to-front** slots (**§9.5**) plus **`8`** bytes for **`next`** and **`8`** bytes for the copy-on-write **claim** word; see file header comments in **`prims_list.silica`**. |
| **Codegen** | **§9.5** fixed layout should **admit** eventual **vector loads/stores** | **Scalar** **`LDR`/`STR`** (and width variants); **no** Neon **`LD*`** list fast paths yet. |

So: **documentation** states **SIMD-motivated sizing and packing** as the **target** behavior; **`silica-compiler`** currently uses a **fixed 128-bit-style minimum slab** (**16 bytes**) plus **scalar** helpers. Closing the gap (**256-bit slabs**, ISA-selected **`CDATA`**, **SIMD emits**, allocator **alignment**) is tracked in **[list_chunk_vector_alignment_todo.md](list_chunk_vector_alignment_todo.md)**.

---

## 5. Early desugaring

- **Target shape:** list operations **lower** to a small set of **operations** on **regions** and **buffers**: allocate chunk, write slots, link **next**, update **bundle** cursors (§6), maintain **cached length** where applicable.
- **SIR / middle-end:** **lower** **list** **operations** **to** **regions**/**buffers** **immediately** **in** **all** **paths** (§9.6); **do** **not** **retain** a **persistent** **opaque** **`List`** **node** **across** **middle-end** **passes** **for** **debugging** **or** **alternate** **paths**.

---

## 6. Ownership: linear regions and the “bundle”

### 6.1 Problem

Silica **regions** are **moved** when passed and returned; **at most one** **owning** token for a given allocation **must** be the model the **user** reasons about. **Indices** or **heads** into a buffer are **not** valid without the **accompanying** region **authority**.

### 6.2 Approach: two names, one bundle

**Sharing** (multiple logical list prefixes or **names**) is expressed **inside** **one** **movable aggregate** (the **bundle**):

- The bundle carries **one** **owning** **region** for the **entire** spine (**all** chunks of that list—§9.2) **plus** the **metadata** needed for **multiple** **entry cursors** (heads) **without** duplicating **owning** region tokens at the type level.
- The programmer **names** “views” **through** the **bundle’s API** (or through operations that **return** an **updated** bundle whose API exposes **prior** and **new** heads), **not** as **two** independent **owned** regions to the **same** storage.

### 6.3 Consequences

- **`List[T, S]`** **is** the **bundle** type: **one** **type** **carrying** **region** **authority** **for** **space** **`S`**, **plus** **cursor** **metadata** **(§9.7)**. **No** **separate** **internal** **`ListBundle[T]`** / **`ListContext[T]`** **as** **the** **“real”** **type** **with** **`List[T, S]`** **as** **a** **thin** **wrapper**—**not** **viable** **here**.
- **List** **storage** **reclamation** is **not** via **GC** or **refcount** (see **§9.4**): **only** **memory** **region** **move** **semantics** and **the** **region’s** **lifetime** **/** **deallocation** **rules**. **Chunks** **live** **only** **inside** **that** **region** (§9.2).

### 6.4 Length memoization

- **`length`** is **O(1)** via **memoization** on the **bundle** or **chunk metadata** as appropriate; **immutable** lists do **not** require **invalidation** of cached length for **v1** (no **mutable** length through interior mutation).

---

## 7. Operations (compiler-known primitives)

The following are **v1** goals (exact names match the language spec where it already defines them):

- **Construction / destruction at head:** `empty`, `prepend`, `remove_head` (or spec-equivalent).
- **Observation:** `length`, **pattern matching** with **`[]`**, cons, **`_`** (**`case`** **uses** **only** **the** **current**/**primary** **cursor**—§9.7).
- **Higher-order:** `map`, `filter`, `reduce` **materialized** to `List` / value as specified.

**Typing** and **Collectable** constraints follow the **language spec**.

**Effects and surface shape:** **List** **allocation** (literals, **`empty`**, **`prepend`**, spine **growth**) **must** appear **inside** a **`sequence`** block that **declares** the **`mem(<space>)`** effect (see **§9.3**), and **`<space>`** **must** **equal** the **`S`** in **every** **`List[T, S]`** **value** **touched** in that block (§9.8). **Canonical** shape:

```silica
sequence proc[mem(normal)]
    -- list construction / operations using that region; S in List[T, S] equals mem's space
    xs: List[int64, normal] <- [1, 2, 3]: List[int64, normal];
    result: int64 <- length[int64, normal](xs);
produces
    pure result
end
```

**`<space>`** is a **memory** **space** from the same vocabulary as **`alloc_region(<space>)`** (e.g. **`normal`**, **`normal_writethrough`**, **`atomic`**, **`normal_noncacheable`** — see **`tutorials_and_howtos/memory_region_types.md`**). **That** **same** **`mem(<space>)`** **covers** the **list** **region** and **every** **additional** **buffer** **when** **chunks** **are** **added**. If the **block** **also** **performs** **I/O** (e.g. **`print`**), **declare** **combined** **effects**, e.g. **`sequence proc[mem(normal), device_io]`** (see **`trials/list_addition/list_int64_two_primaries_shared_suffix.silica`**).

**Call sites** for list primitives: prefer **`xs: List[int64, normal] <- empty()`** or **`prepend(x, xs)`** with **`xs`** already typed; optional **`empty[int64, normal]()`** when explicit. **`Collectable`** element placeholders in stdlib list ops resolve from that context. **`S`** is not inferred from lexical `mem` alone (§3.5, §9.8).

**Named** **functions** **may** **declare** **effects** **on** **the** **signature** **when** **the** **API** **surface** **is** **fixed** (e.g. **`with mem(S)`**); **at minimum**, **put** **`sequence proc[mem(<space>)] … produces pure … end`** **inside** **the** **function** **body** **when** **the** **body** **allocates** **or** **reads** **list** **storage** (**`case`** **on** **`List[T, S]`**, **etc.**). **Recursive** **list** **walks** **repeat** **that** **sequence** **per** **call** (see **`list_int64_recursive_sum.silica`**).

---

## 8. Trials and validation

- All **executable** **trials** for **lists** live under **`silica-compiler/trials/list_addition/`**. **Each** **trial** **uses** **`sequence proc[mem(<space>)] … produces pure … end`** (and **`device_io`** **when** **printing**). **Types** **must** **use** **`List[T, S]`** **consistently** **for** **parameters**, **variables**, **literals**, **and** **patterns** **(§4.2.4** **uniform** **list** **types** **in** **silica-specification.md**). **Inventory:**
  - **`list_int64_create_literal_and_empty.silica`** — literals, **`empty`**, **`length`**; **`mem(normal)`**.
  - **`list_int64_mem_effect_sequence.silica`** — minimal **`mem(normal)`** + list + **`length`**.
  - **`list_int64_mem_writethrough.silica`** — **`mem(normal_writethrough)`** (non-**`normal`** **space**).
  - **`list_int64_prepend.silica`**, **`list_int64_remove_head.silica`** — head ops; **`mem(normal)`**.
  - **`list_int64_recursive_sum.silica`** — **recursive** **`sum_list`**; **`case`** **inside** **`sequence proc[mem(normal)]`** **(no** **`proc`** **on** **the** **function)**; **`main`** **also** **`sequence proc[mem(normal)]`** **for** **the** **literal**.
  - **`list_int64_two_primaries_shared_suffix.silica`** — two **`List[int64]`** **values**, **`case`** **on** **each** (**§6**/**§9.7**); **`mem(normal), device_io`** **for** **stdout**.
  - **`list_uint32_prepend_second_chunk.silica`** — nine **`prepend`** steps on **`List[uint32]`** after **`empty`** so **at least two** chunks on the spine are exercised (four **`uint32`** entries pack into the emitter’s **`CDATA = 16`** bytes; aligns with **§4.5**—not §4.1’s hypothetical **256-bit-only** slabs until **list_chunk_vector_alignment_todo.md** closes the gap).
- **Memory-region** trials under **`trials/memory_region_addition/`** (and related) are **prerequisites** or **cross-checks** for buffer writes and region typing. **Each** **`.silica`** **file** **includes** a **header** **comment** **stating** **that** **the** **memory** **space** **`S`** **in** **`sequence proc[mem(S)]`**, **`alloc_region(S)`**, and **`region(L1, S)`** / **`ref`** / **`buf`** **uses** **the** **same** **vocabulary** **as** **`List[T, S]`** (§3.5, §9.8).

---

## 9. Design decisions (resolved)

The following **§9** sections record **agreed** decisions for **list** **implementation** in **silica-compiler**.

### 9.1 Resolved: cursor growth

- **Cardinality over time:** The number of **cursors** in a bundle may grow **without a fixed cap** (unbounded over the lifetime of the bundle).
- **Dropping one cursor:** A **single** cursor may be **dropped** while the **bundle** remains **live** and **other** cursors remain **valid**. Dropping a cursor **does not** by itself **destroy** the bundle or **free** the **region** if other cursors still **reference** storage; it **removes** one **entry point** from the bundle’s **cursor set** (implementation: shrink or tombstone **metadata** as defined by the runtime). **Reclamation** of **storage** **reachable** **only** **from** **dropped** **cursors** **follows** **§9.4** (no **GC** / **refcount**; **region** **move** **only**).

### 9.2 Resolved: one region per spine

- **All** chunks belonging to **one** list **spine** (one **linked** chain of buffers for a **single** logical list’s storage graph) **must** reside in **one** **Silica memory region**.
- **Rationale:** **One** **move** of the **bundle** carries **one** **region** authority; **inter-chunk** pointers never **cross** region boundaries for the **same** spine. **Growth** (new chunk when a buffer fills) **allocates** **inside** that **same** region per the region’s **growth** rules.
- **Non-primitive** elements that **point** at **other** regions (e.g. nested **values**) follow **existing** region rules; only the **list spine’s** **chunk buffers** are constrained **here**.

### 9.3 Resolved: effects for list allocation

- **Declaration:** **List** **allocation** **requires** a **`mem(<space>)`** **effect** on the **`sequence`** **block** (the **memory** **space** matches **region** **policy**, e.g. **`mem(normal)`**, **`mem(normal_writethrough)`**, **`mem(atomic)`**, **`mem(normal_noncacheable)`** — see **`memory_region_types.md`**).
- **Surface** **shape:** **`sequence proc[mem(<space>)]`** … **statements** … **`produces`** **`pure`** **`<value>`** **`end`**. **Combined** **with** **I/O:** **`sequence proc[mem(<space>), device_io]`** when **needed** (see **`list_int64_two_primaries_shared_suffix.silica`**).
- **Reuse:** **That** **same** **`mem(<space>)`** is **reused** **every** time a **new** **buffer** is **added** to **that** **region**—including **each** **additional** **chunk** when the **spine** **grows** inside a **single** **region** (§9.2). **No** **separate** **effect** **binding** per **buffer** **append**; **growth** **stays** under the **same** **`mem`** **declaration** established for **that** **list’s** **region**.

### 9.4 Resolved: runtime strategy under the bundle

- **No** **tracing** **garbage** **collection** and **no** **reference** **counting** for **list** **spine** **storage** (**neither** **in** **the** **language** **nor** **hidden** **in** **the** **list** **runtime** **for** **chunks**).
- **Ownership** **and** **reclamation** **are** **memory** **region** **semantics** **only:** **the** **bundle** **moves** **with** **its** **region** **authority**; **all** **chunks** **are** **allocated** **inside** **that** **region** (§9.2). **Lifetime** **ends** when **the** **region** **is** **dropped** **or** **moved** **out** **of** **scope** **per** **Silica’s** **linear** **region** **rules**—**not** **per** **chunk** **refcount** **or** **GC**.
- **Implication:** **Erlang-like** **structural** **sharing** **must** **be** **expressed** **without** **two** **independent** **owning** **region** **tokens** **to** **the** **same** **bytes**—**i.e.** **through** **the** **bundle** **model** (§6.2) **and** **cursor** **metadata** **within** **one** **moved** **value**, **not** **through** **shared** **heap** **cells** **with** **RC**/**GC**.

### 9.5 Resolved: chunk fill direction

- **First** **element** **in** **a** **chunk** **occupies** **the** **back** **of** **that** **chunk’s** **buffer** (**last** **slot** **in** **the** **chunk’s** **element** **ordering** **for** **prepend** **growth**).
- **Further** **prepends** **fill** **the** **chunk** **from** **that** **back** **toward** **the** **front** **until** **the** **chunk** **is** **full**.
- When **no** **room** **remains** **in** **the** **current** **chunk**, **prepend** **continues** **in** **the** **next** **chunk** **in** **the** **spine** (**linked** **per** §9.2). **Vectorized** **loads**/**stores** **must** **agree** **with** **this** **fixed** **layout** **per** **chunk** **width** **and** **`T`** **packing** (§4.2).

### 9.6 Resolved: SIR staging

- **Lower** **immediately** **in** **all** **paths:** **list** **values** **do** **not** **use** a **retained** **intermediate** **`List`** **representation** **in** **SIR** (or **equivalent**) **across** **passes** **for** **debugging**, **optional** **pipelines**, or **backend** **branching**. **Every** **path** **that** **constructs** **or** **consumes** **a** **list** **lowers** **promptly** **to** **the** **region** + **buffer** + **bundle** **model** (§5). **Transient** **scratch** **during** **a** **single** **lowering** **step** is **allowed**; **no** **persistent** **staging** **layer**.

### 9.7 Resolved: `List[T, S]` surface and `case` / cursors

- **`List[T, S]`** **is** **not** **a** **thin** **wrapper** **around** **another** **named** **bundle** **type:** **`List[T, S]`** **is** **the** **concrete** **type** **denoting** **region** **(in** **space** **`S`**) **+** **cursor** **set** **+** **associated** **metadata** **for** **list** **storage** **(§6)**. **No** **separate** **user-facing** `ListBundle[T]` / `ListContext[T]` **as** **the** **authoritative** **implementation** **type**.
- **`case`** **on** **a** **`List[T, S]`** **always** **matches** **against** **the** **current**/**primary** **list** **using** **its** **designated** **cursor** **only**; **patterns** **do** **not** **take** **a** **cursor** **parameter**. **Pattern** **types** **use** **the** **same** **`List[T, S]`** **as** **the** **scrutinee**.
- **Other** **cursors** (**secondary** **heads**, **historical** **prefixes**, **etc.**) **are** **held** **in** **ordinary** **variables** **when** **needed**; **when** **a** **variable** **binding** **ends** **(scope** **exit**), **that** **cursor** **is** **removed** **from** **the** **bundle** **metadata** **together** **with** **its** **head** **reference** **into** **the** **region** **(same** **discipline** **as** **explicit** **cursor** **drop**—§9.1).

### 9.8 Resolved: effect checker alignment (explicit `S`, moves, returns)

- **Static** **rule:** **every** **`sequence proc[mem(S)]`** **block** **that** **allocates**, **grows**, **or** **pattern-matches** **a** **list** **must** **use** **the** **same** **`S`** **as** **the** **`List[T, S]`** **types** **of** **all** **list** **values** **accessed** **in** **that** **block**. **No** **inferring** **`S`** **only** **from** **the** **block** **effect** **while** **the** **value** **type** **is** **silent** **—** **`S`** **is** **part** **of** **`List[T, S]`** **(§3.5)**.
- **Moves** **and** **returns:** **`S`** **is** **preserved** **in** **the** **type** **`List[T, S]`**; **callees** **cannot** **honestly** **declare** **`mem(S′)`** **for** **list** **work** **unless** **`S′`** **=** **`S`** **(unless** **the** **language** **defines** **a** **sound** **widening** **—** **none** **is** **assumed** **here** **for** **distinct** **spaces).
- **Region** **trials** **and** **list** **trials** **share** **one** **memory-space** **vocabulary**; **`trials/memory_region_addition/`** **headers** **cross-reference** **this** **document** **for** **`List[T, S]`**.

---

## 10. References

- [silica-specification.md](silica-specification.md) — language definition for lists, literals, patterns.
- [silica-compiler-code-organization.md](silica-compiler-code-organization.md) — parser/codegen file names for lists, patterns, types.
- `silica-compiler/tutorials_and_howtos/memory_region_types.md` — region spaces and allocation examples.
- `silica-compiler/trials/list_addition/` — executable trials.
- `silica-compiler/tutorials_and_howtos/list_memory_space_and_effects.md` — **lists**, **`mem(S)`**, and **`List[T, S]`** alignment with **regions**.
- [list_chunk_vector_alignment_todo.md](list_chunk_vector_alignment_todo.md) — **TODO:** chunk SIMD width, allocator alignment, and vectorized emits vs §4.5.

---

## Document history

| Version | Summary |
|---------|---------|
| 1.0 | Initial design: desugaring, chunks, bundle ownership, v1 kernel, out-of-scope items, open questions. |
| 1.1 | Resolved §9.2 cursor growth: unbounded cursors; single cursor droppable while bundle and others live. |
| 1.2 | Resolved one region per spine: all chunks of a list spine live in one Silica memory region (§9.2). |
| 1.3 | Resolved effects §9.3: `mem` type effect for list allocation; same `mem` reused for each new buffer in the region. |
| 1.4 | Resolved §9.4 runtime: no GC, no refcount; region move only; chunks live in the region. |
| 1.5 | Resolved §9.5 chunk fill: first element at back of chunk; prepend fills toward front until full; then next chunk. |
| 1.6 | Resolved §9.6 SIR: lower immediately in all paths; no retained staging List IR. |
| 1.7 | Resolved §9.7: `List[T]` is the bundle (no thin wrapper); `case` uses primary cursor; other cursors in variables, removed at scope end. |
| 1.8 | §8 trials: list_addition files aligned with design (headers, mem sequence, two primaries). |
| 1.9 | §7/§8/§9.3: canonical `sequence proc[mem(<space>)]` shape; trial inventory + writethrough example; spec cross-ref. |
| 1.10 | §8: `list_uint32_prepend_second_chunk.silica` (nine prepends; ≥2 chunk buffers for 128/256-bit layouts). |
| 1.11 | §8: `list_int64_recursive_sum.silica` (recursive function over list). |
| 1.12 | §7/§8: effects only on `sequence` (not function return types); `list_int64_recursive_sum` uses inner `sequence proc[mem(normal)]`. |
| 1.13 | §3.5 `List[T, S]` and explicit memory space; §9.8 effect checker alignment; §7/§9.7 updated; `memory_region_addition` trial headers cross-reference; optional `with mem(S)` on functions. |
| 1.14 | §3/§8: uniform list types—parameters, variables, literals, patterns must match; cross-ref silica-specification §4.2.4; trials use consistent `List[T, S]`. |
| 1.15 | §4.5 emitter alignment vs §2/§4.1 vector-chunk wording; §8 trial wording for multi-chunk `uint32`; cross-ref **list_chunk_vector_alignment_todo.md**. |
| 1.16 | Implementation status (2026-10-16): `mem(S)` syntax in code, handle and chunk layout with claim word, copy-on-write prepend, boxed elements, map/filter/reduce not implemented (later rows record each as it landed). |
| 1.17 | `fast_map` implemented with NEON on macOS Apple Silicon and Linux AArch64 (type check, `list_map` prim, map kernels in `sir_inline.silica`, `emit_list_map`); E2022 and E4059; Linux x86-64 lowered with SSE2 (the three list suites pass on macOS, Linux AArch64 and Linux x86-64); ESP32-S3_raw, STM32-L476RG_raw and UEFI rejected with E2220 before assembly at this revision (UEFI and the ESP32-S3 were lowered later, see 1.20); `filter` and `reduce` still open. |
| 1.18 | `map` added: element at a time, any function value and element types, all targets, by token-level expansion before parsing (`parser/list_map_expand.silica`); its trials have since passed. `filter` and `reduce` still open at this revision. |
| 1.19 | `filter` (scalar, every target) and `fast_filter` (vector unit, the targets of `fast_map`) added; the result is filled from the front of its storage; `reduce` still open. |
| 1.20 | `reduce` (every target, token expansion) and `fast_reduce` (vector unit, integer elements, `prim(list_reduce)` and the kernel pass) added; `x86_64-pc_uefi` lowers `fast_map`, `fast_filter` and `fast_reduce` with SSE2; ESP32-S3_raw lowers the three for 8-, 16- and 32-bit integers; `STM32-L476RG_raw` rejects the three with E2220. |
