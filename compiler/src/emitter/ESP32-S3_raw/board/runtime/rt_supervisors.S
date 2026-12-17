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

// Supervisor runtime for the bare-metal ESP32-S3 (spec §15.4.8-§15.4.12): the child table and its
// operations, which the emitter's prims_actors.silica reaches as silica_rt_supervisor_* and
// silica_rt_child_table_*, and which the per-supervisor start trampoline (module_linkage.silica)
// reaches as silica_rt_supervisor_materialize_init_children. The reference for every behaviour is
// apple_silicon_mac/terms/prims/prims_actors_child_table_asm.silica; the ACB fields it uses are the
// ones rt_actors.S defines (supervisor, agent type, row on the actor; the child table head/len,
// strategy, restart caps, sync_failure_reported and the ingress queue in the supervision block,
// ACB_SB, which only a supervisor carries -- actor_memory_budget_plan.md item I. A query on an
// actor without one sees an empty table; the paths that make a supervisor, materialize and
// start_child, call silica_rt_sb_require).
//
// Child table: a singly linked list of 120-byte rows anchored at SB+48 (head) with the high-water
// row count at SB+52; a row whose child is 0 is a tombstone (:temporary / :transient children
// that were not restarted, terminated children). The rows go back to the heap when the supervisor
// ends (silica_rt_child_table_free); a context that walks them outside the scheduler lock brackets
// the walk with silica_rt_child_table_enter / _leave, and an end that comes while such a walk is
// in progress leaves the free to the last walker. Row layout, 8-byte slots as the reference's:
//   +0 child_ref  +8 id atom  +16 agent_type atom  +24 initial state  +32 behaviour  +40 restart atom
//   +48 shutdown  +56 exit_done  +64 flavor atom  +72 supervisor start trampoline  +80 next row
//   +88 the initial state's root descriptor (the spec's hidden word; 0 for a scalar or a type with
//       no descriptor): every spawn of the row hands it to silica_rt_state_install
//   +92 stopping: a stop_child of this row is in progress, so the child's exit notice must not
//       restart or tombstone the row (the stop's caller settles the row; see maybe_restart)
//   +96/+100 the child's spawner record, +104 the child's identity (spec §15.1.4; a reference is an
//       identity, so every child reference this file answers with is +104, never the ACB at +0)
//   +112 the row's spec buffer: the heap block of the row's own copy of a described initial state
//       (0: the initial state is a scalar, an atom, or has no descriptor, and +24 is as the spec
//       gave it). When it is not 0, +24 is the root of that copy (silica_rt_row_spec_buffer).
// A child spec record (as the emitter lays it out in a child-spec list cell or a start_child
// argument): shape word@0, id@8, agent_type@16, initial_state@24, behavior@32, restart@40,
// shutdown@48, flavor@56, state_policy@64, hidden start trampoline@72, the initial state's root
// descriptor@80 (terms/term_child_spec.silica; 88 bytes, the SPEC_* offsets below; the child-spec
// list keeps one such cell per chunk, the next chunk at SPEC_LIST_CHUNK).
//
// A described initial state is copied out of the spec into a block the row owns when the row is
// filled (materialize, start_child; silica_rt_row_spec_buffer, the hosted emitters'
// child_table_row_spec_buffer_asm): the spec is a value of the frame that built it (init's, or the
// start_child caller's), and the row outlives that frame. Every spawn of the row, the first and each
// restart, copies from the row's block into the new child's state chain (rt_state.S
// silica_rt_state_install, the descriptor at ROW_DESC), so a restarted child starts from the spec's
// init again and shares nothing with a dead predecessor. The block goes back when a tombstone row
// takes a new spec and when the table is freed. Two cores: a spawn of a row may be reading the row's
// block on one core while a start_child on the other gives the same (tombstone) row a new spec. So a
// spawn counts itself in SB_BUF_READERS around its read (silica_rt_row_buf_hold / _release), the
// row's root and block are replaced together under the scheduler lock, and a block replaced while the
// count is not 0 waits on SB_BUF_RETIRED until the count is 0 again (or the table is freed).
//
// Cooperative model: the reference kills a sibling by marking it and spinning on the row's exit_done
// flag while the child's own thread unwinds; here a parked child is ended synchronously in the
// caller's context (rt_actors.S silica_rt_end_actor runs the exit path and stamps exit_done), so
// the flag is set when end_actor returns. A child running on another core ends at its next
// dispatch boundary; the wait loops below cover that case.
//
// Restart frequency windows are measured in seconds from the 16 MHz system timer (SYSTIMER unit
// 0), started here on first use.

#define ACB_STATE        0
#define ACB_BEH          8
#define ACB_STATUS       16     // byte
#define ACB_KIND         19     // byte
#define ACB_ALIVE        21     // byte
#define ACB_STATE_OWNED  23     // byte
#define ACB_REASON_TAG   24     // byte
#define ACB_REASON_ATOM  26     // halfword
#define ACB_AGENT        28     // halfword
#define ACB_CONV         12     // rt_actors.S: the behaviour's calling convention (1 call-only, 2 cast-only)
#define ACB_SUP          72
#define ACB_ROW          76
#define ACB_SB           80     // the supervision block (rt_actors.S), 0 for a plain actor
#define SB_IN_HEAD       0
#define SB_IN_TAIL       4
#define SB_IN_DEPTH      8
#define SB_SYNC_REPORTED 16
#define SB_TRAMP         20
#define SB_TRAMP_RAN     24     // the start's state and the ACB's holders (rt_actors.S TR_*)
#define SB_STRATEGY      28
#define SB_ALLOWED       32
#define SB_TIMEFRAME     36
#define SB_RESTARTS      40
#define SB_WINDOW        44
#define SB_CT_HEAD       48
#define SB_CT_LEN        52
#define SB_CT_USERS      56
#define SB_CT_PENDING    60
#define SB_SINK          64     // the report sink's identity (8 B; spec §15.4.10.5), 0 none
#define SB_BUF_READERS   72     // spawns of a row under way that read a row's spec buffer (silica_rt_row_buf_hold)
#define SB_BUF_RETIRED   76     // spec buffers replaced while such a spawn was under way: 8-byte nodes (next, block)

#define ST_DEAD          4

#define TR_SPAWNER       2      // rt_actors.S: the spawner holds the ACB
#define TR_INIT_DEAD_BIT 8      // rt_actors.S: the actor ended inside its start trampoline

#define MSG_NEXT         0
#define MSG_KIND         4
#define MSG_PAYLOAD      8
#define MSG_INGRESS_KIND 32

#define ROW_CHILD        0
#define ROW_ID           8
#define ROW_AGENT        16
#define ROW_INIT         24
#define ROW_BEH          32
#define ROW_RESTART      40
#define ROW_SHUTDOWN     48
#define ROW_EXIT_DONE    56
#define ROW_FLAVOR       64
#define ROW_TRAMP        72
#define ROW_NEXT         80
#define ROW_DESC         88     // the initial state's root descriptor (0: a scalar, or not described)
#define ROW_STOPPING     92
#define ROW_SPOS         96     // the child's spawner record (position + 1, next child number): kept
#define ROW_SNEXT        100    //   across the child's restarts (spec §15.1.4, §15.4.12.1)
#define ROW_CID          104    // the current child's identity (8 B): what call_supervisor answers
#define ROW_BUF          112    // the row's spec buffer: the heap block of its copy of the initial state, 0 none
#define ROW_SIZE         120
#define ACB_ID           128    // rt_actors.S: the actor's identity

#define SPEC_SHAPE       0
#define SPEC_ID          8
#define SPEC_AGENT       16
#define SPEC_INIT        24
#define SPEC_BEH         32
#define SPEC_RESTART     40
#define SPEC_SHUTDOWN    48
#define SPEC_FLAVOR      56
#define SPEC_STATE_POLICY 64    // chunk 15 (terms/term_child_spec.silica): the hosted layout
#define SPEC_TRAMP       72
#define SPEC_DESC        80     // the initial state's root-word descriptor (0: as it is)
#define SPEC_LIST_CHUNK  88

// Reserved shape numbers of the records this runtime builds (emitter record_shape.silica,
// atom_table.silica seed_actor_runtime_atoms): the word every record starts with.
#define SHAPE_CHILD_INFO 65536

#define ATOM_NORMAL      3
#define ATOM_LANGUAGE_ERROR 4
#define ATOM_MEMORY_FAULT 5
#define ATOM_EXPLICIT    6
#define ATOM_UNKNOWN     7
#define ATOM_PERMANENT   9
#define ATOM_TRANSIENT   10
#define ATOM_ONE_FOR_ALL 13
#define ATOM_REST_FOR_ONE 14
#define ATOM_DANGEROUS   22

#define SYSTIMER_CONF_REG          0x60023000
#define SYSTIMER_UNIT0_OP_REG      0x60023004
#define SYSTIMER_UNIT0_VALUE_HI_REG 0x60023040
#define SYSTIMER_UNIT0_VALUE_LO_REG 0x60023044
#define SYSTIMER_CLK_EN            0x80000000
#define SYSTIMER_UNIT0_WORK_EN     0x40000000
#define SYSTIMER_UNIT0_UPDATE      0x40000000
#define SYSTIMER_UNIT0_VALUE_VALID 0x20000000
#define SYSTIMER_TICKS_PER_SECOND  16000000

.macro SCHED_LOCK ra, rb
    movi    \ra, silica_rt_sched_lock
.Lsched_lock_spin\@:
    movi    \rb, 0
    wsr     \rb, scompare1
    movi    \rb, 1
    s32c1i  \rb, \ra, 0
    bnez    \rb, .Lsched_lock_spin\@
.endm

.macro SCHED_UNLOCK ra, rb
    memw
    movi    \ra, silica_rt_sched_lock
    movi    \rb, 0
    s32i    \rb, \ra, 0
    memw
.endm

    .section .rodata.silica_rt_supervisors, "a"
silica_rt_duplicate_child_id_msg:
    .asciz  "duplicate_child_id\n"

    .section .text.silica_rt_supervisors, "ax"
    .literal_position

// ---------------------------------------------------------------------------------------------
// Time: seconds since the system timer was started (first call).

    .align  4
    .global silica_rt_now_seconds
    .type   silica_rt_now_seconds, @function
silica_rt_now_seconds:
    entry   a1, 32
#ifndef SILICA_GUEST    // a guest of ESP-IDF finds the unit running, and the register is ESP-IDF's to update
    movi    a3, SYSTIMER_CONF_REG
    l32i    a4, a3, 0
    movi    a5, SYSTIMER_CLK_EN | SYSTIMER_UNIT0_WORK_EN
    or      a4, a4, a5
    s32i    a4, a3, 0
#endif
    movi    a3, SYSTIMER_UNIT0_OP_REG
    movi    a4, SYSTIMER_UNIT0_UPDATE
    s32i    a4, a3, 0
    movi    a5, SYSTIMER_UNIT0_VALUE_VALID
1:  l32i    a4, a3, 0
    and     a4, a4, a5
    beqz    a4, 1b
    movi    a3, SYSTIMER_UNIT0_VALUE_LO_REG
    l32i    a10, a3, 0
    movi    a3, SYSTIMER_UNIT0_VALUE_HI_REG
    l32i    a11, a3, 0
    movi    a12, SYSTIMER_TICKS_PER_SECOND
    movi    a13, 0
    call8   __udivdi3
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_now_seconds, . - silica_rt_now_seconds

// silica_rt_now_ticks() -> the system timer's low word (16 MHz; wraps every 268 s, so differences
// are taken modulo 2^32), started on first use as above. rt_actors.S :release_when_idle.
    .align  4
    .global silica_rt_now_ticks
    .type   silica_rt_now_ticks, @function
silica_rt_now_ticks:
    entry   a1, 32
