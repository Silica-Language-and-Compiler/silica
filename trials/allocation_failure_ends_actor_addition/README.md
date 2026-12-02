# allocation_failure_ends_actor_addition

Board-only trials (`ESP32-S3_raw`, `STM32-L476RG_raw`): an allocation failure that used to abort the whole
program (exit status 71, a heap-exhausted line) now ends the calling actor with `(:explicit, :out_of_memory)`
and the program goes on.

| trial | converted site | how the heap runs out at that allocation |
| --- | --- | --- |
| `cast_out_of_memory_ends_sender` | message node in `cast` | sender queues 16 casts per dispatch to a sink that takes one per turn; four rounds, count kept |
| `spawn_out_of_memory_ends_spawner` | control block of a spawn | spawner spawns 16 never-run scalar-state children per dispatch |
| `send_after_out_of_memory_ends_caller` | timer record in `send_after` | caller arms 16 ten-minute timers per dispatch |
| `out_of_memory_report_written_to_console` | failure report of an actor with nothing to give back | filler arms 16 ten-minute timers per dispatch; scalar state, no :down, so no block is left for the report |

`cast_out_of_memory_ends_sender` also covers the runtime emptying its free lists into the heap when the heap has
no block: the dying sender's queued casts (64-byte nodes; 72 B with the heap header on the ESP32-S3, 80 B on the
Nucleo) went to the node free list, which never gave them back to the heap, so the `:down` block and the failure
report found no memory (hang on the Nucleo, status 71 on the ESP32-S3).

`out_of_memory_report_written_to_console` also covers the exit path when the heap has no block for the failure report: the runtime writes the report text to the console itself and the program goes on ("done", status 0; the reporter's line must not appear). The old ESP32-S3 runtime aborted there (heap-exhausted line, status 71). An `ender` actor arms an 8-second timer before the fill; its firing uses the message node the filler's served cast gave back, so it needs no heap. The report text and the actor_id (2) are the same on both boards.

Each loop is made of dispatches (a self-cast), not recursion, so the failing allocation is the converted one and
not stack growth. Not covered (not deterministic here): the message node of `call` (the caller blocks, so the heap
cannot be filled from the same actor), the release log of a shrinking state, a supervisor's child-table row, and the
first stack chunks of an actor's first dispatch (the heap left after any ender is larger than the chunk).

Run: `make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES=allocation_failure_ends_actor_addition` from `trials/` (or
`STM32-L476RG_raw`).
