# The write log: `write_ref` of a frame-young value into an older cell (2026-12-24)

Status (2026-12-24): implemented on all five targets; verification differs by target (§6). Built and run on `apple_silicon_mac`, `linux_aarch64` (pix) and `linux_x86_64` (nix); built and run in QEMU only on `STM32-L476RG_raw` (not on the Nucleo); on `ESP32-S3_raw` the cross compiler builds, the runtime assembles, and 20 `write_ref*` trials plus one control trial passed on one board (§6); the rest of the affected suites were not run on it. No assembly golden (`.ascomp`) was compared on any target and the goldens are not refreshed. Branch `write-ref-young-escape`. The hazard is the one listed in [Phase2_notes.md](Phase2_notes.md) §3 item 4 and decided against in [chunk15_stack_memory_design.md](chunk15_stack_memory_design.md) §6.3 (decision 35). This document describes the mechanism as built and, in §4, what it costs. §5 holds the measurements and is not filled yet.

Update (2026-12-25): the whole trial tree has since been run on every target with the compilers of this branch, which supersedes the narrower verification statements below and in §6. `apple_silicon_mac`, `linux_aarch64` and `linux_x86_64`: 24,411 trials passed and none failed on each. `STM32-L476RG_raw` (QEMU plus the Nucleo for the hardware-only suites): 12,588 passed, 4 failed. `ESP32-S3_raw` (on the boards): 23,684 passed, 3 failed. None of the seven board failures is caused by the write log: each fails the same way with the previous published cross compilers (three `ffi_addition` TLS apps for which the board harness does not stage the `Supervisor` module, and one STM32 image that was already too large for the board). The assembly goldens of all five targets were refreshed from these runs. Measured code size cost on four STM32 images: 48 bytes (0.1%) to 1,904 bytes (6.3%) of `.text`. The seven hosted-size trials stay skipped on both boards, and the ESP32-S3 limits in their skip lines are still assumed, not measured.

Vocabulary is that of the chunk 15 design: *frame*, *floor*, *dynamic part* and *transient area* are as in Phase2_notes.md §0 and design §3.1; *evacuation* is design §3.5 (`L_ev_frame`); *adoption* is design §3.3 (a), `L_adopt`; the descriptor kinds REF1 (2), REFTUP (3) and AGG (4) are those of §3.6. Addresses on the stack grow downward, so "deeper" means a lower address and "older" means a higher one.

## 1. The defect

`write_ref(old_cell, young)`, where `young` is allocated in the writing function's frame and `old_cell` belongs to a caller (or lies in an actor's state), stores a pointer to a node of the writing frame into a cell that outlives that frame. When the function returns, the evacuation at the call site starts from the call's result and walks the nodes the result reaches. Nothing reached by the result names `young`, so `young` is not copied, the caller's next push reuses the dead frame, and the cell keeps the address of dead memory.

Two trials show it, both now in `trials/memory_region_addition`:

- `write_ref_young_into_older_cell`: `main` makes `old = (0, :none)`; `attach` makes `young = (7, :none)` and writes `(1, young)` into `old`; `scrub` overwrites the stack; reading `young`'s first word back through `old` should print 7. It printed a stale stack value (6102673616 on 2026-10-26).
- `write_ref_young_into_heap_shell_ref`: the same through a ref cell inside an actor's state; message 1 attaches, message 2 reads. It should print 0 and 7; the link was lost and a later read faulted.

Both programs obey the ref-with-region rules (every ref travels with its region and the lifetimes match), so no Stage 2 rule rejects them. Under `strict region_check;` the same write is the compile error E2302 (design §6.3, decision 35: a cell may only be given a value whose lifetime is at least its own). That is unchanged and is covered by `error_enforcement_addition/write_ref_young_into_older_cell_e2302`. This change makes the program correct when the directive is absent.

## 2. Options considered

Ranked on speed and RAM together, best first. The ranking comes from reading the code and the design; it is not measured. A write that needs the fix is rare in ordinary programs, so the first criterion is what a program that never logs a write pays.

