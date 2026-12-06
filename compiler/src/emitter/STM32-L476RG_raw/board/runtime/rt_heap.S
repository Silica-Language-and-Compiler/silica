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

// Heap for the bare-metal STM32L476RG runtime: two ARENAS, each a first-fit heap of its own.
//   arena 0, SRAM1 [_silica_heap_start, _silica_heap_end): every runtime block (ACBs, message nodes,
//            mailbox buffers, state chunks, copier tables, supervision blocks, child rows) and the
//            stack chunks that arena 1 cannot hold;
//   arena 1, SRAM2 [_silica_sram2_heap_start, _silica_sram2_heap_end): the part of SRAM2 the fault
//            stack and main's auxiliary stack leave (silica_stm32l476rg.ld), for actor STACK CHUNKS
//            only (machine and auxiliary; Lee 2026-11-09). A chunk is one block, so it lies wholly in
//            one region and its limits, top and band compare within it; the runtime never assumes an
//            order between two chunks of a chain (silica_rt_aux_release pops on any address outside
//            the current chunk, and every emitted restore is checked on both sides), so a chain may
//            mix the two regions freely.
// The chunk allocator (silica_rt_alloc_chunk_or_null) tries arena 1 first, so SRAM1 is kept for the
// blocks only it may hold, and falls back to arena 0 when SRAM2 has no block of the size.
//
// Every block carries a 16-byte header just below the address handed out: [-16] the block's total
// size in bytes (header included, a multiple of 16), [-12] a tag, HEAP_USED while the block is
// allocated and the next free block's header address (or 0) while it sits on its arena's free list.
// Blocks are 16-byte aligned, which every stack chunk and SP needs. Allocation is first fit over an
// address-sorted free list, splitting a block whose remainder can hold another header and 16 bytes,
// and falls back to bumping the top of the arena. Freeing finds the arena by address, puts the block
// back in address order and merges it with free neighbours; a block that ends at the top lowers the
// bump pointer instead. The payload is zeroed on every allocation, because the emitted code reads the
// high words of fresh slots as zero (SRAM2 is therefore never zeroed at boot), and it is cleared again
// when the block is released (silica_rt_free).
//
// Since chunk 15 emitted code never allocates here: a frame's values live in its dynamic part
// (rt_frame.S) and an actor's state in its state chain (rt_state.S). Exhaustion is a runtime abort
// ("[silica] abort: heap exhausted at 0x...", status 71) rather than a NULL the caller might not
// check. One core, cooperative: no lock; the tick handler allocates nothing.
//
//   silica_rt_heap_init()          both arenas empty (called once by rt_start)
//   silica_rt_alloc(r0 = size)     -> r0: arena 0, 16-byte aligned, zeroed; aborts when exhausted
//   silica_rt_alloc_or_null(r0)    the same, returning 0 instead of aborting
//   silica_rt_alloc_chunk_or_null(r0)  a stack chunk: arena 1, else arena 0; 0 when neither has room
//   silica_rt_free(r0 = ptr)       return a block to its arena, its payload cleared; 0, a pointer
//                                  outside both arenas and a block that is not allocated (a double
//                                  free) are ignored
//   silica_rt_zero_block(r0 = ptr, r1 = bytes)   zero a block (word granularity)
//   silica_rt_heap_summary()       print " heap: in use U free F sram2: in use U2 free F2" (the exit
//                                  diagnostic)
//   silica_rt_heap_in_use(X0)      emitted entry: bytes in use in both arenas, as int64 in X0

#include "rt_defs.h"

    .syntax unified
    .cpu cortex-m4
    .fpu fpv4-sp-d16
    .thumb

#define HEAP_USED 0x5A11CA1D
#define HDR 16

/* An arena. */
#define AR_START   0
#define AR_END     4
#define AR_NEXT    8        /* the bump pointer */
#define AR_FREE    12       /* the free list's head (a header address, 0 empty) */
#define AR_INUSE   16       /* bytes allocated, headers included */
#define AR_SIZE    20

    .section .bss.silica_rt_heap, "aw", %nobits
    .balign 4
