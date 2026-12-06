# compile_defects_tuple_base_frame_slot_addition

A code-generation defect on the AArch64 hosts. The callee-saved home chain has nine registers (X19..X27; X28 is
reserved). Binding a tuple of three or more elements from a variable, when nine homes are already live, gave the
hidden tuple binding a frame-slot home. Two emitter sites then wrote `MOV X12, [X29, #-N]` (invalid assembly), and the
frame size still assumed ten registers, so the last spill slot could overlap the saved X19/X20 pair and return a wrong
X19 to the caller.

- `tuple_destructure_past_ninth_home`: `decide` (8 params) binds a 4-tuple from `four(p5)` and destructures it with a
  wildcard; `outer` keeps a value live across the call. Expected `42036`, `42026`, `done`.
- `nested_tuple_proj_past_ninth_home`: the same skeleton with a nested tuple projected in two steps. Expected `42042`,
  `42026`, `done`.

Both programs have the same value on every target; the defect only shows on the AArch64 hosts.

## Status

- The programs and the `.scout` files come from the compiler author's draft and are derived by hand; none has been run
  (unconfirmed). There are no `.ascomp` goldens.
- The runner must confirm that the shape reproduces the defect: the AArch64 `.sams` for `decide` must contain
  `LDR X12, [X29, #-` (the tenth home reached a frame slot). If it does not, the shape needs the compiler author's
  alternative (a `ref?` parameter, an arm binding of a ref, `read_ref` in a mem sequence, mirroring the standard
  library's `wbt_set` balance functions). The runner reports that back; the trial writer does not guess a different shape.