#ifndef SILICA_GUEST    // a guest of ESP-IDF finds the unit running, and the register is ESP-IDF's to update
    movi    a3, SYSTIMER_CONF_REG
    l32i    a4, a3, 0
    movi    a5, SYSTIMER_CLK_EN | SYSTIMER_UNIT0_WORK_EN
    or      a4, a4, a5
    s32i    a4, a3, 0
#endif
    movi    a3, SYSTIMER_UNIT0_OP_REG
    movi    a4, SYSTIMER_UNIT0_UPDATE
    s32i    a4, a3, 0
    movi    a5, SYSTIMER_UNIT0_VALUE_VALID
1:  l32i    a4, a3, 0
    and     a4, a4, a5
    beqz    a4, 1b
    movi    a3, SYSTIMER_UNIT0_VALUE_LO_REG
    l32i    a2, a3, 0
    movi    a3, 0
    retw
    .size   silica_rt_now_ticks, . - silica_rt_now_ticks

// ---------------------------------------------------------------------------------------------
// Rows

// silica_rt_child_table_enter(sup) / silica_rt_child_table_leave(sup): bracket every walk of a
// supervisor's rows that runs outside the scheduler lock and may not be in the supervisor's own
// context, or may park while it holds row pointers (the call_supervisor prims, the restart logic a
// drain runs on a caller's behalf, a start trampoline parked while a child supervisor's init runs).
// ACB_CT_USERS counts them. A supervisor that ends while the count is not 0 leaves its rows and its
// ACB to the last of them (ACB_CT_PENDING: 1 the rows, 2 the ACB), so a restart in progress never
// writes into freed rows and a recycled ACB is never reused under a walker. sup 0 is a no-op.
    .align  4
    .global silica_rt_child_table_enter
    .type   silica_rt_child_table_enter, @function
silica_rt_child_table_enter:
    entry   a1, 32
    beqz    a2, 7f                      // (SCHED_LOCK defines a local 9: of its own)
    l32i    a4, a2, ACB_SB
    beqz    a4, 7f                      // no supervision block: no rows to hold
    SCHED_LOCK a8, a9
    l32i    a3, a4, SB_CT_USERS
    addi    a3, a3, 1
    s32i    a3, a4, SB_CT_USERS
    SCHED_UNLOCK a8, a9
7:  retw
    .size   silica_rt_child_table_enter, . - silica_rt_child_table_enter

    .align  4
    .global silica_rt_child_table_leave
    .type   silica_rt_child_table_leave, @function
silica_rt_child_table_leave:
    entry   a1, 32
    beqz    a2, 7f                      // (SCHED_LOCK defines a local 9: of its own)
    l32i    a5, a2, ACB_SB
    beqz    a5, 7f
    SCHED_LOCK a8, a9
    l32i    a3, a5, SB_CT_USERS
    beqz    a3, 8f                      // never entered (a stale reference): nothing to leave
    addi    a3, a3, -1
    s32i    a3, a5, SB_CT_USERS
    bnez    a3, 8f
    l32i    a4, a5, SB_CT_PENDING
    beqz    a4, 8f
    movi    a3, 0
    s32i    a3, a5, SB_CT_PENDING
    SCHED_UNLOCK a8, a9
    bbci    a4, 0, 1f
    mov     a10, a2
    call8   silica_rt_child_table_free  // no user is left: this time it frees
1:  bbci    a4, 1, 9f
    mov     a10, a2
    call8   silica_rt_free_acb
    j       9f
8:  SCHED_UNLOCK a8, a9
9:  retw
7:  retw
    .size   silica_rt_child_table_leave, . - silica_rt_child_table_leave

// silica_rt_child_table_free(acb): run when the supervisor ends (rt_actors.S silica_rt_actor_exit).
// Under the scheduler lock the chain is detached, the anchors are cleared and every live child
// still pointing at its row (ACB_ROW, where its own end stamps exit_done) is cut loose; then each
// row goes back to the heap, as silica_rt_region_destroy returns a region's chain. While a walker
// holds the rows (ACB_CT_USERS) the free is left to the last one to leave. sync_failure_reported
// outlives the table.
    .align  4
    .global silica_rt_child_table_free
    .type   silica_rt_child_table_free, @function
silica_rt_child_table_free:
    entry   a1, 32
    l32i    a2, a2, ACB_SB              // a plain actor has no table (7f: a 9f here would land
    beqz    a2, 7f                      // in SCHED_LOCK's own local 9:)
    SCHED_LOCK a8, a9
    l32i    a3, a2, SB_CT_USERS
    beqz    a3, 1f
    l32i    a3, a2, SB_CT_PENDING
    movi    a4, 1
    or      a3, a3, a4
    s32i    a3, a2, SB_CT_PENDING
    SCHED_UNLOCK a8, a9
    j       9f
1:  l32i    a5, a2, SB_CT_HEAD          // a5 = the detached chain
    movi    a3, 0
    s32i    a3, a2, SB_CT_HEAD
    s32i    a3, a2, SB_CT_LEN
    mov     a4, a5
2:  beqz    a4, 3f
    l32i    a6, a4, ROW_CHILD
    beqz    a6, 21f
    l32i    a7, a6, ACB_ROW
    bne     a7, a4, 21f
    s32i    a3, a6, ACB_ROW             // an orphaned child no longer stamps this row at its end
21: l32i    a4, a4, ROW_NEXT
    j       2b
3:  l32i    a7, a2, SB_BUF_RETIRED      // the spec buffers still waiting for a spawn go back too
    s32i    a3, a2, SB_BUF_RETIRED
    SCHED_UNLOCK a8, a9
31: beqz    a7, 4f
    l32i    a6, a7, 0
    l32i    a10, a7, 4
    call8   silica_rt_free
    mov     a10, a7
    call8   silica_rt_free
    mov     a7, a6
    j       31b
4:  beqz    a5, 9f
    l32i    a4, a5, ROW_NEXT
    l32i    a10, a5, ROW_BUF            // the row's spec buffer goes with the row (0 is ignored)
    call8   silica_rt_free
    mov     a10, a5
    call8   silica_rt_free
    mov     a5, a4
    j       4b
7:
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_child_table_free, . - silica_rt_child_table_free

// silica_rt_row_release_child(row): the row's child slot is given up (a tombstone, or a respawn
// about to take the row). Under the scheduler lock the old child's ACB_ROW is cleared if it still
// names this row, so an exit of that child still in progress on another core (its banner printing,
// say) no longer stamps exit_done into a row that may be reused or freed by then; the slot is 0.
    .align  4
silica_rt_row_release_child:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l32i    a3, a2, ROW_CHILD
    beqz    a3, 1f
    l32i    a4, a3, ACB_ROW
    bne     a4, a2, 1f
    movi    a4, 0
    s32i    a4, a3, ACB_ROW
1:  movi    a4, 0
    s32i    a4, a2, ROW_CHILD
    s32i    a4, a2, ROW_CHILD + 4
    s32i    a4, a2, ROW_STOPPING
    SCHED_UNLOCK a8, a9
    retw
    .size   silica_rt_row_release_child, . - silica_rt_row_release_child

// silica_rt_child_table_append_row(acb) -> the new (zeroed) row at the tail; len is not changed.
    .align  4
silica_rt_child_table_append_row:
    entry   a1, 32
    movi    a10, ROW_SIZE
    call8   silica_rt_alloc_actor       // no memory: the running actor (the supervisor) ends
    l32i    a5, a2, ACB_SB              // the caller made the block (silica_rt_sb_require)
    l32i    a3, a5, SB_CT_HEAD
    bnez    a3, 1f
    s32i    a10, a5, SB_CT_HEAD
    mov     a2, a10
    movi    a3, 0
    retw
1:  l32i    a4, a3, ROW_NEXT
    beqz    a4, 2f
    mov     a3, a4
    j       1b
2:  s32i    a10, a3, ROW_NEXT
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_child_table_append_row, . - silica_rt_child_table_append_row

// silica_rt_child_table_row_at(acb, index) -> row or 0
    .align  4
silica_rt_child_table_row_at:
    entry   a1, 32
    l32i    a4, a2, ACB_SB
    beqz    a4, 9f
    l32i    a4, a4, SB_CT_HEAD
1:  beqz    a4, 9f
    beqz    a3, 8f
    l32i    a4, a4, ROW_NEXT
    addi    a3, a3, -1
    j       1b
8:  mov     a2, a4
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_child_table_row_at, . - silica_rt_child_table_row_at

// silica_rt_supervisor_spawn_child_row(row, sup) -> child. spawn_linked(initial state, behaviour,
// agent type, row, trampoline); a :dangerous child is registered in the dangerous registry as well.
// Frame: [a1] the initial state handed to the child, [a1+4] 1 when it is the child's own copy.
    .align  4
    .global silica_rt_supervisor_spawn_child_row_by_flavor
    .type   silica_rt_supervisor_spawn_child_row_by_flavor, @function
silica_rt_supervisor_spawn_child_row_by_flavor:
    entry   a1, 48
    mov     a6, a2                      // a6 = row
    mov     a7, a3                      // a7 = supervisor
    mov     a10, a6
    call8   silica_rt_row_release_child // the row's previous child, if any, lets go of the row
    movi    a4, 0                       // exit_done is cleared before the child can run: one that
    s32i    a4, a6, ROW_EXIT_DONE       // ends in its start stamps it, and that stamp must stay
    mov     a10, a7                     // the row's spec buffer stays while this spawn copies from it
    call8   silica_rt_row_buf_hold
    l32i    a5, a6, ROW_INIT
    s32i    a5, a1, 0
    movi    a4, 0
    s32i    a4, a1, 4
2:  rur     a8, threadptr               // this core's register block (X3.. at 0)
    s32i    a6, a8, 0                   // X3 = row
    movi    a9, 0
    s32i    a9, a8, 4
    l32i    a9, a6, ROW_TRAMP
    s32i    a9, a8, 8                   // X4 = trampoline
    movi    a9, 0
    s32i    a9, a8, 12
    l32i    a9, a6, ROW_DESC
    s32i    a9, a8, 32                  // X7 = the init's descriptor: state_install copies it (chunk 15)
    movi    a9, 0
    s32i    a9, a8, 36
    s32i    a7, a8, 16                  // X5 = the supervisor whose stack reserve the child inherits
    s32i    a9, a8, 20
    l32i    a10, a1, 0
    movi    a11, 0
    l32i    a12, a6, ROW_BEH
    l32i    a13, a6, ROW_BEH + 4
    l32i    a14, a6, ROW_AGENT
    movi    a15, 0
    call8   silica_rt_actor_spawn_linked_acb
    s32i    a12, a6, ROW_CID            // the child's identity (§15.1.4; the callee's a4:a5)
    s32i    a13, a6, ROW_CID + 4
    mov     a5, a10                     // a5 = child, held for this spawner (TR_SPAWNER) when it
    mov     a10, a7                     // is a supervisor; the copy of the initial state is done
    call8   silica_rt_row_buf_release
    beqz    a5, 9f
    // a child that ended inside its start trampoline (its init failed): the row takes the
    // reference, since its exit notice is matched to the row by it, but nothing is written into
    // the ended actor, its id is not registered, and the init copy it never adopted goes back
    l32i    a4, a5, ACB_SB
    beqz    a4, 3f
    l32i    a4, a4, SB_TRAMP_RAN
    bbci    a4, TR_INIT_DEAD_BIT, 3f
    s32i    a5, a6, ROW_CHILD
    movi    a9, 0
    s32i    a9, a6, ROW_CHILD + 4
    j       8f
3:  s32i    a7, a5, ACB_SUP
    s32i    a5, a6, ROW_CHILD
    movi    a9, 0
    s32i    a9, a6, ROW_CHILD + 4
    l32i    a4, a6, ROW_FLAVOR
    movi    a9, ATOM_DANGEROUS
    bne     a4, a9, 1f
    l32i    a10, a6, ROW_CID            // X0 = the child's reference
    l32i    a11, a6, ROW_CID + 4
    l32i    a12, a6, ROW_ID
    movi    a13, 0
    call8   silica_rt_register_dangerous_actor_named