| Rank | Option | Speed | RAM | Verdict |
| --- | --- | --- | --- | --- |
| 1 | Reject always: E2302 without the directive | No run-time cost. | No cost. | Not a fix of the compiler: it rejects programs the language rules allow. It changes the language. |
| 2 | **The write log (chosen)** | A few instructions at every scalar call return and every evacuation; the rest is paid only by a program that logs a write (§4). | 80 bytes more per actor that has run; 32 bytes per logged cell while it is pending. | Chosen. Exact copies only of what the logged cells reach. |
| 3 | Keep the callee's frame whenever such a write happened (adopt it) | Cheapest per write: no copy. | A whole callee frame is held until the cell's owner returns. A loop whose iterations each write a fresh young node into one older cell holds one frame per iteration; the frames are not bounded by the live data. | Rejected: stack growth is unbounded by live data. Kept only as the fallback for undescribed types (§3.7). It also needs the same log or a flag to know that a write happened. |
| 4 | Real region blocks owned by the region's frame | Allocation from a block, plus block setup and release per region. | A minimum block per region, whatever the region holds. | Rejected: reverses decision 34 (`alloc_region` is a lifetime witness and the area is the frame's dynamic part). |
| 5 | A wide scan of older data at every evacuating return | Every evacuating return walks all older data that could now name the dying frame: cost proportional to all older reachable data per return, so a deep recursion that evacuates at each level is quadratic. | No extra memory. | Rejected: the cost lands on every program, including those that never write a ref cell. |

"`write_ref` copies the value out when it stores it" is not a separate option. The only lasting place on a stack is below the caller's floor at the callee's return, and nothing can be placed there before the return; copying at the return of exactly the logged cells' values is the write log.

## 3. The mechanism

The mechanism has five parts, plus a restart step for self tail loops (§3.11): a call at each `write_ref` that can store a pointer, a log of the cells written, a check after each call, a walk inside the evacuation, and a change to one epilogue. The implementation comments are the block "The write log" above `emit_evacuation_helper` in `terms/prims/prims_memory.silica`, and the functions named below.

### 3.1 The write site

A `write_ref` whose stored type can hold a pointer calls `L_wl_write` after the store (`term_message_copy@wl_write_site_asm`, used from `term_emit_kind_compound_part2`). Two registers carry the arguments: X16 is the address of the words written (the cell of a one-word ref, or the payload of a tuple ref, which is where the cell's first word points), and X17 is the descriptor of those words, or 0 when the type cannot be described. Only X16, X17 and the flags change across the call.

No code is emitted when the stored type holds no pointer: scalars, atoms, flat records and tuples of scalars, region witnesses, function values and builtin handles (`wl_elem_pointer_free`). This is decided at compile time. No code is emitted either for a cell in an atomic or device memory space.

For a described type the site loads the descriptor's AUX word from a read-only descriptor emitted beside the site (`ev_site_descriptor_rodata`, the same form as the one beside an evacuating call). For a type the descriptors cannot follow (a type parameter, a trait type), the site passes 0 (one-word cell) or 1 (payload), and `L_wl_write` stores 0.

### 3.2 The log entry

An entry is 32 bytes allocated in the writing frame's dynamic part with `L_dyn_alloc`: the address of the words written; their descriptor, or 0; the next entry; a spare word. The log is a singly linked list. A second write to an address already in the log does not add an entry: the descriptor of the existing entry is replaced (the walk must reach each cell once). The search is linear in the number of entries.

A cell in the writing frame's own dynamic part is never logged, because it dies with the value written into it. On a contiguous stack that is the range `[SP, X29)`. On stack chunks it is the same test when SP and X29 are in the context's current chunk, and otherwise the chain is asked (`_silica_rt_stack_chunk_of` for both addresses, then the chunk index and address order). Because a frame's own cells are never logged, a self tail call that drops the frame's dynamic part loses only entries a callee logged for a cell of this frame, and the restart pops those (§3.11).

For a one-word cell of an undescribed type, the value is also tested: a value below 65536 is not a pointer and a value outside `[SP, caller's X29)` is not in the writing frame, so neither is logged. For a described type the value's age is not tested; every write into a cell older than the frame is logged and the walk decides what to copy.

### 3.3 The context words

The stack context (`X28`; the comment above `_silica_rt_stack_ctx_unbounded` in `prims_actors_stack_asm`) grows from 144 to 224 bytes. The new words are at the same offsets for an actor's context and for the unbounded context of the main thread:

| Offset | Word |
| --- | --- |
| +144 | log head: the newest entry, 0 when the log is empty |
| +152 | owner: the X29 of the frame the logged cells' values live in or above |
| +160 | walk flag of the evacuation in progress |
| +168, +176 | link registers saved by `L_ev_frame` and `L_wl_scalar_return` |
| +184 | D0, kept across a scalar-return evacuation (a float result) |
| +192 to +216 | registers saved by `L_wl_write` |

### 3.4 What "owner" means

The owner is the frame in whose dynamic part the entries and the young nodes they reach lie. A write that logs makes the writing frame the owner. When the owner's frame returns, the entries it holds must be dealt with before the frame is dropped; they are then either dropped (the cell is in the caller's own frame) or kept, moved into the caller's frame, with the caller as the new owner. Every other check is "is the owner deeper than the frame I am in", which `L_wl_deeper` answers: an address comparison on a contiguous stack, and, when the stack is chunked and the two frames are in different chunks, a comparison of chunk indexes found with `_silica_rt_stack_chunk_of`.

