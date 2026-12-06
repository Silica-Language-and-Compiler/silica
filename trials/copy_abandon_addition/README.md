# copy_abandon_addition

Host trials of an actor ended from inside a copy or a frame move (hosted targets only, `TRIAL_TARGETS`).
The two copy trials are leak detectors: their pass/fail is the peak memory ceiling (`<trial>.max_rss_mb`, run against
a compiler that has the runtime fix that releases a copy's destination when the actor is ended inside the copy); their
golden is target independent and only proves that nothing hung and every end had an expected reason.

- `copy_abandon_sender_ended_inside_copy`: 80,000 senders, each with a lowered reservation (262,144) and a chain of 300
  cells built once at the top. The sender reaches the cap with its own frames (`burn(n, ...)`, a non-tail recursion n
  deep) and casts the chain, wrapped in 48 nested by-value pairs, to a sink. Sender i uses `n = burn_base() + i % 256`
  with `burn_base()` = 1760 (n = 1760 .. 2015, one source for all hosts). Measured D, the deepest sending n: Apple silicon
  macOS 1816, linux_x86_64 1936, linux_aarch64 not measured (probably near the Mac's). The window in which the measuring
  walk passes and the copying walk is refused is 7 to 8 values just above D (n = 1817 .. 1823 on Apple silicon); the
  sweep reaches at least 48 below the Mac's D and 70 above the x86-64 window. Only about 8 of 256 senders land in it,
  hence 80,000 rounds. A sender that sent ends with `stop_self(:normal)`; the
  others are ended with `(:explicit, :reservation_exceeded)`. Golden: `ends with another reason: 0`, `some sends
  delivered: yes`, `some sends refused: yes`, `messages equal normal ends: yes`, `done`, 0.
  Proves: no sender or driver can hang; every end is `:normal` or `:reservation_exceeded`; every delivered message came
  from a sender that ended normally; with the ceiling, the memory of the refused-in-copy senders (about 8 KB each on
  the Mac) is returned. Does not prove: that any sender was ended inside the copy on a target whose D lies outside
  the 256 values of the sweep (the golden still passes there; recalibrate `burn_base()`, see the header), or which of
  `refused` ends were in the measure, in burn or in the copy (only the memory tells).
- `copy_abandon_spawn_state_ended_inside_copy`: the same with the chain as the initial state of a spawned child
  (measured D: Apple silicon macOS 1814 (window n = 1815 .. 1822), linux_x86_64 1934, linux_aarch64 not measured; same sweep n = 1760 .. 2015; about 17 KB per refused spawner; 40,000 spawners). The child, when it runs,
  casts `:born` to the sink and ends normally. Golden: the same lines with `spawns` and `children born equal normal
  ends`. Proves and does not prove the same as above, for the state copy and the half-built child.
- `growth_refused_after_callee_chunk`: a cap sweep (512 KiB to 2 MiB, 32 KiB steps) in which a worker returns a large
  list to its caller after a callee took a later chunk; every worker replies or ends with `:reservation_exceeded`, and
  the process never ends with status 70. The golden has no page-dependent count. Nothing in it can wait for ever (the
  driver advances at a reply or a DOWN). `list_len()` and the sweep are per target. Proves: the refusal after a callee's
  chunk was unmapped is an orderly end. Does not prove: that no memory is left behind (no ceiling).

Why the shape is a tuple chain wrapped in pairs and not a record: the intended cell
`(int64, { next: ref?(L, normal, rec) })` is rejected by the checker (E2010, "alloc_rec element type must be a
recursive tuple"), so the copy-versus-measure stack difference comes from 16 bytes per enclosing by-value pair (48 of
them; 64 does not run). Measured with the compiler built before the runtime fix: peak RSS grows with the number of
rounds (see the commit notes of the trial rework), a flat run stays near 3 MB.

Run: `make -C copy_abandon_addition integrate` (host), or `make integrate TRIAL_SUITES=copy_abandon_addition` from `trials/`.
