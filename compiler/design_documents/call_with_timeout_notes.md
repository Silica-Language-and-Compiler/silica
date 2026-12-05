# call_with_timeout implementation notes (branch call-with-timeout)

**Status 2026-12-05:** merged to main (PR #96). `call_with_timeout` works on all five targets (`5acf34150a`, 2026-12-02); trials `trials/call_with_timeout_addition` and `error_enforcement_addition/call_with_timeout_*`. The notes below are the working record kept while it was built.

Working notes for resuming. Spec: silica-specification.md §16.1.1.2, §22.14. Opus doing compiler
code (Fable out of credits); builds go through Haiku agents only.

## Design (decided)

Front end (shared):
- Type checker: `check_actor_call_with_timeout_builtin` beside `check_actor_call_builtin`
  (type_checker_expressions_actor_supervision_messaging.silica). Same target/E2238/E2240/message/AM
  rules as call(); timeout checked with `check_surface(t, "uint64")` exactly as send_after's delay;
  result type `(:reply, R) | :timeout`, R = behaviour reply type.
- Argument shape: call node inner = actor; right = pair(AM, message, pair("", timeout, dummy)).
  Message = actor_calls@actor_call_second_arg(expr); timeout = spawn_placement_expr(expr) (3rd arg).
- SIR: two prims, as send_after/timer_cast: inner `call_timed_prepare(target, message)` (int64;
  message copied into a mailbox buffer exactly as actor_call's, then `_silica_rt_call_timed_prepare`
  keeps target/message/bytes/block in a 32 B malloc'd record), outer `call_with_timeout(timeout,
  prepared)` typed with the bound sum type.
- Emitter (hosted): outer calls `_silica_rt_actor_call_timed(X0 = prepared, X1 = timeout_ms)` ->
  X0 = reply, X1 = 1 replied / 0 timed out; SP may be lowered onto a composite reply as for
  call(); the site always runs L_adopt, then builds the sum: on reply a 16 B frame block
  (L_dyn_alloc) [atom :reply, reply word], on timeout the atom :timeout.
- Boards (ESP32-S3_raw, STM32-L476RG_raw): implemented in each board runtime (superseding the
  earlier plan to reject it with E2220); see the "ESP32-S3_raw port" and "STM32-L476RG_raw port"
  sections.

Runtime (hosted, per port):
- Call record grows 176 -> 192 B: +176 claimed (replier is copying the reply into the caller's
  stack), +180 timer fired, +184 timed flag.
- Caller waits exactly as call() (carrier actor parks and yields its carrier; main / dangerous
  actor thread futex-waits). A timeout > 0 inserts a timer record into the existing timer service
  (record #56 = the call record, the timer's hold: record holders 3). Firing: under the record
  lock, if reply_set == 0 set fired and wake the caller (call_wrapper_wake); drop the timer's hold.
- Caller on wake, under the record lock: reply_set != 0 -> as call(); fired && !claimed ->
  abandon: reply_set = 3, drop its hold, return :timeout. fired && claimed -> keep waiting (the
  reply copy is in progress into this stack; it completes in bounded time).
- timeout 0: no timer; after enqueue the same check runs at once with "fired" true.
- Replier: _silica_rt_reply_place, before writing into the caller's stack, takes the record lock:
  reply_set 3 -> no copy (reply discarded, its data stays in the replier's frame/state/buffer and
  goes with them); else sets claimed. LBB1_reply_set with 3: no wake, only drops the replier's hold.
- Target death: signal_call_death with reply_set 3 frees the buffer and drops the hold (no wake);
  with 0 sets 2 as for call() -> caller raises actor_not_found.
- After reply/death the caller cancels its timer (cancel_timer path releases the timer's hold).

## Trial assumptions (from the Sonnet trial writer) -- matched by the design
1. `r: (:reply, int64) | :timeout <- call_with_timeout(a, msg, ms)`, arms `(:reply, v: int64)` / `:timeout`.
2. A caller blocked in call_with_timeout yields its carrier (it parks as call() does).
3. Cast-only target E2238, self() target E2240, int64 limit = send_after's mistyped-arg error.

## Progress
- [x] type checker  - [x] effect/module/ffi lists  - [x] SIR  - [~] Apple emitter + runtime (written 2026-12-02, not yet built)
- [ ] Linux aarch64  - [ ] Linux x86-64  - [ ] board rejection  - [ ] Haiku builds

Front end and SIR (2026-12-02):
- effect_checker_core: call_with_timeout beside call (true; (true, conc_list)).
- module_checker_core: in is_actor_spawn_intrinsic_for_export_surface beside call.
- ffi_taint_checker: is_call_reply covers it (the message, the call pair's inner, is checked as call's).
- actor_calls: is_actor_sir_builtin; build_call_timed_prepare_prim (int64, [concurrency, mailbox]) and
  build_call_with_timeout_prim(timeout, prepared, bound type).
- terms_actor_lowering: lower_call_with_timeout_expr, dispatched from lower_actor_builtin_expr; the
  limit is spawn_placement_expr (call.right.right.inner) lowered as uint64; |mv tags the prepare prim.
- sir_generator_core: both prims in is_actor_runtime_prim.
- Like call(), the outer prim's type comes from the binding's expected type (every trial binds it).

## Build requests / results
- 2026-12-02 Mac (Haiku): incremental build PASS (67 min, stale build dir). call_with_timeout_addition
  `make assembly` exit 0: every unit gets through the front end and SIR; the emitter writes
  `.error "unsupported int64 prim: call_timed_prepare"` and `.error "unsupported atom prim:
  call_with_timeout"` into each .sams (fails only at clang). The outer prim's sum type is classed by
  prims.silica's type dispatch as an atom option (reg_conventions@is_atom_option_type), so the emitter
  work must add both names to prims_actors' actor-prim list (prims_actors.silica ~line 203/210) so they
  are taken by name before that type dispatch.
- 2026-12-02 Linux x86-64 on manager@aalang.org (Haiku): ~/silica switched to call-with-timeout with
  this patch applied; clean build PASS (68 min, nice, JOBS=1; lowest available memory 2.3 GB). The
  suite's `make assembly` exit 0, as on the Mac (the .sams were not searched for .error lines).

## Apple emitter/runtime (2026-12-02, Opus; written, awaiting the first build)

### Deviations from "Design (decided)" / "Runtime (hosted, per port)"
1. **Timeout 0 is abandoned before the enqueue**, not "the same check with fired true after enqueue".
   Spec §16.1.1.2 and trial timeout_zero_returns_at_once require `:timeout` even for a fast target;
   a post-enqueue check could see a claimed or set reply. So the record's reply_set is 3 before it is
   enqueued; no timer is armed; the replier never copies (reply_place sees 3) and never wakes.
2. **The timer is armed before the enqueue** (after the record is built, before the target's lock).
   Arming may start the service thread (pthread_create) and calls calloc/locks: run after the enqueue
   it could reach below the published SP (acb SP - 1024), where the replier may already be writing.
   A timer that fires before the enqueue only sets fired; the post-enqueue check then gives up.
   Consequence: the dead-before-enqueue path (LBB4_dead_locked) of a timed record cancels its timer
   and drops the caller's and the replier's holds together (holders - 2) instead of freeing the record.
3. **The timer is cancelled by the outer wrapper after the acb returns**, i.e. with SP already lowered
   onto a composite reply (the same place _silica_rt_actor_call runs _silica_rt_acb_release), so the
   cancel's calls never run over the reply lying below the published SP.
4. The timer record is the ordinary 64 B timer record (prims_actors_timer_asm) with **#56 = the call
   record** (0 for a send_after timer) and #16 = the target's identity (so send_after's liveness check
   and cancel_timer work unchanged). _silica_rt_timer_fire / _silica_rt_timer_release branch on #56.
5. "fired" (+180) is only set by the timer; the wait loop's give-up test is `timed && fired && !claimed`.

### Call record (192 B; was 176) -- every port must mirror
- +0..+175 unchanged (+8 message, +16 needs_reply, +24 futex seq word, +40 buffer block, +48 parked
  carrier actor, +56 caller ACB, +72 lock, +136 reply_set, +144 reply, +152 published SP, +160 reply
  bytes, +168 holders).
- +176 w **claimed**: set to 1 under +72 by the replier (_silica_rt_reply_place) before it grows the
  caller's reservation or writes into its stack, only for a timed record and only if reply_set != 3.
- +180 w **fired**: set to 1 under +72 by the call timer when reply_set == 0.
- +184 w **timed**: 1 for a call_with_timeout record (set by the acb right after the record is built).
- reply_set 3 = the caller gave up (set under +72 by the caller, or before the enqueue for limit 0).
- holders +168: 2 (caller, replier), 3 when a timer record was armed. Each of caller, replier and timer
  lets go exactly once; whoever brings it to 0 frees the record (after unlocking).

### Timer record (64 B, unchanged size): #0 number, #8 deadline, #16 target identity, #24 message,
#32 buffer block, #40 heap index, #48 buffer bytes, **#56 the call record (call timers only)**.

### Lock order
The record's lock (+72) and the timer table's lock are never nested: the caller arms (send_after) and
cancels (cancel_timer) with nothing held; the service thread calls the fire hook with the table's lock
released. The replier takes +72 briefly inside reply_place (before LBB1 takes it for the reply).

### Runtime symbols added / changed (Apple: prims_actors_runtime_asm, _state_asm, _timer_asm)
- `_silica_rt_actor_call_acb` (changed): `mov x4, xzr` then local entry `Lacb_timed_entry` taking
  X4 = address of the caller's pair [timeout_ms, timer number out] (0 for call()); X23 keeps it until
  LBB4_8. calloc 192. After +56: if X4 != 0: +184 = 1; limit 0 -> reply_set 3; limit > 0 -> calloc a 64 B
  timer record (none: wait without a limit), #56 = record, #16 = [target ACB #408], holders = 3,
  `_silica_rt_send_after(limit, timer)`, number -> [X4 + 8]. Returns X3 = 1 replied/died, 0 gave up.
  New labels: LBB4_arm, LBB4_untimed, LBB4_dead_timed(_hold), LBB4_wait_park, LBB4_abandon, LBB4_timed_out.
  Wait loop (both the park re-entry LBB4_wait_start and the futex loop LBB4_7): reply_set != 0 -> LBB4_8;
  else timed && fired && !claimed -> LBB4_abandon (reply_set = 3, falls into LBB4_8); else wait.
  LBB4_8_held: reply_set 3 -> X0..X3 = 0 (LBB4_timed_out), frame popped normally.
- `LBB1_reply_set` (replier, changed): reply_set 3 -> skip the wake (new label LBB1_reply_hold), only
  the replier's hold goes.
- `_silica_rt_actor_signal_call_death` (changed): reply_set 3 (LBBsig_settled) -> free the buffer (+40,
  unless +32 owned), drop the replier's hold (LBBsig_hold), no wake. Other non-zero values unchanged.
- `_silica_rt_reply_place` (changed, state_asm): after the measure, for +184 != 0: lock +72; reply_set 3
  -> unlock, return the reply as given (no copy, Lrpl_abandoned); else +176 = 1, unlock (Lrpl_claimed).
- `_silica_rt_timer_fire` / `_silica_rt_timer_release` (changed, timer_asm): #56 != 0 ->
  `_silica_rt_call_timer_fired` / `_silica_rt_call_timer_drop`, then the timer record is freed.
- `_silica_rt_call_timer_fired(X0 = call record)` (new): lock +72; reply_set 0 -> +180 = 1 and
  `_silica_rt_call_wrapper_wake`; holders -= 1; unlock; free at 0.
- `_silica_rt_call_timer_drop(X0 = call record)` (new): lock; holders -= 1; unlock; free at 0.
- `_silica_rt_call_timed_prepare(X0 target ref, X1 message, X2 bytes, X3 block) -> X0` (new): 32 B
  record [target, message, bytes, block]; no memory -> _silica_rt_region_alloc_failed.
- `_silica_rt_actor_call_timed(X0 prepared, X1 timeout_ms) -> X0 reply, X1 1/0` (new): frees the prepared
  record, ref_hold, convention check (cast-only -> convention mismatch), `bl Lacb_timed_entry` with
  X4 = &[x29 #80] ([#80] limit, [#88] timer number), acb_release, cancel_timer(number) if non-zero, dead
  -> actor_not_found (block freed if never handed on), composite reply -> leave through X29 (SP stays
  lowered) exactly as _silica_rt_actor_call.

### Emitted code (prims_actors.silica)
Inner `call_timed_prepare(target, message)` (a message prim: listed in part3 actor_msg_binary, so
X11 = target, X10 = message; in term_message_copy mc_is_send_prim):
```
    <send_buffer_copy_asm: X10 = root, X12 = bytes, X13 = block>   ; as for actor_call
    MOV X0, X11
    MOV X1, X10
    MOV X2, X12 / XZR
    MOV X3, X13 / XZR
    BL _silica_rt_call_timed_prepare
    MOV <dest>, X0
```
Outer `call_with_timeout(timeout, prepared)` (generic binary actor prim: X9 = limit, parked across the
right operand, X10 = prepared):
```
    MOV X0, X10
    MOV X1, X9
    MOV X16, SP
    STR X16, [X29, #24]
    BL _silica_rt_actor_call_timed
    BL L_adopt
    CBZ X1, 8f
    MOV X2, X0
    MOV X16, #16
    BL L_dyn_alloc
    MOV X1, #<atom :reply>
    STR X1, [X16]
    STR X2, [X16, #8]
    MOV X0, X16
    B 9f
8:
    MOV X0, #<atom :timeout>
9:
    MOV <dest>, X0
```
The sum value is one word (term_case_patterns: an atom index, or a pointer to the tuple variant
[tag, element words]). atom_table collect_atoms_from_term interns :reply and :timeout for the prim.
Lists touched: prims_actors is_actor_prim (both), emit_prim_op_with_atoms (both), emit_prim_op (prepare),
term_emit_kind_compound_part3 actor_msg_binary (prepare), term_message_copy mc_is_send_prim (prepare),
atoms/atom_table (call_with_timeout).

### For the Linux ports
Mirror every item above in linux_aarch64 / linux_x86_64 (same offsets, same holders protocol, same lock
order); their futex/cv and carrier-park paths take the place of ___ulock / ctx_save. The x86-64 emitted
sequence needs its own L_adopt / L_dyn_alloc equivalents.

## Build requests (Apple emitter/runtime, round 1)
1. `cd /Users/yenrab/silica/compiler/src && make build INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0 SILICA_COMPILER=/Users/yenrab/silica/binaries/silica-compiler`
2. `make -C /Users/yenrab/silica/trials/call_with_timeout_addition integrate SILICA_COMPILER=/Users/yenrab/silica/compiler/build/apple_silicon_mac/silica-compiler`
3. Regression (same SILICA_COMPILER): `make -C .../trials/timers_addition integrate`, `actor_self_stop_addition`,
   `actors_addition`, `carriers_addition`, `supervisors_addition`, `actor_stacks_addition`,
   `watch_limit_caller_addition`.

## Round 1 results (2026-12-02) and fix
- Build PASS; regressions PASS (timers 14/14, actor_self_stop 5/5, actors 394/394, carriers 61/61,
  supervisors 149/149, actor_stacks 25/25, watch_limit_caller 5/5). call_with_timeout_addition: 2/7
  (target_ended_before_call, target_fails_while_waiting); the other 5 faulted in is_timeout(r1) at addr 0.
- Root cause (emitter, not the runtime): term_reg_spill@let_rhs_type_spills_across_io decides whether a
  let's value gets a callee-saved home (X19-X28) instead of the caller-saved RHS register. It covered sums
  written atom first (":" prefix) but not tuple-first or record-first sums, so `r1: (:reply, int64) |
  :timeout <- call_with_timeout(..)` stayed in X1, and the next print's syscall setup overwrote X1 before
  is_timeout(r1). Fix: reg_conventions@is_atom_option_type(type_name) -> true in that predicate. This also
  fixes any other let of such a sum (e.g. a call() whose reply type is `(:found, T) | :none`).
- Round 2 build requests: the same three steps as round 1.

## Linux AArch64 port (2026-12-02, Opus; written, awaiting the first build)

Mirrors "Apple emitter/runtime" (deviations 1-5, the 192 B call record, the timer record's #56, the
holders protocol, the lock order) and the round 1 term_reg_spill fix. The linux_aarch64 tree is line for
line the Apple one here (same ACB offsets: #408 identity, #432 convention, #440/#448/#272/#280 on the park
path; same call record layout; same timer record), so every Apple hunk went in at the same place.

### Files changed (all under compiler/src/emitter/linux_aarch64/)
- atoms/atom_table.silica: call_with_timeout interns :reply and :timeout.
- terms/prims/prims_actors.silica: is_actor_prim (both), emit_call_timed_prepare, emit_call_with_timeout,
  emit_prim_op_with_atoms (both), emit_prim_op (prepare). Emitted sequences identical to Apple's except
  the runtime symbols (silica_rt_call_timed_prepare, silica_rt_actor_call_timed).
- terms/term_emit_kind_compound_part3.silica: call_timed_prepare in actor_msg_binary.
- terms/term_message_copy.silica: call_timed_prepare in mc_is_send_prim.
- terms/term_reg_spill.silica: let_rhs_type_spills_across_io_table gives a tuple-first or record-first sum
  (reg_conventions@is_atom_option_type) a callee-saved home. linux_aarch64 had the same gap (its predicate
  was Apple's before the fix); reg_conventions@is_atom_option_type is identical in this tree.
- terms/prims/prims_actors_runtime_asm.silica: header comment (192 B, +176/+180/+184, reply_set 3);
  LBB1_reply_set / LBB1_reply_hold; silica_rt_actor_signal_call_death (LBBsig_settled, LBBsig_hold);
  silica_rt_actor_call_acb (Lacb_timed_entry, X23 = the pair, calloc 192, LBB4_arm, LBB4_untimed,
  LBB4_dead_timed(_hold), LBB4_wait_park, LBB4_abandon, LBB4_timed_out, X3 result).
- terms/prims/prims_actors_state_asm.silica: silica_rt_reply_place claims a timed record
  (Lrpl_abandoned, Lrpl_claimed).
- terms/prims/prims_actors_timer_asm.silica: header comment; silica_rt_timer_release / silica_rt_timer_fire
  branch on #56 (Ltr_message, Ltf_cast, Ltf_free); new silica_rt_call_timed_prepare,
  silica_rt_actor_call_timed, silica_rt_call_timer_fired / silica_rt_call_timer_drop (Lctf_go).

### Where the Linux code differs from Apple, and why
- Symbol names: no leading underscore (silica_rt_*, calloc, free), the ELF names the rest of this tree uses.
- Locks: _os_unfair_lock_lock/_unlock -> silica_rt_lock_lock/_unlock (linux_rt_shims_asm, a futex lock on
  the same 4 B word at +72). Same convention (caller-saved registers clobbered, callee-saved kept), so the
  register use around every lock call is Apple's unchanged.
- Comments inside the runtime text use `//` instead of `;` (GNU as for AArch64 ELF).
- No new runtime code takes a symbol's address (only bl/b to symbols), so no adrp/:lo12: forms were needed.
- Waiting: the futex wait (silica_rt_cv_wait on the record's +24) and the carrier park
  (silica_rt_ctx_save, silica_rt_carrier_loop_enter) are the existing Linux paths; the give-up tests sit in
  the same two places as on Apple. The timer service thread wakes the caller through
  silica_rt_call_wrapper_wake (prims_actors_carrier_asm: silica_rt_cv_signal and silica_rt_carrier_push),
  which reads no thread-local state, so calling it from the timer thread is like calling it from a replier
  on another carrier.
- Labels: prims_actors_stack_asm already has Lcwt_untimed and Lcwt_lock (Linux only); the new Lcwt_*
  labels have other names, and every other new label is unique in the tree. ELF keeps `L...` labels
  (no `.L`) as local symbols of the one runtime object; Lacb_timed_entry is reached by `bl` from
  prims_actors_timer_asm, which emit_actor_runtime_asm concatenates into the same runtime text, so it
  resolves without .globl, as on Apple.

### Unsure / to watch
- Lacb_timed_entry sits between `.cfi_startproc` and the prologue (as on Apple); the one `mov x4, xzr`
  before it does not change the CFA, and nothing in this tree emits `.size` for the acb.
- Any later Apple runtime fix must be repeated here at the same labels.

### Build request (the Mac cross compiler for linux_aarch64: runs on the Mac, emits linux_aarch64)
- `cd /Users/yenrab/silica/compiler/src && make build TARGET=linux_aarch64 INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0 SILICA_COMPILER=/Users/yenrab/silica/binaries/silica-compiler`
  -> compiler/build/linux_aarch64/silica-compiler. Then
  `make -C /Users/yenrab/silica/trials/call_with_timeout_addition assembly SILICA_COMPILER=/Users/yenrab/silica/compiler/build/linux_aarch64/silica-compiler`
  and search the .sams for `.error` lines.

## Linux x86-64 port (2026-12-02, Opus; written, awaiting the first build)

Mirrors "Apple emitter/runtime" (deviations 1-5, the 192 B call record with +176 claimed / +180 fired /
+184 timed, reply_set 3, holders 3 while a timer holds the record, the timer record's +56, the lock order)
and the round 1 term_reg_spill fix, in the x86-64 runtime's idiom: Intel syntax, `#` comments, SysV
arguments rdi rsi rdx rcx r8, the Silica result in rdi (a second word in rsi, a third in rdx, a fourth in
rcx), values live across calls kept in rbp frame slots, the futex lock shims (silica_rt_lock_lock/_unlock,
which touch only rax rcx rdx rsi r8-r11 and need no stack alignment). Same ACB offsets as Apple (#408
identity, #432 convention, #440/#448/#272/#280 on the park path); same timer record (+16 identity, +56 call
record).

### Files changed (all under compiler/src/emitter/linux_x86_64/)
- atoms/atom_table.silica: call_with_timeout interns :reply and :timeout.
- terms/prims/prims_actors.silica: is_actor_prim (both), emit_call_timed_prepare, emit_call_with_timeout,
  emit_prim_op_with_atoms (both), emit_prim_op (prepare).
- terms/term_emit_kind_compound_part3.silica: call_timed_prepare in actor_msg_binary.
- terms/term_message_copy.silica: call_timed_prepare in mc_is_send_prim.
- terms/term_reg_spill.silica: let_rhs_type_spills_across_io_table gives a tuple-first sum
  (reg_conventions@is_atom_option_type) a home. The x86 predicate had the same gap: its
  reg_conventions@is_tuple_type answers false for an atom option, and the ":" test only caught atom-first
  sums (record-first sums were already caught by the "{" test, as on Apple). Same one-line fix.
- terms/prims/prims_actors_runtime_asm.silica: header comment (192 B, reply_set 3, +176/+180/+184, holders 3,
  lock order); LBB1_reply_set skips the wake for 3 (LBB1_reply_hold); silica_rt_actor_signal_call_death
  (LBBsig_settled, LBBsig_hold); silica_rt_actor_call_acb (Lacb_timed_entry, calloc 192, LBB4_arm,
  LBB4_untimed, LBB4_dead_timed(_hold), LBB4_wait_park, LBB4_abandon, LBB4_timed_out, the rcx result).
- terms/prims/prims_actors_state_asm.silica: silica_rt_reply_place claims a timed record (Lrpl_abandoned,
  Lrpl_claimed).
- terms/prims/prims_actors_timer_asm.silica: header comment; silica_rt_timer_release / silica_rt_timer_fire
  branch on +56 (Ltr_message, Ltf_cast, Ltf_free); new silica_rt_call_timed_prepare,
  silica_rt_actor_call_timed, silica_rt_call_timer_fired / silica_rt_call_timer_drop (Lctf_go).
  prims_actors_runtime_asm_b / _c needed no change (acb_release, ref_hold, actor_not_found,
  convention_mismatch, cv_wait are used as they are).

### Where the x86-64 code differs from Apple, and why
- The acb's timed pair: Apple passes its address in X4 and keeps it in X23; here it comes in r8 (the fifth
  SysV argument; the global entry does `xor r8d, r8d` before Lacb_timed_entry) and is kept in the acb's
  frame at [rbp-80] (the frame was already 80 B with [rbp-80] unused). r8 is stored before
  silica_rt_report_escape_check, which is not relied on to keep it.
- The acb's fourth result (Apple X3: 1 replied or died, 0 gave up) is rcx. The acb's existing results
  are rdi (reply), rsi (dead), rdx (placed); rcx survives the LBB4_leave path (`mov rax, [rbp+8]; mov rbp,
  [rbp]; jmp rax`) as X3 survives Apple's.
- silica_rt_actor_call_timed returns rdi = the reply, rsi = 1 replied / 0 timed out (Apple X0/X1).
  Frame (80 B): [rbp-8] ACB, [rbp-16] message / reply, [rbp-24] dead flag, [rbp-32] bytes / placed flag,
  [rbp-40] the block while still its own to free, [rbp-48] the target reference, [rbp-64] timeout_ms and
  [rbp-56] the timer number (the pair; its address `lea r8, [rbp-64]` goes to the acb), [rbp-72] replied.
  The composite-reply exit is silica_rt_actor_call's (Lcallw_leave): leave through rbp, rsp kept lowered;
  acb_release and cancel_timer run with rsp already on the reply's 16-aligned bottom.
- Holder counts: LBB4_dead_timed_hold keeps the count across the unlock in [rbp-32] (Apple X22);
  call_timer_fired/_drop keep the record and the fired/drop flag in [rbp-8]/[rbp-16] (Apple X19/X20),
  the flag coming in eax from the two entry stubs.
- silica_rt_actor_signal_call_death already holds reply_set in ebx when it branches; LBBsig_settled tests
  ebx (Apple re-tests w8). rax still holds the record there, as on the existing path.
- silica_rt_reply_place: the node (the call record) is in [rbp-72] (Apple X21); the lock calls are direct
  (no realignment wrapper, which this function puts around tls_current_actor_get and stack_grow_to): the
  lock shims are leaves except for the futex syscall.
- Emitted call site: the pre-call rsp goes to [rbp - 16] as at every call site of this emitter
  (emit_actor_call_entry), and L_adopt / L_dyn_alloc are this emitter's prims_memory helpers. L_adopt
  changes only rax, r12, r13, xmm8, xmm9 (silica_rt_stack_room, when it is reached, keeps every register),
  so the reply (rdi) and the flag (rsi) survive it; L_dyn_alloc takes the size in rax and answers the block
  in rax, also keeping rdi/rsi/rdx. The reply word is moved to rdx (X2) before L_dyn_alloc, as on Apple.
- The left operand (the limit) is parked across the right operand (the prepare prim) by part3's park
  (`STR X9, [SP, #-16]!` ... reload ... `ADD SP, SP, #16` after the op). So the site runs with the park
  slot pushed: the recorded pre-call rsp includes it, L_adopt moves it below the adopted reply with the
  rest of the transient area, and the closing `add rsp, 16` pops it from there (the same as for a parked
  actor_call).

### Emitted code (VR names: X0 rdi, X1 rsi, X2 rdx, X3 rcx, X9 r10, X10 r11, X11-X13 frame slots)
Inner `call_timed_prepare(target, message)` (a message prim: X11 = target, X10 = message):
```
    <send_buffer_copy_asm: X10 = root, X12 = bytes, X13 = block>   ; as for actor_call
    mov rdi, <X11>
    mov rsi, r11
    mov rdx, <X12>  / xor (0)   ; cast_buffer_args_asm
    mov rcx, <X13>  / xor (0)
    call silica_rt_call_timed_prepare
    mov <dest>, rdi
```
Outer `call_with_timeout(timeout, prepared)` (X9 = limit, X10 = prepared):
```
    mov rdi, r11
    mov rsi, r10
    mov QWORD PTR [rbp - 16], rsp
    call silica_rt_actor_call_timed
    call L_adopt
    test rsi, rsi
    jz 8f
    mov rdx, rdi
    mov eax, 16
    call L_dyn_alloc
    mov QWORD PTR [rax], <atom :reply>
    mov QWORD PTR [rax + 8], rdx
    mov rdi, rax
    jmp 9f
8:
    mov rdi, <atom :timeout>
9:
    mov <dest>, rdi
```

### Unsure / to watch
- Lacb_timed_entry is a plain `L...` label (a local symbol of the one runtime object, like every LBB*
  label here) reached by `call` from prims_actors_timer_asm, which emit_actor_runtime_helpers
  concatenates into the same runtime text after the acb.
- The existing acb and signal_call_death use ebx without saving rbx; the new code does not add to that
  and does not depend on rbx.
- Any later Apple runtime fix must be repeated here at the same labels.

### Remote commands (manager@aalang.org, ~/silica on call-with-timeout)
1. `cd ~/silica/compiler/src && nice -n 15 make build TARGET=linux_x86_64 JOBS=1 INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0 SILICA_COMPILER=/home/manager/silica/binaries/silica-999929-linux-x86_64`
2. `make -C ~/silica/trials/call_with_timeout_addition integrate SILICA_COMPILER=/home/manager/silica/compiler/build/linux_x86_64/silica-compiler`
3. Regressions, same SILICA_COMPILER: timers_addition, actor_self_stop_addition, actors_addition,
   carriers_addition, supervisors_addition, actor_stacks_addition, watch_limit_caller_addition,
   case_addition, failure_reason_values_addition (each `make -C ~/silica/trials/<suite> integrate ...`).

### x86-64 round 1 result and round 2 fix (2026-12-02, design gap; affects every port)
- Result: build PASS; call_with_timeout_addition 6/7. Failing: call_from_actor_and_from_main, "actor to
  slow target": 70 (the late reply) instead of 0. Every main-thread timeout passed.
- Root cause (design, not the x86 park path): carriers are one per logical core and an actor goes to the
  next carrier in turn at spawn (prims_actors_carrier_asm, `core mod N`, else the next carrier). A parked
  actor resumes on the carrier it parked on (silica_rt_carrier_push uses #440). The trial spawns fast,
  slow, ae, asl in that order, so on a 2-core host slow and asl are on the SAME carrier. The timer fires at
  50 ms, sets fired and makes asl ready, but asl cannot run until slow's 500 ms busy dispatch ends. By
  then slow has replied: reply_place saw no give-up (reply_set 0), so it claimed and copied, and
  LBB1_reply_set set reply_set 1. When asl ran, reply_set != 0 came first, so the reply won although the
  limit had passed first. With many cores (the Mac) the two actors are on different carriers and the
  caller gives up in time. The x86 wake and the give-up test on park re-entry are correct; any port with
  fewer carriers than actors can hit this.
- Fix: the timer's firing decides the outcome. In silica_rt_call_timer_fired, under the record lock, when
  reply_set == 0: +180 = 1, and if +176 (claimed) == 0 then reply_set = 3, then the wake. A later reply is
  discarded (reply_place sees 3 and does not copy; LBB1_reply_set sees 3 and does not wake), a later target
  death frees the buffer without a wake (LBBsig_settled), and the caller returns :timeout when it runs
  (reply_set != 0 -> LBB4_8 -> LBB4_timed_out). If the record was claimed first, only fired is set and the
  caller waits for the copy as before. The caller's own give-up test (LBB4_abandon) stays as a fallback.
  Holder counts, lock order and the dead-before-enqueue path are unchanged (a timer that fires before the
  enqueue now sets reply_set 3 itself, the same state as limit 0).
- Done in linux_x86_64/terms/prims/prims_actors_timer_asm.silica (Lctf_go; new label Lctf_wake):
  ```
  	mov DWORD PTR [rax + 180], 1
  	cmp DWORD PTR [rax + 176], 0
  	jne Lctf_wake
  	mov DWORD PTR [rax + 136], 3
  Lctf_wake:
  	mov rdi, rax
  	call silica_rt_call_wrapper_wake
  ```
- NOT YET APPLIED (my edit of those trees was refused by the permission check; whoever has permission
  applies it): apple_silicon_mac and linux_aarch64 prims_actors_timer_asm.silica, in Lctf_go right after
  `str w9, [x19, #180]` and before `mov x0, x19` / `bl (_)silica_rt_call_wrapper_wake`:
  ```
  	ldr w9, [x19, #176]
  	cbnz w9, Lctf_wake
  	mov w9, #3
  	str w9, [x19, #136]
  Lctf_wake:
  ```
  (comment marker `;` on Apple, `//` on linux_aarch64; also update the routine's header comment to say
  "+180 = 1 (fired), reply_set 3 (given up) unless claimed (+176), and the caller is woken").
- Board ports (ESP32-S3_raw, STM32-L476RG_raw), when their runtime is written: the call timer's fire must
  do the same, under the record's lock: reply_set == 0 and not claimed -> reply_set 3 (given up) before the
  caller is made ready, so a reply on the caller's own core cannot overtake an expired limit.
- Round 2 requests: x86-64 remote: the build command and the call_with_timeout_addition integrate command
  above, then the regression suites. Mac (after the Apple edit is applied): `cd
  /Users/yenrab/silica/compiler/src && make build INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0
  SILICA_COMPILER=/Users/yenrab/silica/binaries/silica-compiler`, then `make -C
  /Users/yenrab/silica/trials/call_with_timeout_addition integrate
  SILICA_COMPILER=/Users/yenrab/silica/compiler/build/apple_silicon_mac/silica-compiler` and the same
  regression suites. Running the Mac trial with `SILICA_CARRIER_COUNT=1` in the environment would bring
  out the same case there (one carrier for all actors).

## STM32-L476RG_raw port (2026-12-02, Opus; written, awaiting the first build)

The board line of "Design (decided)" (reject on boards with E2220) is superseded: the prim is
implemented. The emitter side mirrors Apple's in this tree's idiom (AArch64 virtual registers through
arm_isa / arm_mem / arm_frame). The runtime mechanism is the board's own: one core, cooperative, no
threads, no locks, SysTick only counts. There is no 192 B call record and no holders count: the call
node (the 64 B message node, `MSG_*`) is the call record, as for call() on this board. It already
satisfies the "Board ports" item of the x86-64 round 2 section: the limit is decided before the caller
is made ready, and a reply can never overtake an expired limit (the replier itself checks the deadline).

### Files changed (all under compiler/src/emitter/STM32-L476RG_raw/)
- atoms/atom_table.silica: call_with_timeout interns :reply and :timeout.
- terms/prims/prims_actors.silica: is_actor_prim (both names), emit_call_timed_prepare,
  emit_call_with_timeout, emit_prim_op_with_atoms (both), emit_prim_op (prepare).
- terms/term_emit_kind_compound_part3.silica: call_timed_prepare in actor_msg_binary (X11 = target,
  X10 = message, as timer_cast).
- terms/term_message_copy.silica: call_timed_prepare in mc_is_send_prim.
- terms/term_reg_spill.silica: let_rhs_type_spills_across_io_table gives a tuple-first or record-first
  sum (reg_conventions@is_atom_option_type) a home. Same gap as Apple's round 1: this tree's
  reg_conventions@is_tuple_type answers false for an atom option and the ":" test only caught atom-first
  sums.
- board/runtime/rt_defs.h: `MSG_CALL_TIMER 32` (a call node's timer record; MSG_INGRESS_KIND, the same
  word, is only a notice's and is never read on a call node).
- board/runtime/rt_actors.S: `TMR_CALL 44` (the timer record's spare word); rt_call_common takes r1 = 0
  call() / 1 call_with_timeout (silica_rt_actor_call and _registered pass 0); the dispatch end
  (silica_rt_actor_main) and rt_complete_death call silica_rt_call_timed_check; rt_timer_fire branches
  on TMR_CALL; silica_rt_timers_purge skips call timers; new section "call_with_timeout" after
  silica_rt_timers_purge: silica_rt_call_timed_prepare, silica_rt_actor_call_timed, rt_call_timer_arm,
  rt_timer_insert, rt_timer_unlink, silica_rt_call_timer_cancel, silica_rt_call_timed_check.
  silica_rt_send_after and silica_rt_cancel_timer are unchanged.
- board/runtime/rt_state.S: silica_rt_reply_place calls silica_rt_call_timed_check before it writes
  anything into the caller's stack.
- board/runtime/rt_failure.S: the exit path of an actor that ends while it waits in a call also cancels
  that call's timer (silica_rt_call_timer_cancel).

### Emitted code
Inner `call_timed_prepare(target, message)`: `<send_buffer_copy_asm>`, X0 = X11, X1 = X10, X2 = X16 / 0,
X3 = X17 / 0, `bl silica_rt_call_timed_prepare`, dest = X0 (a 24 B heap record [target 8, message 8,
bytes 4, block 4]; no memory: the buffer goes back and the caller ends with (:explicit, :out_of_memory)).
Outer `call_with_timeout(timeout, prepared)` (X9 = limit, X10 = prepared):
```
    X0 = X10 ; X1 = X9
    precall_sp_save_asm                 ; [X29, #8] = SP
    bl silica_rt_actor_call_timed       ; X0 = reply, X1 = 1 replied / 0 timed out
    adopt_asm                           ; silica_rt_adopt keeps r0-r8 (X0, X1)
    cbz X1, 8f
    X2 = X0 ; dyn_alloc_asm(#16 -> X0)  ; keeps X1, X2
    X1 = #<atom :reply> ; str X1, [X0] ; str X2, [X0, #8] ; b 9f
8:  X0 = #<atom :timeout>
9:  dest = X0
```
Same sum representation as Apple: an atom index, or a pointer to [tag word, element word] in the frame's
dynamic part.

### Board mechanism
- silica_rt_actor_call_timed(X0 prepared, X1 limit) unpacks the prepared record into call()'s ENTRY_SAVE
  frame (message in X1's slot, bytes in X2's, block in X3 = TP + 0), frees it, keeps the limit in X0's
  slot, resolves the target and enters rt_call_common with r1 = 1. A dead or unknown target gives
  actor_not_found and a cast-only one a convention mismatch, exactly as call(), before anything is armed.
- Limit 0: the node is enqueued with MSG_CALLER = 0 (the board's existing "caller that ended" state: the
  target still serves the request, reply_place copies nothing, the dispatch end or the exit path frees
  the node and its buffer) and the caller answers :timeout at once, without waiting. Since nothing waits
  on such a request either, the caller then goes through rt_cast_backpressure as a cast does (gives the
  core away while the target has 16 requests queued, at most 200 ms), so a loop of zero-limit calls cannot
  fill the heap with nodes before the target runs. With a short queue it does not yield.
- Limit > 0: before the enqueue, rt_call_timer_arm takes a timer record (TMR_SIZE 48 B, zeroed): TMR_CALL =
  the node, TMR_DL = now_ms + limit + 1 (send_after's deadline rule, saturating), TMR_ID = all ones (a
  number no timer_ref holds, so cancel_timer never finds it), linked into the existing deadline-ordered
  timer list (rt_timer_insert); the node's MSG_CALL_TIMER = the record. Then the caller waits exactly as
  call() does (ACB_WAIT_NODE, ST_SUSPENDED, silica_rt_yield_to_sched).
- The decision. One core and no preemption: the target runs only while the caller has given the core
  away, a reply is always set at the target's dispatch end, and a target that busy-waits past the limit
  keeps the core (and the scheduler loop, where timers fire) until it returns. So "reply in time or
  :timeout" is decided once, by the first of these to reach the node:
  1. silica_rt_reply_place (a composite reply), before anything is written into the caller's stack;
  2. the dispatch end in silica_rt_actor_main (any reply), before MSG_REPLY_SET = 1;
  3. rt_complete_death (the target ended before replying), before MSG_REPLY_SET = 2;
  4. the call's timer (rt_timer_fire, from silica_rt_timers_fire in the scheduler loop) when the target
     has not answered by the deadline.
  Each calls silica_rt_call_timed_check(node): MSG_CALL_TIMER 0 (call(), or already decided) -> nothing.
  Else the record leaves the list and is freed, MSG_CALL_TIMER = 0, and now_ms is compared with the
  deadline. Before it: nothing more, the call goes on as call() (reply placed and delivered; an end gives
  actor_not_found at once). At or after it: MSG_CALLER = 0, the caller's ACB_WAIT_NODE = 0, the caller is
  woken; the node is now the target's exactly like a dead caller's node, so a late reply is never placed
  in any stack and reaches no mailbox and no later call (each call has its own node).
- The caller on every wake: ACB_WAIT_NODE == 0 -> :timeout (X0 = 0, X1 = 0; SP and the floor as parked,
  nothing was placed; the node is not touched again). Else MSG_REPLY_SET == 0 -> wait again (a mailbox
  cast also wakes a suspended actor). Else silica_rt_call_timer_cancel (a timer still pending after an
  in-time end) and call()'s reply path; X1 = 1 for a reply; reply set 2 -> actor_not_found. call() never
  sees ACB_WAIT_NODE cleared while it runs (only an ending actor's exit path clears it otherwise, and that
  context never resumes), so the extra test does not change call().
- Resources in every path: the prepared record is freed at the start of silica_rt_actor_call_timed; the
  timer record by the deciding silica_rt_call_timed_check, or by silica_rt_call_timer_cancel (the caller
  stops waiting after an in-time end, or the caller itself ends while waiting: rt_failure.S); the node and
  buffer by the caller after a reply or end in time (as call()), or by the target's dispatch end or exit
  path after a timeout (as for a dead caller). silica_rt_timers_purge (an ended target's timers) skips call
  timers, which name no target.
- Interrupt safety: nothing here runs in an interrupt; SysTick only increments silica_rt_ticks_ms (read
  with silica_rt_now_ms's torn-read loop), so no masking is needed, as everywhere in this runtime. The
  timer list is touched only from thread context (the caller, the target, the scheduler loop).

### Deviations from the hosted ports
1. Decided at the target's yield points, not by a concurrent timer: a target that holds the core past the
   limit cannot be interrupted, so the caller learns :timeout when that target returns or ends (its reply
   or end is then late and discarded), not at the limit itself. The result is the spec's (reply within
   timeout_ms of the enqueue -> reply, otherwise :timeout; an end within the limit -> actor_not_found,
   after it -> :timeout); only the moment the caller resumes differs. A reply set before the deadline is
   delivered even if the caller resumes after it. While the target is not running (queued behind others,
   or itself suspended), the timer fires within about 1 ms of the deadline (the scheduler's wfi wakes on
   every tick).
2. No memory for the 48 B timer record ends the caller with (:explicit, :out_of_memory), the board's rule
   for a sender that cannot get its node; the hosted ports wait without a limit instead.
3. A zero-limit call goes through cast back-pressure (above); the hosted ports have none.
4. A reply that comes after the deadline is always discarded, also when the caller has not run since; the
   hosted round 2 fix reaches the same result through the timer's firing.

### For the trials (board adaptation)
- Timer resolution: SysTick 1 ms; a deadline is now + limit + 1 ms. In QEMU SysTick follows the host
  clock (board/QEMU.md).
- The busy-wait targets (burn(2000000) batches between clock reads) are much slower on an 80 MHz
  Cortex-M4 than on the hosts: one batch may well take longer than 100 ms, so a "100 ms" or "500 ms"
  target takes at least one batch per request. Results do not change (the limits are 5 and 50 ms; 2000 ms
  only against fast targets), but many_timeouts_no_stale_delivery phase 2 (20 slow requests, then the
  count request and the final call) may take tens of seconds; BOARD_TRIAL_TIMEOUT is 300 s.
- many_timeouts_no_stale_delivery: `timeouts` is a non-tail recursion 200 deep in main, which runs on
  main's fixed 6 KiB machine stack and 2 KiB auxiliary stack (board/README.md, memory map). 200 frames may
  not fit (a main stack fault, status 70). If they do not, the trial needs a board form (shallower
  recursion, or fewer phase 1 calls with a `<trial>.STM32-L476RG_raw.scout`) or a skip line with that
  reason. Phase 1's 200 zero-limit requests themselves are bounded by the back-pressure (at most 16 queued
  nodes of 64 B).
- target_ended_before_call / target_fails_while_waiting: the caller's actor_not_found and the failure
  reports go through the board's normal failure path (rt_failure.S) and the FailureReporter, as for call()
  in actors_addition; the multiset comparison applies unchanged.
- timeout_zero_returns_at_once: on the board the slow target has not run at all when the zero-limit
  caller resumes (it was only enqueued).
- call_from_actor_and_from_main: main waits exactly as for call() on this board; the actor-to-slow-target
  case gives :timeout (decided at the slow target's dispatch end), the case the x86-64 round 1 missed.
- Apart from the main-stack depth risk above, nothing in the suite looks unsuitable for the board.

### Build and compile commands (Mac)
1. `cd /Users/yenrab/silica/compiler/src && make build TARGET=STM32-L476RG_raw INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0`
   (SILICA_COMPILER defaults to binaries/silica-compiler for the board targets) ->
   compiler/build/STM32-L476RG_raw/silica-compiler.
2. `make -C /Users/yenrab/silica/trials/call_with_timeout_addition assembly SILICA_TARGET_PROMPT=0 SILICA_COMPILER=/Users/yenrab/silica/compiler/build/STM32-L476RG_raw/silica-compiler`,
   then search the .sams for `.error` lines (none expected for call_timed_prepare / call_with_timeout).
   It overwrites the suite's host .sams with board ones: run it in a copy of the suite, or rerun the host
   `make assembly` afterwards.
3. The changed runtime sources assemble on their own with the image builder's flags:
   `for f in rt_actors rt_state rt_failure; do arm-none-eabi-gcc -c -mcpu=cortex-m4 -mthumb -mfpu=fpv4-sp-d16 -mfloat-abi=softfp -I/Users/yenrab/silica/compiler/src/emitter/STM32-L476RG_raw/board/runtime /Users/yenrab/silica/compiler/src/emitter/STM32-L476RG_raw/board/runtime/$f.S -o $SCRATCH/$f.o; done`
4. Suite on the board target (emulator or board, trials/targets/README.md), then the call() and timer
   regressions there: actors_addition, timers_addition, failure_reason_values_addition, supervisors_addition.

### Unsure / to watch
- rt_call_common's register roles change once the wait starts (r5 = the timed flag, r7 = the reply set);
  every later use was checked, but the function is shared with call() and call_registered.
- The zero-limit back-pressure may yield main or an actor once the target has 16 queued requests; the
  target then runs earlier than on the hosts (results unchanged).
- The ESP32-S3 runtime is named as this board's reference; its call_with_timeout port is written
  separately. The observable results above should match it; a fix to the shared semantics there should be
  checked here.

## ESP32-S3_raw port (2026-12-02, Opus)

Implements the builtin on the ESP32-S3 bare-metal target. The earlier plan to reject it on boards
(E2220, "Design (decided)") is superseded for this target: nothing in this tree rejected it.

### Files changed (all under compiler/src/emitter/ESP32-S3_raw/)
- atoms/atom_table.silica: call_with_timeout interns :reply and :timeout.
- terms/prims/prims_actors.silica: is_actor_prim (both names); new emit_call_timed_prepare and
  emit_call_with_timeout; emit_prim_op_with_atoms (both); emit_prim_op (prepare).
- terms/term_emit_kind_compound_part3.silica: call_timed_prepare in actor_msg_binary (X11 = target).
- terms/term_message_copy.silica: call_timed_prepare in mc_is_send_prim (the message buffer copy).
- terms/term_reg_spill.silica: let_rhs_type_spills_across_io_table gives a tuple-first sum
  (reg_conventions@is_atom_option_type) a callee-saved home. This tree had the same gap as Apple:
  its reg_conventions@is_tuple_type answers false for an atom option, and only the ":" and "{" tests
  caught atom-first and record-first sums.
- board/runtime/rt_actors.S: the runtime (below).

### Emitted code (virtual registers; xt_* helpers turn each line into Xtensa)
Inner `call_timed_prepare(target, message)`: as timer_cast / actor_call:
```
    <send_buffer_copy_asm>            ; X16 = bytes, X17 = block (none for an inline message)
    MOV X0, X11 ; MOV X1, X10 ; MOV X2, X16|#0 ; MOV X3, X17|#0
    CALL8 silica_rt_call_timed_prepare
    MOV <dest>, X0
```
Outer `call_with_timeout(limit, prepared)` (X9 = limit, parked across the right operand; X10 = prepared):
```
    MOV X0, X10 ; MOV X1, X9
    precall_sp_save_asm               ; [X29, #8] = SP
    CALL8 silica_rt_actor_call_timed  ; X0 = reply, X1 = 1 replied / 0 timed out
    adopt_asm                         ; always (SP stays when nothing was placed)
    CBZ X1, 8f
    dyn_alloc_asm(#16, X16)           ; keeps X0-X2
    MOVI X2, <atom :reply> ; STR X2, [X16, #0] ; STR X0, [X16, #8] ; MOV X0, X16 ; B 9f
8:  MOVI X0, <atom :timeout>
9:  MOV <dest>, X0
```
The value is one word: an atom index, or a pointer to the 16-byte tuple variant [tag, reply] (one
8-byte slot per element, prims_tuple). Local labels 8/9 (the helpers use 1-3 and 90-99).

### Board mechanism (rt_actors.S, "Calls with a time limit" at the end of the file)
The board has no call record: a call is a mailbox node (MSG_*), the caller suspends (ST_SUSPENDED,
silica_rt_yield_to_sched) and is woken by silica_rt_wake under the one scheduler lock (SCHED_LOCK);
timers are a deadline-ordered list fired by every core's scheduler loop at a pass (dispatch boundary or
idle pass: silica_rt_timers_fire), never by an interrupt. The port keeps that model:
- Node: MSG_CALL_FLAGS at +32 (the word of MSG_INGRESS_KIND, which only ingress and exit-notice nodes
  read; zero for call()). CF_TIMED 1, CF_CLAIMED 2, CF_FIRED 4, CF_TIMER 8. MSG_REPLY_SET gains
  REPLY_ABANDONED = 3 (the caller gave up).
- Timer record: TMR_CALL at +44 (TMR_SIZE stays 48) = the node of a call limit, 0 for send_after.
  silica_rt_timer_prepare zeroes it; silica_rt_send_after skips the target liveness check for it;
  silica_rt_cancel_timer answers :cancelled (0) for one it finds whatever the target;
  silica_rt_timer_fire calls silica_rt_call_timer_fired for it and frees the record (no cast).
- silica_rt_call_timed_prepare(X0 target, X1 message, X2 bytes, X3 block) -> 24-byte heap record
  [target 8, message 8, bytes 4, block 4]; no memory -> the block goes back, silica_rt_alloc_failed.
- silica_rt_actor_call_timed(X0 record, X1 limit): frees the record, builds the node as
  silica_rt_actor_call, CF_TIMED.
  - limit 0: MSG_REPLY_SET = 3 before the node can be seen, MSG_CALLER stays 0, no timer, no
    suspension: after the enqueue the caller returns :timeout and never touches the node again.
  - limit > 0: MSG_CALLER = me, the parked SP/floor/chunk published (as call), a timer record armed
    BEFORE the enqueue (TMR_CALL = node, CF_TIMER set, silica_rt_send_after; number kept). Under the
    enqueue's lock: if CF_FIRED is already set (the limit passed before the node could be seen) it goes
    straight to the check; else ACB_WAIT_NODE, ST_SUSPENDED, unlock, yield.
  - Check, under the lock, at every resumption: CF_FIRED and not CF_CLAIMED -> give up (:timeout):
    with MSG_REPLY_SET 0, set 3 and MSG_CALLER = 0 (the node is the target's from now on); with a
    reply or death already set (it came after the fire), drop it and free the node itself. Otherwise
    a reply or death set -> as call() (reply: SP/floor/chunk from the node; death: actor_not_found at
    once); otherwise suspend again.
  - Before the node goes back on a reply or a death (and on the dead-target / cast-only paths, which
    raise as call() does), silica_rt_call_timer_settle: silica_rt_cancel_timer(number); :cancelled ->
    done; not listed -> silica_rt_timers_fire has taken it and its fire runs on the other core, so the
    caller spins (memw) until CF_TIMER clears. A core's scheduler loop never runs while one of its
    contexts runs, so the fire cannot be on the caller's own core and the wait is bounded.
- silica_rt_call_timer_fired(node), from silica_rt_timer_fire with the timer lock released: under the
  scheduler lock, MSG_REPLY_SET 0 -> CF_FIRED, silica_rt_wake(MSG_CALLER) if non-zero; then clear
  CF_TIMER (its last touch of the node). Giving up needs CF_FIRED, so a fire never meets a node given up.
- Replier: silica_rt_reply_claim_caller also sets CF_CLAIMED (under the lock, with MSG_PLACING); it
  answers 0 for a node given up (MSG_CALLER 0), so silica_rt_reply_place copies nothing into a caller
  that moved on. silica_rt_actor_main's dispatch end: MSG_REPLY_SET 3 -> free the node (no wake).
- Target death: silica_rt_complete_death_locked with MSG_REPLY_SET 3 frees the node (both callers have
  released its payload and unlinked it).
- A message given up stays queued: the target still serves it (the trials count it), the reply is
  dropped where it lies (the replier's frames).
- Resources in every path: the prepared record (freed at entry), the node (caller on reply/death/
  late-result timeout and on the dead/cast-only paths; target on a give-up), the timer record (freed by
  its fire or by cancel_timer), the message buffer (target's dispatch, or node_release_payload).
- Locks: the scheduler lock and the timer lock are never nested (arm and cancel run with nothing held,
  the fire with the timer lock released). free_node under the scheduler lock is the existing order.
- Interrupts: none involved; everything is cooperative contexts and the two cores' scheduler loops.

### Deviation from the hosted semantics (one)
Hosted: when the timer fires but a reply is set before the caller looks, the caller takes the reply.
Board: the fire decides. CF_FIRED is set only when no reply or death was set at the fire (under the
same lock as the reply), and a caller that finds CF_FIRED gives up even if a scalar reply or a death
was set later. Reason: no dispatch is preempted here, so a caller sharing a core with a slow target
cannot run until that target's dispatch ends, by which time the reply is set; with the hosted rule a
50 ms limit against a 500 ms target on the caller's core would answer the reply. Exception: a
composite reply that the replier claimed (CF_CLAIMED: it was being copied into the caller's stack)
before the caller resumed is taken, as on the hosts (the copy may have appended an auxiliary chunk the
caller must adopt).

### Trial notes (for adapting trials/call_with_timeout_addition to ESP32-S3_raw)
- Timer resolution: deadlines are in 16 MHz system-timer ticks; a timer fires at the first scheduler
  pass of either core after its deadline: within microseconds when a core is idle (bare metal spins),
  else at the next dispatch boundary of either core. A limit is never early.
- Placement: spawn without a core goes round robin from core 0 (main is on core 0): the first spawn
  shares main's core, the second goes to core 1, and so on. A slow (busy-waiting) target on the
  caller's core blocks the caller until its dispatch ends; the result is still :timeout for a scalar
  reply (the other core's idle loop fires the timer), but the caller resumes only after the target's
  dispatch, so measured waits (timeout_zero_returns_at_once measures) are only meaningful when the
  slow target is on the other core (spawn with a core argument, or order the spawns).
- With one core (BOARD_ASFLAGS=-DNCORES_RUN=1) a timer can fire only at a dispatch boundary of that
  core: a slow target's dispatch always ends (and sets its reply) first, so a slow target answers the
  reply instead of :timeout. The trials assume two cores (the default).
- Busy-wait cost: the trials' burn(2000000, 0) batches are slower on the 240 MHz LX7 than on a host;
  limits and spins are relative to monotonic_time, so results do not change, only the run time.
- Memory: each call_with_timeout holds a 64-byte node until served plus a 48-byte timer record for a
  non-zero limit; many_timeouts_no_stale_delivery's 200 zero-limit calls can queue 200 nodes (12.8 KB)
  if the target lags; int64 messages carry no buffer. That fits the board heap.
- Failure reports print the hosts' banner on the console (see actors_addition/*.ESP32-S3_raw.scout:
  actor_id / supervisor_acb print as 0x0 and agent_type_atom as 0 there; the suites' multiset compare
  folds pointers and atoms). The call_stack names come from the board's own walk; compare with an
  existing board golden of a call that raised actor_not_found before writing a `.ESP32-S3_raw.scout`.
- No trial needs anything the board lacks (no files, no stdin, no host time).

### Unsure / to watch
- rt_actors.S branch distances: the new bbci/bbsi (8-bit range) targets are within a few dozen bytes.
- silica_rt_actor_main's drop path for a node with no behaviour to run (a supervisor without a
  behaviour) frees a call node its caller still waits on; that was already so for call(), and the type
  checker keeps calls away from such targets. A timed caller there would read the freed node.
- A caller killed while it waits (kill_abnormal / remove_actor) leaks its node, as call() does; its
  timer still fires safely (MSG_CALLER is 0, nothing is woken).

### Build request (Mac cross compiler that emits ESP32-S3_raw)
1. `cd /Users/yenrab/silica/compiler/src && make build TARGET=ESP32-S3_raw INSTALL_SELFHOST=0 SILICA_TARGET_PROMPT=0 SILICA_COMPILER=/Users/yenrab/silica/binaries/silica-compiler`
   -> compiler/build/ESP32-S3_raw/silica-compiler.
2. `make -C /Users/yenrab/silica/trials/call_with_timeout_addition assembly SILICA_COMPILER=/Users/yenrab/silica/compiler/build/ESP32-S3_raw/silica-compiler`
   and search the .sams for `.error` lines (`grep -l '\.error' /Users/yenrab/silica/trials/call_with_timeout_addition/*.sams`).
3. The runtime is not part of the compiler: it is assembled by the image builder. To assemble it alone:
   `/Users/yenrab/silica/compiler/src/emitter/ESP32-S3_raw/board/tools/build_image.sh -r <scratch dir> --prepare`.
4. Board run (Haiku, console-only): `cd /Users/yenrab/silica/trials && make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=call_with_timeout_addition SILICA_COMPILER=/Users/yenrab/silica/compiler/build/ESP32-S3_raw/silica-compiler`,
   plus the regressions timers_addition, actors_addition, actor_self_stop_addition, supervisors_addition.

## Timer settles the outcome: applied to Apple and Linux AArch64 (2026-12-02)
The x86-64 round 2 fix ("x86-64 round 1 result and round 2 fix" above) is now also in
apple_silicon_mac and linux_aarch64 prims_actors_timer_asm.silica, in Lctf_go after the store of
+180: `ldr w9, [x19, #176]; cbnz w9, Lctf_wake; mov w9, #3; str w9, [x19, #136]; Lctf_wake:`, with
the routine's header comment updated. Every port now decides a call's outcome at the moment its
timer fires (reply not yet claimed -> given up), so a caller sharing a carrier with a busy target
returns :timeout.
