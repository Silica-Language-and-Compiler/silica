# loop_homes_addition

Trials for loop homes on the boards' VR path: a self-tail-call loop whose parameters are scalar words or flat records / tuples
(every field one scalar word) and whose result is a scalar keeps each such parameter in a fixed "home" in the frame. The restart
copies each next argument into its home and drops the turn's dynamic memory, so a loop of millions of turns runs in constant
stack and heap (before, the loop depended on the per-turn reclaim). Parameters that are not flat (a nested record), or homes that
total more than 256 bytes, fall back to the reclaim. Each trial prints its values one per line and exits 0; every trial runs on
every target (hosts, ESP32-S3, Nucleo), so the turn counts are the same everywhere.

## Trials

1. `record_param_1m_turns`: `{ a: int64, b: int64 }` rebuilt each turn, 1,000,000 turns. Expected 500000500000.
2. `tuple_param_1m_turns`: the same with `(int64, int64)`. Expected 500000500000.
3. `two_records_exchanged_1001_turns`: two record parameters passed to each other (staging path), plus a variant that rebuilds one. Expected 31, 13, 5541.
4. `three_tuples_rotated_3m_turns`: three tuples rotated for 3,000,001 turns. Expected 231.
5. `unchanged_record_and_counter_1m_turns`: a record passed on unchanged beside a counter, 1,000,000 turns. Expected 3000000.
6. `float_and_record_1000_turns`: a float64 parameter beside a float record. Expected 375.0.
7. `atom_field_and_atom_sum_param_1m_turns`: an atom sum as a record field and as a parameter, 1,000,001 turns. Expected 500501001.
8. `record_from_call_1m_turns`: the next record comes from a call, 1,000,000 turns. Expected 3000000.
9. `homes_limit_256_and_over_limit`: four 64-byte records (exactly 256 bytes of homes) and five (over the limit, falls back). Expected 21324813, 2132435415.
10. `nested_record_10k_turns`: a nested record (not flat, no homes), 10,000 turns. Expected 30000.
11. `record_param_in_actor_1m_turns`: trial 1's loop inside an actor behaviour. Expected 500000500100.
