# Native Thumb-2 board emitter (PQC request item 20, stage (d))

**Status:** Design, 2026-12-11. Slices 1 and 2 are built (2026-12-12) and slice 4 (actor primitives, behaviour results, sum compare) is built and run on the physical Nucleo (2026-12-14); section 3.7 records what slice 2 does, section 3.11 what slice 4 adds, and section 4 the measured sizes. This is a design record for one piece of work, not a specification; where it disagrees with [silica-specification.md](../silica-specification.md), the specification wins.

**Decisions taken by Lee (2026-12-11):**

| Question | Decision |
| --- | --- |
| How is the size problem fixed | Go straight to a **native emitter** that walks SIR and writes Thumb-2 directly. |
| Stage (b), out-of-line aux-stack entries | **Dropped.** It would be thrown away by the native emitter. |
| Stage (a), "the body is emitted twice" | **No change.** `L_tcob_<fn>` is a label, not a second body (section 2.3). |
| Order of work | Slice by slice, with a **per-function fallback** to today's VR path (section 7). |
| Call protocol | **Step 1** keeps today's boundary convention, so native and VR functions mix. **Step 2** only once every function is native. |
| Code layout | The ISA-independent part is written **once**, against a machine layer. Cortex-M4 first, Xtensa (ESP32-S3) later. |

**Related documents**

| Document | Role here |
| --- | --- |
| [target_platform_packs_design.md](../target_platform_packs_design.md) | The ISA layer and platform pack split this design plugs into |
| [esp32s3_xtensa_port.md](esp32s3_xtensa_port.md) | The Xtensa port; the second user of the shared part |
| `emitter/STM32-L476RG_raw/board/README.md` | Today's VR model, frame and runtime |
| PQC `docs/needed-silica-changes.md`, items 12 and 20 | The request and PQC's measurements |

---

## 1. Purpose and measured problem

PQC's AES-256-GCM module is about 101 KB of Cortex-M4 code. AES-256-GCM is usually a few KB. The cause is general: every module is several times larger than it needs to be.

PQC's measurements (2026-12-09 to 2026-12-11):

- A function whose body is one call costs about 870 bytes.
- One `read_buf` / `write_buf` pair is 300 to 600 bytes.
- A ten-line function, `fill_tag16`, is 1.5 KB: 156 `ldr.w`, 101 `str.w` and 11 calls to `silica_rt_aux_grow`.
- The `session_actor_kat` image is 1,250,849 bytes against 1,048,576 bytes of flash. Without the test's own modules, the extension and runtime are 1,170,366 bytes, about 122 KB too many.
- Silica's own Nucleo trials had to be split to link: three existing trials (76 to 102 KB of `.text`) and three new ones of 430 to 510 lines each (85 to 93 KB).

Baseline from the yardstick script (`.text` bytes per function, STM32-L476RG_raw, main at 8c734989c6):

| Sample | Function | `.text` bytes |
| --- | --- | --- |
| tag16 | `load_tag16` | 592 |
| tag16 | `fill_tag16` | 1,532 |
| tag16 | `set_tag16` | 528 |
| tag16 | `show_tag16` | 280 |
| tag16 | `show_all16` | 1,060 |
| tag16 | `main` | 1,664 |
| tag16 | total | 5,716 |
| train_int16_recur_0004 | `steps` (a two-arm case, one tail call) | 568 |
| train_int16_recur_0004 | total | 1,476 |
| bulk_keccak_style_absorb | total | 19,432 |
| view_read_write | total | 6,576 |
| byte_order_read_values | total | 7,240 |

`steps` is 144 instruction lines today. A hand-written Thumb-2 version is about 12.

What PQC asks for (item 20): real register allocation for the 32-bit target, 32-bit index arithmetic on it, and hoisted bounds checks (item 12). The run-time check stays wherever the compiler cannot prove the index in range.

## 2. Today's model and why it is large

### 2.1 The model

The board emitters are the ESP32-S3 emitter with its Xtensa helper layer replaced. Every emitter site names AArch64-style virtual registers (VRs: X0-X30, W, D/S/H, SP, X29) as strings. It calls 86 exported helpers of `shared/arm_{isa,mem,float,frame}.silica` (909 call sites). Each helper returns finished Thumb-2 text for one AArch64-style instruction. No pass sees a whole function at the VR level.

- Every X-class VR is a 64-bit `(lo, hi)` pair.
- Homes: X0-X2 and X9 in r0-r7; X3-X8 and D0-D7 in the register block that r9 points to (TP); everything else, including the emitter's X16/X17 scratch, in 8-byte frame slots `SVR_Xnn`.
- r8, r10, r11 and r12 are helper scratch.
- SP is the auxiliary stack pointer, a word in the TP block. The emitter parks operands and call arguments on it with AArch64-style pushes.
- Every reservation, release and restore of SP compares against the chunk limit or top and may call `silica_rt_aux_grow` or `silica_rt_aux_release`.

