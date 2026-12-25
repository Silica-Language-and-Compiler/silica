/*
   Copyright 2026 Lee Scott Barney

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
*/

// The frame's dynamic part on the ESP32-S3 (compiler/design_documents/chunk15_stack_memory_design.md
// §2.6, §3.1-§3.5; the board re-expression of the hosted emitters' L_dyn_alloc / L_adopt / L_ev_frame,
// which are emitted helpers there and runtime routines here: shared/xt_frame.silica).
//
// The emitter's SP (VRG_VSP) runs on the auxiliary stack, a chain of heap chunks (rt_actors.S
// "Growable stacks"); the fixed part of a frame is the a1 frame ENTRY allocates. The DYNAMIC part of a
// frame -- frame allocations, adopted and evacuated results -- lies on the auxiliary stack between the
// frame's FLOOR (VRG_FLOOR, one word per core like SP; saved with SP at a context switch, ACB_CTX_FLOOR)
// and its transient pushes [SP, FLOOR) (argument slabs, operand parks; addressed only relative to SP).
//
// The invariant every routine here keeps: the transient part is contiguous and lies in the current
// auxiliary chunk. Either FLOOR is in the current chunk and the transient part is [SP, FLOOR), or SP is
// in a continuation chunk this file appended (CH_MIRROR 0, CH_RET = the FLOOR it continues) and the
// transient part is [SP, CH_TOP) of that chunk (rt_transient_len).
//
// Entries (CALL8 from emitted code; X0-X2 are the caller's a10-a15 and survive unless the entry answers
// in them; the register block's X3-X8 are untouched). The caller's a10-a15 ARE this window's a2-a7
// (CALL8 rotates by eight), so an entry that uses a2-a7 as locals saves them at entry and puts them
// back at every return, as silica_rt_aux_grow does (xt_vr vsp_reserve_check: "the runtime keeps the
// caller's a2-a7 ... it never writes its own a2-a7"). Without that, a call site's result pointer
// (X0 after silica_rt_adopt), a list's head and tail across silica_rt_dyn_alloc, come back as the
// routine's scratch values.
//   silica_rt_dyn_alloc    VRG_ARG = n (a multiple of 16) -> VRG_ARG = a block of n bytes directly under
//                          the floor; the transient part moves down under it and the floor goes down by n.
//                          A block that does not fit the chunk takes a fresh chunk (the transient part
//                          moving with it); main's auxiliary stack does not grow (rt_actors.S aux_grow).
//   silica_rt_adopt        VRG_ARG = the pre-call SP p: [SP, p), the callee's frames and dynamic part,
//                          becomes the bottom of this frame's dynamic part (design §3.3 (a)); the
//                          transient part [p, FLOOR) moves below SP. Nothing left (SP == p): SP stays.
//   silica_rt_ev_frame     X0 = value, X1 = KIND, X2 = AUX of its root descriptor entry, X3 (THREADPTR
//                          +0) = the pre-call SP p -> X0 = the value with every node of it that lies in
//                          the callee's frames copied (one pass, rt_state.S copier in frame mode) to
//                          directly under p when the callee never left p's chunk and the chunk has the
//                          room (main always: its stack is one chunk), else into a fresh chunk appended
//                          to the chain; either way the copy becomes the bottom of this frame's dynamic
//                          part, and the callee's chunks go back. A value with nothing new restores
//                          SP = p (the callee's frames are dead).
//   silica_rt_loop_reclaim the root block of a self-tail-call loop at SP -> VRG_ARG = the parameter
//                          tuple, evacuated against the loop floor when the loop's dynamic part has
//                          passed its limit (see the routine).
//   silica_rt_frame_clear  VRG_ARG = e, the running frame's SP at entry: every byte of the auxiliary
//                          stack between SP and e is cleared, across chunks (memory is cleared when it
//                          is released; see the routine).
//
//   silica_rt_wl_write / silica_rt_wl_write_tuple, silica_rt_wl_return, silica_rt_wl_keep
//                          the write log: see "The write log" below.
//
// Frame depth: every routine here runs on the caller's machine chunk inside the runtime reserve
// (tools/main_stack_bound.py: silica_rt_dyn_alloc__stack_bound and siblings below).
//
// THE WRITE LOG (compiler/design_documents/write_ref_write_log.md; the board re-expression of the hosted
// emitters' L_wl_write and the log walk of L_ev_frame). write_ref(cell, value) can store a pointer to a
// node of the writing frame into a cell that an older frame, the actor's state or a message owns. The
// evacuation starts at a call's result, so such a node was never found: the cell kept the address of a
// released frame. The pieces:
//   The log. Per running context, two words of the core's register block: VRG_WLHEAD, the first entry,
//     and VRG_WLOWNER, the auxiliary SP of the frame that last logged or took the log over (the OWNER:
//     no entry and no node a logged cell names lies deeper than it). A context switch keeps both with the
//     leaving context (rt_actors.S silica_rt_ctx_switch: in its own frame on that context's machine
//     stack; a context entered afresh starts with 0, silica_rt_ctx_prepare). An entry is 16 bytes of the
//     writing frame's dynamic part: [0] the address of the words written (the cell of a one-word ref, the
//     payload of a tuple ref), [4] their descriptor (N at +0, the entries from +16; 0 or 1: the
//     descriptors cannot follow the type), [8] the next entry, [12] 0.
//   The write. A write_ref site whose stored type can hold a pointer calls silica_rt_wl_write (one-word
//     cell) or silica_rt_wl_write_tuple (payload) after its store (terms/term_message_copy.silica
//     wl_write_site_asm): the caller's X1 (a12, this window's a4) is the cell, VRG_ARG the descriptor,
//     VRG_WLARG the frame's SP at entry ([X29, #0]). A cell of the writing frame itself (between SP and
//     the entry SP, across chunks, as silica_rt_frame_clear walks them) is not logged: it dies with the
//     value. An undescribed one-word value that is no pointer into this context's auxiliary chain is not
//     logged. An address already in the log gets no second entry (each cell is copied back once). Every
//     logging write makes the current SP the owner.
//   The return. silica_rt_ev_frame looks at the log before it measures. With an owner that is not
//     provably the caller's (silica_rt_wl_owner_new) the measure and the copy take every entry after the
//     result (rt_state.S silica_rt_frame_measure / silica_rt_frame_copy): an entry whose cell lies in the
//     callee's range is dropped; any other cell's words are copied back in place and the callee's nodes
//     they name go under the caller's floor with the result's; an entry that lay in the callee's range is
//     moved with them; and the caller's SP becomes the owner, so the same happens at the caller's return.
//     An entry without a descriptor cannot be walked: the callee's frame is kept instead
//     (silica_rt_adopt), or, for a loop reclaim, nothing is reclaimed.
//   A scalar result. The call site reads VRG_WLHEAD (xt_frame postcall_sp_restore_asm: three
//     instructions when the log is empty) and otherwise calls silica_rt_wl_return, the evacuation with a
//     scalar result, which also puts SP back.
//   The frame clear. silica_rt_frame_clear leaves a frame the owner lies in uncleared: the caller copies
//     out of it right after the return and the evacuation then clears what the callee left, as it does
//     for every callee (what the caller does not copy is cleared: the chunk path returns the callee's
//     chunks and clears its part of the pre-call chunk, the in-place path clears from the scratch block
//     to the new SP, a result with nothing new clears [SP, p)).
//   The drops inside a frame. A dynamic-part release before a call (xt_frame dyn_release_asm) and the
//     restart of a loop that does not keep its dynamic part (emitter_core tco_restart_stub) ask
//     silica_rt_wl_keep first when the log is not empty: an owner inside the part about to go keeps it.
//   The dispatch. A dispatch starts with an empty log (a fresh context; silica_rt_run_behaviour clears it
//     too), and a dispatch that ends with entries has its whole live state copied (rt_state.S
//     silica_rt_state_dispatch_end): a state cell may name a frame node.
// The owner test is conservative: an owner address that is in no chunk of the chain any more (a
// continuation chunk that was popped) counts as the callee's, which costs a walk and nothing else.

#define VRG_VSP          112
#define VRG_MLIMIT       116
#define VRG_ALIMIT       120
#define VRG_ATOP         124
#define VRG_MCHUNK       128
#define VRG_ACHUNK       132
#define VRG_ARG          136
#define VRG_FLOOR        140
#define VRG_CCB          144
#define VRG_WLHEAD       152
#define VRG_WLOWNER      156
#define VRG_WLARG        160

