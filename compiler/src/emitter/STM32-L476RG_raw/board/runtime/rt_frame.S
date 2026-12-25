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

// The frame's dynamic part on the STM32L476RG (compiler/design_documents/chunk15_stack_memory_design.md
// §2.6, §3.1-§3.5; the ESP32-S3 port's rt_frame.S respelled for Thumb-2: shared/arm_frame.silica).
//
// The emitter's SP (VRG_VSP) runs on the auxiliary stack, a chain of heap chunks (rt_actors.S
// "Growable stacks"); the fixed part of a frame is the sp frame FRAME_ENTER allocates. The DYNAMIC part
// of a frame -- frame allocations, adopted and evacuated results -- lies on the auxiliary stack between
// the frame's FLOOR (VRG_FLOOR; saved with SP at a context switch, ACB_CTX_FLOOR) and its transient
// pushes [SP, FLOOR) (argument slabs, operand parks; addressed only relative to SP).
//
// The invariant every routine here keeps: the transient part is contiguous and lies in the current
// auxiliary chunk. Either FLOOR is in the current chunk and the transient part is [SP, FLOOR), or SP is
// in a continuation chunk this file appended (CH_MIRROR 0, CH_RET = the FLOOR it continues) and the
// transient part is [SP, CH_TOP) of that chunk (rt_transient_len).
//
// Entries (bl from emitted code; every register but r10, r11, lr is kept, ENTRY_SAVE / ENTRY_RET):
//   silica_rt_dyn_alloc    VRG_ARG = n (a multiple of 16) -> VRG_ARG = a block of n bytes directly under
//                          the floor; the transient part moves down under it and the floor goes down by n.
//                          A block that does not fit the chunk takes a fresh chunk (the transient part
//                          moving with it); main's auxiliary stack does not grow.
//   silica_rt_adopt        VRG_ARG = the pre-call SP p: [SP, p), the callee's frames and dynamic part,
//                          becomes the bottom of this frame's dynamic part (design §3.3 (a)); the
//                          transient part [p, FLOOR) moves below SP. Nothing left (SP == p): SP stays.
//   silica_rt_ev_frame     X0 = value, X1 = KIND, X2 = AUX of its root descriptor entry, X3 (TP + 0) =
//                          the pre-call SP p, X3's high word (TP + 4) = the calling frame's entry SP (0:
//                          not given; the write log's pruning) -> X0 = the value with every node of it that lies in the
//                          callee's frames ([C0 limit, p) of p's chunk C0, or a chunk above C0) copied
//                          below this frame's floor (design §3.3 (b), §3.5): in place -- into scratch
//                          below the callee's SP and then moved up to [p - total, p) -- in main (one
//                          fixed auxiliary chunk) and in an actor whose callee never left p's chunk
//                          while that chunk has the room; otherwise (an actor) into a fresh auxiliary
//                          chunk appended after the deepest one (the callee's chunks between C0 and it
//                          go back). The transient part follows
//                          under the copied nodes; SP and the floor settle under it. Nothing new: SP goes
//                          back to p and the callee's chunks are released. The measure and the copy are
//                          rt_state.S silica_rt_frame_measure / silica_rt_frame_copy (the copier).
//   silica_rt_loop_reclaim the root block of a self-tail-call loop at SP -> VRG_ARG = the parameter
//                          tuple, evacuated against the loop floor when the loop's dynamic part has
//                          passed its limit (see the routine).
//   silica_rt_frame_clear  VRG_ARG = e, the running frame's SP at entry ([X29, #0] of its record): every
//                          byte of the auxiliary stack between SP and e is cleared, across chunks
//                          (memory is cleared when it is released; see the routine).
//   silica_rt_machine_frame_clear  r12 = SFRAME - 16: the caller's sp frame below its saved lr is cleared
//                          (the machine part of the same rule; see the routine).
//   silica_rt_wl_write, silica_rt_wl_frame_drop, silica_rt_wl_frame_quiet: the write log (below, "The
//                          write log").
// Internal (AAPCS): silica_rt_frame_new(r0 = ptr, r1 = e) -> r0 0/1 (ptr in the frame entered at e or deeper);
// silica_rt_frame_alloc(r0 = bytes) -> r0 zeroed block in the running frame's dynamic
// part; silica_rt_in_aux_chain(r0 = ptr) -> r0 0/1; silica_rt_aux_chunk_append(r0 = acb, r1 = after,
// r2 = bytes, r3 = the SP a restore to pops it) -> r0 chunk, 0 (heap exhausted) or -1 (reservation);
// silica_rt_aux_publish_chunk(r0 = chunk).

#include "rt_defs.h"

    .syntax unified
    .cpu cortex-m4
    .fpu fpv4-sp-d16
    .thumb

    .section .text.silica_rt_frame, "ax", %progbits