1:  l32i    a10, a6, ROW_CID
    l32i    a11, a6, ROW_CID + 4
    l32i    a12, a6, ROW_ID
    movi    a13, 0
    call8   silica_rt_register_actor_named
8:  mov     a10, a5                     // the row holds the child now: the spawner lets go
    movi    a11, TR_SPAWNER
    call8   silica_rt_tramp_release
9:  mov     a2, a5
    movi    a3, 0
    retw
    .size   silica_rt_supervisor_spawn_child_row_by_flavor, . - silica_rt_supervisor_spawn_child_row_by_flavor

// silica_rt_row_child_ref(row or 0) -> X0 = the reference to the row's child: its identity, or all
// ones (no actor's) for no row, a tombstone, or a row whose child is gone.
    .align  4
silica_rt_row_child_ref:
    entry   a1, 32
    beqz    a2, 61f
    l32i    a4, a2, ROW_CHILD
    beqz    a4, 61f
    l32i    a3, a2, ROW_CID + 4
    l32i    a2, a2, ROW_CID
    retw
61: movi    a2, -1
    movi    a3, -1
    retw
    .size   silica_rt_row_child_ref, . - silica_rt_row_child_ref

// silica_rt_sup_acb(X0 the supervisor's reference) -> its ACB. A supervisor that has ended (or never
// existed) raises actor_not_found (§16.1.1.1: call_supervisor is a call). Never returns 0.
    .align  4
silica_rt_sup_acb:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_ref_acb
    beqz    a10, 61f
    l8ui    a4, a10, ACB_ALIVE
    beqz    a4, 61f
    mov     a2, a10
    movi    a3, 0
    retw
61: call8   silica_rt_actor_not_found   // never returns
    j       61b
    .size   silica_rt_sup_acb, . - silica_rt_sup_acb

// silica_rt_fill_row_from_spec(row, spec): copy the visible fields and the hidden trampoline.
    .align  4
silica_rt_fill_row_from_spec:
    entry   a1, 32
    movi    a4, 0
    s32i    a4, a2, ROW_CHILD
    s32i    a4, a2, ROW_CHILD + 4
    l32i    a4, a3, SPEC_ID
    s32i    a4, a2, ROW_ID
    l32i    a4, a3, SPEC_AGENT
    s32i    a4, a2, ROW_AGENT
    l32i    a4, a3, SPEC_INIT
    s32i    a4, a2, ROW_INIT
    l32i    a4, a3, SPEC_INIT + 4
    s32i    a4, a2, ROW_INIT + 4
    l32i    a4, a3, SPEC_BEH
    s32i    a4, a2, ROW_BEH
    l32i    a4, a3, SPEC_BEH + 4
    s32i    a4, a2, ROW_BEH + 4
    l32i    a4, a3, SPEC_RESTART
    s32i    a4, a2, ROW_RESTART
    l32i    a4, a3, SPEC_SHUTDOWN
    s32i    a4, a2, ROW_SHUTDOWN
    l32i    a4, a3, SPEC_SHUTDOWN + 4
    s32i    a4, a2, ROW_SHUTDOWN + 4
    movi    a4, 0
    s32i    a4, a2, ROW_EXIT_DONE
    l32i    a4, a3, SPEC_FLAVOR
    s32i    a4, a2, ROW_FLAVOR
    l32i    a4, a3, SPEC_TRAMP
    s32i    a4, a2, ROW_TRAMP
    l32i    a4, a3, SPEC_DESC
    s32i    a4, a2, ROW_DESC
    movi    a4, 0
    s32i    a4, a2, ROW_STOPPING
    s32i    a4, a2, ROW_SPOS            // a new child for this row: a fresh spawner record
    s32i    a4, a2, ROW_SNEXT
    retw
    .size   silica_rt_fill_row_from_spec, . - silica_rt_fill_row_from_spec

// silica_rt_row_spec_buffer(row, sup): called after the row's words are stored and before its child is
// spawned. When the row's initial state is described (ROW_DESC not 0), it is copied out of the spec
// by silica_rt_message_buffer into a heap block the row owns (ROW_BUF) and ROW_INIT becomes the
// copy's root; a scalar or an atom stays as given with no block. No memory for the copy, or for the
// node below, ends the running actor with (:explicit, :out_of_memory), or aborts in main, as
// silica_rt_message_buffer does for a message.
// The block of an earlier spec (a tombstone row taking a new one) goes back. The copy is made first;
// then, under the scheduler lock, the row's root and block are replaced together, and the earlier
// block is freed after the unlock when no spawn is reading a spec buffer of this supervisor
// (SB_BUF_READERS 0), or put on SB_BUF_RETIRED for the last such spawn to free
// (silica_rt_row_buf_release). The 8-byte list node is taken before the lock (nothing that can end
// the actor runs under it), after the copy (when there is no memory for it the copy goes back
// first), and goes back when it was not needed.
// Frame: [0] the new block, [4] the root lo, [8] the root hi, [12] the node.
    .align  4
silica_rt_row_spec_buffer:
    entry   a1, 48
    movi    a8, 0
    s32i    a8, a1, 0
    l32i    a10, a2, ROW_INIT
    l32i    a11, a2, ROW_INIT + 4
    l32i    a12, a2, ROW_DESC
    beqz    a12, 1f
    movi    a13, 0
    call8   silica_rt_message_buffer    // a10:a11 = the root, a14 = the block (0: nothing was copied)
    s32i    a14, a1, 0
1:  s32i    a10, a1, 4
    s32i    a11, a1, 8
    movi    a10, 8
    call8   silica_rt_alloc_or_null     // the node (zeroed)
    bnez    a10, 11f
    l32i    a10, a1, 0                  // no memory for it: the copy goes back, then the allocation
    call8   silica_rt_free              // failure of the running context (it does not return)
12: call8   silica_rt_region_alloc_failed
    j       12b
11: s32i    a10, a1, 12
    l32i    a4, a3, ACB_SB              // (the caller made the block: silica_rt_sb_require)
    l32i    a5, a1, 0
    l32i    a6, a1, 4
    l32i    a7, a1, 8
    SCHED_LOCK a8, a9
    l32i    a10, a2, ROW_BUF            // a10 = the earlier block (0: none)
    s32i    a6, a2, ROW_INIT
    s32i    a7, a2, ROW_INIT + 4
    s32i    a5, a2, ROW_BUF
    l32i    a11, a1, 12                 // a11 = the node, to free unless it is used
    beqz    a10, 2f
    l32i    a5, a4, SB_BUF_READERS
    beqz    a5, 2f                      // nobody is reading: the earlier block goes back now
    l32i    a5, a4, SB_BUF_RETIRED      // a spawn may be reading it: the last reader frees it
    s32i    a5, a11, 0
    s32i    a10, a11, 4
    s32i    a11, a4, SB_BUF_RETIRED
    movi    a10, 0
    movi    a11, 0
2:  SCHED_UNLOCK a8, a9
    mov     a6, a11
    call8   silica_rt_free              // the earlier block (0 is ignored)
    mov     a10, a6
    call8   silica_rt_free              // the node, when it was not used
    retw
    .size   silica_rt_row_spec_buffer, . - silica_rt_row_spec_buffer

// silica_rt_row_buf_hold(sup) / silica_rt_row_buf_release(sup): a spawn of one of the supervisor's rows
// brackets its read of the row's initial state with these (silica_rt_supervisor_spawn_child_row_by_flavor:
// the root is read after the hold, and the copy into the child's state chain is done when
// silica_rt_actor_spawn_linked_acb returns). While SB_BUF_READERS is not 0 no spec buffer of the
// supervisor is freed (silica_rt_row_spec_buffer retires it instead); the release that takes the count
// to 0 frees what was retired. A spawn that never returns (the running actor ended in it) leaves the
// count raised: what is retired then goes back with the table (silica_rt_child_table_free).
    .align  4
silica_rt_row_buf_hold:
    entry   a1, 32
    l32i    a4, a2, ACB_SB
    beqz    a4, 7f
    SCHED_LOCK a8, a9
    l32i    a3, a4, SB_BUF_READERS
    addi    a3, a3, 1
    s32i    a3, a4, SB_BUF_READERS
    SCHED_UNLOCK a8, a9
7:  retw
    .size   silica_rt_row_buf_hold, . - silica_rt_row_buf_hold

    .align  4
silica_rt_row_buf_release:
    entry   a1, 32
    l32i    a4, a2, ACB_SB
    beqz    a4, 7f
    movi    a5, 0                       // a5 = the retired list to free (0: none)
    SCHED_LOCK a8, a9
    l32i    a3, a4, SB_BUF_READERS
    beqz    a3, 1f
    addi    a3, a3, -1
    s32i    a3, a4, SB_BUF_READERS
    bnez    a3, 1f
    l32i    a5, a4, SB_BUF_RETIRED
    s32i    a3, a4, SB_BUF_RETIRED
1:  SCHED_UNLOCK a8, a9
2:  beqz    a5, 7f
    l32i    a6, a5, 0
    l32i    a10, a5, 4
    call8   silica_rt_free
    mov     a10, a5
    call8   silica_rt_free
    mov     a5, a6
    j       2b
7:  retw
    .size   silica_rt_row_buf_release, . - silica_rt_row_buf_release

// ---------------------------------------------------------------------------------------------
// silica_rt_supervisor_materialize_init_children(X0 supervisor ACB, X1 init result tuple): called by
// the per-supervisor start trampoline on the supervisor's first schedule. The tuple holds the
// supervisor_flags record (a pointer in slot 0, or the three fields flat in slots 0-2 for older
// shapes) and the child-spec list handle (slot 1, or slot 3 in the flat shape).
    .align  4
    .global silica_rt_supervisor_materialize_init_children
    .type   silica_rt_supervisor_materialize_init_children, @function
silica_rt_supervisor_materialize_init_children:
    entry   a1, 64
    mov     a6, a2                      // a6 = supervisor
    movi    a8, 0
    s32i    a8, a1, 4                   // [4] the flags record, [8] the list handle: released at 9
    s32i    a8, a1, 8
    mov     a10, a6
    call8   silica_rt_sb_require
    s32i    a10, a1, 12                 // [12] the supervision block
    mov     a10, a6
    call8   silica_rt_child_table_enter
    beqz    a4, 9f
    l32i    a9, a1, 12
    l32i    a5, a4, 0
    movi    a8, 4096
    bltu    a5, a8, 1f
    // slot 0 is the flags record (shape word at 0, fields from 8)
    s32i    a5, a1, 4
    l32i    a8, a5, 8
    s32i    a8, a9, SB_STRATEGY
    l32i    a8, a5, 16
    s32i    a8, a9, SB_ALLOWED
    l32i    a8, a5, 24
    s32i    a8, a9, SB_TIMEFRAME
    l32i    a7, a4, 8                   // a7 = list handle
    j       2f
1:  s32i    a5, a9, SB_STRATEGY
    l32i    a8, a4, 8
    s32i    a8, a9, SB_ALLOWED
    l32i    a8, a4, 16
    s32i    a8, a9, SB_TIMEFRAME
    l32i    a7, a4, 24
2:  s32i    a7, a1, 8
    beqz    a7, 9f
    l32i    a2, a7, 0                   // a2 = remaining count
    l32i    a3, a7, 8                   // a3 = chunk
    l32i    a4, a7, 16                  // a4 = cursor (first chunk only)