#define CH_NEXT          0
#define CH_PREV          4
#define CH_SIZE          8
#define CH_RET           12
#define CH_LIMIT         16
#define CH_TOP           20
#define CH_BAND          24
#define CH_INDEX         28
#define CH_MIRROR        32
#define CH_USABLE_OFF    128
#define ACHUNK_CAP       4096
// The largest byte count one run-time-sized allocation may ask for: far
// above this board's memory, and small enough that no sum the allocators make from it (the count plus
// headers, rounding, headroom, the transient part or an address) can pass 32 bits. A larger request can
// never be met, so each entry refuses it before doing any arithmetic with it. The emitter refuses the
// same sizes in 64 bits before the low word is passed (terms/prims/prims_memory.silica emit_alloc_buf,
// emit_alloc_buf_retained).
#define RT_ALLOC_MAX     0x08000000
#define ACHUNK_HEADROOM  256

#define ACB_KIND         19
#define ACB_CTX_VSP      68
#define ACB_ACHAIN       52
#define ACB_ACUR         56
#define ACB_PEAK         116
#define ACB_HW_A         124
#define ACB_CTX_FLOOR    204

#define DBREAKC_STORE_64 0x80000000

    .text

// rt_transient_len(a2 = sp, a3 = floor, a4 = the chunk sp is in) -> a2 = the transient bytes above sp:
// floor - sp when floor lies in the chunk ([limit, top]), else top - sp (a continuation chunk).
    .align  4
    .type   rt_transient_len, @function
rt_transient_len:
    entry   a1, 32
    l32i    a8, a4, CH_LIMIT
    l32i    a9, a4, CH_TOP
    bltu    a3, a8, 1f
    bltu    a9, a3, 1f
    sub     a2, a3, a2
    retw
1:  sub     a2, a9, a2
    retw
    .size   rt_transient_len, . - rt_transient_len

// rt_move_down(a2 = src, a3 = dst, a4 = bytes): copies [src, src + bytes) to [dst, dst + bytes), dst <=
// src (ascending copy, safe for an overlap in that direction). Word granularity: every SP and floor is
// 16-byte aligned and the transient part a multiple of 16.
    .align  4
    .type   rt_move_down, @function
rt_move_down:
    entry   a1, 32
    beqz    a4, 2f
    add     a5, a2, a4
1:  l32i    a8, a2, 0
    s32i    a8, a3, 0
    addi    a2, a2, 4
    addi    a3, a3, 4
    bltu    a2, a5, 1b
2:  retw
    .size   rt_move_down, . - rt_move_down

// rt_move_up(a2 = src, a3 = dst, a4 = bytes): copies [src, src + bytes) to [dst, dst + bytes), dst >=
// src (descending copy, safe for an overlap in that direction). Word granularity as rt_move_down.
    .align  4
    .type   rt_move_up, @function
rt_move_up:
    entry   a1, 32
    beqz    a4, 2f
    add     a5, a2, a4
    add     a6, a3, a4
1:  addi    a5, a5, -4
    addi    a6, a6, -4
    l32i    a8, a5, 0
    s32i    a8, a6, 0
    bltu    a2, a5, 1b
2:  retw
    .size   rt_move_up, . - rt_move_up

// silica_rt_aux_chunk_append(a2 = acb, a3 = the chunk to append after, a4 = bytes needed, a5 = the SP
// a restore to pops it (CH_RET)) -> a2 = the chunk (CH_MIRROR 0, CH_RET set), 0 when the heap is
// exhausted, -1 when the actor's lowered reservation is reached. The chain above `after` is reused or
// returned by silica_rt_chunk_next. Nothing is published in the register block: the caller does that.
// The chunk counts as silica_rt_aux_grow's does (rt_actors.S): in what this dispatch of `acb` reached
// (ACB_PEAK bits 8-15, the chunk's index) and in the actor's auxiliary high water (ACB_HW_A, the
// chain's bytes, summed here: no call is added under silica_rt_chunk_next's chain). `acb` is the
// running actor, or the parked caller a reply is placed for (rt_state.S silica_rt_reply_place): its
// own dispatch writes neither word while it waits. Never main: every caller turns main away first.
    .align  4
    .global silica_rt_aux_chunk_append
    .type   silica_rt_aux_chunk_append, @function
silica_rt_aux_chunk_append:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    addi    a12, a4, 16
    movi    a13, ACHUNK_CAP
    movi    a14, ACHUNK_HEADROOM
    movi    a15, 0
    call8   silica_rt_chunk_next
    beqz    a10, 9f
    movi    a8, -1
    beq     a10, a8, 9f
    s32i    a5, a10, CH_RET
    movi    a8, 0
    s32i    a8, a10, CH_MIRROR
    // this dispatch's peak (ACB_PEAK bits 8-15) and the actor's high water
    l32i    a4, a10, CH_INDEX
    movi    a8, 255
    bltu    a4, a8, 1f
    mov     a4, a8
1:  l32i    a7, a2, ACB_PEAK
    extui   a8, a7, 8, 8
    bgeu    a8, a4, 2f
    movi    a8, 0xffff00ff
    and     a7, a7, a8
    slli    a4, a4, 8
    or      a7, a7, a4
    s32i    a7, a2, ACB_PEAK
2:  l32i    a6, a2, ACB_ACHAIN
    movi    a7, 0
3:  beqz    a6, 4f
    l32i    a8, a6, CH_SIZE
    add     a7, a7, a8
    l32i    a6, a6, CH_NEXT
    j       3b
4:  l32i    a8, a2, ACB_HW_A
    bgeu    a8, a7, 9f
    s32i    a7, a2, ACB_HW_A
9:  mov     a2, a10
    retw
    .size   silica_rt_aux_chunk_append, . - silica_rt_aux_chunk_append

// silica_rt_aux_reservation_reached(): the running actor asked its auxiliary stack for a block its
// lowered reservation does not allow (silica_rt_aux_chunk_append answered -1). What a copy under way
// holds goes back (nothing when none is), and the actor ends with (:explicit, :reservation_exceeded) as
// silica_rt_aux_grow ends it: a store into the guard band of its current auxiliary chunk, on purpose, so
// the watchpoint raises the debug exception a real overflow would. Called only with an actor current
// (every caller turns main away first). Never returns.
    .align  4
    .global silica_rt_aux_reservation_reached
    .type   silica_rt_aux_reservation_reached, @function
silica_rt_aux_reservation_reached:
    entry   a1, 32
    call8   silica_rt_copier_abandon
    rur     a8, threadptr
    l32i    a8, a8, VRG_ACHUNK
    l32i    a8, a8, CH_BAND
    movi    a9, 0
    s32i    a9, a8, 0
1:  j       1b
    .size   silica_rt_aux_reservation_reached, . - silica_rt_aux_reservation_reached

// rt_publish_chunk(a2 = chunk): the running context moves to this auxiliary chunk (VRG_ACHUNK, the
// limit, the top a release pops at, the guard band's watchpoint). SP and the floor are the caller's.
// Global as silica_rt_aux_publish_chunk: a woken caller moves into the chunk a reply was placed in
// (rt_actors.S silica_rt_actor_call).
    .align  4
    .global silica_rt_aux_publish_chunk
    .type   silica_rt_aux_publish_chunk, @function
    .type   rt_publish_chunk, @function
silica_rt_aux_publish_chunk:
rt_publish_chunk:
    entry   a1, 32
    rur     a8, threadptr
    s32i    a2, a8, VRG_ACHUNK
    l32i    a9, a2, CH_LIMIT
    s32i    a9, a8, VRG_ALIMIT
    l32i    a9, a2, CH_TOP
    l32i    a10, a2, CH_MIRROR
    sub     a9, a9, a10
    s32i    a9, a8, VRG_ATOP
    l32i    a9, a2, CH_BAND
    wsr     a9, dbreaka1
    movi    a9, DBREAKC_STORE_64
    wsr     a9, dbreakc1
    isync
    retw
    .size   rt_publish_chunk, . - rt_publish_chunk

