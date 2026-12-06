# compile_defects_tail_loop_evacuation_chunk_addition

Stack cost of a self tail call whose argument is a freshly built list node, on the two boards (found 2026-12-05).
Inside an actor, `build(n - 1, cons_int(n, acc))` took one whole auxiliary stack chunk per iteration, so a
200-element build exhausted the heap and the actor ended with `out_of_memory`. The runtime now evacuates the new
node in place, so the loop costs no extra chunk.

- `tail_build_list_in_actor`: a reply actor builds a 200-element list with the tail-recursive `build`, then answers
  its length (message 1) or its sum (any other message). Main checks 200 and 20100, then runs 20 more rounds of the
  sum call and counts the rounds that answer 20100. The source and the `.scout` are the same on every target.
- No `.ascomp` goldens yet: the compiler with the fix has not been built. The `.scout` is derived by hand and is
  not yet confirmed by a run.

## Covered and open cases

Boards (ESP32-S3_raw, STM32-L476RG_raw) keep list chunks that existed before the call when the elements are plain
scalars, and copy only the new part. Followed values are not covered yet.

- Fixed: list of `int64` (`tail_build_list_in_actor`).
- Open defect (still quadratic on both boards, the builder ends with `out_of_memory`; hosts pass):
  - `tail_build_string_list_in_actor`: 200 strings of 1, 2 or 3 bytes by `n % 3`; total bytes 66 + 134 + 201 = 401.
  - `tail_build_record_list_in_actor`: 200 records `{ id: n, weight: n * 2 }`; sum of id + weight = 3 * 20100 = 60300.
  - `tail_build_nested_list_in_actor`: 100 inner lists `[n, n + 1, n + 2]`; sum = 3 * 5050 + 300 = 15450.

  Each is listed in `trials/targets/ESP32-S3_raw.skip` and `STM32-L476RG_raw.skip` with a reason beginning
  `defect (open):`; remove the line when the runtime gap is closed. Their `.scout` files are derived by hand and
  are not confirmed by a run.