3:  beqz    a2, 9f
    beqz    a3, 9f
    add     a5, a3, a4                  // a5 = the spec in this cell
    s32i    a5, a1, 0
    mov     a10, a6
    call8   silica_rt_child_table_append_row
    mov     a7, a10                     // a7 = row
    mov     a10, a7
    l32i    a11, a1, 0
    call8   silica_rt_fill_row_from_spec
    mov     a10, a7                     // the row keeps its own copy of a described initial state
    mov     a11, a6
    call8   silica_rt_row_spec_buffer
    // §20.3.1: a child whose id a live actor or supervisor already holds is not started, and init
    // fails with :language_error (the supervisor is the running actor while its trampoline runs).
    l32i    a10, a7, ROW_ID
    call8   silica_rt_registry_name_held
    beqz    a10, 4f
    mov     a10, a6
    call8   silica_rt_child_table_leave
    call8   silica_rt_registry_name_taken
4:  mov     a10, a7
    mov     a11, a6
    call8   silica_rt_supervisor_spawn_child_row_by_flavor
    l32i    a9, a1, 12
    l32i    a8, a9, SB_CT_LEN
    addi    a8, a8, 1
    s32i    a8, a9, SB_CT_LEN
    l32i    a3, a3, SPEC_LIST_CHUNK      // next chunk (one cell per chunk)
    movi    a4, 0
    addi    a2, a2, -1
    j       3b
9:  movi    a2, 0
    movi    a3, 0
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_materialize_init_children, . - silica_rt_supervisor_materialize_init_children

// The init result after materialize: the flags record, the child-spec list (its handle and chunks) and
// every spec's initial state are values of the start trampoline's frame, on the supervisor's auxiliary
// stack (chunk 15), and go with that frame when the trampoline returns; no routine releases them.
// Nothing of the result is named by the supervisor afterwards: the flags and each spec's words were
// copied into the supervision block and the rows above, and a described initial state into the row's
// own block (silica_rt_row_spec_buffer).

// silica_rt_supervisor_start_child_in(sup, spec) -> child: reuse the first tombstone row or append.
    .align  4
silica_rt_supervisor_start_child_in:
    entry   a1, 48
    mov     a6, a2                      // a6 = sup
    mov     a7, a3                      // a7 = spec
    mov     a10, a6
    call8   silica_rt_sb_require        // the running actor becomes a supervisor if it was not one
    s32i    a10, a1, 0                  // [0] the supervision block
    mov     a10, a6
    call8   silica_rt_child_table_enter
    l32i    a4, a1, 0
    l32i    a4, a4, SB_CT_HEAD
    movi    a5, 0                       // a5 = appended flag
1:  beqz    a4, 2f
    l32i    a8, a4, ROW_CHILD
    beqz    a8, 3f
    l32i    a4, a4, ROW_NEXT
    j       1b
2:  mov     a10, a6
    call8   silica_rt_child_table_append_row
    mov     a4, a10
    movi    a5, 1
3:  mov     a10, a4
    mov     a11, a7
    call8   silica_rt_fill_row_from_spec
    mov     a10, a4                     // the row keeps its own copy of a described initial state
    mov     a11, a6
    call8   silica_rt_row_spec_buffer
    // §20.3.1: an id a live actor or supervisor already holds is not started (child 0; the row is a
    // tombstone the next start reuses).
    l32i    a10, a4, ROW_ID
    call8   silica_rt_registry_name_held
    beqz    a10, 4f
    movi    a10, 0
    j       5f
4:  mov     a10, a4
    mov     a11, a6
    call8   silica_rt_supervisor_spawn_child_row_by_flavor
    beqz    a10, 5f
    mov     a10, a4                     // the answer is the child's identity (§15.1.4)
5:  call8   silica_rt_row_child_ref
    mov     a2, a10
    s32i    a11, a1, 4
    beqz    a5, 9f
    l32i    a9, a1, 0
    l32i    a8, a9, SB_CT_LEN
    addi    a8, a8, 1
    s32i    a8, a9, SB_CT_LEN
9:  l32i    a3, a1, 4
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_start_child_in, . - silica_rt_supervisor_start_child_in

// silica_rt_supervisor_start_child(X0 spec) -> child, in the running supervisor
    .align  4
    .global silica_rt_supervisor_start_child
    .type   silica_rt_supervisor_start_child, @function
silica_rt_supervisor_start_child:
    entry   a1, 32
    mov     a6, a2
    call8   silica_rt_current_actor
    beqz    a10, 9f
    mov     a11, a6
    call8   silica_rt_supervisor_start_child_in
    mov     a2, a10
    mov     a3, a11
    retw
9:  movi    a2, -1
    movi    a3, -1
    retw
    .size   silica_rt_supervisor_start_child, . - silica_rt_supervisor_start_child

// silica_rt_supervisor_add_child(X0 sup, X1 spec) -> child (call_supervisor :add_child)
    .align  4
    .global silica_rt_supervisor_add_child
    .type   silica_rt_supervisor_add_child, @function
silica_rt_supervisor_add_child:
    entry   a1, 32
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a7, a4
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    // §20.3.1: an id a live actor or supervisor already holds starts no child; the actor that
    // asked for the add fails with (:explicit, :duplicate_child_id) (silica_rt_duplicate_child_id)
    l32i    a10, a7, SPEC_ID
    call8   silica_rt_registry_name_held
    beqz    a10, 1f
    call8   silica_rt_duplicate_child_id
1:  mov     a10, a6
    mov     a11, a7
    call8   silica_rt_supervisor_start_child_in
    mov     a2, a10
    mov     a3, a11
    retw
    .size   silica_rt_supervisor_add_child, . - silica_rt_supervisor_add_child

// silica_rt_duplicate_child_id(): call_supervisor :add_child named a child id a live actor or
// supervisor already holds (§20.3.1). No child is started; the running actor fails with
// failure_reason (:explicit, :duplicate_child_id); in main it is the language-level failure of
// §15.4.5.5: the atom's name on the console, exit status 1. Never returns.
    .align  4
silica_rt_duplicate_child_id:
    entry   a1, 32
    call8   silica_rt_current_actor
    beqz    a10, 1f
    movi    a10, silica_registry_atom_duplicate_child_id
    l32i    a10, a10, 0
    call8   silica_rt_actor_trap_explicit
1:  movi    a10, silica_rt_duplicate_child_id_msg
    call8   silica_rt_main_fail_exit    // rt_actors.S: the name, the pending reports, status 1
    j       1b
    .size   silica_rt_duplicate_child_id, . - silica_rt_duplicate_child_id

// silica_rt_supervisor_fail_duplicate_child_id(sup): a restart found the child's name held by
// another live actor or supervisor (§20.3.1). The supervisor fails with failure_reason
// (:explicit, :duplicate_child_id), tag 4, the way a restart-intensity breach ends it
// (maybe_restart 7:): a root supervisor reports its own failure here, claiming the supervision
// block's sync_failure_reported so its exit path does not report again, and the root note follows;
// then silica_rt_end_actor ends it (a parked supervisor ends at once, in this context; a
// supervised one delivers the exit, carrying this reason, to its parent).
    .align  4
silica_rt_supervisor_fail_duplicate_child_id:
    entry   a1, 32
    mov     a6, a2
    movi    a8, silica_registry_atom_duplicate_child_id
    l32i    a8, a8, 0
    s16i    a8, a6, ACB_REASON_ATOM
    movi    a8, 4
    s8i     a8, a6, ACB_REASON_TAG
    call8   silica_rt_current_actor     // decided in a caller's context: it ends in its own
    beq     a10, a6, 2f                 // (maybe_restart 7:)
    mov     a10, a6
    call8   silica_rt_sup_end_elsewhere
    j       3f
2:  l32i    a8, a6, ACB_SUP
    bnez    a8, 1f
    l32i    a9, a6, ACB_SB
    beqz    a9, 1f
    l32i    a8, a9, SB_SYNC_REPORTED
    bnez    a8, 1f
    movi    a8, 1
    s32i    a8, a9, SB_SYNC_REPORTED
    mov     a10, a6                     // its children first, so their reports precede its own
    call8   silica_rt_sup_shutdown_children
    mov     a10, a6
    call8   silica_rt_root_report_and_note
1:  mov     a10, a6
    movi    a11, 4
    call8   silica_rt_end_actor
3:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_supervisor_fail_duplicate_child_id, . - silica_rt_supervisor_fail_duplicate_child_id

// silica_rt_sup_end_elsewhere(sup): a supervisor whose end is decided outside its own context (its
// restart logic run by a drain on a caller's behalf) ends in its own: it is marked ended and, when
// parked, queued, so its core's scheduler runs its exit path (rt_actors.S silica_rt_sched_loop),
// which shuts its children down (silica_rt_sup_shutdown_children) and reports. Ending it in the
// caller's context instead would shut the children down there, and the caller, a child itself in
// the middle of a dispatch, could only be skipped: it would outlive its supervisor. A supervisor
// running on the other core ends at its next dispatch boundary.
    .align  4
silica_rt_sup_end_elsewhere:
    entry   a1, 32
    SCHED_LOCK a8, a9
    movi    a4, 0
    s8i     a4, a2, ACB_ALIVE
    mov     a10, a2
    call8   silica_rt_make_ready
    mov     a10, a2
    call8   silica_rt_wake
    SCHED_UNLOCK a8, a9
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_sup_end_elsewhere, . - silica_rt_sup_end_elsewhere

// silica_rt_supervisor_respawn_row(row, sup) -> 0 when the row's child was started, 1 when the
// row's id is held by a live actor or supervisor: no child is started under a name it does not
// hold, the row is released (a tombstone) and the supervisor has failed (above). Every restart
// path respawns through this; the first start of a child keeps its own rule (materialize,
// start_child_in). Internal convention: a2 row, a3 supervisor.
    .align  4
silica_rt_supervisor_respawn_row:
    entry   a1, 32
    mov     a6, a2
    mov     a7, a3
    l32i    a10, a6, ROW_ID
    call8   silica_rt_registry_name_held
    beqz    a10, 1f
    mov     a10, a6
    call8   silica_rt_row_release_child
    mov     a10, a7
    call8   silica_rt_supervisor_fail_duplicate_child_id
    movi    a2, 1
    movi    a3, 0
    retw
1:  mov     a10, a6
    mov     a11, a7
    call8   silica_rt_supervisor_spawn_child_row_by_flavor
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_supervisor_respawn_row, . - silica_rt_supervisor_respawn_row

// ---------------------------------------------------------------------------------------------
// Exit notices

// silica_rt_supervisor_drain_ingress(sup): every structured exit notice waiting in the supervisor's
// ingress runs the restart logic now, in the caller's context.
    .align  4
    .global silica_rt_supervisor_drain_ingress
    .type   silica_rt_supervisor_drain_ingress, @function
silica_rt_supervisor_drain_ingress:
    entry   a1, 32
    mov     a6, a2
    bnez    a6, 0f
    movi    a2, 0                       // no supervisor: nothing to drain (a 9f here would land
    movi    a3, 0                       // in SCHED_LOCK's own local 9:)
    retw
0:  mov     a10, a6
    call8   silica_rt_child_table_enter
    l32i    a5, a6, ACB_SB
    beqz    a5, 7f                      // no supervision block: nothing was ever delivered
1:  SCHED_LOCK a8, a9
    l32i    a5, a6, ACB_SB              // a5 = the block (a7 and a5 are reused below)
    l32i    a7, a5, SB_IN_HEAD
    beqz    a7, 8f
    l32i    a4, a7, MSG_NEXT
    s32i    a4, a5, SB_IN_HEAD
    bnez    a4, 2f
    s32i    a4, a5, SB_IN_TAIL
2:  l32i    a4, a5, SB_IN_DEPTH
    beqz    a4, 3f
    addi    a4, a4, -1
    s32i    a4, a5, SB_IN_DEPTH
3:  SCHED_UNLOCK a8, a9
    l32i    a4, a7, MSG_INGRESS_KIND
    bnez    a4, 4f
    l32i    a5, a7, MSG_PAYLOAD
    beqz    a5, 4f
    l32i    a10, a5, 0
    mov     a11, a6
    l32i    a12, a5, 8
    call8   silica_rt_supervisor_maybe_restart
    mov     a12, a10                    // the row the notice was matched to (0: none)
    mov     a13, a11                    // 1 when its child was restarted
    mov     a10, a6
    mov     a11, a5
    call8   silica_rt_sup_exit_report   // to the sink, if one is named (spec §15.4.10.5)
    mov     a10, a5
    call8   silica_rt_exit_payload_free
