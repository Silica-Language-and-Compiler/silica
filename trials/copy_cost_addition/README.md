# copy_cost_addition

Host trials that the cost of copying actor state and stack chunks, with the clearing of spec 12.4.4, stays within a
stated bound (`TRIAL_TARGETS`: host only). Lee asked for copy-cost trials on 2026-12-07 (follow-up decision 12 after
clear-on-release, PR #103). No earlier proposal names the trials; they follow chunk 15 design 4.4 (the whole-state
fallback copy, peak about twice the state, decision 28; cost reported, decision 19), the SD-41 amendment (a
dispatch end's scratch must not ratchet) and the hosted chained chunks design (clearing touches what a message used).

Every trial prints only deterministic text: counts, and `true` for each bound that holds. No measured time reaches
the golden. Each bound is generous (a regression guard, 20 to 100 times the expected cost), so a loaded machine
passes and a runtime defect (a creep, a quadratic walk, a clear of the whole kept area) fails.

| Trial | Proves | Bound |
| --- | --- | --- |
| `state_copy_unproven_memory_flat` | 20,200 whole-state copies of a 32 KiB state leave committed memory flat | committed <= 8 x 32,768 + 1 MiB; committed after 20,200 <= committed after 200 + 64 KiB; `.max_rss_mb` 64 |
| `state_copy_time_within_bound` | the copy and its clearing cost per dispatch | <= 312,144 ns per call (8 ns per state byte + 50 us) |
| `state_copy_time_linear_in_state` | the copy is linear in the state (4 KiB against 64 KiB) | T(64 KiB) <= 64 x T(4 KiB) + 100 us per call |
| `stack_chunks_release_on_return_time_within_bound` | claim, frames and release clearing of a 20,000-frame chunk chain; the actor holds nothing afterwards | <= 20 ms per message; committed 0, retained 0 |
| `stack_chunks_kept_boundary_clear_independent_of_high_water` | a message boundary under `:keep_high_water` clears what the message touched, not the kept high water | T(kept, deep once) <= 8 x T(fresh) + 50 us per call |

Status: the trials have been run. On the hosts (apple_silicon_mac, linux_aarch64, linux_x86_64) all five pass in the 2026-12-07 full run, so the outputs and bounds are confirmed there.
The boards are skipped. Both `targets/ESP32-S3_raw.skip` and `targets/STM32-L476RG_raw.skip` carry a `copy_cost_addition` line. The 32-64 KiB states, the 20,000-frame 4 MiB chain and the host nanosecond limits do not fit a board heap. On the boards three trials end `:out_of_memory`, one exceeds the time bound and one does not exit.

Run: `make -C copy_cost_addition integrate` (host), or `make integrate TRIAL_SUITES=copy_cost_addition` from `trials/`.
