# compile_defects_tuple_equality_rejected_addition

`==` and `!=` on tuples and on records are compile errors today (E2003, type mismatch), so the native
Thumb-2 emitter (slice 4 of the native board emitter) has no aggregate equality to implement. These two single-file trials pin that
down: if the language later accepts `a == b` on aggregates, they fail and the decision is made on purpose
(compare contents or identity; see `../native_emitter_actors_addition/README.md`, open question).

- `tuple_equality_rejected`: `a == b` on two `(int64, int64)` parameters.
- `record_equality_rejected`: `a == b` on two `{ x: int64, y: int64 }` parameters.

Each is compiled alone and compared with its `.golden_fail`, which is the compiler's real output.
Run: `make -C compile_defects_tuple_equality_rejected_addition integrate SILICA_COMPILER=<compiler>` from `trials/`.