4:  mov     a10, a7
    call8   silica_rt_free_node
    j       1b
8:  SCHED_UNLOCK a8, a9
7:
9:  movi    a2, 0
    movi    a3, 0
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_drain_ingress, . - silica_rt_supervisor_drain_ingress

// silica_rt_supervisor_drop_pending_exit(sup, child): remove the exit notice a deliberately stopped
// child left in the supervisor's ingress, so no restart follows.
    .align  4
silica_rt_supervisor_drop_pending_exit:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l32i    a2, a2, ACB_SB              // a2 = the supervision block
    beqz    a2, 8f
    addi    a4, a2, SB_IN_HEAD          // a4 = &link to the current node
    l32i    a5, a4, 0
1:  beqz    a5, 8f
    l32i    a6, a5, MSG_INGRESS_KIND
    bnez    a6, 2f
    l32i    a6, a5, MSG_PAYLOAD
    beqz    a6, 2f
    l32i    a7, a6, 0
    beq     a7, a3, 3f
2:  addi    a4, a5, MSG_NEXT
    l32i    a5, a5, MSG_NEXT
    j       1b
3:  l32i    a7, a5, MSG_NEXT
    s32i    a7, a4, 0
    bnez    a7, 4f
    // the removed node was the tail: the tail is the node whose link we rewrote (or none)
    addi    a7, a2, SB_IN_HEAD
    beq     a4, a7, 31f
    addi    a7, a4, -MSG_NEXT
    s32i    a7, a2, SB_IN_TAIL
    j       4f
31: movi    a7, 0
    s32i    a7, a2, SB_IN_TAIL
4:  l32i    a7, a2, SB_IN_DEPTH
    beqz    a7, 5f
    addi    a7, a7, -1
    s32i    a7, a2, SB_IN_DEPTH
5:  SCHED_UNLOCK a8, a9
    mov     a10, a6
    call8   silica_rt_exit_payload_free
    mov     a10, a5
    call8   silica_rt_free_node
    retw
8:  SCHED_UNLOCK a8, a9
    retw
    .size   silica_rt_supervisor_drop_pending_exit, . - silica_rt_supervisor_drop_pending_exit

// silica_rt_sup_shutdown_children(sup): the coordinated shutdown of an ending supervisor's live
// children (spec §15.4.8.4, §15.4.12.2), called by its exit path (rt_actors.S silica_rt_actor_exit)
// and, for a root supervisor that fails by itself, before its report. The subtree is ended deepest
// first, one child at a time: each round finds, under the scheduler lock, the last live row of the
// deepest supervisor below sup that still has one (a child supervisor with live children of its own
// is descended into, not ended), marks that row stopping (its supervisor's restart logic leaves it
// alone), ends its child and waits for the child's exit_done stamp, then settles the row (a
// tombstone). A child with shutdown 0 is killed (reason tag 1, as kill_abnormal); one with
// shutdown > 0 ends with (:explicit, :shutdown). A parked child ends at once in this context; one
// running on the other core ends at its next dispatch boundary (the shutdown time is not enforced:
// nothing is preempted). The child is ended through silica_rt_end_actor_leaf, whose exit path does
// not shut down children again (it has none left), so no exit path nests in another and
// main_stack_bound.py still bounds main's stack. By the time this returns every child's name is
// free (§20.3.1), so a restarted supervisor registers its children again. The running actor itself
// is never chosen. A row is used outside the lock only while its table is entered (SB_CT_USERS,
// silica_rt_child_table_leave), as the other walkers do. Frame: [a1+0] the running actor.
    .align  4
    .global silica_rt_sup_shutdown_children
    .type   silica_rt_sup_shutdown_children, @function
silica_rt_sup_shutdown_children:
    entry   a1, 48
    l32i    a3, a2, ACB_SB
    beqz    a3, 7f
    call8   silica_rt_current_actor
    s32i    a10, a1, 0
10: SCHED_LOCK a8, a9
    mov     a4, a2                      // a4 = the supervisor whose table is searched
11: l32i    a3, a4, ACB_SB
    beqz    a3, 15f
    l32i    a3, a3, SB_CT_HEAD
    movi    a5, 0                       // a5 = its last live row
12: beqz    a3, 13f
    l32i    a7, a3, ROW_CHILD
    beqz    a7, 121f
    l32i    a8, a1, 0
    beq     a7, a8, 121f
    l32i    a8, a3, ROW_EXIT_DONE       // ended, not yet settled: nothing to wait for
    bnez    a8, 121f
    mov     a5, a3
121: l32i   a3, a3, ROW_NEXT
    j       12b
13: beqz    a5, 15f
    mov     a6, a5                      // a6 = the row
    l32i    a3, a5, ROW_CHILD           // a3 = its child
    l8ui    a8, a3, ACB_ALIVE
    beqz    a8, 14f
    l32i    a8, a3, ACB_SB
    beqz    a8, 14f
    l32i    a8, a8, SB_CT_HEAD          // a child supervisor with a live row: descend
    l32i    a9, a1, 0                   // (a9 is free while the lock is held)
131: beqz   a8, 14f
    l32i    a7, a8, ROW_CHILD
    beqz    a7, 132f
    beq     a7, a9, 132f
    l32i    a7, a8, ROW_EXIT_DONE
    beqz    a7, 133f
132: l32i   a8, a8, ROW_NEXT
    j       131b
133: mov    a4, a3
    j       11b
14: l32i    a3, a4, ACB_SB              // the row's table is entered while it is used unlocked
    l32i    a8, a3, SB_CT_USERS
    addi    a8, a8, 1
    s32i    a8, a3, SB_CT_USERS
    movi    a8, 1
    s32i    a8, a6, ROW_STOPPING
    SCHED_UNLOCK a8, a9
    j       20f
15: beq     a4, a2, 16f                 // the supervisor itself has no live row: done
    SCHED_UNLOCK a8, a9                 // a child's last row went meanwhile: search again
    j       10b
16: SCHED_UNLOCK a8, a9
    j       7f
20: l32i    a10, a6, ROW_CID
    l32i    a11, a6, ROW_CID + 4
    call8   silica_rt_ref_acb
    mov     a5, a10                     // a5 = the child, if it is not yet recycled
    beqz    a5, 22f
    l8ui    a8, a5, ACB_KIND
    bnez    a8, 23f
    movi    a7, 4                       // shutdown 0 (or negative): killed, (:explicit, :killed)
    l32i    a8, a6, ROW_SHUTDOWN + 4
    bltz    a8, 213f
    bnez    a8, 211f
    l32i    a8, a6, ROW_SHUTDOWN
    beqz    a8, 213f
211: SCHED_LOCK a8, a9                  // shutdown > 0: (:explicit, :shutdown) unless it has a reason
    l8ui    a3, a5, ACB_ALIVE
    beqz    a3, 212f
    l8ui    a3, a5, ACB_REASON_TAG
    bnez    a3, 212f
    movi    a3, silica_registry_atom_shutdown
    l32i    a3, a3, 0
    s16i    a3, a5, ACB_REASON_ATOM
212: SCHED_UNLOCK a8, a9
    movi    a7, 4
    j       21f
213: SCHED_LOCK a8, a9                  // shutdown 0: (:explicit, :killed) unless it has a reason
    l8ui    a3, a5, ACB_ALIVE
    beqz    a3, 214f
    l8ui    a3, a5, ACB_REASON_TAG
    bnez    a3, 214f
    movi    a3, silica_registry_atom_killed
    l32i    a3, a3, 0
    s16i    a3, a5, ACB_REASON_ATOM
214: SCHED_UNLOCK a8, a9
21: mov     a10, a5
    mov     a11, a7
    call8   silica_rt_end_actor_leaf
22: l32i    a8, a6, ROW_EXIT_DONE       // its exit path's last stamp (or the row was settled by
    bnez    a8, 23f                     // another shutdown of the same subtree)
    l32i    a8, a6, ROW_CHILD
    beqz    a8, 23f
    memw
    j       22b
23: mov     a10, a6
    call8   silica_rt_row_release_child
    mov     a10, a4
    call8   silica_rt_child_table_leave
    j       10b
7:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_sup_shutdown_children, . - silica_rt_sup_shutdown_children

// silica_rt_supervisor_stop_child(sup, row): end the child in a row and wait until it is gone
// (spec §15.4.12.2 sequential stop); its exit notice is dropped and the flag cleared. The row is
// marked stopping first: the child's exit notice reaches the supervisor's ingress, and when this
// runs in a caller's context (the call_supervisor prims do) the supervisor's own loop may serve
// that notice on the other core before the caller settles the row; the mark makes maybe_restart
// leave the row alone, so the row is restarted or tombstoned once, by the caller, and never
// respawned under a child still exiting. The mark stays until the row is settled
// (silica_rt_row_release_child), so a notice served late changes nothing either.
    .align  4
silica_rt_supervisor_stop_child:
    entry   a1, 32
    l32i    a4, a3, ROW_CHILD
    beqz    a4, 9f
    movi    a5, 1
    s32i    a5, a3, ROW_STOPPING
    memw
    mov     a10, a4
    movi    a11, 0
    call8   silica_rt_end_actor
1:  l32i    a5, a3, ROW_EXIT_DONE
    bnez    a5, 2f
    memw
    j       1b
2:  mov     a10, a2
    mov     a11, a4
    call8   silica_rt_supervisor_drop_pending_exit
    movi    a5, 0
    s32i    a5, a3, ROW_EXIT_DONE
9:  retw
    .size   silica_rt_supervisor_stop_child, . - silica_rt_supervisor_stop_child

// ---------------------------------------------------------------------------------------------
// silica_rt_supervisor_maybe_restart(dead child, supervisor, reason tag): the restart
// decision (§15.4.12). Restart policy: :permanent always, :transient only after an abnormal exit,
// anything else tombstones the row. Frequency cap: allowed_restart_count within
// restarts_time_frame seconds (both 0 = unlimited; allowed 0 with a frame = no restarts); a breach
// ends the supervisor (a root supervisor reports first). Strategy: :one_for_one respawns the row,
// :one_for_all stops the other live children then respawns every row, :rest_for_one stops the
// children after the dead one then respawns from it on.
// Returns X0 = the row the notice was matched to (0: no row, or the supervisor has ended) and X1 = 1
// when that row's child was restarted: what the exit report of §15.4.10.5 is built from
// (silica_rt_sup_exit_report, called by every handler of a notice right after this).
    .align  4
    .global silica_rt_supervisor_maybe_restart
    .type   silica_rt_supervisor_maybe_restart, @function
silica_rt_supervisor_maybe_restart:
    entry   a1, 64
    // internal convention: a2 child, a3 supervisor, a4 reason tag (callers pass a10-a12)
    s32i    a4, a1, 0                   // reason tag
    mov     a6, a3                      // a6 = supervisor
    l32i    a7, a6, ACB_SB              // [4] its supervision block (none: not a supervisor)
    beqz    a7, 9f
    l8ui    a8, a6, ACB_ALIVE           // an ended supervisor restarts and tombstones nothing: its
    beqz    a8, 9f                      // children are being shut down (silica_rt_sup_shutdown_children)
    s32i    a7, a1, 4
    l32i    a7, a7, SB_CT_HEAD          // a7 = row
    movi    a5, 0                       // a5 = row index
1:  beqz    a7, 9f
    l32i    a4, a7, ROW_CHILD
    beq     a4, a2, 2f
    l32i    a7, a7, ROW_NEXT
    addi    a5, a5, 1
    j       1b