// No room: the running context's auxiliary stack cannot take the block (main's fixed stack, or an
// exhausted heap). Each entry calls silica_rt_region_alloc_failed (rt_console.S) at its own site, so
// the abort's address names the entry: an actor ends with (:explicit, :out_of_memory); main aborts.

// silica_rt_dyn_alloc: see the head of the file. Frame: [0..20] the caller's a2-a7 (its X0-X2 in
// a10-a15: this window's a2-a7 ARE those registers, so they are saved at entry and put back at the
// return; the emitted sites keep the head and tail of a list, a checked value, the ok flag in them).
    .align  4
    .global silica_rt_dyn_alloc
    .type   silica_rt_dyn_alloc, @function
silica_rt_dyn_alloc:
    entry   a1, 64
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a5, a1, 12
    s32i    a6, a1, 16
    s32i    a7, a1, 20
    rur     a8, threadptr
    l32i    a2, a8, VRG_ARG             // a2 = n
    movi    a9, RT_ALLOC_MAX
    bgeu    a9, a2, 1f
    j       8f                          // no chunk can hold it; the sums below must not wrap
1:  l32i    a3, a8, VRG_VSP             // a3 = sp
    l32i    a4, a8, VRG_FLOOR           // a4 = floor
    l32i    a5, a8, VRG_ACHUNK          // a5 = chunk
    mov     a10, a3
    mov     a11, a4
    mov     a12, a5
    call8   rt_transient_len
    mov     a6, a10                     // a6 = len
    // the floor in this chunk and room for the block and the moved transient part above the limit:
    // n + len <= floor - limit, compared without forming floor - n (size check: no
    // subtraction that can wrap)
    l32i    a8, a5, CH_LIMIT
    l32i    a9, a5, CH_TOP
    bltu    a4, a8, 2f
    bltu    a9, a4, 2f
    sub     a9, a4, a8                  // a9 = the room: floor - limit
    bltu    a9, a2, 2f
    sub     a9, a9, a2
    bltu    a9, a6, 2f
    sub     a7, a4, a2                  // a7 = block
    j       3f
2:  // a fresh chunk after this one: the block at its top, the transient part under it
    call8   silica_rt_current
    mov     a7, a10
    l8ui    a8, a7, ACB_KIND
    bnez    a8, 8f                      // main: no growth
    mov     a10, a7
    mov     a11, a5
    add     a12, a2, a6
    mov     a13, a3                     // a restore to the SP of entry (or above) pops the chunk
    call8   silica_rt_aux_chunk_append
    beqz    a10, 8f
    movi    a8, -1
    beq     a10, a8, 80f                // the lowered reservation: (:explicit, :reservation_exceeded)
    mov     a5, a10
    call8   rt_publish_chunk
    l32i    a7, a5, CH_TOP
    sub     a7, a7, a2
    movi    a8, -16
    and     a7, a7, a8                  // a7 = block (16-aligned under the top)
3:  // the transient part [sp, sp + len) goes to [block - len, block)
    mov     a10, a3
    sub     a11, a7, a6
    mov     a12, a6
    call8   rt_move_down
    rur     a8, threadptr
    sub     a9, a7, a6
    s32i    a9, a8, VRG_VSP
    s32i    a7, a8, VRG_FLOOR
    s32i    a7, a8, VRG_ARG
    l32i    a2, a1, 0                   // the caller's X0-X2 back
    l32i    a3, a1, 4
    l32i    a4, a1, 8
    l32i    a5, a1, 12
    l32i    a6, a1, 16
    l32i    a7, a1, 20
    retw
8:  call8   silica_rt_region_alloc_failed
9:  j       9b
80: call8   silica_rt_aux_reservation_reached
81: j       81b
    .size   silica_rt_dyn_alloc, . - silica_rt_dyn_alloc

// silica_rt_adopt: see the head of the file. [SP, p) is adopted: the transient part [p, FLOOR) (or the
// continuation form) moves below SP, which is then the bottom of the frame; the floor becomes SP.
// Frame: [0..20] the caller's a2-a7: its X0-X2 (the callee's result in a10:a11 is what the call site
// reads after this entry; design §3.3 (a), hosted L_adopt "X0-X8 are kept"), saved and put back.
    .align  4
    .global silica_rt_adopt
    .type   silica_rt_adopt, @function
silica_rt_adopt:
    entry   a1, 64
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a5, a1, 12
    s32i    a6, a1, 16
    s32i    a7, a1, 20
    rur     a8, threadptr
    l32i    a2, a8, VRG_ARG             // a2 = p
    l32i    a3, a8, VRG_VSP             // a3 = s
    beq     a2, a3, 9f                  // nothing placed: SP stays at p
    l32i    a4, a8, VRG_FLOOR           // a4 = floor
    l32i    a5, a8, VRG_ACHUNK          // a5 = the chunk s is in
    // the transient part is above p, in p's chunk: find it (p's chunk is at or below s's in the chain)
    mov     a6, a5
1:  l32i    a8, a6, CH_LIMIT
    l32i    a9, a6, CH_TOP
    bltu    a2, a8, 2f
    bgeu    a9, a2, 3f
2:  l32i    a6, a6, CH_PREV
    bnez    a6, 1b
    j       8f                          // p in no chunk of the chain: an invariant violation
3:  // Already adopted: a runtime routine that builds its result in THIS frame (silica_rt_frame_alloc:
    // supervisor_get_child_info, which_children, the topology records) placed it through
    // silica_rt_dyn_alloc, which moved the transient part under the block and lowered the floor, and
    // the call site then adopts [SP, p) as after a user call. The floor is then below p: in p's chunk
    // under p, or in a chunk appended after p's. SP and the floor are consistent already; nothing to
    // do. (Before this the transient length came out as floor - p, negative, and the adopt popped the
    // value or asked for a chunk main cannot have: supervisors_addition/supervisor_get_child_by_id.)
    l32i    a8, a6, CH_LIMIT
    l32i    a9, a6, CH_TOP
    bltu    a4, a8, 31f
    bltu    a9, a4, 31f
    bltu    a4, a2, 9f                  // the floor in p's chunk, below p
    j       32f
31: mov     a8, a6                      // the floor in a chunk after p's?
33: l32i    a8, a8, CH_NEXT
    beqz    a8, 32f
    l32i    a9, a8, CH_LIMIT
    bltu    a4, a9, 33b
    l32i    a9, a8, CH_TOP
    bltu    a9, a4, 33b
    j       9f
32: mov     a10, a2
    mov     a11, a4
    mov     a12, a6
    call8   rt_transient_len
    mov     a7, a10                     // a7 = len
    beqz    a7, 5f
    // room for it under s in s's chunk; else a fresh chunk holding only the transient part
    l32i    a8, a5, CH_LIMIT
    sub     a9, a3, a7
    bltu    a9, a8, 4f
    mov     a10, a2
    sub     a11, a3, a7
    mov     a12, a7
    call8   rt_move_down
    rur     a8, threadptr
    sub     a9, a3, a7
    s32i    a9, a8, VRG_VSP
    j       5f
4:  call8   silica_rt_current
    mov     a6, a10
    l8ui    a8, a6, ACB_KIND
    bnez    a8, 8f
    mov     a10, a6
    mov     a11, a5
    mov     a12, a7
    mov     a13, a3                     // the continuation of the floor s: a restore to s pops it
    call8   silica_rt_aux_chunk_append
    beqz    a10, 8f
    movi    a8, -1
    beq     a10, a8, 80f                // the lowered reservation: (:explicit, :reservation_exceeded)
    mov     a5, a10
    call8   rt_publish_chunk
    l32i    a9, a5, CH_TOP
    sub     a9, a9, a7
    mov     a10, a2
    mov     a11, a9
    mov     a12, a7
    call8   rt_move_down
    rur     a8, threadptr
    l32i    a9, a5, CH_TOP
    sub     a9, a9, a7
    s32i    a9, a8, VRG_VSP
5:  rur     a8, threadptr
    s32i    a3, a8, VRG_FLOOR
9:  l32i    a2, a1, 0                   // the caller's X0-X2 back
    l32i    a3, a1, 4
    l32i    a4, a1, 8
    l32i    a5, a1, 12
    l32i    a6, a1, 16
    l32i    a7, a1, 20
    retw
8:  call8   silica_rt_region_alloc_failed
    j       8b
