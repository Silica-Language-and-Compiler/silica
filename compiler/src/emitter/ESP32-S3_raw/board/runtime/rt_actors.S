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

// Actor runtime for the bare-metal ESP32-S3: the cooperative per-core scheduler of
// silica-specification.md §15.1.2 / §23.1.1, with the entry points the emitter's
// terms/prims/prims_actors.silica calls (the same `silica_rt_*` names as the Apple Silicon runtime
// in apple_silicon_mac/terms/prims/prims_actors_runtime_asm.silica, which is the reference for
// every observable behaviour here; the design is in design_documents/ports/esp32s3_xtensa_port.md
// §7 and the status in design_documents/ports/esp32s3_port_status.md).
//
// Model. There is no OS. Every context -- `main`, each actor, and one scheduler per core -- is a
// windowed-ABI machine stack plus an auxiliary (emitter `SP`) stack, and switches happen only where
// the specification allows: at a dispatch boundary (the behaviour returned) or where the running
// context suspends to wait (`call` awaiting its reply, `wait_for_exit`, an actor with an empty
// mailbox). Nothing is preempted. A core's scheduler dispatches only the actors pinned to it; an
// actor changes core only through migrate_actor (applied at its next dispatch boundary), so pinning
// is exclusive and hard (§15.1.2, OS-free). Fairness: an actor yields to its core's scheduler after
// every dispatch, so actors on one core take turns; ready queues per priority level
// (set_actor_priority, §22.10) pick the next actor, in the order the program's dispatch-order policy
// says (set_scheduler_policy, "Dispatch-order policies" below). Cross-core state (queues, status words,
// mailboxes) is guarded by one S32C1I spinlock, silica_rt_sched_lock, held only for a few
// instructions and never across a switch or a user call. The free lists (ACBs, message nodes)
// have their own lock, silica_rt_free_lock, taken inside the list routines: some
// callers hold the scheduler lock and some do not, and the list routines call nothing that locks.
//
// Two cores. Core 0 (the PRO cpu) boots the program; core 1 (the APP cpu) is started at start-up
// (rt_start.S silica_rt_start_windowed -> silica_rt_actors_start_cores -> silica_rt_start_app_cpu,
// once the actor runtime is initialised) and enters its scheduler from silica_rt_core1_main. The emitted code's caller-saved virtual registers and its auxiliary stack
// pointer live in a per-core block reached through THREADPTR (rt_start.S silica_rt_core_regs), so
// the two cores run emitted code at the same time without sharing a register home. The heap bump
// is a compare-and-swap (rt_heap.S) and the console has a lock (rt_console.S). NCORES_RUN below is
// how many cores the runtime uses: 2, or 1 to diagnose a two-core problem on one core.
//
// Context switch. silica_rt_ctx_switch spills every live register window above its own to the
// stacks they belong to (the SPILL_ALL_WINDOWS trick: touch a high register in each rotation and
// let the overflow exception spill it), then saves a0 (return address + window increment), a1 and
// the emitter SP and loads the other context's. A context is first entered through a fabricated
// pair of frames at the top of its stack that makes RETW land in a trampoline with the ACB in a2.
// Emitted code keeps its caller-saved virtual registers (X3-X8, D0-D7) in this core's register
// block (THREADPTR); a switch happens only inside a runtime call, which the emitter treats as
// clobbering them, so nothing else needs saving.
//
// Stacks (spec §15.1.2.2, actor_memory_budget_plan.md item F). An actor's machine stack and its
// auxiliary (emitter SP) stack are each a chain of heap chunks that starts small, grows on demand
// without limit and is released at the dispatch boundary by the actor's stack_policy algorithm, as
// on the hosted targets; the board has no demand paging, so growth takes chunks from the heap
// ("Growable stacks" below). An actor holds no chunk until its first dispatch, and from then on only
// what its release algorithm keeps: none while idle under :release_on_return. One that holds none takes
// first chunks from the heap at its next dispatch. Every chunk ends in a 64-byte guard band watched by one of the two
// Xtensa data breakpoints, re-armed at every switch and every chunk change for the context that is
// about to run (main's two fixed stacks included); the breakpoints watch stores only, so emitted
// code also compares its stack pointers against the running context's limits in this core's
// register block (VRG_MLIMIT at every prologue: the chunk's band top plus _silica_rt_depth_reserve,
// the deepest runtime chain emitted code can call, which tools/main_stack_bound.py measures per
// image; VRG_ALIMIT at every auxiliary reservation) and, below a limit, calls the growth entry
// points. In main, whose stacks are sized per image by the same tool (_silica_main_stack_size,
// _silica_main_aux_size in silica_esp32s3.ld) and never grow, a limit crossed is a store into the
// band on purpose, the same debug exception as a real overflow: a fatal fault. A lowered
// reservation (stack_policy reserve > 0) caps the room an actor's chunks give its frames and slabs
// together (silica_rt_chain_room: chunk headers, bands and the runtime reserve not counted); reaching it
// ends the actor with (:explicit, :reservation_exceeded), tag 4, by the same store. get_actor_memory_usage
// reports the chunks held and the most ever held. A released chunk goes straight back to the heap;
// freed ACBs and message nodes go on free lists.
//
// Composite state (actor_memory_budget_plan.md item B). The emitted behaviour epilogue moves a
// composite reply and a changed composite state into fresh heap blocks and calls
// silica_rt_state_adopt once the state is installed, so ACB_STATE_OWNED marks a state block the
// actor must give back when it ends (silica_rt_actor_exit, the one exit path every end takes); the
// previous state goes through rt_heap.S silica_rt_state_release. A record or tuple message is a
// heap copy the sender made (MSG_PAYLOAD_OWNED, X2 of send/cast/call); the receiver drops it once
// its behaviour returned, unless that behaviour packed it into the new state.
//
// Layouts (32-bit words unless a width is given; the two 8-byte slots the emitted code reads
// keep a zero high word). The ACB is what every actor costs at rest (actor_memory_budget_plan.md
// item I): 152 bytes (ACB_SIZE), the fields a plain actor needs. Everything supervision needs -- the ingress
// queue, the start trampoline, the strategy and restart accounting, the child table and its
// users/pending words -- lives in a supervision block (SB, 64 B) that only a supervisor gets: one
// is allocated by spawn for an actor started with a trampoline, and on demand by the ingress
// enqueue for an actor that is made a parent some other way (add_child), so a worker never
// carries it. The 32-byte usage ring of :track_recent_peak is a block of its own, allocated by
// spawn for that algorithm only. Both go back with the ACB (silica_rt_free_acb). Small fields are
// bytes (l8ui/s8i; a byte store on the data bus is a single write) and atom-sized ones
// halfwords; the target core is kept as core + 1 so 0 means none.
//   ACB (152 B)   0 state(8)  8 behaviour(8)
//                 16 status(b)  17 core(b)  18 target_core + 1 (b; 0 none)  19 kind (b: 0 actor,
//                    1 main, 2 scheduler)  20 priority(b)  21 alive(b)  22 device flag (b; 1:
//                    started by spawn_device, silica_rt_actor_mark_device)  23 state owned (b; the
//                    state block is the actor's, freed at its end)
//                 24 exit reason tag(b)  25 fault EXCCAUSE+1 (b; 0: no CPU exception captured)
//                 26 exit reason atom(h; under tag 2 a language error's detail code for the report's
//                    reason line: 0 none, 1 division by zero, 2 no case arm matched)
//                 28 agent_type atom(h)  30 registered name+1 (h; 0 none)
//                 32/36 mailbox head/tail  40 ready link (the free-list link once the ACB is freed)
//                 44/48 machine chunk chain: first chunk / current chunk  52/56 the same, auxiliary
//                 60/64/68 saved a0/a1/vsp (a1 0: no context, the next dispatch enters the loop afresh)
//                 72 supervisor  76 child row  80 supervision block (0: a plain actor)
//                 84 active call node  88 policy word ((reserve rounded to 16) | algorithm; the
//                    lowered reservation is its top bits, ACB_RESERVE_LD)  92 wait node
//                 96 usage ring (:track_recent_peak only, else 0): 32 bytes, one per past dispatch,
//                    machine peak (low nibble) and auxiliary peak (high nibble), saturated at 15
//                 100 system-timer stamp of the last dispatch boundary (:release_when_idle)
//                 104 fault EPC1  108 fault EXCVADDR
//                 112 next ACB in the chain of every ACB ever allocated (silica_rt_acb_all; the
//                     exit diagnostic's walk over live actors' stacks)
//                 116 this dispatch's peak chunk indices (machine bits 0-7, auxiliary 8-15) and the
//                     ring index (16-23)  120/124 most machine / auxiliary chunk bytes ever held
//                 128/132 identity (§15.1.4: child number, position; what every reference to the
//                     actor is)  136/140 spawner record (position + 1, next child number)
//                 144 deferred-free block (0 none): the fresh record results this dispatch's emitted
//                     code proved die with it (silica_rt_defer_free, freed at the dispatch end)
//                 148 (pad, keeps the ACB a multiple of 8)
// (Bytes 128..143 hold the identity and spawner record, added 2026-10-12 when actor references became
// identities; see "Actor identity" below. The ACB was 128 B before that.)
//   SB (64 B)     0/4/8 ingress head/tail/depth  12 spawn waiter  16 sync_failure_reported
//                 20 trampoline  24 trampoline ran  28 strategy  32 allowed restarts
//                 36 time frame  40 restart count  44 window start
//                 48/52 child table head/len
//                 56 child-table users: contexts holding this supervisor's rows outside the
//                    scheduler lock (rt_supervisors.S silica_rt_child_table_enter / _leave)
//                 60 child-table pending: 1 free the rows, 2 recycle the ACB, both done by the
//                    last user to leave (a supervisor that ended while its table was in use)
//   message node (48 B)  0 next  4 kind (0 cast/send, 1 call, 2 exit notice)  8 payload(8)
//                 16 reply set  20 caller ACB  24 reply(8)  32 ingress kind (0 payload ptr, 1 inline)
//                 36 payload owned (a record/tuple copy the sender made; dropped after dispatch)
//   core block (64 B)  0/4/8 ready heads (high, normal, low)  12/16/20 tails  24 current context
//                 28 scheduler pseudo-ACB  32 busy  36 id  40/44/48 queued actors per ready queue
//                 52/56 weighted-fair tier being served and its remaining credit
//   failure payload (48 B, heap)  0 child  8 reason tag  16 reason atom  24 agent type (8-byte slots)
//     32 holds-its-actor word  40 the ended child's identity (8 B; the exit report, spec §15.4.10.5)
//
// Result and status conventions follow the reference: spawn -> the actor's identity (the
// actor_ref), cast -> 1, or 0 when the target has ended or is unknown, send -> 0, call -> the reply (an
// ended or unknown target raises actor_not_found: send and call; so does a call whose target ends before
// replying), remove_actor / kill_abnormal /
// link / unlink / demonitor / register -> 0, monitor -> a new monitor reference, migrate_actor -> 0 :ok, 1
// :invalid_target, 2 :actor_not_found, 3 :migration_blocked (the emitter maps the code to the
// program's atom indices). wait_for_exit (spec §15.1.2.5) returns to main the int64 value of the
// first cast_exit request, or 0 when the console's receive side delivers a line reading "exit"
// (rt_console.S); main then continues, and the program ends when main returns (rt_start.S, main's
// result as the status); an idle program waits. cast_exit -> 1 when its request was recorded, 0
// when an earlier one was (the first wins). Atoms the runtime names
// itself are the fixed prefix every executable's atom table starts with (atoms/atom_table.silica
// seed_actor_runtime_atoms): :efficiency 0, :performance 1, :ok 2, :normal 3, :language_error 4,
// :memory_fault 5, :explicit 6, :unknown 7, :insert 15, :lookup 16, :delete 17, :found 18,
// :not_found 19, :unknown_op 20.

#define ACB_STATE        0
#define ACB_BEH          8
#define ACB_CONV         12     // the behaviour's high word (always 0 here) holds its calling convention
                                // (spec §16.2.6.4): 0 not checked, 1 call-only, 2 cast-only
#define ACB_STATUS       16     // byte
#define ACB_CORE         17     // byte
#define ACB_TARGET       18     // byte: target core + 1, 0 none
#define ACB_KIND         19     // byte
#define ACB_PRIO         20     // byte
#define ACB_ALIVE        21     // byte
#define ACB_DEVICE       22     // byte
#define ACB_ON_CPU       23     // byte: 1 from its dispatch until its core's switch back completes (the
                                //   context is saved only then): end/migrate leave it to that core
                                //   (silica_rt_sched_loop). The byte was ACB_STATE_OWNED, unused.
#define ACB_REASON_TAG   24     // byte
#define ACB_FAULT_CAUSE  25     // byte: EXCCAUSE + 1
#define ACB_REASON_ATOM  26     // halfword
#define ACB_AGENT        28     // halfword
#define ACB_REG_NAME     30     // halfword: atom + 1, 0 none
#define ACB_MB_HEAD      32
#define ACB_MB_TAIL      36
#define ACB_NEXT_READY   40
#define ACB_FREE_NEXT    40
#define ACB_MCHAIN       44
#define ACB_MCUR         48
#define ACB_ACHAIN       52
#define ACB_ACUR         56
#define ACB_CTX_A0       60
#define ACB_CTX_A1       64
#define ACB_CTX_VSP      68
#define ACB_SUP          72
#define ACB_ROW          76
#define ACB_SB           80
#define ACB_ACTIVE_CALL  84
#define ACB_POLICY       88
#define ACB_WAIT_NODE    92
#define ACB_RING         96
#define ACB_LAST_MSG     100
#define ACB_FAULT_EPC    104
#define ACB_FAULT_VADDR  108
#define ACB_ALL_NEXT     112
#define ACB_PEAK         116
#define ACB_HW_M         120
#define ACB_HW_A         124
#define ACB_ID           128    // the actor's identity (spec §15.1.4): child number, then position
#define ACB_SPOS         136    // its spawner record: position + 1 (0 none yet)
#define ACB_SNEXT        140    //   and the next child number it gives (a row child's is in its row)
// Chunk 15 (chunk15_stack_memory_design.md §2.6, §4; rt_state.S): the state chain and what the
// behaviour epilogue records for the dispatch end. The first five are 8-byte slots emitted code writes
// (terms/prims/prims_actors.silica acb_sdesc .. acb_slogn: the low word is the value).
#define ACB_SDESC        144    // the new state's root-word descriptor (0: a scalar or undescribed state)
#define ACB_SOLD         148    // the state chain a dispatch end is replacing (rt_state.S), 0 otherwise; the high word of ACB_SDESC
#define ACB_SFLAGS       152    // the state-release proof flag: 0 unproven, 1 proven, 2 proven + drain the log
#define ACB_SRETAIN      160    // 1: the dispatch's message buffer is kept (an undescribed word may point into it)
#define ACB_RSLOT        168    // the result slot the dispatch passed in X2 (the epilogue's "is this the dispatch's result")
#define ACB_SLOGN        176    // the release log's entry count
#define ACB_HALVES       180    // the actor's monitor and link halves, nodes of its state chain ("Monitors ... and
                                //   links" below); the high word of ACB_SLOGN, which no count reaches
#define ACB_SCHAIN       184    // the state chain's first chunk (rt_state.S)
#define ACB_SCUR         188    // its current chunk
#define ACB_SLOG         192    // the release log block
#define ACB_SBYTES       196    // state bytes live
#define ACB_SPOLICY      200    // the state policy (bits 4-5 of the spawn's policy word) and the compaction request (bit 8)
#define ACB_CTX_FLOOR    204    // the frame floor (VRG_FLOOR) of the parked context
#define ACB_SIZE         208
#define BP_DEPTH         16     // a cast's back-pressure (silica_rt_cast_backpressure): queue depth,
#define BP_WAIT_TICKS    3200000  // and the longest wait per cast: 200 ms of the 16 MHz system timer
#define ROW_SPOS         96     // rt_supervisors.S: a row child's spawner record, kept across restarts

#define SB_IN_HEAD       0
#define SB_IN_TAIL       4
#define SB_IN_DEPTH      8
#define SB_SPAWN_WAITER  12
#define SB_SYNC_REPORTED 16
#define SB_TRAMP         20
#define SB_TRAMP_RAN     24     // the start's state and the ACB's holders (TR_*, below)
#define SB_STRATEGY      28
#define SB_ALLOWED       32
#define SB_TIMEFRAME     36
#define SB_RESTARTS      40
#define SB_WINDOW        44
#define SB_CT_HEAD       48
// SB_TRAMP_RAN bits. A supervisor's ACB is recycled exactly once, by the last of its holders:
// its own end (silica_rt_free_acb, from the scheduler's recycle), its spawner (TR_SPAWNER, from
// spawn until the spawner has the reference in hand -- for a row child, until the row holds it,
// rt_supervisors.S by_flavor) and, for one that ended inside its start trampoline, its exit notice
// (TR_NOTICE, until a supervisor has handled it: maybe_restart matches the row by this reference,
// so no new actor may take the ACB first). TR_OWN_DONE: it ended and was left to its last holder
// (silica_rt_tramp_release).
#define TR_RAN           1      // the start trampoline returned
#define TR_SPAWNER       2
#define TR_NOTICE        4
#define TR_OWN_DONE      8
#define TR_OWN_DONE_BIT  3
#define TR_INIT_DEAD     0x100  // it ended inside its start trampoline (its init failed)
#define TR_INIT_DEAD_BIT 8
#define SB_CT_LEN        52
#define SB_CT_USERS      56
#define SB_CT_PENDING    60
#define SB_SINK          64     // the report sink's identity (8 B; spec §15.4.10.5), 0 none
#define SB_BUF_READERS   72     // spawns of a row under way that read a row's spec buffer (rt_supervisors.S)
#define SB_BUF_RETIRED   76     // spec buffers replaced while such a spawn was under way: 8-byte nodes (next, block)
#define SB_SIZE          80
#define RING_SIZE        32

// \rd = the actor's lowered reservation (0 default): the policy word without its algorithm nibble.
.macro ACB_RESERVE_LD rd, acb, rt
    l32i    \rd, \acb, ACB_POLICY
    movi    \rt, -64                   // bits 0-3 the algorithm, 4-5 the state policy (decision 40)
    and     \rd, \rd, \rt
.endm

#define ST_IDLE          0
#define ST_READY         1
#define ST_RUNNING       2
#define ST_SUSPENDED     3
#define ST_DEAD          4
#define ST_WAITQ         5
#define ST_FAULTED       6
#define ST_WAIT_INGRESS  7
#define ST_BOUNDARY      8      // the dispatch returned: the scheduler releases, then parks or re-queues

#define KIND_ACTOR       0
#define KIND_MAIN        1
#define KIND_SCHED       2

#define MSG_NEXT         0
#define MSG_KIND         4
#define MSG_PAYLOAD      8
#define MSG_REPLY_SET    16
#define MSG_CALLER       20
#define MSG_REPLY        24
#define MSG_INGRESS_KIND 32
#define MSG_CALL_FLAGS   32     // a call node (kind 1): call_with_timeout's flags (CF_*). The word is
                                //   MSG_INGRESS_KIND's, which only ingress and exit-notice nodes read. Zero
                                //   for call(); once the node can be seen, written only under the
                                //   scheduler lock (CF_TIMER's clear is also read without it, below)
#define MSG_PAYLOAD_OWNED 36    // 1: the payload lies in the node's mailbox buffer (freed with it), 2: a report
#define MSG_BUF_BLOCK    40     // the mailbox buffer (chunk 15 phase 4a: rt_state.S silica_rt_message_buffer)
#define MSG_BUF_BYTES    44
#define MSG_PARK_SP      48     // a call node (design §5.3): the caller's SP, floor and auxiliary chunk as
#define MSG_PARK_FLOOR   52     // it parked (written before the node is enqueued); the replier places the
#define MSG_PARK_CHUNK   56     // reply from them and writes back the SP, floor and chunk the caller resumes with
#define MSG_PLACING      60     // a call node: 1 while the replier copies the reply into the caller's chunks
                                //   (silica_rt_reply_claim_caller .. silica_rt_reply_place's end); the
                                //   caller's exit path waits for 0 before its chunks go back
#define MSG_HANDLER      60     // any other node: 0, or the routine of a runtime node (monitors and links): the
                                //   scheduler calls it at the actor's boundary (a queued call node holds 0 here)
#define MSG_SIZE         64
// call_with_timeout (spec §16.1.1.2; "Calls with a time limit" below). MSG_REPLY_SET is 0 waiting,
// 1 replied, 2 the target ended, 3 the caller gave up (the node is then the target's to free: its
// dispatch end or its exit path frees it, and nothing wakes or places a reply into the caller).
#define CF_TIMED         1      // a call_with_timeout node
#define CF_CLAIMED       2      // a replier claimed the caller (silica_rt_reply_claim_caller): its reply
#define CF_CLAIMED_BIT   1      //   is being copied, or was, into the caller's chunks: no giving up now
#define CF_FIRED         4      // the limit's timer fired while no reply was set
#define CF_FIRED_BIT     2
#define CF_TIMER         8      // the limit's timer record still names the node (cleared by its fire, as
#define CF_TIMER_BIT     3      //   the fire's last touch of the node)
#define REPLY_ABANDONED  3

#define CORE_RQ_HEAD     0
#define CORE_RQ_TAIL     12
#define CORE_CURRENT     24
#define CORE_SCHED       28
#define CORE_BUSY        32
#define CORE_ID          36
#define CORE_RQ_LEN      40
#define CORE_WF_TIER     52
#define CORE_WF_CREDIT   56
#define CORE_ASLEEP      60     // guest of ESP-IDF only: 1 while this core's scheduler task is blocked with nothing ready
#define CORE_SIZE        64
#define NCORES_MAX       2

// Dispatch-order policies (set_scheduler_policy; design_documents/ports/esp32s3_xtensa_port.md §8.10).
// One policy is in force for the whole program and every core applies it to its own ready queues;
// it decides only which READY actor of a core runs next -- never when a running one stops (nothing
// preempts between the yield points of §15.1.2) and never which core an actor is on.
//   PRIORITY_FIFO   the default: the head of the highest-priority non-empty queue.
//   ROUND_ROBIN     one flat queue: every push lands in the normal queue, whatever the actor's
//                   priority, so ready actors run in strict arrival order.
//   WEIGHTED_FAIR   deficit round robin over the three priority tiers with a unit cost per dispatch:
//                   the tier being served runs its head while it has credit and actors, then the
//                   next tier starts with a fresh quantum; an empty tier forfeits its quantum (DRR
//                   zeroes the deficit of an idle queue). Quanta: high 4, normal 2, low 1 -- the
//                   weight classes; the shares are per tier, FIFO within a tier.
//   LOTTERY         Waldspurger-Weihl lottery: a tier holds weight x (actors queued in it) tickets
//                   with the same weights, a xorshift32 draw picks the tier in proportion to its
//                   tickets and the tier's head runs. Choosing the tier and then its head keeps a
//                   pick O(1); FIFO within the tier gives every actor of a tier the same turns, so
//                   an actor's expected share is its ticket share.
// A policy change takes effect at the next push or pop on every core and leaves queued actors where
// they are: a switch to ROUND_ROBIN drains what already waits in the high and low queues in the old
// order first, a switch away from it treats what waits in the flat queue as normal until each
// actor's next push. Only the queue chosen at push and at pop depends on the policy.
#define POLICY_PRIORITY_FIFO 0
#define POLICY_ROUND_ROBIN   1
#define POLICY_WEIGHTED_FAIR 2
#define POLICY_LOTTERY       3
#define POLICY_COUNT         4
#define WEIGHT_HIGH          4
#define WEIGHT_NORMAL        2
#define WEIGHT_LOW           1

// Stack chunks (actor_memory_budget_plan.md item F). Chunk block, 64-byte aligned, from
// silica_rt_alloc_stack (the heap): [0, 64) this header, [64, 128) the guard band the data breakpoint
// watches, [128, size) frames or slabs, filled downward from the top.
#define CH_NEXT          0      // the chunk above in the chain (0 at the chain's end)
#define CH_PREV          4      // the chunk below (0 for the first)
#define CH_SIZE          8      // block bytes, header included
#define CH_RET           12     // machine: the entering frame's real a0; auxiliary: SP before the entering reservation
#define CH_LIMIT         16     // what emitted code compares against: band top (+ the runtime reserve, machine)
#define CH_TOP           20     // base + size
#define CH_BAND          24     // base + 64
#define CH_INDEX         28     // position in the chain, 1 for the first
#define CH_MIRROR        32     // auxiliary: bytes at the chunk's top that mirror the chunk below (below)
#define CH_HEADER        64
#define CH_USABLE_OFF    128    // header + band
// Sizes, from the use measured under item E: a replying behaviour needs 300-800 bytes of machine
// stack including the loop's 256 above it, and under 160 of auxiliary, so the first chunks hold
// the common actor without growing (2 KB holds ~1.1 KB of frames once the runtime reserve, header
// and band are taken; 512 holds 384 of slabs). A later chunk doubles its predecessor up to the
// cap, or holds the frame or slab that needs it plus headroom, whichever is larger
// (silica_rt_chunk_size); a wide supervisor init (~6 KB) takes one chunk of its own size.
#define MCHUNK_FIRST       2048
#define ACHUNK_FIRST       512
#define MCHUNK_CAP         16384
#define ACHUNK_CAP         4096
#define MCHUNK_HEADROOM    1024
#define ACHUNK_HEADROOM    256
// An auxiliary chunk entered by growth starts with a copy of the top of the stack it leaves: up to
// AUX_MIRROR_MAX bytes (plus up to 15 to keep the SP's 16-byte phase) from the SP before the
// growing reservation upward. Emitted code addresses earlier slots SP-relative across separate
// reservations (arguments pushed one by one and then read at [SP, #16*i], a parked operand read
// past a tuple), so a reservation that grows must leave those slots at the same offsets above the
// new SP; a release into the mirror continues at the same offset above the kept SP. Emitted code
// writes only the slots of its latest reservation, so the mirror is read-only and is not copied
// back. The largest such offset in emitted code is ~100 bytes (2026-10-11 scan).
#define AUX_MIRROR_MAX     512
#define MCHUNK_LOWERED_MIN 768  // first chunks under a lowered reservation: at least these
#define ACHUNK_LOWERED_MIN 256
#define IDLE_RELEASE_TICKS 16000000   // :release_when_idle: one second of the 16 MHz system timer
#define IDLE_SCAN_TICKS    4000000    // a core scans its idle actors at most every quarter second
#define SCHED_STACK_SIZE      4096
// What a checked copier frame (rt_state.S CHECKED_FRAME) must find between its SP and the lowest byte of
// a stack that cannot grow (main's machine stack above its band, a core's scheduler stack) to run where
// it is (silica_rt_stack_can_grow). The larger of two chains, plus the 16 bytes under the deepest SP that
// a window spill writes (the caller's a0-a3; rt_vectors.S), rounded up to a multiple of 32:
//   one level's own calls: rt_place, silica_rt_state_alloc, silica_rt_state_chain_init, rt_schunk_new,
//     silica_rt_alloc_or_null, silica_rt_heap_take, silica_rt_pools_to_heap, silica_rt_free,
//     silica_rt_zero_block, 9 frames of 32 = 288 (the measure's deepest, through rt_tab_put, is 272);
//   the next level's refusal: rt_sc_fields (32) + rt_sc_val (80) down to its checked frame, then
//     silica_rt_stack_fixed_exhausted (32) + an abort entry (32) = 176 (its silica_rt_stack_can_grow
//     call, 32, is shallower).
// 288 + 16 = 304 -> 320. The runtime enables no interrupt, and a level-3 handler of foreign code runs
// on a stack of its own (rt_vectors.S), so no interrupt frame is added.
#define STACK_FIXED_ROOM      320
// The registries are sized per image: silica_registry_slots (emitted into __silica_runtime.sams by
// emitter_core.silica) is the build's atom count, one slot per atom (spec §4.1.7: atoms are fixed when
// the program is built, so the tables never overflow). The same word tells an atom from an ACB address
// in the keyed forms: ACBs live at 0x3FC8_8000 and above. REGISTRY_SLOTS loads it into a register.
.macro REGISTRY_SLOTS r
    movi    \r, silica_registry_slots
    l32i    \r, \r, 0
.endm

// Weak defaults for the words above, for images with no compiler-emitted runtime unit (the
// hand-written asm_* board apps): no registry slots, and -1 (no such atom) for every atom word. The
// emitted .rodata.silica_registry definitions are strong and override these; nothing then refers to
// this section and --gc-sections drops it, so a Silica image is unchanged.
    .section .rodata.silica_registry_default, "a"
    .align  4
    .weak   silica_registry_slots
silica_registry_slots:
    .word   0
    .weak   silica_registry_atom_name_taken
silica_registry_atom_name_taken:
    .word   -1
    .weak   silica_registry_atom_already_registered
silica_registry_atom_already_registered:
    .word   -1
    .weak   silica_registry_atom_actor_not_found
silica_registry_atom_actor_not_found:
    .word   -1
    .weak   silica_registry_atom_duplicate_child_id
silica_registry_atom_duplicate_child_id:
    .word   -1
    .weak   silica_registry_atom_identity_exhausted
silica_registry_atom_identity_exhausted:
    .word   -1
    .weak   silica_registry_atom_shutdown
silica_registry_atom_shutdown:
    .word   -1
    .weak   silica_registry_atom_killed
silica_registry_atom_killed:
    .word   -1
    .weak   silica_registry_atom_ingress_full
silica_registry_atom_ingress_full:
    .word   -1
    // (:explicit, :reservation_exceeded) for a stack-guard hit (silica_rt_actor_fault_hook); -1 in a
    // hand-written image, so the report's reason line prints :unknown there
    .weak   silica_registry_atom_reservation_exceeded
silica_registry_atom_reservation_exceeded:
    .word   -1
    .weak   silica_registry_atom_out_of_memory
silica_registry_atom_out_of_memory:
    .word   -1
    .weak   silica_registry_atom_state_too_large
silica_registry_atom_state_too_large:
    .word   -1
    .weak   silica_registry_atom_stack_reserve_failed
silica_registry_atom_stack_reserve_failed:
    .word   -1
    .weak   silica_registry_atom_restart_breach
silica_registry_atom_restart_breach:
    .word   -1
    .weak   silica_registry_atom_buf_bounds
silica_registry_atom_buf_bounds:
    .word   -1
    .weak   silica_registry_atom_buf_invalid
silica_registry_atom_buf_invalid:
    .word   -1
    .weak   silica_registry_atom_list_index
silica_registry_atom_list_index:
    .word   -1
    .weak   silica_registry_atom_arithmetic_overflow
silica_registry_atom_arithmetic_overflow:
    .word   -1
    .weak   silica_rt_reply_tag
silica_rt_reply_tag:
    .word   -1
    .weak   silica_rt_no_reply_tag
silica_rt_no_reply_tag:
    .word   -1
    // call_supervisor's error reply for a supervisor operation a row child aimed at its own row
    // (rt_supervisors.S silica_rt_sup_op_tag): this build's :error (-1 when the program never
    // spells it) and :language_error (4, fixed in every build: the prefix above).
    .weak   silica_rt_sup_error_tag
silica_rt_sup_error_tag:
    .word   -1
    .weak   silica_rt_sup_self_error_atom
silica_rt_sup_self_error_atom:
    .word   4
    // :terminate_actor's error reply when no live row holds the reference (rt_supervisors.S
    // silica_rt_sup_op_error): this build's :not_found (-1 when the program never spells it).
    .weak   silica_rt_sup_not_found_atom
silica_rt_sup_not_found_atom:
    .word   -1
    // the program's atom names for the failure report's reason line (emitter_core
    // xt_runtime_registry_words): none in a hand-written image, so (:explicit, atom) prints :unknown
    .weak   silica_rt_atom_name_count
silica_rt_atom_name_count:
    .word   0
    .weak   silica_rt_atom_names
silica_rt_atom_names:
    .word   0
    .text
#define INGRESS_LIMIT         1024

#define ATOM_EFFICIENCY  0
#define ATOM_PERFORMANCE 1
#define ATOM_OK          2
#define ATOM_NORMAL      3
#define ATOM_LANGUAGE_ERROR 4
#define ATOM_MEMORY_FAULT 5
#define ATOM_EXPLICIT    6
#define ATOM_UNKNOWN     7
#define ATOM_INSERT      15
#define ATOM_LOOKUP      16
#define ATOM_DELETE      17
#define ATOM_FOUND       18
#define ATOM_NOT_FOUND   19
#define ATOM_UNKNOWN_OP  20

#define DBREAKC_STORE_64 0x80000000

// Cores the runtime runs on (1 or NCORES_MAX). With 1, core 1 is never started and every actor is
// pinned to core 0, as before core 1 ran.
#ifndef NCORES_RUN        // the image builder may set it (BOARD_ASFLAGS=-DNCORES_RUN=1)
#define NCORES_RUN       2
#endif

// The emitted code's per-core register block (rt_start.S silica_rt_core_regs, the same offsets):
// the auxiliary stack pointer (shared/xt_vr.silica vr_vsp_off), the limits emitted code compares
// against, and the running context's current chunks.
#define VRG_VSP          112
#define VRG_MLIMIT       116    // machine-stack limit for emitted prologues
#define VRG_ALIMIT       120    // auxiliary-stack limit for emitted SP reservations
#define VRG_ATOP         124    // auxiliary chunk top: a release reaching it pops the chunk (~0: nothing to pop)
#define VRG_MCHUNK       128    // the running context's current machine chunk
#define VRG_ACHUNK       132    // ... and auxiliary chunk
#define VRG_ARG          136    // an emitted reservation's size, for silica_rt_aux_grow
#define VRG_FLOOR        140    // the running frame's floor (chunk 15: rt_frame.S; shared/xt_frame.silica)
#define VRG_CCB          144    // the copier's control block of this core (rt_state.S)
#define VRG_FFI          148    // 1 while a foreign call runs on this core (rt_ffi.S): a fault is :foreign_fault
#define VRG_WLHEAD       152    // the running context's write log (rt_frame.S "The write log"): its first entry
#define VRG_WLOWNER      156    //   and its owner; both go with the context at a switch (silica_rt_ctx_switch)

// ---------------------------------------------------------------------------------------------
// Macros

// Spill every live register window except the current one to the stacks they belong to (Zephyr /
// ESP-IDF xt_asm_utils.h SPILL_ALL_WINDOWS for 64 address registers): writing a high register of a
// rotated window that another frame owns raises the overflow exception that spills it. Sixteen
// rotations bring WINDOWBASE back to where it started; a0-a3 of this window are untouched.
.macro SPILL_ALL_WINDOWS
    and     a12, a12, a12
    rotw    3
    and     a12, a12, a12
    rotw    3
    and     a12, a12, a12
    rotw    3
    and     a12, a12, a12
    rotw    3
    and     a12, a12, a12
    rotw    4
.endm

// The scheduler lock: S32C1I compare-and-swap on one word. \ra and \rb are scratch. The word is 0
// when free, else the owning core's id + 1 (as the console lock), so a fault raised while this
// core holds it can be told apart from the other core holding it (silica_rt_actor_fault_hook).
.macro SCHED_LOCK ra, rb
    movi    \ra, silica_rt_sched_lock
.Lsched_lock_spin\@:
    movi    \rb, 0
    wsr     \rb, scompare1
    THIS_CORE \rb
    addi    \rb, \rb, 1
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

// The free-list lock: the same shape. Never taken while the scheduler lock is wanted afterwards
// (the list routines are leaves), so holding the scheduler lock around a list call is fine.
.macro FREE_LOCK ra, rb
    movi    \ra, silica_rt_free_lock
.Lfree_lock_spin\@:
    movi    \rb, 0
    wsr     \rb, scompare1
    movi    \rb, 1
    s32c1i  \rb, \ra, 0
    bnez    \rb, .Lfree_lock_spin\@
.endm

.macro FREE_UNLOCK ra, rb
    memw
    movi    \ra, silica_rt_free_lock
    movi    \rb, 0
    s32i    \rb, \ra, 0
    memw
.endm

// The registry lock: the same shape as the scheduler lock (owner core id + 1). Every read and write
// of a registry slot is made under it, and so is the exit path's sweep of an ending actor's names,
// so a slot read under it never names a control block that has passed that sweep (and so has not
// been recycled). The sections are leaves: no other lock is taken while it is held.
.macro REG_LOCK ra, rb
    movi    \ra, silica_rt_registry_lock
.Lreg_lock_spin\@:
    movi    \rb, 0
    wsr     \rb, scompare1
    THIS_CORE \rb
    addi    \rb, \rb, 1
    s32c1i  \rb, \ra, 0
    bnez    \rb, .Lreg_lock_spin\@
.endm

.macro REG_UNLOCK ra, rb
    memw
    movi    \ra, silica_rt_registry_lock
    movi    \rb, 0
    s32i    \rb, \ra, 0
    memw
.endm

// \r = this core's id (0 or 1) from PRID (0xCDCD on the PRO cpu, 0xABAB on the APP cpu: bit 13).
.macro THIS_CORE r
    rsr     \r, prid
    extui   \r, \r, 13, 1
.endm

// \r = this core's core block. \t scratch.
.macro THIS_CORE_BLOCK r, t
    THIS_CORE \r
    slli    \r, \r, 6
    movi    \t, silica_rt_cores
    add     \r, \r, \t
.endm

// ---------------------------------------------------------------------------------------------
// Data

    .section .bss.silica_rt_actors, "aw", @nobits
    .balign 16
    .global silica_rt_cores
silica_rt_cores:
    .space  CORE_SIZE * NCORES_MAX
    .global silica_rt_main_acb
silica_rt_main_acb:
    .space  ACB_SIZE
silica_rt_sched_acbs:
    .space  ACB_SIZE * NCORES_MAX
    .balign 64
silica_rt_sched_stacks:
    .space  SCHED_STACK_SIZE * NCORES_MAX
    .global silica_rt_sched_lock
silica_rt_sched_lock:
    .space  4
silica_rt_free_lock:
    .space  4
silica_rt_registry_lock:                // the three registry tables (REG_LOCK)
    .space  4
silica_rt_core1_boot_acb:               // core 1's boot context: saved by its first switch, never resumed
    .space  ACB_SIZE
silica_rt_actors_ready:
    .space  4
silica_rt_acb_all:                         // every ACB ever allocated (ACB_ALL_NEXT), never unlinked
    .space  4
silica_rt_actor_hw:                        // most chunk bytes held by ended actors / supervisors:
    .space  16                             //   [0] actor machine [4] actor aux [8] sup machine [12] sup aux
    .global silica_rt_main_mchunk
silica_rt_main_mchunk:                     // main's fixed stacks described as chunks (the switch and the
    .space  CH_HEADER                      // growth entries read limits, bands and tops from them)
    .global silica_rt_main_achunk
silica_rt_main_achunk:
    .space  CH_HEADER
silica_rt_idle_scan_at:                    // per core: system-timer stamp of its last :release_when_idle scan
    .space  4 * NCORES_MAX
silica_rt_cores_started:
    .space  4
    .global silica_rt_ncores
silica_rt_ncores:
    .space  4
    .global silica_rt_sched_policy
silica_rt_sched_policy:                 // POLICY_* in force; zero = PRIORITY_FIFO
    .space  4
silica_rt_lottery_state:                // xorshift32 state, seeded from CCOUNT at the first draw
    .space  4
silica_rt_next_core:
    .space  4
silica_rt_acb_free:
    .space  4
silica_rt_node_free:
    .space  4
silica_rt_dead_acb:                     // what a spawn returns for an actor that ended in its start
    .space  ACB_SIZE                    // (silica_rt_spawn_common): never alive, never recycled
    .global silica_rt_wait_root_acb
silica_rt_wait_root_acb:
    .space  4
    .global silica_rt_exit_request
silica_rt_exit_request:                 // §15.1.2.5: the first cast_exit's int64 value (low word, high word)
    .space  8
    .global silica_rt_exit_flag
silica_rt_exit_flag:                    // 0 no request yet, 1 once one is recorded (any value is legal)
    .space  4
    .global silica_pid_registry_ref
silica_pid_registry_ref:
    .space  8
    .global silica_dangerous_pid_registry_ref
silica_dangerous_pid_registry_ref:
    .space  8
    .global silica_device_pid_registry_ref
silica_device_pid_registry_ref:
    .space  8
    .global silica_rt_root_failure_reporter
silica_rt_root_failure_reporter:
    .space  4
    .global silica_rt_region_dump_limit
silica_rt_region_dump_limit:
    .space  8
    // the report the FailureReporter is handling: +0 the string block (0: none), +4 escaped (the
    // behaviour sent it on, so another actor holds it). One root reporter, so one record serves.
    .global silica_rt_report_owner
silica_rt_report_owner:
    .space  8
    // reports handed to the reporter and not yet taken by its dispatch: a list of 8-byte nodes
    // (+0 next, +4 the report string), oldest first; the scheduler lock guards it
    .global silica_rt_report_list
silica_rt_report_list:
    .space  4
    // deaths between silica_rt_actor_deliver_exit and their queued or written report
    // (silica_rt_actor_exit_body); the scheduler lock guards it
    .global silica_rt_report_inflight
silica_rt_report_inflight:
    .space  4

    .section .rodata.silica_rt_actors, "a"
silica_rt_root_exit_msg:
    .asciz  "[silica] root actor exited (no supervisor)\n"
silica_rt_name_taken_msg:
    .asciz  "language_error\n"
silica_rt_actor_not_found_msg:
    .asciz  "actor_not_found\n"
silica_rt_identity_exhausted_msg:
    .asciz  "identity_exhausted\n"
silica_rt_banner_head:
    .asciz  "\n=== Silica Actor Failure ===\nactor_id:        "
silica_rt_banner_agent:
    .asciz  "\nagent_type_atom: "
silica_rt_banner_reason_text:
    .asciz  "\nreason:          "
silica_rt_banner_reason:
    .asciz  "\nreason_tag:      "
// The reason line's words (spec §15.4.13, §15.4.11.2): the failure_reason variants as a program
// spells them, the em dash (U+2014) before a detail, and the details the failing sites record.
silica_rt_rline_normal:          .asciz ":normal"
silica_rt_rline_language_error:  .asciz ":language_error"
silica_rt_rline_memory_fault:    .asciz ":memory_fault"
silica_rt_rline_explicit_open:   .asciz "(:explicit, "
silica_rt_rline_foreign_fault:   .asciz ":foreign_fault"
silica_rt_rline_unknown:         .asciz ":unknown"
silica_rt_rline_detail_sep:      .asciz " \342\200\224 "
silica_rt_rline_detail_div_zero: .asciz "integer division by zero"
silica_rt_rline_detail_case:     .asciz "no case arm matched"
silica_rt_banner_exc:
    .asciz  "\nexccause:        "
silica_rt_banner_epc:
    .asciz  "\nepc:             "
silica_rt_banner_vaddr:
    .asciz  "\nexcvaddr:        "
silica_rt_banner_lp:
    .asciz  " ("
silica_rt_banner_rp:
    .asciz  ")"
silica_rt_exc_n0:  .asciz "IllegalInstruction"
silica_rt_exc_n2:  .asciz "InstructionFetchError"
silica_rt_exc_n3:  .asciz "LoadStoreError"
silica_rt_exc_n6:  .asciz "IntegerDivideByZero"
silica_rt_exc_n9:  .asciz "LoadStoreAlignment"
silica_rt_exc_n20: .asciz "InstrFetchProhibited"
silica_rt_exc_n28: .asciz "LoadProhibited"
silica_rt_exc_n29: .asciz "StoreProhibited"
    .balign 4
silica_rt_exc_names:
    .word 0, silica_rt_exc_n0, 2, silica_rt_exc_n2, 3, silica_rt_exc_n3, 6, silica_rt_exc_n6
    .word 9, silica_rt_exc_n9, 20, silica_rt_exc_n20, 28, silica_rt_exc_n28, 29, silica_rt_exc_n29
    .word -1, 0
silica_rt_banner_sup:
    .asciz  "\nsupervisor_acb:  "
silica_rt_banner_stack:
    .asciz  "\ncall_stack:\n  #0  "
silica_rt_banner_unknown:
    .asciz  "<unknown behavior>"
silica_rt_banner_tail:
    .asciz  "\n  #1  _actor_thread_main\n=== End Silica Actor Failure ===\n"

    .section .text.silica_rt_actors, "ax"
    .literal_position

// ---------------------------------------------------------------------------------------------
// Initialisation. Idempotent; the first actor entry point every program runs is
// silica_pid_registry_init, injected at the top of main, so the runtime sets itself up there.
// main becomes a context: a pseudo-ACB pinned to core 0 whose stacks are the boot stacks, so the
// guard re-arming at a switch back to main restores the two watchpoints _start armed. Core 1 is
// started last, once its core block and scheduler context exist; a spawn pinned to core 1 before
// its scheduler runs simply waits on that core's ready queue.

    .align  4
    .global silica_rt_actors_init
    .type   silica_rt_actors_init, @function
silica_rt_actors_init:
    entry   a1, 32
    movi    a2, silica_rt_actors_ready
    l32i    a3, a2, 0
    bnez    a3, 9f
    movi    a3, 1
    s32i    a3, a2, 0
    movi    a2, silica_rt_ncores
    movi    a3, NCORES_RUN
    s32i    a3, a2, 0
    // core blocks: id and scheduler pseudo-ACB
    movi    a4, silica_rt_cores
    movi    a5, silica_rt_sched_acbs
    movi    a6, 0
1:  s32i    a6, a4, CORE_ID
    s32i    a5, a4, CORE_SCHED
    s32i    a5, a4, CORE_CURRENT    // the scheduler, until something runs (core 0: main, below)
    movi    a7, WEIGHT_HIGH         // weighted fair starts a round at the high tier
    s32i    a7, a4, CORE_WF_CREDIT
    movi    a7, KIND_SCHED
    s8i     a7, a5, ACB_KIND
    s8i     a6, a5, ACB_CORE
    movi    a7, 1
    s8i     a7, a5, ACB_ALIVE
    // the scheduler's stack: no auxiliary stack (it runs no emitted code)
    movi    a7, silica_rt_sched_stacks
    movi    a8, SCHED_STACK_SIZE
    mull    a9, a6, a8
    add     a7, a7, a9
    mov     a10, a5
    movi    a11, silica_rt_sched_landing
    add     a12, a7, a8                 // the scheduler's stack top; no auxiliary stack
    movi    a13, 0
    call8   silica_rt_ctx_prepare
    addi    a4, a4, CORE_SIZE
    movi    a8, ACB_SIZE
    add     a5, a5, a8
    addi    a6, a6, 1
    movi    a7, NCORES_MAX
    blt     a6, a7, 1b
    // main's pseudo-ACB
    movi    a4, silica_rt_main_acb
    movi    a5, KIND_MAIN
    s8i     a5, a4, ACB_KIND
    movi    a5, 1
    s8i     a5, a4, ACB_ALIVE
    movi    a5, ST_RUNNING
    s8i     a5, a4, ACB_STATUS
    movi    a5, 0
    s8i     a5, a4, ACB_CORE
    s8i     a5, a4, ACB_TARGET
    // main's two fixed stacks as chunk headers: the switch publishes their limits and bands
    movi    a6, silica_rt_main_mchunk
    movi    a5, 0
    s32i    a5, a6, CH_NEXT
    s32i    a5, a6, CH_PREV
    s32i    a5, a6, CH_RET
    movi    a5, _silica_main_stack_size
    s32i    a5, a6, CH_SIZE
    movi    a5, _silica_main_stack_bottom // machine stack bottom (the guard _start armed)
    s32i    a5, a6, CH_BAND
    movi    a7, _silica_rt_depth_reserve + 64
    add     a7, a5, a7
    s32i    a7, a6, CH_LIMIT
    movi    a5, _silica_stack_top
    s32i    a5, a6, CH_TOP
    movi    a5, 1
    s32i    a5, a6, CH_INDEX
    s32i    a6, a4, ACB_MCUR
    movi    a6, silica_rt_main_achunk
    movi    a5, 0
    s32i    a5, a6, CH_NEXT
    s32i    a5, a6, CH_PREV
    s32i    a5, a6, CH_RET
    movi    a5, _silica_main_aux_size
    s32i    a5, a6, CH_SIZE
    movi    a5, silica_rt_aux_stack_bottom
    s32i    a5, a6, CH_BAND
    addi    a5, a5, 64
    s32i    a5, a6, CH_LIMIT
    movi    a5, silica_rt_aux_stack_top
    s32i    a5, a6, CH_TOP
    movi    a5, 1
    s32i    a5, a6, CH_INDEX
    s32i    a6, a4, ACB_ACUR
    movi    a5, 1
    s8i     a5, a4, ACB_PRIO
    movi    a5, silica_rt_cores
    s32i    a4, a5, CORE_CURRENT
    movi    a5, silica_rt_exit_flag
    movi    a4, 0
    s32i    a4, a5, 0
    movi    a5, silica_rt_exit_request
    s32i    a4, a5, 0
    s32i    a4, a5, 4
    // identity (§15.1.4): main is position 0, the runtime's own actors position 0xFFFFFFFE, and the
    // first position handed out is 1
    movi    a5, silica_rt_next_position
    movi    a4, 1
    s32i    a4, a5, 0
    movi    a5, silica_rt_main_spawner
    s32i    a4, a5, 0
    movi    a5, silica_rt_runtime_spawner
    movi    a4, -1
    s32i    a4, a5, 0
9:  retw
    .size   silica_rt_actors_init, . - silica_rt_actors_init

// silica_rt_actors_start_cores(): start core 1, once, after silica_rt_actors_init. Called from
// start-up only (rt_start.S silica_rt_start_windowed), never from a spawn: the ROM call it makes
// would otherwise be charged to every actor stack as part of the runtime depth reserve.
    .align  4
    .global silica_rt_actors_start_cores
    .type   silica_rt_actors_start_cores, @function
silica_rt_actors_start_cores:
    entry   a1, 32
#if NCORES_RUN > 1
    movi    a2, silica_rt_cores_started
    l32i    a3, a2, 0
    bnez    a3, 9f
    movi    a3, 1
    s32i    a3, a2, 0
    call8   silica_rt_start_app_cpu     // rt_start.S: core 1 boots into silica_rt_core1_main
#endif
9:  retw
    .size   silica_rt_actors_start_cores, . - silica_rt_actors_start_cores

// silica_rt_core1_main(): core 1's first and only call, on its boot stack (rt_start.S
// silica_rt_start_core1). The boot context is saved into a pseudo-ACB nothing ever loads, and the
// core's scheduler is entered through its prepared frames. Never returns.
    .align  4
    .global silica_rt_core1_main
    .type   silica_rt_core1_main, @function
silica_rt_core1_main:
    entry   a1, 32
    movi    a10, silica_rt_core1_boot_acb
    THIS_CORE_BLOCK a3, a4
    l32i    a11, a3, CORE_SCHED
    call8   silica_rt_ctx_switch
1:  j       1b
    .size   silica_rt_core1_main, . - silica_rt_core1_main

// ---------------------------------------------------------------------------------------------
// Free lists and allocation

// silica_rt_alloc_acb() -> zeroed ACB
    .align  4
silica_rt_alloc_acb:
    entry   a1, 32
    FREE_LOCK a8, a9
    movi    a3, silica_rt_acb_free
    l32i    a2, a3, 0
    beqz    a2, 1f
    l32i    a4, a2, ACB_FREE_NEXT
    s32i    a4, a3, 0
    FREE_UNLOCK a8, a9
    l32i    a5, a2, ACB_ALL_NEXT        // a recycled ACB keeps its place in the all-ACB chain
    mov     a10, a2
    movi    a11, ACB_SIZE
    call8   silica_rt_zero_block
    s32i    a5, a2, ACB_ALL_NEXT
    retw
1:  FREE_UNLOCK a8, a9
    movi    a10, ACB_SIZE
    call8   silica_rt_alloc_actor       // no memory: the spawner ends (in main the abort)
    mov     a2, a10
    FREE_LOCK a8, a9                    // a fresh ACB joins the chain
    movi    a3, silica_rt_acb_all
    l32i    a4, a3, 0
    s32i    a4, a2, ACB_ALL_NEXT
    s32i    a2, a3, 0
    FREE_UNLOCK a8, a9
    retw
    .size   silica_rt_alloc_acb, . - silica_rt_alloc_acb

// silica_rt_free_acb(acb)
    .align  4
    .global silica_rt_free_acb
silica_rt_free_acb:
    entry   a1, 32
    SCHED_LOCK a8, a9                   // a supervisor whose rows a restart or a query still holds
    l32i    a5, a2, ACB_SB              // is recycled by the last of them (child_table_leave)
    beqz    a5, 1f
    // a supervisor its spawner or its exit notice still holds is left to the last of them
    // (TR_OWN_DONE; silica_rt_tramp_release recycles it); its stacks are already back
    l32i    a3, a5, SB_TRAMP_RAN
    movi    a4, TR_SPAWNER | TR_NOTICE
    and     a4, a3, a4
    beqz    a4, 4f
    movi    a4, TR_OWN_DONE
    or      a3, a3, a4
    s32i    a3, a5, SB_TRAMP_RAN
    SCHED_UNLOCK a8, a9
    retw
4:
    l32i    a3, a5, SB_CT_USERS
    beqz    a3, 1f
    l32i    a3, a5, SB_CT_PENDING
    movi    a4, 2
    or      a3, a3, a4
    s32i    a3, a5, SB_CT_PENDING
    SCHED_UNLOCK a8, a9
    retw
1:  mov     a10, a2                     // recycled: its identity no longer resolves (§15.1.4)
    call8   silica_rt_idt_remove_locked
    SCHED_UNLOCK a8, a9
    // the side blocks go back with the ACB: the supervision block and the usage ring
    beqz    a5, 2f
    movi    a3, 0
    s32i    a3, a2, ACB_SB
    mov     a10, a5
    call8   silica_rt_free
2:  l32i    a5, a2, ACB_RING
    beqz    a5, 3f
    movi    a3, 0
    s32i    a3, a2, ACB_RING
    mov     a10, a5
    call8   silica_rt_free
3:  mov     a10, a2                     // the state chain and the release log go back
    call8   silica_rt_state_chain_free_all
    // the ACB is cleared when it is released; it keeps only its place in the all-ACB chain and its
    // dead status. Under the scheduler lock: the walkers of that chain (silica_rt_actor_idle_scan,
    // the exit path's ACB_SUP sweep) read it under the lock and see it dead throughout
    SCHED_LOCK a8, a9
    l32i    a5, a2, ACB_ALL_NEXT
    mov     a10, a2
    movi    a11, ACB_SIZE
    call8   silica_rt_zero_block
    s32i    a5, a2, ACB_ALL_NEXT
    movi    a4, ST_DEAD
    s8i     a4, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
31: FREE_LOCK a8, a9
    movi    a3, silica_rt_acb_free
    l32i    a4, a3, 0
    s32i    a4, a2, ACB_FREE_NEXT
    movi    a4, ST_DEAD
    s8i     a4, a2, ACB_STATUS
    s32i    a2, a3, 0
    FREE_UNLOCK a8, a9
    retw
    .size   silica_rt_free_acb, . - silica_rt_free_acb

// silica_rt_tramp_release(acb, hold): a holder of a supervisor's ACB (TR_SPAWNER or TR_NOTICE) lets
// go. When the actor has ended and was left to its holders (TR_OWN_DONE) and this was the last
// one, the ACB is recycled now (silica_rt_free_acb, which finds no holder left). acb 0 or an
// actor without a supervision block: nothing to do.
    .align  4
    .global silica_rt_tramp_release
    .type   silica_rt_tramp_release, @function
silica_rt_tramp_release:
    entry   a1, 32
    beqz    a2, 8f
    l32i    a4, a2, ACB_SB
    beqz    a4, 8f
    SCHED_LOCK a8, a9
    l32i    a5, a4, SB_TRAMP_RAN
    movi    a6, -1
    xor     a6, a6, a3
    and     a5, a5, a6
    s32i    a5, a4, SB_TRAMP_RAN
    movi    a6, TR_SPAWNER | TR_NOTICE
    and     a6, a5, a6
    SCHED_UNLOCK a8, a9
    bnez    a6, 8f
    bbci    a5, TR_OWN_DONE_BIT, 8f
    mov     a10, a2
    call8   silica_rt_free_acb
8:  retw
    .size   silica_rt_tramp_release, . - silica_rt_tramp_release

// silica_rt_exit_payload_free(payload): an exit notice's payload goes back; one that holds its
// actor (word 32: the actor ended inside its start trampoline) lets go of it.
    .align  4
    .global silica_rt_exit_payload_free
    .type   silica_rt_exit_payload_free, @function
silica_rt_exit_payload_free:
    entry   a1, 32
    beqz    a2, 9f
    l32i    a3, a2, 32
    l32i    a4, a2, 0
    mov     a10, a2
    call8   silica_rt_free
    beqz    a3, 9f
    mov     a10, a4
    movi    a11, TR_NOTICE
    call8   silica_rt_tramp_release
9:  retw
    .size   silica_rt_exit_payload_free, . - silica_rt_exit_payload_free

// silica_rt_alloc_node() -> zeroed message node
    .align  4
    .global silica_rt_alloc_node
silica_rt_alloc_node:
    entry   a1, 48                      // (48: [a1+0] is a local, clear of the windows' save area)
    movi    a8, 0
    s32i    a8, a1, 0
silica_rt_alloc_node_body:
    FREE_LOCK a8, a9
    movi    a3, silica_rt_node_free
    l32i    a2, a3, 0
    beqz    a2, 1f
    l32i    a4, a2, MSG_NEXT
    s32i    a4, a3, 0
    FREE_UNLOCK a8, a9
    mov     a10, a2
    movi    a11, MSG_SIZE
    call8   silica_rt_zero_block
    retw
1:  FREE_UNLOCK a8, a9
    movi    a10, MSG_SIZE
    call8   silica_rt_alloc_or_null
    mov     a2, a10
    bnez    a2, 2f
    l32i    a8, a1, 0                   // [a1+0]: 1 when the caller takes 0 for an answer
    bnez    a8, 2f
    call8   silica_rt_abort_heap_exhausted
2:  retw
    .size   silica_rt_alloc_node, . - silica_rt_alloc_node

// silica_rt_alloc_node_or_null() -> the node or 0, for a sender: it gives back the message's buffer and
// ends through silica_rt_alloc_failed (rt_heap.S). silica_rt_alloc_node's callers cannot name an actor
// to end (an exit path's notice, report and exit report, a timer that fires): the program's abort.
    .align  4
    .global silica_rt_alloc_node_or_null
silica_rt_alloc_node_or_null:
    entry   a1, 48
    movi    a8, 1
    s32i    a8, a1, 0
    j       silica_rt_alloc_node_body

// silica_rt_free_node(node): the node is cleared when it is released, then joins the free list
    .align  4
    .global silica_rt_free_node
silica_rt_free_node:
    entry   a1, 32
    beqz    a2, 1f
    mov     a10, a2
    movi    a11, MSG_SIZE
    call8   silica_rt_zero_block
    FREE_LOCK a8, a9
    movi    a3, silica_rt_node_free
    l32i    a4, a3, 0
    s32i    a4, a2, MSG_NEXT
    s32i    a2, a3, 0
    FREE_UNLOCK a8, a9
1:  retw
    .size   silica_rt_free_node, . - silica_rt_free_node

// silica_rt_node_release_payload(node): the message copy a cast, send or call carried goes back
// to the heap when the node is dropped without a dispatch (a dead target, an actor's exit drain, a
// supervisor without a behaviour).
    .align  4
silica_rt_node_release_payload:
    entry   a1, 32
    l32i    a3, a2, MSG_PAYLOAD_OWNED
    beqz    a3, 1f
    movi    a4, 2                       // a report the reporter never took stays listed: the exit
    beq     a3, a4, 1f                  // drain prints it (silica_rt_report_drain_at_exit)
    movi    a3, 0
    s32i    a3, a2, MSG_PAYLOAD_OWNED
    l32i    a10, a2, MSG_BUF_BLOCK
    beqz    a10, 1f
    s32i    a3, a2, MSG_BUF_BLOCK
    s32i    a3, a2, MSG_BUF_BYTES
    call8   silica_rt_free
1:  retw
    .size   silica_rt_node_release_payload, . - silica_rt_node_release_payload

// silica_rt_state_adopt(X0 acb) -> X0 acb: the state block now in ACB_STATE is the actor's own
// (the emitted behaviour epilogue just installed a moved copy), so the actor's end frees it.
    .align  4
    .global silica_rt_sb_require
silica_rt_sb_require:
    entry   a1, 32
    l32i    a3, a2, ACB_SB
    bnez    a3, 1f
    movi    a10, SB_SIZE
    call8   silica_rt_alloc_actor       // no memory: the running actor ends (in main the abort)
    mov     a3, a10
    s32i    a3, a2, ACB_SB
1:  mov     a2, a3
    movi    a3, 0
    retw
    .size   silica_rt_sb_require, . - silica_rt_sb_require

// silica_rt_zero_block(base, bytes): 4-byte granularity. Under 64 bytes: 32 bytes a turn (eight
// stores) while that many remain, then a word at a time. From 64 bytes the PIE 128-bit stores (rt_start.S,
// the PIE rule): words up to the first 16-byte boundary, q0 zeroed, 64 bytes a turn (four
// ee.vst.128.ip), 16 bytes at a time while that many remain, then the words left.
    .align  4
    .global silica_rt_zero_block
silica_rt_zero_block:
    entry   a1, 32
    movi    a6, 0
    add     a3, a2, a3
    sub     a5, a3, a2
    bgeui   a5, 64, 4f
    addi    a4, a2, 32
    bltu    a3, a4, 2f
1:
    s32i    a6, a2, 0
    s32i    a6, a2, 4
    s32i    a6, a2, 8
    s32i    a6, a2, 12
    s32i    a6, a2, 16
    s32i    a6, a2, 20
    s32i    a6, a2, 24
    s32i    a6, a2, 28
    mov     a2, a4
    addi    a4, a4, 32
    bgeu    a3, a4, 1b
2:  bgeu    a2, a3, 3f
    s32i    a6, a2, 0
    addi    a2, a2, 4
    j       2b
3:  retw
4:  extui   a4, a2, 0, 4            // words up to a 16-byte boundary (at most three)
    beqz    a4, 5f
    s32i    a6, a2, 0
    addi    a2, a2, 4
    j       4b
5:  ee.zero.q q0
    sub     a5, a3, a2
    srli    a5, a5, 6               // the 64-byte turns; none (52 to 63 bytes left) skips them
    beqz    a5, 7f
6:  ee.vst.128.ip q0, a2, 16
    ee.vst.128.ip q0, a2, 16
    ee.vst.128.ip q0, a2, 16
    ee.vst.128.ip q0, a2, 16
    addi    a5, a5, -1
    bnez    a5, 6b
7:  addi    a4, a2, 16              // 16 bytes at a time while that many remain
    bltu    a3, a4, 2b
    ee.vst.128.ip q0, a2, 16
    j       7b
    .size   silica_rt_zero_block, . - silica_rt_zero_block

// silica_rt_alloc_stack(bytes) -> 64-byte aligned block, or 0 when the heap cannot give it. The block
// comes zeroed from the heap. Every block keeps a 16-byte header just below it: [-16] size, [-12] 0,
// [-8] the heap block it was cut from (silica_rt_stack_to_heap).
// There is no stack free list: every chunk an actor gives back -- at its boundary, on the idle scan,
// at its end -- goes to the heap (silica_rt_chunks_free_from, silica_rt_stack_to_heap), where a block
// of any kind and size can use the memory. An idle actor that holds no chunk takes first chunks here
// at its next dispatch (silica_rt_actor_stacks_prepare); when the heap cannot give them the scheduler
// ends it with (:explicit, :out_of_memory) (silica_rt_sched_loop).
    .align  4
silica_rt_alloc_stack:
    entry   a1, 32
    addi    a2, a2, 63
    movi    a3, -64
    and     a2, a2, a3                  // size rounded to 64
    addi    a10, a2, 80                 // header + alignment slack
    call8   silica_rt_alloc_or_null
    beqz    a10, 9f
    mov     a7, a10                     // a7 = the heap block
    addi    a10, a10, 16 + 63
    movi    a3, -64
    and     a10, a10, a3
    addi    a6, a10, -16
    s32i    a2, a6, 0
    s32i    a7, a6, 8                   // the heap block, for silica_rt_stack_to_heap
    mov     a2, a10
    retw
9:  movi    a2, 0
    retw
    .size   silica_rt_alloc_stack, . - silica_rt_alloc_stack

// silica_rt_stack_to_heap(block): a chunk goes back to the heap: the heap block named in its header,
// cleared by silica_rt_free as every released block is (the whole block: the chunk's header, its
// guard band and its frames).
    .align  4
silica_rt_stack_to_heap:
    entry   a1, 32
    beqz    a2, 1f
    addi    a3, a2, -16
    l32i    a10, a3, 8
    call8   silica_rt_free
1:  retw
    .size   silica_rt_stack_to_heap, . - silica_rt_stack_to_heap

// silica_rt_pools_to_heap() -> non-zero when anything went back. Called when the heap cannot serve a
// request (rt_heap.S silica_rt_heap_take), with no heap or free-list lock held (the scheduler lock may
// be: the free-list lock is taken inside it everywhere). The node free list gives its blocks back to
// the heap (silica_rt_free merges neighbours), whole: it keeps the nodes of delivered and dropped
// messages for the next message (a send then costs no heap search). Without this an actor that ended
// with thousands of messages queued left the heap as full as it was, and the blocks its own end needs
// (the :down of a monitor, its exit notice, its failure report) found no memory
// (allocation_failure_ends_actor_addition/cast_out_of_memory_ends_sender).
// What stays: the ACB free list, whose blocks keep their place in the all-ACB chain. Stack chunks are
// never pooled (silica_rt_alloc_stack): a released chunk is in the heap already.
    .align  4
    .global silica_rt_pools_to_heap
    .type   silica_rt_pools_to_heap, @function
silica_rt_pools_to_heap:
    entry   a1, 32
    FREE_LOCK a8, a9
    movi    a6, 0
    movi    a3, silica_rt_node_free
    l32i    a4, a3, 0                   // a4 = the nodes
    s32i    a6, a3, 0
    FREE_UNLOCK a8, a9
    mov     a2, a4
1:  beqz    a4, 2f
    mov     a10, a4
    l32i    a4, a4, MSG_NEXT
    call8   silica_rt_free
    j       1b
2:  retw
    .size   silica_rt_pools_to_heap, . - silica_rt_pools_to_heap

// ---------------------------------------------------------------------------------------------
// Ready queues (caller holds the lock)

// silica_rt_rq_push(acb): onto the tail of the queue of acb's core and priority (under
// ROUND_ROBIN, of the one flat queue).
    .align  4
silica_rt_rq_push:
    entry   a1, 32
    l8ui    a3, a2, ACB_CORE
    slli    a3, a3, 6
    movi    a4, silica_rt_cores
    add     a3, a3, a4                  // core block
    movi    a4, silica_rt_sched_policy
    l32i    a4, a4, 0
    movi    a5, POLICY_ROUND_ROBIN
    beq     a4, a5, 2f
    l8ui    a4, a2, ACB_PRIO            // 0 low, 1 normal, 2 high -> queue index 2 - prio
    movi    a5, 2
    sub     a4, a5, a4
    j       3f
2:  movi    a4, 1                       // round robin: arrival order in the normal queue
3:  slli    a4, a4, 2
    add     a3, a3, a4                  // &head; &tail = +12, &len = +40
    l32i    a5, a3, CORE_RQ_LEN
    addi    a5, a5, 1
    s32i    a5, a3, CORE_RQ_LEN
    movi    a5, 0
    s32i    a5, a2, ACB_NEXT_READY
    l32i    a5, a3, CORE_RQ_TAIL
    beqz    a5, 1f
    s32i    a2, a5, ACB_NEXT_READY
    s32i    a2, a3, CORE_RQ_TAIL
#ifdef SILICA_GUEST
    j       2f
#else
    retw
#endif
1:  s32i    a2, a3, CORE_RQ_HEAD
    s32i    a2, a3, CORE_RQ_TAIL
#ifdef SILICA_GUEST
    // Guest of ESP-IDF: the scheduler task of acb's core may be blocked with nothing ready
    // (silica_rt_sched_loop); wake it. The store above and the load below are each followed or
    // preceded by MEMW, as the sleeper's store and re-peek are, so one of the two sees the other.
2:  memw
    l8ui    a3, a2, ACB_CORE
    slli    a4, a3, 6
    movi    a5, silica_rt_cores
    add     a4, a4, a5
    l32i    a5, a4, CORE_ASLEEP
    beqz    a5, 3f
    mov     a10, a3
    call8   silica_guest_wake
3:
#endif
    retw
    .size   silica_rt_rq_push, . - silica_rt_rq_push

// silica_rt_rq_take(core block, queue index) -> acb: the head of that queue, which must not be empty.
    .align  4
silica_rt_rq_take:
    entry   a1, 32
    slli    a3, a3, 2
    add     a2, a2, a3
    l32i    a3, a2, CORE_RQ_HEAD
    l32i    a5, a3, ACB_NEXT_READY
    s32i    a5, a2, CORE_RQ_HEAD
    bnez    a5, 1f
    s32i    a5, a2, CORE_RQ_TAIL
1:  l32i    a5, a2, CORE_RQ_LEN
    addi    a5, a5, -1
    s32i    a5, a2, CORE_RQ_LEN
    mov     a2, a3
    retw
    .size   silica_rt_rq_take, . - silica_rt_rq_take

// silica_rt_rq_remove(acb) -> 1 when acb was unlinked from a ready queue of its core, 0 when it was
// in none. All three queues are searched (its priority or the policy may have changed since the
// push). Lock held. Used when a ready actor is ended before its core dispatches it.
    .align  4
silica_rt_rq_remove:
    entry   a1, 32
    l8ui    a3, a2, ACB_CORE
    slli    a3, a3, 6
    movi    a4, silica_rt_cores
    add     a3, a3, a4                  // a3 = &head of queue 0 (&tail = +12, &len = +40)
    movi    a7, 3                       // a7 = queues left
1:  movi    a5, 0                       // a5 = the previous entry
    l32i    a6, a3, CORE_RQ_HEAD        // a6 = the cursor
2:  beqz    a6, 5f
    beq     a6, a2, 3f
    mov     a5, a6
    l32i    a6, a6, ACB_NEXT_READY
    j       2b
3:  l32i    a6, a2, ACB_NEXT_READY
    bnez    a5, 31f
    s32i    a6, a3, CORE_RQ_HEAD
    j       32f
31: s32i    a6, a5, ACB_NEXT_READY
32: l32i    a6, a3, CORE_RQ_TAIL
    bne     a6, a2, 33f
    s32i    a5, a3, CORE_RQ_TAIL
33: l32i    a6, a3, CORE_RQ_LEN
    addi    a6, a6, -1
    s32i    a6, a3, CORE_RQ_LEN
    movi    a6, 0
    s32i    a6, a2, ACB_NEXT_READY
    movi    a2, 1
    retw
5:  addi    a3, a3, 4
    addi    a7, a7, -1
    bnez    a7, 1b
    movi    a2, 0
    retw
    .size   silica_rt_rq_remove, . - silica_rt_rq_remove

// silica_rt_rq_pop(core block) -> acb or 0: the next actor to run under the policy in force.
    .align  4
silica_rt_rq_pop:
    entry   a1, 48
    movi    a4, silica_rt_sched_policy
    l32i    a4, a4, 0
    movi    a5, POLICY_WEIGHTED_FAIR
    beq     a4, a5, 20f
    movi    a5, POLICY_LOTTERY
    beq     a4, a5, 30f
    // PRIORITY_FIFO (and ROUND_ROBIN, whose pushes all land in the normal queue): the head of the
    // highest-priority non-empty queue
    movi    a3, 0
1:  slli    a5, a3, 2
    add     a5, a5, a2
    l32i    a6, a5, CORE_RQ_HEAD
    bnez    a6, 9f
    addi    a3, a3, 1
    movi    a5, 3
    blt     a3, a5, 1b
    movi    a2, 0
    retw
9:  mov     a10, a2
    mov     a11, a3
    call8   silica_rt_rq_take
    mov     a2, a10
    retw
20: // WEIGHTED_FAIR: serve the current tier while it has credit and actors; otherwise the next tier
    // starts with its quantum (an empty tier forfeits its turn). Some queue is non-empty, so at
    // most three tier changes reach a tier that runs.
    l32i    a6, a2, CORE_RQ_HEAD
    l32i    a7, a2, CORE_RQ_HEAD + 4
    or      a6, a6, a7
    l32i    a7, a2, CORE_RQ_HEAD + 8
    or      a6, a6, a7
    bnez    a6, 21f
    movi    a2, 0
    retw
21: l32i    a3, a2, CORE_WF_TIER
    l32i    a4, a2, CORE_WF_CREDIT
22: slli    a5, a3, 2
    add     a5, a5, a2
    l32i    a6, a5, CORE_RQ_HEAD
    beqz    a6, 23f
    beqz    a4, 23f
    addi    a4, a4, -1
    s32i    a3, a2, CORE_WF_TIER
    s32i    a4, a2, CORE_WF_CREDIT
    j       9b
23: addi    a3, a3, 1
    movi    a5, 3
    bltu    a3, a5, 24f
    movi    a3, 0
24: movi    a4, WEIGHT_HIGH
    beqz    a3, 22b
    movi    a4, WEIGHT_NORMAL
    movi    a5, 1
    beq     a3, a5, 22b
    movi    a4, WEIGHT_LOW
    j       22b
30: // LOTTERY: tickets = weight x actors queued, per tier; draw in [0, total) and find the tier
    l32i    a6, a2, CORE_RQ_LEN
    slli    a6, a6, 2                   // WEIGHT_HIGH x high
    l32i    a7, a2, CORE_RQ_LEN + 4
    slli    a7, a7, 1                   // WEIGHT_NORMAL x normal
    l32i    a8, a2, CORE_RQ_LEN + 8     // WEIGHT_LOW x low
    add     a5, a6, a7
    add     a5, a5, a8                  // total tickets
    bnez    a5, 31f
    movi    a2, 0
    retw
31: // xorshift32 (Marsaglia 2003: 13, 17, 5), not cryptographic; seeded from the cycle counter the
    // first time, kept non-zero by the OR. One state word, written under the scheduler lock the
    // caller holds. Shifts of 16 or more are extui: SRLI takes at most 15.
    movi    a9, silica_rt_lottery_state
    l32i    a3, a9, 0
    bnez    a3, 32f
    rsr     a3, ccount
    movi    a4, 1
    or      a3, a3, a4
32: slli    a4, a3, 13
    xor     a3, a3, a4
    extui   a4, a3, 17, 15
    xor     a3, a3, a4
    slli    a4, a3, 5
    xor     a3, a3, a4
    s32i    a3, a9, 0
    remu    a3, a3, a5                  // the draw
    movi    a4, 0
    bltu    a3, a6, 33f                 // below the high tier's tickets: high
    sub     a3, a3, a6
    movi    a4, 1
    bltu    a3, a7, 33f                 // then the normal tier's
    movi    a4, 2                       // else low (its count is non-zero, or total would be smaller)
33: mov     a3, a4
    j       9b
    .size   silica_rt_rq_pop, . - silica_rt_rq_pop

// silica_rt_make_ready(acb): a parked (idle) actor becomes ready. Lock held.
    .align  4
    .global silica_rt_make_ready
silica_rt_make_ready:
    entry   a1, 32
    l8ui    a3, a2, ACB_STATUS
    bnez    a3, 1f
    movi    a3, ST_READY
    s8i     a3, a2, ACB_STATUS
    mov     a10, a2
    call8   silica_rt_rq_push
1:  retw
    .size   silica_rt_make_ready, . - silica_rt_make_ready

// silica_rt_wake(acb): a suspended context (call, ingress wait) becomes ready. Lock held. main parked
// in wait_for_exit (ST_WAITQ) is not woken here: only silica_rt_exit_request_record resumes it.
    .align  4
    .global silica_rt_wake
silica_rt_wake:
    entry   a1, 32
    l8ui    a3, a2, ACB_STATUS
    movi    a4, ST_SUSPENDED
    beq     a3, a4, 1f
    movi    a4, ST_WAIT_INGRESS
    beq     a3, a4, 1f
    retw
1:  movi    a3, ST_READY
    s8i     a3, a2, ACB_STATUS
    mov     a10, a2
    call8   silica_rt_rq_push
    retw
    .size   silica_rt_wake, . - silica_rt_wake

// ---------------------------------------------------------------------------------------------
// Context switching

// silica_rt_ctx_switch(save acb, load acb). Returns, in the loaded context, from that context's
// own call to this function (or lands in its trampoline the first time). Interrupts are never
// enabled by this runtime on bare metal, so nothing else touches the window state meanwhile; as a
// guest of ESP-IDF they are masked for the spill (below).
    .align  4
    .global silica_rt_ctx_switch
// The write log's two words (VRG_WLHEAD, VRG_WLOWNER; rt_frame.S "The write log") belong to the
// context, not to the core: the leaving context's are kept in this frame ([a1, #0] and [a1, #4], below
// the window save areas of a 48-byte frame), which stays on its machine stack while it is parked, and
// the loaded context's are read back from its own frame once a1 is its. A context entered for the
// first time has zeros there (silica_rt_ctx_prepare). Nothing is added to the ACB.
silica_rt_ctx_switch:
    entry   a1, 48
    call8   silica_rt_console_release_if_mine   // a context leaving mid-line gives the console up
    // Interrupts may be on: ESP-IDF's in a guest image, a level-3 handler of foreign code on bare
    // metal (rt_vectors.S). While the spill has the window rotated, a1 is some other frame's
    // register, and an interrupt would put its frame wherever that points: none is let in until the
    // window is back (the overflow exceptions the spill relies on are not interrupts).
    rsil    a4, 3
    SPILL_ALL_WINDOWS
    wsr     a4, ps
    rsync
    s32i    a0, a2, ACB_CTX_A0
    s32i    a1, a2, ACB_CTX_A1
    rur     a4, threadptr               // this core's register block: the emitter's SP lives there
    l32i    a5, a4, VRG_VSP
    s32i    a5, a2, ACB_CTX_VSP
    l32i    a5, a4, VRG_FLOOR           // the frame floor goes with SP (chunk 15, rt_frame.S)
    s32i    a5, a2, ACB_CTX_FLOOR
    l32i    a5, a4, VRG_WLHEAD          // the write log stays with the leaving context, in this frame
    s32i    a5, a1, 0
    l32i    a5, a4, VRG_WLOWNER
    s32i    a5, a1, 4
    l32i    a5, a4, VRG_MCHUNK          // and the chunks the leaving context is in
    s32i    a5, a2, ACB_MCUR
    l32i    a5, a4, VRG_ACHUNK
    s32i    a5, a2, ACB_ACUR
    l32i    a5, a3, ACB_CTX_VSP
    s32i    a5, a4, VRG_VSP
    l32i    a5, a3, ACB_CTX_FLOOR
    s32i    a5, a4, VRG_FLOOR
    // stack guards and limits for the context about to run, from its current chunks (the
    // scheduler keeps the previous ones, disarmed: it runs no emitted code)
    movi    a6, 0
    wsr     a6, dbreakc0
    wsr     a6, dbreakc1
    l8ui    a5, a3, ACB_KIND
    movi    a6, KIND_SCHED
    bne     a5, a6, 3f
    movi    a6, -1                      // the scheduler: no SP is at or above this limit, so a checked
    s32i    a6, a4, VRG_MLIMIT          // runtime frame (rt_state.S CHECKED_FRAME) always asks
    j       1f                          // silica_rt_stack_can_grow, which knows the scheduler's stack
3:  l32i    a5, a3, ACB_MCUR
    s32i    a5, a4, VRG_MCHUNK
    l32i    a6, a5, CH_LIMIT
    s32i    a6, a4, VRG_MLIMIT
    l32i    a6, a5, CH_BAND
    wsr     a6, dbreaka0
    movi    a6, DBREAKC_STORE_64
    wsr     a6, dbreakc0
    l32i    a5, a3, ACB_ACUR
    s32i    a5, a4, VRG_ACHUNK
    l32i    a6, a5, CH_LIMIT
    s32i    a6, a4, VRG_ALIMIT
    l32i    a6, a5, CH_TOP
    l32i    a7, a5, CH_MIRROR
    sub     a6, a6, a7                  // a release reaching the mirror pops the chunk
    l32i    a7, a5, CH_PREV
    bnez    a7, 2f
    movi    a6, -1                      // the first chunk: a release never pops it
2:  s32i    a6, a4, VRG_ATOP
    l32i    a6, a5, CH_BAND
    wsr     a6, dbreaka1
    movi    a6, DBREAKC_STORE_64
    wsr     a6, dbreakc1
1:  isync
    l32i    a0, a3, ACB_CTX_A0
    l32i    a1, a3, ACB_CTX_A1
    l32i    a5, a1, 0                   // the loaded context's write log, from its own frame
    s32i    a5, a4, VRG_WLHEAD
    l32i    a5, a1, 4
    s32i    a5, a4, VRG_WLOWNER
    retw
    .size   silica_rt_ctx_switch, . - silica_rt_ctx_switch

// ---------------------------------------------------------------------------------------------
// Growable stacks (actor_memory_budget_plan.md item F, spec §15.1.2.2). An actor's two stacks are
// chains of heap chunks (CH_* above). Emitted code checks its stack pointers against the running
// context's limits in this core's register block (VRG_MLIMIT at every prologue, VRG_ALIMIT at every
// auxiliary reservation) and, below a limit, calls the growth entries here instead of failing:
//
//   machine    control.silica function_prologue: right after ENTRY the frame holds nothing, so the
//              prologue parks it under the limit with MOVSP (legal this early: the caller's window
//              is live), calls silica_rt_stack_grow, which takes a chunk (the retained one above
//              the current chunk when it is big enough, else a fresh one), and moves the frame to
//              that chunk's top with a second MOVSP, which reloads the caller's window through the
//              alloca exception if the parked chain spilled it (the handler reads the call size
//              from a0, so both MOVSPs run with a windowed return address in a0). The frame's a0
//              becomes silica_rt_chunk_return and the real return address goes into the chunk
//              header. The windowed ABI stays exact across the move because every spill and reload
//              of a frame's registers is addressed through the a1 of the frame above it (the base
//              save area under a frame's own a1, the extra save area under its caller's), and the
//              moved frame's a1 is set before any frame above it exists. When the frame returns,
//              RETW lands in silica_rt_chunk_return in the caller's window; it makes the chunk
//              below current again (VRG_MCHUNK, limit, guard) and jumps to the real return address
//              with a0-a7 and the result in a10:a11 intact.
//   auxiliary  shared/xt_vr.silica vsp_adjust / vr_put: a reservation that crosses the limit
//              leaves its size in VRG_ARG and calls silica_rt_aux_grow, which moves SP to the top
//              of the next auxiliary chunk (less the reservation) and keeps the previous SP in the
//              header; the matching release reaches that chunk's top (VRG_ATOP) and calls
//              silica_rt_aux_release, which pops back to the kept SP; a restore of a saved SP (the
//              self-tail-call stub's) pops as many chunks as the target is above. Both keep the
//              caller's a2-a7, where the emitter has X0-X2 across a reservation.
//
// Growth that finds no heap for the next chunk ends the actor with (:explicit, :out_of_memory)
// (chunk 15 design decision 39; silica_rt_region_alloc_failed, which in main is the runtime abort
// "out of memory"); a lowered reservation reached ends the actor with
// (:explicit, :reservation_exceeded) through a store into the guard band on purpose, so the watchpoint
// raises the debug exception a real overflow would; in main, whose stacks are fixed, a limit
// crossed is the same fatal fault as before. Release, by the five algorithms, is the scheduler's
// (silica_rt_actor_release_policy), at the dispatch boundary and on the idle scan.

// silica_rt_chunk_size(prev chunk, need, cap, headroom) -> bytes for the chunk after prev: the
// larger of twice prev's size (up to the cap) and need + headroom, rounded up to 256.
    .align  4
silica_rt_chunk_size:
    entry   a1, 32
    l32i    a6, a2, CH_SIZE
    slli    a6, a6, 1
    bltu    a6, a4, 1f
    mov     a6, a4
1:  add     a3, a3, a5
    addi    a3, a3, 255
    movi    a7, -256
    and     a3, a3, a7
    bgeu    a6, a3, 2f
    mov     a6, a3
2:  mov     a2, a6
    retw
    .size   silica_rt_chunk_size, . - silica_rt_chunk_size

// silica_rt_chunk_take(size, prev, limit extra) -> a chunk linked after prev (whose chain above
// must be empty), or 0 when the heap cannot give it. CH_SIZE is the block's real size
// (silica_rt_alloc_stack rounds up to 64).
    .align  4
silica_rt_chunk_take:
    entry   a1, 48
    s32i    a3, a1, 0
    s32i    a4, a1, 4
    mov     a10, a2
    call8   silica_rt_alloc_stack
    mov     a2, a10
    beqz    a2, 9f
    l32i    a3, a1, 0                   // prev
    l32i    a4, a1, 4                   // extra
    addi    a7, a2, -16
    l32i    a5, a7, 0                   // the block's size
    movi    a6, 0
    s32i    a6, a2, CH_NEXT
    s32i    a3, a2, CH_PREV
    s32i    a5, a2, CH_SIZE
    s32i    a6, a2, CH_RET
    s32i    a6, a2, CH_MIRROR
    addi    a6, a2, CH_USABLE_OFF
    add     a6, a6, a4
    s32i    a6, a2, CH_LIMIT
    add     a6, a2, a5
    s32i    a6, a2, CH_TOP
    addi    a6, a2, CH_HEADER
    s32i    a6, a2, CH_BAND
    movi    a6, 1
    beqz    a3, 1f
    l32i    a6, a3, CH_INDEX
    addi    a6, a6, 1
    s32i    a2, a3, CH_NEXT
1:  s32i    a6, a2, CH_INDEX
9:  retw
    .size   silica_rt_chunk_take, . - silica_rt_chunk_take

// silica_rt_chunks_to_heap_from(chunk): an ended actor's chain: every chunk goes back to the heap
// (silica_rt_stack_to_heap).
    .align  4
silica_rt_chunks_to_heap_from:
    entry   a1, 32
1:  beqz    a2, 9f
    l32i    a3, a2, CH_NEXT
    mov     a10, a2
    call8   silica_rt_stack_to_heap
    mov     a2, a3
    j       1b
9:  retw
    .size   silica_rt_chunks_to_heap_from, . - silica_rt_chunks_to_heap_from

// silica_rt_chunks_free_from(chunk): chunk and every chunk above it go back to the heap (the link of
// the chunk below is the caller's to clear): the growth chunks a living actor releases. Each is the
// heap block named in its header, freed from this frame (silica_rt_free clears it), so a release is
// as deep as it was when the chunk was cleared here and pushed on a list: this frame,
// silica_rt_free, silica_rt_zero_block.
    .align  4
    .global silica_rt_chunks_free_from
silica_rt_chunks_free_from:
    entry   a1, 32
1:  beqz    a2, 9f
    l32i    a3, a2, CH_NEXT
    addi    a4, a2, -16
    l32i    a10, a4, 8                  // the heap block the chunk was cut from
    call8   silica_rt_free
    mov     a2, a3
    j       1b
9:  retw
    .size   silica_rt_chunks_free_from, . - silica_rt_chunks_free_from

// silica_rt_chain_bytes(chunk) -> bytes of chunk and every chunk above it.
    .align  4
silica_rt_chain_bytes:
    entry   a1, 32
    movi    a3, 0
1:  beqz    a2, 9f
    l32i    a4, a2, CH_SIZE
    add     a3, a3, a4
    l32i    a2, a2, CH_NEXT
    j       1b
9:  mov     a2, a3
    retw
    .size   silica_rt_chain_bytes, . - silica_rt_chain_bytes

// silica_rt_chain_room(chunk) -> the room chunk and every chunk above it give frames or slabs: what
// lies above each chunk's limit (CH_TOP - CH_LIMIT), so a machine chunk's runtime reserve, and every
// chunk's header and guard band, are not counted. A lowered reservation is charged with this room
// (silica_rt_chunk_next): what a program may hold under stack_policy(n, ...) does not depend on the
// per-image runtime reserve (_silica_rt_depth_reserve) each machine chunk carries.
    .align  4
silica_rt_chain_room:
    entry   a1, 32
    movi    a3, 0
1:  beqz    a2, 9f
    l32i    a4, a2, CH_TOP
    l32i    a5, a2, CH_LIMIT
    sub     a4, a4, a5
    add     a3, a3, a4
    l32i    a2, a2, CH_NEXT
    j       1b
9:  mov     a2, a3
    retw
    .size   silica_rt_chain_room, . - silica_rt_chain_room

// silica_rt_chain_clear(chunk, n): the frames part [CH_USABLE_OFF, size) of chunk and the chunks
// above it, n chunks at most, is cleared (a kept chunk at a dispatch boundary: the header stays live,
// and the guard band holds nothing).
    .align  4
silica_rt_chain_clear:
    entry   a1, 32
1:  beqz    a2, 9f
    beqz    a3, 9f
    addi    a10, a2, CH_USABLE_OFF
    l32i    a11, a2, CH_SIZE
    addi    a11, a11, -CH_USABLE_OFF
    call8   silica_rt_zero_block
    addi    a3, a3, -1
    l32i    a2, a2, CH_NEXT
    j       1b
9:  retw
    .size   silica_rt_chain_clear, . - silica_rt_chain_clear

// silica_rt_chain_trim(&head, keep): the chain keeps its first `keep` chunks and the rest go back to
// the heap (keep 0: the whole chain, head cleared).
    .align  4
silica_rt_chain_trim:
    entry   a1, 32
    mov     a4, a2                      // a4 = the link that ends the kept part
    l32i    a5, a2, 0                   // a5 = the chunk at that link
1:  beqz    a5, 9f
    beqz    a3, 2f
    addi    a3, a3, -1
    addi    a4, a5, CH_NEXT
    l32i    a5, a5, CH_NEXT
    j       1b
2:  movi    a6, 0
    s32i    a6, a4, 0
    mov     a10, a5
    call8   silica_rt_chunks_free_from
9:  retw
    .size   silica_rt_chain_trim, . - silica_rt_chain_trim

// silica_rt_chunk_next(acb, cur, need, cap, headroom, limit extra) -> the chunk to run in above
// cur: cur's retained successor when it holds `need` bytes above its limit, else a fresh chunk
// after cur (a successor chain too small for the need goes back first). 0 when the heap is
// exhausted; -1 when the actor's lowered reservation would be passed. The reservation is charged
// with room, not block bytes (silica_rt_chain_room): a chunk under a lowered reservation is cut so
// that its room is what the reservation has left, so the cap is reached exactly.
    .align  4
    .global silica_rt_chunk_next
silica_rt_chunk_next:
    entry   a1, 64
    s32i    a2, a1, 0                   // acb
    s32i    a3, a1, 4                   // cur
    s32i    a4, a1, 8                   // need
    s32i    a5, a1, 12                  // cap
    s32i    a6, a1, 16                  // headroom
    s32i    a7, a1, 20                  // extra
    l32i    a8, a3, CH_NEXT
    beqz    a8, 2f
    l32i    a9, a8, CH_SIZE
    addi    a9, a9, -CH_USABLE_OFF
    sub     a9, a9, a7                  // usable above the limit
    bltu    a9, a4, 1f
    mov     a2, a8                      // the retained successor serves
    retw
1:  mov     a10, a8                     // too small: the retained chain above cur goes back
    call8   silica_rt_chunks_free_from
    l32i    a3, a1, 4
    movi    a8, 0
    s32i    a8, a3, CH_NEXT
2:  l32i    a10, a1, 4
    l32i    a11, a1, 8
    l32i    a12, a1, 20
    add     a11, a11, a12               // the need, plus the limit's offset in the block
    addi    a11, a11, CH_USABLE_OFF
    s32i    a11, a1, 28                 // the least block that serves
    l32i    a12, a1, 12
    l32i    a13, a1, 16
    call8   silica_rt_chunk_size
    s32i    a10, a1, 24                 // size
    // a lowered reservation caps the room both chains give frames and slabs together
    l32i    a2, a1, 0
    ACB_RESERVE_LD a4, a2, a9
    beqz    a4, 3f
    l32i    a10, a2, ACB_MCHAIN
    call8   silica_rt_chain_room
    mov     a5, a10
    l32i    a10, a2, ACB_ACHAIN
    call8   silica_rt_chain_room
    add     a5, a5, a10                 // a5 = room held now
    ACB_RESERVE_LD a4, a2, a9
    bltu    a4, a5, 8f
    sub     a4, a4, a5                  // a4 = room the reservation has left
    l32i    a6, a1, 8
    bltu    a4, a6, 8f                  // not even the need: the reservation is reached
    l32i    a7, a1, 28
    sub     a7, a7, a6                  // a7 = a block's own part: header, band, the limit's extra
    l32i    a6, a1, 24
    sub     a6, a6, a7                  // a6 = the room of the chunk as sized
    bgeu    a4, a6, 3f
    add     a4, a4, a7                  // cut: the room left plus the block's own part, rounded up
    addi    a4, a4, 15                  // to 16 (and to 64 by the allocator), so the need still fits
    movi    a6, -16
    and     a4, a4, a6
    s32i    a4, a1, 24
3:  l32i    a10, a1, 24
    l32i    a11, a1, 4
    l32i    a12, a1, 20
    call8   silica_rt_chunk_take
    mov     a2, a10
    retw
8:  movi    a2, -1
    retw
    .size   silica_rt_chunk_next, . - silica_rt_chunk_next

// silica_rt_stack_can_grow(sp) -> what a checked runtime frame (rt_state.S rt_sm_val / rt_sc_val, the
// copier's recursion) at sp does when it is not above the limit of the chunk it stands in:
//   1  the running context is an actor (ACB_KIND 0) and sp lies in its current machine chunk: the
//      frame moves to the next chunk (silica_rt_stack_grow);
//   0  sp is on a stack that cannot grow -- main's machine stack (its chunk header, silica_rt_main_mchunk)
//      or this core's scheduler stack, where the scheduler runs and where an actor's exit path runs in
//      the actor's context (silica_rt_actor_end_here) -- with at least STACK_FIXED_ROOM bytes between sp
//      and the stack's lowest usable byte (main: the top of its band): the frame runs where it is;
//   2  such a stack with less room, or an sp on neither: the frame does not run
//      (silica_rt_stack_fixed_exhausted).
// The copier recurses once per level of a value's descriptors and once per node of a value linked
// through a bound `rec` ref, so no fixed stack is sized for every copy: the room is tested at every level.
    .align  4
    .global silica_rt_stack_can_grow
    .type   silica_rt_stack_can_grow, @function
silica_rt_stack_can_grow:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a6, a3, CORE_CURRENT
    mov     a5, a2                      // the checked frame's SP
    beqz    a6, 5f
    l8ui    a4, a6, ACB_KIND
    bnez    a4, 4f
    rur     a4, threadptr               // an actor: grow when that SP lies in its current machine chunk
    l32i    a4, a4, VRG_MCHUNK          // (not on the scheduler stack, where silica_rt_actor_end_here
    l32i    a6, a4, CH_BAND             // runs an exit path in the actor's context)
    bltu    a5, a6, 5f
    l32i    a6, a4, CH_TOP
    bgeu    a5, a6, 5f
    movi    a2, 1
    retw
4:  bnei    a4, KIND_MAIN, 5f
    movi    a4, silica_rt_main_mchunk   // main: [band top, top) of its machine stack
    l32i    a6, a4, CH_BAND
    addi    a6, a6, 64
    l32i    a7, a4, CH_TOP
    j       6f
5:  l32i    a4, a3, CORE_ID             // this core's scheduler stack
    movi    a7, SCHED_STACK_SIZE
    mull    a4, a4, a7
    movi    a6, silica_rt_sched_stacks
    add     a6, a6, a4
    add     a7, a6, a7
6:  movi    a2, 2
    bltu    a5, a6, 9f
    bgeu    a5, a7, 9f
    sub     a4, a5, a6
    movi    a8, STACK_FIXED_ROOM
    bltu    a4, a8, 9f
    movi    a2, 0
9:  retw
    .size   silica_rt_stack_can_grow, . - silica_rt_stack_can_grow

// silica_rt_stack_fixed_exhausted(): a checked runtime frame stands on a stack that cannot grow with
// less than STACK_FIXED_ROOM under it (silica_rt_stack_can_grow answered 2). In main it is main's stack
// overflow, the report an emitted prologue under main's limit ends with (silica_rt_stack_grow): a store
// into main's band. On a scheduler stack no context can be ended in its place (the scheduler has none,
// and an actor in its exit path is ending already): the runtime abort. Never returns.
    .align  4
    .global silica_rt_stack_fixed_exhausted
    .type   silica_rt_stack_fixed_exhausted, @function
silica_rt_stack_fixed_exhausted:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a3, a3, CORE_CURRENT
    beqz    a3, 1f
    l8ui    a4, a3, ACB_KIND
    bnei    a4, KIND_MAIN, 1f
    movi    a4, silica_rt_main_mchunk
    l32i    a4, a4, CH_BAND
    movi    a3, 0
    s32i    a3, a4, 0
2:  j       2b
1:  call8   silica_rt_abort_runtime_stack
3:  j       3b
    .size   silica_rt_stack_fixed_exhausted, . - silica_rt_stack_fixed_exhausted

// silica_rt_stack_grow(frame bytes, real a0) -> (a2 the frame's new a1, a3 its new a0). Called by
// an emitted prologue (control.silica function_prologue) whose frame, still empty, is parked 32
// bytes under the limit -- its caller's a1 is at or above the limit, so the spill areas of the
// parked frame and of this chain never coincide with the caller's. The chain runs inside the
// runtime reserve the limit keeps above the band: its depth plus the 32 bytes
// (silica_rt_stack_grow__stack_extra) is part of _silica_rt_depth_reserve (tools/main_stack_bound.py).
// Does not return in main (the limit crossed is main's fatal overflow) or when a lowered
// reservation is reached (the actor ends with :reservation_exceeded) or the heap is exhausted (the
// actor ends with :out_of_memory, its exit path on the scheduler's stack: silica_rt_grow_fail).
    .set    silica_rt_stack_grow__stack_extra, 32
    .align  4
    .global silica_rt_stack_grow
    .type   silica_rt_stack_grow, @function
silica_rt_stack_grow:
    entry   a1, 48
    s32i    a2, a1, 0                   // frame bytes
    s32i    a3, a1, 4                   // real a0
    call8   silica_rt_current
    mov     a6, a10                     // a6 = the running context
    rur     a7, threadptr
    l32i    a5, a7, VRG_MCHUNK          // a5 = its current machine chunk
    l8ui    a4, a6, ACB_KIND
    bnez    a4, 8f                      // main: the fatal overflow
    mov     a10, a6
    mov     a11, a5
    l32i    a12, a1, 0
    movi    a13, MCHUNK_CAP
    movi    a14, MCHUNK_HEADROOM
    movi    a15, _silica_rt_depth_reserve
    call8   silica_rt_chunk_next
    beqz    a10, 7f
    movi    a4, -1
    beq     a10, a4, 8f
    mov     a5, a10                     // a5 = the chunk the frame moves to
    l32i    a4, a1, 4
    s32i    a4, a5, CH_RET
    // publish: this core's current chunk, its limit and its guard
    rur     a7, threadptr
    s32i    a5, a7, VRG_MCHUNK
    l32i    a4, a5, CH_LIMIT
    s32i    a4, a7, VRG_MLIMIT
    l32i    a4, a5, CH_BAND
    wsr     a4, dbreaka0
    isync
    // this dispatch's peak (ACB_PEAK bits 0-7) and the actor's high water
    l32i    a4, a5, CH_INDEX
    movi    a8, 255
    bltu    a4, a8, 1f
    mov     a4, a8
1:  l32i    a7, a6, ACB_PEAK
    extui   a8, a7, 0, 8
    bgeu    a8, a4, 2f
    movi    a8, -256
    and     a7, a7, a8
    or      a7, a7, a4
    s32i    a7, a6, ACB_PEAK
2:  l32i    a10, a6, ACB_MCHAIN
    call8   silica_rt_chain_bytes
    l32i    a4, a6, ACB_HW_M
    bgeu    a4, a10, 3f
    s32i    a10, a6, ACB_HW_M
3:  l32i    a2, a5, CH_TOP
    l32i    a4, a1, 0
    sub     a2, a2, a4                  // the frame's new a1: its ENTRY size under the chunk's top
    l32i    a3, a1, 4                   // its new a0: the real one's window increment (bits 31:30)
    movi    a4, 0xc0000000              // on the return trampoline's address
    and     a3, a3, a4
    movi    a4, silica_rt_chunk_return
    movi    a7, 0x3fffffff
    and     a4, a4, a7
    or      a3, a3, a4
    // The two words this frame held are zeroed before it is released (spec 12.4.4: zero on release).
    movi    a4, 0
    s32i    a4, a1, 0
    s32i    a4, a1, 4
    retw
7:  // no heap for the chunk: the actor ends with (:explicit, :out_of_memory) (chunk 15 design
    // decision 39: :out_of_memory under the default reservation); its exit path runs on this core's
    // scheduler stack (silica_rt_grow_fail), so the reserve under the limit holds only the growth itself
    call8   silica_rt_grow_fail
8:  // the fault: a store into the current chunk's guard band (main's chunk header names main's band).
    // An actor that reaches it from a checked copier frame first gives back what that copy holds
    // (rt_state.S silica_rt_copier_abandon; nothing when no copy is under way).
    l8ui    a4, a6, ACB_KIND
    bnez    a4, 81f
    call8   silica_rt_copier_abandon
81: l32i    a4, a5, CH_BAND
    movi    a3, 0
    s32i    a3, a4, 0
9:  j       9b
    .size   silica_rt_stack_grow, . - silica_rt_stack_grow

// silica_rt_grow_fail(): the running actor's stack cannot grow for want of heap. It ends as an allocation
// failure ends an actor, (:explicit, :out_of_memory) (an actor another core ended meanwhile keeps that
// reason); its exit path runs on the scheduler's stack (silica_rt_actor_end_here), not under the
// frame that needed the chunk. When that frame is a checked copier frame, what the copy holds outside the
// actor's own chains (rt_state.S silica_rt_copier_abandon) is released first. Never returns.
    .align  4
    .type   silica_rt_grow_fail, @function
silica_rt_grow_fail:
    entry   a1, 32
    call8   silica_rt_copier_abandon    // a copy that needed the chunk: its buffer block and table go back
    THIS_CORE_BLOCK a4, a5
    l32i    a2, a4, CORE_CURRENT
    SCHED_LOCK a8, a9
    l8ui    a8, a2, ACB_ALIVE
    beqz    a8, 1f
    movi    a8, silica_registry_atom_out_of_memory
    l32i    a8, a8, 0
    s16i    a8, a2, ACB_REASON_ATOM
    movi    a8, 4
    s8i     a8, a2, ACB_REASON_TAG
    movi    a8, 0
    s8i     a8, a2, ACB_ALIVE
1:  SCHED_UNLOCK a8, a9
    call8   silica_rt_actor_end_here
3:  j       3b
    .size   silica_rt_grow_fail, . - silica_rt_grow_fail

// silica_rt_actor_end_here(): the running actor, whose reason is already set, ends where it stands:
// ACB_ALIVE 0, its exit path (silica_rt_actor_exit, no root note), then the switch to its core's
// scheduler, as before -- still in the actor's context (CORE_CURRENT is the actor, so the exit path
// keeps its chunks until the recycle, exactly as when it ran on them) -- but not on the actor's own
// stack, under whatever frames ended it: this frame moves (MOVSP) onto the core's scheduler stack,
// below the scheduler's context parked there in its switch to this actor (its saved a1 less a margin
// for the base save areas under that frame), which nothing uses until this context switches back.
// The exit path (~550 bytes of frames) is then no part of the runtime reserve every machine chunk
// keeps (_silica_rt_depth_reserve, tools/main_stack_bound.py). The frames left on the actor's chunks
// are never returned to; the chunks stay allocated until the recycle, so the spill of those frames
// at the switch below still lands in owned memory. Runtime frames on the scheduler stack check no
// limit, and the exit path makes no copy (nothing it calls reaches rt_sm_val / rt_sc_val); a checked
// copier frame that did run here would see that SP is outside the actor's chunk and run in place only
// while STACK_FIXED_ROOM bytes remain above the scheduler stack's bottom (silica_rt_stack_can_grow).
// Used by the traps
// (silica_rt_actor_trap, silica_rt_actor_trap_explicit: every runtime failure of a running actor)
// and by a stack growth that finds no heap (silica_rt_grow_fail). Never returns.
    .set    silica_rt_actor_end_here__stack_bound, 32   // its own frame: the rest runs on the scheduler stack
    .align  4
    .global silica_rt_actor_end_here
    .type   silica_rt_actor_end_here, @function
silica_rt_actor_end_here:
    entry   a1, 32
    THIS_CORE_BLOCK a4, a5
    l32i    a2, a4, CORE_CURRENT
    movi    a3, 0
    s8i     a3, a2, ACB_ALIVE
    l32i    a4, a4, CORE_SCHED
    l32i    a4, a4, ACB_CTX_A1
    addi    a4, a4, -128
    movsp   a1, a4
    mov     a10, a2
    movi    a11, 0                      // a failure: no root note
    call8   silica_rt_actor_exit
    call8   silica_rt_yield_to_sched
3:  j       3b
    .size   silica_rt_actor_end_here, . - silica_rt_actor_end_here

// silica_rt_chunk_return: where a frame that entered a machine chunk returns to. Runs in its
// caller's window with the caller's a0 and a1, the result in a10:a11; a8, a9 and a12-a15 are the
// returned callee's and free. Makes the chunk below current again and jumps to the real return
// address kept in the chunk's header (bits 31:30 hold the window increment; the code's own top
// bits replace them, as RETW does).
    .set    silica_rt_chunk_return__stack_bound, 0
    .align  4
    .global silica_rt_chunk_return
    .type   silica_rt_chunk_return, @function
silica_rt_chunk_return:
    rur     a8, threadptr
    l32i    a9, a8, VRG_MCHUNK          // the chunk being left
    l32i    a12, a9, CH_PREV
    s32i    a12, a8, VRG_MCHUNK
    l32i    a13, a12, CH_LIMIT
    s32i    a13, a8, VRG_MLIMIT
    l32i    a13, a12, CH_BAND
    wsr     a13, dbreaka0
    isync
    l32i    a13, a9, CH_RET
    movi    a14, 0x3fffffff
    and     a13, a13, a14
    movi    a14, silica_rt_chunk_return
    movi    a15, 0xc0000000
    and     a14, a14, a15
    or      a13, a13, a14
    jx      a13
    .size   silica_rt_chunk_return, . - silica_rt_chunk_return

// silica_rt_aux_grow(): called (CALL8) by an emitted reservation whose new SP, already stored in
// VRG_VSP, is below VRG_ALIMIT; the reservation's size is in VRG_ARG. On return VRG_VSP is the
// reservation at the top of the next auxiliary chunk. a2-a7 are the caller's X0-X2 and are kept.
    .align  4
    .global silica_rt_aux_grow
    .type   silica_rt_aux_grow, @function
silica_rt_aux_grow:
    entry   a1, 64
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a5, a1, 12
    s32i    a6, a1, 16
    s32i    a7, a1, 20
    call8   silica_rt_current
    mov     a6, a10                     // a6 = the running context
    rur     a7, threadptr
    l32i    a5, a7, VRG_ACHUNK          // a5 = its current auxiliary chunk
    l32i    a4, a7, VRG_ARG
    s32i    a4, a1, 24                  // the reservation
    l8ui    a4, a6, ACB_KIND
    bnez    a4, 8f                      // main: the fatal overflow
    // the mirror: the live bytes above the SP before the reservation (kept), at most
    // AUX_MIRROR_MAX plus what keeps the new SP's phase mod 16 the same as the old one's
    l32i    a8, a7, VRG_VSP
    l32i    a9, a1, 24
    add     a8, a8, a9                  // kept (VRG_VSP stays as stored until the move below)
    l32i    a9, a5, CH_TOP
    sub     a9, a9, a8                  // live bytes above kept in this chunk
    movi    a10, AUX_MIRROR_MAX + 15
    bgeu    a10, a9, 4f
    neg     a10, a8
    extui   a10, a10, 0, 4
    movi    a9, AUX_MIRROR_MAX
    add     a9, a9, a10
4:  s32i    a9, a1, 28                  // the mirror's size
    mov     a10, a6
    mov     a11, a5
    l32i    a12, a1, 24
    add     a12, a12, a9                // the new chunk holds the mirror and the reservation
    movi    a13, ACHUNK_CAP
    movi    a14, ACHUNK_HEADROOM
    movi    a15, 0
    call8   silica_rt_chunk_next
    beqz    a10, 7f
    movi    a4, -1
    beq     a10, a4, 8f
    mov     a5, a10                     // a5 = the chunk SP moves to
    rur     a7, threadptr
    l32i    a3, a1, 24
    l32i    a4, a7, VRG_VSP
    add     a4, a4, a3                  // SP before the reservation, kept for the release
    s32i    a4, a5, CH_RET
    l32i    a9, a1, 28
    s32i    a9, a5, CH_MIRROR
    s32i    a5, a7, VRG_ACHUNK
    l32i    a4, a5, CH_LIMIT
    s32i    a4, a7, VRG_ALIMIT
    l32i    a4, a5, CH_TOP
    sub     a4, a4, a9                  // the mirror's base: a release reaching it pops the chunk
    s32i    a4, a7, VRG_ATOP
    l32i    a8, a5, CH_RET              // copy [kept, kept + mirror) to [base, top)
    add     a11, a8, a9
    mov     a10, a4
5:  bgeu    a8, a11, 6f
    l32i    a12, a8, 0
    s32i    a12, a10, 0
    addi    a8, a8, 4
    addi    a10, a10, 4
    j       5b
6:  sub     a4, a4, a3
    s32i    a4, a7, VRG_VSP
    l32i    a4, a5, CH_BAND
    wsr     a4, dbreaka1
    isync
    // this dispatch's peak (ACB_PEAK bits 8-15) and the actor's high water
    l32i    a4, a5, CH_INDEX
    movi    a8, 255
    bltu    a4, a8, 1f
    mov     a4, a8
1:  l32i    a7, a6, ACB_PEAK
    extui   a8, a7, 8, 8
    bgeu    a8, a4, 2f
    movi    a8, 0xffff00ff
    and     a7, a7, a8
    slli    a4, a4, 8
    or      a7, a7, a4
    s32i    a7, a6, ACB_PEAK
2:  l32i    a10, a6, ACB_ACHAIN
    call8   silica_rt_chain_bytes
    l32i    a4, a6, ACB_HW_A
    bgeu    a4, a10, 3f
    s32i    a10, a6, ACB_HW_A
3:  l32i    a2, a1, 0
    l32i    a3, a1, 4
    l32i    a4, a1, 8
    l32i    a5, a1, 12
    l32i    a6, a1, 16
    l32i    a7, a1, 20
    retw
7:  call8   silica_rt_region_alloc_failed   // as silica_rt_stack_grow: (:explicit, :out_of_memory)
8:  l32i    a4, a5, CH_BAND
    movi    a3, 0
    s32i    a3, a4, 0
9:  j       9b
    .size   silica_rt_aux_grow, . - silica_rt_aux_grow

// silica_rt_aux_release(): called (CALL8) by an emitted release or restore whose new SP, already
// stored in VRG_VSP, is at or above VRG_ATOP or below VRG_ALIMIT: pops auxiliary chunks until the
// SP is inside the current one. A release that lands exactly on a chunk's top continues at the SP
// kept when the chunk was entered; a restore to an older chunk's address keeps its value. Leaf:
// a2-a7 are the caller's and untouched.
    .align  4
    .global silica_rt_aux_release
    .type   silica_rt_aux_release, @function
silica_rt_aux_release:
    entry   a1, 32
    rur     a15, threadptr
    l32i    a13, a15, VRG_ACHUNK        // a13 = chunk
    l32i    a12, a15, VRG_VSP           // a12 = the target
1:  l32i    a11, a13, CH_PREV
    beqz    a11, 5f                     // the first chunk: the target is wherever it is
    l32i    a10, a13, CH_TOP
    bltu    a10, a12, 3f                // above the top: an older chunk's address
    l32i    a9, a13, CH_MIRROR
    sub     a9, a10, a9                 // the mirror's base
    bltu    a12, a9, 2f
    sub     a12, a12, a9                // emptied into the mirror: continue at the same offset
    l32i    a10, a13, CH_RET            // above where the entering reservation began
    add     a12, a12, a10
    mov     a13, a11
    j       1b
2:  l32i    a10, a13, CH_LIMIT
    bgeu    a12, a10, 5f                // inside this chunk
3:  mov     a13, a11
    j       1b
5:  s32i    a13, a15, VRG_ACHUNK
    s32i    a12, a15, VRG_VSP
    l32i    a10, a13, CH_LIMIT
    s32i    a10, a15, VRG_ALIMIT
    l32i    a10, a13, CH_TOP
    l32i    a9, a13, CH_MIRROR
    sub     a10, a10, a9
    l32i    a11, a13, CH_PREV
    bnez    a11, 6f
    movi    a10, -1
6:  s32i    a10, a15, VRG_ATOP
    l32i    a10, a13, CH_BAND
    wsr     a10, dbreaka1
    isync
    retw
    .size   silica_rt_aux_release, . - silica_rt_aux_release

// silica_rt_actor_stacks_prepare(acb): the scheduler's step before a dispatch of an actor with no
// context: first chunks for each chain it holds none of (its first dispatch, or its algorithm
// released everything) -- under a lowered reservation, first chunks the reservation can hold --
// and the frames the switch lands in at the top of the first machine chunk (silica_rt_ctx_prepare).
    .align  4
silica_rt_actor_stacks_prepare:
    entry   a1, 48
    s32i    a2, a1, 0
    movi    a4, MCHUNK_FIRST
    movi    a5, ACHUNK_FIRST
    ACB_RESERVE_LD a3, a2, a6
    beqz    a3, 1f
    srli    a5, a3, 2                   // a quarter for the auxiliary stack, clamped
    movi    a6, -64
    and     a5, a5, a6
    movi    a6, ACHUNK_LOWERED_MIN
    bgeu    a5, a6, 11f
    mov     a5, a6
11: movi    a6, ACHUNK_FIRST
    bgeu    a6, a5, 12f
    mov     a5, a6
12: sub     a4, a3, a5                  // the rest for the machine stack, clamped
    movi    a6, -64
    and     a4, a4, a6
    movi    a6, MCHUNK_LOWERED_MIN
    bgeu    a4, a6, 13f
    mov     a4, a6
13: movi    a6, MCHUNK_FIRST
    bgeu    a6, a4, 1f
    mov     a4, a6
1:  // The first machine chunk must hold its limit: the band, the runtime reserve the limit keeps
    // above it (silica_rt_chunk_take's extra below) and the headroom a frame starts in. With the
    // reserve larger than MCHUNK_FIRST less those (rt_depth 2560-2800 while the descriptor copier ran
    // inside the reserve, before rt_state.S CHECKED_FRAME), the limit
    // lay ABOVE the chunk's top and the first prologue parked its frame there -- in the heap block
    // next to the chunk -- before calling silica_rt_stack_grow, whose frames and window spills then
    // overwrote that block (free-list links, a supervisor's start trampoline return address).
    movi    a6, _silica_rt_depth_reserve + CH_USABLE_OFF + MCHUNK_HEADROOM + 255
    movi    a7, -256
    and     a6, a6, a7
    bgeu    a4, a6, 14f
    mov     a4, a6
14: s32i    a4, a1, 4
    s32i    a5, a1, 8
    // A lowered reservation smaller than the room these first chunks give (what silica_rt_chain_room
    // counts: each chunk less its header and band, the machine chunk less the runtime reserve too) cannot
    // hold them: the actor ends at this dispatch with (:explicit, :reservation_exceeded) (answer 2).
    beqz    a3, 15f
    add     a6, a4, a5
    movi    a7, _silica_rt_depth_reserve + CH_USABLE_OFF + CH_USABLE_OFF
    sub     a6, a6, a7
    bltu    a3, a6, 8f
15: l32i    a3, a2, ACB_MCHAIN
    bnez    a3, 2f
    l32i    a10, a1, 4
    movi    a11, 0
    movi    a12, _silica_rt_depth_reserve
    call8   silica_rt_chunk_take
    beqz    a10, 7f
    l32i    a2, a1, 0
    s32i    a10, a2, ACB_MCHAIN
    l32i    a4, a2, ACB_HW_M
    l32i    a5, a10, CH_SIZE
    bgeu    a4, a5, 2f
    s32i    a5, a2, ACB_HW_M
2:  l32i    a2, a1, 0
    l32i    a3, a2, ACB_ACHAIN
    bnez    a3, 3f
    l32i    a10, a1, 8
    movi    a11, 0
    movi    a12, 0
    call8   silica_rt_chunk_take
    beqz    a10, 7f
    l32i    a2, a1, 0
    s32i    a10, a2, ACB_ACHAIN
    l32i    a4, a2, ACB_HW_A
    l32i    a5, a10, CH_SIZE
    bgeu    a4, a5, 3f
    s32i    a5, a2, ACB_HW_A
3:  l32i    a2, a1, 0
    l32i    a3, a2, ACB_MCHAIN
    s32i    a3, a2, ACB_MCUR
    l32i    a4, a2, ACB_ACHAIN
    s32i    a4, a2, ACB_ACUR
    l32i    a5, a2, ACB_PEAK            // this dispatch starts in the first chunk of each chain
    movi    a6, 0xffff0000
    and     a5, a5, a6
    movi    a6, 0x0101
    or      a5, a5, a6
    s32i    a5, a2, ACB_PEAK
    mov     a10, a2
    movi    a11, silica_rt_actor_landing
    l32i    a12, a3, CH_TOP
    l32i    a13, a4, CH_TOP
    call8   silica_rt_ctx_prepare
    movi    a2, 0
    retw
7:  movi    a2, 1                       // no memory for a first chunk: the scheduler ends the actor
    retw
8:  movi    a2, 2                       // the lowered reservation cannot hold the first chunks
    retw
    .size   silica_rt_actor_stacks_prepare, . - silica_rt_actor_stacks_prepare

// silica_rt_actor_boundary(acb): the actor's dispatch returned (status ST_BOUNDARY: its stack is
// empty and its context abandoned). Releases what its stack_policy algorithm does not keep, then,
// under the lock, applies a pending migration and ends the actor if asked to, else parks it or
// re-queues it (a pushed actor is the other core's to run as soon as the lock drops, which is why
// the release comes first).
    .align  4
silica_rt_actor_boundary:
    entry   a1, 48
    mov     a10, a2
    call8   silica_rt_actor_release_policy
    movi    a3, 0
    s32i    a3, a2, ACB_CTX_A1          // re-entered afresh at its next dispatch
    SCHED_LOCK a8, a9
    // A call's reply is delivered here, after the release, not where the behaviour returned
    // (silica_rt_actor_main leaves the call node in ACB_ACTIVE_CALL): a caller resumes only once the
    // callee's dispatch boundary has run, so what get_actor_memory_usage tells the caller is what
    // the callee's release algorithm kept, on whichever core either runs. Woken earlier, a caller
    // on the other core resumed while the callee still held the dispatch's chunks. The reply is in
    // the node (and an aggregate one in the caller's chunks), so nothing of this actor's stack is
    // needed; it is delivered before an end requested meanwhile runs the exit path below.
    // A caller that gave up (call_with_timeout, REPLY_ABANDONED) waits for nothing: the reply is
    // dropped and the node, which is this side's alone from the give-up on, goes back here.
    l32i    a5, a2, ACB_ACTIVE_CALL
    beqz    a5, 0f
    s32i    a3, a2, ACB_ACTIVE_CALL
    l32i    a6, a5, MSG_REPLY_SET
    beqi    a6, REPLY_ABANDONED, 14f
    movi    a6, 1
    s32i    a6, a5, MSG_REPLY_SET
    l32i    a10, a5, MSG_CALLER
    beqz    a10, 0f
    call8   silica_rt_wake
    j       0f
14: mov     a10, a5
    call8   silica_rt_free_node
0:  l8ui    a4, a2, ACB_TARGET
    beqz    a4, 1f
    addi    a4, a4, -1
    s8i     a4, a2, ACB_CORE
    movi    a4, 0
    s8i     a4, a2, ACB_TARGET
1:  l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 5f
    l32i    a4, a2, ACB_SB
    beqz    a4, 11f
    l32i    a4, a4, SB_IN_HEAD
    bnez    a4, 2f
11: l32i    a4, a2, ACB_MB_HEAD
    bnez    a4, 2f
    movi    a4, ST_IDLE
    s8i     a4, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    retw
2:  movi    a4, ST_READY
    s8i     a4, a2, ACB_STATUS
    mov     a10, a2
    call8   silica_rt_rq_push
    SCHED_UNLOCK a8, a9
    retw
5:  movi    a4, ST_RUNNING
    s8i     a4, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    mov     a10, a2
    movi    a11, 1                      // ended by remove_actor / kill_abnormal
    call8   silica_rt_actor_exit
    mov     a10, a2
    call8   silica_rt_actor_recycle
    retw
    .size   silica_rt_actor_boundary, . - silica_rt_actor_boundary

// silica_rt_actor_release_policy(acb): the five release algorithms of spec §15.1.2.2 at the
// dispatch boundary, in chunks (the sizes the stack grew by). ACB_PEAK holds how many chunks of
// each chain this dispatch reached; what the algorithm keeps is a prefix of each chain:
//   1 release_on_return   nothing
//   2 keep_last_message   what this dispatch reached (also an unset algorithm)
//   3 track_recent_peak   the most any of the last 32 dispatches reached (the ring)
//   4 release_when_idle   everything, stamped; silica_rt_actor_idle_scan frees it a second later
//   5 keep_high_water     everything
// Every algorithm then clears the kept chunks this dispatch reached (silica_rt_chain_clear), so the
// stack memory a message used is cleared at its boundary whether the chunk goes back or stays; a
// chunk that goes back is cleared by the heap (silica_rt_free).
// An actor holds only what its algorithm keeps. A released chunk goes straight to the heap, cleared on
// release and cleared again by the heap when the memory is next claimed; no chunk is pooled. An idle
// actor that holds no chunk takes first chunks from the heap at its next dispatch
// (silica_rt_actor_stacks_prepare), and when the heap cannot give them it is ended with
// (:explicit, :out_of_memory) (silica_rt_sched_loop). Its state (the state word and the state chain)
// is not stack memory: no release touches it.
    .align  4
silica_rt_actor_release_policy:
    entry   a1, 48
    l32i    a3, a2, ACB_POLICY
    extui   a3, a3, 0, 4
    l32i    a4, a2, ACB_PEAK
    extui   a5, a4, 0, 8                // machine chunks reached
    extui   a6, a4, 8, 8                // auxiliary chunks reached
    movi    a7, 1
    beq     a3, a7, 1f
    movi    a7, 3
    beq     a3, a7, 3f
    movi    a7, 4
    beq     a3, a7, 4f
    movi    a7, 5
    beq     a3, a7, 8f
    j       2f
1:  movi    a5, 0
    movi    a6, 0
    j       2f
3:  // the ring takes this dispatch (nibbles, saturated), then the most any entry holds is kept
    // (an actor without a ring block keeps what this dispatch reached, as keep_last_message)
    l32i    a3, a2, ACB_RING
    beqz    a3, 2f
    extui   a7, a4, 16, 8
    movi    a8, 15
    bltu    a5, a8, 31f
    mov     a5, a8
31: bltu    a6, a8, 32f
    mov     a6, a8
32: slli    a9, a6, 4
    or      a9, a9, a5
    add     a8, a3, a7
    s8i     a9, a8, 0
    addi    a7, a7, 1
    movi    a8, 31
    and     a7, a7, a8
    slli    a7, a7, 16
    movi    a8, 0xff00ffff
    and     a4, a4, a8
    or      a4, a4, a7
    s32i    a4, a2, ACB_PEAK
    movi    a5, 0
    movi    a6, 0
    movi    a7, 0
33: add     a8, a3, a7
    l8ui    a9, a8, 0
    extui   a8, a9, 0, 4
    bgeu    a5, a8, 34f
    mov     a5, a8
34: extui   a8, a9, 4, 4
    bgeu    a6, a8, 35f
    mov     a6, a8
35: addi    a7, a7, 1
    movi    a8, 32
    bltu    a7, a8, 33b
    j       2f
4:  call8   silica_rt_now_ticks
    s32i    a10, a2, ACB_LAST_MSG
    j       8f
2:  addi    a10, a2, ACB_MCHAIN
    mov     a11, a5
    call8   silica_rt_chain_trim
    addi    a10, a2, ACB_ACHAIN
    mov     a11, a6
    call8   silica_rt_chain_trim
8:  l32i    a4, a2, ACB_PEAK            // the kept chunks this dispatch reached are cleared
    l32i    a10, a2, ACB_MCHAIN
    extui   a11, a4, 0, 8
    call8   silica_rt_chain_clear
    l32i    a4, a2, ACB_PEAK
    l32i    a10, a2, ACB_ACHAIN
    extui   a11, a4, 8, 8
    call8   silica_rt_chain_clear
    l32i    a4, a2, ACB_PEAK            // the next dispatch counts from its first chunks
    movi    a8, 0xffff0000
    and     a4, a4, a8
    s32i    a4, a2, ACB_PEAK
    retw
    .size   silica_rt_actor_release_policy, . - silica_rt_actor_release_policy

// silica_rt_actor_idle_scan(core block): at most once a quarter second while this core idles,
// every :release_when_idle actor pinned to it that is parked at a boundary and has had no message
// for a second gives its chunks back to the heap, all of them (spec §15.1.2.2). Under the scheduler lock, so an actor another
// core is ending (status RUNNING there) or waking (READY) is left alone; its own core is the only
// one that dispatches it, and it dispatches it only after popping it under this lock (status
// RUNNING from then on), so no dispatch of the actor overlaps the trim. The heap lock taken inside
// (silica_rt_free) is a leaf lock.
    .align  4
silica_rt_actor_idle_scan:
    entry   a1, 48
    s32i    a2, a1, 0
    call8   silica_rt_now_ticks
    s32i    a10, a1, 4
    l32i    a2, a1, 0
    l32i    a3, a2, CORE_ID
    slli    a3, a3, 2
    movi    a4, silica_rt_idle_scan_at
    add     a3, a3, a4
    l32i    a4, a3, 0
    sub     a5, a10, a4
    movi    a6, IDLE_SCAN_TICKS
    bltu    a5, a6, 7f
    s32i    a10, a3, 0
    SCHED_LOCK a8, a9
    movi    a7, silica_rt_acb_all
    l32i    a7, a7, 0
1:  beqz    a7, 6f
    l8ui    a3, a7, ACB_KIND
    bnez    a3, 2f
    l8ui    a3, a7, ACB_CORE
    l32i    a4, a2, CORE_ID
    bne     a3, a4, 2f
    l8ui    a3, a7, ACB_STATUS
    bnez    a3, 2f                      // ST_IDLE only
    l32i    a3, a7, ACB_POLICY
    extui   a3, a3, 0, 4
    movi    a4, 4
    bne     a3, a4, 2f
    l32i    a3, a7, ACB_MCHAIN
    beqz    a3, 2f
    l32i    a3, a7, ACB_LAST_MSG
    l32i    a4, a1, 4
    sub     a4, a4, a3
    movi    a5, IDLE_RELEASE_TICKS
    bltu    a4, a5, 2f
    addi    a10, a7, ACB_MCHAIN
    movi    a11, 0
    call8   silica_rt_chain_trim
    addi    a10, a7, ACB_ACHAIN
    movi    a11, 0
    call8   silica_rt_chain_trim
2:  l32i    a7, a7, ACB_ALL_NEXT
    j       1b
6:  SCHED_UNLOCK a8, a9
7:  retw
    .size   silica_rt_actor_idle_scan, . - silica_rt_actor_idle_scan

// silica_rt_ctx_prepare(acb, landing, machine top, auxiliary top): fabricate the frames that make
// the next switch into acb land at `landing` with a2 = acb and a1 = top - 64.
//   [top-144, top-128)  a0-a3 of the landing frame (0, top-64, acb, 0), read by _WindowUnderflow8
//                       from 16 bytes under the fake callee frame at top-128
//   [top-76]            the landing frame's caller SP (top), from which a4-a7 are read at top-32
    .align  4
silica_rt_ctx_prepare:
    entry   a1, 32
    addi    a6, a4, -144                // a6 = top - 144; offsets below are relative to it
    movi    a7, 0
    s32i    a7, a6, 0                   // [top-144] a0
    addi    a7, a4, -64
    s32i    a7, a6, 4                   // [top-140] a1 = top - 64
    s32i    a2, a6, 8                   // [top-136] a2 = acb
    movi    a7, 0
    s32i    a7, a6, 12                  // [top-132] a3
    s32i    a4, a6, 68                  // [top-76]  the landing frame's caller SP = top
    s32i    a7, a6, 112                 // [top-32 .. top-16) its a4-a7
    s32i    a7, a6, 116
    s32i    a7, a6, 120
    s32i    a7, a6, 124
    s32i    a7, a6, 16                  // [top-128], [top-124]: the first switch in reads the context's
    s32i    a7, a6, 20                  // write log there (silica_rt_ctx_switch): empty
    movi    a7, 0x3fffffff
    and     a3, a3, a7
    movi    a7, 0x80000000              // call8 window increment in the return address
    or      a3, a3, a7
    s32i    a3, a2, ACB_CTX_A0
    addi    a7, a4, -128
    s32i    a7, a2, ACB_CTX_A1
    s32i    a5, a2, ACB_CTX_VSP
    s32i    a5, a2, ACB_CTX_FLOOR       // an empty dynamic part at the first dispatch
    retw
    .size   silica_rt_ctx_prepare, . - silica_rt_ctx_prepare

// Landing points. Entered by RETW with a1 = top - 64 of the context's stack and a2 = its ACB.
    .align  4
silica_rt_actor_landing:
    mov     a10, a2
    call8   silica_rt_actor_main
1:  j       1b

    .align  4
silica_rt_sched_landing:
    mov     a10, a2
    call8   silica_rt_sched_loop
1:  j       1b

// silica_rt_yield_to_sched(): switch from the running context to this core's scheduler. The
// caller has set its own status under the lock and released it. Returns when the scheduler
// dispatches the context again.
    .align  4
    .global silica_rt_yield_to_sched
silica_rt_yield_to_sched:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a10, a3, CORE_CURRENT
    l32i    a11, a3, CORE_SCHED
    call8   silica_rt_ctx_switch
    retw
    .size   silica_rt_yield_to_sched, . - silica_rt_yield_to_sched

// silica_rt_yield_if_ready(): the running context (main or an actor inside its dispatch) gives its
// core to the contexts already ready there, once, and carries on when its turn comes back: it is
// queued at the tail of its own ready queue and switches to the scheduler. Nothing happens when
// nothing else is ready on this core, or when no context is current (the scheduler itself). It is
// the suspension of a call (§15.1.2: a call is a yield point) for the call_supervisor queries that
// this target answers in the caller's context (rt_supervisors.S: :get_child, :which_children,
// :count_children, ...): without it a loop that polls a supervisor never lets the core's other
// actors run -- the child whose exit the poll waits for, for one -- because nothing preempts here.
    .align  4
    .global silica_rt_yield_if_ready
    .type   silica_rt_yield_if_ready, @function
silica_rt_yield_if_ready:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a2, a3, CORE_CURRENT
    beqz    a2, 9f
    l32i    a5, a3, CORE_SCHED
    beq     a2, a5, 9f
    // lock-free peek first (the idle loop's): most queries find nothing else ready
    l32i    a5, a3, CORE_RQ_HEAD
    bnez    a5, 1f
    l32i    a5, a3, CORE_RQ_HEAD + 4
    bnez    a5, 1f
    l32i    a5, a3, CORE_RQ_HEAD + 8
    beqz    a5, 9f
1:  SCHED_LOCK a8, a9
    movi    a5, ST_READY
    s8i     a5, a2, ACB_STATUS
    mov     a10, a2
    call8   silica_rt_rq_push
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
9:  retw
    .size   silica_rt_yield_if_ready, . - silica_rt_yield_if_ready

// silica_rt_current() -> the running context's ACB (main's pseudo-ACB in main).
    .align  4
    .global silica_rt_current
silica_rt_current:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a2, a3, CORE_CURRENT
    movi    a3, 0
    retw
    .size   silica_rt_current, . - silica_rt_current

// silica_rt_current_actor() -> the running actor's ACB, or 0 in main / the scheduler.
    .align  4
    .global silica_rt_current_actor
silica_rt_current_actor:
    entry   a1, 32
    THIS_CORE_BLOCK a3, a4
    l32i    a2, a3, CORE_CURRENT
    movi    a3, 0
    beqz    a2, 1f
    l8ui    a4, a2, ACB_KIND
    beqz    a4, 1f
    movi    a2, 0
1:  retw
    .size   silica_rt_current_actor, . - silica_rt_current_actor

// ---------------------------------------------------------------------------------------------
// The scheduler loop, one per core, on its own stack.
//
// Pops the next ready context of this core (highest priority first), records it as current, and
// switches to it; the context switches back when it suspends, reaches its dispatch boundary or
// ends. An actor at a boundary has no context to resume: its loop (silica_rt_actor_main) is
// entered afresh at each dispatch, on first chunks taken here when it holds none
// (silica_rt_actor_stacks_prepare), and after the switch back the scheduler releases what its
// stack_policy algorithm does not keep and parks or re-queues it (silica_rt_actor_boundary); so
// the release never runs on the stack being released. A context that was
// ended while parked (kill_abnormal, remove_actor, a fault) is not resumed: its exit path runs here,
// on the scheduler's stack, and its stacks are recycled. When nothing is ready the core spins
// (cross-core wake-ups arrive through the queues under the lock). An idle core spins on a lock-free
// peek of its queues, so its idling does not slow the other core's spawns, casts and calls with lock
// traffic; whatever the peek sees is confirmed under the lock. A program that has gone quiet is not
// ended: main stays parked in wait_for_exit until a request is recorded (spec §15.1.2.5).
//
// Core 0's loop also reads the console's receive side, the program's standard input on this target:
// every pass, idle or between dispatches, pops what waits in the UART RX FIFO through
// rt_console.S silica_rt_console_poll_exit_line, and a completed "exit" line records an exit request
// with value 0 exactly as cast_exit(0) would. The loop is the right reader because it runs only
// while main has yielded (a call, or wait_for_exit), which is when an exit line can be acted on, and
// a dispatch that never returns stops it, as it stops everything else on this cooperative core: no
// line is read until the scheduler runs again. A line read before main reaches wait_for_exit is
// kept as a recorded request, as a line typed early stays buffered in a host's standard input.

    .align  4
    .global silica_rt_sched_loop
    .type   silica_rt_sched_loop, @function
silica_rt_sched_loop:
    entry   a1, 48
    l8ui    a3, a2, ACB_CORE
    slli    a3, a3, 6
    movi    a4, silica_rt_cores
    add     a3, a3, a4                  // a3 = my core block
1:  // core 0: the console's receive side (an "exit" line ends the program, §15.1.2.5)
    l32i    a5, a3, CORE_ID
    bnez    a5, 12f
    call8   silica_rt_console_poll_exit_line
    beqz    a10, 12f
    movi    a10, 0
    movi    a11, 0
    call8   silica_rt_exit_request_record
12: // An image may have foreign code that needs a turn on a core beside the actors
    // (transport_ble_plan.md stage 12: the radio libraries' tasks): it links silica_rt_board_pass,
    // called with the core's number at every pass, idle or between dispatches.
    .weak   silica_rt_board_pass
    movi    a8, silica_rt_board_pass
    beqz    a8, 14f
    l32i    a10, a3, CORE_ID
    callx8  a8
14: // timers whose deadline has passed (spec §22.14.2; silica_rt_timers_fire below): a dispatch
    // boundary or an idle pass, never inside a dispatch; a lock-free peek keeps the idle loop cheap
    call8   silica_rt_timers_fire
    // :release_when_idle actors of this core, a second after their last message (at most every
    // quarter second: a core busy with one actor's calls still frees another's)
    mov     a10, a3
    call8   silica_rt_actor_idle_scan
    // lock-free peek: anything queued?
    l32i    a5, a3, CORE_RQ_HEAD
    bnez    a5, 10f
    l32i    a5, a3, CORE_RQ_HEAD + 4
    bnez    a5, 10f
    l32i    a5, a3, CORE_RQ_HEAD + 8
    bnez    a5, 10f
    movi    a5, 0
    s32i    a5, a3, CORE_BUSY           // this core's own word (get_actor_memory_usage and diagnostics)
    memw
#ifdef SILICA_GUEST
    // Guest of ESP-IDF: nothing is ready, so this scheduler's task blocks instead of spinning, until
    // another core queues work for this one (silica_rt_rq_push wakes it) or one tick passes (timers,
    // the console's exit line and device registers are polled by the passes above). The flag is set
    // before the queues are read again, so a push that missed the flag is seen here.
    movi    a5, 1
    s32i    a5, a3, CORE_ASLEEP
    memw
    l32i    a5, a3, CORE_RQ_HEAD
    l32i    a6, a3, CORE_RQ_HEAD + 4
    or      a5, a5, a6
    l32i    a6, a3, CORE_RQ_HEAD + 8
    or      a5, a5, a6
    bnez    a5, 13f
    call8   silica_guest_idle_wait
13: movi    a5, 0
    s32i    a5, a3, CORE_ASLEEP
    memw
#endif
    j       1b
10: SCHED_LOCK a8, a9
    mov     a10, a3
    call8   silica_rt_rq_pop
    mov     a4, a10                     // a4 = next context
    bnez    a4, 3f
    movi    a5, 0                       // nothing after all
    s32i    a5, a3, CORE_BUSY
    SCHED_UNLOCK a8, a9
    j       1b
3:  l8ui    a5, a4, ACB_STATUS
    movi    a6, ST_DEAD
    beq     a5, a6, 7f                  // ended while queued: only its ACB is left to recycle
    movi    a6, ST_FAULTED
    beq     a5, a6, 6f
    l8ui    a5, a4, ACB_ALIVE
    beqz    a5, 6f                      // ended while parked: exit path here
    movi    a5, ST_RUNNING
    s8i     a5, a4, ACB_STATUS
    movi    a5, 1
    s8i     a5, a4, ACB_ON_CPU          // on this core until the switch back below completes
    s32i    a5, a3, CORE_BUSY
    s32i    a4, a3, CORE_CURRENT
    SCHED_UNLOCK a8, a9
    // an actor at a dispatch boundary has no context: it gets first chunks unless its algorithm
    // kept them, and is entered afresh at the top of its loop
    l32i    a5, a4, ACB_CTX_A1
    bnez    a5, 31f
    // A runtime node at the head of its mailbox (MSG_HANDLER: a monitor's or a link's, "Monitors ... and
    // links" below) is handled here, on this stack, by the routine it names (silica_rt_node_run), so
    // the actor needs no stack for it and its behaviour never sees it. A node of kind 2 is taken off the
    // mailbox first and that is this dispatch: the boundary follows, or the exit path when the routine
    // ended the actor where it stood (ST_FAULTED). The DOWN (a cast node with a routine) is handled where
    // it lies and the mailbox is then served as usual.
    SCHED_LOCK a8, a9
    l32i    a5, a4, ACB_MB_HEAD
    beqz    a5, 37f
    l32i    a6, a5, MSG_HANDLER
    beqz    a6, 37f
    l32i    a6, a5, MSG_KIND
    bnei    a6, 2, 36f
    l32i    a6, a5, MSG_NEXT
    s32i    a6, a4, ACB_MB_HEAD
    bnez    a6, 38f
    s32i    a6, a4, ACB_MB_TAIL
38: SCHED_UNLOCK a8, a9
    mov     a10, a4
    mov     a11, a5
    call8   silica_rt_node_run
    s32i    a2, a3, CORE_CURRENT
    SCHED_LOCK a8, a9
    movi    a5, 0
    s8i     a5, a4, ACB_ON_CPU
    l8ui    a5, a4, ACB_STATUS
    movi    a6, ST_FAULTED
    beq     a5, a6, 6f                  // ended by the routine: its exit path, no root note (lock held)
    movi    a5, ST_BOUNDARY
    s8i     a5, a4, ACB_STATUS
    j       34f
36: SCHED_UNLOCK a8, a9
    mov     a10, a4
    mov     a11, a5
    call8   silica_rt_node_run
    j       39f
37: SCHED_UNLOCK a8, a9
39: mov     a10, a4
    call8   silica_rt_actor_stacks_prepare
    beqz    a10, 31f
    // no memory for its first chunks: the actor ends with (:explicit, :out_of_memory) before it runs
    // (set here: it is not the running context). An actor that has never run comes here, and an idle
    // one whose algorithm released its first chunks. Its exit path follows as for one a runtime node's
    // routine ended (label 6, entered with the lock held)
    // (answer 1), or with (:explicit, :reservation_exceeded) when its lowered reservation cannot hold
    // them (answer 2)
    movi    a5, silica_registry_atom_out_of_memory
    movi    a6, 2
    bne     a10, a6, 30f
    movi    a5, silica_registry_atom_reservation_exceeded
30: l32i    a5, a5, 0
    s16i    a5, a4, ACB_REASON_ATOM
    movi    a5, 4
    s8i     a5, a4, ACB_REASON_TAG
    SCHED_LOCK a8, a9
    movi    a5, 0
    s8i     a5, a4, ACB_ALIVE
    s8i     a5, a4, ACB_ON_CPU
    movi    a5, ST_FAULTED
    s8i     a5, a4, ACB_STATUS
    j       6f
31: mov     a10, a2
    mov     a11, a4
    call8   silica_rt_ctx_switch
    // the context suspended, reached its boundary or ended. It published its status (suspended,
    // waiting, ready again) under the lock BEFORE its switch saved the context, so until here no
    // other core may end, move or resume it (ACB_ON_CPU): an end requested meanwhile only cleared
    // ACB_ALIVE and left the exit path to this core, which runs it now for a context in no queue
    // (suspended, waiting) or unlinked from this core's queue (ready).
    s32i    a2, a3, CORE_CURRENT
    SCHED_LOCK a8, a9
    movi    a5, 0
    s8i     a5, a4, ACB_ON_CPU
    l8ui    a5, a4, ACB_STATUS
    movi    a6, ST_DEAD
    beq     a5, a6, 33f
    movi    a6, ST_BOUNDARY
    beq     a5, a6, 34f
    l8ui    a6, a4, ACB_ALIVE
    bnez    a6, 35f
    movi    a6, ST_SUSPENDED
    beq     a5, a6, 6f
    movi    a6, ST_WAIT_INGRESS
    beq     a5, a6, 6f
    movi    a6, ST_READY
    bne     a5, a6, 35f                 // faulted: queued by the fault hook, label 6 when popped
    mov     a10, a4
    call8   silica_rt_rq_remove
    j       6f
35: SCHED_UNLOCK a8, a9
    j       1b
33: SCHED_UNLOCK a8, a9
    mov     a10, a4
    call8   silica_rt_actor_recycle
    j       1b
34: SCHED_UNLOCK a8, a9
    mov     a10, a4
    call8   silica_rt_actor_boundary
    j       1b
6:  // exit path on behalf of a context that will never run again: a faulted actor (no root note)
    // or one ended while parked (lock held)
    l8ui    a11, a4, ACB_STATUS
    movi    a5, ST_FAULTED
    sub     a11, a11, a5
    movi    a5, ST_RUNNING
    s8i     a5, a4, ACB_STATUS
    s32i    a2, a3, CORE_CURRENT
    SCHED_UNLOCK a8, a9
    mov     a10, a4
    call8   silica_rt_actor_exit
    mov     a10, a4
    call8   silica_rt_actor_recycle
    j       1b
7:  SCHED_UNLOCK a8, a9
    mov     a10, a4
    call8   silica_rt_free_acb
    j       1b
    .size   silica_rt_sched_loop, . - silica_rt_sched_loop

// silica_rt_exit_request_record(lo, hi) -> 1 when this is the first exit request: the int64 value
// (a2 low word, a3 high word) is recorded under the flag and main, if it is parked in wait_for_exit
// (ST_WAITQ), is made ready on core 0's queue;
// 0 when a request was already recorded, which then changes nothing (spec §15.1.2.5: the first
// request wins). Takes the scheduler lock; called from any core (cast_exit) and from core 0's
// scheduler loop (the console exit line). main not yet parked finds the word when it reaches
// wait_for_exit, under the same lock, so no request is lost between the two.
    .align  4
silica_rt_exit_request_record:
    entry   a1, 32
    SCHED_LOCK a8, a9
    movi    a4, silica_rt_exit_flag
    l32i    a5, a4, 0
    bnez    a5, 2f
    movi    a5, 1
    s32i    a5, a4, 0
    movi    a4, silica_rt_exit_request
    s32i    a2, a4, 0
    s32i    a3, a4, 4
    movi    a5, silica_rt_main_acb
    l8ui    a6, a5, ACB_STATUS
    movi    a7, ST_WAITQ
    bne     a6, a7, 1f
    movi    a6, ST_READY
    s8i     a6, a5, ACB_STATUS
    mov     a10, a5
    call8   silica_rt_rq_push
1:  SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
2:  SCHED_UNLOCK a8, a9
    movi    a2, 0
    retw
    .size   silica_rt_exit_request_record, . - silica_rt_exit_request_record

// silica_rt_actor_recycle_stacks(acb): give an ended actor's chunks back, to the heap.
    .align  4
silica_rt_actor_recycle_stacks:
    entry   a1, 32
    l8ui    a3, a2, ACB_KIND
    bnez    a3, 9f
    mov     a10, a2
    call8   silica_rt_actor_note_hw     // the exit diagnostic's deepest-stack figures
    l32i    a10, a2, ACB_MCHAIN
    call8   silica_rt_chunks_to_heap_from
    l32i    a10, a2, ACB_ACHAIN
    call8   silica_rt_chunks_to_heap_from
    movi    a3, 0
    s32i    a3, a2, ACB_MCHAIN
    s32i    a3, a2, ACB_ACHAIN
    s32i    a3, a2, ACB_MCUR
    s32i    a3, a2, ACB_ACUR
9:  retw
    .size   silica_rt_actor_recycle_stacks, . - silica_rt_actor_recycle_stacks

// silica_rt_actor_recycle(acb): the stacks, then the ACB itself.
    .align  4
silica_rt_actor_recycle:
    entry   a1, 32
    l8ui    a3, a2, ACB_KIND
    bnez    a3, 9f
    mov     a10, a2
    call8   silica_rt_actor_recycle_stacks
    mov     a10, a2
    call8   silica_rt_free_acb
9:  retw
    .size   silica_rt_actor_recycle, . - silica_rt_actor_recycle

// ---------------------------------------------------------------------------------------------
// The actor's loop (spec §15.1.2), on the actor's first machine chunk: one dispatch per entry. The
// scheduler enters it afresh for every dispatch (the context is not kept across the boundary, so
// the chunks can be released there) and it ends by parking at the boundary (ST_BOUNDARY) and
// switching to the scheduler, which never resumes it. Frame: [a1, a1+24) the reply tuple buffer
// the behaviour fills through X2 (three 8-byte slots); [a1+24] the node being served.

    .align  4
    .global silica_rt_actor_main
    .type   silica_rt_actor_main, @function
silica_rt_actor_main:
    entry   a1, 80
    // a2 = acb. First dispatch: the supervisor start trampoline runs once (its init on this
    // stack, which grows as the init needs), then whoever waited in spawn for it is woken (the
    // reference spawn returns only after the trampoline ran).
    l32i    a5, a2, ACB_SB
    beqz    a5, 1f
    l32i    a3, a5, SB_TRAMP
    beqz    a3, 1f
    l32i    a4, a5, SB_TRAMP_RAN
    bbsi    a4, 0, 1f                   // TR_RAN: already started
    mov     a10, a2
    movi    a11, 0
    callx8  a3
    SCHED_LOCK a8, a9                   // the spawner's wait word is cleared and read under the lock
    l32i    a4, a5, SB_TRAMP_RAN        // (spawn_common waits until it is 0)
    movi    a6, TR_RAN
    or      a4, a4, a6
    s32i    a4, a5, SB_TRAMP_RAN
    l32i    a4, a5, SB_SPAWN_WAITER
    beqz    a4, 13f
    movi    a6, 0
    s32i    a6, a5, SB_SPAWN_WAITER
    mov     a10, a4
    call8   silica_rt_wake
13: SCHED_UNLOCK a8, a9
1:  // one message: supervision ingress (a supervisor's block) before the standard mailbox
    SCHED_LOCK a8, a9
    l32i    a5, a2, ACB_SB
    beqz    a5, 2f
    l32i    a3, a5, SB_IN_HEAD
    beqz    a3, 2f
    l32i    a4, a3, MSG_NEXT
    s32i    a4, a5, SB_IN_HEAD
    bnez    a4, 11f
    s32i    a4, a5, SB_IN_TAIL
11: l32i    a4, a5, SB_IN_DEPTH
    addi    a4, a4, -1
    s32i    a4, a5, SB_IN_DEPTH
    j       3f
2:  l32i    a3, a2, ACB_MB_HEAD
    beqz    a3, 12f
    l32i    a4, a3, MSG_HANDLER         // a runtime node (it reached the head after the scheduler looked) is
    bnez    a4, 12f                     // the scheduler's to handle, at the boundary: it stays queued
    l32i    a4, a3, MSG_NEXT
    s32i    a4, a2, ACB_MB_HEAD
    bnez    a4, 3f
    s32i    a4, a2, ACB_MB_TAIL
    j       3f
12: // nothing to serve (a supervisor's first dispatch runs only its trampoline): the boundary
    SCHED_UNLOCK a8, a9
    j       6f
3:  SCHED_UNLOCK a8, a9
    s32i    a3, a1, 24
    l32i    a4, a3, MSG_KIND
    movi    a5, 2
    bne     a4, a5, 4f
    // exit notice: a structured payload runs the supervisor's restart logic, never the behaviour
    l32i    a5, a3, MSG_INGRESS_KIND
    bnez    a5, 4f
    l32i    a5, a3, MSG_PAYLOAD
    beqz    a5, 31f
    l32i    a10, a5, 0
    mov     a11, a2
    l32i    a12, a5, 8
    call8   silica_rt_supervisor_maybe_restart
    mov     a12, a10                    // the row the notice was matched to (0: none)
    mov     a13, a11                    // 1 when its child was restarted
    mov     a10, a2
    mov     a11, a5
    call8   silica_rt_sup_exit_report   // to the sink, if one is named (spec §15.4.10.5)
    l32i    a10, a1, 24
    l32i    a10, a10, MSG_PAYLOAD
    call8   silica_rt_exit_payload_free
31: l32i    a10, a1, 24
    call8   silica_rt_free_node
    j       6f
4:  // the behaviour: X0 = message, X1 = state, X2 = reply buffer; X0 back = tuple pointer
    l32i    a8, a2, ACB_BEH
    beqz    a8, 5f                      // a supervisor with no behaviour of its own drops the message
    // ACB_ACTIVE_CALL names the node being served, a cast's as well as a call's: an actor that ends
    // inside its behaviour (a trap, a fault, a kill while it is suspended) never comes back here, so
    // silica_rt_actor_exit completes the call or gives the cast node back. Set only once the
    // behaviour will run: the drop at 5: frees the node, which must not stay named here.
    s32i    a3, a2, ACB_ACTIVE_CALL
    // the FailureReporter's report (MSG_PAYLOAD_OWNED 2) is recorded, so a cast of it is seen
    l32i    a4, a3, MSG_PAYLOAD_OWNED
    movi    a5, 2
    bne     a4, a5, 44f
    l32i    a10, a3, MSG_PAYLOAD
    call8   silica_rt_report_begin
44: mov     a10, a2
    mov     a11, a3
    mov     a12, a1
    call8   silica_rt_run_behaviour
    l32i    a3, a1, 24
    // the message copy is dropped now that the behaviour has read it, unless the new state packs it
    // or (the report) the behaviour sent it on to another actor
    l32i    a4, a3, MSG_PAYLOAD_OWNED
    beqz    a4, 42f
    movi    a5, 0
    s32i    a5, a3, MSG_PAYLOAD_OWNED
    movi    a5, 2
    bne     a4, a5, 45f
    l32i    a10, a3, MSG_PAYLOAD        // the report: handle_report is done with it (the owner
    call8   silica_rt_report_end        // record is cleared); its block is the mailbox buffer below.
    l32i    a3, a1, 24                  // A report sent on was copied by the copier, so the block
                                        // goes back whatever report_end answers.
45: // the mailbox buffer (chunk 15 phase 4a): freed now that the dispatch end has placed the new
    // state's nodes, unless the behaviour's epilogue marked the buffer retained (ACB_SRETAIN: an
    // undescribed word of the state may point into it; it is then kept for the actor's life)
    l32i    a4, a2, ACB_SRETAIN
    movi    a5, 0
    s32i    a5, a2, ACB_SRETAIN
    bnez    a4, 46f
    l32i    a10, a3, MSG_BUF_BLOCK
    beqz    a10, 42f
    s32i    a5, a3, MSG_BUF_BLOCK
    s32i    a5, a3, MSG_BUF_BYTES
    call8   silica_rt_free
    l32i    a3, a1, 24
    j       42f
46: movi    a5, 0
    s32i    a5, a3, MSG_BUF_BLOCK
    s32i    a5, a3, MSG_BUF_BYTES
42: l32i    a4, a3, MSG_KIND
    movi    a6, 1
    // a call: the reply is in the node, which stays in ACB_ACTIVE_CALL; the scheduler delivers it
    // and wakes the caller after this dispatch's release (silica_rt_actor_boundary)
    beq     a4, a6, 6f
    movi    a5, 0
    s32i    a5, a2, ACB_ACTIVE_CALL
5:  l32i    a10, a1, 24
    call8   silica_rt_node_release_payload
    l32i    a10, a1, 24
    call8   silica_rt_free_node
6:  // dispatch boundary: the stack is empty from here on. The scheduler releases what the policy
    // does not keep, applies a pending migration, ends the actor if asked to, else parks or
    // re-queues it for its fair share of the core (§23.1.1): silica_rt_actor_boundary.
    movi    a4, ST_BOUNDARY
    s8i     a4, a2, ACB_STATUS
    memw
    call8   silica_rt_yield_to_sched
9:  j       9b
    .size   silica_rt_actor_main, . - silica_rt_actor_main

// silica_rt_spawn_waiter_wake(acb): the spawner suspended in spawn_common until the supervisor's
// trampoline ran is woken once, by the trampoline's end (actor_main) or by the actor's exit when
// it died before that (a stack overflow in init, for one); otherwise the spawner never returns.
    .align  4
silica_rt_spawn_waiter_wake:
    entry   a1, 32
    l32i    a3, a2, ACB_SB
    beqz    a3, 8f                      // (SCHED_LOCK defines a local 9: of its own)
    SCHED_LOCK a8, a9
    l32i    a4, a3, SB_SPAWN_WAITER
    beqz    a4, 7f
    movi    a5, 0
    s32i    a5, a3, SB_SPAWN_WAITER
    mov     a10, a4
    call8   silica_rt_wake
7:  SCHED_UNLOCK a8, a9
8:  retw
    .size   silica_rt_spawn_waiter_wake, . - silica_rt_spawn_waiter_wake

// silica_rt_run_behaviour(acb, node, reply buffer): calls the behaviour with X0 = message, X1 =
// state, X2 = the buffer, and copies the result out (a call: reply into the node, state into the
// ACB; a cast: state into the ACB). The reply and state slots hold scalars or heap addresses: the
// emitted behaviour epilogue moves a composite reply and a changed composite state into heap blocks
// before returning (actor_memory_budget_plan.md item B, prims_actors.silica), so nothing points into
// the behaviour's frame region once it has returned, and the loop's later frames may reuse it. (Until
// 2026-10-08 this frame was a 1,568-byte pad that kept that region intact, item C.) No call is made
// here after the behaviour returns.
//
// The behaviour returns like every Silica function, with SP at its floor: its result's nodes (the new
// state, a reply's nodes) stay in its frame's dynamic part on the auxiliary stack, where its own callers
// adopt them when it is called as a helper (emitter_core fn_epilogue_adopts, 2026-11-10). This routine
// is the one caller that does not adopt: the dispatch end reads the new state where it lies, and only
// then does SP go back to its value at the call (a7, kept across the CALLX8 by the window rotation and
// across a context switch by the window spill), popping every auxiliary chunk the behaviour took (the
// emitted restore check: below VRG_ALIMIT or at or above VRG_ATOP). The register block is read through
// THREADPTR again after the call: the actor may have resumed on the other core.
    .align  4
silica_rt_run_behaviour:
    entry   a1, 32
    // chunk 15 phase 3c: the convention word's proof bit (0x5C1AC0F5 / F6, bit 2) is the dispatch's
    // proof flag (ACB_SFLAGS; the epilogue may raise it to 2), and the result slot the behaviour writes
    // its tuple into is recorded (ACB_RSLOT) for the epilogue's buffer retires
    l32i    a8, a2, ACB_CONV
    extui   a8, a8, 2, 1
    s32i    a8, a2, ACB_SFLAGS
    movi    a9, 0
    s32i    a9, a2, ACB_SFLAGS + 4
    s32i    a4, a2, ACB_RSLOT
    s32i    a9, a2, ACB_RSLOT + 4
    s32i    a9, a2, ACB_SDESC
    s32i    a9, a2, ACB_SDESC + 4
    l32i    a10, a3, MSG_PAYLOAD
    l32i    a11, a3, MSG_PAYLOAD + 4
    l32i    a12, a2, ACB_STATE
    l32i    a13, a2, ACB_STATE + 4
    mov     a14, a4
    movi    a15, 0
    rur     a7, threadptr               // a7 = SP (VRG_VSP) at the call
    s32i    a9, a7, VRG_WLHEAD          // the dispatch starts with an empty write log (rt_frame.S)
    s32i    a9, a7, VRG_WLOWNER
    l32i    a7, a7, VRG_VSP
    l32i    a8, a2, ACB_BEH
    callx8  a8
    mov     a5, a10                     // a5 = the result tuple
    // The layout follows the tuple's own tag (the image's :reply / :no_reply atoms, emitted by the
    // compiler as silica_rt_reply_tag / silica_rt_no_reply_tag, -1 when unused), not the message
    // kind: a cast that reaches a call-style behaviour (an untraced reference, a registry name,
    // FailureReporter delivery) keeps the returned state and drops the reply, and a call to a
    // cast-style behaviour gets 0. The runtime-internal behaviours write neither tag and keep the
    // message-kind rule.
    l32i    a4, a5, 0
    movi    a6, silica_rt_reply_tag
    l32i    a6, a6, 0
    beq     a4, a6, 2f
    movi    a6, silica_rt_no_reply_tag
    l32i    a6, a6, 0
    beq     a4, a6, 3f
    l32i    a4, a3, MSG_KIND
    movi    a6, 1
    bne     a4, a6, 1f
2:  // (:reply, value, state): reply at +8 (a call only), state at +16
    l32i    a4, a3, MSG_KIND
    movi    a6, 1
    bne     a4, a6, 4f
    l32i    a12, a5, 8
    l32i    a13, a5, 12
    s32i    a12, a3, MSG_REPLY
    s32i    a13, a3, MSG_REPLY + 4
4:  mov     a10, a2                     // the dispatch end places the new state (rt_state.S)
    l32i    a11, a5, 16
    l32i    a12, a5, 20
    call8   silica_rt_state_dispatch_end
    s32i    a10, a2, ACB_STATE
    s32i    a11, a2, ACB_STATE + 4
    j       6f
3:  // a cast-style result to a call: the reply is 0
    l32i    a4, a3, MSG_KIND
    movi    a6, 1
    bne     a4, a6, 1f
    movi    a12, 0
    s32i    a12, a3, MSG_REPLY
    s32i    a12, a3, MSG_REPLY + 4
1:  // (:no_reply, state): state at +8
    mov     a10, a2
    l32i    a11, a5, 8
    l32i    a12, a5, 12
    call8   silica_rt_state_dispatch_end
    s32i    a10, a2, ACB_STATE
    s32i    a11, a2, ACB_STATE + 4
6:  // the state is placed: SP goes back to its value at the call
    rur     a8, threadptr
    s32i    a7, a8, VRG_VSP
    l32i    a9, a8, VRG_ALIMIT
    bltu    a7, a9, 7f
    l32i    a9, a8, VRG_ATOP
    bltu    a7, a9, 8f
7:  call8   silica_rt_aux_release
8:  retw
    .size   silica_rt_run_behaviour, . - silica_rt_run_behaviour

// ---------------------------------------------------------------------------------------------
// Ending an actor (spec §15.1.2.3): notify the supervisor, print the failure report the reference
// prints, complete every outstanding call with the death result (the caller raises actor_not_found), drop the rest of the
// mailbox, remove the registered name, and mark the ACB dead. Runs on the dying actor's stack (its
// own loop found alive == 0, or a trap inside a behaviour) or on the scheduler's / the killer's.

// silica_rt_watch_run(acb): the exit path's call through silica_rt_watch_hook (0: the program never
// called monitor or link, and nothing of "Monitors ... and links" below is in the image; else
// silica_rt_watch_exit). The call goes through a register, and silica_rt_watch_exit calls the routines
// its nodes and halves name through registers too, which tools/main_stack_bound.py cannot follow, so the
// depth is declared. The deepest chain: this frame (32), silica_rt_watch_exit (32), a node's routine
// (rt_mon_h_watch or rt_lnk_h_link, 32), rt_mon_fire or rt_lnk_notify (32), rt_mon_send_down or
// rt_w_send (48), then the deepest of what those call: silica_rt_make_ready (32), silica_rt_rq_push
// (32) and, in a guest image only, silica_guest_wake (512 declared, rt_guest_start.S); or rt_w_node (32),
// silica_rt_alloc_or_null (32), silica_rt_heap_take (32) and, when the heap has no block,
// silica_rt_pools_to_heap (32), silica_rt_free (32) and silica_rt_zero_block (32). 368 bytes on bare
// metal, 752 as a guest; 384 and 768 declared. With alive clear the routines only send: none adds a half, so none reaches the
// state chain's allocation, and a send that finds no memory is dropped (nothing here ends an actor).
// The MEMW orders this read after the store that cleared ACB_ALIVE.
    .align  4
    .global silica_rt_watch_run
    .type   silica_rt_watch_run, @function
silica_rt_watch_run:
    entry   a1, 32
    memw
    movi    a4, silica_rt_watch_hook
    l32i    a4, a4, 0
    beqz    a4, 1f
    mov     a10, a2
    callx8  a4
1:  retw
    .size   silica_rt_watch_run, . - silica_rt_watch_run
#ifdef SILICA_GUEST
    .set    silica_rt_watch_run__stack_bound, 768
#else
    .set    silica_rt_watch_run__stack_bound, 384
#endif

// silica_rt_node_run(acb, node) -> what the node's routine answers: the scheduler's call of a runtime
// node's routine (MSG_HANDLER) for a live actor at its dispatch boundary (silica_rt_sched_loop), on the
// scheduler's stack. Through a register, so the depth is declared: this frame (32), the routine (32),
// rt_w_half_add (32), silica_rt_state_alloc (32), rt_schunk_new (32), silica_rt_alloc_or_null (32),
// silica_rt_heap_take (32), then silica_rt_pools_to_heap (32), silica_rt_free (32) and
// silica_rt_zero_block (32) when the heap has no block: 320 bytes, the deepest of the routines' chains
// for a live actor (they send nothing); 352 declared. rt_w_half_add makes a missing first chunk itself, so silica_rt_state_alloc finds a chain
// and silica_rt_state_chain_init allocates nothing there: no memory comes back as 0 and the routine
// marks the actor (rt_w_fail_oom); no exit path runs inside this call.
    .align  4
    .type   silica_rt_node_run, @function
silica_rt_node_run:
    entry   a1, 32
    l32i    a8, a3, MSG_HANDLER
    mov     a10, a2
    mov     a11, a3
    movi    a12, 0                      // a live actor
    callx8  a8
    mov     a2, a10
    retw
    .size   silica_rt_node_run, . - silica_rt_node_run
    .set    silica_rt_node_run__stack_bound, 352

    .align  4
    .global silica_rt_actor_exit
    .type   silica_rt_actor_exit, @function
silica_rt_actor_exit:
    entry   a1, 32
    // an ending supervisor shuts its children down first (spec §15.4.8.4, §15.4.12.2): their names
    // are free before its own exit reaches its supervisor, which may restart it at once, and their
    // reports precede its own. It is marked ended first, so its restart logic starts nothing more.
    l32i    a4, a2, ACB_SB
    beqz    a4, 1f
    movi    a4, 0
    s8i     a4, a2, ACB_ALIVE
    mov     a10, a2
    call8   silica_rt_sup_shutdown_children
1:  mov     a10, a2
    mov     a11, a3
    call8   silica_rt_actor_exit_body
    retw
    .size   silica_rt_actor_exit, . - silica_rt_actor_exit

// silica_rt_actor_exit_body(acb, root note): the exit path without the children's shutdown, for a
// child that silica_rt_sup_shutdown_children ends (it has no live child left by then: the shutdown
// ends a subtree deepest first, so no exit path nests inside another).
    .align  4
    .global silica_rt_actor_exit_body
    .type   silica_rt_actor_exit_body, @function
silica_rt_actor_exit_body:
    entry   a1, 48
    s32i    a3, a1, 0                   // [a1+0] the root note may print (below)
    movi    a3, 0
    s32i    a3, a1, 4                   // [a1+4] reports queued for this actor as the FailureReporter
    s8i     a3, a2, ACB_ALIVE
    // A child this actor was spawning when it ended (this core's silica_rt_spawn_child,
    // silica_rt_spawn_common: an ACB nothing else names, never scheduled; the word is set only between
    // points where nothing else runs on the core, so an exit that finds it set is the spawner's own)
    // goes back first: its state chain as far as it was built, then the block with its usage ring.
    THIS_CORE a4
    movi    a5, silica_rt_spawn_child
    addx4   a4, a4, a5
    l32i    a5, a4, 0
    beqz    a5, 98f
    movi    a6, 0
    s32i    a6, a4, 0
    s8i     a6, a5, ACB_ALIVE
    mov     a10, a5
    call8   silica_rt_state_chain_free_all
    mov     a10, a5
    call8   silica_rt_free_acb
98:
    // What the ending actor itself holds and its end does not need goes back before anything below
    // allocates (the :down of each monitor, the exit notice, the failure report): an actor that ended
    // because the heap was full would otherwise find no memory for them, and a :down that cannot be
    // allocated is dropped, so its watcher would wait for ever. First its stack chunks, when this path
    // does not stand on them (the scheduler runs it for a context that will never run again; a trap
    // runs it on the actor's own stack, where they stay until the recycle); then the plain casts still
    // queued for it, which its end drops anyway. Calls (their callers get the death result below),
    // runtime nodes (answered by the hook below) and reports queued for a FailureReporter (written
    // below) stay. The lock is taken once: every enqueue that saw the actor alive is complete.
    // (An actor suspended in a call keeps its chunks until the step at 20: below: its replier, on the
    // other core, may be placing the reply into them.)
    THIS_CORE_BLOCK a4, a5
    l32i    a4, a4, CORE_CURRENT
    beq     a4, a2, 97f
    l32i    a4, a2, ACB_WAIT_NODE
    bnez    a4, 97f
    mov     a10, a2
    call8   silica_rt_actor_recycle_stacks
97: SCHED_LOCK a8, a9
    addi    a4, a2, ACB_MB_HEAD         // a4 = the word that links the node examined
96: l32i    a5, a4, 0
    beqz    a5, 94f
    l32i    a6, a5, MSG_KIND
    bnez    a6, 95f
    l32i    a6, a5, MSG_HANDLER
    bnez    a6, 95f
    l32i    a6, a5, MSG_PAYLOAD_OWNED
    beqi    a6, 2, 95f
    l32i    a6, a5, MSG_NEXT
    s32i    a6, a4, 0
    mov     a10, a5
    call8   silica_rt_node_release_payload
    mov     a10, a5
    call8   silica_rt_free_node
    j       96b
95: addi    a4, a5, MSG_NEXT
    j       96b
94: SCHED_UNLOCK a8, a9
    // monitors and links (spec §15.4.8.5-8.6; "Monitors ... and links" below): the hook is set by the
    // program's first monitor() or link(), so an image that uses neither carries none of it. The
    // runtime nodes still in this actor's mailbox are answered and its halves turned into the messages
    // its watchers, its targets and the actors linked to it get (silica_rt_watch_exit), before the
    // mailbox is drained below and while the ACB still carries its identity and reason.
    mov     a10, a2
    call8   silica_rt_watch_run
    // a supervisor that ends inside its start trampoline (its init failed) is marked: its spawner,
    // still waiting in spawn, gets no live actor, and its exit notice holds the ACB (TR_NOTICE)
    l32i    a4, a2, ACB_SB
    beqz    a4, 20f
    l32i    a5, a4, SB_TRAMP
    beqz    a5, 20f
    SCHED_LOCK a8, a9
    l32i    a5, a4, SB_TRAMP_RAN
    bbsi    a5, 0, 21f
    movi    a6, TR_INIT_DEAD
    or      a5, a5, a6
    s32i    a5, a4, SB_TRAMP_RAN
21: SCHED_UNLOCK a8, a9
20: // Under the lock (silica_rt_reply_claim_caller reads MSG_CALLER under it): a reply this actor
    // was placing as a replier stops (its context is abandoned: whoever waits on the mark goes on),
    // and a call it was suspended in must not wake it, nor place a reply into its chunks, later. A
    // reply already being placed is waited for, outside the lock: the replier runs on the other
    // core and only copies, so the wait is bounded, and the chunks go back only after it.
    SCHED_LOCK a8, a9
    movi    a3, 0
    l32i    a4, a2, ACB_ACTIVE_CALL
    beqz    a4, 24f
    s32i    a3, a4, MSG_PLACING
24: l32i    a4, a2, ACB_WAIT_NODE
    beqz    a4, 22f
    s32i    a3, a4, MSG_CALLER
    s32i    a3, a2, ACB_WAIT_NODE
22: SCHED_UNLOCK a8, a9
    beqz    a4, 0f
23: memw
    l32i    a3, a4, MSG_PLACING
    bnez    a3, 23b
0:  movi    a7, 0                       // a7 = "no supervisor" from deliver_exit
    // a supervisor's rows go back here, before the exit notice and the failure report are allocated
    // (the rule above: what the end does not need goes back before it allocates): its children have
    // ended (silica_rt_sup_shutdown_children) and nothing below reads its table. Left to the last
    // walker when one holds the rows, as at the call further down (which then finds nothing).
    mov     a10, a2
    call8   silica_rt_child_table_free
    l32i    a3, a2, ACB_SB
    beqz    a3, 12f
    l32i    a3, a3, SB_SYNC_REPORTED
    bnez    a3, 1f
12:
    // the death is in flight until its report is queued or written: the supervisor may end on this
    // exit, and main with it, before this actor reports (the exit drain waits for the count)
    SCHED_LOCK a8, a9
    movi    a3, silica_rt_report_inflight
    l32i    a4, a3, 0
    addi    a4, a4, 1
    s32i    a4, a3, 0
    SCHED_UNLOCK a8, a9
    mov     a10, a2
    call8   silica_rt_actor_deliver_exit
    mov     a7, a10
    // a root actor's note goes out before its report reaches a registered FailureReporter, which
    // may end the program (cast_exit) once it has the report; a7 = 0 then (no second note below)
    beqz    a7, 17f
    l32i    a3, a1, 0
    beqz    a3, 17f
    movi    a3, silica_rt_root_failure_reporter
    l32i    a3, a3, 0
    beqz    a3, 17f
    movi    a10, silica_rt_root_exit_msg
    call8   silica_rt_puts
    movi    a7, 0
17: mov     a10, a2
    call8   silica_rt_actor_deliver_unwind_report
    SCHED_LOCK a8, a9
    movi    a3, silica_rt_report_inflight
    l32i    a4, a3, 0
    addi    a4, a4, -1
    s32i    a4, a3, 0
    SCHED_UNLOCK a8, a9
1:  // a spawner waiting for this supervisor's start resumes once the report is queued (the hosts'
    // order: the report reaches the FailureReporter before spawn returns)
    mov     a10, a2
    call8   silica_rt_spawn_waiter_wake
    // outstanding calls: the one being served, then every queued call; other messages are dropped
    SCHED_LOCK a8, a9
    l32i    a3, a2, ACB_ACTIVE_CALL
    beqz    a3, 2f
    movi    a4, 0
    s32i    a4, a2, ACB_ACTIVE_CALL
    l32i    a4, a3, MSG_KIND
    movi    a5, 1
    bne     a4, a5, 13f
    mov     a10, a3
    call8   silica_rt_node_release_payload
    mov     a10, a3
    call8   silica_rt_complete_death_locked
    j       2f
13: // the cast (or ingress) node being served: its dispatch never returns, so it goes back here,
    // once. A record copy goes back with it; the report a FailureReporter was handling goes back
    // unless it was sent on (silica_rt_report_end), as at a normal return.
    l32i    a4, a3, MSG_PAYLOAD_OWNED
    movi    a5, 2
    bne     a4, a5, 14f
    movi    a5, 1                       // the report: the owner record cleared, then its block
    s32i    a5, a3, MSG_PAYLOAD_OWNED   // (the mailbox buffer) back as any message copy's
    l32i    a10, a3, MSG_PAYLOAD
    call8   silica_rt_report_end
14: mov     a10, a3
    call8   silica_rt_node_release_payload
15: mov     a10, a3
    call8   silica_rt_free_node
2:  l32i    a3, a2, ACB_MB_HEAD
    beqz    a3, 4f
    l32i    a4, a3, MSG_NEXT
    s32i    a4, a2, ACB_MB_HEAD
    // a report queued for this actor as the FailureReporter (MSG_PAYLOAD_OWNED 2) is kept aside and
    // written once the lock is dropped (55: below), as the hosts write a report queued for a
    // reporter that dies: left for the exit drain it was never seen while main waited in
    // wait_for_exit for the harness's exit line, which waits for that report
    // (actors_addition/failure_reporter_fails_mid_report hung on the board, 2026-11-06)
    l32i    a4, a3, MSG_PAYLOAD_OWNED
    movi    a5, 2
    bne     a4, a5, 21f
    l32i    a4, a1, 4
    s32i    a4, a3, MSG_NEXT
    s32i    a3, a1, 4
    j       2b
21: mov     a10, a3
    call8   silica_rt_node_release_payload
    l32i    a4, a3, MSG_KIND
    movi    a5, 1
    bne     a4, a5, 3f
    mov     a10, a3
    call8   silica_rt_complete_death_locked
    j       2b
3:  mov     a10, a3
    call8   silica_rt_free_node
    j       2b
4:  movi    a4, 0
    s32i    a4, a2, ACB_MB_TAIL
    movi    a5, 0                       // a5 = the ingress, detached under the lock
    l32i    a6, a2, ACB_SB              // a6 = the supervision block, if any
    beqz    a6, 51f
    l32i    a5, a6, SB_IN_HEAD
    s32i    a4, a6, SB_IN_HEAD
    s32i    a4, a6, SB_IN_TAIL
    s32i    a4, a6, SB_IN_DEPTH
51: SCHED_UNLOCK a8, a9
    // the reports queued for this actor as the FailureReporter (2: above): each is written to the
    // console once and taken off the pending list (silica_rt_report_write_block), then its block
    // (the mailbox buffer) and its node go back; a5 (the ingress) and a7 are kept across the calls
55: l32i    a3, a1, 4
    beqz    a3, 56f
    l32i    a4, a3, MSG_NEXT
    s32i    a4, a1, 4
    l32i    a10, a3, MSG_PAYLOAD
    call8   silica_rt_report_write_block
    movi    a4, 1                       // now an ordinary message copy: its block goes back
    s32i    a4, a3, MSG_PAYLOAD_OWNED
    mov     a10, a3
    call8   silica_rt_node_release_payload
    mov     a10, a3
    call8   silica_rt_free_node
    j       55b
56:
    // notices never served go back, their payloads too (a payload holding an actor lets go of it,
    // which may recycle that ACB: outside the lock)
52: beqz    a5, 54f
    l32i    a3, a5, MSG_NEXT
    l32i    a4, a5, MSG_INGRESS_KIND
    bnez    a4, 53f
    l32i    a10, a5, MSG_PAYLOAD
    beqz    a10, 53f
    call8   silica_rt_exit_payload_free
53: mov     a10, a5
    call8   silica_rt_free_node
    mov     a5, a3
    j       52b
54: beqz    a7, 6f
    // the hosts print this note only for a root actor ended by remove_actor / kill_abnormal (its
    // loop finds it ended), never for one that failed (a trap, a fault, actor_not_found)
    l32i    a3, a1, 0
    beqz    a3, 6f
    movi    a10, silica_rt_root_exit_msg
    call8   silica_rt_puts
6:  // registered names (§20.3.1): every slot of the three tables that names this control block
    mov     a10, a2
    call8   silica_rt_registry_forget
7:  // the state chain (chunk 15, rt_state.S) goes back with the actor
    mov     a10, a2                     // the state chain and the release log go back (rt_state.S)
    call8   silica_rt_state_chain_free_all
    movi    a3, 0
    s32i    a3, a2, ACB_STATE
71: mov     a10, a2
    call8   silica_rt_child_table_free
    SCHED_LOCK a8, a9                   // the row is read and stamped under the lock: a supervisor
    l32i    a3, a2, ACB_ROW             // that ends clears its live children's row words under it
    beqz    a3, 72f                     // before it frees the rows (silica_rt_child_table_free)
    movi    a4, 1
    s32i    a4, a3, 56                  // row.exit_done for the supervisor's cascade
72: // an actor this one took on with add_child (no row) keeps no pointer to this ACB once it ends
    // (still under the lock): its later exit is a root actor's, never a notice into whatever actor
    // receives the ACB
    movi    a3, silica_rt_acb_all
    l32i    a3, a3, 0
    movi    a5, 0
73: beqz    a3, 74f
    l32i    a4, a3, ACB_SUP
    bne     a4, a2, 75f
    l32i    a4, a3, ACB_ROW
    bnez    a4, 75f
    s32i    a5, a3, ACB_SUP
75: l32i    a3, a3, ACB_ALL_NEXT
    j       73b
74: SCHED_UNLOCK a8, a9
8:  movi    a3, ST_DEAD
    s8i     a3, a2, ACB_STATUS
    retw
    .size   silica_rt_actor_exit_body, . - silica_rt_actor_exit_body

// silica_rt_reply_claim_caller(node) -> the blocked caller of a call node, or 0 when it has ended.
// Under the lock, so it pairs with the caller's exit path (silica_rt_actor_exit_body clears
// MSG_CALLER under it): a caller returned here is marked as being replied into (MSG_PLACING), and
// its exit path waits until silica_rt_reply_place clears the mark before its chunks go back.
    .align  4
    .global silica_rt_reply_claim_caller
    .type   silica_rt_reply_claim_caller, @function
silica_rt_reply_claim_caller:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l32i    a3, a2, MSG_CALLER
    beqz    a3, 1f
    movi    a4, 1
    s32i    a4, a2, MSG_PLACING
    l32i    a4, a2, MSG_CALL_FLAGS      // a call_with_timeout caller can no longer give up: the copy
    movi    a5, CF_CLAIMED              // goes into its chunks (the mark stays after the copy ends)
    or      a4, a4, a5
    s32i    a4, a2, MSG_CALL_FLAGS
1:  SCHED_UNLOCK a8, a9
    mov     a2, a3
    retw
    .size   silica_rt_reply_claim_caller, . - silica_rt_reply_claim_caller

// silica_rt_reply_place_done(node): the copy into the caller's chunks is complete (or abandoned);
// its stores are ordered before the mark is cleared.
    .align  4
    .global silica_rt_reply_place_done
    .type   silica_rt_reply_place_done, @function
silica_rt_reply_place_done:
    entry   a1, 32
    memw
    movi    a3, 0
    s32i    a3, a2, MSG_PLACING
    memw
    retw
    .size   silica_rt_reply_place_done, . - silica_rt_reply_place_done

// silica_rt_complete_death_locked(node): the call completes with reply set 2 (the target ended
// before replying; the caller raises actor_not_found, spec §16.1.1) and its caller is woken. A node
// whose caller gave up (call_with_timeout, REPLY_ABANDONED) goes back here instead: nothing waits on it.
// Both callers have given back its payload and unlinked it, and touch it no more.
    .align  4
silica_rt_complete_death_locked:
    entry   a1, 32
    l32i    a3, a2, MSG_REPLY_SET
    beqi    a3, REPLY_ABANDONED, 2f
    bnez    a3, 1f
    movi    a3, 0
    s32i    a3, a2, MSG_REPLY
    s32i    a3, a2, MSG_REPLY + 4
    movi    a3, 2
    s32i    a3, a2, MSG_REPLY_SET
    l32i    a10, a2, MSG_CALLER
    beqz    a10, 1f
    call8   silica_rt_wake
1:  retw
2:  mov     a10, a2
    call8   silica_rt_free_node
    retw
    .size   silica_rt_complete_death_locked, . - silica_rt_complete_death_locked

// silica_rt_actor_trap(reason tag, detail): a language-level failure (badarith, case_clause) inside
// the running actor. Ends the actor where it stands (spec §15.1.2: ending is the exception to the
// no-preemption rule): the exit path runs (on the scheduler's stack, silica_rt_actor_end_here), then
// the core's scheduler continues.
// The detail code (1 division by zero, 2 no case arm matched, 0 none) goes into ACB_REASON_ATOM
// for the report's reason line (silica_rt_report_reason). Never returns. Called by rt_console.S
// when the trap happens in an actor.
    .align  4
    .global silica_rt_actor_trap
    .type   silica_rt_actor_trap, @function
silica_rt_actor_trap:
    entry   a1, 32
    mov     a5, a3
    mov     a3, a2
    call8   silica_rt_current_actor
    mov     a2, a10
    beqz    a2, 9f
    s8i     a3, a2, ACB_REASON_TAG
    s16i    a5, a2, ACB_REASON_ATOM
    call8   silica_rt_actor_end_here    // its exit path, on the scheduler's stack
9:  j       9b
    .size   silica_rt_actor_trap, . - silica_rt_actor_trap

// silica_rt_actor_trap_explicit(atom): the running actor fails with failure_reason (:explicit, atom),
// tag 4 and the atom in ACB_REASON_ATOM, ended where it stands as silica_rt_actor_trap ends it for a
// language-level failure (§20.3.1 :duplicate_child_id from rt_supervisors.S). Never returns.
    .align  4
    .global silica_rt_actor_trap_explicit
    .type   silica_rt_actor_trap_explicit, @function
silica_rt_actor_trap_explicit:
    entry   a1, 32
    mov     a3, a2
    call8   silica_rt_current_actor
    mov     a2, a10
    beqz    a2, 9f
    s16i    a3, a2, ACB_REASON_ATOM
    movi    a3, 4
    s8i     a3, a2, ACB_REASON_TAG
    call8   silica_rt_actor_end_here    // its exit path, on the scheduler's stack
9:  j       9b
    .size   silica_rt_actor_trap_explicit, . - silica_rt_actor_trap_explicit

// silica_rt_actor_fault_hook(cause, epc1, excvaddr): called by the fatal trampoline (rt_vectors.S), on the fault
// stack with a single live window, when a CPU exception was raised while an actor was running on
// this core. Returns 0 when the fault is the process's (main, the scheduler, no actor); otherwise
// the actor is ended -- reason (:explicit, :reservation_exceeded) tag 4 for a stack-guard hit (cause
// 1006), :memory_fault tag 3 for anything else -- and this function does not return: the exit path
// is left to the core's scheduler (status FAULTED), whose context is resumed directly.
    .align  4
    .global silica_rt_actor_fault_hook
    .type   silica_rt_actor_fault_hook, @function
// The hook's own exit label is 8, not 9: SCHED_LOCK below defines a local 9 of its own, and every
// `9f` early-out here (no actor on this core: main's fault, the scheduler's) used to land on it, so
// the hook spun S32C1I on a garbage address and faulted itself. The nested path then reported the
// hook's pc, which is what hid the first fault's cause and EPC (design_documents/
// runtime_failure_reporting.md §3.2; actor_memory_budget_plan.md §13).
silica_rt_actor_fault_hook:
    entry   a1, 32
    mov     a12, a3                     // EPC1 and EXCVADDR (arguments 1 and 2), kept for the ACB
    mov     a13, a4
    mov     a5, a2
    movi    a2, 0
    movi    a3, 0
    movi    a4, silica_rt_actors_ready
    l32i    a4, a4, 0
    beqz    a4, 8f
    THIS_CORE_BLOCK a4, a6
    l32i    a6, a4, CORE_CURRENT
    beqz    a6, 8f
    l8ui    a7, a6, ACB_KIND
    bnez    a7, 8f
    // A fault raised while this core holds the scheduler lock (inside a runtime routine working
    // on the run queues, a child table or a mailbox) is the process's: the structures under the
    // lock are half-updated, and the exit path below needs the lock this core already holds, so
    // ending the actor would spin forever on it. Before this the hook took the lock anyway and
    // the program ended through the nested path with the hook's own pc, hiding the cause and the
    // EPC. The lock is released (the other core, if it waits on it, carries on until the process
    // ends; on core 0 the report stalls it first) and 0 is returned: the trampoline reports the
    // ORIGINAL fault (cause, EPC1, EXCVADDR) as a fatal fault, status 70
    // (design_documents/runtime_failure_reporting.md §3.2).
    movi    a7, silica_rt_sched_lock
    l32i    a8, a7, 0
    THIS_CORE a9
    addi    a9, a9, 1
    bne     a8, a9, 3f
    SCHED_UNLOCK a8, a9
    j       8f
    // A fault raised while the actor's foreign call was running (rt_ffi.S silica_rt_ffi_call keeps this
    // core's VRG_FFI word at 1 for the call) is the C code's, whatever the cause -- a bad address, an
    // illegal instruction, a division by zero, a C stack overflow into the FFI chunk's guard band: the
    // actor ends with failure_reason :foreign_fault, tag 5, as the hosted guarded region ends it
    // (porting_for_os_free_targets.md §9.1 rule 2). The word is cleared here: the context is abandoned.
3:  rur     a7, threadptr
    l32i    a8, a7, VRG_FFI
    beqz    a8, 4f
    movi    a8, 0
    s32i    a8, a7, VRG_FFI
    movi    a8, 5
    j       1f
4:  movi    a7, 1006
    movi    a8, 3
    bne     a5, a7, 1f
    movi    a8, 4
    // the stack-guard hit's reason atom, (:explicit, :reservation_exceeded): the word emitter_core
    // xt_runtime_registry_words publishes for this build (-1 in a hand-written image: :unknown).
    // Without it the tag said explicit but ACB_REASON_ATOM kept whatever the slot held, so the
    // report's reason line and a supervisor's failure_reason carried an atom nobody chose.
    movi    a7, silica_registry_atom_reservation_exceeded
    l32i    a7, a7, 0
    s16i    a7, a6, ACB_REASON_ATOM
1:  s8i     a8, a6, ACB_REASON_TAG
    // the exception registers go into the ACB for the device-actor report (EXCCAUSE+1 in a byte, so
    // 0 means none: cause 0 is IllegalInstruction); cause codes from 1001 up are the runtime's own
    movi    a7, 64
    bgeu    a5, a7, 2f
    addi    a7, a5, 1
    s8i     a7, a6, ACB_FAULT_CAUSE
    s32i    a12, a6, ACB_FAULT_EPC
    s32i    a13, a6, ACB_FAULT_VADDR
2:  movi    a7, 0
    s8i     a7, a6, ACB_ALIVE
    movi    a7, ST_FAULTED
    s8i     a7, a6, ACB_STATUS
    // a reply this context was placing is abandoned with it: a caller's exit path waiting on the
    // mark goes on now, not when this core's scheduler reaches the faulted actor (it may be the core
    // that waits)
    l32i    a7, a6, ACB_ACTIVE_CALL
    beqz    a7, 26f
    movi    a8, 0
    memw
    s32i    a8, a7, MSG_PLACING
    memw
26:
    // the report counter was bumped by the trampoline; this fault is handled, not fatal
    movi    a7, silica_rt_fatal_depth   // this core's count (rt_vectors.S FATAL_DEPTH_SLOT)
    THIS_CORE a8
    addx4   a7, a8, a7
    l32i    a8, a7, 0
    addi    a8, a8, -1
    s32i    a8, a7, 0
    // queue the actor so the scheduler runs its exit path, then resume the scheduler context
    SCHED_LOCK a8, a9
    mov     a10, a6
    call8   silica_rt_rq_push
    SCHED_UNLOCK a8, a9
    l32i    a3, a4, CORE_SCHED
    s32i    a3, a4, CORE_CURRENT
    rur     a4, threadptr
    l32i    a5, a3, ACB_CTX_VSP
    s32i    a5, a4, VRG_VSP
    l32i    a5, a3, ACB_CTX_FLOOR
    s32i    a5, a4, VRG_FLOOR
    movi    a5, 0
    s32i    a5, a4, VRG_WLHEAD          // the abandoned context's write log goes with it
    s32i    a5, a4, VRG_WLOWNER
    wsr     a5, dbreakc0
    wsr     a5, dbreakc1
    // the abandoned context may have held the console lock (a fault inside a print)
    call8   silica_rt_console_release_if_mine
    // only this window is live (the trampoline reset WINDOWSTART, then the shim called us), so
    // the RETW below reloads the scheduler's frame from its stack, as a switch does
    rsr     a5, windowbase
    movi    a6, 1
    ssl     a5
    sll     a6, a6
    wsr     a6, windowstart
    rsync
    l32i    a0, a3, ACB_CTX_A0
    l32i    a1, a3, ACB_CTX_A1
    retw
8:  retw
    .size   silica_rt_actor_fault_hook, . - silica_rt_actor_fault_hook

// ---------------------------------------------------------------------------------------------
// spawn

// silica_rt_actor_spawn(X0 init, X1 behaviour, X2 core id, X3 supervisor trampoline, X4 policy)
// -> X0 actor_ref. X3 and X4 arrive in this core's register block (THREADPTR; offsets 0 and 8).
    .align  4
    .global silica_rt_actor_spawn
    .type   silica_rt_actor_spawn, @function
silica_rt_actor_spawn:
    entry   a1, 64
    rur     a8, threadptr
    l32i    a9, a8, 0                   // X3 trampoline
    s32i    a9, a1, 0
    l32i    a9, a8, 8                   // X4 policy
    s32i    a9, a1, 4
    movi    a9, 0
    s32i    a9, a1, 8                   // agent type
    s32i    a9, a1, 12                  // row
    s32i    a9, a1, 16                  // no supervisor to inherit a reserve from
    l32i    a9, a8, 24                  // X6 the initial state's descriptor (chunk 15 phase 3b)
    s32i    a9, a1, 20
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    mov     a15, a1
    call8   silica_rt_spawn_common
    mov     a6, a10
    mov     a2, a12                     // the reference: the identity (§15.1.4; spawn_common's a4:a5)
    mov     a3, a13
    // the first top-level spawn is the root actor wait_for_exit watched in the reference
    beqz    a6, 9f
    movi    a4, silica_rt_wait_root_acb
    l32i    a5, a4, 0
    bnez    a5, 9f
    s32i    a6, a4, 0
9:  retw
    .size   silica_rt_actor_spawn, . - silica_rt_actor_spawn

// silica_rt_actor_spawn_linked(X0 init, X1 behaviour, X2 agent atom, X3 row pointer,
// X4 trampoline) -> X0 actor_ref (the identity). Children of a supervisor inherit the spawner's
// stack policy. silica_rt_actor_spawn_linked_acb is the runtime's own form (rt_supervisors.S):
// X0 = the ACB, a4:a5 (the caller's a12:a13) = the identity.
    .align  4
    .global silica_rt_actor_spawn_linked
    .global silica_rt_actor_spawn_dangerous_linked
    .type   silica_rt_actor_spawn_linked, @function
silica_rt_actor_spawn_linked:
silica_rt_actor_spawn_dangerous_linked:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    mov     a15, a7
    call8   silica_rt_actor_spawn_linked_acb
    mov     a2, a12                     // its a4:a5: the identity
    mov     a3, a13
    retw
    .size   silica_rt_actor_spawn_linked, . - silica_rt_actor_spawn_linked

    .align  4
    .global silica_rt_actor_spawn_linked_acb
    .type   silica_rt_actor_spawn_linked_acb, @function
silica_rt_actor_spawn_linked_acb:
    entry   a1, 64
    rur     a8, threadptr
    l32i    a9, a8, 8                   // X4 trampoline
    s32i    a9, a1, 0
    movi    a9, 0
    s32i    a9, a1, 4                   // policy: inherit (default)
    s32i    a6, a1, 8                   // agent type (X2)
    l32i    a9, a8, 0                   // X3 row
    s32i    a9, a1, 12
    l32i    a9, a8, 16                  // X5 the supervisor (rt_supervisors.S), whose reserve the child inherits
    s32i    a9, a1, 16
    movi    a9, 0
    s32i    a9, a8, 16                  // consumed: a later plain spawn must not inherit from it
    l32i    a9, a8, 32                  // X7 the initial state's descriptor (chunk 15 phase 3b)
    s32i    a9, a1, 20
    movi    a9, 0
    s32i    a9, a8, 32
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    movi    a14, 0                      // core: runtime-assigned
    mov     a15, a1
    call8   silica_rt_spawn_common
    mov     a2, a10
    movi    a3, 0
    mov     a4, a12                     // spawn_common's a4:a5: the identity
    mov     a5, a13
    retw
    .size   silica_rt_actor_spawn_linked_acb, . - silica_rt_actor_spawn_linked_acb

// silica_rt_spawn_common(init lo, init hi, beh lo, beh hi, core, extra*) -> acb
//   extra: [0] trampoline, [4] policy word, [8] agent atom, [12] row, [16] supervisor (reserve source)
    .align  4
silica_rt_spawn_common:
    entry   a1, 64
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    s32i    a5, a1, 12
    s32i    a6, a1, 16
    s32i    a7, a1, 20
    call8   silica_rt_actors_init
    call8   silica_rt_alloc_acb
    mov     a2, a10                     // a2 = acb
    // Until the child is complete only this routine names it. A spawner that ends in here -- no memory
    // for the child's first state, its usage ring or its supervision block, or no identity left -- never
    // comes back, so the block and what hangs from it are named for its end (silica_rt_actor_exit_body),
    // in this core's word: nothing between here and the clearing below yields or changes core.
    THIS_CORE a3
    movi    a4, silica_rt_spawn_child
    addx4   a3, a3, a4
    s32i    a2, a3, 0
    l32i    a3, a1, 0
    s32i    a3, a2, ACB_STATE
    l32i    a3, a1, 4
    s32i    a3, a2, ACB_STATE + 4
    l32i    a3, a1, 8
    s32i    a3, a2, ACB_BEH
    // Spec §16.2.6.4: the calling convention, from the word the emitter writes before the entry of a
    // function declared to return (:reply, ...) (0x5C1AC0F1) or (:no_reply, ...) (0x5C1AC0F2), read
    // through the data-bus alias of the instruction-bus address; anything else is 0 (not checked).
    l32i    a3, a1, 8
    movi    a4, 0
#ifdef SILICA_GUEST
    // Guest of ESP-IDF: the code is in flash, mapped on the instruction bus from 0x42000000, where a
    // word load reads it as an L32R does; no data-bus alias is involved.
    movi    a8, 0x42000000
    bltu    a3, a8, 63f
    movi    a8, 0x44000000
    bgeu    a3, a8, 63f
    addi    a5, a3, -4
    l32i    a5, a5, 0
#else
    // Bare metal: the code is in RAM, read through the data-bus alias, or in flash when the image
    // was built with code there (tools/flash_layout.py), read where it is, as in a guest.
    movi    a8, 0x42000000
    bltu    a3, a8, 60f
    movi    a8, 0x44000000
    bgeu    a3, a8, 63f
    addi    a5, a3, -4
    l32i    a5, a5, 0
    j       61f
60: movi    a8, 0x40378000
    bltu    a3, a8, 63f
    movi    a8, _silica_iram_dram_offset
    sub     a5, a3, a8
    addi    a5, a5, -4
    l32i    a5, a5, 0
61:
#endif
    srli    a6, a5, 4
    movi    a8, 0x5C1AC0F
    bne     a6, a8, 63f
    // The low nibble: bits 0-1 the convention, bit 2 the state-release proof (chunk 15 phase 3c,
    // 0x5C1AC0F5 / F6; silica_rt_run_behaviour reads the bit). The whole nibble is kept; a nibble
    // whose convention bits are 0 or 3 is not checked. Before, any nibble above 2 was dropped to 0,
    // so a proven behaviour had no convention and a cast to a call-only actor was enqueued.
    extui   a4, a5, 0, 4
    extui   a6, a5, 0, 2
    beqz    a6, 62f
    bltui   a6, 3, 63f
62: movi    a4, 0
63: s32i    a4, a2, ACB_CONV
    l32i    a7, a1, 20                  // extra
    l32i    a3, a7, 4
    s32i    a3, a2, ACB_POLICY
    l32i    a3, a7, 8
    s16i    a3, a2, ACB_AGENT
    l32i    a3, a7, 12
    s32i    a3, a2, ACB_ROW
    // the supervisor (spawn_linked's X5; 0 from a plain spawn) is recorded before the actor can
    // run: a child supervisor whose init fails in its start trampoline must find it on its exit
    // path, or its exit notice is dropped as a root's (never restarted, the root-exit note
    // printed). The host records it the same way (prims_actors_runtime_asm, ACB #192).
    l32i    a3, a7, 16
    s32i    a3, a2, ACB_SUP
    l32i    a3, a7, 4                   // the state policy (decision 40): bits 4-5 of the policy word
    extui   a3, a3, 4, 2
    slli    a3, a3, 4
    s32i    a3, a2, ACB_SPOLICY
    // chunk 15 phase 3b (design §5.4): a described initial state is copied into the child's state
    // chain now (rt_state.S silica_rt_state_install), before anything can run it
    l32i    a5, a7, 20
    beqz    a5, 64f
    mov     a10, a2
    l32i    a11, a1, 0
    l32i    a12, a1, 4
    mov     a13, a5
    call8   silica_rt_state_install
64:
    // Identity (§15.1.4): numbered by its spawner -- the supervisor for a row child, else the running
    // actor (main when there is none) -- and entered in the identity table before it can run. A
    // supervisor takes its own position now, in its spawner's order. [a1+24] keeps the identity for
    // the return (the ACB of one that ends in its start may be recycled before the spawn returns).
    l32i    a10, a7, 16
    bnez    a10, 61f
    call8   silica_rt_current_actor
61: call8   silica_rt_spawner_rec
    mov     a11, a10
    mov     a10, a2
    call8   silica_rt_ident_assign
    beqz    a10, 62f
    bnei    a10, 2, 66f
    call8   silica_rt_alloc_failed      // no memory for the identity table: the spawner ends (no lock held)
66: call8   silica_rt_identity_exhausted
62: l32i    a3, a2, ACB_ID
    s32i    a3, a1, 24
    l32i    a3, a2, ACB_ID + 4
    s32i    a3, a1, 28
    l32i    a3, a7, 0
    beqz    a3, 63f
    mov     a10, a2
    call8   silica_rt_spawner_rec
    call8   silica_rt_spawner_position
63: movi    a3, 1
    s8i     a3, a2, ACB_ALIVE
    s8i     a3, a2, ACB_PRIO
    // core: the argument when it names a running core (0 is also "default"), else round robin
    l32i    a3, a1, 16
    movi    a4, silica_rt_ncores
    l32i    a4, a4, 0
    beqz    a3, 1f
    bgeu    a3, a4, 1f
    j       2f
1:  movi    a5, silica_rt_next_core
    l32i    a3, a5, 0
    addi    a6, a3, 1
    bltu    a6, a4, 11f
    movi    a6, 0
11: s32i    a6, a5, 0
2:  s8i     a3, a2, ACB_CORE
    // the stack policy: (reserve rounded to 16) | algorithm. A child spec passes none and inherits
    // its supervisor's. A lowered reserve (the word's top bits, ACB_RESERVE_LD) caps what the
    // chunks of both stacks may hold together; nothing is taken here: the first chunks come at the
    // first dispatch (item F), so a spawn cannot fail for want of stack
    l32i    a3, a2, ACB_POLICY
    bnez    a3, 3f
    l32i    a4, a7, 16
    beqz    a4, 3f
    l32i    a3, a4, ACB_POLICY
    s32i    a3, a2, ACB_POLICY
3:  // :track_recent_peak keeps a ring of the last 32 dispatches: a block of its own
    extui   a3, a3, 0, 4
    movi    a4, 3
    bne     a3, a4, 4f
    movi    a10, RING_SIZE
    call8   silica_rt_alloc_actor
    s32i    a10, a2, ACB_RING
4:  // a supervisor: its supervision block holds the trampoline, and the trampoline must have
    // run before spawn returns: schedule the actor now and suspend the spawner until the actor's
    // first schedule wakes it. The spawner holds the ACB (TR_SPAWNER) until it lets go.
    l32i    a3, a7, 0
    beqz    a3, 70f
    mov     a10, a2
    call8   silica_rt_sb_require
    mov     a6, a10                     // a6 = the supervision block
    THIS_CORE a4                        // the child is complete
    movi    a5, silica_rt_spawn_child
    addx4   a4, a4, a5
    movi    a5, 0
    s32i    a5, a4, 0
    // a child supervisor inherits its supervisor's report sink (spec §15.4.10.5) until it names its own
    l32i    a4, a7, 16                  // X5 = the supervisor (0: a root supervisor)
    beqz    a4, 41f
    l32i    a4, a4, ACB_SB
    beqz    a4, 41f
    l32i    a5, a4, SB_SINK
    s32i    a5, a6, SB_SINK
    l32i    a5, a4, SB_SINK + 4
    s32i    a5, a6, SB_SINK + 4
41: s32i    a3, a6, SB_TRAMP
    movi    a5, TR_SPAWNER
    s32i    a5, a6, SB_TRAMP_RAN
    call8   silica_rt_current
    mov     a4, a10                     // a4 = the spawner
    s32i    a4, a6, SB_SPAWN_WAITER
    SCHED_LOCK a8, a9
    movi    a5, ST_READY
    s8i     a5, a2, ACB_STATUS
    mov     a10, a2
    call8   silica_rt_rq_push
    movi    a5, ST_SUSPENDED
    s8i     a5, a4, ACB_STATUS
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
    // Woken. Only the end of the start (actor_main) or of the actor (silica_rt_spawn_waiter_wake)
    // clears the wait word; any other wake of a suspended context -- an exit notice reaching this
    // spawner's ingress, from a child it started earlier -- must not end the wait: suspend again.
5:  SCHED_LOCK a8, a9
    l32i    a5, a6, SB_SPAWN_WAITER
    beqz    a5, 6f
    movi    a5, ST_SUSPENDED
    s8i     a5, a4, ACB_STATUS
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
    j       5b
6:  SCHED_UNLOCK a8, a9
    // A row child's spawner (rt_supervisors.S by_flavor) commits it to its row and lets go itself.
    // Any other spawner lets go here; an actor that ended inside its start trampoline is no actor
    // to hand out: the ACB returned is silica_rt_dead_acb, a block that is a dead actor for good
    // (its own ACB goes with its last holder), and its identity, returned with it, is dead.
    l32i    a5, a7, 12
    bnez    a5, 7f
    l32i    a5, a6, SB_TRAMP_RAN
    mov     a10, a2
    movi    a11, TR_SPAWNER
    call8   silica_rt_tramp_release
    bbci    a5, TR_INIT_DEAD_BIT, 7f
    movi    a2, silica_rt_dead_acb
    j       7f
70:
    THIS_CORE a4                        // the child is complete
    movi    a5, silica_rt_spawn_child
    addx4   a4, a4, a5
    movi    a5, 0
    s32i    a5, a4, 0
7:  l32i    a4, a1, 24                  // a4:a5 (the caller's a12:a13) = the identity
    l32i    a5, a1, 28
    retw
    .size   silica_rt_spawn_common, . - silica_rt_spawn_common

// ---------------------------------------------------------------------------------------------
// Actor identity (spec §15.1.4)
//
// A reference is its actor's 64-bit identity, position << 32 | child number (X0 = a10:a11: the
// child number in the low word, the position in the high word); never an ACB address. The
// identity table maps an identity to its ACB for every ACB that has not been recycled: open
// addressing, linear probing, a power-of-two capacity grown x2 above half load, backward-shift
// deletion. A slot holds the ACB (0 empty); its key is the ACB's ACB_ID. The table is guarded by
// the scheduler lock. An actor is entered by its spawn before it can run and removed when its ACB
// is recycled (silica_rt_free_acb), so a slot never names a free ACB; an ended actor's ACB, until
// then, is found with ACB_ALIVE 0. ACBs are type-stable (they go to a free list, never back to the
// heap), so an entry point that resolved a reference and then acts on the ACB re-checks ACB_ID
// under the lock where a recycle in between would matter (silica_rt_enqueue_by_id, call).
// Spawner records (8 B: position + 1, 0 none yet; next child number): main's and the runtime's
// (the registries, position 0xFFFFFFFE) are static, an actor's is ACB_SPOS/ACB_SNEXT, a row
// child's its row's ROW_SPOS (rt_supervisors.S), which outlives the child's restarts (§15.4.12.1).

// \rd = home slot of the identity (\lo, \hi) under \mask. \t scratch.
.macro IDT_HASH rd, lo, hi, mask, t
    movi    \t, 0x85EBCA6B
    mull    \rd, \hi, \t
    xor     \rd, \rd, \lo
    movi    \t, 0x9E3779B1
    mull    \rd, \rd, \t
    srli    \rd, \rd, 16
    and     \rd, \rd, \mask
.endm

    .section .bss.silica_rt_actors, "aw", @nobits
    .balign 8
    .global silica_rt_idt
silica_rt_idt:                          // [0] slots  [4] mask (capacity - 1)  [8] count
    .space  12
    .global silica_rt_next_position
silica_rt_next_position:                // set to 1 by silica_rt_actors_init (main is position 0)
    .space  4
    .global silica_rt_main_spawner
silica_rt_main_spawner:                 // position + 1 = 1, set by silica_rt_actors_init
    .space  8
    .global silica_rt_runtime_spawner
silica_rt_runtime_spawner:              // position 0xFFFFFFFE, set by silica_rt_actors_init
    .space  8
    .global silica_rt_spawn_child
silica_rt_spawn_child:                  // per core: the ACB silica_rt_spawn_common is building there (0
    .space  4 * NCORES_MAX              // none); nothing else names it yet, so a spawner that ends inside
                                        // the spawn frees it (silica_rt_actor_exit_body)
    .global silica_rt_spawn_rec_override
silica_rt_spawn_rec_override:
    .space  4
    .global silica_rt_root_failure_reporter_id
silica_rt_root_failure_reporter_id:
    .space  8
    .text

// silica_rt_idt_find_locked(lo, hi) -> a2 = the slot holding it or the empty slot where it would
// go (0: no table yet), a3 = its ACB or 0. Scheduler lock held. Leaf.
    .align  4
    .global silica_rt_idt_find_locked
silica_rt_idt_find_locked:
    entry   a1, 32
    movi    a8, silica_rt_idt
    l32i    a9, a8, 0
    l32i    a10, a8, 4
    beqz    a9, 68f
    IDT_HASH a11, a2, a3, a10, a12
61: addx4   a12, a11, a9
    l32i    a13, a12, 0
    beqz    a13, 65f
    l32i    a14, a13, ACB_ID
    bne     a14, a2, 62f
    l32i    a14, a13, ACB_ID + 4
    beq     a14, a3, 65f
62: addi    a11, a11, 1
    and     a11, a11, a10
    j       61b
65: mov     a2, a12
    mov     a3, a13
    retw
68: movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_idt_find_locked, . - silica_rt_idt_find_locked

// silica_rt_idt_grow_locked() -> 0: twice the capacity (64 the first time); 1: no memory for the new
// table (the old one stays as it is). Scheduler lock held; the heap has its own leaf lock.
    .align  4
silica_rt_idt_grow_locked:
    entry   a1, 32
    movi    a2, silica_rt_idt
    l32i    a3, a2, 0                   // a3 = old slots
    l32i    a4, a2, 4                   // a4 = old mask
    movi    a5, 64
    beqz    a3, 61f
    addi    a5, a4, 1
    slli    a5, a5, 1                   // a5 = new capacity
61: slli    a10, a5, 2
    call8   silica_rt_alloc_or_null
    bnez    a10, 60f
    movi    a2, 1
    retw
60: mov     a6, a10
    slli    a11, a5, 2
    call8   silica_rt_zero_block
    movi    a2, silica_rt_idt
    s32i    a6, a2, 0
    addi    a7, a5, -1
    s32i    a7, a2, 4
    beqz    a3, 69f
    movi    a7, 0                       // a7 = old index
62: addx4   a6, a7, a3
    l32i    a6, a6, 0
    beqz    a6, 63f
    l32i    a10, a6, ACB_ID
    l32i    a11, a6, ACB_ID + 4
    call8   silica_rt_idt_find_locked
    s32i    a6, a10, 0
63: addi    a7, a7, 1
    bgeu    a4, a7, 62b
    mov     a10, a3
    call8   silica_rt_free
69: movi    a2, 0
    retw
    .size   silica_rt_idt_grow_locked, . - silica_rt_idt_grow_locked

// silica_rt_idt_insert_locked(acb) -> 0: its ACB_ID resolves from now on; 1: the table had to grow and
// there was no memory (nothing entered). Scheduler lock held.
    .align  4
silica_rt_idt_insert_locked:
    entry   a1, 32
    movi    a8, silica_rt_idt
    l32i    a9, a8, 0
    beqz    a9, 61f
    l32i    a10, a8, 8
    addi    a10, a10, 1
    slli    a10, a10, 1
    l32i    a11, a8, 4
    addi    a11, a11, 1
    bgeu    a11, a10, 62f
61: call8   silica_rt_idt_grow_locked
    beqz    a10, 62f
    movi    a2, 1
    retw
62: l32i    a10, a2, ACB_ID
    l32i    a11, a2, ACB_ID + 4
    call8   silica_rt_idt_find_locked
    s32i    a2, a10, 0
    movi    a8, silica_rt_idt
    l32i    a9, a8, 8
    addi    a9, a9, 1
    s32i    a9, a8, 8
    movi    a2, 0
    retw
    .size   silica_rt_idt_insert_locked, . - silica_rt_idt_insert_locked

// silica_rt_idt_remove_locked(acb): its identity no longer resolves (the ACB is being recycled).
// Entries after it in the probe run shift back into the hole unless that moves them before their
// home slot. Scheduler lock held.
    .align  4
    .global silica_rt_idt_remove_locked
silica_rt_idt_remove_locked:
    entry   a1, 32
    mov     a7, a2
    l32i    a10, a2, ACB_ID
    l32i    a11, a2, ACB_ID + 4
    call8   silica_rt_idt_find_locked
    bne     a11, a7, 69f
    movi    a8, silica_rt_idt
    l32i    a3, a8, 0                   // a3 = slots
    l32i    a4, a8, 4                   // a4 = mask
    sub     a5, a10, a3
    srli    a5, a5, 2                   // a5 = the hole
    mov     a6, a5                      // a6 = the entry looked at
61: addi    a6, a6, 1
    and     a6, a6, a4
    addx4   a8, a6, a3
    l32i    a2, a8, 0
    beqz    a2, 65f
    l32i    a9, a2, ACB_ID
    l32i    a10, a2, ACB_ID + 4
    IDT_HASH a11, a9, a10, a4, a12
    sub     a12, a6, a11
    and     a12, a12, a4                // its distance from home
    sub     a13, a6, a5
    and     a13, a13, a4                // the hole's distance behind it
    bltu    a12, a13, 61b
    addx4   a9, a5, a3
    s32i    a2, a9, 0
    mov     a5, a6
    j       61b
65: addx4   a9, a5, a3
    movi    a10, 0
    s32i    a10, a9, 0
    movi    a8, silica_rt_idt
    l32i    a9, a8, 8
    addi    a9, a9, -1
    s32i    a9, a8, 8
69: retw
    .size   silica_rt_idt_remove_locked, . - silica_rt_idt_remove_locked

// silica_rt_ref_acb(lo, hi) -> the ACB with this identity (alive or ended, not yet recycled), or 0.
    .align  4
    .global silica_rt_ref_acb
    .type   silica_rt_ref_acb, @function
silica_rt_ref_acb:
    entry   a1, 32
    SCHED_LOCK a8, a9
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_idt_find_locked
    mov     a2, a11
    SCHED_UNLOCK a8, a9
    movi    a3, 0
    retw
    .size   silica_rt_ref_acb, . - silica_rt_ref_acb

// silica_rt_ref_alive(lo, hi) -> 1 when the identity names an actor that is alive, else 0.
    .align  4
    .global silica_rt_ref_alive
    .type   silica_rt_ref_alive, @function
silica_rt_ref_alive:
    entry   a1, 32
    SCHED_LOCK a8, a9
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_idt_find_locked
    movi    a2, 0
    beqz    a11, 61f
    l8ui    a2, a11, ACB_ALIVE
61: SCHED_UNLOCK a8, a9
    movi    a3, 0
    retw
    .size   silica_rt_ref_alive, . - silica_rt_ref_alive

// silica_rt_acb_ident(acb) -> X0 = its identity (all ones for 0: the identity no actor has).
    .align  4
    .global silica_rt_acb_ident
    .type   silica_rt_acb_ident, @function
silica_rt_acb_ident:
    entry   a1, 32
    beqz    a2, 61f
    l32i    a3, a2, ACB_ID + 4
    l32i    a2, a2, ACB_ID
    retw
61: movi    a2, -1
    movi    a3, -1
    retw
    .size   silica_rt_acb_ident, . - silica_rt_acb_ident

// silica_rt_spawner_rec(acb or 0) -> the spawner record of that actor (main's, or the runtime's
// while silica_rt_spawn_rec_override names it, for 0).
    .align  4
    .global silica_rt_spawner_rec
silica_rt_spawner_rec:
    entry   a1, 32
    beqz    a2, 63f
    l32i    a3, a2, ACB_SUP
    beqz    a3, 62f
    l32i    a3, a2, ACB_ROW
    beqz    a3, 62f
    addi    a2, a3, ROW_SPOS
    retw
62: addi    a2, a2, ACB_SPOS
    retw
63: movi    a2, silica_rt_spawn_rec_override
    l32i    a2, a2, 0
    bnez    a2, 64f
    movi    a2, silica_rt_main_spawner
64: retw
    .size   silica_rt_spawner_rec, . - silica_rt_spawner_rec

// silica_rt_spawner_position_locked(rec) -> position + 1, given now from the global counter when the
// record has none; 0 when positions are exhausted. Scheduler lock held.
    .align  4
silica_rt_spawner_position_locked:
    entry   a1, 32
    l32i    a4, a2, 0
    bnez    a4, 62f
    movi    a5, silica_rt_next_position
    l32i    a4, a5, 0
    movi    a6, 0xFFFFFFFE
    bgeu    a4, a6, 61f
    addi    a6, a4, 1
    s32i    a6, a5, 0
    addi    a4, a4, 1
    s32i    a4, a2, 0
62: mov     a2, a4
    retw
61: movi    a2, 0
    retw
    .size   silica_rt_spawner_position_locked, . - silica_rt_spawner_position_locked

// silica_rt_spawner_position(rec): the record takes its position now (a supervisor, when spawned).
    .align  4
    .global silica_rt_spawner_position
silica_rt_spawner_position:
    entry   a1, 32
    SCHED_LOCK a8, a9
    mov     a10, a2
    call8   silica_rt_spawner_position_locked
    SCHED_UNLOCK a8, a9
    retw
    .size   silica_rt_spawner_position, . - silica_rt_spawner_position

// silica_rt_ident_assign(acb, rec) -> 0 (ACB_ID set, in the table), 1 the spawner's numbers are
// exhausted, 2 no memory to grow the identity table (the ACB has no identity again; the child number
// is spent).
    .align  4
    .global silica_rt_ident_assign
silica_rt_ident_assign:
    entry   a1, 32
    SCHED_LOCK a8, a9
    mov     a10, a3
    call8   silica_rt_spawner_position_locked
    beqz    a10, 67f
    addi    a4, a10, -1                 // a4 = position
    l32i    a5, a3, 4                   // a5 = child number
    movi    a6, -1
    beq     a5, a6, 67f
    addi    a6, a5, 1
    s32i    a6, a3, 4
    s32i    a5, a2, ACB_ID
    s32i    a4, a2, ACB_ID + 4
    mov     a10, a2
    call8   silica_rt_idt_insert_locked
    bnez    a10, 68f
    SCHED_UNLOCK a8, a9
    movi    a2, 0
    retw
67: SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
68: movi    a6, -1
    s32i    a6, a2, ACB_ID
    s32i    a6, a2, ACB_ID + 4
    SCHED_UNLOCK a8, a9
    movi    a2, 2
    retw
    .size   silica_rt_ident_assign, . - silica_rt_ident_assign

// silica_rt_identity_exhausted(): the spawner ran out of child numbers or positions (§15.1.4). The
// running actor fails with (:explicit, :identity_exhausted); in main the atom's name on the console,
// exit status 1. Never returns.
    .align  4
    .global silica_rt_identity_exhausted
silica_rt_identity_exhausted:
    entry   a1, 32
    call8   silica_rt_current_actor
    beqz    a10, 61f
    movi    a10, silica_registry_atom_identity_exhausted
    l32i    a10, a10, 0
    call8   silica_rt_actor_trap_explicit
61: movi    a10, silica_rt_identity_exhausted_msg
    call8   silica_rt_main_fail_exit
    j       61b
    .size   silica_rt_identity_exhausted, . - silica_rt_identity_exhausted

// silica_rt_enqueue_by_id(lo, hi, node) -> 0 enqueued on the live actor with that identity, 1 there
// is none (no such actor, or it has ended): resolution and enqueue are one critical section, so a
// recycle in between cannot deliver to another actor.
    .align  4
silica_rt_enqueue_by_id:
    entry   a1, 32
    SCHED_LOCK a8, a9
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_idt_find_locked
    beqz    a11, 68f
    mov     a2, a11
    l8ui    a5, a2, ACB_ALIVE
    beqz    a5, 68f
    l32i    a5, a2, ACB_CONV            // a cast to a call-only actor (§16.2.6.4): nothing enqueued
    extui   a5, a5, 0, 2                // the convention bits under the proof bit
    beqi    a5, 1, 67f
    movi    a5, 0
    s32i    a5, a4, MSG_NEXT
    l32i    a5, a2, ACB_MB_TAIL
    beqz    a5, 61f
    s32i    a4, a5, MSG_NEXT
    s32i    a4, a2, ACB_MB_TAIL
    j       62f
61: s32i    a4, a2, ACB_MB_HEAD
    s32i    a4, a2, ACB_MB_TAIL
62: mov     a10, a2
    call8   silica_rt_make_ready
    SCHED_UNLOCK a8, a9
    movi    a2, 0
    retw
67: SCHED_UNLOCK a8, a9
    movi    a2, 2
    retw
68: SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
    .size   silica_rt_enqueue_by_id, . - silica_rt_enqueue_by_id

// silica_rt_cast_try(X0 reference, X1 message, X2 the mailbox buffer's bytes, X3 its block (0, 0:
// an inline message; chunk 15 phase 4a, silica_rt_message_buffer)) -> 1 enqueued, 0 no live actor,
// 2 the target is call-only (§16.2.6.4) (either way the message is dropped: the buffer goes back;
// a report's block is not freed here: it stays the caller's, which takes it off the pending list
// first).
// silica_rt_cast_report_try: the same for the FailureReporter's report (silica_rt_actor_deliver_
// unwind_report): X1 = X3 = the heap block holding the report string, X2 its bytes; the node's
// payload is marked 2 (a report: silica_rt_report_begin at its dispatch, the block freed after
// handle_report as a mailbox buffer). Frame: [0] the owned mark for a block (1 or 2).
// It runs on an exit path, where the sender is an actor that is already ending, so no memory for the
// node never ends anybody: the answer is 0 (not enqueued), the block is still the caller's, and the
// caller writes the text to the console instead. The entry has its own allocation step for that
// reason: sharing silica_rt_cast_try's (which ends the sender through silica_rt_alloc_failed) put the
// exit path inside the allocation-failure path it is reached from, an unbounded recursion at run time
// (a dying actor with no memory for its report's node ended again, and again) and in the call graph
// tools/main_stack_bound.py walks, which then sized no runtime reserve at all.
    .align  4
    .global silica_rt_cast_report_try
    .type   silica_rt_cast_report_try, @function
silica_rt_cast_report_try:
    entry   a1, 48
    movi    a8, 2
    s32i    a8, a1, 0
    mov     a10, a4
    call8   silica_rt_report_escape_check
    rur     a8, threadptr
    l32i    a7, a8, 0                   // X3 = the report's block, X2 its bytes
    call8   silica_rt_alloc_node_or_null
    beqz    a10, 1f
    j       silica_rt_cast_try_node
1:  movi    a2, 0                       // no memory for the node: not enqueued
    movi    a3, 0
    retw
    .size   silica_rt_cast_report_try, . - silica_rt_cast_report_try

    .align  4
    .global silica_rt_cast_try
    .type   silica_rt_cast_try, @function
silica_rt_cast_try:
    entry   a1, 48
    movi    a8, 1
    s32i    a8, a1, 0
    mov     a10, a4
    call8   silica_rt_report_escape_check
    rur     a8, threadptr
    l32i    a7, a8, 0                   // X3 = the mailbox buffer's block (chunk 15 phase 4a), X2 its bytes
    call8   silica_rt_alloc_node_or_null
    bnez    a10, silica_rt_cast_try_node
    // no memory for the node: the sender ends with (:explicit, :out_of_memory); the message's buffer,
    // which nothing else names, goes back first (no lock is held here)
    mov     a10, a7
    call8   silica_rt_free              // (0 is ignored)
    call8   silica_rt_alloc_failed
// both entries continue here with a10 = the node, a7 = the block, [a1+0] = the owned mark
silica_rt_cast_try_node:
    mov     a8, a10                     // a8 = node
    s32i    a4, a8, MSG_PAYLOAD
    s32i    a5, a8, MSG_PAYLOAD + 4
    s32i    a7, a8, MSG_BUF_BLOCK
    s32i    a6, a8, MSG_BUF_BYTES
    movi    a9, 0
    beqz    a7, 60f
    l32i    a9, a1, 0                   // 1 a message copy, 2 a report
60: s32i    a9, a8, MSG_PAYLOAD_OWNED
    mov     a6, a8                      // a6 = node
    mov     a10, a2
    mov     a11, a3
    mov     a12, a6
    call8   silica_rt_enqueue_by_id
    bnez    a10, 61f
    movi    a2, 1
    movi    a3, 0
    retw
61: mov     a2, a10                     // 1 dead, 2 convention mismatch
    mov     a10, a6
    call8   silica_rt_free_node
    beqz    a7, 62f
    // a report's block (mark 2) is on the pending list and stays the caller's: it takes the block off
    // the list and then frees it. Freed here as well it was freed twice, the second time after the
    // other core could have been given the block.
    l32i    a9, a1, 0
    beqi    a9, 2, 62f
    mov     a10, a7
    call8   silica_rt_free
62: addi    a2, a2, -1                  // -> 0 / 2
    slli    a2, a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_cast_try, . - silica_rt_cast_try

// ---------------------------------------------------------------------------------------------
// Messages

// silica_rt_enqueue_message(acb, node): onto the standard mailbox; a parked actor becomes ready.
    .align  4
silica_rt_enqueue_message:
    entry   a1, 32
    SCHED_LOCK a8, a9
    movi    a4, 0
    s32i    a4, a3, MSG_NEXT
    l32i    a4, a2, ACB_MB_TAIL
    beqz    a4, 1f
    s32i    a3, a4, MSG_NEXT
    s32i    a3, a2, ACB_MB_TAIL
    j       2f
1:  s32i    a3, a2, ACB_MB_HEAD
    s32i    a3, a2, ACB_MB_TAIL
2:  mov     a10, a2
    call8   silica_rt_make_ready
    SCHED_UNLOCK a8, a9
    retw
    .size   silica_rt_enqueue_message, . - silica_rt_enqueue_message

// silica_rt_enqueue_ingress(acb, node) -> 0 ok, 1 not queued (the caller gives the node back): a
// dead target, or a full ingress (INGRESS_LIMIT). A full ingress ends its owner when it has a
// supervisor: failure_reason (:explicit, :ingress_full), tag 4, marked ended and, when parked or
// suspended, made ready, so its own core's scheduler runs its exit path (as
// rt_supervisors.S silica_rt_sup_end_elsewhere): its children are shut down, its queued notices go
// with it, and its supervisor gets its exit and decides. Every later notice finds it dead. A full
// ingress of an actor with no supervisor (a root supervisor) ends the program
// (silica_rt_abort_ingress_full).
    .align  4
silica_rt_enqueue_ingress:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 8f
    // The target's supervision block, made now for an actor that became a parent through add_child.
    // Not silica_rt_sb_require: that one ends the running actor when there is no memory
    // (silica_rt_alloc_actor), and here the scheduler lock is held and the running actor, if any, is
    // usually a child on its own exit path -- ending it would start that exit path again inside
    // itself and wait for ever on the lock this core holds. No memory here is the program's abort,
    // which takes no lock and allocates nothing (silica_rt_alloc).
    l32i    a6, a2, ACB_SB
    bnez    a6, 10f
    movi    a10, SB_SIZE
    call8   silica_rt_alloc             // zeroed
    mov     a6, a10
    s32i    a6, a2, ACB_SB
10: l32i    a4, a6, SB_IN_DEPTH
    movi    a5, INGRESS_LIMIT
    bgeu    a4, a5, 9f
    addi    a4, a4, 1
    s32i    a4, a6, SB_IN_DEPTH
    movi    a4, 0
    s32i    a4, a3, MSG_NEXT
    l32i    a4, a6, SB_IN_TAIL
    beqz    a4, 1f
    s32i    a3, a4, MSG_NEXT
    s32i    a3, a6, SB_IN_TAIL
    j       2f
1:  s32i    a3, a6, SB_IN_HEAD
    s32i    a3, a6, SB_IN_TAIL
2:  mov     a10, a2
    call8   silica_rt_make_ready
    mov     a10, a2
    call8   silica_rt_wake                  // a supervision_wait_and_drain_one waiter
    SCHED_UNLOCK a8, a9
    movi    a2, 0
    retw
8:  SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
9:  l32i    a4, a2, ACB_SUP
    beqz    a4, 7f
    movi    a4, silica_registry_atom_ingress_full
    l32i    a4, a4, 0
    s16i    a4, a2, ACB_REASON_ATOM
    movi    a4, 4
    s8i     a4, a2, ACB_REASON_TAG
    movi    a4, 0
    s8i     a4, a2, ACB_ALIVE
    mov     a10, a2
    call8   silica_rt_make_ready
    mov     a10, a2
    call8   silica_rt_wake
    SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
7:  SCHED_UNLOCK a8, a9
    call8   silica_rt_abort_ingress_full
    retw
    .size   silica_rt_enqueue_ingress, . - silica_rt_enqueue_ingress

// ---------------------------------------------------------------------------------------------
// Deferred release of fresh record results (term_message_copy |_dfr, 2026-10-27).
//
// A record a function returns is a heap block nothing else frees. Where the emitter proves that a
// let-bound result is fresh (the callee made it) and is only read for scalar fields in the let's
// body, nothing can reach the block once the let ends; it hands the block here right after the
// call. The block is kept in the running actor's deferred-free block (ACB_DEFER) and freed when
// that actor's dispatch returns (silica_rt_actor_main), when every scope of the dispatch has ended,
// or when the actor's ACB goes back (silica_rt_free_acb). Main and the schedulers never reach a
// dispatch end, so there a block is simply left, as before; so is one that finds the block full.
// Only the actor's own context touches its block, so no lock is needed.

// silica_rt_defer_free(): X8 (the THREADPTR register block's word at 40, low word) = the block.
// Leaves the caller's X0-X2 (its a10-a15: a2-a7 here) and everything else of the caller as they
// were, so the emitted call needs no save or restore around it.
    .align  4
    .global silica_rt_cast_backpressure
    .type   silica_rt_cast_backpressure, @function
silica_rt_cast_backpressure:
    entry   a1, 48
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    call8   silica_rt_current
    beqz    a10, 9f
    l8ui    a4, a10, ACB_KIND
    beqi    a4, KIND_SCHED, 9f          // the scheduler never waits
    s32i    a10, a1, 8                  // [a1+8] = the sender
    movi    a4, 0
    s32i    a4, a1, 12                  // [a1+12] = when the wait began (0: not yet)
1:  SCHED_LOCK a8, a9
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    call8   silica_rt_idt_find_locked
    beqz    a11, 8f                     // ended: nothing to wait for
    l32i    a4, a1, 8
    beq     a11, a4, 8f                 // a cast to itself: only its own return drains it
    l8ui    a4, a11, ACB_ALIVE
    beqz    a4, 8f
    l8ui    a4, a11, ACB_STATUS
    beqi    a4, ST_READY, 2f
    beqi    a4, ST_RUNNING, 2f
    beqi    a4, ST_BOUNDARY, 2f
    j       8f                          // suspended or waiting: it may be waiting on the sender
2:  l32i    a5, a11, ACB_MB_HEAD        // count the queue, up to BP_DEPTH
    movi    a6, 0
    movi    a7, BP_DEPTH
3:  beqz    a5, 4f
    addi    a6, a6, 1
    bgeu    a6, a7, 4f
    l32i    a5, a5, MSG_NEXT
    j       3b
4:  SCHED_UNLOCK a8, a9
    bltu    a6, a7, 9f                  // a short queue: carry on
    call8   silica_rt_timer_now_ticks
    l32i    a4, a1, 12
    bnez    a4, 5f
    s32i    a10, a1, 12                 // the wait begins now
    j       6f
5:  sub     a5, a10, a4
    movi    a4, BP_WAIT_TICKS
    bgeu    a5, a4, 9f                  // waited long enough: carry on
6:  call8   silica_rt_yield_if_ready    // the receiver runs, when it is on this core
    movi    a4, 64                      // and when it is on the other one, its core gets the
7:  addi    a4, a4, -1                  // scheduler lock between our looks at its queue
    bnez    a4, 7b
    j       1b
8:  SCHED_UNLOCK a8, a9
9:  retw
    .size   silica_rt_cast_backpressure, . - silica_rt_cast_backpressure

// silica_rt_actor_send(X0 reference, X1 message, X2 payload owned) -> 0. X2 is 1 when the emitter
// copied a record or tuple message into a heap block of its own (MSG_PAYLOAD_OWNED). It is a cast: an
// ended (or unknown) actor raises actor_not_found (§16.1.4).
    .align  4
    .global silica_rt_actor_send
    .type   silica_rt_actor_send, @function
silica_rt_actor_send:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_cast_try
    beqz    a10, 61f
    beqi    a10, 2, 62f
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_cast_backpressure
    movi    a2, 0
    movi    a3, 0
    retw
61: call8   silica_rt_actor_not_found   // never returns
    j       61b
62: call8   silica_rt_convention_mismatch   // a call-only target (§16.2.6.4); never returns
    j       62b
    .size   silica_rt_actor_send, . - silica_rt_actor_send

// silica_rt_actor_cast(X0 reference, X1 message, X2 payload owned) -> 1 (true) enqueued, 0 (false)
// when the actor has ended or is unknown: silica_rt_cast_try has dropped the message and freed its
// buffer, and the sender goes on (§16.1.2, §16.1.4). cast() and cast_device() enter here; the
// registered casts call it and raise actor_not_found on 0. A call-only target still raises.
    .align  4
    .global silica_rt_actor_cast
    .type   silica_rt_actor_cast, @function
silica_rt_actor_cast:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_cast_try
    beqz    a10, 61f
    beqi    a10, 2, 62f
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_cast_backpressure
    movi    a2, 1
    movi    a3, 0
    retw
61: movi    a2, 0                       // false: no live actor
    movi    a3, 0
    retw
62: call8   silica_rt_convention_mismatch   // a call-only target (§16.2.6.4); never returns
    j       62b
    .size   silica_rt_actor_cast, . - silica_rt_actor_cast

// silica_rt_actor_call(X0 actor, X1 message, X2 payload owned) -> X0 reply. A target that is dead,
// or that ends before replying, raises actor_not_found (§16.1.1).
// The caller suspends (a scheduler yield point) until the target's behaviour returns its reply.
    .align  4
    .global silica_rt_actor_call
    .type   silica_rt_actor_call, @function
silica_rt_actor_call:
    entry   a1, 48
    s32i    a2, a1, 4                   // [a1+4]/[a1+8] the reference (§15.1.4), resolved under the
    s32i    a3, a1, 8                   // lock that enqueues, so a recycle in between cannot misdeliver
    mov     a10, a4
    call8   silica_rt_report_escape_check
    s32i    a6, a1, 0                   // X2 = the mailbox buffer's bytes (chunk 15 phase 4c)
    rur     a8, threadptr
    l32i    a9, a8, 0                   // X3 = its block
    s32i    a9, a1, 12
    call8   silica_rt_alloc_node_or_null
    bnez    a10, 77f
    // no memory for the node: the caller ends with (:explicit, :out_of_memory); the message's buffer,
    // which nothing else names, goes back first (no lock is held here)
    l32i    a10, a1, 12
    call8   silica_rt_free              // (0 is ignored)
    call8   silica_rt_alloc_failed
77: mov     a6, a10                     // a6 = node
    movi    a7, 1
    s32i    a7, a6, MSG_KIND
    s32i    a4, a6, MSG_PAYLOAD
    s32i    a5, a6, MSG_PAYLOAD + 4
    l32i    a7, a1, 12
    s32i    a7, a6, MSG_BUF_BLOCK
    l32i    a8, a1, 0
    s32i    a8, a6, MSG_BUF_BYTES
    movi    a8, 0
    beqz    a7, 10f
    movi    a8, 1
10: s32i    a8, a6, MSG_PAYLOAD_OWNED
    call8   silica_rt_current
    mov     a7, a10                     // a7 = me
    s32i    a7, a6, MSG_CALLER
    // the parked SP, floor and auxiliary chunk the replier places the reply from (design §5.3):
    // published here, before the node can be seen, not read from the ACB's context words, which
    // this context's own switch-out writes later and the replier on the other core may race
    // (every reply then landed under the same stale SP: a bound reply was overwritten by the next)
    rur     a8, threadptr
    l32i    a9, a8, VRG_VSP
    s32i    a9, a6, MSG_PARK_SP
    l32i    a9, a8, VRG_FLOOR
    s32i    a9, a6, MSG_PARK_FLOOR
    l32i    a9, a8, VRG_ACHUNK
    s32i    a9, a6, MSG_PARK_CHUNK
    SCHED_LOCK a8, a9
    l32i    a10, a1, 4
    l32i    a11, a1, 8
    call8   silica_rt_idt_find_locked
    mov     a2, a11
    beqz    a2, 8f
    l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 8f
    l32i    a4, a2, ACB_CONV            // a call to a cast-only actor (§16.2.6.4): nothing enqueued
    extui   a4, a4, 0, 2                // the convention bits under the proof bit
    beqi    a4, 2, 7f
    movi    a4, 0
    s32i    a4, a6, MSG_NEXT
    l32i    a4, a2, ACB_MB_TAIL
    beqz    a4, 1f
    s32i    a6, a4, MSG_NEXT
    s32i    a6, a2, ACB_MB_TAIL
    j       2f
1:  s32i    a6, a2, ACB_MB_HEAD
    s32i    a6, a2, ACB_MB_TAIL
2:  mov     a10, a2
    call8   silica_rt_make_ready
    movi    a4, ST_SUSPENDED
    s8i     a4, a7, ACB_STATUS
    s32i    a6, a7, ACB_WAIT_NODE
    SCHED_UNLOCK a8, a9
3:  call8   silica_rt_yield_to_sched
    l32i    a4, a6, MSG_REPLY_SET
    beqz    a4, 4f
    movi    a5, 0
    s32i    a5, a7, ACB_WAIT_NODE
    // the reply lies at the bottom of this frame's dynamic part: SP, the floor and, when the
    // replier appended one, the auxiliary chunk come from the node (the call site adopts [SP, p))
    rur     a8, threadptr
    l32i    a9, a6, MSG_PARK_SP
    s32i    a9, a8, VRG_VSP
    l32i    a9, a6, MSG_PARK_FLOOR
    s32i    a9, a8, VRG_FLOOR
    l32i    a9, a6, MSG_PARK_CHUNK
    l32i    a5, a8, VRG_ACHUNK
    beq     a9, a5, 31f
    s32i    a9, a7, ACB_ACUR
    mov     a10, a9
    call8   silica_rt_aux_publish_chunk
31: l32i    a2, a6, MSG_REPLY
    l32i    a3, a6, MSG_REPLY + 4
    mov     a10, a6
    call8   silica_rt_free_node
    movi    a5, 2
    beq     a4, a5, 9f
    retw
9:  // the target ended before replying: actor_not_found (§16.1.1)
    call8   silica_rt_actor_not_found   // never returns
    movi    a2, 0
    movi    a3, 0
    retw
4:  // woken without a reply (spurious): suspend again
    SCHED_LOCK a8, a9
    movi    a4, ST_SUSPENDED
    s8i     a4, a7, ACB_STATUS
    SCHED_UNLOCK a8, a9
    j       3b
8:  SCHED_UNLOCK a8, a9
    mov     a10, a6
    call8   silica_rt_node_release_payload
    mov     a10, a6
    call8   silica_rt_free_node
    // an ended (or unknown) actor raises actor_not_found (§16.1.1)
    call8   silica_rt_actor_not_found   // never returns
    movi    a2, 0
    movi    a3, 0
    retw
7:  SCHED_UNLOCK a8, a9
    mov     a10, a6
    call8   silica_rt_node_release_payload
    mov     a10, a6
    call8   silica_rt_free_node
    call8   silica_rt_convention_mismatch   // never returns
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_actor_call, . - silica_rt_actor_call

// Registry-keyed forms: X0 = atom (registry slot), X1 = message, X2 = payload owned.
    .align  4
    .global silica_rt_actor_call_registered
    .type   silica_rt_actor_call_registered, @function
silica_rt_actor_call_registered:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup_ident // the holder's identity (§15.1.4), read under the lock
    and     a8, a10, a11
    addi    a8, a8, 1
    beqz    a8, 9f                      // all ones: no live holder
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_actor_call
    mov     a2, a10
    mov     a3, a11
    retw
9:  call8   silica_rt_actor_not_found   // never returns
    j       9b
    .size   silica_rt_actor_call_registered, . - silica_rt_actor_call_registered

    .align  4
    .global silica_rt_actor_cast_registered
    .type   silica_rt_actor_cast_registered, @function
silica_rt_actor_cast_registered:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup_ident // the holder's identity (§15.1.4), read under the lock
    and     a8, a10, a11
    addi    a8, a8, 1
    beqz    a8, 9f                      // all ones: no live holder
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_actor_cast
    beqz    a10, 9f                     // the holder ended since the lookup: actor_not_found
    mov     a2, a10
    mov     a3, a11
    retw
9:  call8   silica_rt_actor_not_found   // never returns
    j       9b
    .size   silica_rt_actor_cast_registered, . - silica_rt_actor_cast_registered

    .align  4
    .global silica_rt_actor_cast_dangerous_registered
    .type   silica_rt_actor_cast_dangerous_registered, @function
silica_rt_actor_cast_dangerous_registered:
    entry   a1, 32
    movi    a10, silica_dangerous_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup_ident // the holder's identity (§15.1.4), read under the lock
    and     a8, a10, a11
    addi    a8, a8, 1
    beqz    a8, 9f                      // all ones: no live holder
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_actor_cast
    beqz    a10, 9f                     // the holder ended since the lookup: actor_not_found
    mov     a2, a10
    mov     a3, a11
    retw
9:  call8   silica_rt_actor_not_found   // never returns
    j       9b
    .size   silica_rt_actor_cast_dangerous_registered, . - silica_rt_actor_cast_dangerous_registered

// cast_device_registered resolves only the device table (device spec §1 "Split registries"): a
// name bound in the ordinary or dangerous table is not found here, and cast_registered never
// finds a device worker.
    .align  4
    .global silica_rt_actor_cast_device_registered
    .type   silica_rt_actor_cast_device_registered, @function
silica_rt_actor_cast_device_registered:
    entry   a1, 32
    movi    a10, silica_device_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup_ident // the holder's identity (§15.1.4), read under the lock
    and     a8, a10, a11
    addi    a8, a8, 1
    beqz    a8, 9f                      // all ones: no live holder
    mov     a12, a4
    mov     a13, a5
    mov     a14, a6
    call8   silica_rt_actor_cast
    beqz    a10, 9f                     // the holder ended since the lookup: actor_not_found
    mov     a2, a10
    mov     a3, a11
    retw
9:  call8   silica_rt_actor_not_found   // never returns
    j       9b
    .size   silica_rt_actor_cast_device_registered, . - silica_rt_actor_cast_device_registered

// silica_rt_actor_self() -> X0 the running actor's identity (all ones in main)
    .align  4
    .global silica_rt_actor_self
    .type   silica_rt_actor_self, @function
silica_rt_actor_self:
    entry   a1, 32
    call8   silica_rt_current_actor
    call8   silica_rt_acb_ident         // the identity; main (no actor): all ones, no actor's
    mov     a2, a10
    mov     a3, a11
    retw
    .size   silica_rt_actor_self, . - silica_rt_actor_self

// silica_rt_actor_recv() -> X0 the next message node of the running actor (ingress first), or 0
    .align  4
    .global silica_rt_actor_recv
    .type   silica_rt_actor_recv, @function
silica_rt_actor_recv:
    entry   a1, 32
    call8   silica_rt_current_actor
    mov     a2, a10
    movi    a3, 0
    beqz    a2, 29f
    SCHED_LOCK a8, a9
    l32i    a6, a2, ACB_SB
    beqz    a6, 1f
    l32i    a4, a6, SB_IN_HEAD
    beqz    a4, 1f
    l32i    a5, a4, MSG_NEXT
    s32i    a5, a6, SB_IN_HEAD
    bnez    a5, 3f
    s32i    a5, a6, SB_IN_TAIL
3:  l32i    a5, a6, SB_IN_DEPTH         // counted down as every other ingress dequeue does
    beqz    a5, 2f
    addi    a5, a5, -1
    s32i    a5, a6, SB_IN_DEPTH
    j       2f
1:  l32i    a4, a2, ACB_MB_HEAD
    beqz    a4, 2f
    l32i    a5, a4, MSG_HANDLER         // a runtime node is never handed out: nothing to receive yet
    beqz    a5, 4f
    movi    a4, 0
    j       2f
4:  l32i    a5, a4, MSG_NEXT
    s32i    a5, a2, ACB_MB_HEAD
    bnez    a5, 2f
    s32i    a5, a2, ACB_MB_TAIL
2:  SCHED_UNLOCK a8, a9
    mov     a2, a4
29:  retw
    .size   silica_rt_actor_recv, . - silica_rt_actor_recv

// ---------------------------------------------------------------------------------------------
// Ending other actors

// silica_rt_remove_actor(X0 actor) -> 0. Ends the actor normally at its next dispatch boundary;
// a parked actor ends now. The calling actor itself is a :language_error (below).
    .align  4
    .global silica_rt_remove_actor
    .type   silica_rt_remove_actor, @function
silica_rt_remove_actor:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4)
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    beqz    a2, 9f
    // Spec §15.1.2.3: remove_actor must not name the calling actor; the caller fails with
    // :language_error and nothing is changed on it (as kill_abnormal).
    call8   silica_rt_current_actor
    beq     a10, a2, 8f
    mov     a10, a2                     // a registry never ends: refused as the caller itself is
    call8   silica_rt_is_registry_acb
    bnez    a10, 8f
    mov     a10, a2
    movi    a11, 0
    call8   silica_rt_end_actor
9:  movi    a2, 0
    movi    a3, 0
    retw
8:  call8   silica_rt_language_error_current   // never returns
    j       8b
    .size   silica_rt_remove_actor, . - silica_rt_remove_actor

// silica_rt_actor_kill_abnormal(X0 reference) -> 0, and silica_rt_actor_kill_abnormal_named(X0
// registry atom) -> 0. Reason tag 1. An identity can be numerically small, so the atom form has its
// own entry (the emitter chooses it by the argument's type).
    .align  4
    .global silica_rt_actor_kill_abnormal_named
    .type   silica_rt_actor_kill_abnormal_named, @function
silica_rt_actor_kill_abnormal_named:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup_ident // the holder's identity, read under the lock
    call8   silica_rt_ref_acb           // all ones resolves to no actor
    mov     a2, a10
    j       61f
    .size   silica_rt_actor_kill_abnormal_named, . - silica_rt_actor_kill_abnormal_named

    .align  4
    .global silica_rt_actor_kill_abnormal
    .type   silica_rt_actor_kill_abnormal, @function
silica_rt_actor_kill_abnormal:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
61: beqz    a2, 9f
    // Spec §15.1.2.3: kill_abnormal must not name the calling actor; the caller fails with
    // :language_error and nothing is changed on it (a call it is serving gets no reply).
    call8   silica_rt_current_actor
    beq     a10, a2, 8f
    mov     a10, a2                     // a registry never ends: refused as the caller itself is
    call8   silica_rt_is_registry_acb
    bnez    a10, 8f
1:  l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 9f
    l32i    a6, a2, ACB_SUP
    movi    a4, silica_registry_atom_killed   // failure_reason (:explicit, :killed), tag 4 (§15.4.11.2)
    l32i    a4, a4, 0
    s16i    a4, a2, ACB_REASON_ATOM
    mov     a10, a2
    movi    a11, 4
    call8   silica_rt_end_actor
    // a supervised victim: its supervisor's pending exit notices are handled before returning
    mov     a4, a6
    beqz    a4, 9f
    mov     a10, a4
    call8   silica_rt_supervisor_drain_ingress
9:  movi    a2, 0
    movi    a3, 0
    retw
8:  call8   silica_rt_language_error_current   // never returns
    j       8b
    .size   silica_rt_actor_kill_abnormal, . - silica_rt_actor_kill_abnormal

// ---------------------------------------------------------------------------------------------
// Ending the calling actor (spec §15.1.2.3)

// silica_rt_fail_self(X0 reason atom): fail_self(reason). The running actor fails at once with
// failure_reason (:explicit, reason) through silica_rt_actor_trap_explicit, as the runtime's own
// checks end it: the dispatch is abandoned, a call it is serving gets the actor-death result, queued
// casts are dropped. Never returns. The type checker admits the call only in a behaviour (E2091);
// with no current actor it is the language-level failure of §15.4.5.5.
    .align  4
    .global silica_rt_fail_self
    .type   silica_rt_fail_self, @function
silica_rt_fail_self:
    entry   a1, 32
    mov     a3, a2
    call8   silica_rt_current_actor
    beqz    a10, 1f
    mov     a10, a3
    call8   silica_rt_actor_trap_explicit   // never returns
1:  call8   silica_rt_language_error_current   // never returns
    j       1b
    .size   silica_rt_fail_self, . - silica_rt_fail_self

// silica_rt_stop_self_normal() -> 0: stop_self(:normal). The running actor ends at its next dispatch
// boundary with failure_reason :normal, as remove_actor ends another actor (silica_rt_end_actor on a
// running actor only clears ACB_ALIVE): the current dispatch runs to completion and a call it is
// serving still gets its reply. The emitter answers :ok.
    .align  4
    .global silica_rt_stop_self_normal
    .type   silica_rt_stop_self_normal, @function
silica_rt_stop_self_normal:
    entry   a1, 32
    call8   silica_rt_current_actor
    beqz    a10, 1f
    movi    a11, 0
    call8   silica_rt_end_actor
    movi    a2, 0
    movi    a3, 0
    retw
1:  call8   silica_rt_language_error_current   // never returns
    j       1b
    .size   silica_rt_stop_self_normal, . - silica_rt_stop_self_normal

// silica_rt_stop_self_explicit(X0 reason atom) -> 0: stop_self((:explicit, reason)). As
// silica_rt_stop_self_normal, with failure_reason (:explicit, reason): the atom in ACB_REASON_ATOM and
// reason tag 4 (silica_rt_end_actor stores the tag of a live actor).
    .align  4
    .global silica_rt_stop_self_explicit
    .type   silica_rt_stop_self_explicit, @function
silica_rt_stop_self_explicit:
    entry   a1, 32
    mov     a3, a2
    call8   silica_rt_current_actor
    beqz    a10, 1f
    s16i    a3, a10, ACB_REASON_ATOM
    movi    a11, 4
    call8   silica_rt_end_actor
    movi    a2, 0
    movi    a3, 0
    retw
1:  call8   silica_rt_language_error_current   // never returns
    j       1b
    .size   silica_rt_stop_self_explicit, . - silica_rt_stop_self_explicit

// silica_rt_end_actor(acb, reason tag): request the end. The running actor (a self-kill) ends after
// its behaviour returns, as the reference does. An actor that is not running -- parked, suspended
// in a call, or queued but not yet dispatched -- is not in the middle of anything, so its exit
// path runs here, in the caller's context, and its stacks and ACB are recycled; a queued one is
// unlinked from its core's ready queue first, under the same lock, so its scheduler never pops it.
// An actor on a core (ACB_ON_CPU: running, or switching out after publishing a parked, suspended
// or ready status whose context is not saved yet) ends there: at its next dispatch boundary, or
// right after its switch completes (silica_rt_sched_loop).
    .align  4
    .global silica_rt_end_actor
silica_rt_end_actor:
    entry   a1, 32
    l8ui    a4, a2, ACB_KIND
    bnez    a4, 29f
    SCHED_LOCK a8, a9
    l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 8f
    l8ui    a4, a2, ACB_REASON_TAG
    bnez    a4, 1f
    s8i     a3, a2, ACB_REASON_TAG
1:  movi    a4, 0
    s8i     a4, a2, ACB_ALIVE
    l8ui    a4, a2, ACB_ON_CPU
    bnez    a4, 8f
    l8ui    a4, a2, ACB_STATUS
    movi    a5, ST_IDLE
    beq     a4, a5, 2f
    movi    a5, ST_SUSPENDED
    beq     a4, a5, 2f
    movi    a5, ST_WAIT_INGRESS
    beq     a4, a5, 2f
    movi    a5, ST_READY
    beq     a4, a5, 3f
    SCHED_UNLOCK a8, a9
    retw
2:  movi    a5, ST_RUNNING
    s8i     a5, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    mov     a10, a2
    movi    a11, 1                      // ended by remove_actor / kill_abnormal
    call8   silica_rt_actor_exit
    mov     a10, a2
    call8   silica_rt_actor_recycle
    retw
3:  mov     a10, a2                     // queued: out of the queue, then as a parked one
    call8   silica_rt_rq_remove
    j       2b
8:  SCHED_UNLOCK a8, a9
29:  retw
    .size   silica_rt_end_actor, . - silica_rt_end_actor

// silica_rt_end_actor_leaf(acb, reason tag): silica_rt_end_actor for silica_rt_sup_shutdown_children,
// through the exit path without the shutdown (silica_rt_actor_exit_body), so that no exit path calls
// itself (main_stack_bound.py bounds main's stack only without recursion).
    .align  4
    .global silica_rt_end_actor_leaf
silica_rt_end_actor_leaf:
    entry   a1, 32
    l8ui    a4, a2, ACB_KIND
    bnez    a4, 29f
    SCHED_LOCK a8, a9
    l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 8f
    l8ui    a4, a2, ACB_REASON_TAG
    bnez    a4, 1f
    s8i     a3, a2, ACB_REASON_TAG
1:  movi    a4, 0
    s8i     a4, a2, ACB_ALIVE
    l8ui    a4, a2, ACB_ON_CPU          // on a core: ends there (silica_rt_end_actor)
    bnez    a4, 8f
    l8ui    a4, a2, ACB_STATUS
    movi    a5, ST_IDLE
    beq     a4, a5, 2f
    movi    a5, ST_SUSPENDED
    beq     a4, a5, 2f
    movi    a5, ST_WAIT_INGRESS
    beq     a4, a5, 2f
    movi    a5, ST_READY
    beq     a4, a5, 3f
    SCHED_UNLOCK a8, a9
    retw
2:  movi    a5, ST_RUNNING
    s8i     a5, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    mov     a10, a2
    movi    a11, 1                      // ended by remove_actor / kill_abnormal
    call8   silica_rt_actor_exit_body
    mov     a10, a2
    call8   silica_rt_actor_recycle
    retw
3:  mov     a10, a2                     // queued: out of the queue, then as a parked one
    call8   silica_rt_rq_remove
    j       2b
8:  SCHED_UNLOCK a8, a9
29:  retw
    .size   silica_rt_end_actor_leaf, . - silica_rt_end_actor_leaf

// ---------------------------------------------------------------------------------------------
// Registries. Three of them -- ordinary, dangerous (FFI) and device workers -- so a keyed cast can
// never reach a worker of another kind. Each registry is an actor whose state is a table of
// silica_registry_slots actor_refs indexed by atom (0 = unregistered; one slot per atom of the image);
// register_actor_named writes the table directly and the keyed call /
// cast forms read it, as in the reference; the actor itself answers {op, name, pid} messages with
// a (status, pid) pair.

// silica_rt_registry_lookup(&registry ref word, atom) -> acb or 0 (a live holder). The slot is read
// under the registry lock; the answer is for a test only (name held or not). A caller that goes on
// to reach the holder takes its identity with silica_rt_registry_lookup_ident.
    .align  4
silica_rt_registry_lookup:
    entry   a1, 32
    l32i    a2, a2, 0
    beqz    a2, 9f
    l32i    a2, a2, ACB_STATE           // the table
    beqz    a2, 9f
    REGISTRY_SLOTS a4
    bgeu    a3, a4, 9f
    slli    a3, a3, 2
    add     a2, a2, a3
    REG_LOCK a8, a9
    l32i    a2, a2, 0
    beqz    a2, 7f
    l8ui    a4, a2, ACB_ALIVE
    bnez    a4, 6f
7:  movi    a2, 0
6:  REG_UNLOCK a8, a9
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_registry_lookup, . - silica_rt_registry_lookup

// silica_rt_registry_lookup_ident(&registry ref word, atom) -> the live holder's identity (lo, hi),
// all ones when the name is free or its holder has ended. The identity is read under the registry
// lock while the slot still names the control block, so it is never a recycled block's.
    .align  4
silica_rt_registry_lookup_ident:
    entry   a1, 32
    l32i    a2, a2, 0
    beqz    a2, 9f
    l32i    a2, a2, ACB_STATE
    beqz    a2, 9f
    REGISTRY_SLOTS a4
    bgeu    a3, a4, 9f
    slli    a3, a3, 2
    add     a2, a2, a3
    REG_LOCK a8, a9
    l32i    a4, a2, 0
    beqz    a4, 7f
    l8ui    a5, a4, ACB_ALIVE
    beqz    a5, 7f
    l32i    a2, a4, ACB_ID
    l32i    a3, a4, ACB_ID + 4
    REG_UNLOCK a8, a9
    retw
7:  REG_UNLOCK a8, a9
9:  movi    a2, -1
    movi    a3, -1
    retw
    .size   silica_rt_registry_lookup_ident, . - silica_rt_registry_lookup_ident

// silica_rt_registry_store(&registry ref word, atom, acb) -> 0 stored (or the acb already holds this
// name), 1 the name is held by a live actor or supervisor and nothing was stored (spec §20.3.1). A slot
// whose holder has ended is free: the exit path forgets names, so such a slot is at most in flight.
    .align  4
silica_rt_registry_store:
    entry   a1, 32
    l32i    a2, a2, 0
    beqz    a2, 9f
    l32i    a2, a2, ACB_STATE
    beqz    a2, 9f
    REGISTRY_SLOTS a5
    bgeu    a3, a5, 8f
    slli    a5, a3, 2
    add     a5, a2, a5
    REG_LOCK a8, a9                     // the test and the store are one step for both cores
    l32i    a6, a5, 0
    beqz    a6, 1f
    beq     a6, a4, 7f
    l8ui    a7, a6, ACB_ALIVE
    bnez    a7, 6f
1:  beqz    a4, 5f
    l8ui    a7, a4, ACB_ALIVE           // tested under the lock: an actor whose exit sweep has run is
    beqz    a7, 7f                      // never stored (its slot would outlive it)
5:  s32i    a4, a5, 0
    beqz    a4, 7f
    addi    a3, a3, 1
    s16i    a3, a4, ACB_REG_NAME
7:  REG_UNLOCK a8, a9
9:  movi    a2, 0
    movi    a3, 0
    retw
6:  REG_UNLOCK a8, a9
8:  movi    a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_registry_store, . - silica_rt_registry_store

// silica_rt_registry_slot(&registry ref word, atom) -> address of the slot, or 0
    .align  4
silica_rt_registry_slot:
    entry   a1, 32
    l32i    a2, a2, 0
    beqz    a2, 9f
    l32i    a2, a2, ACB_STATE
    beqz    a2, 9f
    REGISTRY_SLOTS a4
    bgeu    a3, a4, 9f
    slli    a3, a3, 2
    add     a2, a2, a3
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_registry_slot, . - silica_rt_registry_slot

// silica_rt_registry_forget(acb): the exit path's sweep. Every slot of the ordinary, dangerous and
// device tables that names this control block is cleared, under the registry lock, whatever names
// the actor held (one per table or more), so no name outlives the actor and none can reach the next
// actor that receives this block.
    .align  4
silica_rt_registry_forget:
    entry   a1, 32
    movi    a4, 0
    s16i    a4, a2, ACB_REG_NAME
    REG_LOCK a8, a9
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_sweep
    movi    a10, silica_dangerous_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_sweep
    movi    a10, silica_device_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_sweep
    REG_UNLOCK a8, a9
    retw
    .size   silica_rt_registry_forget, . - silica_rt_registry_forget

// silica_rt_registry_sweep(&registry ref word, acb): clears every slot of that table holding acb.
// The caller holds the registry lock. Leaf.
    .align  4
silica_rt_registry_sweep:
    entry   a1, 32
    l32i    a2, a2, 0
    beqz    a2, 9f
    l32i    a2, a2, ACB_STATE
    beqz    a2, 9f
    REGISTRY_SLOTS a4
    movi    a6, 0
1:  beqz    a4, 9f
    l32i    a5, a2, 0
    bne     a5, a3, 2f
    s32i    a6, a2, 0
2:  addi    a2, a2, 4
    addi    a4, a4, -1
    j       1b
9:  retw
    .size   silica_rt_registry_sweep, . - silica_rt_registry_sweep

// silica_rt_is_registry_acb(acb) -> 1 when it is one of the three registries' control blocks (they
// never end: remove_actor and kill_abnormal refuse them), else 0.
    .align  4
silica_rt_is_registry_acb:
    entry   a1, 32
    movi    a3, 0
    beqz    a2, 9f
    movi    a4, silica_pid_registry_ref
    l32i    a4, a4, 0
    beq     a4, a2, 8f
    movi    a4, silica_dangerous_pid_registry_ref
    l32i    a4, a4, 0
    beq     a4, a2, 8f
    movi    a4, silica_device_pid_registry_ref
    l32i    a4, a4, 0
    bne     a4, a2, 9f
8:  movi    a3, 1
9:  mov     a2, a3
    movi    a3, 0
    retw
    .size   silica_rt_is_registry_acb, . - silica_rt_is_registry_acb

// silica_rt_register_actor_named(X0 actor, X1 atom) -> 0 stored, 1 the name is held by a live actor
// or supervisor and nothing was stored (§20.3.1); the dangerous and device forms the same.
    .align  4
    .global silica_rt_register_actor_named
    .type   silica_rt_register_actor_named, @function
silica_rt_register_actor_named:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): the slots hold its ACB
    mov     a11, a3
    call8   silica_rt_ref_acb
    movi    a2, 0
    movi    a3, 0
    beqz    a10, 61f                    // an ended actor is never named (§20.3.1)
    l8ui    a5, a10, ACB_ALIVE
    beqz    a5, 61f
    mov     a12, a10
    movi    a10, silica_pid_registry_ref
    mov     a11, a4
    call8   silica_rt_registry_store
    mov     a2, a10
    movi    a3, 0
61: retw
    .size   silica_rt_register_actor_named, . - silica_rt_register_actor_named

    .align  4
    .global silica_rt_register_dangerous_actor_named
    .type   silica_rt_register_dangerous_actor_named, @function
silica_rt_register_dangerous_actor_named:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): the slots hold its ACB
    mov     a11, a3
    call8   silica_rt_ref_acb
    movi    a2, 0
    movi    a3, 0
    beqz    a10, 61f                    // an ended actor is never named (§20.3.1)
    l8ui    a5, a10, ACB_ALIVE
    beqz    a5, 61f
    mov     a12, a10
    movi    a10, silica_dangerous_pid_registry_ref
    mov     a11, a4
    call8   silica_rt_registry_store
    mov     a2, a10
    movi    a3, 0
61: retw
    .size   silica_rt_register_dangerous_actor_named, . - silica_rt_register_dangerous_actor_named

// silica_rt_actor_mark_device(X0 actor_ref) -> X0 actor_ref: marks an actor started by spawn_device so
// its failure report carries the hardware fault details. Emitted right after the spawn, before the
// first message is sent. Window: an actor on the other core could fault in its init before this
// store lands; sending to it only after the mark closes that.
    .align  4
    .global silica_rt_actor_mark_device
    .type   silica_rt_actor_mark_device, @function
silica_rt_actor_mark_device:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4); returned as it came
    mov     a11, a3
    call8   silica_rt_ref_acb
    beqz    a10, 9f
    movi    a4, 1
    s8i     a4, a10, ACB_DEVICE
9:  retw
    .size   silica_rt_actor_mark_device, . - silica_rt_actor_mark_device

    .align  4
    .global silica_rt_register_device_actor_named
    .type   silica_rt_register_device_actor_named, @function
silica_rt_register_device_actor_named:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): the slots hold its ACB
    mov     a11, a3
    call8   silica_rt_ref_acb
    movi    a2, 0
    movi    a3, 0
    beqz    a10, 61f
    movi    a5, 1
    s8i     a5, a10, ACB_DEVICE
    l8ui    a5, a10, ACB_ALIVE
    beqz    a5, 61f                     // an ended actor is never named (§20.3.1)
    mov     a12, a10
    movi    a10, silica_device_pid_registry_ref
    mov     a11, a4
    call8   silica_rt_registry_store
    mov     a2, a10
    movi    a3, 0
61: retw
    .size   silica_rt_register_device_actor_named, . - silica_rt_register_device_actor_named

// Legacy unary register_actor(actor_ref) -> 0: the global slot belongs to the registry actor.
    .align  4
    .global silica_rt_register_actor
    .type   silica_rt_register_actor, @function
silica_rt_register_actor:
    entry   a1, 32
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_register_actor, . - silica_rt_register_actor

// silica_rt_registry_name_held(X0 atom) -> X0 = the live actor or supervisor holding the name in the
// ordinary registry, or 0. The supervisor child paths probe a child id with it before spawning.
    .align  4
    .global silica_rt_registry_name_held
    .type   silica_rt_registry_name_held, @function
silica_rt_registry_name_held:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_registry_name_held, . - silica_rt_registry_name_held

// silica_rt_registry_require_free{,_dangerous,_device}(X0 atom): the pre-spawn check of
// spawn_registered, spawn_dangerous_registered, spawn_device_registered and
// spawn_registered_supervisor (§20.3.1): when a live actor holds the name no actor is spawned and the
// caller fails with :language_error (silica_rt_registry_name_taken, which does not return).
    .align  4
    .global silica_rt_registry_require_free
    .type   silica_rt_registry_require_free, @function
silica_rt_registry_require_free:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup
    bnez    a10, 1f
    movi    a2, 0
    movi    a3, 0
    retw
1:  call8   silica_rt_registry_name_taken
    j       1b
    .size   silica_rt_registry_require_free, . - silica_rt_registry_require_free

    .align  4
    .global silica_rt_registry_require_free_dangerous
    .type   silica_rt_registry_require_free_dangerous, @function
silica_rt_registry_require_free_dangerous:
    entry   a1, 32
    movi    a10, silica_dangerous_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup
    bnez    a10, 1f
    movi    a2, 0
    movi    a3, 0
    retw
1:  call8   silica_rt_registry_name_taken
    j       1b
    .size   silica_rt_registry_require_free_dangerous, . - silica_rt_registry_require_free_dangerous

    .align  4
    .global silica_rt_registry_require_free_device
    .type   silica_rt_registry_require_free_device, @function
silica_rt_registry_require_free_device:
    entry   a1, 32
    movi    a10, silica_device_pid_registry_ref
    mov     a11, a2
    call8   silica_rt_registry_lookup
    bnez    a10, 1f
    movi    a2, 0
    movi    a3, 0
    retw
1:  call8   silica_rt_registry_name_taken
    j       1b
    .size   silica_rt_registry_require_free_device, . - silica_rt_registry_require_free_device

// silica_rt_registry_name_taken(): a registered name was already held by a live actor or supervisor
// (§20.3.1: spawn_registered, spawn_registered_supervisor, a supervised child id). In an actor it is a
// language-level failure, reason tag 2 (:language_error), ended where it stands like a case_clause; in
// main it is the language-level failure of §15.4.5.5: the failure atom's name, exit status 1. Never returns.
    .align  4
// silica_rt_convention_mismatch / silica_rt_language_error_current: the same failure for a call()/cast()
// whose target was spawned with the other calling convention (§16.2.6.4; nothing was enqueued) and for
// kill_abnormal naming the calling actor (§15.1.2.3).
    .global silica_rt_registry_name_taken
    .type   silica_rt_registry_name_taken, @function
    .global silica_rt_convention_mismatch
    .type   silica_rt_convention_mismatch, @function
    .global silica_rt_language_error_current
    .type   silica_rt_language_error_current, @function
silica_rt_convention_mismatch:
silica_rt_language_error_current:
silica_rt_registry_name_taken:
    entry   a1, 32
    call8   silica_rt_current_actor
    beqz    a10, 1f
    movi    a10, 2
    call8   silica_rt_actor_trap
1:  movi    a10, silica_rt_name_taken_msg
    call8   silica_rt_main_fail_exit
    j       1b
    .size   silica_rt_registry_name_taken, . - silica_rt_registry_name_taken

// silica_rt_actor_not_found(): cast_registered / call_registered / cast_dangerous_registered /
// cast_device_registered named a name no live actor holds in its registry
// (§20.3.1: they raise actor_not_found, as call() does for an ended actor). In an actor it
// is failure_reason (:explicit, :actor_not_found), tag 4, ended where it stands; in main it is the
// language-level failure of §15.4.5.5: the atom's name on the console, exit status 1. Never returns.
    .align  4
    .global silica_rt_actor_not_found
    .type   silica_rt_actor_not_found, @function
silica_rt_actor_not_found:
    entry   a1, 32
    call8   silica_rt_current_actor
    beqz    a10, 1f
    movi    a10, silica_registry_atom_actor_not_found
    l32i    a10, a10, 0
    call8   silica_rt_actor_trap_explicit
1:  movi    a10, silica_rt_actor_not_found_msg
    call8   silica_rt_main_fail_exit
    j       1b
    .size   silica_rt_actor_not_found, . - silica_rt_actor_not_found

// silica_rt_get_registry_actor() -> the registry actor_ref
    .align  4
    .global silica_rt_get_registry_actor
    .type   silica_rt_get_registry_actor, @function
silica_rt_get_registry_actor:
    entry   a1, 32
    movi    a10, silica_pid_registry_ref
    l32i    a10, a10, 0
    call8   silica_rt_acb_ident         // its identity (§15.1.4)
    mov     a2, a10
    mov     a3, a11
    retw
    .size   silica_rt_get_registry_actor, . - silica_rt_get_registry_actor

// The registry behaviour, in the emitted-function ABI: X0 = message record {op, name, pid} (its
// shape word, then three 8-byte slots), X1 = state (the table), X2 = the reply tuple buffer;
// returns X0 = that buffer with [+8] = the pair (status atom, actor_ref) and [+16] = the state.
// The pair is built in the registry actor's frame (chunk 15: no heap behind a reply) and placed
// into the blocked caller's stack by silica_rt_reply_place through its descriptor, as the emitted
// behaviour epilogue places a user reply; the caller's call site adopts it.
    .section .rodata
    .balign 16
silica_rt_pair_word2_desc_root:         // root-word form: one AGG entry (rt_state.S)
    .quad   1, -1
    .quad   4
    .word   silica_rt_pair_word2_desc, 0
silica_rt_pair_word2_desc:              // the aggregate: two word fields
    .quad   2, -1
    .quad   0, 0
    .quad   0, 0
    .section .text.silica_rt_actors, "ax"
    .literal_position
    .align  4
    .global silica_rt_pid_registry_beh
    .type   silica_rt_pid_registry_beh, @function
silica_rt_pid_registry_beh:
    entry   a1, 32
    mov     a7, a6                      // a7 = reply buffer
    movi    a10, 16
    call8   silica_rt_frame_alloc
    mov     a6, a10                     // a6 = pair
    l32i    a3, a2, 8                   // op
    l32i    a5, a2, 16                  // name
    l32i    a10, a2, 24                 // pid: a reference (§15.1.4), resolved to the ACB the
    l32i    a11, a2, 28                 // table holds (0: no actor)
    call8   silica_rt_ref_acb
    mov     a2, a10
    movi    a8, ATOM_INSERT
    beq     a3, a8, 1f
    movi    a8, ATOM_LOOKUP
    beq     a3, a8, 2f
    movi    a8, ATOM_DELETE
    beq     a3, a8, 3f
    movi    a8, ATOM_UNKNOWN_OP
    mov     a9, a2
    j       8f
    // :insert (§20.3.1): :name_taken when a live actor or supervisor holds the name (or the index is
    // outside the table, which no atom is); :actor_not_found when the actor has ended; :already_registered
    // when the actor holds another name; :ok when stored, or when the actor already holds this very name.
1:  REGISTRY_SLOTS a9
    bgeu    a5, a9, 12f
    beqz    a2, 13f
    l8ui    a8, a2, ACB_ALIVE
    beqz    a8, 13f
    slli    a9, a5, 2
    add     a9, a4, a9
    REG_LOCK a12, a13                   // the test and the store are one step for both cores
    l8ui    a8, a2, ACB_ALIVE           // again under the lock: an actor whose exit sweep has run is
    beqz    a8, 20f                     // never stored
    l32i    a8, a9, 0
    beqz    a8, 14f
    beq     a8, a2, 17f
    l8ui    a10, a8, ACB_ALIVE
    bnez    a10, 18f
14: l16ui    a8, a2, ACB_REG_NAME
    beqz    a8, 15f
    addi    a10, a5, 1
    bne     a8, a10, 19f
15: s32i    a2, a9, 0
    addi    a9, a5, 1
    s16i    a9, a2, ACB_REG_NAME
17: REG_UNLOCK a12, a13
    j       11f
18: REG_UNLOCK a12, a13
    j       12f
19: REG_UNLOCK a12, a13
    j       16f
20: REG_UNLOCK a12, a13
    j       13f
11: movi    a8, ATOM_OK
    mov     a9, a2
    j       8f
12: movi    a8, silica_registry_atom_name_taken
    l32i    a8, a8, 0
    mov     a9, a2
    j       8f
13: movi    a8, silica_registry_atom_actor_not_found
    l32i    a8, a8, 0
    movi    a9, 0
    j       8f
16: movi    a8, silica_registry_atom_already_registered
    l32i    a8, a8, 0
    mov     a9, a2
    j       8f
2:  REGISTRY_SLOTS a9
    bgeu    a5, a9, 21f
    slli    a9, a5, 2
    add     a9, a4, a9
    REG_LOCK a12, a13                   // the holder's identity is read while the slot names it
    l32i    a9, a9, 0
    beqz    a9, 22f
    l32i    a14, a9, ACB_ID
    l32i    a15, a9, ACB_ID + 4
22: REG_UNLOCK a12, a13
    beqz    a9, 21f
    movi    a8, ATOM_FOUND
    s32i    a8, a6, 0
    movi    a8, 0
    s32i    a8, a6, 4
    s32i    a14, a6, 8
    s32i    a15, a6, 12
    j       81f
21: movi    a8, ATOM_NOT_FOUND
    movi    a9, 0
    j       8f
3:  REGISTRY_SLOTS a9
    bgeu    a5, a9, 31f
    slli    a9, a5, 2
    add     a9, a4, a9
    REG_LOCK a12, a13
    movi    a8, 0
    s32i    a8, a9, 0
    REG_UNLOCK a12, a13
31: movi    a8, ATOM_OK
    mov     a9, a2
8:  s32i    a8, a6, 0
    movi    a8, 0
    s32i    a8, a6, 4
    mov     a10, a9                     // the pid answered: the identity of the ACB (all ones: none)
    call8   silica_rt_acb_ident
    s32i    a10, a6, 8
    s32i    a11, a6, 12
81:
    mov     a10, a6                     // the pair into the blocked caller's stack (a cast that
    movi    a11, 0                      // reached the registry: the pair stays in the frame)
    movi    a12, silica_rt_pair_word2_desc_root
    call8   silica_rt_reply_place
    movi    a8, 0
    s32i    a8, a7, 0
    s32i    a8, a7, 4
    s32i    a10, a7, 8
    s32i    a8, a7, 12
    s32i    a4, a7, 16
    s32i    a8, a7, 20
    mov     a2, a7
    movi    a3, 0
    retw
    .size   silica_rt_pid_registry_beh, . - silica_rt_pid_registry_beh

// silica_rt_registry_spawn(&ref word): the registry actor, with small stacks.
    .align  4
silica_rt_registry_spawn:
    entry   a1, 48
    mov     a6, a2
    l32i    a3, a2, 0
    bnez    a3, 9f
    REGISTRY_SLOTS a10
    slli    a10, a10, 2
    call8   silica_rt_alloc
    mov     a7, a10
    rur     a8, threadptr
    movi    a9, 0
    s32i    a9, a8, 0                   // X3: no trampoline
    movi    a9, 2
    s32i    a9, a8, 8                   // X4: default reservation, :keep_last_message
    mov     a10, a7
    movi    a11, 0
    movi    a12, silica_rt_pid_registry_beh
    movi    a13, 0
    movi    a14, 0
    movi    a8, silica_rt_runtime_spawner   // numbered by the runtime, not main (§15.1.4)
    movi    a9, silica_rt_spawn_rec_override
    s32i    a8, a9, 0
    call8   silica_rt_actor_spawn
    movi    a9, silica_rt_spawn_rec_override
    movi    a8, 0
    s32i    a8, a9, 0
    call8   silica_rt_ref_acb               // the registry never ends: its ACB is kept
    s32i    a10, a6, 0
    // the registries are runtime actors, not the program's root
    movi    a8, silica_rt_wait_root_acb
    l32i    a9, a8, 0
    bne     a9, a10, 9f
    movi    a9, 0
    s32i    a9, a8, 0
9:  retw
    .size   silica_rt_registry_spawn, . - silica_rt_registry_spawn

// Injected at the top of every program's main by the emitter.
    .align  4
    .global silica_pid_registry_init
    .type   silica_pid_registry_init, @function
silica_pid_registry_init:
    entry   a1, 32
    call8   silica_rt_actors_init
    movi    a10, silica_pid_registry_ref
    call8   silica_rt_registry_spawn
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_pid_registry_init, . - silica_pid_registry_init

    .align  4
    .global silica_dangerous_pid_registry_init
    .type   silica_dangerous_pid_registry_init, @function
silica_dangerous_pid_registry_init:
    entry   a1, 32
    call8   silica_rt_actors_init
    movi    a10, silica_dangerous_pid_registry_ref
    call8   silica_rt_registry_spawn
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_dangerous_pid_registry_init, . - silica_dangerous_pid_registry_init

// The third registry, for device workers (device spec §1): one more registry actor
// and a REGISTRY_SLOTS table on a board where SRAM is scarce (actor_memory_budget_plan.md).
    .align  4
    .global silica_device_pid_registry_init
    .type   silica_device_pid_registry_init, @function
silica_device_pid_registry_init:
    entry   a1, 32
    call8   silica_rt_actors_init
    movi    a10, silica_device_pid_registry_ref
    call8   silica_rt_registry_spawn
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_device_pid_registry_init, . - silica_device_pid_registry_init

// ---------------------------------------------------------------------------------------------
// Placement (spec §15.1.2 Actor Pinning Policy, §22.10)

// silica_rt_migrate_actor(X0 actor, X1 target core) -> 0 :ok, 1 :invalid_target,
// 2 :actor_not_found, 3 :migration_blocked. The move is applied at the actor's next dispatch
// boundary; a parked actor has none pending, so it moves at once. The mailbox moves with the
// actor (it is the actor's own), so message order is preserved (§15.1.2.4.1).
    .align  4
    .global silica_rt_migrate_actor
    .type   silica_rt_migrate_actor, @function
silica_rt_migrate_actor:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): its ACB, or 0
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    movi    a3, 0
    beqz    a2, 8f
    l8ui    a6, a2, ACB_KIND
    bnez    a6, 8f
    l8ui    a6, a2, ACB_ALIVE
    beqz    a6, 8f
    bnez    a5, 7f
    movi    a6, silica_rt_ncores
    l32i    a6, a6, 0
    bgeu    a4, a6, 7f
    SCHED_LOCK a8, a9
    l8ui    a6, a2, ACB_ON_CPU
    bnez    a6, 3f                      // on a core (its switch-out may not have saved it yet)
    l8ui    a6, a2, ACB_STATUS
    beqz    a6, 1f                      // idle: pin now
    movi    a7, ST_SUSPENDED
    beq     a6, a7, 1f                  // suspended in a call: resumes on the new core
3:  addi    a7, a4, 1
    s8i     a7, a2, ACB_TARGET          // running or queued: at the next dispatch boundary
    j       2f
1:  s8i     a4, a2, ACB_CORE
2:  SCHED_UNLOCK a8, a9
    movi    a2, 0
    movi    a3, 0
    retw
7:  movi    a2, 1
    movi    a3, 0
    retw
8:  movi    a2, 2
    movi    a3, 0
    retw
    .size   silica_rt_migrate_actor, . - silica_rt_migrate_actor

// pin_actor_to_core(X0, X1 core) -> 0 : a move (§22.10)
    .align  4
    .global silica_rt_pin_actor_to_core
    .type   silica_rt_pin_actor_to_core, @function
silica_rt_pin_actor_to_core:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    mov     a12, a4
    mov     a13, a5
    call8   silica_rt_migrate_actor
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_pin_actor_to_core, . - silica_rt_pin_actor_to_core

// The ESP32-S3's two LX7 cores are alike; both are reported as :performance cores, so a move to a
// performance core goes to core 0 and there is no efficiency core to move to.
    .align  4
    .global silica_rt_pin_actor_to_performance_core
    .type   silica_rt_pin_actor_to_performance_core, @function
silica_rt_pin_actor_to_performance_core:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    movi    a12, 0
    movi    a13, 0
    call8   silica_rt_migrate_actor
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_pin_actor_to_performance_core, . - silica_rt_pin_actor_to_performance_core

    .align  4
    .global silica_rt_pin_actor_to_efficiency_core
    .global silica_rt_pin_actor_realtime
    .global silica_rt_pin_actor_to_numa_node
    .global silica_rt_unpin_actor
    .type   silica_rt_pin_actor_to_efficiency_core, @function
silica_rt_pin_actor_to_efficiency_core:
silica_rt_pin_actor_realtime:
silica_rt_pin_actor_to_numa_node:
silica_rt_unpin_actor:
    entry   a1, 32
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_pin_actor_to_efficiency_core, . - silica_rt_pin_actor_to_efficiency_core

// silica_rt_set_actor_priority(X0 actor, X1 level) -> 0 :ok, 1 :actor_not_found (no actor, or one
// that has ended). Levels 0 low, 1 normal, 2 high choose the ready queue the actor waits in (§23.1.1
// priority hints; the emitter maps the program's :low / :normal / :high to them); anything else is
// normal. The level is also the actor's weight class under the weighted_fair and lottery policies.
    .align  4
    .global silica_rt_set_actor_priority
    .type   silica_rt_set_actor_priority, @function
silica_rt_set_actor_priority:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): its ACB, or 0
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    movi    a3, 0
    beqz    a2, 8f
    l8ui    a6, a2, ACB_ALIVE
    beqz    a6, 8f
    movi    a6, 3
    bltu    a4, a6, 1f
    movi    a4, 1
1:  s8i     a4, a2, ACB_PRIO
    movi    a2, 0
    movi    a3, 0
    retw
8:  movi    a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_set_actor_priority, . - silica_rt_set_actor_priority

// silica_rt_set_scheduler_policy(X0 code) -> 0 :ok, 1 :invalid_policy. Codes are POLICY_* (the
// emitter maps the program's policy atoms to them and the result back, prims_actors.silica
// emit_set_scheduler_policy). Takes effect at the next push or pop on every core; see
// "Dispatch-order policies" above for what happens to actors already queued.
    .align  4
    .global silica_rt_set_scheduler_policy
    .type   silica_rt_set_scheduler_policy, @function
silica_rt_set_scheduler_policy:
    entry   a1, 32
    bnez    a3, 7f
    movi    a4, POLICY_COUNT
    bgeu    a2, a4, 7f
    SCHED_LOCK a8, a9
    movi    a4, silica_rt_sched_policy
    s32i    a2, a4, 0
    SCHED_UNLOCK a8, a9
    movi    a2, 0
    movi    a3, 0
    retw
7:  movi    a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_set_scheduler_policy, . - silica_rt_set_scheduler_policy

// ---------------------------------------------------------------------------------------------
// Topology (spec §22.10). Records and lists are built in the emitter's layouts: a record is its
// shape word then one 8-byte slot per field; a List[T, normal] is a 24-byte handle {length, first chunk, cursor} over
// 24-byte chunks {slot 0, slot 1, next} (two 8-byte slots per chunk, rt_list.S).

// silica_rt_list_from_words(count, words*) -> list handle (0 = nil); words are 8-byte slots.
    .align  4
silica_rt_list_from_words:
    entry   a1, 48
    beqz    a2, 9f
    mov     a6, a2                      // a6 = n
    mov     a7, a3                      // a7 = words
    movi    a10, 24
    call8   silica_rt_frame_alloc
    mov     a5, a10                     // a5 = handle
    s32i    a6, a5, 0
    // first chunk holds n mod 2 == 1 ? one element at slot 1 : two elements
    movi    a4, 0                       // a4 = previous chunk (0: first)
    mov     a2, a6
    extui   a3, a6, 0, 1                // odd -> cursor 8
    slli    a3, a3, 3
    s32i    a3, a5, 16
1:  beqz    a2, 8f
    movi    a10, 24
    call8   silica_rt_frame_alloc
    bnez    a4, 2f
    s32i    a10, a5, 8
    j       3f
2:  s32i    a10, a4, 16
3:  mov     a4, a10
    // fill from `cursor` (first chunk) or 0 upward
    add     a8, a10, a3
    movi    a3, 0
    addi    a9, a10, 16
4:  bgeu    a8, a9, 1b
    l32i    a11, a7, 0
    s32i    a11, a8, 0
    l32i    a11, a7, 4
    s32i    a11, a8, 4
    addi    a7, a7, 8
    addi    a8, a8, 8
    addi    a2, a2, -1
    bnez    a2, 4b
8:  mov     a2, a5
    movi    a3, 0
    retw
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_list_from_words, . - silica_rt_list_from_words

// Reserved shape numbers of the records this runtime builds (emitter record_shape.silica,
// atom_table.silica seed_actor_runtime_atoms): the word every record starts with.
#define SHAPE_CORE_INFO        65537
#define SHAPE_CPU_TOPOLOGY     65538
#define SHAPE_CACHE_HIERARCHY  65541
#define SHAPE_ACTOR_MEMORY     65543

// silica_rt_core_info_record(id) -> { id, core_type, capabilities, frequency_mhz } (40 B: shape word, four slots)
    .align  4
silica_rt_core_info_record:
    entry   a1, 32
    mov     a6, a2
    movi    a10, 40
    call8   silica_rt_frame_alloc
    movi    a8, SHAPE_CORE_INFO
    s32i    a8, a10, 0
    s32i    a6, a10, 8
    srai    a6, a6, 31
    s32i    a6, a10, 12
    movi    a8, ATOM_PERFORMANCE
    s32i    a8, a10, 16
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_core_info_record, . - silica_rt_core_info_record

// silica_rt_get_core_capabilities(X0 id) -> X0 core_info; an id that names no core gives 0 and builds no
// record (the emitted call site answers the atom :no_such_core for it).
    .align  4
    .global silica_rt_get_core_capabilities
    .type   silica_rt_get_core_capabilities, @function
silica_rt_get_core_capabilities:
    entry   a1, 32
    movi    a4, silica_rt_ncores
    l32i    a4, a4, 0
    bnez    a3, 1f
    bgeu    a2, a4, 1f
    mov     a10, a2
    call8   silica_rt_core_info_record
    mov     a2, a10
    movi    a3, 0
    retw
1:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_get_core_capabilities, . - silica_rt_get_core_capabilities

// silica_rt_get_cpu_topology() -> X0 { cores, numa_nodes, cache_hierarchy }
    .align  4
    .global silica_rt_get_cpu_topology
    .type   silica_rt_get_cpu_topology, @function
silica_rt_get_cpu_topology:
    entry   a1, 64
    movi    a4, silica_rt_ncores
    l32i    a4, a4, 0
    movi    a5, 0
1:  bge     a5, a4, 2f
    mov     a10, a5
    call8   silica_rt_core_info_record
    slli    a6, a5, 3
    add     a6, a1, a6
    s32i    a10, a6, 0
    movi    a7, 0
    s32i    a7, a6, 4
    addi    a5, a5, 1
    j       1b
2:  mov     a10, a4
    mov     a11, a1
    call8   silica_rt_list_from_words
    mov     a6, a10                     // cores list
    movi    a10, 16                     // the records in the running frame (chunk 15 design §9.1:
    call8   silica_rt_frame_alloc       // runtime-built records; the call site adopts them)
    movi    a8, SHAPE_CACHE_HIERARCHY
    s32i    a8, a10, 0
    mov     a7, a10                     // cache_hierarchy { levels: nil }
    movi    a10, 32
    call8   silica_rt_frame_alloc
    movi    a8, SHAPE_CPU_TOPOLOGY
    s32i    a8, a10, 0
    s32i    a6, a10, 8
    s32i    a7, a10, 24
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_get_cpu_topology, . - silica_rt_get_cpu_topology

// silica_rt_get_performance_cores() -> List[int64] of every running core; efficiency cores: none
    .align  4
    .global silica_rt_get_performance_cores
    .type   silica_rt_get_performance_cores, @function
silica_rt_get_performance_cores:
    entry   a1, 48
    movi    a4, silica_rt_ncores
    l32i    a4, a4, 0
    movi    a5, 0
    movi    a7, 0
1:  bge     a5, a4, 2f
    slli    a6, a5, 3
    add     a6, a1, a6
    s32i    a5, a6, 0
    s32i    a7, a6, 4
    addi    a5, a5, 1
    j       1b
2:  mov     a10, a4
    mov     a11, a1
    call8   silica_rt_list_from_words
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_get_performance_cores, . - silica_rt_get_performance_cores

    .align  4
    .global silica_rt_get_efficiency_cores
    .type   silica_rt_get_efficiency_cores, @function
silica_rt_get_efficiency_cores:
    entry   a1, 32
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_get_efficiency_cores, . - silica_rt_get_efficiency_cores

// ---------------------------------------------------------------------------------------------
// Ending the program (spec §15.1.2.5).
//
// wait_for_exit() -> int64: main parks (ST_WAITQ) until an exit request is recorded, then returns
// the recorded value to main (a2 low word, a3 high word): the first cast_exit's value, or 0 for a
// line reading "exit" on the console's receive side (read by core 0's scheduler loop). main then
// continues, and the program ends when main returns, through the image's ordinary end of main
// (rt_start.S -> rt_console.S silica_rt_exit: the exit marker with main's result, then halt, core 0
// stalling the APP cpu first); the actors are abandoned. A program that has gone quiet waits. The
// flag is checked under the lock before parking, so a request recorded while main was still
// running returns at once; a resume without a recorded request (none is expected) parks again.
// From an actor the call returns 0 at once, as before.
    .align  4
    .global silica_rt_wait_for_exit
    .type   silica_rt_wait_for_exit, @function
silica_rt_wait_for_exit:
    entry   a1, 32
    call8   silica_rt_actors_init
    call8   silica_rt_current
    mov     a2, a10
    l8ui    a4, a2, ACB_KIND
    movi    a5, KIND_MAIN
    bne     a4, a5, 8f
    movi    a6, silica_rt_exit_flag
1:  SCHED_LOCK a8, a9
    l32i    a7, a6, 0
    bnez    a7, 2f                      // a request is recorded: return without parking
    movi    a4, ST_WAITQ
    s8i     a4, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched    // resumed by silica_rt_exit_request_record
    j       1b
2:  SCHED_UNLOCK a8, a9
    movi    a6, silica_rt_exit_request
    l32i    a2, a6, 0                   // the recorded int64 value, to main
    l32i    a3, a6, 4
    retw
8:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_wait_for_exit, . - silica_rt_wait_for_exit

// cast_exit(value: int64) -> boolean. a2:a3 = the value (low word, high word). Records the request
// and returns at once: 1 when it was recorded (main's wait returns this value), 0 when an earlier
// request already was. Any actor on either core; nothing here allocates. Nothing that follows the
// call in the same dispatch is guaranteed to run: main may end the program as soon as its core
// schedules it.
    .align  4
    .global silica_rt_cast_exit
    .type   silica_rt_cast_exit, @function
silica_rt_cast_exit:
    entry   a1, 32
    mov     a6, a2
    mov     a7, a3
    call8   silica_rt_actors_init
    mov     a10, a6
    mov     a11, a7
    call8   silica_rt_exit_request_record
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_cast_exit, . - silica_rt_cast_exit

// ---------------------------------------------------------------------------------------------
// Monitors (spec §15.4.8.6) and links (§15.4.8.5).
//
// Each actor owns its half of every monitor and link it takes part in. A half is one 24-byte node of
// the actor's own state chain (rt_state.S silica_rt_state_alloc), on one list whose head is the ACB
// word ACB_HALVES: "I watch B with reference R", "A watches me with reference R", "I am linked to P".
// Only the owner reads or writes its list: inside its own dispatch (monitor, demonitor, link, unlink),
// at its dispatch boundary (its core's scheduler, handling a runtime node for it while it is that
// core's current actor) and in its exit path (whichever context runs it: the actor is then on no
// core, and the scheduler lock it changed hands under orders the memory). There is no record two
// actors share, no table, no list of all monitors, no lock of their own and no heap block for a half:
// the halves are released with the actor's state chain, and the only limit is the actor's memory.
//
// Whatever concerns the other actor reaches it as a RUNTIME NODE in its mailbox: an ordinary message
// node whose MSG_HANDLER names the routine that handles it, queued by identity in one critical section
// of the scheduler lock, as every cast is (rt_w_send). The actor's core's scheduler calls that routine
// when it is about to dispatch the actor and finds the node at the head of its mailbox
// (silica_rt_sched_loop, silica_rt_node_run), on the scheduler's stack; the actor's loop never takes
// such a node (silica_rt_actor_main and silica_rt_actor_recv leave it queued), so a behaviour never
// sees one, and an actor that only ever receives runtime nodes holds no stack. The nodes:
//   WATCH(A, R)    to B: B adds "A watches me, R".            (monitor)
//   UNWATCH(A, R)  to B: B drops that half if it has it.      (demonitor; A's end)
//   LINK(A)        to B: B adds "linked to A" unless it has it.   (link)
//   UNLINK(A)      to B: B drops that half if it has it.      (unlink; A's end with :normal)
//   EXIT(A, why)   to B, at the HEAD of B's mailbox: B drops its half for A; if it had one, the reason
//                  is not :normal and B is neither a supervisor nor a registry, B's reason is set and
//                  its alive flag cleared, and B's scheduler runs its exit path at this boundary
//                  (silica_rt_actor_boundary). No exit path runs inside another.
//   DOWN           to A: the message (:down, monitor_ref, actor_ref, failure_reason) itself, an
//                  ordinary cast node with a routine: A's half for the reference is dropped, then the
//                  node is dispatched to A's behaviour like any message (no filtering against A's halves).
// The caller's own half is made, or dropped, directly in monitor / link / demonitor / unlink: the
// state chain is disjoint from every frame on this target, so a node can be taken from it during a
// dispatch. That gives the two orderings the design asks for: the watcher's half exists before its
// DOWN can be dispatched (the DOWN is queued behind the dispatch that called monitor), and an unlink
// that has returned is never followed by the peer's exit ending the caller (the caller's half is gone
// before the UNLINK is sent, and an EXIT that finds no half is dropped).
//
// The end of an actor X (silica_rt_watch_exit, through silica_rt_watch_hook from the exit path, with
// X's alive flag clear so that nothing more is queued for it and its identity and reason final): every
// runtime node still in its mailbox is answered by its own routine (WATCH: a DOWN with X's reason to
// the watcher; LINK: EXIT, or UNLINK when X ended :normal; the others: nothing), then every half by
// its kind's routine ("A watches me": DOWN to A; "I watch B": UNWATCH to B; "linked to P": EXIT to P,
// or UNLINK when X ended :normal). A send to an actor that has ended is not delivered, and a send that
// finds no memory for its node or its block is dropped: the exit path never fails.
//
// The state chain's rebuild (rt_state.S silica_rt_state_dispatch_end: an unproven dispatch and a
// compaction request copy the live state into a fresh chain and free the old one) carries the halves
// across: each half names silica_rt_watch_carry (HALF_CARRY), which that routine calls before the old
// chain goes back. An actor with no state chain gets a small first chunk for its halves here (the
// heads and three halves, 608 bytes, instead of the 2 KB a state gets).
//
// Memory exhausted while adding a half ends the owning actor as an allocation failure does,
// (:explicit, :out_of_memory): in monitor / link through silica_rt_region_alloc_failed (the caller is
// the running actor), in the WATCH and LINK routines by the same reason set on the actor the scheduler
// is handling the node for (rt_w_fail_oom: the node goes back to the head of its mailbox, so the end
// answers it).
//
// Everything is in sections of its own (the shared part .text.silica_rt_watch, the monitors' and the
// links'), reached only through words that hold addresses: silica_rt_watch_hook, a node's MSG_HANDLER,
// a half's HALF_CLASS and HALF_CARRY. An image whose program uses neither carries none of it.
#define HALF_NEXT       0       // the next half (0: the last)
#define HALF_CLASS      4       // its kind: the address of the kind's word, which names its routine at the end
#define HALF_ID         8       // the other actor's identity (8 B)
#define HALF_REF        16      // the monitor reference (0 for a link)
#define HALF_CARRY      20      // silica_rt_watch_carry (rt_state.S calls it through this word)
#define HALF_SIZE       24
// a runtime node (MSG_KIND 2 with no payload: nothing dispatches it)
#define CTL_REASON      MSG_REPLY       // the sender's reason: tag in bits 0-7, atom or detail in bits 16-31
#define CTL_FROM        MSG_PARK_SP     // the sender's identity (8 B), then
#define CTL_REF         MSG_PARK_CHUNK  //   the monitor reference (0 for a link): laid out as HALF_ID, HALF_REF
#define ATOM_NOPROC     8       // the fixed prefix (atoms/atom_table.silica), after :unknown
#define DOWN_SIZE       64
// the state chain's first chunk (rt_state.S SCH_*)
#define W_SCH_SIZE      4
#define W_SCH_CUR       8
#define W_SCH_END       12
#define W_SCH_HEADS     16
#define W_SCH_HEADS_BYTES 520
#define W_SCH_NODES     536     // where the first chunk's nodes begin
#define W_SCH_FIRST     608     // a first chunk for halves alone: the header, the heads, three halves

// silica_rt_failure_reason_key(X0 = a failure_reason word) -> X0 = its key: an atom's index as it is,
// the address of an (:explicit, atom) pair (65536 or above) as 65536 + the pair's atom. Equal reasons
// have equal keys: == and != on failure_reason values compare them (spec §15.4.11.2). In a section of
// its own (only an image that compares failure_reason values carries it).
    .section .text.silica_rt_failure_reason_key, "ax"
    .literal_position
    .align  4
    .global silica_rt_failure_reason_key
    .type   silica_rt_failure_reason_key, @function
silica_rt_failure_reason_key:
    entry   a1, 32
    movi    a8, 65536
    bltu    a2, a8, 1f
    l32i    a2, a2, 8
    add     a2, a2, a8
1:  movi    a3, 0
    retw
    .size   silica_rt_failure_reason_key, . - silica_rt_failure_reason_key

// --- The shared part: halves, runtime nodes, the end of an actor, the carry.
    .section .text.silica_rt_watch, "ax"
    .literal_position

// rt_w_install(): the exit path's hook names silica_rt_watch_exit from the first monitor() or link() on
// (stored under the scheduler lock, before the caller queues its first runtime node).
    .align  4
    .type   rt_w_install, @function
rt_w_install:
    entry   a1, 32
    SCHED_LOCK a8, a9
    movi    a8, silica_rt_watch_hook
    movi    a9, silica_rt_watch_exit
    s32i    a9, a8, 0
    SCHED_UNLOCK a8, a9
    retw
    .size   rt_w_install, . - rt_w_install

// rt_w_node() -> a zeroed message node, or 0 when there is no memory for one (silica_rt_alloc_node
// ends the program instead).
    .align  4
    .type   rt_w_node, @function
rt_w_node:
    entry   a1, 32
    FREE_LOCK a8, a9
    movi    a3, silica_rt_node_free
    l32i    a2, a3, 0
    beqz    a2, 1f
    l32i    a4, a2, MSG_NEXT
    s32i    a4, a3, 0
    FREE_UNLOCK a8, a9
    mov     a10, a2
    movi    a11, MSG_SIZE
    call8   silica_rt_zero_block
    retw
1:  FREE_UNLOCK a8, a9
    movi    a10, MSG_SIZE
    call8   silica_rt_alloc_or_null     // zeroed
    mov     a2, a10
    retw
    .size   rt_w_node, . - rt_w_node

// rt_w_half_add(a2 = acb, a3 = the kind's word, a4:a5 = the other actor's identity, a6 = the reference)
// -> a2 = the new half, at the head of the actor's list, or 0 when its state chain cannot grow.
    .align  4
    .type   rt_w_half_add, @function
rt_w_half_add:
    entry   a1, 32
    l32i    a8, a2, ACB_SCHAIN
    bnez    a8, 1f
    movi    a10, W_SCH_FIRST            // no state chain yet: a small first chunk, its heads empty
    call8   silica_rt_alloc_or_null
    mov     a7, a10
    beqz    a7, 9f
    movi    a8, 0
    s32i    a8, a7, 0                   // SCH_NEXT
    movi    a8, W_SCH_FIRST
    s32i    a8, a7, W_SCH_SIZE
    add     a8, a8, a7
    s32i    a8, a7, W_SCH_END
    movi    a8, W_SCH_NODES
    add     a8, a8, a7
    s32i    a8, a7, W_SCH_CUR
    addi    a10, a7, W_SCH_HEADS
    movi    a11, W_SCH_HEADS_BYTES
    call8   silica_rt_zero_block
    s32i    a7, a2, ACB_SCHAIN
    s32i    a7, a2, ACB_SCUR
    movi    a8, 0
    s32i    a8, a2, ACB_SBYTES
1:  mov     a10, a2                     // the chain exists (just above, or before): the entry that
    movi    a11, HALF_SIZE              // never makes a first chunk, so no memory is a 0 here and
    call8   silica_rt_state_alloc_chained   // never the running actor's end (rt_state.S)
    mov     a7, a10
    beqz    a7, 9f
    s32i    a3, a7, HALF_CLASS
    s32i    a4, a7, HALF_ID
    s32i    a5, a7, HALF_ID + 4
    s32i    a6, a7, HALF_REF
    movi    a8, silica_rt_watch_carry
    s32i    a8, a7, HALF_CARRY
    l32i    a8, a2, ACB_HALVES
    s32i    a8, a7, HALF_NEXT
    s32i    a7, a2, ACB_HALVES
9:  mov     a2, a7
    retw
    .size   rt_w_half_add, . - rt_w_half_add

// rt_w_find(a2 = acb, a3 = the kind's word, a4:a5 = an identity, a6 = a reference) -> a2 = the actor's
// half of that kind for that identity and reference, or 0; a3 = the word that points at it. Leaf.
    .align  4
    .type   rt_w_find, @function
rt_w_find:
    entry   a1, 32
    movi    a7, ACB_HALVES
    add     a7, a7, a2
1:  l32i    a8, a7, 0
    beqz    a8, 9f
    l32i    a9, a8, HALF_CLASS
    bne     a9, a3, 2f
    l32i    a9, a8, HALF_ID
    bne     a9, a4, 2f
    l32i    a9, a8, HALF_ID + 4
    bne     a9, a5, 2f
    l32i    a9, a8, HALF_REF
    beq     a9, a6, 9f
2:  mov     a7, a8                      // HALF_NEXT is the half's first word
    j       1b
9:  mov     a2, a8
    mov     a3, a7
    retw
    .size   rt_w_find, . - rt_w_find

// rt_w_find_ref(a2 = acb, a3 = the kind's word, a4 = a reference) -> as rt_w_find, whatever the
// identity. Leaf.
    .align  4
    .type   rt_w_find_ref, @function
rt_w_find_ref:
    entry   a1, 32
    movi    a7, ACB_HALVES
    add     a7, a7, a2
1:  l32i    a8, a7, 0
    beqz    a8, 9f
    l32i    a9, a8, HALF_CLASS
    bne     a9, a3, 2f
    l32i    a9, a8, HALF_REF
    beq     a9, a4, 9f
2:  mov     a7, a8
    j       1b
9:  mov     a2, a8
    mov     a3, a7
    retw
    .size   rt_w_find_ref, . - rt_w_find_ref

// rt_w_drop(a2 = acb, a3 = a half of its list, a4 = the word that points at it): out of the list, back
// to the state chain's free list for its size.
    .align  4
    .type   rt_w_drop, @function
rt_w_drop:
    entry   a1, 32
    l32i    a8, a3, HALF_NEXT
    s32i    a8, a4, 0
    mov     a10, a2
    mov     a11, a3
    movi    a12, HALF_SIZE
    call8   silica_rt_state_free
    retw
    .size   rt_w_drop, . - rt_w_drop

// rt_w_drop_from(a2 = acb, a3 = the kind's word, a4 = the address of an identity and a reference (12 B,
// as HALF_ID or CTL_FROM)) -> a2 = 1 when the actor had that half (it is dropped), else 0.
    .align  4
    .type   rt_w_drop_from, @function
rt_w_drop_from:
    entry   a1, 32
    mov     a10, a2
    mov     a11, a3
    l32i    a12, a4, 0
    l32i    a13, a4, 4
    l32i    a14, a4, 8
    call8   rt_w_find
    beqz    a10, 9f
    mov     a12, a11                    // the word that points at it
    mov     a11, a10                    // the half
    mov     a10, a2
    call8   rt_w_drop
    movi    a2, 1
    retw
9:  movi    a2, 0
    retw
    .size   rt_w_drop_from, . - rt_w_drop_from

// rt_w_send(a2 = the sending actor's ACB, a3 = the node's routine, a4:a5 = the target's identity, a6 =
// the reference, a7 = 1 for the head of the mailbox, ahead of everything queued, else 0 for its tail)
// -> a2 = 1 the runtime node is on the mailbox of the live actor with that identity, 0 no live actor
// has it, 2 no memory for the node. The node carries the sender's identity and its reason as they are
// now. Resolution, the alive test and the enqueue are one critical section. Frame: [a1+0] the node.
    .align  4
    .type   rt_w_send, @function
rt_w_send:
    entry   a1, 48
    call8   rt_w_node
    beqz    a10, 8f
    s32i    a10, a1, 0
    movi    a8, 2
    s32i    a8, a10, MSG_KIND
    s32i    a3, a10, MSG_HANDLER
    l32i    a8, a2, ACB_ID
    s32i    a8, a10, CTL_FROM
    l32i    a8, a2, ACB_ID + 4
    s32i    a8, a10, CTL_FROM + 4
    s32i    a6, a10, CTL_REF
    l8ui    a8, a2, ACB_REASON_TAG
    l16ui   a9, a2, ACB_REASON_ATOM
    slli    a9, a9, 16
    or      a8, a8, a9
    s32i    a8, a10, CTL_REASON
    SCHED_LOCK a8, a9
    mov     a10, a4
    mov     a11, a5
    call8   silica_rt_idt_find_locked
    mov     a6, a11                     // a6 = the target
    beqz    a6, 7f
    l8ui    a8, a6, ACB_ALIVE
    beqz    a8, 7f
    l32i    a3, a1, 0                   // a3 = the node
    bnez    a7, 2f
    movi    a8, 0
    s32i    a8, a3, MSG_NEXT
    l32i    a8, a6, ACB_MB_TAIL
    beqz    a8, 3f
    s32i    a3, a8, MSG_NEXT
    s32i    a3, a6, ACB_MB_TAIL
    j       4f
2:  l32i    a8, a6, ACB_MB_HEAD         // the head: the next node the actor's boundary meets
    s32i    a8, a3, MSG_NEXT
    s32i    a3, a6, ACB_MB_HEAD
    bnez    a8, 4f
    s32i    a3, a6, ACB_MB_TAIL
    j       4f
3:  s32i    a3, a6, ACB_MB_HEAD
    s32i    a3, a6, ACB_MB_TAIL
4:  mov     a10, a6
    call8   silica_rt_make_ready
    SCHED_UNLOCK a8, a9
    movi    a2, 1
    retw
7:  SCHED_UNLOCK a8, a9
    l32i    a10, a1, 0
    call8   silica_rt_free_node
    movi    a2, 0
    retw
8:  movi    a2, 2
    retw
    .size   rt_w_send, . - rt_w_send

// rt_w_fail_oom(a2 = acb, a3 = the runtime node its scheduler took off its mailbox): the actor has no
// memory for the half the node asks for. The node goes back to the head of the mailbox (the end answers
// it) and the actor ends as an allocation failure ends an actor, (:explicit, :out_of_memory), where it
// stands (ST_FAULTED: silica_rt_sched_loop runs its exit path, no root note). An actor another core
// ended meanwhile keeps its own reason and ends at the boundary.
    .align  4
    .type   rt_w_fail_oom, @function
rt_w_fail_oom:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l32i    a8, a2, ACB_MB_HEAD
    s32i    a8, a3, MSG_NEXT
    s32i    a3, a2, ACB_MB_HEAD
    bnez    a8, 1f
    s32i    a3, a2, ACB_MB_TAIL
1:  l8ui    a8, a2, ACB_ALIVE
    beqz    a8, 2f
    movi    a8, silica_registry_atom_out_of_memory
    l32i    a8, a8, 0
    s16i    a8, a2, ACB_REASON_ATOM
    movi    a8, 4
    s8i     a8, a2, ACB_REASON_TAG
    movi    a8, 0
    s8i     a8, a2, ACB_ALIVE
    movi    a8, ST_FAULTED
    s8i     a8, a2, ACB_STATUS
2:  SCHED_UNLOCK a8, a9
    retw
    .size   rt_w_fail_oom, . - rt_w_fail_oom

// rt_w_at_limit(a2 = acb) -> a2 = 1 when the actor has a watch limit (set_actor_watch_limit, spec
// §15.4.8.7: a half of the limit's kind, the limit in its HALF_ID) and the halves other actors placed on
// it ("A watches me", "linked to P") number that limit or more; else 0. Each kind's descriptor carries a
// second word for this: 0 not counted, 1 counted, 2 the limit itself. Leaf.
    .align  4
    .type   rt_w_at_limit, @function
rt_w_at_limit:
    entry   a1, 32
    movi    a7, ACB_HALVES
    add     a7, a7, a2
    l32i    a8, a7, 0
    movi    a9, 0
    movi    a10, -1
1:  beqz    a8, 3f
    l32i    a11, a8, HALF_CLASS
    l32i    a11, a11, 4
    bnei    a11, 1, 2f
    addi    a9, a9, 1
2:  bnei    a11, 2, 4f
    l32i    a10, a8, HALF_ID
4:  l32i    a8, a8, HALF_NEXT
    j       1b
3:  movi    a2, 0
    bltz    a10, 5f
    blt     a9, a10, 5f
    movi    a2, 1
5:  retw
    .size   rt_w_at_limit, . - rt_w_at_limit

// The atoms of a refusal at the watch limit, as the build spells them (emitter_core.silica
// xt_runtime_registry_words); -1 in an image whose program never calls set_actor_watch_limit.
    .section .rodata.silica_rt_watch_limit_atoms, "a"
    .balign 4
    .weak   silica_rt_monitor_limit_reached_atom
silica_rt_monitor_limit_reached_atom:
    .word   -1
    .weak   silica_rt_link_refused_atom
silica_rt_link_refused_atom:
    .word   -1
    .section .text.silica_rt_watch, "ax"
    .literal_position

// silica_rt_watch_exit(a2 = an ending actor's ACB), through silica_rt_watch_hook from the exit path
// (silica_rt_watch_run), before its mailbox is drained: alive is clear, and once the scheduler lock
// has been taken and dropped here every enqueue that saw the actor alive is complete and no other can
// happen, so the mailbox is read without the lock (the routines below send, which takes it). The ACB
// still carries its identity and its final reason. Every runtime node in the mailbox is answered by
// its routine (called with a4 = 1: the actor has ended), then every half by its kind's routine. The
// nodes go back with the mailbox and the halves with the state chain. The calls go through registers:
// the depth is declared (silica_rt_watch_run, which is its only caller, explains the figure).
    .align  4
    .global silica_rt_watch_exit
    .type   silica_rt_watch_exit, @function
silica_rt_watch_exit:
    entry   a1, 32
    SCHED_LOCK a8, a9
    SCHED_UNLOCK a8, a9
    l32i    a3, a2, ACB_MB_HEAD
1:  beqz    a3, 2f
    l32i    a8, a3, MSG_HANDLER
    beqz    a8, 11f
    mov     a10, a2
    mov     a11, a3
    movi    a12, 1
    callx8  a8
11: l32i    a3, a3, MSG_NEXT
    j       1b
2:  l32i    a3, a2, ACB_HALVES
3:  beqz    a3, 9f
    l32i    a8, a3, HALF_CLASS
    l32i    a8, a8, 0
    mov     a10, a2
    mov     a11, a3
    callx8  a8
    l32i    a3, a3, HALF_NEXT
    j       3b
9:  retw
    .size   silica_rt_watch_exit, . - silica_rt_watch_exit
#ifdef SILICA_GUEST
    .set    silica_rt_watch_exit__stack_bound, 736
#else
    .set    silica_rt_watch_exit__stack_bound, 352
#endif

// silica_rt_watch_carry(a2 = acb), through a half's HALF_CARRY from rt_state.S
// silica_rt_state_dispatch_end when the state was copied into a fresh chain (ACB_SCHAIN names it) and
// the old chain is about to go back: every half is copied into a node of the fresh chain and the list
// is relinked, one half at a time, so the list is whole at every step. No memory for a copy ends the
// actor, (:explicit, :out_of_memory) (silica_rt_region_alloc_failed: the actor is the running one); its
// end then reads the list as it stands.
    .align  4
    .global silica_rt_watch_carry
    .type   silica_rt_watch_carry, @function
silica_rt_watch_carry:
    entry   a1, 32
    movi    a3, ACB_HALVES
    add     a3, a3, a2                  // a3 = the word that points at the half being moved
1:  l32i    a4, a3, 0
    beqz    a4, 9f
    mov     a10, a2
    movi    a11, HALF_SIZE
    call8   silica_rt_state_alloc
    bnez    a10, 2f
    call8   silica_rt_region_alloc_failed   // does not return in an actor
    retw
2:  l32i    a8, a4, HALF_NEXT
    s32i    a8, a10, HALF_NEXT
    l32i    a8, a4, HALF_CLASS
    s32i    a8, a10, HALF_CLASS
    l32i    a8, a4, HALF_ID
    s32i    a8, a10, HALF_ID
    l32i    a8, a4, HALF_ID + 4
    s32i    a8, a10, HALF_ID + 4
    l32i    a8, a4, HALF_REF
    s32i    a8, a10, HALF_REF
    l32i    a8, a4, HALF_CARRY
    s32i    a8, a10, HALF_CARRY
    s32i    a10, a3, 0
    mov     a3, a10                     // HALF_NEXT is the copy's first word: it names the next old half
    j       1b
9:  retw
    .size   silica_rt_watch_carry, . - silica_rt_watch_carry

// --- Monitors: monitor, demonitor and the DOWN message.
//
// Monitor references count up from 1 and are not reused (the counter is read and written under the
// scheduler lock). The DOWN is the tuple (:down, monitor_ref, actor_ref, failure_reason), one 8-byte
// slot per element, in a 64-byte heap block that is the message's mailbox buffer (the receiver's
// dispatch frees it), with the pair (:explicit, atom) at +48 when the reason is one: the exit report's
// layout and rules (rt_supervisors.S silica_rt_sup_exit_report). A watcher that has ended gets
// nothing. A watcher whose behaviour is call-only (§16.2.6.4) takes the DOWN too: the node is queued
// with no caller and no test of the convention, the behaviour is run with it as for a call made by the
// runtime, and the reply it returns is discarded (silica_rt_run_behaviour reads the result's own tag).
// Nothing waits for the watcher.
    .section .bss.silica_rt_monitors, "aw", @nobits
    .balign 4
silica_rt_monitor_next:                 // the last reference handed out
    .space  4

// :down as the build spells it (emitter_core.silica xt_runtime_registry_words); -1 in a hand-written image.
// Then the two kinds of half a monitor makes: each word names the kind's routine at its owner's end.
    .section .rodata.silica_rt_monitors, "a"
    .balign 4
    .weak   silica_rt_monitor_down_atom
silica_rt_monitor_down_atom:
    .word   -1
rt_mon_class_watching:                  // "I watch the actor HALF_ID with reference HALF_REF"
    .word   rt_mon_x_watching, 0        // (the second word: not counted against a watch limit)
rt_mon_class_watched:                   // "the actor HALF_ID watches me with reference HALF_REF"
    .word   rt_mon_x_watched, 1         // (counted: another actor placed it)

    .section .text.silica_rt_monitors, "ax"
    .literal_position

// rt_mon_send_down(a2:a3 = the watcher's identity, a4 = the monitor reference, a5:a6 = the target's
// identity, a7 = the reason: tag in bits 0-7 (ACB_REASON_TAG's; 6 = :noproc), the atom of tag 4 in bits
// 16-31): the DOWN goes onto the mailbox of the live actor with the watcher's identity, whatever its
// calling convention, marked with rt_mon_h_down; resolution and enqueue are one critical section. No
// live watcher, or no memory for the block or the node: nothing is sent. Never waits.
    .align  4
    .type   rt_mon_send_down, @function
rt_mon_send_down:
    entry   a1, 48
    movi    a10, DOWN_SIZE
    call8   silica_rt_alloc_or_null     // zeroed
    beqz    a10, 9f
    movi    a8, silica_rt_monitor_down_atom
    l32i    a8, a8, 0
    s32i    a8, a10, 0                  // :down
    s32i    a4, a10, 8                  // monitor_ref
    s32i    a5, a10, 16                 // actor_ref
    s32i    a6, a10, 20
    extui   a8, a7, 0, 8                // the reason tag -> the failure_reason word
    movi    a9, ATOM_NORMAL
    beqz    a8, 2f
    movi    a9, ATOM_LANGUAGE_ERROR
    beqi    a8, 2, 2f
    movi    a9, ATOM_MEMORY_FAULT
    beqi    a8, 3, 2f
    movi    a9, ATOM_NOPROC
    beqi    a8, 6, 2f
    bnei    a8, 7, 15f                  // 7: refused at the target's watch limit, :limit_reached
    movi    a9, silica_rt_monitor_limit_reached_atom
    l32i    a9, a9, 0
    j       2f
15: movi    a9, ATOM_UNKNOWN
    bnei    a8, 4, 2f
    movi    a9, ATOM_EXPLICIT           // (:explicit, atom): the pair at +48
    s32i    a9, a10, 48
    extui   a9, a7, 16, 16
    s32i    a9, a10, 56
    addi    a9, a10, 48
2:  s32i    a9, a10, 24                 // failure_reason
    mov     a6, a10                     // a6 = the block
    call8   rt_w_node
    mov     a7, a10                     // a7 = the node: a cast's (kind 0, no caller, no reply wanted)
    beqz    a7, 7f
    s32i    a6, a7, MSG_PAYLOAD
    s32i    a6, a7, MSG_BUF_BLOCK
    movi    a8, DOWN_SIZE
    s32i    a8, a7, MSG_BUF_BYTES
    movi    a8, 1
    s32i    a8, a7, MSG_PAYLOAD_OWNED
    movi    a8, rt_mon_h_down
    s32i    a8, a7, MSG_HANDLER
    SCHED_LOCK a8, a9
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_idt_find_locked
    mov     a4, a11                     // a4 = the watcher
    beqz    a4, 8f
    l8ui    a8, a4, ACB_ALIVE
    beqz    a8, 8f
    movi    a8, 0
    s32i    a8, a7, MSG_NEXT
    l32i    a8, a4, ACB_MB_TAIL
    beqz    a8, 4f
    s32i    a7, a8, MSG_NEXT
    s32i    a7, a4, ACB_MB_TAIL
    j       5f
4:  s32i    a7, a4, ACB_MB_HEAD
    s32i    a7, a4, ACB_MB_TAIL
5:  mov     a10, a4
    call8   silica_rt_make_ready
    SCHED_UNLOCK a8, a9
    retw
8:  SCHED_UNLOCK a8, a9                 // the watcher has ended: the node and the block go back
    mov     a10, a7
    call8   silica_rt_free_node
7:  mov     a10, a6
    call8   silica_rt_free
9:  retw
    .size   rt_mon_send_down, . - rt_mon_send_down

// rt_mon_fire(a2 = an ending actor's ACB, a3 = the address of a watcher's identity and its reference
// (12 B: a half's HALF_ID, a WATCH node's CTL_FROM)): the DOWN for that monitor, with this actor's
// identity and reason.
    .align  4
    .type   rt_mon_fire, @function
rt_mon_fire:
    entry   a1, 32
    l32i    a10, a3, 0
    l32i    a11, a3, 4
    l32i    a12, a3, 8
    l32i    a13, a2, ACB_ID
    l32i    a14, a2, ACB_ID + 4
    l8ui    a15, a2, ACB_REASON_TAG
    l16ui   a8, a2, ACB_REASON_ATOM
    slli    a8, a8, 16
    or      a15, a15, a8
    call8   rt_mon_send_down
    retw
    .size   rt_mon_fire, . - rt_mon_fire

// The end of an actor that is watched (a2 = its ACB, a3 = the half): its watcher gets the DOWN.
    .align  4
    .type   rt_mon_x_watched, @function
rt_mon_x_watched:
    entry   a1, 32
    mov     a10, a2
    addi    a11, a3, HALF_ID
    call8   rt_mon_fire
    retw
    .size   rt_mon_x_watched, . - rt_mon_x_watched

// The end of an actor that watches (a2 = its ACB, a3 = the half), and demonitor: UNWATCH to the
// target, which then drops its half. -> a2 as rt_w_send answers.
    .align  4
    .type   rt_mon_x_watching, @function
rt_mon_x_watching:
    entry   a1, 32
    mov     a10, a2
    movi    a11, rt_mon_h_unwatch
    l32i    a12, a3, HALF_ID
    l32i    a13, a3, HALF_ID + 4
    l32i    a14, a3, HALF_REF
    movi    a15, 0
    call8   rt_w_send
    mov     a2, a10
    retw
    .size   rt_mon_x_watching, . - rt_mon_x_watching

// The runtime nodes' routines: (a2 = the actor the node is queued for, a3 = the node, a4 = 0 a live
// actor at its dispatch boundary, called by its scheduler through silica_rt_node_run with the node
// off the mailbox (the DOWN: still on it); 1 an actor that has ended, called by silica_rt_watch_exit
// with the node still queued, the result not read). For a live actor the routine gives the node back
// (or queues it again, rt_w_fail_oom).

// WATCH(A, R): the actor adds "A watches me, R". Ended: A gets the DOWN with the actor's reason.
    .align  4
    .type   rt_mon_h_watch, @function
rt_mon_h_watch:
    entry   a1, 32
    bnez    a4, 5f
    // at the actor's watch limit: no half; the watcher has its DOWN with :limit_reached at once
    mov     a10, a2
    call8   rt_w_at_limit
    beqz    a10, 3f
    l32i    a10, a3, CTL_FROM
    l32i    a11, a3, CTL_FROM + 4
    l32i    a12, a3, CTL_REF
    l32i    a13, a2, ACB_ID
    l32i    a14, a2, ACB_ID + 4
    movi    a15, 7
    call8   rt_mon_send_down
    mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
    retw
3:  mov     a10, a2
    movi    a11, rt_mon_class_watched
    l32i    a12, a3, CTL_FROM
    l32i    a13, a3, CTL_FROM + 4
    l32i    a14, a3, CTL_REF
    call8   rt_w_half_add
    beqz    a10, 4f
    mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
    retw
4:  mov     a10, a2
    mov     a11, a3
    call8   rt_w_fail_oom
    movi    a2, 0
    retw
5:  mov     a10, a2
    addi    a11, a3, CTL_FROM
    call8   rt_mon_fire
    retw
    .size   rt_mon_h_watch, . - rt_mon_h_watch

// UNWATCH(A, R): the actor drops "A watches me, R" if it has it. Ended: nothing.
    .align  4
    .type   rt_mon_h_unwatch, @function
rt_mon_h_unwatch:
    entry   a1, 32
    bnez    a4, 9f
    mov     a10, a2
    movi    a11, rt_mon_class_watched
    addi    a12, a3, CTL_FROM
    call8   rt_w_drop_from
    mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
9:  retw
    .size   rt_mon_h_unwatch, . - rt_mon_h_unwatch

// The DOWN reaching the head of its watcher's mailbox (the node stays there): the watcher's half for
// the reference is dropped (the monitor has fired), the node is an ordinary message from here on, and
// the mailbox is served as usual: the behaviour gets it in every case. Ended: nothing.
    .align  4
    .type   rt_mon_h_down, @function
rt_mon_h_down:
    entry   a1, 32
    bnez    a4, 9f
    movi    a8, 0
    s32i    a8, a3, MSG_HANDLER
    l32i    a8, a3, MSG_PAYLOAD
    mov     a10, a2
    movi    a11, rt_mon_class_watching
    l32i    a12, a8, 8                  // the DOWN's monitor reference
    call8   rt_w_find_ref
    beqz    a10, 9f
    mov     a12, a11
    mov     a11, a10
    mov     a10, a2
    call8   rt_w_drop
9:  movi    a2, 1
    retw
    .size   rt_mon_h_down, . - rt_mon_h_down

// monitor(X0 = the target's reference) -> X0 = a new monitor reference. The calling actor is the
// watcher: it takes its half ("I watch the target") and the target is sent WATCH. A reference no live
// actor has (an ended actor, an identity nothing has) is answered with a DOWN whose reason is :noproc,
// queued for the caller at once, and the caller keeps no half. Called from main (no mailbox) it answers
// a reference and keeps nothing. No memory for the half or the node ends the caller: (:explicit,
// :out_of_memory).
// a2:a3 = the target's identity, a4 = the caller's ACB, a5 = the reference, a6 = what the send answered.
    .align  4
    .global silica_rt_actor_monitor
    .type   silica_rt_actor_monitor, @function
silica_rt_actor_monitor:
    entry   a1, 32
    SCHED_LOCK a8, a9
    movi    a8, silica_rt_monitor_next
    l32i    a5, a8, 0
    addi    a5, a5, 1
    bnez    a5, 1f
    movi    a5, 1
1:  s32i    a5, a8, 0
    SCHED_UNLOCK a8, a9
    call8   silica_rt_current_actor
    mov     a4, a10
    beqz    a4, 8f                      // main: a reference, nothing kept
    call8   rt_w_install
    mov     a10, a4
    movi    a11, rt_mon_class_watching
    mov     a12, a2
    mov     a13, a3
    mov     a14, a5
    call8   rt_w_half_add
    bnez    a10, 2f
    call8   silica_rt_region_alloc_failed   // no memory: does not return in an actor
2:  mov     a10, a4
    movi    a11, rt_mon_h_watch
    mov     a12, a2
    mov     a13, a3
    mov     a14, a5
    movi    a15, 0
    call8   rt_w_send
    beqi    a10, 1, 8f
    mov     a6, a10
    mov     a10, a4                     // not sent: the half just made (the list's first) goes back
    l32i    a11, a4, ACB_HALVES
    movi    a12, ACB_HALVES
    add     a12, a12, a4
    call8   rt_w_drop
    bnei    a6, 2, 5f
    call8   silica_rt_region_alloc_failed   // no memory for the node
5:  l32i    a10, a4, ACB_ID             // no live target: DOWN with :noproc, now
    l32i    a11, a4, ACB_ID + 4
    mov     a12, a5
    mov     a13, a2
    mov     a14, a3
    movi    a15, 6
    call8   rt_mon_send_down
8:  mov     a2, a5
    movi    a3, 0
    retw
    .size   silica_rt_actor_monitor, . - silica_rt_actor_monitor

// demonitor(X0 = a monitor reference) -> X0 = 0 (the emitter answers :ok). The CALLER's half with this
// reference is dropped and its target is sent UNWATCH: once the target has handled it, it produces no
// DOWN for the reference. A reference that has fired, was demonitored already or was made by another
// actor matches no half of the caller's and nothing happens (§15.4.8.6). A DOWN already on the caller's
// mailbox stays there.
// a4 = the caller's ACB, a5 = the half, a6 = the word that points at it.
    .align  4
    .global silica_rt_actor_demonitor
    .type   silica_rt_actor_demonitor, @function
silica_rt_actor_demonitor:
    entry   a1, 32
    call8   silica_rt_current_actor
    mov     a4, a10
    beqz    a4, 9f
    mov     a10, a4
    movi    a11, rt_mon_class_watching
    mov     a12, a2
    call8   rt_w_find_ref
    beqz    a10, 9f
    mov     a5, a10
    mov     a6, a11
    mov     a10, a4
    mov     a11, a5
    call8   rt_mon_x_watching           // UNWATCH to its target
    bnei    a10, 2, 1f
    call8   silica_rt_region_alloc_failed   // no memory for the node (the half stays: the end sends it again)
1:  mov     a10, a4
    mov     a11, a5
    mov     a12, a6
    call8   rt_w_drop
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_actor_demonitor, . - silica_rt_actor_demonitor

// --- Links: link, unlink and the end of a linked actor.
//
// A link is two halves, "linked to P" in each of its two actors; links are symmetric and there is one
// per pair: a second link of the same pair, from either side, adds nothing (the caller finds its own
// half; the LINK routine adds only when the half is absent). When an actor ends, each actor it is
// linked to is sent EXIT with its reason, or UNLINK when it ended :normal (an actor a supervisor
// stopped with :terminate_child or :terminate_actor ended :normal). EXIT ends the receiver with the same
// reason at its next dispatch boundary, before the messages already queued for it (rt_lnk_h_exit); it
// then ends as any actor with that reason does: its supervisor has the notice, its monitors fire, its
// own links are followed. A supervisor (ACB_SB) and a registry actor are never ended by a link. Linking
// to an actor that has ended fails the caller with (:explicit, :noproc).
    .section .rodata.silica_rt_links, "a"
    .balign 4
rt_lnk_class:                           // "I am linked to the actor HALF_ID"
    .word   rt_lnk_x, 1                 // (the second word: counted against a watch limit)

    .section .text.silica_rt_links, "ax"
    .literal_position

// rt_lnk_notify(a2 = an ending actor's ACB, a3 = the address of the identity of an actor linked to
// it): EXIT with this actor's reason, at the head of that actor's mailbox; UNLINK, at its tail, when the
// reason is :normal.
    .align  4
    .type   rt_lnk_notify, @function
rt_lnk_notify:
    entry   a1, 32
    mov     a10, a2
    l32i    a12, a3, 0
    l32i    a13, a3, 4
    movi    a14, 0
    movi    a11, rt_lnk_h_unlink
    movi    a15, 0
    l8ui    a8, a2, ACB_REASON_TAG
    beqz    a8, 1f
    movi    a11, rt_lnk_h_exit
    movi    a15, 1
1:  call8   rt_w_send
    retw
    .size   rt_lnk_notify, . - rt_lnk_notify

// The end of a linked actor (a2 = its ACB, a3 = the half).
    .align  4
    .type   rt_lnk_x, @function
rt_lnk_x:
    entry   a1, 32
    mov     a10, a2
    addi    a11, a3, HALF_ID
    call8   rt_lnk_notify
    retw
    .size   rt_lnk_x, . - rt_lnk_x

// The links' runtime nodes (the routines' convention is above, at the monitors').

// LINK(A): the actor adds "linked to A" unless it has it. Ended: A is answered as a linked actor is.
    .align  4
    .type   rt_lnk_h_link, @function
rt_lnk_h_link:
    entry   a1, 32
    bnez    a4, 5f
    mov     a10, a2
    movi    a11, rt_lnk_class
    l32i    a12, a3, CTL_FROM
    l32i    a13, a3, CTL_FROM + 4
    movi    a14, 0
    call8   rt_w_find
    bnez    a10, 2f
    // at the actor's watch limit: no half; the other actor drops its own (UNLINK) and is told
    // (:link_refused, this actor, :limit_reached)
    mov     a10, a2
    call8   rt_w_at_limit
    beqz    a10, 3f
    mov     a10, a2
    movi    a11, rt_lnk_h_unlink
    l32i    a12, a3, CTL_FROM
    l32i    a13, a3, CTL_FROM + 4
    movi    a14, 0
    movi    a15, 0
    call8   rt_w_send
    mov     a10, a2
    addi    a11, a3, CTL_FROM
    call8   rt_lnk_send_refused
    j       2f
3:  mov     a10, a2
    movi    a11, rt_lnk_class
    l32i    a12, a3, CTL_FROM
    l32i    a13, a3, CTL_FROM + 4
    movi    a14, 0
    call8   rt_w_half_add
    beqz    a10, 4f
2:  mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
    retw
4:  mov     a10, a2
    mov     a11, a3
    call8   rt_w_fail_oom
    movi    a2, 0
    retw
5:  mov     a10, a2
    addi    a11, a3, CTL_FROM
    call8   rt_lnk_notify
    retw
    .size   rt_lnk_h_link, . - rt_lnk_h_link

// rt_lnk_send_refused(a2 = this actor's ACB, a3 = the address of the identity of the actor whose LINK it
// refused at its watch limit): the message (:link_refused, actor_ref, :limit_reached) goes onto that
// actor's mailbox as a DOWN does (one block the node owns, whatever the actor's calling convention:
// rt_lnk_h_refused); resolution and enqueue are one critical section. No live actor, or no memory for
// the block or the node: nothing is sent.
    .align  4
    .type   rt_lnk_send_refused, @function
rt_lnk_send_refused:
    entry   a1, 48
    movi    a10, DOWN_SIZE
    call8   silica_rt_alloc_or_null     // zeroed
    beqz    a10, 19f
    mov     a6, a10                     // a6 = the block
    movi    a8, silica_rt_link_refused_atom
    l32i    a8, a8, 0
    s32i    a8, a6, 0                   // :link_refused
    l32i    a8, a2, ACB_ID              // actor_ref: this actor
    s32i    a8, a6, 8
    l32i    a8, a2, ACB_ID + 4
    s32i    a8, a6, 12
    movi    a8, silica_rt_monitor_limit_reached_atom
    l32i    a8, a8, 0
    s32i    a8, a6, 16                  // :limit_reached
    l32i    a5, a3, 0                   // a5:a3 = the other actor's identity
    l32i    a3, a3, 4
    call8   rt_w_node
    mov     a7, a10                     // a7 = the node: a cast's (kind 0, no caller, no reply wanted)
    beqz    a7, 17f
    s32i    a6, a7, MSG_PAYLOAD
    s32i    a6, a7, MSG_BUF_BLOCK
    movi    a8, DOWN_SIZE
    s32i    a8, a7, MSG_BUF_BYTES
    movi    a8, 1
    s32i    a8, a7, MSG_PAYLOAD_OWNED
    movi    a8, rt_lnk_h_refused
    s32i    a8, a7, MSG_HANDLER
    SCHED_LOCK a8, a9
    mov     a10, a5
    mov     a11, a3
    call8   silica_rt_idt_find_locked
    mov     a4, a11                     // a4 = the other actor
    beqz    a4, 18f
    l8ui    a8, a4, ACB_ALIVE
    beqz    a8, 18f
    movi    a8, 0
    s32i    a8, a7, MSG_NEXT
    l32i    a8, a4, ACB_MB_TAIL
    beqz    a8, 14f
    s32i    a7, a8, MSG_NEXT
    s32i    a7, a4, ACB_MB_TAIL
    j       15f
14: s32i    a7, a4, ACB_MB_HEAD
    s32i    a7, a4, ACB_MB_TAIL
15: mov     a10, a4
    call8   silica_rt_make_ready
    SCHED_UNLOCK a8, a9
    retw
18: SCHED_UNLOCK a8, a9                 // the actor has ended: the node and the block go back
    mov     a10, a7
    call8   silica_rt_free_node
17: mov     a10, a6
    call8   silica_rt_free
19: retw
    .size   rt_lnk_send_refused, . - rt_lnk_send_refused

// The refusal reaching the head of its mailbox (the node stays there): an ordinary message from here on
// (a2 = 1: the mailbox is served as usual, so the behaviour gets it in every case). Ended: nothing.
    .align  4
    .type   rt_lnk_h_refused, @function
rt_lnk_h_refused:
    entry   a1, 32
    bnez    a4, 9f
    movi    a8, 0
    s32i    a8, a3, MSG_HANDLER
9:  movi    a2, 1
    retw
    .size   rt_lnk_h_refused, . - rt_lnk_h_refused

// UNLINK(A): the actor drops "linked to A" if it has it. Ended: nothing.
    .align  4
    .type   rt_lnk_h_unlink, @function
rt_lnk_h_unlink:
    entry   a1, 32
    bnez    a4, 9f
    mov     a10, a2
    movi    a11, rt_lnk_class
    addi    a12, a3, CTL_FROM
    call8   rt_w_drop_from
    mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
9:  retw
    .size   rt_lnk_h_unlink, . - rt_lnk_h_unlink

// rt_lnk_pending(a2 = acb, a3 = an EXIT node taken off its mailbox) -> a2 = 1 when a LINK from the same
// actor is still queued, else 0. EXIT is put ahead of everything queued, so it overtakes the LINK of an
// actor that linked and then ended before this actor reached its boundary: that LINK is the link the
// EXIT is about. It is taken out of the mailbox, under the scheduler lock, and given back.
// a4:a5 = the sender, a6 = the LINK routine, a7 = the node before the one looked at (0: none).
    .align  4
    .type   rt_lnk_pending, @function
rt_lnk_pending:
    entry   a1, 32
    l32i    a4, a3, CTL_FROM
    l32i    a5, a3, CTL_FROM + 4
    movi    a6, rt_lnk_h_link
    movi    a7, 0
    SCHED_LOCK a8, a9
    l32i    a3, a2, ACB_MB_HEAD
1:  beqz    a3, 8f
    l32i    a8, a3, MSG_HANDLER
    bne     a8, a6, 2f
    l32i    a8, a3, CTL_FROM
    bne     a8, a4, 2f
    l32i    a8, a3, CTL_FROM + 4
    beq     a8, a5, 3f
2:  mov     a7, a3
    l32i    a3, a3, MSG_NEXT
    j       1b
3:  l32i    a8, a3, MSG_NEXT
    beqz    a7, 4f
    s32i    a8, a7, MSG_NEXT
    j       5f
4:  s32i    a8, a2, ACB_MB_HEAD
5:  bnez    a8, 6f
    s32i    a7, a2, ACB_MB_TAIL
6:  SCHED_UNLOCK a8, a9
    mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 1
    retw
8:  SCHED_UNLOCK a8, a9
    movi    a2, 0
    retw
    .size   rt_lnk_pending, . - rt_lnk_pending

// EXIT(A, why): the actor drops "linked to A" (or the LINK from A it has not handled yet,
// rt_lnk_pending). When it had one of the two, the reason is not :normal and it is neither a supervisor
// nor a registry, it is ended with the same reason: under the scheduler lock its reason is set and its
// alive flag cleared (an actor another core ended meanwhile keeps its own reason), and its scheduler,
// which called this routine, finds it at a boundary with alive clear and runs its exit path
// (silica_rt_actor_boundary). Neither (unlinked meanwhile): nothing. Ended: nothing.
    .align  4
    .type   rt_lnk_h_exit, @function
rt_lnk_h_exit:
    entry   a1, 32
    bnez    a4, 9f
    mov     a10, a2
    movi    a11, rt_lnk_class
    addi    a12, a3, CTL_FROM
    call8   rt_w_drop_from
    bnez    a10, 3f
    mov     a10, a2
    mov     a11, a3
    call8   rt_lnk_pending
    beqz    a10, 2f
3:  l32i    a5, a3, CTL_REASON
    extui   a6, a5, 0, 8
    beqz    a6, 2f                      // :normal ends nobody
    l32i    a8, a2, ACB_SB
    bnez    a8, 2f                      // a supervisor is never ended by a link
    mov     a10, a2
    call8   silica_rt_is_registry_acb
    bnez    a10, 2f
    SCHED_LOCK a8, a9
    l8ui    a8, a2, ACB_ALIVE
    beqz    a8, 1f
    s8i     a6, a2, ACB_REASON_TAG      // the same reason
    extui   a8, a5, 16, 16
    s16i    a8, a2, ACB_REASON_ATOM
    movi    a8, 0
    s8i     a8, a2, ACB_ALIVE
1:  SCHED_UNLOCK a8, a9
2:  mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
9:  retw
    .size   rt_lnk_h_exit, . - rt_lnk_h_exit

// link(X0 = the target's reference) -> X0 = 0 (the emitter answers :ok). Called from main, or naming
// the caller itself, it does nothing. A pair already linked (the caller has its half) is left as it
// is. Else the caller takes its half and the target is sent LINK; a target that has ended (or an
// identity nothing has) fails the caller with (:explicit, :noproc), its half dropped first. No memory
// for the half or the node ends the caller: (:explicit, :out_of_memory).
// a2:a3 = the target's identity, a4 = the caller's ACB, a6 = what the send answered.
    .align  4
    .global silica_rt_actor_link
    .type   silica_rt_actor_link, @function
silica_rt_actor_link:
    entry   a1, 32
    call8   silica_rt_current_actor
    mov     a4, a10
    beqz    a4, 9f
    l32i    a5, a4, ACB_ID
    bne     a5, a2, 1f
    l32i    a5, a4, ACB_ID + 4
    beq     a5, a3, 9f
1:  call8   rt_w_install
    mov     a10, a4
    movi    a11, rt_lnk_class
    mov     a12, a2
    mov     a13, a3
    movi    a14, 0
    call8   rt_w_find
    bnez    a10, 9f                     // linked already
    mov     a10, a4
    movi    a11, rt_lnk_class
    mov     a12, a2
    mov     a13, a3
    movi    a14, 0
    call8   rt_w_half_add
    bnez    a10, 2f
    call8   silica_rt_region_alloc_failed   // no memory: does not return in an actor
2:  mov     a10, a4
    movi    a11, rt_lnk_h_link
    mov     a12, a2
    mov     a13, a3
    movi    a14, 0
    movi    a15, 0
    call8   rt_w_send
    beqi    a10, 1, 9f
    mov     a6, a10
    mov     a10, a4                     // not sent: the half just made (the list's first) goes back
    l32i    a11, a4, ACB_HALVES
    movi    a12, ACB_HALVES
    add     a12, a12, a4
    call8   rt_w_drop
    bnei    a6, 2, 3f
    call8   silica_rt_region_alloc_failed   // no memory for the node
3:  movi    a10, ATOM_NOPROC
    call8   silica_rt_actor_trap_explicit   // never returns
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_actor_link, . - silica_rt_actor_link

// unlink(X0 = an actor's reference) -> X0 = 0 (the emitter answers :ok). The caller's half of its link
// with that actor is dropped, then the actor is sent UNLINK (it drops its own half when it handles it;
// until then an EXIT it sends finds no half here and ends nobody). No link is no error.
    .align  4
    .global silica_rt_actor_unlink
    .type   silica_rt_actor_unlink, @function
silica_rt_actor_unlink:
    entry   a1, 32
    call8   silica_rt_current_actor
    mov     a4, a10
    beqz    a4, 9f
    mov     a10, a4
    movi    a11, rt_lnk_class
    mov     a12, a2
    mov     a13, a3
    movi    a14, 0
    call8   rt_w_find
    beqz    a10, 9f
    mov     a12, a11
    mov     a11, a10
    mov     a10, a4
    call8   rt_w_drop
    mov     a10, a4
    movi    a11, rt_lnk_h_unlink
    mov     a12, a2
    mov     a13, a3
    movi    a14, 0
    movi    a15, 0
    call8   rt_w_send
9:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_actor_unlink, . - silica_rt_actor_unlink

// --- The watch limit (spec §15.4.8.7), in sections of its own: an image whose program never calls
// set_actor_watch_limit carries none of it (rt_w_at_limit, above, finds no limit half).
// The limit is a half of the actor's own list like the others: its kind's end routine does nothing, the
// second word of its descriptor is 2, and HALF_ID holds the limit.
    .section .rodata.silica_rt_watch_limit, "a"
    .balign 4
rt_wl_class:
    .word   rt_wl_x, 2

    .section .text.silica_rt_watch_limit, "ax"
    .literal_position

// The end of an actor that has a limit (a2 = its ACB, a3 = the half): nothing to tell anyone.
    .align  4
    .type   rt_wl_x, @function
rt_wl_x:
    entry   a1, 32
    retw
    .size   rt_wl_x, . - rt_wl_x

// SET_LIMIT(limit in CTL_REF): the actor stores the limit in its limit half, adding the half the first
// time; a negative limit removes the half. The routines' convention is at the monitors'. Ended: nothing.
    .align  4
    .type   rt_wl_h_set, @function
rt_wl_h_set:
    entry   a1, 32
    bnez    a4, 9f
    l32i    a6, a3, CTL_REF
    mov     a10, a2
    movi    a11, rt_wl_class
    movi    a12, 0
    call8   rt_w_find_ref
    bltz    a6, 3f
    beqz    a10, 2f
    s32i    a6, a10, HALF_ID
    j       8f
2:  mov     a10, a2
    movi    a11, rt_wl_class
    mov     a12, a6
    movi    a13, 0
    movi    a14, 0
    call8   rt_w_half_add
    bnez    a10, 8f
    mov     a10, a2
    mov     a11, a3
    call8   rt_w_fail_oom
    movi    a2, 0
    retw
3:  beqz    a10, 8f
    mov     a12, a11
    mov     a11, a10
    mov     a10, a2
    call8   rt_w_drop
8:  mov     a10, a3
    call8   silica_rt_free_node
    movi    a2, 0
9:  retw
    .size   rt_wl_h_set, . - rt_wl_h_set

// set_actor_watch_limit(X0 = the target's reference, X1 = the limit) -> X0 = 0 (:ok): SET_LIMIT to the
// target; an actor that has ended gets nothing. The limit travels in one word: a negative limit as -1,
// one above 2^31 - 1 as 2^31 - 1. Who may ask, decided here before anything is sent (as add_child
// decides): the target itself; the actor the target's ACB_SUP names; main, only for a target whose
// ACB_SUP is 0. Anyone else fails with :language_error at the call (main: the message, status 1) and
// the target is sent nothing. The target is resolved and compared in one step under the scheduler lock
// (the other core may end it, or clear its ACB_SUP at its supervisor's end). a7 = the calling actor (0
// in main), a5 = the verdict: 0 nothing to send, 1 send, 2 refused.
    .align  4
    .global silica_rt_set_actor_watch_limit
    .type   silica_rt_set_actor_watch_limit, @function
silica_rt_set_actor_watch_limit:
    entry   a1, 32
    mov     a6, a4
    bltz    a5, 1f
    bnez    a5, 2f
    bgez    a4, 3f
2:  movi    a6, 0x7fffffff
    j       3f
1:  movi    a6, -1
3:  call8   silica_rt_current_actor
    mov     a7, a10
    SCHED_LOCK a8, a9
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_idt_find_locked   // a11 = the target's ACB, or 0
    movi    a5, 0
    beqz    a11, 5f
    l8ui    a8, a11, ACB_ALIVE
    beqz    a8, 5f
    movi    a5, 1
    beq     a11, a7, 5f
    l32i    a4, a11, ACB_SUP
    beq     a4, a7, 5f                  // its supervisor asks; or main asks and it has none (0 == 0)
    movi    a5, 2
5:  SCHED_UNLOCK a8, a9
    beqz    a5, 9f
    bnei    a5, 1, 7f
    call8   silica_rt_current
    movi    a11, rt_wl_h_set
    mov     a12, a2
    mov     a13, a3
    mov     a14, a6
    movi    a15, 0
    call8   rt_w_send
9:  movi    a2, 0
    movi    a3, 0
    retw
7:  call8   silica_rt_language_error_current   // never returns
    j       7b
    .size   silica_rt_set_actor_watch_limit, . - silica_rt_set_actor_watch_limit

    .section .text.silica_rt_actors, "ax"
    .literal_position

// silica_rt_actor_add_child(X0 supervisor, X1 child) -> 0: the explicit parent/child relation. Who
// may ask: the parent itself, or main. What may be added: an actor with no supervisor yet (or this
// parent already), never the parent itself and never a registry; anything else fails the caller with
// :language_error. A supervised child is never moved to another parent (its supervisor's row would
// keep naming it and its exit would go elsewhere). An ended actor on either side is :ok, nothing
// changed. When the parent ends, the child's pointer to it is cleared (the exit path, label 72).
    .align  4
    .global silica_rt_actor_add_child
    .type   silica_rt_actor_add_child, @function
silica_rt_actor_add_child:
    entry   a1, 32
    mov     a10, a4                     // X0 / X1 = references (§15.1.4)
    mov     a11, a5
    call8   silica_rt_ref_acb
    mov     a4, a10
    mov     a10, a2
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    beqz    a2, 9f
    beqz    a4, 9f
    beq     a2, a4, 8f
    mov     a10, a4
    call8   silica_rt_is_registry_acb
    bnez    a10, 8f
    call8   silica_rt_current_actor
    beqz    a10, 1f
    bne     a10, a2, 8f
1:  SCHED_LOCK a8, a9                   // the test and the store are one step for both cores
    l32i    a5, a4, ACB_SUP
    beq     a5, a2, 2f
    bnez    a5, 7f
    s32i    a2, a4, ACB_SUP             // the parent's supervision block comes with the first
2:  SCHED_UNLOCK a8, a9                 // exit notice it receives (silica_rt_enqueue_ingress)
9:  movi    a2, 0
    movi    a3, 0
    retw
7:  SCHED_UNLOCK a8, a9
8:  call8   silica_rt_language_error_current   // never returns
    j       8b
    .size   silica_rt_actor_add_child, . - silica_rt_actor_add_child

// ---------------------------------------------------------------------------------------------
// Exit notification (spec §15.4.10) and its behaviour-only accessors

// silica_rt_actor_deliver_exit(X0 dying actor) -> 0 delivered to its supervisor's ingress, or
// dropped because that supervisor is dead (spec §15.4.10.4: silently; the unwind report still
// reaches the FailureReporter); 1 no supervisor: a root actor, the caller prints the root-exit note.
// (Until 2026-10-12 a dead supervisor gave 1 as well, so a child that outlived its supervisor
// printed the note a second time; supervisors_board_defects_addition/child_outlives_supervisor_board.)
    .align  4
    .global silica_rt_actor_deliver_exit
    .type   silica_rt_actor_deliver_exit, @function
silica_rt_actor_deliver_exit:
    entry   a1, 32
    l32i    a6, a2, ACB_SUP
    beqz    a6, 19f                     // (SCHED_LOCK below defines a local 9: of its own)
    movi    a10, 48
    call8   silica_rt_alloc
    mov     a7, a10
    s32i    a2, a7, 0
    l8ui    a8, a2, ACB_REASON_TAG
    s32i    a8, a7, 8
    l16ui    a8, a2, ACB_REASON_ATOM
    s32i    a8, a7, 16
    l16ui    a8, a2, ACB_AGENT
    s32i    a8, a7, 24
    // an actor that ended inside its start trampoline: the notice holds its ACB until a supervisor
    // has handled it (word 32; silica_rt_exit_payload_free), since the row is matched by it
    movi    a8, 0
    s32i    a8, a7, 32
    // the ended child's identity, for the exit report (spec §15.4.10.5): the row holds a new one
    // once the child is restarted, and the ACB may be recycled by then
    l32i    a8, a2, ACB_ID
    s32i    a8, a7, 40
    l32i    a8, a2, ACB_ID + 4
    s32i    a8, a7, 44
    l32i    a4, a2, ACB_SB
    beqz    a4, 1f
    SCHED_LOCK a8, a9
    l32i    a3, a4, SB_TRAMP_RAN
    bbci    a3, TR_INIT_DEAD_BIT, 2f
    movi    a5, TR_NOTICE
    or      a3, a3, a5
    s32i    a3, a4, SB_TRAMP_RAN
    movi    a5, 1
    s32i    a5, a7, 32
2:  SCHED_UNLOCK a8, a9
1:  call8   silica_rt_alloc_node
    mov     a5, a10                     // a5 = the node
    movi    a8, 2
    s32i    a8, a5, MSG_KIND
    s32i    a7, a5, MSG_PAYLOAD
    mov     a11, a5
    mov     a10, a6
    call8   silica_rt_enqueue_ingress
    beqz    a10, 8f
    mov     a10, a7                     // a dead supervisor: the notice goes back (payload, node)
    call8   silica_rt_exit_payload_free
    mov     a10, a5
    call8   silica_rt_free_node
8:  movi    a2, 0
    movi    a3, 0
    retw
19: movi    a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_actor_deliver_exit, . - silica_rt_actor_deliver_exit

// silica_rt_actor_supervision_ingress_enqueue(X0 actor, X1 inline int64) -> :ok (trial hook: the
// payload is not a structured notice, so the target's behaviour runs on it)
    .align  4
    .global silica_rt_actor_supervision_ingress_enqueue
    .type   silica_rt_actor_supervision_ingress_enqueue, @function
silica_rt_actor_supervision_ingress_enqueue:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): its ACB, or 0
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    movi    a3, 0
    beqz    a2, 9f
    call8   silica_rt_alloc_node_or_null
    bnez    a10, 77f
    call8   silica_rt_alloc_failed      // no memory for the node: the caller ends
77: movi    a8, 2
    s32i    a8, a10, MSG_KIND
    movi    a8, 1
    s32i    a8, a10, MSG_INGRESS_KIND
    s32i    a4, a10, MSG_PAYLOAD
    s32i    a5, a10, MSG_PAYLOAD + 4
    mov     a6, a10
    mov     a11, a10
    mov     a10, a2
    call8   silica_rt_enqueue_ingress
    beqz    a10, 9f
    mov     a10, a6                     // not queued (a dead target or a full ingress): the node goes back
    call8   silica_rt_free_node
9:  movi    a2, ATOM_OK
    movi    a3, 0
    retw
    .size   silica_rt_actor_supervision_ingress_enqueue, . - silica_rt_actor_supervision_ingress_enqueue

// silica_rt_actor_supervision_wait_and_drain_one() -> X0 failure payload: blocks the running actor
// until an exit notice is in its ingress, runs the restart logic, returns the payload.
    .align  4
    .global silica_rt_actor_supervision_wait_and_drain_one
    .type   silica_rt_actor_supervision_wait_and_drain_one, @function
silica_rt_actor_supervision_wait_and_drain_one:
    entry   a1, 32
    call8   silica_rt_current_actor
    mov     a2, a10
    beqz    a2, 29f
1:  SCHED_LOCK a8, a9
    l32i    a7, a2, ACB_SB              // a7 = the supervision block (the enqueue makes it)
    beqz    a7, 11f
    l32i    a4, a7, SB_IN_HEAD
    bnez    a4, 2f
11: movi    a4, ST_WAIT_INGRESS
    s8i     a4, a2, ACB_STATUS
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
    j       1b
2:  l32i    a5, a4, MSG_NEXT
    s32i    a5, a7, SB_IN_HEAD
    bnez    a5, 3f
    s32i    a5, a7, SB_IN_TAIL
3:  l32i    a5, a7, SB_IN_DEPTH
    addi    a5, a5, -1
    s32i    a5, a7, SB_IN_DEPTH
    SCHED_UNLOCK a8, a9
    l32i    a6, a4, MSG_PAYLOAD          // a6 = payload
    l32i    a5, a4, MSG_INGRESS_KIND
    bnez    a5, 4f
    beqz    a6, 4f
    l32i    a10, a6, 0
    beqz    a10, 4f
    mov     a11, a2
    l32i    a12, a6, 8
    call8   silica_rt_supervisor_maybe_restart
    mov     a12, a10                    // the row the notice was matched to (0: none)
    mov     a13, a11                    // 1 when its child was restarted
    mov     a10, a2
    mov     a11, a6
    call8   silica_rt_sup_exit_report   // to the sink, if one is named (spec §15.4.10.5)
    l32i    a5, a6, 32                  // the program gets the payload; its hold on the actor ends
    beqz    a5, 4f
    movi    a5, 0
    s32i    a5, a6, 32
    l32i    a10, a6, 0
    movi    a11, TR_NOTICE
    call8   silica_rt_tramp_release
4:  mov     a10, a4
    call8   silica_rt_free_node
    mov     a2, a6
    movi    a3, 0
    retw
29:  movi    a3, 0
    retw
    .size   silica_rt_actor_supervision_wait_and_drain_one, . - silica_rt_actor_supervision_wait_and_drain_one

    .align  4
    .global silica_rt_actor_failure_reason_tag
    .type   silica_rt_actor_failure_reason_tag, @function
silica_rt_actor_failure_reason_tag:
    entry   a1, 32
    beqz    a2, 1f
    l32i    a2, a2, 8
1:  movi    a3, 0
    retw
    .size   silica_rt_actor_failure_reason_tag, . - silica_rt_actor_failure_reason_tag

// reason tag -> failure_reason atom: 0 :normal, 2 :language_error, 3 :memory_fault, 4 :explicit,
// else :unknown (the reference maps 5 to :foreign_fault, which the fixed atom prefix lacks).
    .align  4
    .global silica_rt_actor_failure_reason_atom
    .type   silica_rt_actor_failure_reason_atom, @function
silica_rt_actor_failure_reason_atom:
    entry   a1, 32
    movi    a3, 0
    beqz    a2, 7f
    l32i    a4, a2, 8
    movi    a2, ATOM_NORMAL
    beqz    a4, 9f
    movi    a2, ATOM_LANGUAGE_ERROR
    movi    a5, 2
    beq     a4, a5, 9f
    movi    a2, ATOM_MEMORY_FAULT
    movi    a5, 3
    beq     a4, a5, 9f
    movi    a2, ATOM_EXPLICIT
    movi    a5, 4
    beq     a4, a5, 9f
7:  movi    a2, ATOM_UNKNOWN
9:  retw
    .size   silica_rt_actor_failure_reason_atom, . - silica_rt_actor_failure_reason_atom

    .align  4
    .global silica_rt_actor_failure_agent_type
    .type   silica_rt_actor_failure_agent_type, @function
silica_rt_actor_failure_agent_type:
    entry   a1, 32
    beqz    a2, 1f
    l32i    a2, a2, 24
1:  movi    a3, 0
    retw
    .size   silica_rt_actor_failure_agent_type, . - silica_rt_actor_failure_agent_type

    .align  4
    .global silica_rt_actor_failure_release
    .type   silica_rt_actor_failure_release, @function
silica_rt_actor_failure_release:
    entry   a1, 32
    mov     a10, a2
    call8   silica_rt_free
    movi    a2, ATOM_OK
    movi    a3, 0
    retw
    .size   silica_rt_actor_failure_release, . - silica_rt_actor_failure_release

// ---------------------------------------------------------------------------------------------
// The failure report (the reference's deliver_unwind_report). Delivered to the registered root
// FailureReporter as a Silica string when one is alive, else printed on the console:
//   \n=== Silica Actor Failure ===\nactor_id:        N\nagent_type_atom: N\nreason_tag:      N
//   \nsupervisor_acb:  0x..\ncall_stack:\n  #0  <behaviour symbol>\n  #1  _actor_thread_main
//   \n=== End Silica Actor Failure ===\n
// The behaviour's symbol comes from the function-name records the emitter writes
// (.rodata.silica_fnames: {address, name} pairs between _silica_fnames_start and _end).

    .align  4
    .global silica_rt_failure_reporter_register
    .type   silica_rt_failure_reporter_register, @function
silica_rt_failure_reporter_register:
    entry   a1, 32
    movi    a4, silica_rt_root_failure_reporter
    l32i    a5, a4, 0
    bnez    a5, 1f
    // X0 = the reporter's reference: the identity is kept, the word below only says one is
    // registered (delivery resolves the identity, §15.1.4)
    movi    a5, silica_rt_root_failure_reporter_id
    s32i    a2, a5, 0
    s32i    a3, a5, 4
    movi    a5, 1
    s32i    a5, a4, 0
1:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_failure_reporter_register, . - silica_rt_failure_reporter_register

    .align  4
    .global silica_rt_failure_reporter_set_dump_limit
    .type   silica_rt_failure_reporter_set_dump_limit, @function
silica_rt_failure_reporter_set_dump_limit:
    entry   a1, 32
    movi    a4, silica_rt_region_dump_limit
    s32i    a2, a4, 0
    s32i    a3, a4, 4
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_failure_reporter_set_dump_limit, . - silica_rt_failure_reporter_set_dump_limit

// silica_rt_behaviour_name(fn address) -> C string, or the "<unknown behavior>" text.
// A record is {.word address, .word name} followed by the name's bytes, the next record 4-aligned
// after the NUL (emitter_core writes them in that order).
    .align  4
silica_rt_behaviour_name:
    entry   a1, 32
    movi    a3, _silica_fnames_start
    movi    a4, _silica_fnames_end
1:  bgeu    a3, a4, 9f
    l32i    a5, a3, 0
    beq     a5, a2, 2f
    l32i    a5, a3, 4                   // the name: skip to its NUL, then align
11: l8ui    a6, a5, 0
    addi    a5, a5, 1
    bnez    a6, 11b
    addi    a5, a5, 3
    movi    a6, -4
    and     a3, a5, a6
    j       1b
2:  l32i    a2, a3, 4
    movi    a3, 0
    retw
9:  movi    a2, silica_rt_banner_unknown
    movi    a3, 0
    retw
    .size   silica_rt_behaviour_name, . - silica_rt_behaviour_name

// The report is composed into a buffer (silica_rt_report_buf, 768 B) by the emit helpers below,
// then printed or cast. puts stops at 740 so the numeric helpers after it always have room.
    .section .bss.silica_rt_report, "aw", @nobits
    .balign 8
silica_rt_report_buf:
    .space  768
silica_rt_report_len:
    .space  4
    .section .text.silica_rt_actors, "ax"
    .literal_position

// append a C string
    .align  4
silica_rt_report_puts:
    entry   a1, 32
    movi    a3, silica_rt_report_len
    l32i    a4, a3, 0
    movi    a5, silica_rt_report_buf
    add     a5, a5, a4
    movi    a7, 740
1:  l8ui    a6, a2, 0
    beqz    a6, 2f
    bgeu    a4, a7, 2f
    s8i     a6, a5, 0
    addi    a5, a5, 1
    addi    a2, a2, 1
    addi    a4, a4, 1
    j       1b
2:  s32i    a4, a3, 0
    retw
    .size   silica_rt_report_puts, . - silica_rt_report_puts

// append "0x" + 8 hex digits
    .align  4
silica_rt_report_hex:
    entry   a1, 32
    mov     a6, a2
    movi    a3, silica_rt_report_len
    l32i    a4, a3, 0
    movi    a5, silica_rt_report_buf
    add     a5, a5, a4
    movi    a7, 48
    s8i     a7, a5, 0
    movi    a7, 120
    s8i     a7, a5, 1
    addi    a5, a5, 2
    movi    a7, 28
1:  ssr     a7
    srl     a8, a6
    extui   a8, a8, 0, 4
    movi    a9, 10
    bltu    a8, a9, 2f
    addi    a8, a8, 39
2:  addi    a8, a8, 48
    s8i     a8, a5, 0
    addi    a5, a5, 1
    addi    a7, a7, -4
    bgez    a7, 1b
    addi    a4, a4, 10
    s32i    a4, a3, 0
    retw
    .size   silica_rt_report_hex, . - silica_rt_report_hex

// append an unsigned 64-bit decimal: a2 = low word, a3 = high word. Each step divides by 10 in
// 16-bit pieces (high word, then the two halves of the low word), so only 32-bit QUOU/REMU are needed.
    .align  4
silica_rt_report_udec64:
    entry   a1, 64
    addi    a6, a1, 40                  // digits backwards into [a1 + 16, a1 + 40)
    mov     a7, a6
    movi    a8, 10
1:  remu    a9, a3, a8
    quou    a3, a3, a8
    extui   a10, a2, 16, 16
    slli    a9, a9, 16
    or      a10, a10, a9
    remu    a9, a10, a8
    quou    a10, a10, a8
    extui   a11, a2, 0, 16
    slli    a9, a9, 16
    or      a11, a11, a9
    remu    a9, a11, a8
    quou    a11, a11, a8
    slli    a10, a10, 16
    or      a2, a10, a11
    addi    a9, a9, 48
    addi    a7, a7, -1
    s8i     a9, a7, 0
    or      a12, a2, a3
    bnez    a12, 1b
    movi    a3, silica_rt_report_len
    l32i    a4, a3, 0
    movi    a5, silica_rt_report_buf
    add     a5, a5, a4
2:  bgeu    a7, a6, 3f
    l8ui    a9, a7, 0
    s8i     a9, a5, 0
    addi    a5, a5, 1
    addi    a7, a7, 1
    addi    a4, a4, 1
    j       2b
3:  s32i    a4, a3, 0
    retw
    .size   silica_rt_report_udec64, . - silica_rt_report_udec64

// append a signed decimal (32-bit)
    .align  4
silica_rt_report_dec:
    entry   a1, 48
    movi    a3, silica_rt_report_len
    l32i    a4, a3, 0
    movi    a5, silica_rt_report_buf
    add     a5, a5, a4
    bgez    a2, 1f
    movi    a6, 45
    s8i     a6, a5, 0
    addi    a5, a5, 1
    addi    a4, a4, 1
    neg     a2, a2
1:  addi    a6, a1, 12                  // digits backwards into [a1, a1+12)
    mov     a7, a6
    movi    a8, 10
2:  remu    a9, a2, a8
    quou    a2, a2, a8
    addi    a9, a9, 48
    addi    a7, a7, -1
    s8i     a9, a7, 0
    bnez    a2, 2b
3:  bgeu    a7, a6, 4f
    l8ui    a9, a7, 0
    s8i     a9, a5, 0
    addi    a5, a5, 1
    addi    a7, a7, 1
    addi    a4, a4, 1
    j       3b
4:  s32i    a4, a3, 0
    retw
    .size   silica_rt_report_dec, . - silica_rt_report_dec

// append the device-actor fault lines (after reason_tag) when this actor is a device actor and a
// CPU exception was captured: exccause N (Name), epc 0x.., excvaddr 0x..
    .align  4
silica_rt_report_device_fault:
    entry   a1, 32
    l8ui    a4, a2, ACB_DEVICE
    beqz    a4, 9f
    l8ui    a5, a2, ACB_FAULT_CAUSE
    beqz    a5, 9f
    addi    a5, a5, -1
    movi    a10, silica_rt_banner_exc
    call8   silica_rt_report_puts
    mov     a10, a5
    call8   silica_rt_report_dec
    movi    a4, silica_rt_exc_names
1:  l32i    a6, a4, 0
    bltz    a6, 3f
    beq     a6, a5, 2f
    addi    a4, a4, 8
    j       1b
2:  movi    a10, silica_rt_banner_lp
    call8   silica_rt_report_puts
    l32i    a10, a4, 4
    call8   silica_rt_report_puts
    movi    a10, silica_rt_banner_rp
    call8   silica_rt_report_puts
3:  movi    a10, silica_rt_banner_epc
    call8   silica_rt_report_puts
    l32i    a10, a2, ACB_FAULT_EPC
    call8   silica_rt_report_hex
    movi    a10, silica_rt_banner_vaddr
    call8   silica_rt_report_puts
    l32i    a10, a2, ACB_FAULT_VADDR
    call8   silica_rt_report_hex
9:  retw
    .size   silica_rt_report_device_fault, . - silica_rt_report_device_fault

// append the reason line's text (spec §15.4.13, §15.4.6.4): the failure_reason variant of §15.4.11.2
// that the exit reason tag names, spelled as a program spells it (:normal, :language_error,
// :memory_fault, (:explicit, :atom) with the atom's name from the image's silica_rt_atom_names,
// :foreign_fault), or :unknown for a tag the runtime does not give. A language error whose cause the
// failing site recorded in ACB_REASON_ATOM (1 a division by zero, 2 a case with no matching arm) adds
// an em dash and the detail after the variant; one that recorded nothing prints the variant alone:
// nothing is invented. a2 = the dying actor's ACB.
    .align  4
silica_rt_report_reason:
    entry   a1, 32
    l8ui    a4, a2, ACB_REASON_TAG
    l16ui   a5, a2, ACB_REASON_ATOM
    beqz    a4, 10f
    beqi    a4, 2, 20f
    beqi    a4, 3, 30f
    beqi    a4, 4, 40f
    beqi    a4, 5, 50f
9:  movi    a10, silica_rt_rline_unknown
    call8   silica_rt_report_puts
    retw
10: movi    a10, silica_rt_rline_normal
    call8   silica_rt_report_puts
    retw
20: movi    a10, silica_rt_rline_language_error
    call8   silica_rt_report_puts
    beqi    a5, 1, 21f
    beqi    a5, 2, 22f
    retw
21: movi    a6, silica_rt_rline_detail_div_zero
    j       23f
22: movi    a6, silica_rt_rline_detail_case
23: movi    a10, silica_rt_rline_detail_sep
    call8   silica_rt_report_puts
    mov     a10, a6
    call8   silica_rt_report_puts
    retw
30: movi    a10, silica_rt_rline_memory_fault
    call8   silica_rt_report_puts
    retw
40: movi    a6, silica_rt_atom_name_count    // an index the table does not hold prints :unknown
    l32i    a6, a6, 0
    bgeu    a5, a6, 9b
    movi    a6, silica_rt_atom_names
    addx4   a6, a5, a6
    l32i    a6, a6, 0
    movi    a10, silica_rt_rline_explicit_open
    call8   silica_rt_report_puts
    mov     a10, a6
    call8   silica_rt_report_puts
    movi    a10, silica_rt_banner_rp
    call8   silica_rt_report_puts
    retw
50: movi    a10, silica_rt_rline_foreign_fault
    call8   silica_rt_report_puts
    retw
    .size   silica_rt_report_reason, . - silica_rt_report_reason

// The FailureReporter's report is a string in a heap block that is the report message's mailbox
// buffer (MSG_PAYLOAD_OWNED 2, silica_rt_cast_report_try): the reporter's dispatch frees it once
// handle_report has returned, as it frees any message copy's buffer (a state that packs the report
// was given its own copy by the dispatch end; a report sent on was copied by the message copier).
// The owner record below says which report handle_report is running on, for the exit drain.
// silica_rt_report_begin(X0 report): handle_report is about to run on it.
    .align  4
    .global silica_rt_report_begin
    .type   silica_rt_report_begin, @function
silica_rt_report_begin:
    entry   a1, 32
    movi    a3, silica_rt_report_owner
    s32i    a2, a3, 0
    movi    a4, 0
    s32i    a4, a3, 4
    mov     a10, a2                     // then off the pending list (in that order: the exit
    call8   silica_rt_report_list_take  // drain never sees it in neither place)
    retw
    .size   silica_rt_report_begin, . - silica_rt_report_begin

// silica_rt_report_list_add(X0 report) -> X0 1 listed, 0 no memory.
    .align  4
    .global silica_rt_report_list_add
    .type   silica_rt_report_list_add, @function
silica_rt_report_list_add:
    entry   a1, 32
    movi    a10, 8
    call8   silica_rt_alloc_or_null
    beqz    a10, 3f
    movi    a4, 0
    s32i    a4, a10, 0
    s32i    a2, a10, 4
    SCHED_LOCK a8, a9
    movi    a5, silica_rt_report_list
1:  l32i    a6, a5, 0
    beqz    a6, 2f
    mov     a5, a6
    j       1b
2:  s32i    a10, a5, 0
    SCHED_UNLOCK a8, a9
    movi    a2, 1
    movi    a3, 0
    retw
3:  movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_report_list_add, . - silica_rt_report_list_add

// silica_rt_report_list_take(X0 report) -> X0 1 when it was listed (it is not any more), 0 when it
// was not (the exit drain printed it).
    .align  4
    .global silica_rt_report_list_take
    .type   silica_rt_report_list_take, @function
silica_rt_report_list_take:
    entry   a1, 32
    movi    a7, 0
    SCHED_LOCK a8, a9
    movi    a5, silica_rt_report_list
1:  l32i    a6, a5, 0
    beqz    a6, 3f
    l32i    a4, a6, 4
    beq     a4, a2, 2f
    mov     a5, a6
    j       1b
2:  l32i    a4, a6, 0
    s32i    a4, a5, 0
    mov     a7, a6
3:  SCHED_UNLOCK a8, a9
    movi    a2, 0
    beqz    a7, 4f
    mov     a10, a7
    call8   silica_rt_free
    movi    a2, 1
4:  movi    a3, 0
    retw
    .size   silica_rt_report_list_take, . - silica_rt_report_list_take

// silica_rt_report_write_block(X0 report block): a report queued for a FailureReporter that ended
// before handling it goes to the console once, as the exit drain writes one (the block is a Silica
// string: data at +8, length at +16), and off the pending list, so the drain does not write it
// again. The block itself is the caller's to free. Called by silica_rt_actor_exit_body outside the
// scheduler lock (the list take locks).
    .align  4
    .global silica_rt_report_write_block
    .type   silica_rt_report_write_block, @function
silica_rt_report_write_block:
    entry   a1, 32
    mov     a3, a2
    mov     a10, a2
    call8   silica_rt_report_list_take
    l32i    a10, a3, 8
    movi    a11, 0
    l32i    a12, a3, 16
    movi    a13, 0
    call8   silica_rt_write
    retw
    .size   silica_rt_report_write_block, . - silica_rt_report_write_block

// silica_rt_root_report_and_note(a2 = a root supervisor's ACB): its failure report and the root
// note. With a registered FailureReporter the note goes first: the reporter prints the report on
// its own actor and may end the program (cast_exit) once it has it. Without one the report is
// written here, synchronously, and the note follows it.
    .align  4
    .global silica_rt_root_report_and_note
    .type   silica_rt_root_report_and_note, @function
silica_rt_root_report_and_note:
    entry   a1, 32
    movi    a3, silica_rt_root_failure_reporter
    l32i    a3, a3, 0
    beqz    a3, 1f
    movi    a10, silica_rt_root_exit_msg
    call8   silica_rt_puts
    mov     a10, a2
    call8   silica_rt_actor_deliver_unwind_report
    retw
1:  mov     a10, a2
    call8   silica_rt_actor_deliver_unwind_report
    movi    a10, silica_rt_root_exit_msg
    call8   silica_rt_puts
    retw
    .size   silica_rt_root_report_and_note, . - silica_rt_root_report_and_note

// silica_rt_report_drain_at_exit(): main has returned (rt_start.S, before silica_rt_exit) or
// failed (silica_rt_main_fail_exit). Each report handed to the reporter is printed once
// (§15.4.13.4): while a death's report is still being made (silica_rt_report_inflight), or one is
// pending or being handled and the reporter is alive, main yields to this core's scheduler and
// waits half a millisecond, 2000 times at most; what is still pending then goes to the console,
// oldest first. A report the reporter is handling when the wait ends is the reporter's to print.
    .align  4
    .global silica_rt_report_drain_at_exit
    .type   silica_rt_report_drain_at_exit, @function
silica_rt_report_drain_at_exit:
    entry   a1, 32
    movi    a7, 2000
1:  movi    a3, silica_rt_report_inflight
    memw
    l32i    a4, a3, 0
    bnez    a4, 5f
    movi    a3, silica_rt_report_list
    l32i    a4, a3, 0
    movi    a3, silica_rt_report_owner
    l32i    a5, a3, 0
    or      a4, a4, a5
    beqz    a4, 6f
    movi    a3, silica_rt_root_failure_reporter
    l32i    a4, a3, 0
    beqz    a4, 6f
    movi    a3, silica_rt_root_failure_reporter_id
    l32i    a10, a3, 0
    l32i    a11, a3, 4
    call8   silica_rt_ref_alive
    beqz    a10, 6f
5:  beqz    a7, 6f
    addi    a7, a7, -1
    SCHED_LOCK a8, a9
    movi    a5, silica_rt_main_acb
    movi    a6, ST_READY
    s8i     a6, a5, ACB_STATUS
    mov     a10, a5
    call8   silica_rt_rq_push
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
    movi    a10, 500
    call8   silica_rt_delay_us
    j       1b
6:  SCHED_LOCK a8, a9
    movi    a3, silica_rt_report_list
    l32i    a7, a3, 0
    movi    a4, 0
    s32i    a4, a3, 0
    SCHED_UNLOCK a8, a9
    call8   silica_rt_console_acquire
7:  beqz    a7, 8f
    l32i    a6, a7, 4
    l32i    a10, a6, 8
    movi    a11, 0
    l32i    a12, a6, 16
    movi    a13, 0
    call8   silica_rt_write
    l32i    a7, a7, 0
    j       7b
8:  call8   silica_rt_console_release
    retw
    .size   silica_rt_report_drain_at_exit, . - silica_rt_report_drain_at_exit

// silica_rt_main_fail_exit(a2 = the failure atom's name, a line): main's language-level failure
// (§15.4.5.5): the name on the console, then the reports still pending or being made, as the hosts'
// exit drain prints them after it, then exit status 1. Runs on main's stack where it failed (the
// drain yields main to the scheduler as at a normal return). Never returns.
    .align  4
    .global silica_rt_main_fail_exit
    .type   silica_rt_main_fail_exit, @function
silica_rt_main_fail_exit:
    entry   a1, 32
    mov     a10, a2
    call8   silica_rt_puts
    call8   silica_rt_report_drain_at_exit
    movi    a10, 1
    call8   silica_rt_exit
1:  j       1b
    .size   silica_rt_main_fail_exit, . - silica_rt_main_fail_exit

// silica_rt_report_escape_check(X0 message): a send, cast or call is about to carry X0.
    .align  4
    .global silica_rt_report_escape_check
    .type   silica_rt_report_escape_check, @function
silica_rt_report_escape_check:
    entry   a1, 32
    movi    a3, silica_rt_report_owner
    l32i    a4, a3, 0
    beqz    a4, 1f
    bne     a4, a2, 1f
    movi    a4, 1
    s32i    a4, a3, 4
1:  retw
    .size   silica_rt_report_escape_check, . - silica_rt_report_escape_check

// silica_rt_report_end(X0 report) -> X0 1 to keep it (sent on, or not the report recorded), 0 to
// release it through silica_rt_state_release.
    .align  4
    .global silica_rt_report_end
    .type   silica_rt_report_end, @function
silica_rt_report_end:
    entry   a1, 32
    movi    a3, silica_rt_report_owner
    l32i    a4, a3, 0
    movi    a5, 1
    bne     a4, a2, 1f
    movi    a4, 0
    s32i    a4, a3, 0
    l32i    a5, a3, 4
1:  mov     a2, a5
    movi    a3, 0
    retw
    .size   silica_rt_report_end, . - silica_rt_report_end

// silica_rt_actor_deliver_unwind_report(X0 dying actor) -> 0
    .align  4
    .global silica_rt_actor_deliver_unwind_report
    .type   silica_rt_actor_deliver_unwind_report, @function
silica_rt_actor_deliver_unwind_report:
    entry   a1, 48                      // [0] the caller's X3, [4] the report block's bytes
    // the buffer is shared by both cores: composed and written (or cast) under the console lock,
    // which is re-entrant on this core for the write and never held across a switch (a cast is an
    // enqueue, not a yield)
    call8   silica_rt_console_acquire
    movi    a3, silica_rt_report_len
    movi    a4, 0
    s32i    a4, a3, 0
    movi    a10, silica_rt_banner_head
    call8   silica_rt_report_puts
    l32i    a10, a2, ACB_ID             // the actor's identity (§15.1.4, §15.4.6.4), as an integer
    l32i    a11, a2, ACB_ID + 4
    call8   silica_rt_report_udec64
    movi    a10, silica_rt_banner_agent
    call8   silica_rt_report_puts
    l16ui    a10, a2, ACB_AGENT
    call8   silica_rt_report_dec
    movi    a10, silica_rt_banner_reason_text
    call8   silica_rt_report_puts
    mov     a10, a2
    call8   silica_rt_report_reason
    movi    a10, silica_rt_banner_reason
    call8   silica_rt_report_puts
    l8ui    a10, a2, ACB_REASON_TAG
    call8   silica_rt_report_dec
    mov     a10, a2
    call8   silica_rt_report_device_fault
    movi    a10, silica_rt_banner_sup
    call8   silica_rt_report_puts
    l32i    a10, a2, ACB_SUP
    call8   silica_rt_report_hex
    movi    a10, silica_rt_banner_stack
    call8   silica_rt_report_puts
    l32i    a10, a2, ACB_BEH
    call8   silica_rt_behaviour_name
    call8   silica_rt_report_puts
    movi    a10, silica_rt_banner_tail
    call8   silica_rt_report_puts
    movi    a3, silica_rt_report_len
    l32i    a4, a3, 0
    movi    a5, silica_rt_report_buf
    add     a6, a5, a4
    movi    a7, 0
    s8i     a7, a6, 0                   // NUL after the text (the buffer keeps spare bytes)
    // a registered, alive root FailureReporter (other than the dying actor) receives the text
    movi    a6, silica_rt_root_failure_reporter
    l32i    a6, a6, 0
    beqz    a6, 5f
    movi    a6, silica_rt_root_failure_reporter_id   // the dying actor is the reporter: no reporter
    l32i    a7, a6, 0
    l32i    a8, a2, ACB_ID
    bne     a7, a8, 61f
    l32i    a7, a6, 4
    l32i    a8, a2, ACB_ID + 4
    beq     a7, a8, 4f
61:
    // The report string is the reporter's MAILBOX BUFFER (chunk 15 design §2.7: a message copy in
    // flight lives in a heap block the receiving mailbox owns, freed at its dispatch end): one heap
    // block holding a Silica string header (rt_string.S layout) and the text. It is not a frame
    // string (silica_rt_string_from_bytes allocates in the running frame, which is the dying
    // actor's or the scheduler's and is gone before the reporter runs: the reporter read
    // "not a Silica string", or a garbled report). The block is listed until handle_report takes
    // it (silica_rt_report_begin), so the exit drain prints what the reporter never handled.
    addi    a10, a4, 24 + 1 + 15        // header 24, the text, its NUL, rounded to 16
    movi    a8, -16
    and     a10, a10, a8
    s32i    a10, a1, 4                  // [4] the block's bytes
    // No memory for the block, or (below) for the node that carries it: the text is written to the
    // console instead, as for a reporter that has ended. Nothing on this path ends an actor or the
    // program: the actor is already ending, and it may be ending because the heap is full.
    call8   silica_rt_alloc_or_null     // zeroed
    beqz    a10, 5f
    mov     a7, a10                     // a7 = the block = the report string
    movi    a8, -1
    s32i    a8, a7, 0                   // tag
    s32i    a8, a7, 4
    addi    a8, a7, 24
    s32i    a8, a7, 8                   // data
    s32i    a4, a7, 16                  // length
    mov     a10, a5
    mov     a11, a8
    mov     a12, a4
    call8   silica_rt_copy_bytes
    mov     a10, a7
    call8   silica_rt_report_list_add   // listed until handle_report takes it
    rur     a8, threadptr
    l32i    a9, a8, 0                   // X3 is the caller's: kept around the cast
    s32i    a9, a1, 0
    s32i    a7, a8, 0                   // X3 = the block (the mailbox buffer)
    mov     a12, a7                     // X1 = the report string
    movi    a13, 0
    l32i    a14, a1, 4                  // X2 = the buffer's bytes
    movi    a15, 0
    l32i    a10, a6, 0                  // X0 = the reporter's identity; cast_try: an ended reporter
    l32i    a11, a6, 4                  // is no failure of the dying actor's, the text is written
    call8   silica_rt_cast_report_try   // the node's payload marked 2: a report
    rur     a8, threadptr
    l32i    a9, a1, 0
    s32i    a9, a8, 0
    beqi    a10, 1, 9f                  // 0 ended or no memory for the node, 2 a call-only reporter
    mov     a10, a7                     // (§16.2.6.4): not cast, the block is still this path's; the
    call8   silica_rt_report_list_take  // text is written below instead (§15.4.13.4)
    mov     a10, a7
    call8   silica_rt_free
    j       5f
4:  movi    a6, silica_rt_root_failure_reporter
    movi    a7, 0
    s32i    a7, a6, 0
5:  mov     a10, a5
    mov     a12, a4
    call8   silica_rt_write
9:  call8   silica_rt_console_release
    movi    a2, 0
    movi    a3, 0
    retw
    .size   silica_rt_actor_deliver_unwind_report, . - silica_rt_actor_deliver_unwind_report

// ---------------------------------------------------------------------------------------------
// Stack high-water marks (actor_memory_budget_plan.md items E and F): the most chunk bytes an
// actor's two chains have held (ACB_HW_M, ACB_HW_A, kept by the growth entries), folded per role.

// silica_rt_actor_note_hw(acb): fold the actor's two marks into the role's maxima
// (silica_rt_actor_hw; a supervisor is an ACB with a start trampoline). The registry actors are
// left out: their behaviour is runtime code.
    .align  4
silica_rt_actor_note_hw:
    entry   a1, 32
    l32i    a3, a2, ACB_BEH
    movi    a4, silica_rt_pid_registry_beh
    beq     a3, a4, 9f
    movi    a6, silica_rt_actor_hw
    l32i    a3, a2, ACB_SB
    beqz    a3, 1f
    l32i    a3, a3, SB_TRAMP
    beqz    a3, 1f
    addi    a6, a6, 8
1:  l32i    a4, a2, ACB_HW_M
    l32i    a3, a6, 0
    bgeu    a3, a4, 2f
    s32i    a4, a6, 0
2:  l32i    a4, a2, ACB_HW_A
    l32i    a3, a6, 4
    bgeu    a3, a4, 9f
    s32i    a4, a6, 4
9:  retw
    .size   silica_rt_actor_note_hw, . - silica_rt_actor_note_hw

// silica_rt_actor_stacks_report(): at the program's end (rt_console.S silica_rt_exit), fold in every
// actor still holding chunks and print " actors <n> actor-max machine M aux A sup-max machine M aux A"
// (the most chunk bytes any actor / supervisor held, per stack; n counts the ACBs ever allocated,
// registries included).
    .align  4
    .global silica_rt_actor_stacks_report
silica_rt_actor_stacks_report:
    entry   a1, 32
    movi    a6, 0
    movi    a7, silica_rt_acb_all
    l32i    a7, a7, 0
1:  beqz    a7, 2f
    addi    a6, a6, 1
    mov     a10, a7
    call8   silica_rt_actor_note_hw
    l32i    a7, a7, ACB_ALL_NEXT
    j       1b
2:  movi    a10, silica_rt_hw_actors
    call8   silica_rt_puts
    mov     a10, a6
    call8   silica_rt_print_u32
    movi    a10, silica_rt_hw_actor_max
    call8   silica_rt_puts
    movi    a7, silica_rt_actor_hw
    l32i    a10, a7, 0
    call8   silica_rt_print_u32
    movi    a10, silica_rt_hw_aux
    call8   silica_rt_puts
    l32i    a10, a7, 4
    call8   silica_rt_print_u32
    movi    a10, silica_rt_hw_sup_max
    call8   silica_rt_puts
    l32i    a10, a7, 8
    call8   silica_rt_print_u32
    movi    a10, silica_rt_hw_aux
    call8   silica_rt_puts
    l32i    a10, a7, 12
    call8   silica_rt_print_u32
    retw
    .size   silica_rt_actor_stacks_report, . - silica_rt_actor_stacks_report



    .section .rodata.silica_rt_actor_hw, "a"
silica_rt_hw_actors:
    .asciz  " actors "
silica_rt_hw_actor_max:
    .asciz  " actor-max machine "
silica_rt_hw_sup_max:
    .asciz  " sup-max machine "
silica_rt_hw_aux:
    .asciz  " aux "
    .section .text.silica_rt_actors, "ax"

// ---------------------------------------------------------------------------------------------
// get_actor_memory_usage(X0 actor) -> { reserved, committed, retained, high_water } (40 B: shape word,
// four slots; spec §15.1.2.2). reserved: the lowered reservation, or the whole heap for the default
// (what an actor may grow into, as the machine's memory is on a host); committed: the chunk bytes
// the two chains hold now; retained: the same (release happens at the dispatch boundary, so what
// is held while idle is what the algorithm kept); high_water: the most each chain has held, summed.
    .align  4
    .global silica_rt_get_actor_memory_usage
    .type   silica_rt_get_actor_memory_usage, @function
silica_rt_get_actor_memory_usage:
    entry   a1, 32
    mov     a10, a2                     // X0 = reference (§15.1.4): its ACB, or 0
    mov     a11, a3
    call8   silica_rt_ref_acb
    mov     a2, a10
    movi    a3, 0
    mov     a6, a2
    movi    a10, 40
    call8   silica_rt_frame_alloc
    mov     a2, a10
    movi    a3, 0
    movi    a4, SHAPE_ACTOR_MEMORY
    s32i    a4, a2, 0
    beqz    a6, 9f
    ACB_RESERVE_LD a4, a6, a5
    bnez    a4, 1f
    movi    a4, _silica_heap_end
    movi    a5, _silica_heap_start
    sub     a4, a4, a5
1:  s32i    a4, a2, 8
    l32i    a10, a6, ACB_MCHAIN
    call8   silica_rt_chain_bytes
    mov     a5, a10
    l32i    a10, a6, ACB_ACHAIN
    call8   silica_rt_chain_bytes
    add     a5, a5, a10
    s32i    a5, a2, 16
    s32i    a5, a2, 24
    l32i    a4, a6, ACB_HW_M
    l32i    a5, a6, ACB_HW_A
    add     a4, a4, a5
    s32i    a4, a2, 32
9:  retw
    .size   silica_rt_get_actor_memory_usage, . - silica_rt_get_actor_memory_usage

// ---------------------------------------------------------------------------------------------
// Supervisors: the child table runtime lives in rt_supervisors.S. Until it does, the entry points
// the emitter and this file reach are defined there or here as the reference's benign values.

// ---------------------------------------------------------------------------------------------
// Clocks and timers (spec §22.14, §4.5.2; ports/esp32s3_xtensa_port.md §8.11). The pending timers
// are one list ordered by deadline, in ticks of the 16 MHz system timer (64-bit), under
// silica_rt_timer_lock; every core's scheduler loop fires the due ones at its label 12 (a dispatch
// boundary or an idle pass: never inside a dispatch, §15.1.2), so a timer fires no earlier than its
// deadline and at most one dispatch later than a core's loop could see it. Numbers are never
// reused (a 64-bit counter), so a stale reference is :not_found and never cancels another timer.
// Record (TMR_SIZE bytes, silica_rt_alloc):
//   +0 next   +4/+8 number   +12/+16 deadline   +20/+24 target identity   +28/+32 message
//   +36 owned payload flag (a cast's MSG_PAYLOAD_OWNED)   +40 release thunk (0 none)
//   +44 the call node of a call_with_timeout limit (0 for a send_after timer; "Calls with a time
//       limit" below): such a timer carries no message, and its fire wakes the caller instead
// A timer that will not deliver (cancelled, or its target ended, or dropped when due) runs the
// emitter's release thunk (the message record's owned regions, as the receiver's dispatch would
// have destroyed them), frees an owned payload copy, and frees the record (silica_rt_timer_release).
// current_time answers milliseconds since the system timer started: the board has no wall clock.
#define TMR_NEXT        0
#define TMR_ID          4
#define TMR_DL          12
#define TMR_TGT         20
#define TMR_MSG         28
#define TMR_OWNED       36      // the message's mailbox buffer block (chunk 15 stage 4e), 0 inline
#define TMR_THUNK       40      // its bytes
#define TMR_CALL        44      // the call node of a call_with_timeout limit, 0 for send_after
#define TMR_SIZE        48
#define TMR_SYSTIMER_CONF  0x60023000
#define TMR_SYSTIMER_OP    0x60023004
#define TMR_SYSTIMER_HI    0x60023040
#define TMR_SYSTIMER_LO    0x60023044

// The timer list's lock: FREE_LOCK's shape. A leaf: nothing is called while it is held.
// The spin label is unique per expansion (\@): a numeric one (it was 9) captured the callers'
// forward `9f` exits in silica_rt_timers_fire and silica_rt_send_after, sending them into the
// spin loop past the `movi` of the lock address.
.macro TIMER_LOCK ra, rb
    movi    \ra, silica_rt_timer_lock
.Ltimer_lock_spin\@:
    movi    \rb, 0
    wsr     \rb, scompare1
    movi    \rb, 1
    s32c1i  \rb, \ra, 0
    bnez    \rb, .Ltimer_lock_spin\@
.endm

.macro TIMER_UNLOCK ra, rb
    memw
    movi    \ra, silica_rt_timer_lock
    movi    \rb, 0
    s32i    \rb, \ra, 0
    memw
.endm

    .section .bss.silica_rt_actors, "aw", @nobits
    .balign 8
    .global silica_rt_watch_hook
silica_rt_watch_hook:                   // 0, or silica_rt_watch_exit once the program has called monitor or link
    .space  4
silica_rt_timer_lock:
    .space  4
silica_rt_timer_head:                   // the earliest pending timer, 0 none
    .space  4
silica_rt_timer_next:                   // the next number, low word first (0: 1 not yet handed out)
    .space  8

    .section .text.silica_rt_actors, "ax"
    .literal_position

// silica_rt_timer_now_ticks() -> X0 = the 64-bit system timer count (a2 low, a3 high). The unit is
// started on first use, as silica_rt_now_seconds does; HI is read before and after LO and the read
// repeated when it changed (the other core may latch a new value between the two loads).
    .align  4
    .global silica_rt_timer_now_ticks
    .type   silica_rt_timer_now_ticks, @function
silica_rt_timer_now_ticks:
    entry   a1, 32
#ifndef SILICA_GUEST    // a guest of ESP-IDF finds the unit running, and the register is ESP-IDF's to update
    movi    a3, TMR_SYSTIMER_CONF
    l32i    a4, a3, 0
    movi    a5, 0xC0000000              // CLK_EN | UNIT0_WORK_EN
    or      a4, a4, a5
    s32i    a4, a3, 0
#endif
1:  movi    a3, TMR_SYSTIMER_OP
    movi    a4, 0x40000000              // UNIT0_UPDATE
    s32i    a4, a3, 0
    movi    a5, 0x20000000              // UNIT0_VALUE_VALID
2:  l32i    a4, a3, 0
    and     a4, a4, a5
    beqz    a4, 2b
    movi    a3, TMR_SYSTIMER_HI
    l32i    a6, a3, 0
    movi    a3, TMR_SYSTIMER_LO
    l32i    a2, a3, 0
    movi    a3, TMR_SYSTIMER_HI
    l32i    a7, a3, 0
    bne     a6, a7, 1b
    mov     a3, a7
    retw
    .size   silica_rt_timer_now_ticks, . - silica_rt_timer_now_ticks

// monotonic_time() -> X0 = nanoseconds since the system timer started: ticks * 125 / 2 (62.5 ns a
// tick), the 64-bit product through libgcc.
    .align  4
    .global silica_rt_monotonic_time
    .type   silica_rt_monotonic_time, @function
silica_rt_monotonic_time:
    entry   a1, 32
    call8   silica_rt_timer_now_ticks
    movi    a12, 125
    movi    a13, 0
    call8   __muldi3
    slli    a2, a11, 31
    srli    a3, a10, 1
    or      a2, a2, a3
    srli    a3, a11, 1
    retw
    .size   silica_rt_monotonic_time, . - silica_rt_monotonic_time

// Wall clock (spec §22.14.1: current_time is milliseconds since the Unix epoch). The chip has no
// battery-backed clock and nothing on this target sets one, so the epoch time comes from the
// loader: tools/run_on_board.py finds silica_rt_wall_clock in the image by its 16-byte tag and,
// once the image is in RAM, writes the host's Unix time in milliseconds into the word after the
// tag just before it starts the program (the RAM load that every trial uses). rt_start.S calls
// silica_rt_wall_clock_start right before the start marker, which takes the system timer reading
// that the loader's time corresponds to; current_time is then that time plus the milliseconds the
// system timer has counted since. An image started without it (from flash, or by another loader)
// keeps a zero there and current_time answers milliseconds since the system timer started.
    .section .data.silica_rt_wall_clock, "aw"
    .balign 8
    .global silica_rt_wall_clock
silica_rt_wall_clock:
    .ascii  "SILICA:WALLCLOCK"          // the loader's tag (16 bytes, unique in the image)
    .word   0, 0                        // +16: Unix time in ms at the start, low word first; 0 none
silica_rt_wall_t0:
    .word   0, 0                        // the system timer reading taken at the start

    .section .text.silica_rt_actors, "ax"
    .literal_position

// silica_rt_wall_clock_start(): records the system timer reading the loader's time corresponds to.
    .align  4
    .global silica_rt_wall_clock_start
    .type   silica_rt_wall_clock_start, @function
silica_rt_wall_clock_start:
    entry   a1, 32
    call8   silica_rt_timer_now_ticks
    movi    a4, silica_rt_wall_t0
    s32i    a10, a4, 0
    s32i    a11, a4, 4
    memw
    retw
    .size   silica_rt_wall_clock_start, . - silica_rt_wall_clock_start

// current_time() -> X0 = the loader's Unix time in ms plus (ticks - start ticks) / 16000; without a
// loader time, milliseconds since the system timer started (ticks / 16000).
    .align  4
    .global silica_rt_current_time
    .type   silica_rt_current_time, @function
silica_rt_current_time:
    entry   a1, 32
    call8   silica_rt_timer_now_ticks
    movi    a4, silica_rt_wall_clock
    l32i    a5, a4, 16                  // a5/a6 = the loader's time (kept across the calls)
    l32i    a6, a4, 20
    or      a7, a5, a6
    beqz    a7, 1f
    movi    a4, silica_rt_wall_t0       // ticks since the start: a 64-bit subtraction
    l32i    a12, a4, 0
    l32i    a13, a4, 4
    sub     a11, a11, a13
    bgeu    a10, a12, 2f
    addi    a11, a11, -1                // borrow
2:  sub     a10, a10, a12
1:  movi    a12, 16000
    movi    a13, 0
    call8   __udivdi3
    add     a2, a10, a5                 // + the loader's time (0 without one), with the carry
    movi    a3, 0
    bgeu    a2, a10, 3f
    movi    a3, 1
3:  add     a3, a3, a11
    add     a3, a3, a6
    retw
    .size   silica_rt_current_time, . - silica_rt_current_time

// silica_rt_timer_prepare(X0 target identity, X1 message, X2: a6 = owned payload flag, a7 = release
// thunk or 0) -> X0 = the record. The inner half of send_after (emitter timer_cast).
    .align  4
    .global silica_rt_timer_prepare
    .type   silica_rt_timer_prepare, @function
silica_rt_timer_prepare:
    entry   a1, 32
    movi    a10, TMR_SIZE
    call8   silica_rt_alloc_or_null
    bnez    a10, 77f
    // no memory for the record: the caller ends with (:explicit, :out_of_memory); the message's buffer,
    // which nothing else names, goes back first
    rur     a9, threadptr
    l32i    a10, a9, 0
    call8   silica_rt_free              // (0 is ignored)
    call8   silica_rt_alloc_failed
77: mov     a8, a10
    movi    a9, 0
    s32i    a9, a8, TMR_NEXT
    s32i    a9, a8, TMR_ID
    s32i    a9, a8, TMR_ID + 4
    s32i    a9, a8, TMR_CALL
    s32i    a2, a8, TMR_TGT
    s32i    a3, a8, TMR_TGT + 4
    s32i    a4, a8, TMR_MSG
    s32i    a5, a8, TMR_MSG + 4
    s32i    a6, a8, TMR_THUNK           // X2 = the buffer's bytes
    rur     a9, threadptr
    l32i    a9, a9, 0                   // X3 = its block
    s32i    a9, a8, TMR_OWNED
    mov     a2, a8
    movi    a3, 0
    retw
    .size   silica_rt_timer_prepare, . - silica_rt_timer_prepare

// silica_rt_timer_release(rec): a timer that will not deliver gives its message back and frees
// its record.
    .align  4
    .type   silica_rt_timer_release, @function
silica_rt_timer_release:
    entry   a1, 32
    l32i    a10, a2, TMR_OWNED          // a timer that will not deliver frees its buffer with the record
    beqz    a10, 2f
    call8   silica_rt_free
2:  mov     a10, a2
    call8   silica_rt_free
    retw
    .size   silica_rt_timer_release, . - silica_rt_timer_release

// silica_rt_timer_fire(rec): the cast, as silica_rt_cast_try does it (a mailbox node, enqueued by
// identity); an ended or call-only target drops the message silently (§22.14.2). The record goes back.
// A call_with_timeout limit (TMR_CALL) casts nothing: silica_rt_call_timer_fired tells its caller.
    .align  4
    .type   silica_rt_timer_fire, @function
silica_rt_timer_fire:
    entry   a1, 32
    l32i    a10, a2, TMR_CALL           // a call_with_timeout limit: the caller is told, nothing is cast
    bnez    a10, 20f
    l32i    a10, a2, TMR_MSG
    call8   silica_rt_report_escape_check
    call8   silica_rt_alloc_node
    mov     a6, a10
    l32i    a4, a2, TMR_MSG
    l32i    a5, a2, TMR_MSG + 4
    s32i    a4, a6, MSG_PAYLOAD
    s32i    a5, a6, MSG_PAYLOAD + 4
    l32i    a7, a2, TMR_OWNED           // the node takes the buffer
    s32i    a7, a6, MSG_BUF_BLOCK
    l32i    a8, a2, TMR_THUNK
    s32i    a8, a6, MSG_BUF_BYTES
    movi    a8, 0
    beqz    a7, 11f
    movi    a8, 1
11: s32i    a8, a6, MSG_PAYLOAD_OWNED
    movi    a8, 0
    s32i    a8, a2, TMR_OWNED
    l32i    a10, a2, TMR_TGT
    l32i    a11, a2, TMR_TGT + 4
    mov     a12, a6
    call8   silica_rt_enqueue_by_id
    bnez    a10, 1f
    mov     a10, a2
    call8   silica_rt_free
    retw
1:  mov     a10, a6
    call8   silica_rt_free_node
    mov     a10, a2
    call8   silica_rt_timer_release
    retw
20: call8   silica_rt_call_timer_fired
    mov     a10, a2
    call8   silica_rt_free
    retw
    .size   silica_rt_timer_fire, . - silica_rt_timer_fire

// silica_rt_send_after(X0 delay_ms, X1 record) -> X0 = the timer number. A delay of 0 casts at once
// from the caller (§22.14.2), so the message is ordered before anything the caller sends next; its
// number is already fired. A target that has ended means a timer cancelled already: released, never
// found. Otherwise the record is linked in deadline order (after equal deadlines: first armed, first
// delivered). Frame: +0/+4 delay, +8 record, +12/+16 number, +20/+24 now (64 bytes: the locals must
// lie below the window save areas at [32, 64), which the overflow handler writes).
    .align  4
    .global silica_rt_send_after
    .type   silica_rt_send_after, @function
silica_rt_send_after:
    entry   a1, 64
    s32i    a2, a1, 0
    s32i    a3, a1, 4
    s32i    a4, a1, 8
    TIMER_LOCK a8, a9
    movi    a6, silica_rt_timer_next
    l32i    a10, a6, 0
    l32i    a11, a6, 4
    or      a7, a10, a11
    bnez    a7, 1f
    movi    a10, 1
1:  addi    a12, a10, 1
    mov     a13, a11
    bgeu    a12, a10, 2f
    addi    a13, a13, 1
2:  s32i    a12, a6, 0
    s32i    a13, a6, 4
    TIMER_UNLOCK a8, a9
    s32i    a10, a1, 12
    s32i    a11, a1, 16
    s32i    a10, a4, TMR_ID
    s32i    a11, a4, TMR_ID + 4
    l32i    a2, a1, 0
    l32i    a3, a1, 4
    or      a7, a2, a3
    bnez    a7, 3f
    mov     a10, a4
    call8   silica_rt_timer_fire
    j       9f
3:  call8   silica_rt_timer_now_ticks
    s32i    a10, a1, 20
    s32i    a11, a1, 24
    l32i    a10, a1, 0
    l32i    a11, a1, 4
    movi    a12, 16000
    movi    a13, 0
    call8   __muldi3
    l32i    a12, a1, 20
    l32i    a13, a1, 24
    add     a10, a10, a12
    bgeu    a10, a12, 4f
    addi    a11, a11, 1
4:  add     a11, a11, a13
    l32i    a4, a1, 8
    s32i    a10, a4, TMR_DL
    s32i    a11, a4, TMR_DL + 4
    l32i    a10, a4, TMR_CALL           // a call_with_timeout limit names no target: always linked
    bnez    a10, 5f
    l32i    a10, a4, TMR_TGT
    l32i    a11, a4, TMR_TGT + 4
    call8   silica_rt_ref_alive
    bnez    a10, 5f
    l32i    a10, a1, 8
    call8   silica_rt_timer_release
    j       9f
5:  l32i    a4, a1, 8
    l32i    a5, a4, TMR_DL
    l32i    a6, a4, TMR_DL + 4
    TIMER_LOCK a8, a9
    movi    a7, silica_rt_timer_head
6:  l32i    a2, a7, 0
    beqz    a2, 7f
    l32i    a12, a2, TMR_DL + 4
    bltu    a6, a12, 7f
    bne     a6, a12, 61f
    l32i    a12, a2, TMR_DL
    bltu    a5, a12, 7f
61: mov     a7, a2
    j       6b
7:  s32i    a2, a4, TMR_NEXT
    s32i    a4, a7, 0
    TIMER_UNLOCK a8, a9
9:  l32i    a2, a1, 12
    l32i    a3, a1, 16
    retw
    .size   silica_rt_send_after, . - silica_rt_send_after

// silica_rt_cancel_timer(X0 number) -> X0 = 0 :cancelled (pending: unlinked and released, never
// delivered), 1 :not_found (fired, cancelled, or its target has ended: cancelled automatically).
// The unlink and the pop both happen under the lock, so a cancel racing a firing timer yields
// exactly one of delivered / :cancelled. A call_with_timeout limit (TMR_CALL) found is :cancelled
// whatever its target (it names none; silica_rt_call_timer_settle relies on it).
    .align  4
    .global silica_rt_cancel_timer
    .type   silica_rt_cancel_timer, @function
silica_rt_cancel_timer:
    entry   a1, 48
    TIMER_LOCK a8, a9
    movi    a7, silica_rt_timer_head
1:  l32i    a4, a7, 0
    beqz    a4, 8f
    l32i    a5, a4, TMR_ID
    bne     a5, a2, 2f
    l32i    a5, a4, TMR_ID + 4
    beq     a5, a3, 3f
2:  mov     a7, a4
    j       1b
3:  l32i    a5, a4, TMR_NEXT
    s32i    a5, a7, 0
    TIMER_UNLOCK a8, a9
    s32i    a4, a1, 8
    movi    a10, 1                      // a call_with_timeout limit (cancelled by its own caller): no
    l32i    a5, a4, TMR_CALL            // target to ask, :cancelled
    bnez    a5, 31f
    l32i    a10, a4, TMR_TGT
    l32i    a11, a4, TMR_TGT + 4
    call8   silica_rt_ref_alive
31: s32i    a10, a1, 12
    l32i    a10, a1, 8
    call8   silica_rt_timer_release
    l32i    a2, a1, 12
    movi    a3, 0
    beqz    a2, 4f
    movi    a2, 0
    retw
4:  movi    a2, 1
    retw
8:  TIMER_UNLOCK a8, a9
    movi    a2, 1
    movi    a3, 0
    retw
    .size   silica_rt_cancel_timer, . - silica_rt_cancel_timer

// silica_rt_timers_fire(): every timer whose deadline has passed is taken off the list (under the
// lock) and cast (with the lock released). Called by every core's scheduler loop.
    .align  4
    .global silica_rt_timers_fire
    .type   silica_rt_timers_fire, @function
silica_rt_timers_fire:
    entry   a1, 48
    movi    a7, silica_rt_timer_head
    l32i    a2, a7, 0
    beqz    a2, 9f
    call8   silica_rt_timer_now_ticks
    s32i    a10, a1, 0
    s32i    a11, a1, 4
1:  TIMER_LOCK a8, a9
    movi    a7, silica_rt_timer_head
    l32i    a2, a7, 0
    beqz    a2, 8f
    l32i    a5, a2, TMR_DL + 4
    l32i    a6, a1, 4
    bltu    a6, a5, 8f
    bne     a6, a5, 2f
    l32i    a5, a2, TMR_DL
    l32i    a6, a1, 0
    bltu    a6, a5, 8f
2:  l32i    a5, a2, TMR_NEXT
    s32i    a5, a7, 0
    TIMER_UNLOCK a8, a9
    mov     a10, a2
    call8   silica_rt_timer_fire
    j       1b
8:  TIMER_UNLOCK a8, a9
9:  retw
    .size   silica_rt_timers_fire, . - silica_rt_timers_fire

// ---------------------------------------------------------------------------------------------
// Calls with a time limit (spec §16.1.1.2): call_with_timeout(actor, message, timeout_ms) ->
// (:reply, R) | :timeout (design: compiler/design_documents/call_with_timeout_notes.md, "ESP32-S3_raw
// port"). The emitter lowers it to two calls, as send_after: silica_rt_call_timed_prepare keeps the
// target and the message (its mailbox buffer copied exactly as a call's) in a 24-byte record, and
// silica_rt_actor_call_timed makes the call with the limit.
//
// The call is silica_rt_actor_call's (a node in the target's mailbox, the caller suspended until the
// target's dispatch end sets MSG_REPLY_SET and wakes it, the reply placed under its parked SP), with
// the node's MSG_CALL_FLAGS (CF_*) and one more MSG_REPLY_SET value, REPLY_ABANDONED (3):
//   - a limit above 0 is an ordinary timer of the list above (TMR_CALL = the node, no message),
//     armed before the node can be seen, with CF_TIMER set. Its fire, at a scheduler loop's pass
//     (silica_rt_timers_fire), takes the scheduler lock: no reply set yet -> CF_FIRED and the caller
//     is woken; then it clears CF_TIMER, its last touch of the node.
//   - the caller, at every wake and under the scheduler lock: CF_FIRED and no CF_CLAIMED -> it gives
//     up and answers :timeout. With nothing set yet: MSG_REPLY_SET = 3, MSG_CALLER = 0 (nothing wakes
//     it or places a reply into its chunks from here on: silica_rt_reply_claim_caller answers 0), and
//     it touches the node no more. With a reply or a death set after the fire (the caller waited for
//     its core, which the target may share: no dispatch is preempted), that result came after the
//     limit and is dropped, and the caller frees the node. CF_CLAIMED (a replier copied, or is
//     copying, the reply into its chunks: a bounded copy) -> it takes the reply once it is set.
//     Without CF_FIRED: a reply or a death set -> as call(); else it suspends again.
//   - a limit of 0 gives up before the node can be seen: MSG_REPLY_SET is 3 when it is enqueued, no
//     timer is armed, and the caller never suspends, even for a fast target.
//   - a node given up stays in the mailbox: the target still serves the message (or its exit path
//     completes it), and the node goes back there (silica_rt_actor_main's dispatch end,
//     silica_rt_complete_death_locked): the reply is dropped where it lies, in the replier's frames.
//   - a call that ends with a reply or a death cancels its timer before the node goes back
//     (silica_rt_call_timer_settle): a timer still in the list is unlinked and freed; one that
//     silica_rt_timers_fire has already taken is firing on the other core (a core's scheduler loop
//     does not run while one of its contexts runs), and the caller waits for CF_TIMER to clear.
// The scheduler lock is never taken with the timer lock held, nor the timer lock with the scheduler
// lock held: the fire runs with the timer lock released, the arm and the cancel with nothing held.

// silica_rt_call_timed_prepare(X0 target identity, X1 message, X2 = a6 the buffer's bytes, X3 = its
// block (THREADPTR + 0)) -> X0 = the record: +0/+4 target, +8/+12 message, +16 bytes, +20 block.
    .align  4
    .global silica_rt_call_timed_prepare
    .type   silica_rt_call_timed_prepare, @function
silica_rt_call_timed_prepare:
    entry   a1, 32
    movi    a10, 24
    call8   silica_rt_alloc_or_null
    bnez    a10, 77f
    // no memory for the record: the caller ends with (:explicit, :out_of_memory); the message's
    // buffer, which nothing else names, goes back first
    rur     a9, threadptr
    l32i    a10, a9, 0
    call8   silica_rt_free              // (0 is ignored)
    call8   silica_rt_alloc_failed
77: s32i    a2, a10, 0
    s32i    a3, a10, 4
    s32i    a4, a10, 8
    s32i    a5, a10, 12
    s32i    a6, a10, 16
    rur     a9, threadptr
    l32i    a9, a9, 0
    s32i    a9, a10, 20
    mov     a2, a10
    movi    a3, 0
    retw
    .size   silica_rt_call_timed_prepare, . - silica_rt_call_timed_prepare

// silica_rt_actor_call_timed(X0 the prepared record, X1 timeout_ms) -> X0 the reply, X1 (a4:a5) 1
// replied, 0 timed out (X0 is then 0). A target that is dead, or that ends before replying while the
// caller waits, raises actor_not_found (§16.1.1); a cast-only target the convention mismatch. On a
// reply SP, the floor and the auxiliary chunk come back from the node as after call(); on a timeout
// they are left as they were (the call site's adopt then finds nothing placed).
// Frame (80: the locals lie below the window save areas): +0 the buffer's bytes, +4/+8 the target,
// +12 the buffer's block, +16/+20 the limit, +24/+28 the timer's number (0: none armed).
// a6 = the node and a7 = this context throughout (kept across the CALL8s by the window rotation).
    .align  4
    .global silica_rt_actor_call_timed
    .type   silica_rt_actor_call_timed, @function
silica_rt_actor_call_timed:
    entry   a1, 80
    s32i    a4, a1, 16
    s32i    a5, a1, 20
    l32i    a8, a2, 0
    s32i    a8, a1, 4
    l32i    a8, a2, 4
    s32i    a8, a1, 8
    l32i    a8, a2, 16
    s32i    a8, a1, 0
    l32i    a8, a2, 20
    s32i    a8, a1, 12
    l32i    a4, a2, 8                   // a4:a5 = the message until the node holds it
    l32i    a5, a2, 12
    movi    a8, 0
    s32i    a8, a1, 24
    s32i    a8, a1, 28
    mov     a10, a2                     // the prepared record has given up its words
    call8   silica_rt_free
    mov     a10, a4
    call8   silica_rt_report_escape_check
    call8   silica_rt_alloc_node_or_null
    bnez    a10, 77f
    l32i    a10, a1, 12                 // no memory for the node: as silica_rt_actor_call
    call8   silica_rt_free
    call8   silica_rt_alloc_failed
77: mov     a6, a10                     // a6 = node
    movi    a7, 1
    s32i    a7, a6, MSG_KIND
    s32i    a4, a6, MSG_PAYLOAD
    s32i    a5, a6, MSG_PAYLOAD + 4
    l32i    a7, a1, 12
    s32i    a7, a6, MSG_BUF_BLOCK
    l32i    a8, a1, 0
    s32i    a8, a6, MSG_BUF_BYTES
    movi    a8, 0
    beqz    a7, 10f
    movi    a8, 1
10: s32i    a8, a6, MSG_PAYLOAD_OWNED
    movi    a8, CF_TIMED
    s32i    a8, a6, MSG_CALL_FLAGS
    call8   silica_rt_current
    mov     a7, a10                     // a7 = me
    l32i    a8, a1, 16
    l32i    a9, a1, 20
    or      a8, a8, a9
    bnez    a8, 11f
    // limit 0 (§16.1.1.2: :timeout without waiting, even from a fast target): given up before the
    // node can be seen; MSG_CALLER stays 0, so nothing wakes this context or places into its chunks
    movi    a8, REPLY_ABANDONED
    s32i    a8, a6, MSG_REPLY_SET
    j       12f
11: s32i    a7, a6, MSG_CALLER
    // the parked SP, floor and auxiliary chunk the replier places the reply from (as
    // silica_rt_actor_call: published before the node can be seen)
    rur     a8, threadptr
    l32i    a9, a8, VRG_VSP
    s32i    a9, a6, MSG_PARK_SP
    l32i    a9, a8, VRG_FLOOR
    s32i    a9, a6, MSG_PARK_FLOOR
    l32i    a9, a8, VRG_ACHUNK
    s32i    a9, a6, MSG_PARK_CHUNK
    // the limit's timer, armed before the node can be seen (a fire that comes first only sets
    // CF_FIRED, and the check under the enqueue's lock below gives up at once)
    movi    a10, TMR_SIZE
    call8   silica_rt_alloc_or_null
    bnez    a10, 13f
    mov     a10, a6                     // no memory for the timer: the caller ends with
    call8   silica_rt_node_release_payload  // (:explicit, :out_of_memory), its node and message back
    mov     a10, a6
    call8   silica_rt_free_node
    call8   silica_rt_alloc_failed
13: movi    a9, 0
    s32i    a9, a10, TMR_NEXT
    s32i    a9, a10, TMR_ID
    s32i    a9, a10, TMR_ID + 4
    s32i    a9, a10, TMR_TGT
    s32i    a9, a10, TMR_TGT + 4
    s32i    a9, a10, TMR_MSG
    s32i    a9, a10, TMR_MSG + 4
    s32i    a9, a10, TMR_OWNED
    s32i    a9, a10, TMR_THUNK
    s32i    a6, a10, TMR_CALL
    movi    a9, CF_TIMED + CF_TIMER
    s32i    a9, a6, MSG_CALL_FLAGS
    mov     a12, a10
    l32i    a10, a1, 16
    l32i    a11, a1, 20
    call8   silica_rt_send_after        // linked by deadline (TMR_CALL: no liveness check)
    s32i    a10, a1, 24
    s32i    a11, a1, 28
12: SCHED_LOCK a8, a9
    l32i    a10, a1, 4
    l32i    a11, a1, 8
    call8   silica_rt_idt_find_locked
    mov     a2, a11
    beqz    a2, 8f
    l8ui    a4, a2, ACB_ALIVE
    beqz    a4, 8f
    l32i    a4, a2, ACB_CONV            // a call to a cast-only actor (§16.2.6.4): nothing enqueued
    extui   a4, a4, 0, 2
    beqi    a4, 2, 7f
    movi    a4, 0
    s32i    a4, a6, MSG_NEXT
    l32i    a4, a2, ACB_MB_TAIL
    beqz    a4, 1f
    s32i    a6, a4, MSG_NEXT
    s32i    a6, a2, ACB_MB_TAIL
    j       2f
1:  s32i    a6, a2, ACB_MB_HEAD
    s32i    a6, a2, ACB_MB_TAIL
2:  mov     a10, a2
    call8   silica_rt_make_ready
    l32i    a4, a6, MSG_REPLY_SET
    bnez    a4, 14f                     // limit 0: no wait; the node is the target's from here on
    l32i    a4, a6, MSG_CALL_FLAGS
    bbsi    a4, CF_FIRED_BIT, 4f        // the limit passed before the call could be seen
    s32i    a6, a7, ACB_WAIT_NODE
3:  // suspend (under the lock, so a wake by the replier, the target's exit or the timer finds it
    // suspended), then look again under the lock
    movi    a4, ST_SUSPENDED
    s8i     a4, a7, ACB_STATUS
    SCHED_UNLOCK a8, a9
    call8   silica_rt_yield_to_sched
    SCHED_LOCK a8, a9
4:  l32i    a4, a6, MSG_REPLY_SET
    l32i    a5, a6, MSG_CALL_FLAGS
    bbci    a5, CF_FIRED_BIT, 41f       // inside the limit
    bbci    a5, CF_CLAIMED_BIT, 42f     // the limit passed first, and nothing was placed: give up
41: bnez    a4, 5f                      // replied (or placed into this stack), or the target ended
    j       3b                          // a spurious wake, or a placed reply not yet set: wait again
42: // The limit passed before any reply or death was set (CF_FIRED is set only then) and no reply was
    // placed into this stack. A reply or death set since, while this context waited for its core
    // (the target may run on it), came after the limit: it is dropped with the node, which is this
    // context's (the setter let go of it under this lock). Otherwise the node is the target's to free
    // from here on (it may already be served: its dispatch end frees it).
    movi    a5, 0
    s32i    a5, a7, ACB_WAIT_NODE
    bnez    a4, 43f
    movi    a4, REPLY_ABANDONED
    s32i    a4, a6, MSG_REPLY_SET
    s32i    a5, a6, MSG_CALLER
14: SCHED_UNLOCK a8, a9
15: movi    a2, 0                       // :timeout
    movi    a3, 0
    movi    a4, 0
    movi    a5, 0
    retw
43: SCHED_UNLOCK a8, a9                 // the timer fired (CF_FIRED): it names the node no more
    mov     a10, a6
    call8   silica_rt_free_node
    j       15b
5:  movi    a5, 0
    s32i    a5, a7, ACB_WAIT_NODE
    SCHED_UNLOCK a8, a9
    mov     a10, a6                     // the timer lets go of the node before it goes back
    l32i    a11, a1, 24
    l32i    a12, a1, 28
    call8   silica_rt_call_timer_settle
    // the reply lies at the bottom of this frame's dynamic part (as silica_rt_actor_call)
    rur     a8, threadptr
    l32i    a9, a6, MSG_PARK_SP
    s32i    a9, a8, VRG_VSP
    l32i    a9, a6, MSG_PARK_FLOOR
    s32i    a9, a8, VRG_FLOOR
    l32i    a9, a6, MSG_PARK_CHUNK
    l32i    a5, a8, VRG_ACHUNK
    beq     a9, a5, 51f
    s32i    a9, a7, ACB_ACUR
    mov     a10, a9
    call8   silica_rt_aux_publish_chunk
51: l32i    a2, a6, MSG_REPLY
    l32i    a3, a6, MSG_REPLY + 4
    mov     a10, a6
    call8   silica_rt_free_node
    beqi    a4, 2, 9f
    movi    a4, 1                       // X1 = 1: replied
    movi    a5, 0
    retw
9:  // the target ended before replying: actor_not_found (§16.1.1), at once, not at the limit
    call8   silica_rt_actor_not_found   // never returns
    j       9b
8:  SCHED_UNLOCK a8, a9
    mov     a10, a6
    l32i    a11, a1, 24
    l32i    a12, a1, 28
    call8   silica_rt_call_timer_settle
    mov     a10, a6
    call8   silica_rt_node_release_payload
    mov     a10, a6
    call8   silica_rt_free_node
81: call8   silica_rt_actor_not_found   // an ended (or unknown) actor (§16.1.1); never returns
    j       81b
7:  SCHED_UNLOCK a8, a9
    mov     a10, a6
    l32i    a11, a1, 24
    l32i    a12, a1, 28
    call8   silica_rt_call_timer_settle
    mov     a10, a6
    call8   silica_rt_node_release_payload
    mov     a10, a6
    call8   silica_rt_free_node
71: call8   silica_rt_convention_mismatch   // never returns
    j       71b
    .size   silica_rt_actor_call_timed, . - silica_rt_actor_call_timed

// silica_rt_call_timer_settle(node, a3:a4 the timer's number; 0 none): the limit's timer lets go of
// the node. A timer still in the list is unlinked and freed (silica_rt_cancel_timer answers 0 for a
// call timer it finds); one that is no longer listed was taken by silica_rt_timers_fire, on the other
// core, and its fire clears CF_TIMER as its last touch of the node: a bounded wait, with no lock held.
    .align  4
    .type   silica_rt_call_timer_settle, @function
silica_rt_call_timer_settle:
    entry   a1, 32
    or      a8, a3, a4
    beqz    a8, 9f
    mov     a10, a3
    mov     a11, a4
    call8   silica_rt_cancel_timer
    beqz    a10, 9f
1:  memw
    l32i    a8, a2, MSG_CALL_FLAGS
    bbsi    a8, CF_TIMER_BIT, 1b
9:  retw
    .size   silica_rt_call_timer_settle, . - silica_rt_call_timer_settle

// silica_rt_call_timer_fired(node): a call_with_timeout limit's timer fired (silica_rt_timer_fire, from
// silica_rt_timers_fire with the timer lock released). Under the scheduler lock: no reply or death set
// yet -> CF_FIRED, and the caller (MSG_CALLER; 0 once it has ended) is woken to give up; then CF_TIMER
// is cleared, the last touch of the node (the caller may free it from then on). A node given up never
// reaches here: giving up needs CF_FIRED (a limit of 0 arms no timer).
    .align  4
    .type   silica_rt_call_timer_fired, @function
silica_rt_call_timer_fired:
    entry   a1, 32
    SCHED_LOCK a8, a9
    l32i    a3, a2, MSG_REPLY_SET
    bnez    a3, 1f
    l32i    a4, a2, MSG_CALL_FLAGS
    movi    a5, CF_FIRED
    or      a4, a4, a5
    s32i    a4, a2, MSG_CALL_FLAGS
    l32i    a10, a2, MSG_CALLER
    beqz    a10, 1f
    call8   silica_rt_wake
1:  l32i    a4, a2, MSG_CALL_FLAGS
    movi    a5, ~CF_TIMER
    and     a4, a4, a5
    memw
    s32i    a4, a2, MSG_CALL_FLAGS
    SCHED_UNLOCK a8, a9
    retw
    .size   silica_rt_call_timer_fired, . - silica_rt_call_timer_fired