2:  // a row being stopped by a caller is that caller's to settle (stop_child above)
    l32i    a4, a7, ROW_STOPPING
    bnez    a4, 9f
    // policy
    l32i    a4, a7, ROW_RESTART
    movi    a8, ATOM_PERMANENT
    beq     a4, a8, 3f
    movi    a8, ATOM_TRANSIENT
    bne     a4, a8, 8f
    l32i    a4, a1, 0
    beqz    a4, 8f
3:  // frequency cap (a9 = the supervision block, reloaded after every call)
    l32i    a9, a1, 4
    l32i    a3, a9, SB_ALLOWED
    l32i    a4, a9, SB_TIMEFRAME
    or      a8, a3, a4
    beqz    a8, 4f
    beqz    a3, 7f
    call8   silica_rt_now_seconds
    addi    a2, a10, 1                  // a2 = now + 1 (0 marks "no window yet")
    l32i    a9, a1, 4
    l32i    a8, a9, SB_WINDOW
    beqz    a8, 31f
    sub     a8, a2, a8
    bltu    a4, a8, 31f                 // outside the window: start a new one
    l32i    a8, a9, SB_RESTARTS
    addi    a8, a8, 1
    bltu    a3, a8, 7f                  // count > allowed
    s32i    a8, a9, SB_RESTARTS
    j       4f
31: s32i    a2, a9, SB_WINDOW
    movi    a8, 1
    s32i    a8, a9, SB_RESTARTS
    bltu    a3, a8, 7f
4:  // strategy
    l32i    a9, a1, 4
    l32i    a4, a9, SB_STRATEGY
    movi    a8, ATOM_ONE_FOR_ALL
    beq     a4, a8, 5f
    movi    a8, ATOM_REST_FOR_ONE
    beq     a4, a8, 6f
    // every restart respawns through silica_rt_supervisor_respawn_row (§20.3.1: a name another
    // actor took since the child ended fails the supervisor instead; 1 ends the restart)
    mov     a10, a7
    mov     a11, a6
    call8   silica_rt_supervisor_respawn_row
    bnez    a10, 90f
    j       91f
5:  // one_for_all: stop every other live child, then respawn every row that has a child
    l32i    a3, a1, 4
    l32i    a3, a3, SB_CT_HEAD
51: beqz    a3, 52f
    beq     a3, a7, 511f
    l32i    a4, a3, ROW_CHILD
    beqz    a4, 511f
    mov     a10, a6
    mov     a11, a3
    call8   silica_rt_supervisor_stop_child
511: l32i   a3, a3, ROW_NEXT
    j       51b
52: l32i    a3, a1, 4
    l32i    a3, a3, SB_CT_HEAD
53: beqz    a3, 91f
    l32i    a4, a3, ROW_CHILD
    beqz    a4, 531f
    mov     a10, a3
    mov     a11, a6
    call8   silica_rt_supervisor_respawn_row
    bnez    a10, 90f
531: l32i   a3, a3, ROW_NEXT
    j       53b
6:  // rest_for_one: stop and tombstone the rows after the dead one, then respawn from it on
    l32i    a3, a7, ROW_NEXT
61: beqz    a3, 62f
    l32i    a4, a3, ROW_CHILD
    beqz    a4, 611f
    mov     a10, a6
    mov     a11, a3
    call8   silica_rt_supervisor_stop_child
    mov     a10, a3
    call8   silica_rt_row_release_child
611: l32i   a3, a3, ROW_NEXT
    j       61b
62: mov     a3, a7
63: beqz    a3, 91f
    mov     a10, a3
    mov     a11, a6
    call8   silica_rt_supervisor_respawn_row
    bnez    a10, 90f
    l32i    a3, a3, ROW_NEXT
    j       63b
7:  // cap breached: the supervisor ends abnormally (§15.4.13.2: it terminates, propagating the
    // failure), with failure_reason (:explicit, silica_registry_atom_restart_breach), tag 4, as
    // silica_rt_supervisor_fail_duplicate_child_id; its parent applies its own restart rules to it.
    // Decided in a caller's context (a drain on behalf of kill_abnormal or call_supervisor), it ends
    // in its own (silica_rt_sup_end_elsewhere): its exit there shuts every child down, the caller
    // included once its dispatch is done. A root supervisor reports its own failure first, after
    // its children are shut down.
    movi    a8, silica_registry_atom_restart_breach
    l32i    a8, a8, 0
    s16i    a8, a6, ACB_REASON_ATOM
    movi    a8, 4
    s8i     a8, a6, ACB_REASON_TAG
    call8   silica_rt_current_actor
    beq     a10, a6, 70f
    mov     a10, a6
    call8   silica_rt_sup_end_elsewhere
    j       90f
70: l32i    a8, a6, ACB_SUP
    bnez    a8, 71f
    l32i    a9, a1, 4
    l32i    a8, a9, SB_SYNC_REPORTED
    bnez    a8, 71f
    movi    a8, 1
    s32i    a8, a9, SB_SYNC_REPORTED
    movi    a8, 0
    s8i     a8, a6, ACB_ALIVE
    // its children are shut down before its report goes out, so their reports precede it (the
    // FailureReporter may end the program on the root's)
    mov     a10, a6
    call8   silica_rt_sup_shutdown_children
    mov     a10, a6
    call8   silica_rt_root_report_and_note
    // ACB_ALIVE is already 0 (cleared above so the shutdown restarts nothing): the running supervisor
    // takes its exit path at its dispatch boundary (rt_actors.S silica_rt_sched_loop); calling
    // silica_rt_end_actor here would only return at its "already ended" test.
    j       90f
71: mov     a10, a6
    movi    a11, 4
    call8   silica_rt_end_actor
    j       90f
8:  // no restart: tombstone
    mov     a10, a7
    call8   silica_rt_row_release_child
    j       90f
9:  movi    a2, 0                       // no row (not found, a row being stopped by a caller, an ended supervisor)
    movi    a3, 0
    retw
90: mov     a2, a7                      // the row: its child was not restarted (tombstoned, a breach, a failed respawn)
    movi    a3, 0
    retw
91: mov     a2, a7                      // the row: its child was restarted
    movi    a3, 1
    retw
    .size   silica_rt_supervisor_maybe_restart, . - silica_rt_supervisor_maybe_restart

// silica_rt_sup_exit_report(sup, payload, row, restarted): the exit report of spec §15.4.10.5, cast
// to the supervisor's report sink (SB_SINK: named by :set_report_sink, or inherited from the
// supervisor's own supervisor when it was spawned, rt_actors.S silica_rt_spawn_common) after every
// exit notice the restart logic has handled; nothing when the notice was matched to no row or no
// sink is named. The record is laid out as the emitter lays out
// { child: actor_ref, child_id: atom, failure_reason: ..., restarted: boolean, new_child: actor_ref }:
// a shape word (silica_registry_shape_exit_report, the image's number for that record; 0 when no unit
// spells it) and one 8-byte slot per field. failure_reason is the one-word sum of §15.4.11.2: the
// fixed atom for tags 0, 2 and 3, a pointer to the pair (:explicit, atom) for tag 4 (the pair sits
// in the record's own 64-byte block, at +48), and :unknown otherwise (since 2026-10-23 no exit carries
// tag 1: a division by zero is 2, a kill is 4 with :killed). child is the identity the notice
// carries (payload+40); new_child is the row's current child (ROW_CID) when restarted, else child.
// The block is the message's mailbox buffer (silica_rt_cast_try's X2 = its bytes, X3 = the block):
// the receiver's dispatch frees it, as it frees any message copy a cast made, and a sink that has
// ended or is call-only gets nothing (the block goes back there). The supervisor never waits.
    .align  4
    .global silica_rt_sup_exit_report
    .type   silica_rt_sup_exit_report, @function
silica_rt_sup_exit_report:
    entry   a1, 64
    beqz    a4, 9f                      // no row: the notice was not handled as a child exit
    l32i    a6, a2, ACB_SB
    beqz    a6, 9f
    l32i    a7, a6, SB_SINK             // the sink's identity (0: none)
    l32i    a6, a6, SB_SINK + 4
    or      a8, a7, a6
    beqz    a8, 9f
    s32i    a7, a1, 0                   // [0]/[4] the sink
    s32i    a6, a1, 4
    s32i    a3, a1, 8                   // [8] the payload
    s32i    a4, a1, 12                  // [12] the row
    s32i    a5, a1, 16                  // [16] restarted
    movi    a10, 64                     // one block: the record (48 B) and, at +48, the pair
    call8   silica_rt_alloc             // (:explicit, atom) when the reason is one; zeroed
    mov     a6, a10                     // a6 = the record
    // the failure_reason word (§15.4.11.2)
    l32i    a3, a1, 8
    l32i    a8, a3, 8                   // the reason tag
    movi    a7, ATOM_NORMAL
    beqz    a8, 2f
    movi    a7, ATOM_LANGUAGE_ERROR
    beqi    a8, 2, 2f
    movi    a7, ATOM_MEMORY_FAULT
    beqi    a8, 3, 2f
    movi    a7, ATOM_UNKNOWN
    bnei    a8, 4, 2f
    movi    a8, ATOM_EXPLICIT           // (:explicit, atom): the pair at +48, one 8-byte slot each
    s32i    a8, a6, 48
    l32i    a8, a3, 16                  // the notice's atom
    s32i    a8, a6, 56
    addi    a7, a6, 48
2:  movi    a8, silica_registry_shape_exit_report
    l32i    a8, a8, 0
    s32i    a8, a6, 0                   // shape
    l32i    a8, a3, 40                  // child: the ended child's identity
    s32i    a8, a6, 8
    l32i    a8, a3, 44
    s32i    a8, a6, 12
    l32i    a4, a1, 12
    l32i    a8, a4, ROW_ID              // child_id
    s32i    a8, a6, 16
    s32i    a7, a6, 24                  // failure_reason
    l32i    a5, a1, 16                  // restarted
    s32i    a5, a6, 32
    l32i    a8, a3, 40                  // new_child: the ended child, or the row's current child
    l32i    a9, a3, 44
    beqz    a5, 3f
    l32i    a8, a4, ROW_CID
    l32i    a9, a4, ROW_CID + 4
3:  s32i    a8, a6, 40
    s32i    a9, a6, 44
    // cast to the sink: the block is the message's MAILBOX BUFFER (chunk 15 phase 4a: X2 its bytes,
    // X3 its block), freed by the receiver's dispatch end (1 enqueued; else it went back in
    // silica_rt_cast_try). X3 is the caller's register-block word: kept around the cast.
    rur     a8, threadptr
    l32i    a9, a8, 0
    s32i    a9, a1, 20
    s32i    a6, a8, 0
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    mov     a12, a6
    movi    a13, 0
    movi    a14, 64
    movi    a15, 0
    call8   silica_rt_cast_try
    rur     a8, threadptr
    l32i    a9, a1, 20
    s32i    a9, a8, 0
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_sup_exit_report, . - silica_rt_sup_exit_report

// silica_rt_supervisor_set_report_sink(X0 the supervisor's reference, X1 the sink's reference) -> 0,
// or -2 (the error reply of the lowering, as for :terminate_child aimed at the caller's own row) when
// the sink names no live actor or a call-only one (spec §15.4.10.5: the sink is a cast-only actor;
// reports are casts). Exits already in the ingress are handled first (§15.4.9.4), before the sink is
// named, so they are not reported.
    .align  4
    .global silica_rt_supervisor_set_report_sink
    .type   silica_rt_supervisor_set_report_sink, @function
silica_rt_supervisor_set_report_sink:
    entry   a1, 48
    s32i    a4, a1, 0                   // [0]/[4] the sink's reference (§15.1.4)
    s32i    a5, a1, 4
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a6, a10                     // a6 = the supervisor
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    call8   silica_rt_ref_acb
    beqz    a10, 8f                     // no such actor
    l8ui    a4, a10, ACB_ALIVE
    beqz    a4, 8f                      // ended
    l32i    a4, a10, ACB_CONV
    extui   a4, a4, 0, 2                // the convention bits under the phase 3c proof bit
    beqi    a4, 1, 8f                   // call-only (§16.2.6.4)
    mov     a10, a6
    call8   silica_rt_sb_require
    l32i    a4, a1, 0
    s32i    a4, a10, SB_SINK
    l32i    a4, a1, 4
    s32i    a4, a10, SB_SINK + 4
    movi    a2, 0
    movi    a3, 0
    j       9f