80: call8   silica_rt_aux_reservation_reached
81: j       81b
    .size   silica_rt_adopt, . - silica_rt_adopt

// silica_rt_ev_frame: see the head of the file. Frame: [0] value lo, [4] value hi, [8] kind, [12] aux,
// [16] p, [20] s, [24] floor, [28] C0 (p's chunk), [32] len, [36] total, [40] dest chunk, [44] acb,
// [48] the destination chunk again (the copier's frame rule), [52..64] the caller's a4-a7 (its X1, X2:
// this entry answers in X0 only, so a4-a7 go back at the return), [68] final low, [72] scratch low,
// [76] the low end of the callee's bytes in C0, [80] the write log's state (0 not walked, 1 walked,
// 2 an entry without a descriptor: the callee's frame is kept).
    // The copier recurses through the descriptors (rt_state.S rt_sm_val / rt_sc_val: at most 13 levels,
    // term_message_copy mc_entry caps the depth at 12, each level 96 bytes of frames plus the leaf's
    // placement calls, under 300). In an actor the two recursive functions are checked frames that
    // grow the actor's stack by a chunk when they reach the limit (rt_state.S CHECKED_FRAME), so the
    // runtime reserve every machine chunk keeps no longer has to hold the copy. In main, whose stack
    // cannot grow, the copy runs in place while the room remains (rt_state.S CHECKED_FRAME,
    // STACK_FIXED_ROOM: a value linked through a bound `rec` ref is as deep as it is long), so the
    // depth the types bound is declared (tools/main_stack_bound.py <name>__stack_bound_fixed): 13 * 96 + 300 + this routine's own
    // 112 + the two passes' 48, rounded up (the frame is 128 since the write log's word at [80]: 16 more,
    // inside the bound's slack). The frame is 128 so that every local lies below the window
    // spill area ([frame - 32, frame): this routine's a4-a7, then its caller's a0-a3); with 80, [64]
    // overwrote the caller's spilled a0 (main's RETW faulted).
    .set    silica_rt_ev_frame__stack_bound_fixed, 2560
    // silica_rt_ev_frame_soft is the same routine for silica_rt_loop_reclaim (below): where the hard form
    // ends the actor or aborts for lack of room (no scratch room in main's one chunk, 60:; the heap has
    // no fresh chunk, 7:) it changes nothing and answers "not done": [THREADPTR + 0] = 0, X0 as it came.
    // The mode (1 soft, 0 hard) waits in local [40], which the hard path writes only once a destination
    // chunk exists. Same frame size at both entries, so one body serves both.
    .set    silica_rt_ev_frame_soft__stack_bound_fixed, 2560
    .align  4
    .global silica_rt_ev_frame_soft
    .type   silica_rt_ev_frame_soft, @function
silica_rt_ev_frame_soft:
    entry   a1, 128
    movi    a8, 1
    j       0f
    .size   silica_rt_ev_frame_soft, . - silica_rt_ev_frame_soft
    // silica_rt_wl_return is the same routine for a call site whose result is a scalar and whose context
    // has a write log (xt_frame postcall_sp_restore_asm; "The write log" at the head of the file): X0 =
    // the result as it came (it is answered unchanged; the root is taken as KIND 0, a word), VRG_ARG =
    // the pre-call SP. The caller's X1 and X2 (this window's a4-a7) come back as they were and the
    // register block's X3 is not read or written: the site passes nothing in them.
    // Mode 2: as the hard form, except that with nothing to walk (the owner is provably this frame's or
    // an older one's) nothing is measured and the callee's frames are not cleared again: a scalar
    // function clears its own frame (silica_rt_frame_clear) unless the log needed it.
    // An entry of its own, so the stack tool does not read the site as an evacuation of a result of
    // run-time size (tools/main_stack_bound.py matches silica_rt_ev_frame by name).
    .set    silica_rt_wl_return__stack_bound_fixed, 2560
    .align  4
    .global silica_rt_wl_return
    .type   silica_rt_wl_return, @function
silica_rt_wl_return:
    entry   a1, 128
    // The usual case first: the pre-call SP p lies in the current chunk and the owner lies in that chunk
    // at or above p (the log belongs to this frame or an older one: nothing of the callee's is named).
    // SP goes back to p exactly as the site's own restore would put it (xt_vr vsp_restore_check).
    rur     a8, threadptr
    l32i    a9, a8, VRG_ARG             // p
    l32i    a10, a8, VRG_ACHUNK
    l32i    a11, a10, CH_LIMIT
    bltu    a9, a11, 3f
    l32i    a10, a10, CH_TOP
    bltu    a10, a9, 3f
    l32i    a11, a8, VRG_WLOWNER
    bltu    a11, a9, 3f
    bltu    a10, a11, 3f
    s32i    a9, a8, VRG_VSP
    l32i    a11, a8, VRG_ALIMIT
    bltu    a9, a11, 1f
    l32i    a11, a8, VRG_ATOP
    bltu    a9, a11, 2f
1:  call8   silica_rt_aux_release
2:  retw
3:  movi    a8, 2
    s32i    a8, a1, 40                  // the mode
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    movi    a8, 0
    s32i    a8, a1, 8                   // KIND 0
    s32i    a8, a1, 12
    s32i    a4, a1, 52
    s32i    a5, a1, 56
    s32i    a6, a1, 60
    s32i    a7, a1, 64
    rur     a8, threadptr
    l32i    a9, a8, VRG_ARG             // p
    j       100f
    .size   silica_rt_wl_return, . - silica_rt_wl_return
    .align  4
    .global silica_rt_ev_frame
    .type   silica_rt_ev_frame, @function
silica_rt_ev_frame:
    entry   a1, 128
    movi    a8, 0
0:  s32i    a8, a1, 40                  // the mode
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a6, a1, 12
    s32i    a4, a1, 52
    s32i    a5, a1, 56
    s32i    a6, a1, 60
    s32i    a7, a1, 64
    rur     a8, threadptr
    l32i    a9, a8, 0                   // X3 = p
100:
    s32i    a9, a1, 16
    l32i    a9, a8, VRG_VSP
    s32i    a9, a1, 20
    l32i    a9, a8, VRG_FLOOR
    s32i    a9, a1, 24
    call8   silica_rt_current
    s32i    a10, a1, 44
    // C0: the chunk p lies in, at or below the current one
    rur     a8, threadptr
    l32i    a5, a8, VRG_ACHUNK
    l32i    a2, a1, 16
1:  l32i    a8, a5, CH_LIMIT
    l32i    a9, a5, CH_TOP
    bltu    a2, a8, 2f
    bgeu    a9, a2, 3f
2:  l32i    a5, a5, CH_PREV
    bnez    a5, 1b
    j       8f
3:  s32i    a5, a1, 28
    // [76] the low end of what the callee leaves in C0 below p: its SP while it is still in C0, else
    // C0's limit (it went on into further chunks). The chunk path clears [that, p) when SP leaves C0.
    rur     a8, threadptr
    l32i    a8, a8, VRG_ACHUNK
    l32i    a9, a1, 20
    beq     a8, a5, 30f
    l32i    a9, a5, CH_LIMIT
30: s32i    a9, a1, 76
    // the write log: walked with the result when it is not empty and its owner is not provably this
    // frame's own ("The write log" at the head of the file)
    movi    a8, 0
    s32i    a8, a1, 80
    rur     a8, threadptr
    l32i    a8, a8, VRG_WLHEAD
    beqz    a8, 35f
    l32i    a10, a1, 16
    l32i    a11, a1, 28
    call8   silica_rt_wl_owner_new
    s32i    a10, a1, 80
    bnez    a10, 35f
    l32i    a9, a1, 40                  // a scalar call (mode 2) with nothing to walk: SP = p, and the
    beqi    a9, 2, 37f                  // callee's frames are not cleared again