### 3.5 The check at a call's return

There are three kinds of call site and each handles the log differently (`call@call_post_sp_asm`).

- A user call whose result is a frame-free scalar. The site used to restore SP from the pre-call word at once. It now reads the log head, and if it is not empty calls `L_wl_scalar_return`. That routine returns at once unless the owner is deeper than the calling frame; otherwise it runs `L_ev_frame` with a scalar (empty) result root, stores the new floor, and writes the new SP into the pre-call SP word so the site's own SP restore keeps what was copied. D0 is saved across it.
- A user call whose result is evacuated. No code is added at the site. `L_ev_frame` itself reads the log head first and, if it is not empty, asks `L_wl_deeper`; the walk below runs after the result root has been walked.
- A user call whose result is adopted (`L_adopt`). Nothing is added. Every node stays where it is and the owner remains deeper than the adopting frame, so the entries stay valid and the same check happens when the adopting frame returns.

### 3.6 The walk

When the owner is deeper than the caller, `L_ev_frame` walks the log after the result root (`Lev_wl_loop`):

1. For each entry, if the cell's address lies in the callee's range, the cell died with the callee, or was copied with the result; the entry is dropped (`Lev_in_callee`).
2. Any other cell is queued as an old root, in the way an old result root is (`Lw_old_agg`). Its words are rewritten in place by the scan, and the callee's nodes they name are copied below the caller's floor together with the result's nodes. Only the young nodes those cells reach are copied; the rest of the callee's frame is dropped.
3. A cell in the caller's own frame needs no entry afterwards and the entry is dropped. A cell older than the caller keeps its entry. If the entry itself lay in the callee's range it is copied (32 bytes) into the caller's space; otherwise it stays where it is and is relinked.
4. The caller becomes the owner. The same walk is repeated at each return up to the frame that owns the cell, after which no entry remains.

### 3.7 Undescribed types

An entry whose descriptor is 0 cannot be walked. When `L_ev_frame` finds one (`Lev_wl_und`), it adopts the callee's frame (`L_adopt`) instead of walking, makes the caller the owner, and answers the floor that left. The entries stay where they are, in the adopted frame. The cost is that the callee's whole frame is kept until the caller returns, and the same repeats at each level.

### 3.8 Actor state

A behaviour that writes a pointer into a ref cell of its state leaves an entry when the dispatch ends, because the cell is older than the behaviour's frame. The dispatch-end evacuation of the new state walks from the new state's root and does not look into old nodes, so it would miss the new node. `silica_rt_state_dispatch_end` therefore reads the stack context's log head on the path that would evacuate (the behaviour is proven and no compaction is asked for); if the log is not empty it takes the path an unproven behaviour takes, a copy of the whole live state (`Lsde_copy_all`). `silica_rt_stack_dispatch_sp` sets the log head to 0 when the next dispatch starts, both when the context already exists and when it is first allocated.

### 3.9 The epilogue

A function that returns a frame-free scalar and may hold nodes in its frame normally zeroes everything between SP and its frame record before it returns (clear on release; `emitter_core@frame_clear_on_return_asm`). It must not do so when the log needs the frame: the caller copies young nodes out of it right after the return, and the entries lie in it. The epilogue therefore reads the log head; if the log is not empty and the owner is this frame, or a deeper frame that this frame adopted, the clear is skipped.