8:  movi    a2, -2
    movi    a3, -1
9:  mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_set_report_sink, . - silica_rt_supervisor_set_report_sink

// ---------------------------------------------------------------------------------------------
// Behaviour-only accessors (trials)

// silica_rt_child_table_first_ref() -> the running supervisor's first live child, or 0
    .align  4
    .global silica_rt_child_table_first_ref
    .type   silica_rt_child_table_first_ref, @function
silica_rt_child_table_first_ref:
    entry   a1, 32
    call8   silica_rt_current_actor
    movi    a4, 0
    beqz    a10, 9f
    l32i    a4, a10, ACB_SB
    beqz    a4, 9f
    l32i    a4, a4, SB_CT_HEAD
1:  beqz    a4, 9f
    l32i    a2, a4, ROW_CHILD
    bnez    a2, 9f
    l32i    a4, a4, ROW_NEXT
    j       1b
9:  mov     a10, a4                     // the row's child reference (§15.1.4), all ones for none
    call8   silica_rt_row_child_ref
    mov     a2, a10
    mov     a3, a11
    retw
    .size   silica_rt_child_table_first_ref, . - silica_rt_child_table_first_ref

// silica_rt_child_table_row_ref(X0 index) -> the child of that row (0 for a tombstone / no row)
    .align  4
    .global silica_rt_child_table_row_ref
    .type   silica_rt_child_table_row_ref, @function
silica_rt_child_table_row_ref:
    entry   a1, 32
    mov     a6, a2
    call8   silica_rt_current_actor
    movi    a2, 0
    movi    a3, 0
    beqz    a10, 9f
    bltz    a6, 9f
    l32i    a4, a10, ACB_SB
    beqz    a4, 9f
    l32i    a4, a4, SB_CT_LEN
    bgeu    a6, a4, 9f
    mov     a11, a6
    call8   silica_rt_child_table_row_at
    call8   silica_rt_row_child_ref     // the row's child reference (§15.1.4), all ones for none
    mov     a2, a10
    mov     a3, a11
    retw
9:  movi    a2, -1
    movi    a3, -1
    retw
    .size   silica_rt_child_table_row_ref, . - silica_rt_child_table_row_ref

// ---------------------------------------------------------------------------------------------
// call_supervisor helpers (the SIR generator lowers call_supervisor to these prims)

// silica_rt_supervisor_count_children(X0 sup) -> live rows
    .align  4
    .global silica_rt_supervisor_count_children
    .type   silica_rt_supervisor_count_children, @function
silica_rt_supervisor_count_children:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    movi    a2, 0
    movi    a3, 0
    l32i    a4, a6, ACB_SB
    beqz    a4, 9f
    l32i    a4, a4, SB_CT_HEAD
1:  beqz    a4, 9f
    l32i    a5, a4, ROW_CHILD
    beqz    a5, 2f
    addi    a2, a2, 1
2:  l32i    a4, a4, ROW_NEXT
    j       1b
9:  mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_count_children, . - silica_rt_supervisor_count_children

// silica_rt_live_row_by_id(sup, id) -> row or 0
    .align  4
silica_rt_live_row_by_id:
    entry   a1, 32
    l32i    a4, a2, ACB_SB
    beqz    a4, 9f
    l32i    a4, a4, SB_CT_HEAD
1:  beqz    a4, 9f
    l32i    a5, a4, ROW_CHILD
    beqz    a5, 2f
    l32i    a5, a4, ROW_ID
    beq     a5, a3, 8f
2:  l32i    a4, a4, ROW_NEXT
    j       1b
8:  mov     a2, a4
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_live_row_by_id, . - silica_rt_live_row_by_id

// silica_rt_supervisor_get_child(X0 sup, X1 id) -> the live child the row with that id holds, or 0
// (spec §15.4.8.3: :get_child names the child by id; before 2026-10-12 the first live child was
// returned whatever the id, as the hosts did)
    .align  4
    .global silica_rt_supervisor_get_child
    .type   silica_rt_supervisor_get_child, @function
silica_rt_supervisor_get_child:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a7, a4                      // requested id
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    mov     a10, a6
    mov     a11, a7
    call8   silica_rt_live_row_by_id
    call8   silica_rt_row_child_ref     // its identity (§15.1.4), all ones for none
    mov     a2, a10
    mov     a3, a11
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_get_child, . - silica_rt_supervisor_get_child

// silica_rt_supervisor_get_child_info(X0 sup, X1 id) -> { id, agent_type, child, restart } (40 B: shape word, four slots)
    // one 40-byte record in the caller's frame (silica_rt_frame_alloc rounds it to 48):
    // tools/main_stack_bound.py counts it on the caller's auxiliary stack
    .set    silica_rt_supervisor_get_child_info__aux_bound, 48
    .align  4
    .global silica_rt_supervisor_get_child_info
    .type   silica_rt_supervisor_get_child_info, @function
silica_rt_supervisor_get_child_info:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a7, a4                      // requested id
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    mov     a10, a6
    mov     a11, a7
    call8   silica_rt_live_row_by_id      // no live row with the id: an empty record
    mov     a5, a10
    movi    a10, 40
    call8   silica_rt_frame_alloc
    mov     a2, a10
    movi    a3, 0
    movi    a4, SHAPE_CHILD_INFO
    s32i    a4, a2, 0
    movi    a4, -1                      // no child: the identity no actor has
    s32i    a4, a2, 24
    s32i    a4, a2, 28
    beqz    a5, 9f
    s32i    a7, a2, 8
    l32i    a4, a5, ROW_AGENT
    movi    a8, ATOM_UNKNOWN
    bne     a4, a8, 1f
    l32i    a4, a5, ROW_ID
1:  s32i    a4, a2, 16
    mov     a10, a5
    call8   silica_rt_row_child_ref     // the child's identity (§15.1.4)
    s32i    a10, a2, 24
    s32i    a11, a2, 28
    l32i    a4, a5, ROW_RESTART
    bnez    a4, 2f
    movi    a4, ATOM_PERMANENT
2:  s32i    a4, a2, 32
9:  mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_get_child_info, . - silica_rt_supervisor_get_child_info

// silica_rt_supervisor_get_child_id / _agent_type / _restart (X0 sup, X1 id) -> the row's field, or 0
    .align  4
    .global silica_rt_supervisor_get_child_id
    .type   silica_rt_supervisor_get_child_id, @function
silica_rt_supervisor_get_child_id:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    movi    a6, ROW_ID
    j       silica_rt_supervisor_row_field
    .size   silica_rt_supervisor_get_child_id, . - silica_rt_supervisor_get_child_id

    .align  4
    .global silica_rt_supervisor_get_child_agent_type
    .type   silica_rt_supervisor_get_child_agent_type, @function
silica_rt_supervisor_get_child_agent_type:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    movi    a6, ROW_AGENT
    j       silica_rt_supervisor_row_field
    .size   silica_rt_supervisor_get_child_agent_type, . - silica_rt_supervisor_get_child_agent_type

    .align  4
    .global silica_rt_supervisor_get_child_restart
    .type   silica_rt_supervisor_get_child_restart, @function
silica_rt_supervisor_get_child_restart:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    movi    a6, ROW_RESTART
    j       silica_rt_supervisor_row_field
    .size   silica_rt_supervisor_get_child_restart, . - silica_rt_supervisor_get_child_restart

// shared tail: a2 = sup, a4 = id, a6 = field offset (entered in the caller's window)
    .align  4
silica_rt_supervisor_row_field:
    mov     a7, a2
    mov     a10, a7
    call8   silica_rt_child_table_enter
    mov     a10, a7
    call8   silica_rt_supervisor_drain_ingress
    mov     a10, a7
    mov     a11, a4
    call8   silica_rt_live_row_by_id
    movi    a2, 0
    movi    a3, 0
    beqz    a10, 9f
    add     a10, a10, a6
    l32i    a2, a10, 0
9:  mov     a10, a7
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_row_field, . - silica_rt_supervisor_row_field

// silica_rt_supervisor_which_children(X0 sup) -> List[{ id, agent_type, child, restart }]: built the
// way the reference builds it, one 40-byte record (shape word, four slots) per 56-byte chunk
// (next chunk at 48), newest first.
    .align  4
    .global silica_rt_supervisor_which_children
    .type   silica_rt_supervisor_which_children, @function
silica_rt_supervisor_which_children:
    entry   a1, 32
    call8   silica_rt_yield_if_ready    // a call's yield point (rt_actors.S)
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    movi    a7, 0                       // a7 = list handle so far
    l32i    a5, a6, ACB_SB
    beqz    a5, 9f
    l32i    a5, a5, SB_CT_HEAD
1:  beqz    a5, 9f
    l32i    a4, a5, ROW_CHILD
    beqz    a4, 8f
    movi    a10, 56
    call8   silica_rt_frame_alloc
    mov     a2, a10                     // a2 = chunk
    movi    a4, SHAPE_CHILD_INFO
    s32i    a4, a2, 0
    l32i    a4, a5, ROW_ID
    s32i    a4, a2, 8
    l32i    a4, a5, ROW_AGENT
    s32i    a4, a2, 16
    l32i    a4, a5, ROW_CID             // the child's identity (§15.1.4)
    s32i    a4, a2, 24
    l32i    a4, a5, ROW_CID + 4
    s32i    a4, a2, 28
    l32i    a4, a5, ROW_RESTART
    s32i    a4, a2, 32
    beqz    a7, 2f
    l32i    a4, a7, 8
    s32i    a4, a2, 48
2:  movi    a10, 24
    call8   silica_rt_frame_alloc
    movi    a4, 1
    beqz    a7, 3f
    l32i    a4, a7, 0
    addi    a4, a4, 1
3:  s32i    a4, a10, 0
    s32i    a2, a10, 8
    mov     a7, a10
8:  l32i    a5, a5, ROW_NEXT
    j       1b
9:  mov     a2, a7
    movi    a3, 0
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_which_children, . - silica_rt_supervisor_which_children

// silica_rt_supervisor_terminate_child / remove_child (X0 sup, X1 id) -> 0 when the child of the live
// row with that id was stopped; all ones (-1) when no live row holds the id (the id names no child,
// or its child has ended or been stopped): nothing is stopped and the reply's error is :not_found,
// its tag and status the operation's own (silica_rt_sup_op_error below; spec 15.4.8.3); -2 when the running
// actor is a row child of this supervisor naming its own row: it would end itself and then wait,
// in silica_rt_supervisor_stop_child, for an exit only it can complete (the running actor ends
// after its behaviour returns, silica_rt_end_actor). The lowering turns -2 into the error reply
// (tag :error, error :language_error; silica_rt_sup_op_tag and its siblings below) and nothing
// is stopped. Main (no running actor), a sibling, an unrelated actor and the supervisor itself go
// on as before.
    .align  4
    .global silica_rt_supervisor_terminate_child
    .global silica_rt_supervisor_remove_child
    .type   silica_rt_supervisor_terminate_child, @function
silica_rt_supervisor_terminate_child:
silica_rt_supervisor_remove_child:
    entry   a1, 32
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a7, a4
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    mov     a11, a7
    call8   silica_rt_live_row_by_id
    beqz    a10, 1f
    mov     a5, a10
    call8   silica_rt_current_actor
    l32i    a4, a5, ROW_CHILD
    bne     a4, a10, 1f
    movi    a2, -2
    movi    a3, -1
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
1:  mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    mov     a10, a6
    mov     a11, a7
    call8   silica_rt_live_row_by_id
    beqz    a10, 7f
    mov     a5, a10
    mov     a10, a6
    mov     a11, a5
    call8   silica_rt_supervisor_stop_child
    mov     a10, a5
    call8   silica_rt_row_release_child
    movi    a2, 0
    movi    a3, 0
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
7:  movi    a2, -1                      // no live row holds the id: all ones, nothing stopped
    movi    a3, -1
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_terminate_child, . - silica_rt_supervisor_terminate_child