35: // measure the new part of the value (rt_state.S, frame mode: a node is new when it lies in
    // [C0 limit, p) or in a chunk above C0), and of what the log's cells name
    l32i    a10, a1, 0
    l32i    a11, a1, 8
    l32i    a12, a1, 12
    l32i    a13, a1, 16
    l32i    a14, a1, 28
    l32i    a15, a1, 80
    call8   silica_rt_frame_measure
    s32i    a10, a1, 36                 // total (a multiple of 16), 0: nothing new
    s32i    a11, a1, 80                 // the log's state after the measure: 0, 1 walked, 2 kept
    beqi    a11, 2, 90f                 // an entry without a descriptor: the callee's frame is kept
    bnez    a10, 4f
    // nothing new: the callee's frames are dead. They are cleared as a frame is at its release
    // (memory is cleared when it is released: silica_rt_frame_clear_raw, VRG_ARG = p, every byte of the
    // auxiliary stack between SP and p, across chunks; main as an actor), then SP goes back to p.
    // (A scalar call's callee whose frame the log needed did not clear it: silica_rt_frame_clear.)
    rur     a8, threadptr
    l32i    a9, a1, 16
    s32i    a9, a8, VRG_ARG
    call8   silica_rt_frame_clear_raw
37: rur     a8, threadptr
    l32i    a9, a1, 16
    s32i    a9, a8, VRG_VSP
    call8   silica_rt_aux_release
    l32i    a8, a1, 80
    beqz    a8, 38f
    call8   rt_wl_settle
38: l32i    a2, a1, 0
    l32i    a3, a1, 4
    l32i    a4, a1, 52                  // the caller's X1, X2 back
    l32i    a5, a1, 56
    l32i    a6, a1, 60
    l32i    a7, a1, 64
    retw
4:  l32i    a10, a1, 16
    l32i    a11, a1, 24
    l32i    a12, a1, 28
    call8   rt_transient_len
    s32i    a10, a1, 32                 // len
    l32i    a2, a1, 44
    l8ui    a8, a2, ACB_KIND
    bnez    a8, 6f                      // main: no chunk to append, the copy is made in place
    // An actor whose callee never left p's chunk (the current chunk is C0, so the new nodes all lie in
    // [s, p)): the copy is made in place too, as main's (6:), while the chunk has the room. A fresh
    // chunk for every evacuation cost a whole chunk (up to ACHUNK_CAP) for a result of a few bytes, and a
    // self tail call that passes such a result on (build(n - 1, cons(n, acc))) keeps every one of them
    // until the function returns: one chunk an iteration.
    // Only in main's own situation: the frame's floor lies in that chunk too (the transient part is
    // [p, floor)); a frame that continues from an older chunk (a grown chunk and its mirror) takes
    // the fresh chunk as before.
    rur     a8, threadptr
    l32i    a9, a8, VRG_ACHUNK
    l32i    a3, a1, 28
    bne     a9, a3, 7f
    l32i    a8, a1, 24                  // the floor
    l32i    a9, a3, CH_LIMIT
    bltu    a8, a9, 7f
    l32i    a9, a3, CH_TOP
    bgeu    a9, a8, 6f
7:  // the destination: a fresh chunk after the current (deepest) one, so no source chunk is reused;
    // a restore to p or above pops it (also reached from 6: when p's chunk has no room for the copy)
    l32i    a2, a1, 44
    rur     a8, threadptr
    l32i    a11, a8, VRG_ACHUNK
    mov     a10, a2
    l32i    a12, a1, 36
    l32i    a13, a1, 32
    add     a12, a12, a13
    l32i    a13, a1, 16
    call8   silica_rt_aux_chunk_append
    beqz    a10, 82f                    // the heap has no chunk: "not done" in the soft form
    movi    a8, -1
    beq     a10, a8, 80f                // the lowered reservation: (:explicit, :reservation_exceeded)
    s32i    a10, a1, 40
    // copy the new nodes into [top - total, top) of the destination chunk
    l32i    a3, a1, 40
    l32i    a4, a3, CH_TOP
    l32i    a5, a1, 36
    sub     a4, a4, a5                  // a4 = dest low
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    l32i    a12, a1, 8
    l32i    a13, a1, 12
    mov     a14, a4
    l32i    a15, a1, 16
    s32i    a3, a1, 48                  // the destination chunk, read by the copier's frame rule
    call8   silica_rt_frame_copy
    s32i    a10, a1, 0
    s32i    a11, a1, 4
    // the context moves to dest first: the chunks about to go back include the one whose guard band
    // this core's watchpoint is on, and the heap clears a released block whole, band and all
    // (silica_rt_free), so the watch has to be on dest's band before that store
    l32i    a10, a1, 40
    call8   rt_publish_chunk
    // unlink the callee's chunks: C0 -> dest, the chunks between go back
    l32i    a3, a1, 28
    l32i    a5, a1, 40
    l32i    a6, a3, CH_NEXT
    beq     a6, a5, 5f
    l32i    a7, a5, CH_PREV
    movi    a8, 0
    s32i    a8, a7, CH_NEXT
    mov     a10, a6
    call8   silica_rt_chunks_free_from
5:  s32i    a5, a3, CH_NEXT
    s32i    a3, a5, CH_PREV
    l32i    a8, a3, CH_INDEX
    addi    a8, a8, 1
    s32i    a8, a5, CH_INDEX
    // the transient part [p, p + len) under the copied nodes; SP and the floor follow
    l32i    a5, a1, 40
    l32i    a4, a5, CH_TOP
    l32i    a6, a1, 36
    sub     a4, a4, a6                  // dest low
    l32i    a7, a1, 32
    l32i    a10, a1, 16
    sub     a11, a4, a7
    mov     a12, a7
    call8   rt_move_down
    rur     a8, threadptr
    sub     a9, a4, a7
    s32i    a9, a8, VRG_VSP
    s32i    a4, a8, VRG_FLOOR
    // SP has left C0: what the callee left there below p is cleared (memory is cleared when it is
    // released; the callee's other chunks were cleared by the heap as they went back)
    l32i    a10, a1, 76
    l32i    a11, a1, 16
    bgeu    a10, a11, 50f
    sub     a11, a11, a10
    call8   silica_rt_zero_block
50: l32i    a8, a1, 80
    beqz    a8, 51f
    call8   rt_wl_settle                // the log was walked: this frame's SP is its owner now
51: l32i    a2, a1, 0
    l32i    a3, a1, 4
    l32i    a4, a1, 52                  // the caller's X1, X2 back
    l32i    a5, a1, 56
    l32i    a6, a1, 60
    l32i    a7, a1, 64
    retw
6:  // In place. Main: its auxiliary stack is one fixed chunk (C0; rt_start.S). An actor: the callee
    // stayed in p's chunk (above). The copy's final place is
    // directly under p, [p - total, p), which overlaps the callee's frames [s, p) the nodes are read
    // from. The copy pass therefore writes into SCRATCH, [scratch, scratch + total) below both s and
    // the final place (free: every deeper frame has returned), with every pointer already relocated by
    // (final - scratch) (silica_rt_frame_copy_delta, rt_state.S), and the block then moves up as bytes.
    // The transient part follows under the final place as on the chunk path. Frame: [68] final low,
    // [72] scratch low. No room in the chunk for the scratch or for the transient part (60:): main has
    // no chunk to append and aborts; an actor takes the fresh chunk (7:). An actor's chunk is then left
    // with nothing of the callee under the new SP: [scratch low, SP) is cleared (memory is cleared when
    // it is released; on the chunk path the clear at its end and the heap do it), in main as in an actor.
    l32i    a2, a1, 16                  // p
    l32i    a3, a1, 36                  // total
    sub     a4, a2, a3                  // a4 = final low (p and total are multiples of 16)
    l32i    a5, a1, 20                  // s
    bgeu    a4, a5, 1f
    mov     a5, a4
1:  sub     a6, a5, a3                  // a6 = scratch low
    l32i    a7, a1, 28                  // C0: main's chunk
    l32i    a8, a7, CH_LIMIT
    bltu    a6, a8, 60f                 // no room for the scratch
    l32i    a9, a1, 32                  // len
    sub     a9, a4, a9
    bltu    a9, a8, 60f                 // no room for the transient part under the final place
    s32i    a4, a1, 68
    s32i    a6, a1, 72
    sub     a10, a4, a6
    call8   silica_rt_frame_copy_delta
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    l32i    a12, a1, 8
    l32i    a13, a1, 12
    l32i    a14, a1, 72
    l32i    a15, a1, 16
    call8   silica_rt_frame_copy
    s32i    a10, a1, 0                  // the root, already at its final address
    s32i    a11, a1, 4
    movi    a10, 0
    call8   silica_rt_frame_copy_delta
    l32i    a10, a1, 72
    l32i    a11, a1, 68
    l32i    a12, a1, 36
    call8   rt_move_up                  // scratch -> [final low, p)
    l32i    a4, a1, 68
    l32i    a7, a1, 32
    l32i    a10, a1, 16
    sub     a11, a4, a7
    mov     a12, a7
    call8   rt_move_down                // the transient part [p, p + len) -> under the final place
    rur     a8, threadptr
    sub     a9, a4, a7
    s32i    a9, a8, VRG_VSP
    s32i    a4, a8, VRG_FLOOR
    l32i    a10, a1, 72                 // [scratch low, the new SP) is cleared
    bgeu    a10, a9, 62f                // (a transient part that reaches down past the scratch covers it)
    sub     a11, a9, a10
    call8   silica_rt_zero_block