The caller clears what the epilogue left (Lee 2026-12-24). A walk that took the log (context word +160 is 2 from the end of the log walk to the routine's end) clears in three places. First, when the scan is done, the callee's whole range: by then every node the caller keeps is a copy in the scratch block, and the final pass writes the copies over that range afterwards. When the callee stayed in one chunk that is the range from its SP to the pre-call SP; when it ran across chunks, each chunk's part is cleared in turn from the pre-call SP's chunk to the callee SP's, and the lookup table of the callee's chunks is cleared with it. Second, a scratch block that is outgrown is cleared when the walk leaves it. Third, at the routine's end, the walk's own area: its current scratch block, and up to the callee's SP its frame, its table and what a shift of the scratch block vacated; the new SP ends that range where the copies reach down into it. A chunk the destination took holds only what this walk put there, the copies and the transient area, so the walk leaves nothing of its own to clear in it. A frame that is adopted instead (§3.7) is kept whole, so nothing is released and nothing is cleared.

### 3.10 A worked example: `write_ref_young_into_older_cell`

1. `main` allocates `old` in its own dynamic part and calls `attach(r, (r, old), nothing)`. `attach` returns `region(L, normal)`, a frame-free scalar word, so the site after the call is the scalar-return form.
2. `attach` allocates `young` in its frame A and runs `write_ref(old, (1, young))`. The type is described, so the site calls `L_wl_write` with X16 = the payload address of `old` and X17 = its descriptor. The cell is older than A, so a 32-byte entry is allocated in A's dynamic part, the log head points to it, and the owner is A.
3. `attach` returns. Its epilogue sees a non-empty log with A as owner and does not clear the frame. The site in `main` reads the log head, finds it non-empty, and calls `L_wl_scalar_return`. A is deeper than `main`, so `L_ev_frame` runs.
4. The walk finds the entry. The cell is not in A's range, so it is queued as an old root; the scan reads `(1, young)`, finds `young` in A's range, copies it below `main`'s floor and rewrites the payload word. The cell lies in `main`'s own frame, so the entry is dropped. The log is empty; `main` is the owner. The new floor and SP keep the copy.
5. `scrub(50)` pushes and overwrites the stack below `main`'s SP, which no longer includes the dead frame of `attach`. `follow` reads the link from `old` and the first word of the copy: 7.

### 3.11 The tail-loop restart

A callee can log a write to a cell in its caller's frame. When the stored type is one the descriptors cannot follow (§3.7), the caller keeps (adopts) the callee's frame, and the entries stay in the caller's dynamic part. A self tail loop that does not keep its dynamic part used to drop that memory at the restart and leave the log head naming it. The restart now calls `L_wl_frame_drop` first (hosted targets; `emitter_core.silica`, the restart stub `tco_restart_stub`; the routine is in `prims_memory.silica`). It tests the log head and, while the head entry lies in this frame, pops it. No trial reaches this case. It is checked by reading the code and by the suites still passing.

## 3A. Per-target differences

Sections 3.1 to 3.11 describe `apple_silicon_mac`; `linux_aarch64` uses the same files. The other three targets re-express the same algorithm. Each statement below was read from the comment blocks the ports added (`prims_memory.silica` of `linux_x86_64`; `rt_frame.S`, `rt_defs.h`, `shared/xt_frame.silica` and `shared/arm_frame.silica` of the two board trees) or from the port notes. Nothing here is a measurement.

| | `apple_silicon_mac`, `linux_aarch64` | `linux_x86_64` | `ESP32-S3_raw` | `STM32-L476RG_raw` |
| --- | --- | --- | --- | --- |
| Where the log words live | stack context `X28`, +144 to +216 (§3.3) | no context register: the stack context block when the thread has one (`fs:silica_rt_stack_ctx`), otherwise a 224-byte thread-local block `silica_rt_wl_tls`, at the same offsets; a thread-local word `silica_rt_wl_any` is non-zero whenever the log may hold an entry and is what a scalar call site tests | two words of the core's register block, `VRG_WLHEAD` (+152) and `VRG_WLOWNER` (+156), saved and restored in the frame of `silica_rt_ctx_switch`; the ACB is unchanged | `VRG_WLOG` (+152) in the register block, saved with the context in `ACB_CTX_WLOG` (+208); `ACB_SIZE` 208 to 216 bytes; no owner word (the list is kept newest frame first) |
| Entry size | 32 bytes | 32 bytes | 16 bytes | 16 bytes |
| Walk | Cheney scan after the result root | Cheney scan (the evacuator is machine-translated from the AArch64 one) | extra roots in both passes (measure, copy) of the two-pass copier, in the same order | extra roots in both passes of the two-pass copier; kept entries are copied as 16-byte nodes |
| Scalar call site | load the log head, `CBZ`, `BL L_wl_scalar_return` | `cmp fs:silica_rt_wl_any, 0; je; call L_wl_scalar_return` | load `VRG_WLHEAD` through THREADPTR, branch if 0 (three instructions), else `silica_rt_wl_return` | read `VRG_WLOG`, else `silica_rt_ev_frame_scalar` (`postcall_scalar_asm`) |
| Undescribed old cell | adopt (§3.7) | adopt | measure answers -1, then `silica_rt_adopt` (a loop reclaim reclaims nothing) | measure answers -1, then `silica_rt_adopt` (the soft form answers "not done") |
| Own-frame cell not logged | yes | yes | yes | yes |
| Pruning of an entry whose cell is in the caller's own frame | yes (§3.6 step 3) | yes | no: the runtime does not know the caller's entry SP there, so such an entry goes when the cell's frame returns | yes, from the caller's entry SP passed in the high word of X3 (or `r11` at a scalar site); none in a loop reclaim |
| Clear on release | the caller's walk clears (§3.9) | same, in 8-byte steps | the existing evacuation paths already clear what is not copied; the callee's clear is skipped when the owner lies in its frame | same as ESP32-S3: the evacuation clears what is not copied; `silica_rt_frame_clear` skips when the head entry lies in the frame |
| Extra guards | none | none | before a call, the release of a dynamic part (`dyn_release_asm`) and the restart of a loop that drops its dynamic part ask `silica_rt_wl_keep` first: an owner inside the part about to go keeps it | the release before a call (`dyn_release_call_asm`) asks `silica_rt_wl_frame_quiet`; a loop restart unlinks the frame's entries (`silica_rt_wl_frame_drop`); makes in a function that contains a `write_ref` or has a `ref(` or `ref?(` parameter are built in the dynamic part (`_dynagg`; `body_has_write_ref`, `fn_reaches_ref_cells` in `emitter_core.silica`), because the machine stack is separate from the auxiliary stack |

Further points, from the port notes:

- `linux_x86_64`: `L_wl_write` takes the address in `rax` and the descriptor in `r12` and changes only `rax`, `r12`, `r13`, `xmm8`, `xmm9` and the flags. The thread's own block is used when the thread has no stack context (main, a thread on its own stack).
- `ESP32-S3_raw`: the owner is an auxiliary SP value, tested as "not provably at or above the boundary"; it is conservative when stale (an owner in no chunk of the chain counts as the callee's, which costs a walk only). A dispatch that ends with entries copies the whole live state, as on the hosted targets.
- `STM32-L476RG_raw`: a write to a cell that already has an entry in an older frame unlinks that entry (16 dead bytes of that frame) and enters a fresh one at the head. The log is emptied when a dispatch starts and ends; a dispatch end with entries copies the whole live state.
- Both boards: the tail-loop restart (§3.11) is handled through the loop-restart guard in the last row (`silica_rt_wl_keep` on the ESP32-S3, `silica_rt_wl_frame_drop` on the STM32), not through `L_wl_frame_drop`.

## 4. Costs

Counts are AArch64 instructions at 4 bytes each, counted from the text of the helpers and the site generators. "Executed" counts instructions run on the path named; "text" counts instructions emitted. Where a count depends on the path, the path is stated. Measurements are in §5.

### 4.1 Paid by every program

| Where | Added text | Added executed (log empty) | Notes |
| --- | --- | --- | --- |
| A user call whose result is a frame-free scalar | 3 instructions, 12 bytes (`LDR`, `CBZ`, `BL` before the unchanged SP restore) | 2 (a load from the context and a branch) | Per call site. |
| A user call whose result is evacuated | none at the site | 4 inside `L_ev_frame`: 2 at entry (`LDR`, `CBZ` on the log head) and 2 before the scan (`LDR`, `CBZ` on the head again) | Per evacuation. |
| A user call whose result is adopted | none | 0 | |
| A function that returns a scalar and clears its frame (epilogue) | 7 instructions (the log test, the owner test and `L_wl_deeper` call) | 2 (`LDR`, `CBZ` on the log head) | Only functions that clear on release. |
| `write_ref` of a pointer-free type | none | 0 | Decided at compile time (§3.1). |
| `write_ref` of a type that can hold a pointer, described | 5 instructions at the site (`ADRP`, `ADD`, `LDR` of the descriptor, the address move or load, `BL`), 20 bytes, plus a descriptor in read-only data per site of at least 32 bytes (16-byte header and one 16-byte entry; more for nested types) | Cell in the writing frame, contiguous stack: 5 + 13 = 18. Same, stack chunked and SP, X29 in the current chunk: 5 + 23 = 28. A frame that spans chunks: longer (path not counted), with two calls of `_silica_rt_stack_chunk_of`. | Per executed write. The 13 and 23 are the path of `L_wl_write` that finds the cell in the frame's own range and returns. |
| `write_ref` of an undescribed type | 3 instructions, 12 bytes, no descriptor | as above, but the helper runs the value test of §3.2 for a one-word cell | |
| Helper text in each compiled unit that emits the evacuation helper | 227 instructions, 908 bytes: `Lev_in_callee` 31, `L_wl_write` 75, `L_wl_deeper` 28, `L_wl_scalar_return` 17, added to `L_ev_frame` 76 | | Once per unit, not per site. |
| Dispatch end of an actor with pointer-carrying state, proven behaviour | 4 instructions in `silica_rt_state_dispatch_end` | 4 (`LDR`, `CBZ`, `LDR`, `CBNZ`) | Per dispatch. |
| Dispatch start | 1 instruction (`STR XZR` of the log head) on each of the two paths | 1 | Per dispatch. |
| RAM: per-actor stack context | 80 bytes more, 144 to 224 bytes | | Allocated when the actor first runs (`_silica_rt_nc_calloc`), so 80 bytes per actor that has run. |
| RAM: the main thread's context | 144 bytes more, once | | `_silica_rt_stack_ctx_unbounded`. |

Every `.ascomp` assembly golden of the affected targets changes, because every call site with a scalar result changed.

### 4.2 Paid only when a write is logged

| Where | Cost |
| --- | --- |
| The logging write | The site's 5 instructions and `L_wl_write`: 26 executed on a contiguous stack when the log is empty, 36 on a chunked stack in the current chunk; plus one `L_dyn_alloc` call, which moves the transient area by 32 bytes; plus 6 instructions for each entry already in the log, because the search is linear. A second write to an address already in the log replaces its descriptor and allocates nothing. |
| RAM while pending | 32 bytes of the writing frame per distinct logged cell. At each return where the entry survives and its frame is dropped, it is copied: 32 bytes more at each level up to the cell's owner. |
| Each later return while entries are pending for an owner that is not deeper than the returning frame's caller | At a scalar call site: 3 instructions at the site (the load, the branch, the `BL`), then `L_wl_scalar_return` runs 5 instructions plus `L_wl_deeper`, which runs 8 on a contiguous stack and 5 when the owner is the calling frame itself, or about 20 with two chunk lookups when the stack is chunked and the frames differ. In `L_ev_frame`: 15 instructions before `Lev_enter` (the head test, the saves and `L_wl_deeper` with 8) and 4 more before the scan, 19 in all on a contiguous stack. In the epilogue of a clearing function: 15 on a contiguous stack (6 before and 1 after `L_wl_deeper`'s 8), 5 when the owner is the function's own frame. |
| The return where the owner is deeper than the caller | One evacuation walk where a scalar call would have been a two-instruction drop. `L_ev_frame` sets up a 256-byte frame, scans the log, classifies each entry (4 instructions to test that the descriptor is non-zero, then the in-callee test, then the in-own-frame test), and for a live older cell scans its words by descriptor. It copies exactly the young nodes those cells reach, not the whole frame. The walk's scratch is transient, about the size of what is copied (design §3.5). |
| Garbage | A value overwritten in a cell stays in the owner's frame until that frame returns. This is true of every run-time option in §2. |
| Actor state | One whole-state copy for that dispatch instead of an evacuation of the new nodes: time proportional to the live state, not to the new nodes. |
| Clear on release | The callee's epilogue leaves a frame the log needs uncleared; the caller's walk clears it instead (Lee 2026-12-24: what the caller does not copy is cleared, so the memory in use reflects the computation). The cost is zeroing, 16 bytes a store, of: the callee's whole range (every chunk part of it when the callee ran across stack chunks); each scratch block the walk outgrew; and at the end the walk's own frame, lookup table and current scratch block. Every evacuation, logged or not, also runs 3 more instructions at setup to record where the walk's own area is, and clears a scratch block it outgrows. |
| An undescribed stored type | The callee's whole frame is kept until the caller returns (§3.7), and the same at each level above while entries remain. |

### 4.3 Notes

- The fast path is a load and a branch per scalar call. It is the only cost a program pays if it never logs a write. The sizes were derived by reading the code; §5 will say what they come to in time and resident memory.
- A write into a cell of the writing frame itself costs 18 instructions on a contiguous stack and is never logged. A program that builds a structure with `alloc_ref` or `alloc_rec` and writes to it in the same frame pays that on each such write, whether or not a pointer is ever stored, because the check is made at run time.
- The per-site descriptor is read-only data; it is not copied per actor.

## 5. Measurements

| Program | Compiler without the change: median seconds | Compiler without the change: maximum resident set size | Compiler with the change: median seconds | Compiler with the change: maximum resident set size |
| --- | --- | --- | --- | --- |

| 1. 200,000,000-turn tail loop calling a small function that is not inlined (scalar result) | 1.21 | 2,048,000 bytes | 1.20 | 2,048,000 bytes |
| 2. `write_ref` of an `int64` into a caller's cell, 1,000,000,000 turns | 1.95 | 2,064,384 bytes | 2.08 | 2,048,000 bytes |
| 3. pointer write into a cell of the writing frame, 200,000,000 calls | 2.74 | 2,064,384 bytes | 2.74 | 2,064,384 bytes |
| 4. a new young node written into the same older cell on every turn, 200,000 turns | wrong value printed | 2,064,384 bytes | too short to time | 8,437,760 bytes |

Measured 2026-12-24 on the Mac (Apple silicon), median of 7 runs, user plus system seconds and maximum resident set size from `/usr/bin/time -l`. "Without the change" is the published Mac compiler of that day; "with" is the build of this branch.

- Programs 1 and 3 show no difference. The linked executable of program 1 is 155,072 bytes with both compilers.
- Program 2 is 6.7% slower in this one set of runs. Its write is of a pointer-free type and adds no code; the only added work a turn is the two instructions after the call. Program 1 has the same call shape and shows nothing, so this may be noise. It has not been repeated.
- Program 4 is the garbage cost of §4.2 measured: about 32 bytes of the owner's frame for each overwrite (the 24 bytes of a two-word tuple cell and its payload, padded to 32). At 200,000 turns the process holds 8.4 MB; at 400,000 turns `main` runs off its 8 MB stack and the program ends with a fault (status 70). Without the change the same program stays at 2 MB and prints a stale stack value.

## 6. Limits and open items

- **A cell overwritten in a loop grows its owner's frame without bound.** Every young value written into an older cell is copied into the frames between the writer and the cell's owner and stays in the owner's frame until that frame returns; nothing reclaims a value the cell no longer names. A loop that writes a new node into one long-lived cell 400,000 times exhausts `main`'s 8 MB stack (§5, program 4); in an actor the same loop ends the actor with its stack reservation's reason. A cell in an actor's state does not have this problem across messages: the whole-state copy at the dispatch end keeps only what is reachable. Trial `write_ref_log_repeated_overwrite` runs 100,000 turns; a 1,000,000-turn version was written and removed because it cannot pass under this design.
- Implemented on all five targets. Verification state, 2026-12-24:
  - `apple_silicon_mac`: built. `memory_region_addition` 451 pass; the suites `loop_homes`, `recursive_function`, `stack_chunks`, `compile_defects_tail_loop_evacuation_chunk`, `tail_loop_string_param_reclaim`, `release_clear`, `state_segments` and `actor_end_memory` pass with 0 failures. (The two hazard trials passed five runs each, and eleven affected suites, 866 trials, passed in the first version.)
  - `linux_aarch64` (pix) and `linux_x86_64` (nix): built; the same nine suites pass with 0 failures; `memory_region_addition` 451 pass. On pix the 19 earlier `write_ref*` trials also passed 10 runs each.
  - `STM32-L476RG_raw`: built; run in QEMU only, not on the Nucleo. `memory_region_addition` 389 pass, 0 fail; `loop_homes_addition` 11; `recursive_function_addition` 326.
  - `ESP32-S3_raw`: the cross compiler builds and the runtime assembles. Run on a real board (one ESP32-S3, port `/dev/cu.usbserial-120`), one trial at a time, with the cross compiler built from the branch, output compared with the `.scout`: 20 `write_ref*` trials of `trials/memory_region_addition` passed (`write_ref_int64`, `write_ref_flat_tuple`, `write_ref_young_into_older_cell`, `write_ref_young_into_heap_shell_ref`, `write_ref_log_two_levels`, `write_ref_log_three_levels_record`, `write_ref_log_older_value`, `write_ref_log_repeated_overwrite`, `write_ref_log_scalar_cell_loop`, `write_ref_log_string_cell`, `write_ref_log_actor_five_messages`, `write_ref_log_actor_helper_depth`, and the eight `write_ref_log_board_*`), and so did one control trial from `loop_homes_addition` (`atom_field_and_atom_sum_param_1m_turns`). Not run on the ESP32-S3: the rest of `memory_region_addition`, the rest of `loop_homes_addition`, `recursive_function_addition` and the tail-loop suites. The port is verified only for those 21 trials.
  - No assembly golden (`.ascomp`) comparison was run on any target and the goldens are not refreshed.
- **The boards keep an entry per logged write in the owner's frame.** Measured in QEMU on the STM32: `main` on the board has a fixed 2 KiB auxiliary stack, so a chain built by repeated logged writes in `main` passes at 30 writes and aborts out of memory at 31; the same program in an actor passes 300. The hosted-size trials that exceed the board limits are skipped on both board targets (`trials/targets/STM32-L476RG_raw.skip`, `ESP32-S3_raw.skip`): `write_ref_log_chain_append` and the six `write_ref_log_chunks_*`. The STM32 limits in the skip lines are measured; the ESP32-S3 limits are assumed, not measured, and the seven skipped trials were not run on the ESP32-S3.
- The main thread, and any thread that runs emitted code on its own (non-chunk) stack, share one context (`_silica_rt_stack_ctx_unbounded`), so the log there assumes only `main` logs.
- A self tail call that drops its dynamic part: entries of its own frame can still arrive when a callee logs a cell of this frame and the frame keeps the callee's; the restart pops them (§3.11). No trial reaches this case; it is checked by reading and by the suites still passing.
- Every `.ascomp` assembly golden of the affected targets changes, because every scalar call site changed. None was compared or refreshed (see the status above).
- The fast paths were sized by reading the code; §5 holds the measurements made so far. No trial observes the cleared memory directly: the trials show that the clearing does no harm, not that it happens.
- A return that does not go through the log, an ordinary evacuated result, does not clear what it leaves under the new SP. That is how the evacuation behaved before this change and it is not changed here; a chunk the walk reuses for its destination can therefore hold residue of earlier calls.

## 7. Files changed and trials

Compiler, `apple_silicon_mac` (the same set under `linux_aarch64`; `linux_x86_64` changes the same files and adds `terms/prims/prims_actors_carrier_asm.silica`):

- `terms/prims/prims_memory.silica`: the write-log comment block, and the helper text (`L_wl_write`, `L_wl_deeper`, `L_wl_scalar_return`, `Lev_in_callee`, the log parts of `L_ev_frame`).
- `terms/term_message_copy.silica`: `wl_write_site_asm` and the functions above it (type tests, the undescribed site).
- `terms/term_emit_kind_compound_part2.silica`: the call of `wl_write_site_asm` after a `write_ref`.
- `terms/call.silica`: `call_post_sp_asm`, the log check after a scalar call.
- `emitter_core.silica`: `frame_clear_on_return_asm`, the clear skipped when the log needs the frame.
- `terms/prims/prims_actors_stack_asm.silica`: the larger stack contexts, the log head reset at dispatch start.
- `terms/prims/prims_actors_state_asm.silica`: `silica_rt_state_dispatch_end`, the whole-state copy when the log is not empty.

Trials (`trials/memory_region_addition`): `write_ref_young_into_older_cell`, `write_ref_young_into_heap_shell_ref`, and `write_ref_log_older_value`, `write_ref_log_repeated_overwrite`, `write_ref_log_three_levels_record`, `write_ref_log_two_levels`. `error_enforcement_addition/write_ref_young_into_older_cell_e2302` is unchanged.

Other targets (files that carry the port; read from the port notes):

- `linux_x86_64`: the files above plus `prims_actors_carrier_asm.silica`; `emitter_core.silica` also carries the restart call of `L_wl_frame_drop`.
- `ESP32-S3_raw`: `board/runtime/rt_frame.S`, `rt_state.S`, `rt_actors.S`; `shared/xt_frame.silica`; `terms/term_message_copy.silica`, `terms/term_emit_kind_compound_part2.silica`, `terms/prims/prims_memory.silica`; `emitter_core.silica`.
- `STM32-L476RG_raw`: `board/runtime/rt_defs.h`, `rt_actors.S`, `rt_frame.S`, `rt_state.S`; `shared/arm_frame.silica`; `terms/call.silica`; `native/native_machine.silica`; `terms/term_message_copy.silica`, `terms/term_emit_kind_compound_part2.silica`, `terms/prims/prims_memory.silica`; `emitter_core.silica`.

Board trials (`trials/memory_region_addition`), eight, sized for the boards (each header gives the hosted form it scales down): `write_ref_log_board_big_chain` (150-frame non-tail recursion, each frame writing into the previous node's cell), `write_ref_log_board_big_string` (a 640-byte string built by doubling and written into an older frame's cell), `write_ref_log_board_chain_actor` (100-node chain append inside a behaviour; also runs on hosted targets), `write_ref_log_board_chain_append` (15-node chain append from `main`), `write_ref_log_board_deep_frame_cell` (a cell in the behaviour's frame written 400 calls deep), `write_ref_log_board_deep_state_cell` (a cell in the actor's state written 400 calls deep, read by a second message), `write_ref_log_board_main_control` (30-level recursion in `main`), `write_ref_log_board_repeated` (state-cell writes at depth about 100 to 220 over 20 message pairs).

Hosted-size trials skipped on both board targets: `write_ref_log_chain_append`, `write_ref_log_chunks_big_chain`, `write_ref_log_chunks_big_string`, `write_ref_log_chunks_deep_frame_cell`, `write_ref_log_chunks_deep_state_cell`, `write_ref_log_chunks_main_control`, `write_ref_log_chunks_repeated` (seven).
