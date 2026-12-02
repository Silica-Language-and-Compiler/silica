# call_with_timeout implementation notes (branch call-with-timeout)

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
- Boards (ESP32-S3_raw, STM32-L476RG_raw): rejected at compile time (E2220 via
  unsupported_prim_reason) -- FOLLOW-UP: board runtime.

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
- [ ] type checker  - [ ] effect/module/ffi lists  - [ ] SIR  - [ ] Apple emitter + runtime
- [ ] Linux aarch64  - [ ] Linux x86-64  - [ ] board rejection  - [ ] Haiku builds

## Build requests / results
(none yet)