// silica_rt_live_row_by_cid(sup, a3:a4 = an identity) -> the live row whose current child has that
// identity (ROW_CID), or 0
    .align  4
silica_rt_live_row_by_cid:
    entry   a1, 32
    l32i    a5, a2, ACB_SB
    beqz    a5, 9f
    l32i    a5, a5, SB_CT_HEAD
1:  beqz    a5, 9f
    l32i    a6, a5, ROW_CHILD
    beqz    a6, 2f
    l32i    a6, a5, ROW_CID
    bne     a6, a3, 2f
    l32i    a6, a5, ROW_CID + 4
    beq     a6, a4, 8f
2:  l32i    a5, a5, ROW_NEXT
    j       1b
8:  mov     a2, a5
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_live_row_by_cid, . - silica_rt_live_row_by_cid

// silica_rt_supervisor_terminate_actor(X0 the supervisor's reference, X1 the child's reference) -> 0
// when the child of the live row that holds this reference (ROW_CID) was stopped, as
// terminate_child stops the row with an id (spec §15.4.8.3, :terminate_actor); -3 when no live row
// holds it (the child has ended or been restarted: its row is a tombstone or holds the replacement's
// identity; or the reference names no child of this supervisor) and nothing is stopped; -2 when the
// running actor is a row child of this supervisor naming itself (as terminate_child above). The
// lowering turns -3 into the error reply (tag :error, error :not_found) and -2 into (tag :error,
// error :language_error). Exits already in the ingress are handled before the rows are read, so a
// request aimed at an old reference never reaches the replacement.
    .align  4
    .global silica_rt_supervisor_terminate_actor
    .type   silica_rt_supervisor_terminate_actor, @function
silica_rt_supervisor_terminate_actor:
    entry   a1, 48
    s32i    a4, a1, 0                   // [0]/[4] the child's reference (§15.1.4)
    s32i    a5, a1, 4
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a6, a10                     // a6 = the supervisor
    mov     a10, a6
    call8   silica_rt_child_table_enter
    mov     a10, a6
    l32i    a11, a1, 0
    l32i    a12, a1, 4
    call8   silica_rt_live_row_by_cid
    beqz    a10, 1f
    mov     a5, a10
    call8   silica_rt_current_actor
    l32i    a4, a5, ROW_CHILD
    bne     a4, a10, 1f
    movi    a2, -2
    movi    a3, -1
    j       9f
1:  mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    mov     a10, a6
    l32i    a11, a1, 0
    l32i    a12, a1, 4
    call8   silica_rt_live_row_by_cid
    movi    a2, -3
    movi    a3, -1
    beqz    a10, 9f
    mov     a5, a10
    mov     a10, a6
    mov     a11, a5
    call8   silica_rt_supervisor_stop_child
    mov     a10, a5
    call8   silica_rt_row_release_child
    movi    a2, 0
    movi    a3, 0
9:  mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_terminate_actor, . - silica_rt_supervisor_terminate_actor

// The reply fields of call_supervisor's :terminate_child / :remove_child / :restart_child
// (terms_actor_lowering build_call_supervisor_op_reply): the operation answers -2 when the asking
// actor is a row child of the supervisor naming its own row (above and below), and the reply is
// then the error shape (tag :error, status :error, error :language_error, child 0) instead of
// the operation's own. The atoms are the image's words (silica_rt_sup_error_tag, this build's
// :error or -1; silica_rt_sup_self_error_atom, :language_error), emitted with the registry words
// (emitter_core.silica xt_runtime_registry_words), so no program's atom table gains an atom.
// silica_rt_sup_op_tag(X0 = the operation's answer, X1 = the tag or status of the operation's
// own reply) -> X1, or this build's :error for the -2 and -3 answers.
    .align  4
    .global silica_rt_sup_op_tag
    .type   silica_rt_sup_op_tag, @function
silica_rt_sup_op_tag:
    entry   a1, 32
    movi    a6, -1
    bne     a3, a6, 1f
    movi    a6, -2
    beq     a2, a6, 2f
    movi    a6, -3
    bne     a2, a6, 1f
2:  movi    a6, silica_rt_sup_error_tag
    l32i    a4, a6, 0
    srai    a5, a4, 31
1:  mov     a2, a4
    mov     a3, a5
    retw
    .size   silica_rt_sup_op_tag, . - silica_rt_sup_op_tag

// silica_rt_sup_op_error(X0 = the answer, X1 = the error atom of the operation's own reply, :ok)
// -> X1, or :language_error for the -2 answer, :not_found (silica_rt_sup_not_found_atom, this
// build's :not_found or -1) for the -3 answer of silica_rt_supervisor_terminate_actor and for the
// all-ones (-1) answer of terminate_child / remove_child / restart_child (no live row holds the id).
    .align  4
    .global silica_rt_sup_op_error
    .type   silica_rt_sup_op_error, @function
silica_rt_sup_op_error:
    entry   a1, 32
    movi    a6, -1
    bne     a3, a6, 1f
    beq     a2, a6, 4f                  // -1: terminate_child / remove_child / restart_child, no live row
    movi    a6, -2
    beq     a2, a6, 2f
    movi    a6, -3
    bne     a2, a6, 1f
4:  movi    a6, silica_rt_sup_not_found_atom
    j       3f
2:  movi    a6, silica_rt_sup_self_error_atom
3:  l32i    a4, a6, 0
    srai    a5, a4, 31
1:  mov     a2, a4
    mov     a3, a5
    retw
    .size   silica_rt_sup_op_error, . - silica_rt_sup_op_error

// silica_rt_sup_op_child(X0 = :restart_child's answer: the started child's identity, all ones for
// no child) -> the answer, or 0 (the error reply's child) for the -2 answer.
    .align  4
    .global silica_rt_sup_op_child
    .type   silica_rt_sup_op_child, @function
silica_rt_sup_op_child:
    entry   a1, 32
    movi    a6, -2
    bne     a2, a6, 1f
    movi    a6, -1
    bne     a3, a6, 1f
    movi    a2, 0
    movi    a3, 0
1:  retw
    .size   silica_rt_sup_op_child, . - silica_rt_sup_op_child

// silica_rt_sup_child_error(X0 = the child identity of :get_child's reply, the child field of the
// record silica_rt_supervisor_get_child_info answers: all ones when no live row holds the id;
// X1 = the error atom of the reply for a child that was found, :ok) -> X1, or :not_found
// (silica_rt_sup_not_found_atom, this build's :not_found or -1) for all ones (spec 15.4.8.3;
// sir_generator actor_calls build_supervisor_child_error_prim).
    .align  4
    .global silica_rt_sup_child_error
    .type   silica_rt_sup_child_error, @function
silica_rt_sup_child_error:
    entry   a1, 32
    movi    a6, -1
    bne     a2, a6, 1f
    bne     a3, a6, 1f
    movi    a6, silica_rt_sup_not_found_atom
    l32i    a4, a6, 0
    srai    a5, a4, 31
1:  mov     a2, a4
    mov     a3, a5
    retw
    .size   silica_rt_sup_child_error, . - silica_rt_sup_child_error

// silica_rt_supervisor_restart_child(X0 sup, X1 id) -> the restarted child (all ones when the id is
// unknown), or -2 when the running actor is a row child of this supervisor whose restart would stop
// its own row: its own id named or, under :one_for_all, any id a row bears (the group it is in is
// stopped and respawned). It would wait in silica_rt_supervisor_stop_child for an exit only it can
// complete (as terminate_child above); the lowering turns -2 into the error reply and nothing is
// stopped.
    .align  4
    .global silica_rt_supervisor_restart_child
    .type   silica_rt_supervisor_restart_child, @function
silica_rt_supervisor_restart_child:
    entry   a1, 48
    mov     a10, a2                     // X0 = the supervisor's reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_sup_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    mov     a7, a4
    mov     a10, a6
    call8   silica_rt_child_table_enter
    // the self check: the row of this supervisor whose child is the running actor, if any
    call8   silica_rt_current_actor
    beqz    a10, 4f
    mov     a4, a10
    l32i    a5, a6, ACB_SB
    beqz    a5, 4f
    l32i    a5, a5, SB_CT_HEAD
41: beqz    a5, 4f
    l32i    a8, a5, ROW_CHILD
    beq     a8, a4, 42f
    l32i    a5, a5, ROW_NEXT
    j       41b
42: l32i    a8, a5, ROW_ID               // its own id, or under :one_for_all any id a row bears
    beq     a8, a7, 7f
    l32i    a8, a6, ACB_SB
    l32i    a8, a8, SB_STRATEGY
    movi    a9, ATOM_ONE_FOR_ALL
    bne     a8, a9, 4f
    l32i    a5, a6, ACB_SB
    l32i    a5, a5, SB_CT_HEAD
43: beqz    a5, 4f
    l32i    a8, a5, ROW_ID
    beq     a8, a7, 7f
    l32i    a5, a5, ROW_NEXT
    j       43b
7:  movi    a2, -2
    movi    a3, -1
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
4:  mov     a10, a6
    call8   silica_rt_supervisor_drain_ingress
    // the row with this id, live or tombstoned
    l32i    a5, a6, ACB_SB
    beqz    a5, 9f
    l32i    a5, a5, SB_CT_HEAD
1:  beqz    a5, 9f
    l32i    a4, a5, ROW_ID
    beq     a4, a7, 2f
    l32i    a5, a5, ROW_NEXT
    j       1b
2:  l32i    a4, a6, ACB_SB
    l32i    a4, a4, SB_STRATEGY
    movi    a8, ATOM_ONE_FOR_ALL
    beq     a4, a8, 5f
    l32i    a4, a5, ROW_CHILD
    beqz    a4, 3f
    mov     a10, a6
    mov     a11, a5
    call8   silica_rt_supervisor_stop_child
3:  mov     a10, a5
    mov     a11, a6
    call8   silica_rt_supervisor_respawn_row  // §20.3.1: a taken name fails the supervisor, no child
    mov     a10, a5
    call8   silica_rt_row_child_ref     // the restarted child's identity (§15.1.4)
    mov     a2, a10
    mov     a3, a11
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
5:  // one_for_all: stop every live child, then respawn every row
    movi    a2, 0
    s32i    a2, a1, 0                   // [a1] the row with the id once respawned
    l32i    a3, a6, ACB_SB
    l32i    a3, a3, SB_CT_HEAD
51: beqz    a3, 52f
    l32i    a4, a3, ROW_CHILD
    beqz    a4, 511f
    mov     a10, a6
    mov     a11, a3
    call8   silica_rt_supervisor_stop_child
511: l32i   a3, a3, ROW_NEXT
    j       51b
52: l32i    a3, a6, ACB_SB
    l32i    a3, a3, SB_CT_HEAD
53: beqz    a3, 8f
    mov     a10, a3
    mov     a11, a6
    call8   silica_rt_supervisor_respawn_row
    bnez    a10, 8f
    l32i    a4, a3, ROW_ID
    bne     a4, a7, 531f
    s32i    a3, a1, 0
531: l32i   a3, a3, ROW_NEXT
    j       53b
8:  l32i    a10, a1, 0
    call8   silica_rt_row_child_ref     // the child's identity (§15.1.4), all ones for none
    mov     a2, a10
    mov     a3, a11
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
9:  movi    a2, -1
    movi    a3, -1
    mov     a10, a6
    call8   silica_rt_child_table_leave
    retw
    .size   silica_rt_supervisor_restart_child, . - silica_rt_supervisor_restart_child