silica_rt_arenas:
    .space  AR_SIZE * 2

    .section .text.silica_rt_heap, "ax", %progbits

    FUNC silica_rt_heap_init
    MOV32   r2, silica_rt_arenas
    MOV32   r0, _silica_heap_start
    MOV32   r1, _silica_heap_end
    str     r0, [r2, #AR_START]
    str     r1, [r2, #AR_END]
    str     r0, [r2, #AR_NEXT]
    MOV32   r0, _silica_sram2_heap_start
    MOV32   r1, _silica_sram2_heap_end
    str     r0, [r2, #AR_SIZE + AR_START]
    str     r1, [r2, #AR_SIZE + AR_END]
    str     r0, [r2, #AR_SIZE + AR_NEXT]
    movw    r0, #0
    str     r0, [r2, #AR_FREE]
    str     r0, [r2, #AR_INUSE]
    str     r0, [r2, #AR_SIZE + AR_FREE]
    str     r0, [r2, #AR_SIZE + AR_INUSE]
    bx      lr
    .size   silica_rt_heap_init, . - silica_rt_heap_init

// silica_rt_zero_block(r0 = ptr, r1 = bytes). Clobbers r1, r2, r3. 32 bytes a turn (eight
// stores) while that many remain, then a word at a time.
    FUNC silica_rt_zero_block
    movw    r2, #0
    mov     r3, r0
    subs    r1, r1, #32
    blo.w   2f
1:  str     r2, [r3]
    str     r2, [r3, #4]
    str     r2, [r3, #8]
    str     r2, [r3, #12]
    str     r2, [r3, #16]
    str     r2, [r3, #20]
    str     r2, [r3, #24]
    str     r2, [r3, #28]
    add     r3, r3, #32
    subs    r1, r1, #32
    bhs.w   1b
2:  adds    r1, r1, #32                     // the bytes left, 0..31
    beq.w   4f
3:  str     r2, [r3], #4
    subs    r1, r1, #4
    bhi.w   3b
4:  bx      lr
    .size   silica_rt_zero_block, . - silica_rt_zero_block

// rt_arena_alloc(r0 = payload bytes, r1 = arena) -> r0 = payload or 0.
    LFUNC rt_arena_alloc
    push    {r4-r8, lr}
    mov     r8, r1                          // r8 = arena
    cmp     r0, #RT_ALLOC_MAX
    bhi.w   9f                              // an overflow, not a size: the sums below must not wrap
    add     r4, r0, #(HDR + 15)
    bic     r4, r4, #15                     // r4 = block size, header included
    // first fit over the free list (r5 = prev header's tag slot or the head word, r6 = header)
    add     r5, r8, #AR_FREE
    ldr     r6, [r5]
1:  cmp     r6, #0
    beq.w   4f
    ldr     r7, [r6, #0]                    // its size
    cmp     r7, r4
    bhs.w   2f
    add     r5, r6, #4                      // the tag slot holds the next link
    ldr     r6, [r6, #4]
    b.w     1b
2:  // r6 serves: split when the remainder holds a header and a cell
    sub     r7, r7, r4
    cmp     r7, #(HDR + 16)
    blo.w   3f
    add     r0, r6, r4                      // the remainder becomes the free block in r6's place
    str     r7, [r0, #0]
    ldr     r1, [r6, #4]
    str     r1, [r0, #4]
    str     r0, [r5]
    str     r4, [r6, #0]
    b.w     5f
3:  ldr     r1, [r6, #4]                    // whole block: unlink
    str     r1, [r5]
    ldr     r4, [r6, #0]
    b.w     5f
4:  // bump
    ldr     r6, [r8, #AR_NEXT]
    ldr     r3, [r8, #AR_END]
    sub     r3, r3, r6                      // what the arena has left above the bump
    cmp     r4, r3
    bhi.w   9f
    add     r1, r6, r4
    str     r1, [r8, #AR_NEXT]
    str     r4, [r6, #0]
5:  MOV32   r1, HEAP_USED
    str     r1, [r6, #4]
    ldr     r1, [r8, #AR_INUSE]
    add     r1, r1, r4
    str     r1, [r8, #AR_INUSE]
    add     r0, r6, #HDR
    sub     r1, r4, #HDR
    push    {r0}
    bl      silica_rt_zero_block
    pop     {r0}
    pop     {r4-r8, pc}
9:  movw    r0, #0
    pop     {r4-r8, pc}
    .size   rt_arena_alloc, . - rt_arena_alloc

// silica_rt_alloc_or_null(r0 = payload bytes) -> r0 = payload or 0 (arena 0, SRAM1).
// An arena that has no block is asked again once the message nodes that sit on the node free list
// (rt_actors.S silica_rt_node_free) are back in it: rt_pools_to_heap below.
    FUNC silica_rt_alloc_or_null
    push    {r4, lr}
    mov     r4, r0
1:  mov     r0, r4
    MOV32   r1, silica_rt_arenas
    bl      rt_arena_alloc
    cmp     r0, #0
    bne.w   9f
    bl      rt_pools_to_heap
    cmp     r0, #0
    bne.w   1b
9:  pop     {r4, pc}
    .size   silica_rt_alloc_or_null, . - silica_rt_alloc_or_null

// rt_pools_to_heap() -> r0 = non-zero when anything went back. The node free list keeps the nodes of
// delivered and dropped messages for the next message, so that a send costs no heap search; what it
// holds is free memory that only a node can use. When an arena cannot serve a request the list is
// emptied into the heap (silica_rt_free merges neighbours), so memory an actor gave back as message
// nodes serves any block: without this, an actor that ended with thousands of messages queued left
// the heap as full as it was, and the blocks its own end needs (the :down of a monitor, its failure
// report) found no memory (allocation_failure_ends_actor_addition/cast_out_of_memory_ends_sender).
// One core, cooperative, and the tick handler touches neither list: no masking. AAPCS.
    LFUNC rt_pools_to_heap
    push    {r4, r5, r6, lr}
    MOV32   r1, silica_rt_node_free
    ldr     r4, [r1]
    movw    r0, #0
    str     r0, [r1]
    mov     r5, r4
1:  cmp     r4, #0
    beq.w   2f
    mov     r0, r4
    ldr     r4, [r4, #MSG_NEXT]
    bl      silica_rt_free
    b.w     1b
2:  mov     r0, r5
    pop     {r4, r5, r6, pc}
    .size   rt_pools_to_heap, . - rt_pools_to_heap

// silica_rt_alloc_chunk_or_null(r0 = payload bytes) -> r0 = payload or 0: arena 1 (SRAM2) first.
    FUNC silica_rt_alloc_chunk_or_null
    push    {r4, lr}
    mov     r4, r0
1:  mov     r0, r4
    MOV32   r1, silica_rt_arenas + AR_SIZE
    bl      rt_arena_alloc
    cmp     r0, #0
    bne.w   9f
    mov     r0, r4
    MOV32   r1, silica_rt_arenas
    bl      rt_arena_alloc
    cmp     r0, #0
    bne.w   9f
    bl      rt_pools_to_heap                // the pooled message nodes go back, then both again
    cmp     r0, #0
    bne.w   1b
9:  pop     {r4, pc}
    .size   silica_rt_alloc_chunk_or_null, . - silica_rt_alloc_chunk_or_null

    FUNC silica_rt_alloc
    push    {r4, lr}
    bl      silica_rt_alloc_or_null
    cmp     r0, #0
    beq.w   1f
    pop     {r4, pc}
1:  bl      silica_rt_abort_heap_exhausted
    .size   silica_rt_alloc, . - silica_rt_alloc

// silica_rt_alloc_actor(r0 = payload bytes) -> r0 = payload (zeroed), for a block the running actor asked
// for. No memory: silica_rt_alloc_failed, which does not return.
    FUNC silica_rt_alloc_actor
    push    {r4, lr}
    bl      silica_rt_alloc_or_null
    cmp     r0, #0
    beq.w   silica_rt_alloc_failed
    pop     {r4, pc}
    .size   silica_rt_alloc_actor, . - silica_rt_alloc_actor

// silica_rt_alloc_failed(): the heap has no block for the running context. An actor ends with
// (:explicit, :out_of_memory) (silica_rt_region_alloc_failed; what it holds goes back in its exit path,
// and a child it was spawning with it: rt_failure.S silica_rt_actor_exit_body); main and the scheduler
// have no actor to end: the program's abort, as silica_rt_alloc. Never returns.
    FUNC silica_rt_alloc_failed
    MOV32   r0, silica_rt_cores
    ldr     r0, [r0, #CORE_CURRENT]
    ldrb    r0, [r0, #ACB_KIND]
    cmp     r0, #KIND_ACTOR
    bne.w   silica_rt_abort_heap_exhausted
    bl      silica_rt_region_alloc_failed
    .size   silica_rt_alloc_failed, . - silica_rt_alloc_failed

// silica_rt_free(r0 = payload).
    FUNC silica_rt_free
    push    {r4-r8, lr}
    cmp     r0, #0
    beq.w   9f
    sub     r4, r0, #HDR                    // r4 = header
    // its arena: the one whose [start, bump) holds the header
    MOV32   r8, silica_rt_arenas
    ldr     r1, [r8, #AR_START]
    cmp     r4, r1
    blo.w   61f
    ldr     r1, [r8, #AR_NEXT]
    cmp     r4, r1
    blo.w   62f
61: add     r8, r8, #AR_SIZE
    ldr     r1, [r8, #AR_START]
    cmp     r4, r1
    blo.w   9f
    ldr     r1, [r8, #AR_NEXT]
    cmp     r4, r1
    bhs.w   9f
62: ldr     r1, [r4, #4]
    MOV32   r2, HEAP_USED
    cmp     r1, r2
    bne.w   9f                              // not an allocated block
    ldr     r5, [r4, #0]                    // r5 = size
    add     r0, r4, #HDR                    // the payload is cleared when the block is released
    sub     r1, r5, #HDR
    bl      silica_rt_zero_block
    ldr     r1, [r8, #AR_INUSE]
    sub     r1, r1, r5
    str     r1, [r8, #AR_INUSE]
    // the block at the top lowers the bump pointer, pulling down free blocks left at the new top
    add     r6, r8, #AR_NEXT
    ldr     r1, [r6]
    add     r2, r4, r5
    cmp     r2, r1
    bne.w   2f
1:  str     r4, [r6]                        // bump = this block's base
    // is the free block just below the new top the last on the list? find a free block ending at r4
    add     r7, r8, #AR_FREE
    ldr     r0, [r7]
    movw    r3, #0                          // r3 = previous link slot (0 = head)
11: cmp     r0, #0
    beq.w   9f
    ldr     r1, [r0, #0]
    add     r1, r0, r1
    cmp     r1, r4
    beq.w   12f
    add     r3, r0, #4
    ldr     r0, [r0, #4]
    b.w     11b
12: ldr     r1, [r0, #4]                    // unlink it and lower the bump again
    cmp     r3, #0
    ite     eq
    streq   r1, [r7]
    strne   r1, [r3]
    mov     r4, r0
    b.w     1b
2:  // insert in address order: r7 = link slot to write, r0 = the block after
    add     r7, r8, #AR_FREE
    ldr     r0, [r7]
21: cmp     r0, #0
    beq.w   3f
    cmp     r0, r4
    bhi.w   3f
    add     r7, r0, #4
    ldr     r0, [r0, #4]
    b.w     21b
3:  str     r0, [r4, #4]
    str     r4, [r7]
    // merge with the block after
    cmp     r0, #0
    beq.w   4f
    add     r1, r4, r5
    cmp     r1, r0
    bne.w   4f
    ldr     r1, [r0, #0]
    add     r5, r5, r1
    str     r5, [r4, #0]
    ldr     r1, [r0, #4]
    str     r1, [r4, #4]
4:  // merge with the block before (r7 is its tag slot when it is a free header)
    add     r1, r8, #AR_FREE
    cmp     r7, r1
    beq.w   9f
    sub     r6, r7, #4                      // the previous free header
    ldr     r1, [r6, #0]
    add     r1, r6, r1
    cmp     r1, r4
    bne.w   9f
    ldr     r1, [r6, #0]
    add     r1, r1, r5
    str     r1, [r6, #0]
    ldr     r1, [r4, #4]
    str     r1, [r6, #4]
9:  pop     {r4-r8, pc}
    .size   silica_rt_free, . - silica_rt_free

// silica_rt_heap_summary(): " heap: in use U free F sram2: in use U2 free F2" where a free count
// covers the arena's free list and its untouched top. Clobbers r0-r3.
    FUNC silica_rt_heap_summary
    push    {r4, r5, r6, lr}
    MOV32   r6, silica_rt_arenas
    MOV32   r0, silica_rt_heap_sum_pre
    bl      rt_arena_summary
    add     r6, r6, #AR_SIZE
    MOV32   r0, silica_rt_heap_sum_sram2
    bl      rt_arena_summary
    pop     {r4, r5, r6, pc}
    .size   silica_rt_heap_summary, . - silica_rt_heap_summary

// rt_arena_summary(r0 = the label, r6 = arena): "<label>U free F". Keeps r6.
    LFUNC rt_arena_summary
    push    {r4, lr}
    bl      silica_rt_puts
    ldr     r0, [r6, #AR_INUSE]
    bl      silica_rt_print_u32
    MOV32   r0, silica_rt_heap_sum_free
    bl      silica_rt_puts
    ldr     r0, [r6, #AR_END]
    ldr     r1, [r6, #AR_NEXT]
    sub     r4, r0, r1
    ldr     r1, [r6, #AR_FREE]
1:  cmp     r1, #0
    beq.w   2f
    ldr     r2, [r1, #0]
    add     r4, r4, r2
    ldr     r1, [r1, #4]
    b.w     1b
2:  mov     r0, r4
    bl      silica_rt_print_u32
    pop     {r4, pc}
    .size   rt_arena_summary, . - rt_arena_summary

// get_heap_in_use() -> X0 (emitted entry): both arenas.
    FUNC silica_rt_heap_in_use
    ENTRY_SAVE
    MOV32   r2, silica_rt_arenas
    ldr     r0, [r2, #AR_INUSE]
    ldr     r1, [r2, #AR_SIZE + AR_INUSE]
    add     r0, r0, r1
    movw    r1, #0
    ENTRY_RET_X0
    .size   silica_rt_heap_in_use, . - silica_rt_heap_in_use

    .section .rodata.silica_rt_heap, "a", %progbits
silica_rt_heap_sum_pre:
    .asciz  " heap: in use "
silica_rt_heap_sum_free:
    .asciz  " free "
silica_rt_heap_sum_sram2:
    .asciz  " sram2: in use "