### 2.2 Why it is large

1. Every value is two words, so every operation is two loads, an operation on each half, and two stores.
2. Operands move through fixed roles (X9, X10, X16, X17, X0). The moves stay even when a value is already in a register.
3. Operands and arguments are parked on the auxiliary stack. A reservation (`SUB SP,#16`) is 38 bytes, a release (`ADD SP,#k`) is 26 bytes, a restore (`MOV SP,<saved>`) is 28 bytes. In a corpus of committed goldens (356,521 instruction lines) there are 7,026 reservations, 6,684 releases and 3,926 restores: about 551 KB of roughly 1.25 MB of text.
4. A buffer index is a 64-bit pair, compared as a pair, with its own inline abort call behind a materialised flag.

`n - 1` on an int16 loads the X19 slot, moves into X9, stores a constant into the X10 slot (two stores), reloads X10, subtracts, stores X16 (two stores), reloads X16 (two loads), and pushes to the auxiliary stack (38 bytes).

### 2.3 What is not the cause

PQC read "a tail-recursive body is emitted twice" from `nm` and objdump. It is not. `tco_body_label` puts the label `L_tcob_<fn>:` between the prologue and the one body. `tco_restart_stub` puts the stub `L_tco_<fn>:` after the epilogue (reset SP and floor, move the parameters to their homes, `b L_tcob_<fn>`). The body text is concatenated once. The two labels are not `.L` locals, so they are ordinary ELF symbols, and the function symbol has no `.size`. Tools therefore show one function as two or three symbols, with most bytes under `L_tcob_<fn>`. The baseline measurement confirms that calls in a tail-recursive function appear once. Nothing is removed from `.text`, and no change is made. (Making the labels `.L` locals and adding `.size` would change about 12,000 `st_nucleo` goldens for no size gain.)

### 2.4 Why a smaller fix does not work

Stage (b) was to keep every aux-stack check but move it out of line, with one `bl` per push or pop: about 38 to 4 bytes per reservation. It is behaviour-identical but costs a call and return per push on the hot path, and the pushes remain. The native emitter does not park values on the auxiliary stack at all, so (b) would be removed again. It is dropped.

"Reserve the function's maximum once at entry" is not sound under the chunk-15 memory model. SP moves for more than the function's own pushes: `silica_rt_dyn_alloc` puts frame allocations under the transient pushes, `silica_rt_adopt` makes the callee's frame part of this one, and a user call can return with SP lowered. Also the release side cannot be dropped: a grow moves SP to a new chunk and the chunk is popped by the matching release. Changing this is a redesign of the grow, mirror and pop protocol on two runtimes. It is out of scope.

A register allocator inside the VR layer (option (i) of the notes) was weighed and not chosen. The helpers would return VR-level instructions and a linear-scan pass would assign machine registers. Estimate: 2,500 to 3,500 lines for about a 2x gain. The stream stays AArch64-shaped (operands through X9/X10/X16/X17, pair arithmetic, pushes), width inference is weak at that level (a pointer is loaded with an X-form `LDR`), and every helper's hidden scratch assumption would have to be rediscovered, with failures found one trial at a time. It has no path to the step 2 call convention.

## 3. The design

A new emitter walks SIR directly and writes Thumb-2 for 32-bit registers. It sits behind today's call boundary and the runtime, which do not change in step 1.

### 3.1 Value classes

Every SIR value node carries its `type_name`, so the width of every value is known at emission. Each value gets one class.

| Class | Types | Held in |
| --- | --- | --- |
| W | bool, atom, int8..int32, uint8..uint32, and every pointer (string, list, record, tuple, buf, region, actor_ref, closure) | one core register |
| P | int64, uint64 | a register pair |
| F | float32 | an FPU S register (FPv4-SP) |
| D | float64 | a register pair, soft float (`__aeabi_*`) as today |

Narrow integers are kept in registers in the width and extension of their type. Arithmetic on int8, int16 and uint8, uint16 narrows after the operation, as the type requires.

### 3.2 Memory layout does not change

Layouts stay the hosted ones: 8-byte fields, 24-byte list cells and string headers. The runtime's copier, descriptors, state chains and message buffers (262 `silica_rt_*` entries, 15,904 lines of `.S`) depend on them. A W value is stored to its 8-byte field as one word plus a high word, and loaded as one word. What the high word must be is open question 1 in section 12.

### 3.3 Allocation