// rt_transient_len(r0 = sp, r1 = floor, r2 = the chunk sp is in) -> r0 = the transient bytes above sp:
// floor - sp when floor lies in the chunk ([limit, top]), else top - sp (a continuation chunk).
    LFUNC rt_transient_len
    ldr     r3, [r2, #CH_LIMIT]
    ldr     r12, [r2, #CH_TOP]
    cmp     r1, r3
    blo.w   1f
    cmp     r12, r1
    blo.w   1f
    sub     r0, r1, r0
    bx      lr
1:  sub     r0, r12, r0
    bx      lr
    .size   rt_transient_len, . - rt_transient_len

// rt_move_down(r0 = src, r1 = dst, r2 = bytes): copies [src, src + bytes) to [dst, dst + bytes), dst <=
// src (ascending copy, safe for an overlap in that direction). Word granularity: every SP and floor is
// 16-byte aligned and the transient part a multiple of 16.
    LFUNC rt_move_down
    cmp     r2, #0
    beq.w   2f
    add     r2, r0, r2
1:  ldr     r3, [r0], #4
    str     r3, [r1], #4
    cmp     r0, r2
    blo.w   1b
2:  bx      lr
    .size   rt_move_down, . - rt_move_down

// rt_move_up(r0 = src, r1 = dst, r2 = bytes): dst >= src (descending copy).
    LFUNC rt_move_up
    cmp     r2, #0
    beq.w   2f
    add     r3, r0, r2
    add     r12, r1, r2
1:  ldr     r2, [r3, #-4]!
    str     r2, [r12, #-4]!
    cmp     r0, r3
    blo.w   1b
2:  bx      lr
    .size   rt_move_up, . - rt_move_up

// silica_rt_aux_chunk_append(r0 = acb, r1 = after, r2 = bytes needed, r3 = ret SP) -> r0 chunk / 0 / -1.
// The chunk counts as silica_rt_aux_grow's does (rt_actors.S): in what this dispatch of `acb` reached
// (ACB_PEAK bits 8-15, the chunk's index) and in the actor's auxiliary high water (ACB_HW_A, the chain's
// bytes, summed here). `acb` is the running actor, or the parked caller a reply is placed for
// (rt_state.S silica_rt_reply_place). Never main: every caller turns main away first.
    FUNC silica_rt_aux_chunk_append
    push    {r4, r5, lr}
    mov     r4, r3
    mov     r5, r0
    add     r2, r2, #16
    movw    r3, #1                          // kind 1: an auxiliary chunk (rt_actors.S silica_rt_chunk_next)
    bl      silica_rt_chunk_next
    cmp     r0, #0
    beq.w   9f
    adds    r1, r0, #1
    beq.w   8f                              // -1: the lowered reservation
    str     r4, [r0, #CH_RET]
    movw    r1, #0
    str     r1, [r0, #CH_MIRROR]
    ldr     r1, [r0, #CH_INDEX]
    cmp     r1, #255
    it      hi
    movhi   r1, #255
    ldr     r2, [r5, #ACB_PEAK]
    ubfx    r3, r2, #8, #8
    cmp     r3, r1
    bhs.w   1f
    bic     r2, r2, #0xFF00
    orr     r2, r2, r1, lsl #8
    str     r2, [r5, #ACB_PEAK]
1:  ldr     r1, [r5, #ACB_ACHAIN]           // the actor's high water (get_actor_memory_usage)
    movw    r2, #0
2:  cmp     r1, #0
    beq.w   3f
    ldr     r3, [r1, #CH_SIZE]
    add     r2, r2, r3
    ldr     r1, [r1, #CH_NEXT]
    b.w     2b
3:  ldr     r1, [r5, #ACB_HW_A]
    cmp     r1, r2
    it      lo
    strlo   r2, [r5, #ACB_HW_A]
9:  pop     {r4, r5, pc}
8:  // The lowered reservation of `acb` would be passed. The running actor ends here with
    // (:explicit, :reservation_exceeded) (rt_actors.S silica_rt_reservation_reached; this frame is given
    // back first, so the end runs no deeper than the caller's allocation failure would). For a parked
    // caller (a reply being placed) the answer is -1 and the caller of this routine decides.
    MOV32   r1, silica_rt_cores
    ldr     r1, [r1, #CORE_CURRENT]
    cmp     r1, r5
    bne.w   9b
    pop     {r4, r5, lr}
    b.w     silica_rt_reservation_reached
    .size   silica_rt_aux_chunk_append, . - silica_rt_aux_chunk_append

// silica_rt_aux_publish_chunk(r0 = chunk): the running context moves to this auxiliary chunk
// (VRG_ACHUNK, the limit, the top a release pops at). SP and the floor are the caller's. The running
// context's ACB records the chunk too (ACB_ACUR), as silica_rt_aux_grow and silica_rt_aux_release do:
// a context switch does not save VRG_ACHUNK, and the resume publishes ACB_ACUR (rt_actors.S
// rt_publish_context). Without the store a context that suspended after a move made here (a frame
// allocation, an adoption or an evacuation that took a chunk, then a cast's backpressure wait) resumed
// in the chunk of its last growth or release, which may have gone back to the heap since. Clobbers
// r1, r2.
    FUNC silica_rt_aux_publish_chunk
    str     r0, [r9, #VRG_ACHUNK]
    MOV32   r1, silica_rt_cores
    ldr     r1, [r1, #CORE_CURRENT]
    str     r0, [r1, #ACB_ACUR]
    ldr     r1, [r0, #CH_LIMIT]
    str     r1, [r9, #VRG_ALIMIT]
    ldr     r1, [r0, #CH_TOP]
    ldr     r2, [r0, #CH_MIRROR]
    sub     r1, r1, r2
    str     r1, [r9, #VRG_ATOP]
    bx      lr
    .size   silica_rt_aux_publish_chunk, . - silica_rt_aux_publish_chunk

// silica_rt_dyn_alloc: see the head of the file.
    FUNC silica_rt_dyn_alloc
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_ARG]              // r4 = n
    cmp     r4, #RT_ALLOC_MAX
    bhi.w   8f                              // no chunk can hold it; the sums below must not wrap
    ldr     r5, [r9, #VRG_VSP]              // r5 = sp
    ldr     r6, [r9, #VRG_FLOOR]            // r6 = floor
    ldr     r7, [r9, #VRG_ACHUNK]           // r7 = chunk
    mov     r0, r5
    mov     r1, r6
    mov     r2, r7
    bl      rt_transient_len
    mov     r8, r0                          // r8 = len
    // the floor in this chunk and room for the block and the moved transient part above the limit:
    // n + len <= floor - limit, compared without forming floor - n (size check: no
    // subtraction that can wrap)
    ldr     r0, [r7, #CH_LIMIT]
    ldr     r1, [r7, #CH_TOP]
    cmp     r6, r0
    blo.w   2f
    cmp     r1, r6
    blo.w   2f
    sub     r1, r6, r0                      // r1 = the room: floor - limit
    cmp     r4, r1
    bhi.w   2f
    sub     r1, r1, r4
    cmp     r8, r1
    bhi.w   2f
    sub     r3, r6, r4                      // r3 = block
    b.w     3f
2:  // a fresh chunk after this one: the block at its top, the transient part under it
    bl      silica_rt_current
    ldrb    r1, [r0, #ACB_KIND]
    cmp     r1, #0
    bne.w   8f                              // main: no growth
    mov     r1, r7
    add     r2, r4, r8
    mov     r3, r5                          // a restore to the SP of entry (or above) pops the chunk
    bl      silica_rt_aux_chunk_append
    cmp     r0, #0
    beq.w   8f
    adds    r1, r0, #1
    beq.w   8f
    mov     r7, r0
    bl      silica_rt_aux_publish_chunk
    ldr     r3, [r7, #CH_TOP]
    sub     r3, r3, r4
    bic     r3, r3, #15                     // r3 = block (16-aligned under the top)
3:  // the transient part [sp, sp + len) goes to [block - len, block)
    mov     r0, r5
    sub     r1, r3, r8
    mov     r2, r8
    push    {r3}
    bl      rt_move_down
    pop     {r3}
    sub     r1, r3, r8
    str     r1, [r9, #VRG_VSP]
    str     r3, [r9, #VRG_FLOOR]
    str     r3, [r9, #VRG_ARG]
    ENTRY_RET
8:  bl      silica_rt_region_alloc_failed
9:  b.w     9b
    .size   silica_rt_dyn_alloc, . - silica_rt_dyn_alloc

// silica_rt_adopt: see the head of the file. [SP, p) is adopted: the transient part [p, FLOOR) (or the
// continuation form) moves below SP, which is then the bottom of the frame; the floor becomes SP.
    FUNC silica_rt_adopt
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_ARG]              // r4 = p
    ldr     r5, [r9, #VRG_VSP]              // r5 = s
    cmp     r4, r5
    beq.w   9f                              // nothing placed: SP stays at p
    ldr     r6, [r9, #VRG_FLOOR]            // r6 = floor
    ldr     r7, [r9, #VRG_ACHUNK]           // r7 = the chunk s is in
    // the transient part is above p, in p's chunk: find it (p's chunk is at or below s's in the chain)
    mov     r8, r7
1:  ldr     r0, [r8, #CH_LIMIT]
    ldr     r1, [r8, #CH_TOP]
    cmp     r4, r0
    blo.w   2f
    cmp     r1, r4
    bhs.w   3f
2:  ldr     r8, [r8, #CH_PREV]
    cmp     r8, #0
    bne.w   1b
    b.w     8f                              // p in no chunk of the chain: an invariant violation
3:  // Already adopted (a runtime routine built its result in THIS frame through silica_rt_frame_alloc,
    // which lowered the floor): the floor is below p, in p's chunk under p or in a chunk after p's.
    // SP and the floor are consistent already; nothing to do.
    ldr     r0, [r8, #CH_LIMIT]
    ldr     r1, [r8, #CH_TOP]
    cmp     r6, r0
    blo.w   31f
    cmp     r1, r6
    blo.w   31f
    cmp     r6, r4
    blo.w   9f                              // the floor in p's chunk, below p
    b.w     32f
31: mov     r0, r8                          // the floor in a chunk after p's?
33: ldr     r0, [r0, #CH_NEXT]
    cmp     r0, #0
    beq.w   32f
    ldr     r1, [r0, #CH_LIMIT]
    cmp     r6, r1
    blo.w   33b
    ldr     r1, [r0, #CH_TOP]
    cmp     r1, r6
    blo.w   33b
    b.w     9f
32: mov     r0, r4
    mov     r1, r6
    mov     r2, r8
    bl      rt_transient_len
    mov     r3, r0                          // r3 = len
    cmp     r3, #0
    beq.w   5f
    // room for it under s in s's chunk; else a fresh chunk holding only the transient part
    ldr     r0, [r7, #CH_LIMIT]
    sub     r1, r5, r3
    cmp     r1, r0
    blo.w   4f
    mov     r0, r4
    sub     r1, r5, r3
    mov     r2, r3
    push    {r3}
    bl      rt_move_down
    pop     {r3}
    sub     r1, r5, r3
    str     r1, [r9, #VRG_VSP]
    b.w     5f
4:  push    {r3}
    bl      silica_rt_current
    pop     {r3}
    ldrb    r1, [r0, #ACB_KIND]
    cmp     r1, #0
    bne.w   8f
    mov     r1, r7
    mov     r2, r3
    push    {r3}
    mov     r3, r5                          // the continuation of the floor s: a restore to s pops it
    bl      silica_rt_aux_chunk_append
    pop     {r3}
    cmp     r0, #0
    beq.w   8f
    adds    r1, r0, #1
    beq.w   8f
    mov     r7, r0
    push    {r3}
    bl      silica_rt_aux_publish_chunk
    pop     {r3}
    ldr     r1, [r7, #CH_TOP]
    sub     r1, r1, r3
    mov     r0, r4
    mov     r2, r3
    push    {r3}
    bl      rt_move_down
    pop     {r3}
    ldr     r1, [r7, #CH_TOP]
    sub     r1, r1, r3
    str     r1, [r9, #VRG_VSP]
5:  str     r5, [r9, #VRG_FLOOR]
9:  ENTRY_RET
8:  bl      silica_rt_region_alloc_failed
    b.w     8b
    .size   silica_rt_adopt, . - silica_rt_adopt

// silica_rt_ev_frame: see the head of the file. Frame: ENTRY_SAVE (44 bytes: the caller's r0-r8, r12,
// lr; X0 = [sp + 24], [sp + 28] once the locals are below) + 24 bytes of locals: [0] total, [4] len,
// [8] dest chunk, [12] final low, [16] scratch low (in place), [20] the low end of the callee's bytes
// in C0. r4 = p, r5 = s, r6 = the floor (then
// the new floor), r7 = C0, r8 = the ACB. The value's new part is measured and copied by rt_state.S
// (silica_rt_frame_measure / silica_rt_frame_copy, the recursive copier: about 80 bytes of machine
// stack per descriptor level, at most 13 levels, inside the depth reserve every machine chunk keeps).
// silica_rt_ev_frame_soft is the same routine for silica_rt_loop_reclaim (below): where the hard form
// ends the actor or aborts for lack of room (no scratch room in main's one chunk, 62:; the heap has no
// fresh chunk, 60:) it changes nothing and answers "not done": [TP + 0] = 0, X0 as it came. The mode
// (1 soft, 0 hard) waits in local [8], which the hard path writes only once a destination chunk exists.
// Both entries share one section, so the branch between them is resolved by the assembler.
    FUNC silica_rt_ev_frame_soft
    ENTRY_SAVE
    sub     sp, #24
    movw    r0, #1
    b.w     0f
    .size   silica_rt_ev_frame_soft, . - silica_rt_ev_frame_soft
    .global silica_rt_ev_frame
    .thumb_func
    .type   silica_rt_ev_frame, %function
silica_rt_ev_frame:
    ENTRY_SAVE
    sub     sp, #24
    movw    r0, #0
0:  str     r0, [sp, #8]                    // the mode
    ldr     r4, [r9, #0]                    // X3 = p, the pre-call SP
    ldr     r5, [r9, #VRG_VSP]              // s
    ldr     r6, [r9, #VRG_FLOOR]
    bl      silica_rt_current
    mov     r8, r0
    // C0: the chunk p lies in, at or below the current one
    ldr     r7, [r9, #VRG_ACHUNK]
1:  ldr     r0, [r7, #CH_LIMIT]
    ldr     r1, [r7, #CH_TOP]
    cmp     r4, r0
    blo.w   2f
    cmp     r1, r4
    bhs.w   3f
2:  ldr     r7, [r7, #CH_PREV]
    cmp     r7, #0
    bne.w   1b
    b.w     8f                              // p in no chunk of the chain: an invariant violation
3:  // [20] the low end of what the callee leaves in C0 below p: its SP while it is still in C0, else
    // C0's limit (it went on into further chunks). The chunk path clears [that, p) when SP leaves C0.
    ldr     r0, [r9, #VRG_ACHUNK]
    mov     r1, r5
    cmp     r0, r7
    beq.w   30f
    ldr     r1, [r7, #CH_LIMIT]
30: str     r1, [sp, #20]
    // measure the new part of the value (frame rule: a node is new when it lies in [C0 limit, p) or in
    // a chunk above C0)
    ldr     r0, [sp, #24]                   // value lo
    ldr     r1, [sp, #32]                   // KIND
    ldr     r2, [sp, #40]                   // AUX
    mov     r3, r4                          // p
    push    {r7}                            // C0, the fifth argument
    bl      silica_rt_frame_measure
    add     sp, #4
    adds    r1, r0, #1
    bne.w   31f
    // -1: the write log names an older cell the descriptors cannot follow ("The write log"), so the
    // callee's frames are kept whole instead, as an adopting site keeps them (the entries stay where
    // they are); the soft form answers "not done"
    ldr     r0, [sp, #8]
    cmp     r0, #1
    beq.w   81f
    str     r4, [r9, #VRG_ARG]
    bl      silica_rt_adopt
    b.w     9f
31: str     r0, [sp, #0]                    // total (a multiple of 16), 0: nothing new
    cmp     r0, #0
    bne.w   4f
    bl      silica_rt_wl_skip_new           // the log's entries in the callee's frames die with them
    // nothing new: the callee's frames are dead. They are cleared as a frame is at its release
    // (memory is cleared when it is released: silica_rt_frame_clear, VRG_ARG = p, every byte of the
    // auxiliary stack between SP and p, across chunks; main as an actor; r4-r8 are kept), then SP goes
    // back to p
    str     r4, [r9, #VRG_ARG]
    bl      silica_rt_frame_clear
    str     r4, [r9, #VRG_VSP]
    bl      silica_rt_aux_release
    b.w     9f
4:  mov     r0, r4
    mov     r1, r6
    mov     r2, r7
    bl      rt_transient_len
    str     r0, [sp, #4]                    // len
    ldrb    r0, [r8, #ACB_KIND]
    cmp     r0, #0
    bne.w   6f                              // main: no chunk to append, the copy is made in place
    // An actor whose callee never left p's chunk (the current chunk is C0, so the new nodes all lie in
    // [s, p)): the copy is made in place too, as main's (6:), while the chunk has the room. A fresh
    // chunk for every evacuation cost a whole chunk (up to ACHUNK_CAP) for a result of a few bytes, and a
    // self tail call that passes such a result on (build(n - 1, cons(n, acc))) keeps every one of them
    // until the function returns: one chunk an iteration.
    // Only in main's own situation: the frame's floor lies in that chunk too (the transient part is
    // [p, floor)); a frame that continues from an older chunk (a grown chunk and its mirror) takes
    // the fresh chunk as before.
    ldr     r0, [r9, #VRG_ACHUNK]
    cmp     r0, r7
    bne.w   60f
    ldr     r0, [r7, #CH_LIMIT]
    cmp     r6, r0
    blo.w   60f
    ldr     r0, [r7, #CH_TOP]
    cmp     r0, r6
    bhs.w   6f
60: // the destination: a fresh chunk after the current (deepest) one, so no source chunk is reused;
    // a restore to p or above pops it (also reached from 6: when p's chunk has no room for the copy;
    // r4, r6-r8 and the locals [0], [4] are as they were, r5 is not read again)
    mov     r0, r8
    ldr     r1, [r9, #VRG_ACHUNK]
    ldr     r2, [sp, #0]
    ldr     r3, [sp, #4]
    add     r2, r2, r3
    mov     r3, r4
    bl      silica_rt_aux_chunk_append
    cmp     r0, #0
    beq.w   81f                             // the heap has no chunk: "not done" in the soft form
    adds    r1, r0, #1
    beq.w   8f
    str     r0, [sp, #8]                    // dest chunk
    // copy the new nodes into [top - total, top) of the destination chunk
    ldr     r1, [r0, #CH_TOP]
    ldr     r2, [sp, #0]
    sub     r1, r1, r2                      // dest low
    push    {r1}
    ldr     r0, [sp, #28]                   // value lo (the locals and the pushed word below it)
    ldr     r1, [sp, #32]                   // value hi
    ldr     r2, [sp, #36]                   // KIND
    ldr     r3, [sp, #44]                   // AUX
    bl      silica_rt_frame_copy
    add     sp, #4
    str     r0, [sp, #24]                   // the root, answered in X0
    str     r1, [sp, #28]
    // unlink the callee's chunks: C0 -> dest, the chunks between go back
    ldr     r0, [sp, #8]
    ldr     r1, [r7, #CH_NEXT]
    cmp     r1, r0
    beq.w   5f
    ldr     r2, [r0, #CH_PREV]
    movw    r3, #0
    str     r3, [r2, #CH_NEXT]
    mov     r0, r1
    bl      silica_rt_chunks_free_from
    ldr     r0, [sp, #8]
5:  str     r0, [r7, #CH_NEXT]
    str     r7, [r0, #CH_PREV]
    ldr     r1, [r7, #CH_INDEX]
    add     r1, r1, #1
    str     r1, [r0, #CH_INDEX]
    bl      silica_rt_aux_publish_chunk
    // the transient part [p, p + len) under the copied nodes; SP and the floor follow
    ldr     r0, [sp, #8]
    ldr     r1, [r0, #CH_TOP]
    ldr     r2, [sp, #0]
    sub     r6, r1, r2                      // dest low: the new floor
    // SP leaves C0: what the callee left there below p is cleared (memory is cleared when it is
    // released; the callee's other chunks were cleared by the heap as they went back). The transient
    // part, moved at 7:, lies at [p, p + len).
    ldr     r0, [sp, #20]
    cmp     r0, r4
    bhs.w   7f
    sub     r1, r4, r0
    bl      silica_rt_zero_block
    b.w     7f
6:  // In place. Main: its auxiliary stack is one fixed chunk (C0; rt_start.S). An actor: the callee
    // stayed in p's chunk (above). The copy's final place is
    // directly under p, [p - total, p), which overlaps the callee's frames [s, p) the nodes are read
    // from. The copy pass therefore writes into SCRATCH, [scratch, scratch + total) below both s and
    // the final place (free: every deeper frame has returned), with every pointer already relocated by
    // (final - scratch) (silica_rt_frame_copy_delta), and the block then moves up as bytes. The
    // transient part follows under the final place as on the chunk path. No room in the chunk for the
    // scratch or for the transient part (62:): main has no chunk to append and aborts; an actor takes the
    // fresh chunk (60:). The chunk is then left with nothing of the callee under the new SP, in main as
    // in an actor: [scratch low, SP) is cleared (memory is cleared when it is released; on the chunk
    // path the clear at its end and the heap do it).
    ldr     r1, [sp, #0]                    // total
    sub     r0, r4, r1                      // final low (p and total are multiples of 16)
    str     r0, [sp, #12]
    cmp     r0, r5
    bhs.w   61f
    mov     r5, r0
61: sub     r2, r5, r1                      // scratch low, under min(s, final low)
    str     r2, [sp, #16]
    ldr     r3, [r7, #CH_LIMIT]
    cmp     r2, r3
    blo.w   62f                             // no room for the scratch
    ldr     r1, [sp, #4]
    sub     r1, r0, r1
    cmp     r1, r3
    blo.w   62f                             // no room for the transient part under the final place
    sub     r0, r0, r2                      // delta = final - scratch
    bl      silica_rt_frame_copy_delta
    ldr     r0, [sp, #16]
    push    {r0}
    ldr     r0, [sp, #28]
    ldr     r1, [sp, #32]
    ldr     r2, [sp, #36]
    ldr     r3, [sp, #44]
    bl      silica_rt_frame_copy
    add     sp, #4
    str     r0, [sp, #24]                   // the root, already at its final address
    str     r1, [sp, #28]
    movw    r0, #0
    bl      silica_rt_frame_copy_delta
    ldr     r0, [sp, #16]
    ldr     r1, [sp, #12]
    ldr     r2, [sp, #0]
    bl      rt_move_up                      // scratch -> [final low, p)
    ldr     r6, [sp, #12]                   // final low: the new floor
    ldr     r0, [sp, #16]                   // [scratch low, the new SP) is cleared; the
    ldr     r1, [sp, #4]                    // transient part is not in it (its bytes are at [p, p + len)
    sub     r1, r6, r1                      // and go to [SP, the new floor) below)
    cmp     r0, r1
    bhs.w   7f                              // (a transient part that reaches down past the scratch covers it)
    sub     r1, r1, r0
    bl      silica_rt_zero_block
7:  ldr     r2, [sp, #4]                    // len
    mov     r0, r4
    sub     r1, r6, r2
    bl      rt_move_down                    // the transient part [p, p + len) -> under the new floor
    ldr     r2, [sp, #4]
    sub     r1, r6, r2
    str     r1, [r9, #VRG_VSP]
    str     r6, [r9, #VRG_FLOOR]
9:  add     sp, #24
    ENTRY_RET
62: ldrb    r0, [r8, #ACB_KIND]             // p's chunk has no room for the copy in place
    cmp     r0, #0
    beq.w   60b                             // an actor: the fresh chunk
81: ldr     r0, [sp, #8]                    // the mode (no destination chunk was stored on this path)
    cmp     r0, #1
    bne.w   8f
    movw    r0, #0                          // soft: nothing was changed; [TP + 0] = 0 says "not done"
    str     r0, [r9, #0]
    b.w     9b
8:  bl      silica_rt_region_alloc_failed
    b.w     8b
    .size   silica_rt_ev_frame, . - silica_rt_ev_frame

// ---- the reclaim of a self-tail-call loop (strings, lists and other described parameters) ------------
// A loop whose parameters can hold pointers keeps its dynamic part across the jump, so everything a turn
// allocates stayed until the function returned (trials/tail_loop_string_param_reclaim_addition: 100 turns
// of three strings overflowed main's 2 KiB auxiliary chunk). At the self tail call the emitted code pushes
// a ROOT BLOCK on the auxiliary stack (arm_frame loop_reclaim_open_asm) and calls silica_rt_loop_reclaim:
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
// parameters from it and puts SP back to the floor. Every register but r10, r11, lr is kept, and so are
// the register block's X3-X8 (X3 is saved around the evacuation, which takes p there).

// rt_loop_used(r0 = floor, r1 = p) -> r0 = the bytes of the dynamic part between the floor and p: p - floor
// when both lie in one chunk; otherwise the floor's chunk from the floor to its top plus every whole chunk
// between it and p's chunk (what p's chunk still holds under p is not counted: at most that chunk). The
// floor's chunk is the current one, or one below it when the root block's push continued in a chunk of
// its own. Clobbers r2, r3, r12.
    LFUNC rt_loop_used
    ldr     r2, [r9, #VRG_ACHUNK]
1:  ldr     r3, [r2, #CH_LIMIT]
    ldr     r12, [r2, #CH_TOP]
    cmp     r0, r3
    blo.w   2f
    cmp     r12, r0
    bhs.w   3f
2:  ldr     r2, [r2, #CH_PREV]
    cmp     r2, #0
    bne.w   1b
    movw    r0, #0                          // the floor in no chunk: nothing to count
    bx      lr
3:  cmp     r1, r3
    blo.w   4f
    cmp     r12, r1
    blo.w   4f
    sub     r0, r1, r0                      // p in the floor's chunk
    bx      lr
4:  sub     r0, r12, r0
5:  ldr     r2, [r2, #CH_PREV]
    cmp     r2, #0
    beq.w   9f
    ldr     r3, [r2, #CH_LIMIT]
    ldr     r12, [r2, #CH_TOP]
    cmp     r1, r3
    blo.w   6f
    cmp     r12, r1
    bhs.w   9f                              // p's chunk
6:  ldr     r3, [r2, #CH_SIZE]
    add     r0, r0, r3
    b.w     5b
9:  bx      lr
    .size   rt_loop_used, . - rt_loop_used

    FUNC silica_rt_loop_reclaim
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_VSP]              // H
    ldr     r5, [r4, #0]                    // p
    ldr     r6, [r9, #VRG_FLOOR]            // F
    ldr     r7, [r4, #4]                    // the limit word's address
    mov     r0, r6
    mov     r1, r5
    bl      rt_loop_used
    mov     r8, r0                          // D
    ldr     r1, [r7]
    cmp     r1, #LOOP_RECLAIM_MIN
    it      lo
    movlo   r1, #LOOP_RECLAIM_MIN
    cmp     r0, r1
    bhi.w   2f
1:  ldr     r0, [r9, #VRG_VSP]              // nothing done: the tuple as it was pushed
    add     r0, r0, #16
    str     r0, [r9, #VRG_ARG]
    ENTRY_RET
2:  ldr     r0, [r9, #0]                    // X3 may hold a parameter: kept around the evacuation
    ldr     r1, [r9, #4]
    push    {r0, r1}
    push    {r5}                            // p (r4:r5 carry AUX into the evacuation)
    str     r5, [r9, #VRG_FLOOR]            // the loop as the callee: its floor is p, no transient part
    str     r5, [r9, #0]                    // X3 = p
    movw    r0, #0
    str     r0, [r9, #4]
    ldr     r12, [r4, #8]                   // the root-word descriptor
    add     r0, r4, #16                     // X0 = the tuple
    movw    r1, #0
    ldr     r2, [r12, #16]                  // X1 = KIND
    ldr     r3, [r12, #20]
    ldr     r4, [r12, #24]                  // X2 = AUX
    ldr     r5, [r12, #28]
    bl      silica_rt_ev_frame_soft
    mov     r4, r0                          // the tuple's copy
    pop     {r5}                            // p
    ldr     r3, [r9, #0]                    // 0: not done
    pop     {r0, r1}
    str     r0, [r9, #0]
    str     r1, [r9, #4]
    cmp     r3, #0
    beq.w   3f
    ldr     r0, [r9, #VRG_FLOOR]
    mov     r1, r5
    bl      rt_loop_used
    lsl     r0, r0, #1
    str     r0, [r7]                        // the limit: twice the bytes kept
    str     r4, [r9, #VRG_ARG]
    ENTRY_RET
3:  str     r6, [r9, #VRG_FLOOR]            // not done: the floor as it was, and no attempt before
    lsl     r0, r8, #1                      // the dynamic part has doubled
    str     r0, [r7]
    b.w     1b
    .size   silica_rt_loop_reclaim, . - silica_rt_loop_reclaim

// silica_rt_frame_alloc(r0 = bytes) -> r0 = a zeroed block in the dynamic part of the running frame
// (the runtime's own allocations of a list, a string, a runtime-built record). Rounded to 16; through
// VRG_ARG and silica_rt_dyn_alloc. The emitted call site adopts the frame's dynamic part after the
// runtime call returns. The block comes back ZEROED: the dynamic part is reused transient memory.
    FUNC silica_rt_frame_alloc
    push    {r4, lr}
    cmp     r0, #RT_ALLOC_MAX
    bhi.w   8f                              // before the rounding can wrap
    add     r0, r0, #15
    bic     r0, r0, #15
    mov     r4, r0
    str     r0, [r9, #VRG_ARG]
    bl      silica_rt_dyn_alloc
    ldr     r0, [r9, #VRG_ARG]
    mov     r1, r4
    push    {r0}
    bl      silica_rt_zero_block
    pop     {r0}
    pop     {r4, pc}
8:  bl      silica_rt_region_alloc_failed
    b.w     8b
    .size   silica_rt_frame_alloc, . - silica_rt_frame_alloc

// silica_rt_frame_clear: memory is cleared when it is released. The epilogue of a function that is not
// main, returns a frame-free scalar and may hold nodes in its frame (emitter_core
// frame_clear_on_return_asm, the hosted emitters' rule) calls it just before its caller drops
// [SP, pre-call SP) (arm_frame postcall_sp_restore_asm, silica_rt_aux_release): VRG_ARG = e, the frame's
// SP at entry. Everything the frame owns on the auxiliary stack -- its dynamic part (silica_rt_dyn_alloc
// blocks, alloc_buf buffers, adopted callee frames) and its transient pushes -- lies between SP and e, in
// the current chunk and in the chunks appended since the frame was entered, each reached from the next
// through CH_PREV. The walk starts at the current chunk with lo = SP: when e lies in the chunk
// ([limit, top]) it clears [lo, e) and stops; otherwise it clears [lo, top) (a grown chunk's mirror
// included: it copies bytes of the chunk below) and continues in the chunk below at lo = CH_RET, the SP
// that chunk was entered from (silica_rt_aux_grow, silica_rt_aux_chunk_append). A lo outside its chunk
// stops the walk. Nothing below a chunk's limit (its header and band) is written; SP, the floor and the
// chunk chain are not changed. Every register but r10, r11, lr is kept (the result in r0:r1 among them).
// A frame the write log needs is left as it is (below).
    FUNC silica_rt_frame_clear
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_ARG]              // r4 = e
    // The write log ("The write log"): an entry in this frame means an older ref cell names a node of
    // it. The caller copies those nodes out right after the return and clears the rest itself
    // (silica_rt_ev_frame), so nothing is cleared here.
    ldr     r0, [r9, #VRG_WLOG]
    cmp     r0, #0
    beq.w   0f
    mov     r1, r4
    bl      silica_rt_frame_new
    cmp     r0, #0
    bne.w   9f
0:  ldr     r5, [r9, #VRG_VSP]              // r5 = lo
    ldr     r6, [r9, #VRG_ACHUNK]           // r6 = the chunk lo is in
1:  cmp     r6, #0
    beq.w   9f
    ldr     r7, [r6, #CH_LIMIT]
    ldr     r8, [r6, #CH_TOP]
    cmp     r5, r7
    blo.w   9f                              // lo outside this chunk: stop
    cmp     r8, r5
    blo.w   9f
    cmp     r4, r7
    blo.w   2f
    cmp     r8, r4
    blo.w   2f
    cmp     r5, r4                          // e in this chunk: [lo, e)
    bhs.w   9f
    mov     r0, r5
    sub     r1, r4, r5
    bl      silica_rt_zero_block
    b.w     9f
2:  cmp     r5, r8                          // the frame continues below: [lo, top) here
    bhs.w   3f
    mov     r0, r5
    sub     r1, r8, r5
    bl      silica_rt_zero_block
3:  ldr     r5, [r6, #CH_RET]
    ldr     r6, [r6, #CH_PREV]
    b.w     1b
9:  ENTRY_RET
    .size   silica_rt_frame_clear, . - silica_rt_frame_clear

// ---- The write log (write_ref of a value that may be younger than the cell) ------------------------------
// (compiler/design_documents/write_ref_write_log.md; the hosted emitters' L_wl_write, re-expressed for this
// runtime's two-pass copier.) An evacuation starts at a call's result, so a node of the callee's frames
// that only an OLDER ref cell names was never found: the cell kept the address of a dead frame. The log
// closes that. An entry is 16 bytes of the writing frame's dynamic part: [0] A, the address of the words
// written (the cell of a one-word ref, the payload of a tuple ref), [4] D, their descriptor (N at +0,
// N entries from +16; 0: one word the descriptors cannot follow, 1: such a payload), [8] the next
// entry, [12] 0. VRG_WLOG is the head (0: empty), kept per context (ACB_CTX_WLOG at a context switch,
// rt_actors.S) and emptied when a dispatch starts (silica_rt_run_behaviour) and ends
// (rt_state.S silica_rt_state_dispatch_end, which copies the whole live state when the log is not empty).
//
// The list is ordered newest frame first: a write puts its entry at the head, in the running frame, and
// an entry is only ever moved to the frame that called its own. So "this frame holds entries" is one
// test on the head (silica_rt_frame_new), and the entries of a callee's frames are a prefix of the list.
//   silica_rt_wl_write        r10 = A, r11 = D, VRG_ARG = e (the writing frame's entry SP, [X29, #0]); after
//                             the store. Nothing is logged when the cell lies in the writing frame (it
//                             dies with the value), or when a one-word cell now holds a word that is no
//                             pointer (below 65536). A value of an older frame is logged too: it may
//                             still be younger than the cell (a caller's node handed down), and the walk
//                             at that caller's return copies it. A cell that has an entry keeps one entry: in
//                             this frame already, nothing more; in an older frame, it is unlinked there
//                             (16 dead bytes of that frame) and a fresh entry goes to the head.
//   the walk                  silica_rt_ev_frame (rt_state.S "the write log in an evacuation"): the cells
//                             of the callee's entries are roots like the result; an entry whose cell is
//                             older than the calling frame moves into it with the copies. A site whose
//                             result is a scalar calls silica_rt_ev_frame_scalar when the log is not
//                             empty (shared/arm_frame.silica postcall_scalar_asm): with nothing to copy
//                             that is the plain SP restore. What the caller does not copy is cleared by
//                             the evacuation as it always was ([scratch, SP) in place, [the callee's low
//                             end, p) and the heap's clear of the freed chunks on the chunk path,
//                             silica_rt_frame_clear when nothing is new), which is why the callee's own
//                             clear may be skipped (silica_rt_frame_clear).
//   silica_rt_wl_frame_drop   VRG_ARG = e: every entry of the frame entered at e leaves the list. For a
//                             self-tail-call loop that drops its dynamic part and has no parameter that
//                             can carry a pointer (emitter_core tco_restart_stub): such a frame reaches
//                             no older cell, so its entries (left by a callee whose frame it adopted)
//                             name its own cells only.
//   silica_rt_wl_frame_quiet  VRG_ARG = e -> VRG_ARG = 1 and the frame's entries unlinked when none of
//                             them names a cell older than the frame; 0 and nothing changed otherwise.
//                             Before a call that drops the frame's dynamic part (arm_frame
//                             dyn_release_call_asm): 0 means an older cell names a node of it, and the
//                             site keeps it.
// Every entry keeps every register but r10, r11, lr.

// silica_rt_frame_new(r0 = ptr, r1 = e) -> r0 = 1 when ptr lies in the frame whose entry SP is e or in a
// deeper one: in [the limit of e's chunk, e) or in a chunk after e's (the frame rule of rt_state.S
// rt_is_old with p = e); 0 otherwise, and when e lies in no chunk at or below the current one. Leaf;
// clobbers r1-r3, r12.
    FUNC silica_rt_frame_new
    ldr     r2, [r9, #VRG_ACHUNK]
1:  cmp     r2, #0
    beq.w   8f
    ldr     r3, [r2, #CH_LIMIT]
    ldr     r12, [r2, #CH_TOP]
    cmp     r1, r3
    blo.w   2f
    cmp     r12, r1
    bhs.w   3f
2:  ldr     r2, [r2, #CH_PREV]
    b.w     1b
3:  cmp     r0, r3                          // e's chunk: [limit, e)
    blo.w   4f
    cmp     r0, r1
    blo.w   7f
4:  ldr     r2, [r2, #CH_NEXT]              // the chunks after it
    cmp     r2, #0
    beq.w   8f
    ldr     r3, [r2, #CH_LIMIT]
    ldr     r12, [r2, #CH_TOP]
    cmp     r0, r3
    blo.w   4b
    cmp     r0, r12
    bhs.w   4b
7:  movw    r0, #1
    bx      lr
8:  movw    r0, #0
    bx      lr
    .size   silica_rt_frame_new, . - silica_rt_frame_new

// silica_rt_ev_frame_scalar: r10 = the pre-call SP, r11 = the calling frame's entry SP, r0:r1 = a scalar
// result. The site of a call whose result is a scalar, when the write log is not empty: silica_rt_ev_frame
// with KIND 0, so only the log's cells are roots; X0 comes back as it went in. X1 (r2:r3) and X3 are
// written (dead after a call). No frame of its own: the evacuation returns to the site.
    FUNC silica_rt_ev_frame_scalar
    movw    r2, #0
    movw    r3, #0
    str     r10, [r9, #0]
    str     r11, [r9, #4]
    b.w     silica_rt_ev_frame
    .size   silica_rt_ev_frame_scalar, . - silica_rt_ev_frame_scalar

// silica_rt_wl_write: see "The write log". r4 = A, r5 = D, r6 = e, r7 = the link word that names the
// entry looked at, r8 = that entry.
    FUNC silica_rt_wl_write
    ENTRY_SAVE
    mov     r4, r10
    mov     r5, r11
    ldr     r6, [r9, #VRG_ARG]
    mov     r0, r4
    mov     r1, r6
    bl      silica_rt_frame_new
    cmp     r0, #0
    bne.w   9f                              // a cell of the writing frame
    cmp     r5, #1
    beq.w   2f                              // a payload the descriptors cannot follow: always logged
    cmp     r5, #0
    beq.w   1f
    ldr     r0, [r5, #0]
    cmp     r0, #1
    bne.w   2f                              // a payload of several words: always logged
1:  ldr     r0, [r4, #0]                    // one word: logged only when it can be a pointer
    cmp     r0, #65536
    blo.w   9f
2:  add     r7, r9, #VRG_WLOG
    ldr     r8, [r7]
3:  cmp     r8, #0
    beq.w   5f
    ldr     r0, [r8, #0]
    cmp     r0, r4
    beq.w   4f
    add     r7, r8, #8
    ldr     r8, [r7]
    b.w     3b
4:  cmp     r5, #65536                      // the cell has an entry; the weaker description stays
    it      lo
    strlo   r5, [r8, #4]
    ldr     r5, [r8, #4]
    mov     r0, r8
    mov     r1, r6
    bl      silica_rt_frame_new
    cmp     r0, #0
    bne.w   9f                              // in this frame already
    ldr     r0, [r8, #8]                    // in an older frame: unlinked there, entered here
    str     r0, [r7]
5:  movw    r0, #16
    str     r0, [r9, #VRG_ARG]
    bl      silica_rt_dyn_alloc
    ldr     r0, [r9, #VRG_ARG]
    str     r4, [r0, #0]
    str     r5, [r0, #4]
    ldr     r1, [r9, #VRG_WLOG]
    str     r1, [r0, #8]
    movw    r1, #0
    str     r1, [r0, #12]
    str     r0, [r9, #VRG_WLOG]
9:  ENTRY_RET
    .size   silica_rt_wl_write, . - silica_rt_wl_write

// silica_rt_wl_frame_drop: see "The write log". r4 = e, r5 = the head.
    FUNC silica_rt_wl_frame_drop
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_ARG]
1:  ldr     r5, [r9, #VRG_WLOG]
    cmp     r5, #0
    beq.w   9f
    mov     r0, r5
    mov     r1, r4
    bl      silica_rt_frame_new
    cmp     r0, #0
    beq.w   9f
    ldr     r0, [r5, #8]
    str     r0, [r9, #VRG_WLOG]
    b.w     1b
9:  ENTRY_RET
    .size   silica_rt_wl_frame_drop, . - silica_rt_wl_frame_drop

// silica_rt_wl_frame_quiet: see "The write log". r4 = e, r5 = the entry looked at.
    FUNC silica_rt_wl_frame_quiet
    ENTRY_SAVE
    ldr     r4, [r9, #VRG_ARG]
    ldr     r5, [r9, #VRG_WLOG]
1:  cmp     r5, #0
    beq.w   2f
    mov     r0, r5
    mov     r1, r4
    bl      silica_rt_frame_new
    cmp     r0, #0
    beq.w   2f                              // the first entry of an older frame
    ldr     r0, [r5, #0]
    mov     r1, r4
    bl      silica_rt_frame_new
    cmp     r0, #0
    beq.w   8f                              // an older cell names a node of this frame
    ldr     r5, [r5, #8]
    b.w     1b
2:  str     r5, [r9, #VRG_WLOG]
    movw    r0, #1
    str     r0, [r9, #VRG_ARG]
    ENTRY_RET
8:  movw    r0, #0
    str     r0, [r9, #VRG_ARG]
    ENTRY_RET
    .size   silica_rt_wl_frame_quiet, . - silica_rt_wl_frame_quiet

// silica_rt_machine_frame_clear: the machine part of the same rule, called from the epilogue of every
// emitted function whose frame is cleared (shared/arm_frame.silica machine_frame_clear_asm), after the
// floor restore has read the frame record and just before FRAME_LEAVE. r12 = SFRAME - 16; sp is the
// caller's, unchanged here (nothing is pushed), so the frame FRAME_ENTER made is [sp, sp + SFRAME). It
// clears [sp, sp + SFRAME - 4): 16 bytes a turn up to sp + SFRAME - 16 (SFRAME is a multiple of 16 and
// at least 32), then the three words under the saved lr, which stays for FRAME_LEAVE. One routine
// instead of the loop in every epilogue: the program's code shares the SRAM with the heap. Uses r10,
// r11, r12 only; the result in r0:r1 and every other register survive; lr is the return address (the
// caller's own lr is in its frame, and FRAME_LEAVE reloads it).
    FUNC silica_rt_machine_frame_clear
    mov     r11, sp
    add     r12, r12, r11
    movw    r10, #0
1:  strd    r10, r10, [r11], #8
    strd    r10, r10, [r11], #8
    cmp     r11, r12
    bne.w   1b
    str     r10, [r11], #4
    str     r10, [r11], #4
    str     r10, [r11], #4
    bx      lr
    .size   silica_rt_machine_frame_clear, . - silica_rt_machine_frame_clear

// silica_rt_in_aux_chain(r0 = ptr) -> r0 = 1 when ptr lies in a chunk of the running context's
// auxiliary chain, 0 otherwise. Leaf.
    FUNC silica_rt_in_aux_chain
    ldr     r1, [r9, #VRG_ACHUNK]
1:  cmp     r1, #0
    beq.w   9f
    ldr     r2, [r1, #CH_LIMIT]
    ldr     r3, [r1, #CH_TOP]
    cmp     r0, r2
    blo.w   2f
    cmp     r0, r3
    blo.w   8f
2:  ldr     r1, [r1, #CH_PREV]
    b.w     1b
8:  movw    r0, #1
    bx      lr
9:  movw    r0, #0
    bx      lr
    .size   silica_rt_in_aux_chain, . - silica_rt_in_aux_chain