62: l32i    a8, a1, 80
    beqz    a8, 63f
    call8   rt_wl_settle                // the log was walked, or the callee's frame kept: SP is its owner
63: l32i    a2, a1, 0
    l32i    a3, a1, 4
    l32i    a4, a1, 52                  // the caller's X1, X2 back
    l32i    a5, a1, 56
    l32i    a6, a1, 60
    l32i    a7, a1, 64
    retw
60: // p's chunk has no room for the copy in place
    l32i    a2, a1, 44
    l8ui    a8, a2, ACB_KIND
    beqz    a8, 7b                      // an actor: the fresh chunk
82: l32i    a8, a1, 40                  // the mode (no destination chunk was stored on this path)
    beqi    a8, 1, 83f
8:  call8   silica_rt_region_alloc_failed
    j       8b
80: call8   silica_rt_aux_reservation_reached
81: j       81b
90: // The write log holds an entry the descriptors cannot follow: the cell's value cannot be copied, so
    // the callee's frame stays, as at a site that adopts (silica_rt_adopt: [SP, p) becomes the bottom of
    // this frame's dynamic part); the result is answered as it came. A loop reclaim reclaims nothing.
    l32i    a8, a1, 40
    beqi    a8, 1, 83f
    rur     a8, threadptr
    l32i    a9, a1, 16
    s32i    a9, a8, VRG_ARG
    call8   silica_rt_adopt
    j       62b
83: rur     a8, threadptr               // soft: nothing was changed; [THREADPTR + 0] = 0 says "not done"
    movi    a9, 0
    s32i    a9, a8, 0
    j       62b
    .size   silica_rt_ev_frame, . - silica_rt_ev_frame

// ---- the reclaim of a self-tail-call loop (strings, lists and other described parameters) ------------
// A loop whose parameters can hold pointers keeps its dynamic part across the jump, so everything a turn
// allocates stayed until the function returned (trials/tail_loop_string_param_reclaim_addition). At the
// self tail call the emitted code pushes a ROOT BLOCK on the auxiliary stack (xt_frame
// loop_reclaim_open_asm) and calls silica_rt_loop_reclaim:
//   [H + 0] p, the loop floor (SP as the loop body was first entered)
//   [H + 4] the address of the loop's limit word (the frame record's fourth word, 0 at loop entry)
//   [H + 8] the root-word descriptor of the parameter tuple (term_message_copy ev_loop_descriptor_rodata)
//   [H + 16 ..] the tuple: one 8-byte word for each parameter in the block
// H is SP; the block is the whole transient part. D, the bytes of the loop's dynamic part (rt_loop_used),
// is compared with max(LOOP_RECLAIM_MIN, the limit word). Not above it: nothing is done. Above it: the
// tuple is evacuated against p by silica_rt_ev_frame_soft, the loop in the role of the callee (floor = p,
// X3 = p): the tuple and every node it reaches under p go directly under p, the rest of the dynamic part
// is dropped and cleared, SP and the floor settle under the copies, and the limit becomes twice the bytes
// kept. An evacuation that could not run leaves everything as it was and sets the limit to 2 * D, so the
// next attempt comes when the dynamic part has doubled. The limit makes the copying at most twice the
// bytes the loop allocated (a reclaim every turn would copy an accumulator's whole value every turn).
// Answer: VRG_ARG = the tuple's address (H + 16 as pushed, or its copy); the emitted code reloads the
// parameters from it and puts SP back to the floor. The caller's X0-X2 (this window's a2-a7) and the
// register block's X3-X8 are kept (X3 is saved around the evacuation, which takes p there).
#define LOOP_RECLAIM_MIN 256

// rt_loop_used(a2 = floor, a3 = p) -> a2 = the bytes of the dynamic part between the floor and p: p - floor
// when both lie in one chunk; otherwise the floor's chunk from the floor to its top plus every whole chunk
// between it and p's chunk (what p's chunk still holds under p is not counted: at most that chunk). The
// floor's chunk is the current one, or one below it when the root block's push continued in a chunk of
// its own.
    .align  4
    .type   rt_loop_used, @function
rt_loop_used:
    entry   a1, 32
    rur     a8, threadptr
    l32i    a4, a8, VRG_ACHUNK
1:  l32i    a8, a4, CH_LIMIT
    l32i    a9, a4, CH_TOP
    bltu    a2, a8, 2f
    bgeu    a9, a2, 3f
2:  l32i    a4, a4, CH_PREV
    bnez    a4, 1b
    movi    a2, 0                       // the floor in no chunk: nothing to count
    retw
3:  bltu    a3, a8, 4f
    bltu    a9, a3, 4f
    sub     a2, a3, a2                  // p in the floor's chunk
    retw
4:  sub     a2, a9, a2
5:  l32i    a4, a4, CH_PREV
    beqz    a4, 9f
    l32i    a8, a4, CH_LIMIT
    l32i    a9, a4, CH_TOP
    bltu    a3, a8, 6f
    bgeu    a9, a3, 9f                  // p's chunk
6:  l32i    a8, a4, CH_SIZE
    add     a2, a2, a8
    j       5b
9:  retw
    .size   rt_loop_used, . - rt_loop_used

// Frame: [0..20] the caller's a10-a15 (its X0-X2: this window's a2-a7, put back at the return), [24] H,
// [28] p, [32] the floor at entry, [36] the limit word's address, [40] D, [44] [48] X3, [52] the tuple's
// copy. The locals lie below the window spill area ([frame - 32, frame)). In main the evacuation runs in
// place (silica_rt_ev_frame_soft__stack_bound_fixed) under this frame.
    .set    silica_rt_loop_reclaim__stack_bound_fixed, 2656
    .align  4
    .global silica_rt_loop_reclaim
    .type   silica_rt_loop_reclaim, @function
silica_rt_loop_reclaim:
    entry   a1, 96
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a5, a1, 12
    s32i    a6, a1, 16
    s32i    a7, a1, 20
    rur     a8, threadptr
    l32i    a2, a8, VRG_VSP             // H
    s32i    a2, a1, 24
    l32i    a3, a2, 0                   // p
    s32i    a3, a1, 28
    l32i    a4, a8, VRG_FLOOR           // F
    s32i    a4, a1, 32
    l32i    a5, a2, 4                   // the limit word's address
    s32i    a5, a1, 36
    mov     a10, a4
    mov     a11, a3
    call8   rt_loop_used
    s32i    a10, a1, 40                 // D
    l32i    a5, a1, 36
    l32i    a8, a5, 0
    movi    a9, LOOP_RECLAIM_MIN
    bgeu    a8, a9, 1f
    mov     a8, a9
1:  bltu    a8, a10, 3f                 // the dynamic part has passed its limit
2:  rur     a8, threadptr               // nothing done: the tuple as it was pushed
    l32i    a9, a8, VRG_VSP
    addi    a9, a9, 16
    s32i    a9, a8, VRG_ARG
20: l32i    a2, a1, 0
    l32i    a3, a1, 4
    l32i    a4, a1, 8
    l32i    a5, a1, 12
    l32i    a6, a1, 16
    l32i    a7, a1, 20
    retw