SIR is a tree with explicit lets, so two bindings interfere exactly when one is a lexical ancestor of the other. The analysis for this already exists as `ra_last_use` and `ra_colour_at` in `apple_silicon_mac/emitter_core.silica` (RA1/RA2, never wired into codegen). The native emitter walks the let tree, so it reuses it directly: a binding's colour is the smallest colour not held by a live lexical ancestor. It is a bitmask over bindings identified by node index, delivered out of band.

- Colours map to r4-r8, r10 and r11 (seven; r9 stays TP) for W, and to two colours for P.
- A colour past the registers is a 4- or 8-byte slot in the machine frame at `[sp, #off]`.
- A binding live across a user call gets a frame-slot colour in step 1, because every register is caller-saved at the boundary (section 3.5). A binding not live across a call gets a register.

This is an assumption to be checked in slice 1: that the existing analysis, written for the Apple Silicon emitter, needs no change beyond reading its results.

### 3.4 Temporaries

Expression temporaries use r0-r3, r12 and lr, assigned by Sethi-Ullman order. An operand that must survive a call is stored in a frame slot the function already owns. It is never pushed on the auxiliary stack. That is what removes the checks of stage (b) altogether.

### 3.5 Frames and the chunk-15 memory model

The native emitter keeps the chunk-15 contract unchanged:

- `FRAME_ENTER n` and `FRAME_LEAVE`, the machine-stack check against `VRG_MLIMIT` and `silica_rt_stack_grow`.
- The frame record at `SFP` (entry SP, caller's floor, pre-call SP).
- Aggregates in node-indexed frame regions off X29; frame allocation, adoption and evacuation calls as today.
- The per-function `.rodata.silica_fnames` record and the `FRAME_ENTER` stack check stay. Both are runtime contracts.

The auxiliary stack is then touched only by frame allocations, adoption and evacuation, which are runtime calls already. Frame size shrinks because the 8-byte `SVR_Xnn` slots go; the machine-frame slots are 4 or 8 bytes by class.

### 3.6 Calls

**Step 1: today's boundary convention, exactly.** Arguments as pairs in X0-X7 (r0:r1, r2:r3, r4:r5, then the TP block), everything caller-saved, the same frame record and floor, the same FRAME_ENTER/LEAVE and adoption protocol. A W argument is passed as a pair with the high word set by the rule of open question 1. Native and VR functions call each other freely. The runtime and its entries are untouched. A function is emitted natively only when every node kind and primitive in it is supported; otherwise it goes through the VR path (section 3.9). No callee-saved pushes are needed.

**Step 2: only once every function is native.**

- One-word arguments in single registers (AAPCS: r0-r3, then the stack).
- r4-r8, r10 and r11 callee-saved, pushed and popped in the prologue and epilogue.
- Runtime entries take one-word arguments. This changes the entry stubs, and can be done per entry family.
- The `SVR_LC` save around a libgcc call disappears, because live values are in callee-saved registers.

Step 2 is not started while any function can still fall back, because a VR function cannot honour the new convention.

### 3.7 Buffers and bounds checks (item 12 built in)

Today's VR path (`terms/prims/prims_memory.silica`) evaluates the index as a 64-bit pair into X2, the buffer into X1, loads the length word into X17 (a frame slot) or uses a view's literal length, runs `xt_cmp_flag HS` on 64-bit pairs into r10, then `cmp r10,#0; beq.w; bl silica_rt_buf_bounds_failed`, then `[X1, X2, LSL #s]`.

**What slice 2 does.** The native emitter handles these buffer forms:

- Pointers (string, lifetime, region, buf and buf_view in the normal space with integer elements) are one-word W values as parameters, bindings and arguments. They are never the result of a call or of a function.
- `read_buf` and `write_buf` on buffers and on views, the twelve byte-order word prims (`read_buf_le16`/`be16`/`le32`/`be32`/`le64`/`be64` and the matching `write_buf_*`), `view_buf`, `view_view`, `buf_length_check`, `xor_buf` and `copy_buf`.
- In `main`: `fresh_lifetime`, `alloc_region(normal)` and `alloc_buf` with a literal count.

**One-word index and one compare.** A buffer length on a board is below 2^32. So `idx <u len` on 64-bit pairs is `idx.hi == 0 and idx.lo <u len.lo`. The check is a test of the index's high word (dropped when the index's SIR type is one word), then one unsigned compare of the low word with the length. Both branch to one shared stub per function, `.Lbb_<fn>: bl silica_rt_buf_bounds_failed`, placed after the body and never fallen into. The address uses the low word only. A signed one-word index is compared as unsigned, which also catches negatives. `silica_rt_buf_bounds_failed` is called as before, so abort reporting is unchanged. The high-word test comes first in every form: the length word is not loaded into the index's high register before it.

