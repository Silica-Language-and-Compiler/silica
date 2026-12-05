# spawn_exhaustion_addition

Board-only trial (`ESP32-S3_raw`, `STM32-L476RG_raw`): a spawner whose heap runs out while it installs a child's
first state ends with `(:explicit, :out_of_memory)` and the half-built child (control block, state chunks copied
so far) goes back to the heap. `spawn_out_of_memory_returns_memory` runs ten rounds; each round a spawner
fills the heap with children whose state is a 1,792-byte string until a spawn fails; a later round must spawn
about as many children as the one before (relative; counts are not printed on success).

Sizes: state chunks double (first 2,048 bytes, then 4,096, then 8,192 as the cap; each with a 16-byte chunk
header and a heap header of 16 bytes on the Nucleo, 8 on the ESP32-S3). A child holding the 1,792-byte string
needs a second chunk and costs about 224 + 2,080 + 4,128 = 6.4 KB; an actor with a small state (under about
1,500 bytes) costs 2.3 KB. The half-built child that leaked before the fix (the failure at the child's second
chunk) is the control block plus the first chunk, 2.3 KB. The Nucleo's general heap (SRAM1 arena) is 24,080
bytes in all (actor stacks live in another arena). The spawner holds the string in its state (6.4 KB), the
driver and the reporter 2.3 KB each: about 24.0 - 2.3 - 2.3 - 6.4 = 13 KB are left, so two children fit and the
third fails at its control block or first chunk (estimates, not measured). Round 1 needs one child; round 2 at
least six sevenths of round 1's count (7 * k2 >= 6 * k1; measured on the ESP32-S3: 15 then 13, 47 then 43); from round 3 at least round 2's count
(exactly when it is 3 or less, else less 1). A leaked half-built child per round makes a later round spawn
fewer children, or aborts the program (status 71) when the heap ended at a control block or first chunk.

Why the trial is built the way it is (ESP32-S3, where actor stack chunks come from the same heap; on the Nucleo
they come from a separate arena). The driver once ended with `(:explicit, :out_of_memory)` right after the
spawner ended, so nothing was printed and main waited for ever. A runtime rule, not a defect: with
`:keep_last_message` an actor keeps only the stack its last message used; the driver's last message was `:go`
(little stack), and when the `:down` arrived the heap was still full of parked children, so the dispatch that
prints the line could not get a new stack chunk of about 4 KB. Therefore: (1) the driver is spawned with
`stack_policy(0, :keep_high_water)` (it keeps the most stack it has ever used); (2) it warms up its printing path
once in `:init`, building and discarding the longest line it can ever produce (the failing form of the round line), so its stack
already covers every later dispatch; (3) the spawner holds the 1,792-byte string in its state (the driver builds it
in its `:go` dispatch and passes it in the spawner's initial state; the driver's own state does not hold it): the
spawner's state chain (about 6.4 KB) and stack chunks go back when it ends, before the driver runs (one core), so
the release chain's first child finds room for its first stack chunks (about 4 KB + 0.7 KB).

The `:down` reaches the driver by construction: the spawner first casts itself 24 small messages, which its
end gives back to the heap before its `:down` and failure report are allocated. Covered: a `:down` from an
actor that has memory to give back (a half-built child's chunks, queued casts). Not covered: a `:down` from an
actor with nothing to give back (the heap ran out at the control block, first chunk or a cast's mailbox node)
on a heap full of other actors' memory; it can be dropped, and that is a design decision still pending.

All actors of the trial (reporter, driver, spawner, children) run on core 0 (given as the spawn's core argument), so on both boards no actor runs
while another one's end is in progress. A debug run on the two-core ESP32-S3 showed why: the driver, on the other
core, got the spawner's `:down` before the spawner's memory (state chain, stack chunks) was back, and an allocation
of its own dispatch failed, ending the driver with `(:explicit, :out_of_memory)`. The cross-core case (a watcher on
the other core acting on a `:down` before the ended actor's memory is back) is not covered here and is an open
decision. With one core the driver runs only when the spawner gives the core away: at the cast back-pressure (16
messages queued for the driver; about 23 children fit on the ESP32-S3, the 17th cast is where the spawner first
waits) and at its end.

The hosted runtimes have no equivalent failure: a child's state goes into its own mapped reservation
(`_silica_rt_state_install`), which can fail only with `(:explicit, :state_too_large)`, and the general heap is the
machine's memory. `TRIAL_TARGETS` lists the two boards, so whole-tree host runs skip the suite.

The program has no watchdogs (timers that would end it with a message when a round stalls): the Nucleo's code
lives in the same RAM as its heap, and the extra functions left less than the 16 KiB heap floor, so it no longer
linked. A stalled round now runs into the harness's own timeout.

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=spawn_exhaustion_addition` from `trials/` (or
`STM32-L476RG_raw`).