3:  rur     a8, threadptr
    l32i    a9, a8, 0                   // X3 may hold a parameter: kept around the evacuation
    s32i    a9, a1, 44
    l32i    a9, a8, 4
    s32i    a9, a1, 48
    l32i    a3, a1, 28
    s32i    a3, a8, VRG_FLOOR           // the loop as the callee: its floor is p, no transient part
    s32i    a3, a8, 0                   // X3 = p
    movi    a9, 0
    s32i    a9, a8, 4
    l32i    a2, a1, 24
    l32i    a4, a2, 8                   // the root-word descriptor
    addi    a10, a2, 16                 // X0 = the tuple
    movi    a11, 0
    l32i    a12, a4, 16                 // X1 = KIND
    l32i    a13, a4, 20
    l32i    a14, a4, 24                 // X2 = AUX
    l32i    a15, a4, 28
    call8   silica_rt_ev_frame_soft
    s32i    a10, a1, 52                 // the tuple's copy
    rur     a8, threadptr
    l32i    a4, a8, 0                   // 0: not done
    l32i    a9, a1, 44
    s32i    a9, a8, 0
    l32i    a9, a1, 48
    s32i    a9, a8, 4
    beqz    a4, 4f
    l32i    a10, a8, VRG_FLOOR
    l32i    a11, a1, 28
    call8   rt_loop_used
    slli    a10, a10, 1
    l32i    a5, a1, 36
    s32i    a10, a5, 0                  // the limit: twice the bytes kept
    rur     a8, threadptr
    l32i    a9, a1, 52
    s32i    a9, a8, VRG_ARG
    j       20b
4:  l32i    a9, a1, 32                  // not done: the floor as it was, and no attempt before
    s32i    a9, a8, VRG_FLOOR           // the dynamic part has doubled
    l32i    a9, a1, 40
    slli    a9, a9, 1
    l32i    a5, a1, 36
    s32i    a9, a5, 0
    j       2b
    .size   silica_rt_loop_reclaim, . - silica_rt_loop_reclaim

// silica_rt_frame_alloc(a2 = bytes) -> a2 = a block in the dynamic part of the running frame (the
// runtime's own allocations of a list, a string, a runtime-built record: chunk 15 stage 4e, design
// §9.1). Rounded to 16; through VRG_ARG and silica_rt_dyn_alloc. The emitted call site adopts the
// frame's dynamic part after the runtime call returns (prims_actors@runtime_call_asm, the string and
// list helpers' own pre-call SP record).
//
// The block comes back ZEROED, the contract silica_rt_alloc gave these sites before chunk 15
// (rt_heap.S: "the payload is zeroed on every allocation, because reused memory is dirty and the
// emitted code reads the high words of fresh slots as zero"). The runtime's builders write the low
// word of each 8-byte field and leave the high words, a list handle's cursor on the next-chunk path,
// a string's NUL and a record's absent fields to the allocator; the dynamic part is reused transient
// memory (argument slabs, operand parks, earlier frames), so without this a tail handle read a stale
// cursor and a string a stale terminator (list_addition train_list_sum: 36 for 72).
    .align  4
    .global silica_rt_frame_alloc
    .type   silica_rt_frame_alloc, @function
silica_rt_frame_alloc:
    entry   a1, 32
    movi    a8, RT_ALLOC_MAX
    bgeu    a8, a2, 1f                  // before the rounding can wrap
    call8   silica_rt_region_alloc_failed
1:  addi    a2, a2, 15
    movi    a8, -16
    and     a2, a2, a8
    rur     a8, threadptr
    s32i    a2, a8, VRG_ARG
    call8   silica_rt_dyn_alloc
    rur     a8, threadptr
    l32i    a10, a8, VRG_ARG
    mov     a11, a2
    call8   silica_rt_zero_block
    rur     a8, threadptr
    l32i    a2, a8, VRG_ARG
    movi    a3, 0
    retw
    .size   silica_rt_frame_alloc, . - silica_rt_frame_alloc

// silica_rt_in_aux_chain(a2 = ptr) -> a2 = 1 when ptr lies in a chunk of the running context's
// auxiliary chain (a frame's dynamic part or transient part), 0 for the state chain, a mailbox buffer,
// the heap or the rodata. Leaf.
    .align  4
    .global silica_rt_in_aux_chain
    .type   silica_rt_in_aux_chain, @function
silica_rt_in_aux_chain:
    entry   a1, 32
    rur     a8, threadptr
    l32i    a3, a8, VRG_ACHUNK
1:  beqz    a3, 9f
    l32i    a4, a3, CH_LIMIT
    l32i    a5, a3, CH_TOP
    bltu    a2, a4, 2f
    bltu    a2, a5, 8f
2:  l32i    a3, a3, CH_PREV
    j       1b
8:  movi    a2, 1
    retw
9:  movi    a2, 0
    retw
    .size   silica_rt_in_aux_chain, . - silica_rt_in_aux_chain

// silica_rt_frame_clear: memory is cleared when it is released. The epilogue of a function that is not
// main, returns a frame-free scalar and may hold nodes in its frame (emitter_core
// frame_clear_on_return_asm, the hosted emitters' rule) calls it just before its caller drops
// [SP, pre-call SP) (xt_frame postcall_sp_restore_asm, silica_rt_aux_release): VRG_ARG = e, the frame's
// SP at entry ([X29, #0] of its record). Everything the frame owns on the auxiliary stack -- its dynamic
// part (silica_rt_dyn_alloc blocks, alloc_buf buffers, adopted callee frames) and its transient pushes --
// lies between SP and e, in the current chunk and in the chunks appended since the frame was entered,
// each reached from the next through CH_PREV. The walk starts at the current chunk with lo = SP: when e
// lies in the chunk ([limit, top]) it clears [lo, e) and stops; otherwise it clears [lo, top) (a grown
// chunk's mirror included: it copies bytes of the chunk below) and continues in the chunk below at
// lo = CH_RET, the SP that chunk was entered from (silica_rt_aux_grow, silica_rt_aux_chunk_append). A lo
// outside its chunk stops the walk. Nothing below a chunk's limit is written (its header, and the guard
// band [64, 128) the data breakpoint watches); SP, the floor, the chunk chain and the watchpoint are not
// changed. The caller's X0-X2 (this window's a2-a7) survive: a4-a6 are saved at entry and put back, a2,
// a3 and a7 are not written. Frame: 48 bytes, then silica_rt_zero_block's 32 (tools/main_stack_bound.py
// walks both).
// The write log ("The write log" at the head of the file): with a log whose owner is not provably above
// e (silica_rt_wl_owner_new against e and its chunk) the frame is left as it is: the caller walks the
// log right after the return (silica_rt_wl_return) and the evacuation clears what it does not copy.
// silica_rt_frame_clear_raw is the clear without that test, the evacuation's own.
    .align  4
    .global silica_rt_frame_clear_raw
    .type   silica_rt_frame_clear_raw, @function
silica_rt_frame_clear_raw:
    entry   a1, 48
    s32i    a4, a1, 0
    s32i    a5, a1, 4
    s32i    a6, a1, 8
    j       .Lrt_frame_clear_body
    .size   silica_rt_frame_clear_raw, . - silica_rt_frame_clear_raw
    .align  4
    .global silica_rt_frame_clear
    .type   silica_rt_frame_clear, @function
silica_rt_frame_clear:
    entry   a1, 48
    s32i    a4, a1, 0
    s32i    a5, a1, 4
    s32i    a6, a1, 8
    rur     a8, threadptr
    l32i    a9, a8, VRG_WLHEAD
    beqz    a9, .Lrt_frame_clear_body
    l32i    a4, a8, VRG_ARG             // e and the chunk it lies in
    l32i    a6, a8, VRG_ACHUNK
11: beqz    a6, .Lrt_frame_clear_body
    l32i    a8, a6, CH_LIMIT
    l32i    a9, a6, CH_TOP
    bltu    a4, a8, 12f
    bgeu    a9, a4, 13f
12: l32i    a6, a6, CH_PREV
    j       11b
13: mov     a10, a4
    mov     a11, a6
    call8   silica_rt_wl_owner_new
    bnez    a10, 9f                     // the log needs this frame: the caller copies out of it
.Lrt_frame_clear_body:
    rur     a8, threadptr
    l32i    a4, a8, VRG_ARG             // a4 = e
    l32i    a5, a8, VRG_VSP             // a5 = lo
    l32i    a6, a8, VRG_ACHUNK          // a6 = the chunk lo is in