**When a check is dropped.** Only where it cannot fail:

1. A literal index on a view. A view's length is its type's literal N by construction, `view_buf` and `view_view` check it when the view is made, and the type checker rejects a literal index at or past N (E2314).
2. A literal index on a buffer bound in the same function by `alloc_buf` with a literal count.

A buffer parameter whose type has a literal N is not a proof. The type checker accepts `b: buf(L, normal, uint8, 16) <- alloc_buf(r, n)` with a run-time `n` (E2313 fires only when both numbers are literals and differ), so the N in a type does not bound the run-time length.

**Loop hoisting was not done.** Hoisting needs a range fact inside the function that holds the loop. A Silica loop is a self tail call whose index is a function parameter, so nothing about the index is provable inside one function: the entry value is unknown and a negative start cannot be excluded. The check that remains is the high-word test and one unsigned compare, which is already the whole check. Hoisting depends on an open question (section 7, item 3): a literal-N buffer type becoming a proof. A range fact carried across calls (for example PQC's `set_tag16(r, b, i, ..)` called from a loop) would need inlining (item 2) or a fact in the callee's signature. That is not proposed here.

**Other forms in slice 2.** Shifts and rotates (`shl`, `shr`, `sar`, `rotl`, `rotr`, on one-word values with a literal or run-time amount, and on pairs with a literal amount), `bnot`, negation, the 64-bit multiply of a pair, width conversions, `byte_at`, and the integer, string and boolean prints (a string constant is a label and a byte length). A native `main` calls the three registry init functions first. A frame that allocates (`alloc_buf`) saves the pre-call SP at `[SFP+8]`, restores it after each call, and arms `dyn_release_asm` before a call listed in `dr_call_nodes`.

**The generator is dropped.** `emitter_shared/native_emitter.silica` is edited directly. The template and `expand.py` used in slice 1 are stale and must not be run.

**Fallback report.** `native_report_fallbacks()` in `emitter_core.silica` is a compile-time switch. It is false in the tree. When true, each refused function gets a `# native fallback` line with its reason in the `.sams`. It must stay false for any compiler whose output is compared with goldens.

**What still falls back to the VR path** (per function, section 3.9):

- floats (float32 and float64);
- lists, records, tuples, closures and function-pointer constants, and actor primitives;
- a call whose result is not an integer, a boolean or an atom;
- string operations beyond constants, `byte_at` and print (for example `string_contains`, `concat`);
- pair `/` and `%`, and pair shifts and rotates by a run-time amount;
- `fill_buf`, `zeroize`, `random_bytes` and the constant-time prims;
- buffers and regions outside the normal space, and buffers with non-integer elements;
- `alloc_buf` with a run-time count, or inside a tail-recursive loop;
- `print_char`, `print_atom` and the float prints;
- a `main` whose body is a single call;
- a frame of more than 1024 bytes of slots, and an expression that needs more than four temporaries.

### 3.8 Machine layer interface

The walker, value classes, colouring, call protocol and chunk-15 frame logic are ISA-independent. They are written once, in a shared module, against a small machine layer with physical registers. Estimated interface (the exact list is part of slice 1):

- Register file description: allocatable registers, those kept across a call, those not, temporaries, TP.
- `mov`, load constant, load symbol address.
- add, sub, and, or, xor, shifts, multiply, each with an immediate or register operand, on a word.
- Load and store of a word, half and byte at `reg + off`, signed and unsigned.
- Compare and branch to a label (Xtensa has no flags; Thumb-2 has).
- Call (direct, indirect), return.
- Pair operations: add, sub with carry, compare.
- Frame slot access at `[sp, #off]`.
- Encoding choice (16- or 32-bit Thumb forms) stays inside the layer.

Estimate: about 1,200 to 1,800 lines per ISA. This is the ISA layer of the target-platform-packs design, with the board pack supplying the frame and runtime entry conventions. Per that design the ISA layer is reviewed closely by a human. The shared part lives once, not copied per tree as the term emitters are today.

### 3.9 Fallback

Per function. The native emitter first checks the function's SIR: every node kind and every primitive must be on its supported list. If any is not, the function is emitted by the VR path unchanged. The decision is made before any text is written, so a function is never half native.

- The supported list is a single table in the emitter, and the number of functions that fall back is reported (a build option prints each fallback and its reason). The goal is zero.
- The boundary convention (step 1) is the only thing the two paths share, so each path is tested by the existing suites.
- A function containing something unsupported may still contain a supported call to a native function; the call crosses the boundary like any other.

### 3.10 What is reused and what is rewritten

Reused unchanged: the SIR helpers, type predicates (`reg_conventions`), atom and literal tables, module linkage, descriptors, the copier interface (`term_message_copy`), record layout, the per-function analyses in `emitter_core` (`tco_tail_self_calls`, `rp_call_nodes`, `dr_call_nodes`, `agg_offset_table`, the sret rules), the frame macros in `control.silica`, and the whole runtime.

Rewritten: the term emitters (`terms/*.silica`, 24,470 lines today, mostly AArch64 register choreography), as an estimated 10,000 to 14,000 lines. They cover const, var and let; case and patterns; calls and tail calls; arithmetic and comparison per class; aggregates in frame regions; buffers; and the actor, string and list primitives (mostly argument marshalling for runtime calls).

### 3.11 Actor primitives and behaviour results (slice 4)

Slice 4 moves the actor primitives, behaviour results and sum comparison onto the native path. Strings, lists, closures with captures and floats still fall back.

**Actor primitives are islands.** About 70 primitives (`spawn` and its registered, supervisor and dangerous forms, `send`, `cast`, `call` and their registered and timed forms, `self`, `link`, `unlink`, `monitor`, `demonitor`, `kill_abnormal`, `stop_self`, `send_after`, `cancel_timer`, `stack_policy`, `state_policy`, `migrate_actor`, `wait_for_exit`, `cast_exit` and the rest of `prims_actors@is_actor_prim`) are each a runtime contract: a message copied through the type's root-word descriptor into a mailbox buffer, a state descriptor, a trampoline, and a mapping from runtime codes to the program's atom indices. Re-writing them natively cannot be shown identical to the VR text, so the native walker does not. It computes the operands in its own registers and frame slots, writes them to X9 / X10 (and X11 for the message primitives and the spawning forms with a tuple right side), and invokes a per-site assembler macro `NISL<node>` that `emitter_core` defines with the VR path's own text for the node (`prims_actors` `emit_prim_op` and `emit_prim_op_with_atoms`, destination X0). The result is read from r0:r1. This is the device `NPOST<node>` already uses for calls (slice 3). The island is identical to the VR path by construction; the size win is in the operand code and in the rest of the function. Every register is lost over an island (the primitive is a call), so the slice 1 invariant covers it, and a frame with an island uses the dynamic call form (pre-call SP saved at `[SFP+8]`).

`emitter_core` lays out the `SVR_X<nn>` homes that an island text and a behaviour epilogue name, above the walker's slots (the VR base is the slot total rounded to 8). A VR text that names an `[X29, #-N]` slot makes the function fall back.

**Handles are P values.** `actor_ref`, `dangerous_actor_ref`, `device_actor_ref`, `supervisor_ref`, `timer_ref`, `monitor_ref`, `stack_policy`, `state_policy` and `fn_ptr` are held in both words, as the VR path holds them in an X register, so they are not W values and not in `cls_scalar`. They compare as a pair. A user call that returns one goes through `NPOST`, where the VR path's `call_post_sp_asm` decides by type.

**Function-pointer constants.** A function name used as a value is a constant of type `fn_ptr` whose value is the callee's label. It is loaded as an address and passed as a P value. A non-capturing lambda is the same constant.

**Flat word blocks.** The message of a `cast` or `call` and the policy tuple of `spawn` are untyped `tuple_make` chains, one 8-byte word per element. `ev_lit` builds such a chain in a region chosen by node (`rg_walk` and `make_bytes` count the elements with `count_flat_elements`), or in a dynamic block when the call form needs one. A chain whose last right side is a typed `tuple_make` is refused (the function falls back).

**Behaviour results.** A function whose result is `(:reply, R, S)` or `(:no_reply, S)` (`behavior_return_uses_actor_sret_tuple`) has, on the VR path, a convention word before its entry, one word per parameter in X0 onward, the reply buffer's address in the register after the parameters, and the result tuple built in that buffer; its epilogue runs `behaviour_result_move_asm`, which copies the reply into the caller's stack and retires the state descriptor and buffer for the end of the dispatch. A function of this shape is native when every result position of its body (the body root, let bodies and case arms) is a tuple literal of the result type, built in the reply buffer which the native entry parks in a slot, or a call to another function of the shape, to which the buffer is handed in the register after the arguments (at most 7 arguments; `NPOST` after). `emitter_core` adds the convention word and the `behaviour_result_move_asm` text around the native body, so the dispatcher sees what it saw before. No other `tuple_make` may be reachable by the VR path's `_tuple_sret` binding (`no_bare_make`): a bare tuple literal outside result position, as in `(:reply, g((1, 2)), s)`, would be built in the buffer by the VR path and is not copied, so such a function falls back. A behaviour whose body is a call (kind 5) falls back (`_x2root`). `record_make` ignores the binding, so a record state is built where the native path builds any record. The tail-call optimisation is off for these functions (`tco_eligible` is false).

**A let that repeats its body.** The SIR builds `let _ = L in L` for a sequence whose last statement is a cast. The VR emitter emits only the body (`term_emit_kind_let`, `let_duplicates_same_case`). The native `ev_let` now makes the same test; without it a duplicated actor primitive would run twice.

**Slot area cap.** The cap on a native function's slot area is 4,096 bytes (it was 1,024). `ns_mark` records the size and its 256-byte band (`NS<n>; NB<n/256>;`), and `frame_slots` probes the bands from the smallest, so a function with dozens of spawns no longer hits the "frame" refusal. A function with 150 spawn sites still exceeds the cap and falls back.

**Pair compare operands.** A pair arithmetic or compare operand that is a light expression is computed in a scratch pair when no temporary pair is free, so `now - state.t0 >= k` as an argument of a print no longer runs out of temporaries. A discarded `let`'s value is computed in the first free registers, which removed a `mov r2, r1 / mov r1, r0` after a discarded pair result.

**Equality on aggregates.** `==` and `!=` on tuples and on records are type errors (E2003, sect10.3.1), so there is no aggregate equality to emit; `compile_defects_tuple_equality_rejected_addition` covers both. On a sum value the VR path compares the one word, which for a tuple variant is the pointer, so two separately built `(:some, 4)` values are `!=`, and a sum compared with an atom or with itself is well defined. The native `ev_cmp` does the same word compare, as it does for handles (a pair compare). That one-word compare is the specified semantics, identity (Lee, 2026-12-14; specification section 7.4, "Equality on sum values"): contents are never compared, and `sum_equality_identity` pins it.

## 4. Slices

Each slice is merged only when its gates pass. A function that uses anything from a later slice falls back.

**Slice 1: scalars, let, case, calls, tail calls.**
Covers: const, var, let; integer and bitwise arithmetic and comparisons on every width (including P class); case on scalars and atoms; direct calls under the step 1 convention; self tail calls (the `L_tcob_` / `L_tco_` shape stays); the machine layer for Thumb-2; the colouring wired to codegen. Estimate: 6,000 to 8,000 lines including the machine layer. First measurable result: `train_int16_recur_0004_steps` (568 B) and the `tag16` functions that have no buffer access.

**Slice 2: buffers, with item 12 built in. Done 2026-12-12.**
Covers: `read_buf`, `write_buf`, views, the byte-order word prims, `xor_buf`, `copy_buf`, shifts and rotates, prints, and a native `main` (section 3.7); the one-word index and shared abort stub; checks dropped only where they cannot fail. Loop hoisting is not done: see section 3.7 and open question 3. The fallback list is in section 3.7.

Measured `.text` bytes (STM32-L476RG_raw, `item20/measure.sh`):

| Sample | Baseline | Slice 1 | Slice 2 |
| --- | --- | --- | --- |
| tag16 | 5,716 | 5,716 | 1,408 |
| bulk_keccak_style_absorb | 19,432 | 19,432 | 3,412 |
| view_read_write | 6,576 | 6,576 | 1,296 |
| byte_order_read_values | 7,240 | 7,240 | 964 |
| train_int16_recur_0004 | 1,476 | 788 | 788 |

Every function of the four buffer samples is native (`fill_tag16` went from 1,532 to 268 bytes). The 15 suites of the slice run on the physical Nucleo (3,966 pass, 0 fail). New trials are in `trials/native_emitter_buffers_addition`.

**Slice 3: aggregates in frame regions.**
Covers: tuples, records, sum records and their patterns; node-indexed frame regions off X29; moves of aggregate arguments and the promote-before-the-pointer-leaves-the-frame rule; sret returns. These carry the chunk-15 invariants and are the most likely place for defects.

**Slice 4: actor primitives, behaviour results, sum compare. Done 2026-12-14.**
Covers: the actor primitives as islands, handles as P values, function-pointer constants, flat word blocks for messages and policies, behaviour-shaped functions with their results in the reply buffer, `==` and `!=` on sums and handles, and a slot-area cap of 4,096 bytes (section 3.11).

Measured `.text` bytes (STM32-L476RG_raw): the yardstick of slice 2 is unchanged except `train_int16_recur_0004`, which went from 788 to 568 bytes because its `main` is native now (it was the one function still on the VR path). tag16 is 1,408, bulk_keccak_style_absorb 3,412, view_read_write 1,296, byte_order_read_values 964. The actor probe, 107 trials of eight actor suites, went from 96 to 427 native functions in the main files and from 885,956 to 744,396 bytes of `.text`, down 16.0% (the first build of the slice, before the 4,096-byte cap and the pair-operand change, was 409 functions and 813,424 bytes, down 8.2%). The probe has 2,079 islands. No assembler failures.

Board results on the physical Nucleo (all pass, none fail): s4A 79 / 0 (the native-emitter suites, `timers_addition`, `actor_registration_addition` and four more actor suites); s4B 3,507 / 0 (13 suites: `actors_addition` 394, `supervisors_addition` 145, `tuples_addition` 635, `records_addition` 458, `functions_addition` 671, `recursive_function_addition` 326, `base` 84 and the rest); s4C 930 / 0 (the final compiler, nine suites). The five suites `actors_addition`, `case_addition`, `records_addition`, `functions_addition` and `recursive_function_addition` ran with the compiler before the last two edits (the 4,096-byte cap and the discarded-let registers); they were rerun with the final compiler on 2026-12-14: 2,623 pass, 0 fail (`actors_addition` 394, `case_addition` 774, `records_addition` 458, `functions_addition` 671, `recursive_function_addition` 326). The new suite `native_emitter_actors_addition` (22 trials) passes 21 on the Nucleo; the 22nd, `actor_unary_prims_link_monitor_kill_stop`, prints its first line twice on the board and intermittently on the Mac host, and is open as a possible runtime defect (not a slice 4 result). New trials are in `trials/native_emitter_actors_addition`, and `trials/compile_defects_tuple_equality_rejected_addition`.

What still falls back after slice 4 (counts are functions in the probe's 107 trials, from the first build, before the pair-operand change): `println_stderr` 47 and `print_atom` 14 (prints beyond slice 2); `string_contains` and other string calls about 45; child-spec records with a `behavior: fn(..)` field about 30; supervisor reply records with `List` fields about 10; `list_nil` 6; pair `/` and `%` 6; `alloc_buf` with a run-time count 4; `actor_ref_bits` 3; behaviour-shaped functions with a bare tuple literal outside result position or a non-result call of that shape about 5; behaviours whose body is a call; floats; closures with captures; constant `actor_ref`s 8; frames over 4,096 bytes of slots (7 with a 1,024-byte cap, fewer now); and functions that need more than four temporaries (11 before the scratch-pair operand, not recounted).

Not done in slice 4: the PQC `kem_actor_kat` and `session_actor_kat` images, and the ESP32-S3 (it has no native machine layer, so it is unaffected).

**After slice 4: the rest, until nothing falls back.**
Strings and lists (string calls, `list_nil`, `println_stderr`, `print_atom`), child-spec records, closures with captures and higher-order calls, float32 (F class) and float64 (D class, soft float). Order by how often each appears in PQC's modules and the trials.

**Step 2** (section 3.6) starts only when the fallback count is zero over all trials and PQC's modules.

Estimates: the machine layer 1.5K lines; the full term set 10 to 14K lines. These are estimates from line counts of the current emitters, not measured.

### 4.1 Verification

Per slice:

1. **STM32 suites on the physical Nucleo.** The Nucleo trials run on the physical board (`TRIAL_TARGET=STM32-L476RG_raw`, `BOARD_PORT` set, `SILICA_BOARD_EMULATOR` unset), never in QEMU, with the native path on, and every golden output (`.scout`) must match. Trials are compared on output, not on assembly: the native emitter changes every `.ascomp` of a native function, which are refreshed under the usual golden rule once the `.sout` matches. Both paths mix in the same image, so suites must pass with the fallback list at its current size and with each slice's functions forced to the VR path (a switch) to isolate defects.
2. **A new trial per construct** that the slice adds, each in its own directory if it is a compile-defect trial (a rejected unit aborts a suite's batch). Where a gap has no covering trial, one is written before the code.
3. **Size against the baseline yardstick.** `item20/measure.sh` is run on the fixed samples (tag16, bulk_keccak_style_absorb, view_read_write, byte_order_read_values, train_int16_recur_0004) and compared with the table in section 1. Each slice reports the per-function change and the fallback count.
4. **Hosted trials** are unaffected (different emitters), but a slice that changes shared code (the colouring, the index range helper) runs the hosted suites too.
5. **PQC modules.** At the end of slice 2, and again after each later slice, the modules in PQC's `kem_actor_kat` and `session_actor_kat` images are built and their known-answer tests run on the physical Nucleo. The measure is the link map size, against 970,507 bytes (`kem_actor_kat`) and 1,250,849 bytes (`session_actor_kat`).
6. **One run at a time.** All board runs are on the physical boards, one run at a time, announced first.

**Sizing trials for the Nucleo.** Self tail-call loops run in constant stack and should run in constant memory; `tail_loop_tuple_param` covers a known Nucleo defect where a self tail-call loop rebuilding a tuple parameter runs out of memory after about 120 iterations (to be fixed). Mutual recursion grows the stack by one frame pair per call, so trials that use it are sized for the Nucleo's main stack: `tail_loop_tuple_result` runs 25 iterations of the `run`/`run_next` pair, since 30 fit and 100 do not.

**Merge gate.** Before a PR to main, the full STM32 trial set passes on the physical Nucleo against every non-assembly golden (`.scout`, `.golden_fail`, `.golden_warn` and the like). `.sams` and `.ascomp` comparisons are exempt. Per-slice runs cover the affected suites; the full run is at the end.

Expected results (estimates, not measurements): 15 to 25% of today's bytes for scalar and buffer code (the `steps` example is 12 instructions for 144; `fill_tag16` about 150 to 250 B for 1.5 KB), less gain where a function is mostly runtime calls. For PQC's session image (1,170 KB of extension and runtime today) about 250 to 350 KB.

## 5. What the ESP32-S3 shares

- The walker, value classes, colouring, step 1 and step 2 call protocols, the chunk-15 frame logic, the buffer check and hoisting, the fallback mechanism: one copy, shared.
- Per ISA: the machine layer (about 1,200 to 1,800 lines) and the register file description. Xtensa has no flags (compare-and-branch only; pair arithmetic uses explicit carry compare). The windowed `call8` gives the callee a fresh a8-a15, so its kept-across-call registers differ (a2-a7 in the caller's window). The allocator needs only "n registers kept across a call, m not".
- The Xtensa emitter is later work. It is not a gate for the Cortex-M4 slices. The machine layer's interface is reviewed against Xtensa's limits (no flags, windowed calls) in slice 1 so that no Thumb-only assumption leaks into the shared part.

## 6. Risks

- **Miscompilations found one trial at a time.** The emitter is new code in the part of the compiler that has produced the hardest defects (SP corruption, scratch clobber, sret, aggregate arguments). Mitigation: per-function fallback and a switch to force the VR path; a trial per construct; slices small enough to bisect.
- **Boundary mismatch.** A bug in the step 1 convention shows only when native meets VR code. Mitigation: mixed images are the normal case from slice 1, and the suites run in both modes.
- **The existing colouring was never wired into codegen.** It may have gaps. Mitigation: slice 1 tests it on the trials first, and a mismatch is a defect in the analysis, fixed in both trees.
- **Memory layout drift.** Any difference in the high word of a stored W value breaks the copier and generic comparisons. Mitigation: open question 1, pinned before slice 1 stores a value.
- **Size of the work.** 10 to 14K lines of new term emitter plus the machine layer is large (estimate). The first gains arrive after slice 1 and 2, which is why they are ordered first.
- **The fallback never reaches zero.** A rare primitive may stay on the VR path for a long time, which blocks step 2. Mitigation: the fallback report names each reason and its count; a primitive that appears in any PQC module is slice work, not a leftover.
- **Two trees to keep in step.** The Apple Silicon-derived trees differ by tens to a few hundred lines per file. The shared module removes this for the new code only; the VR emitters stay as they are until they are deleted.
- **Hoisting soundness.** A wrong range fact removes a check that was needed. Mitigation: facts are derived from SIR forms that are listed here and nothing else; each has a trial that must still abort when the index is out of range.
- **Frame-slot cost across calls.** Step 1 forces values live across a call into frame slots, so call-heavy code gains less. Step 2 fixes this.

## 7. Open questions

1. **The high word of a one-word value in an 8-byte field.** Zero always, or sign extension for negative narrow integers. The copier and generic comparisons read both words. To be pinned from the hosted emitters' existing rule, and from arm_isa's W-write rule ("a W write zeroes the high word"), so that layouts stay identical. Not decided here. Slice 1 does not store a value to a field until this is pinned.
2. **Whether call-protocol step 2 is wanted on the ESP32-S3.** Its windowed ABI already gives callee-kept registers, so the gain may be small and the change to the Xtensa runtime entries is cost. Open. It does not affect the Cortex-M4 work.

Settled, not open (from the notes): the `.rodata.silica_fnames` record and the `FRAME_ENTER` stack check are kept (section 3.5).
3. **Whether a literal N in a buffer type is a proof of the run-time length.** Today `b: buf(L, normal, uint8, 16) <- alloc_buf(r, n)` with a run-time `n` is accepted, so the type's N proves nothing. If that becomes an error (or a `buf_length_check`), every literal-N buffer type is a proof and bounds-check hoisting (an index known to lie below N) has something to stand on. Open for Lee. Until then slice 2 drops a check only for a literal index on a view or on a buffer allocated in the same function with a literal count.
