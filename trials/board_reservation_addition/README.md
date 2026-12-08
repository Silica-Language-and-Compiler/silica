# board_reservation_addition

Board-sized variants of the lowered-reservation trials in `actor_stacks_addition` (spec §15.1.2.2). The originals use `stack_policy(262144, ...)`, so a board heap (the Nucleo has about 58 KB free) runs out before the cap is reached and the actor ends `:out_of_memory`, which is correct by the spec. These variants use caps of 256 to 16,384 bytes, reached long before any heap runs out, and print nothing target-specific (no addresses), so the hosts and both boards share one golden. A cap of 16,384 is a whole number of pages on every host. Goldens were derived by hand from the spec (`INTEGRATE_PENDING`).

| Trial | Original | Shows |
| --- | --- | --- |
| `large_frame_lowered_reservation_reached` | `large_frame_size_check_lowered_reservation` | a 160-binding function recursing 200 deep under a 16,384-byte cap ends the actor with `:reservation_exceeded` |
| `reason_atoms_spelled_by_program` | `stack_reason_atoms_spelled_by_program` | a program that spells the four stack failure atoms still reads `:reservation_exceeded` from the DOWN of a capped actor (cap 16,384, 5,000 deep); `reserved` reads the cap, usage reads zero afterwards |
| `lowered_reservation_exhausted_then_default_works` | `stack_lowered_reservation_exhausted` | a capped actor ends `:reservation_exceeded`, its usage returns to zero, and a fresh default-policy actor recurses 200 deep afterwards |
| `cap_below_first_chunk_ends_at_first_dispatch` | `stack_cap_below_first_chunk_ends_at_first_dispatch` | a 256-byte cap, below the first chunk's room on every target, ends the actor at its first dispatch before any user code runs (no `worker ran` line). The ESP32-S3 runtime enforces this; the Nucleo does not yet |

Run: `make integrate TRIAL_TARGET=<target> TRIAL_SUITES=board_reservation_addition` from `trials/`.