1:  beqz    a6, 9f
    l32i    a8, a6, CH_LIMIT
    l32i    a9, a6, CH_TOP
    bltu    a5, a8, 9f                  // lo outside this chunk: stop
    bltu    a9, a5, 9f
    bltu    a4, a8, 2f
    bltu    a9, a4, 2f
    bgeu    a5, a4, 9f                  // e in this chunk: [lo, e)
    mov     a10, a5
    sub     a11, a4, a5
    call8   silica_rt_zero_block
    j       9f
2:  bgeu    a5, a9, 3f                  // the frame continues below: [lo, top) here
    mov     a10, a5
    sub     a11, a9, a5
    call8   silica_rt_zero_block
3:  l32i    a5, a6, CH_RET
    l32i    a6, a6, CH_PREV
    j       1b
9:  l32i    a4, a1, 0
    l32i    a5, a1, 4
    l32i    a6, a1, 8
    retw
    .size   silica_rt_frame_clear, . - silica_rt_frame_clear

// ---- the write log ("The write log" at the head of the file) -----------------------------------------

// silica_rt_wl_owner_new(a2 = p, a3 = the chunk p lies in) -> a2 = 0 when the log's owner provably lies
// at or above p in the stack's order (in p's chunk at or above p, or in a chunk before it in the chain),
// else 1: the owner is in the range below p (the callee's), or in no chunk that is still in the chain.
// Leaf.
    .align  4
    .global silica_rt_wl_owner_new
    .type   silica_rt_wl_owner_new, @function
silica_rt_wl_owner_new:
    entry   a1, 32
    rur     a8, threadptr
    l32i    a4, a8, VRG_WLOWNER
    l32i    a8, a3, CH_LIMIT
    l32i    a9, a3, CH_TOP
    bltu    a4, a8, 1f
    bltu    a9, a4, 1f
    bgeu    a4, a2, 8f                  // in p's chunk, at or above p
    j       9f
1:  l32i    a3, a3, CH_PREV             // a chunk before p's
2:  beqz    a3, 9f
    l32i    a8, a3, CH_LIMIT
    l32i    a9, a3, CH_TOP
    bltu    a4, a8, 3f
    bgeu    a9, a4, 8f
3:  l32i    a3, a3, CH_PREV
    j       2b
8:  movi    a2, 0
    retw
9:  movi    a2, 1
    retw
    .size   silica_rt_wl_owner_new, . - silica_rt_wl_owner_new

// rt_wl_settle(): after an evacuation that walked the log (or kept the callee's frame for it): the
// running frame's SP is the owner; no entry left, no owner.
    .align  4
    .type   rt_wl_settle, @function
rt_wl_settle:
    entry   a1, 32
    rur     a8, threadptr
    l32i    a9, a8, VRG_WLHEAD
    beqz    a9, 1f
    l32i    a9, a8, VRG_VSP
1:  s32i    a9, a8, VRG_WLOWNER
    retw
    .size   rt_wl_settle, . - rt_wl_settle

// silica_rt_wl_write / silica_rt_wl_write_tuple: a write_ref site, after its store. The caller's X1 low
// word (its a12: this window's a4, read and never written) is the cell; VRG_ARG = the descriptor of the
// words written (0: an undescribed one-word cell, 1: an undescribed payload); VRG_WLARG = the writing
// frame's SP at entry. The tuple form logs the payload the cell points at. This window's a2-a7 (the
// caller's X0-X2) are not written; the register block's X3-X8 are not touched. Frame: [0] the address
// logged, [4] the descriptor, [8] e. One entry is 16 bytes of the caller's dynamic part
// (silica_rt_dyn_alloc: the transient part moves under it, as for any frame allocation).
    .set    silica_rt_wl_write__aux_bound, 16
    .set    silica_rt_wl_write_tuple__aux_bound, 16
    .align  4
    .global silica_rt_wl_write_tuple
    .type   silica_rt_wl_write_tuple, @function
silica_rt_wl_write_tuple:
    entry   a1, 48
    l32i    a12, a4, 0                  // the payload
    j       0f
    .size   silica_rt_wl_write_tuple, . - silica_rt_wl_write_tuple
    .align  4
    .global silica_rt_wl_write
    .type   silica_rt_wl_write, @function
silica_rt_wl_write:
    entry   a1, 48
    mov     a12, a4                     // the cell
0:  beqz    a12, 9f
    s32i    a12, a1, 0
    rur     a8, threadptr
    l32i    a13, a8, VRG_ARG            // a13 = the descriptor
    s32i    a13, a1, 4
    l32i    a14, a8, VRG_WLARG          // a14 = e
    // the writing frame's own cell? [SP, e) across chunks, as silica_rt_frame_clear walks them
    l32i    a15, a8, VRG_VSP            // a15 = lo
    l32i    a11, a8, VRG_ACHUNK         // a11 = the chunk lo is in
1:  beqz    a11, 4f
    l32i    a8, a11, CH_LIMIT
    l32i    a9, a11, CH_TOP
    bltu    a15, a8, 4f                 // lo outside this chunk: the walk ends
    bltu    a9, a15, 4f
    bltu    a14, a8, 2f
    bltu    a9, a14, 2f
    bltu    a12, a15, 4f                // e in this chunk: the frame's own when lo <= address < e
    bltu    a12, a14, 9f
    j       4f
2:  bltu    a12, a15, 3f                // the frame continues below: its own when lo <= address < top
    bltu    a12, a9, 9f
3:  l32i    a15, a11, CH_RET
    l32i    a11, a11, CH_PREV
    j       1b
4:  bnez    a13, 5f
    // an undescribed one-word value: logged only when it can be a pointer into this context's frames
    l32i    a10, a12, 0
    movi    a8, 65536
    bltu    a10, a8, 9f
    call8   silica_rt_in_aux_chain
    beqz    a10, 9f
5:  // already in the log? (an entry that had no descriptor takes this one)
    l32i    a12, a1, 0
    l32i    a13, a1, 4
    rur     a8, threadptr
    l32i    a11, a8, VRG_WLHEAD
6:  beqz    a11, 7f
    l32i    a9, a11, 0
    beq     a9, a12, 60f
    l32i    a11, a11, 8
    j       6b
60: l32i    a9, a11, 4
    bgeui   a9, 2, 8f
    s32i    a13, a11, 4
    j       8f
7:  movi    a9, 16
    s32i    a9, a8, VRG_ARG
    call8   silica_rt_dyn_alloc
    rur     a8, threadptr
    l32i    a11, a8, VRG_ARG            // the entry
    l32i    a9, a1, 0
    s32i    a9, a11, 0
    l32i    a9, a1, 4
    s32i    a9, a11, 4
    l32i    a9, a8, VRG_WLHEAD
    s32i    a9, a11, 8
    movi    a9, 0
    s32i    a9, a11, 12
    s32i    a11, a8, VRG_WLHEAD
8:  rur     a8, threadptr               // the writing frame is the owner
    l32i    a9, a8, VRG_VSP
    s32i    a9, a8, VRG_WLOWNER
9:  retw
    .size   silica_rt_wl_write, . - silica_rt_wl_write

// silica_rt_wl_keep: VRG_ARG = b, an auxiliary SP this frame is about to go back to, dropping what lies
// below it (xt_frame dyn_release_asm: the frame's entry SP; emitter_core tco_restart_stub: the loop
// floor) -> VRG_ARG = 1 when the write log's owner is not provably at or above b (the part about to go
// may hold entries or nodes a logged cell names: it must stay), else 0. Called only with a log that is
// not empty. This window's a2-a7 (the caller's X0-X2) are not written.
    .align  4
    .global silica_rt_wl_keep
    .type   silica_rt_wl_keep, @function
silica_rt_wl_keep:
    entry   a1, 32
    rur     a8, threadptr
    l32i    a10, a8, VRG_ARG            // b and the chunk it lies in
    l32i    a11, a8, VRG_ACHUNK
1:  beqz    a11, 3f
    l32i    a8, a11, CH_LIMIT
    l32i    a9, a11, CH_TOP
    bltu    a10, a8, 2f
    bgeu    a9, a10, 4f
2:  l32i    a11, a11, CH_PREV
    j       1b
3:  movi    a10, 1                      // b in no chunk of the chain: keep
    j       5f
4:  call8   silica_rt_wl_owner_new
5:  rur     a8, threadptr
    s32i    a10, a8, VRG_ARG
    retw
    .size   silica_rt_wl_keep, . - silica_rt_wl_keep
