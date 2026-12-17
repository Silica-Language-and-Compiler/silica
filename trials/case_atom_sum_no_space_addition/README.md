# case_atom_sum_no_space_addition

Hunts a suspected miscompile (not a known one): in the emitters' general path, `emit_case_pattern_check` may treat a case scrutinee whose
type is spelled `:none|...` WITHOUT a space after `:none` as an optional reference. It would then emit no check for any atom arm other than
`:none`, so the first such arm always matches (`x: :none|:other|:third` with `:third` would take the `:other` arm). The spaced spelling
`:none | :other | :third` should be unaffected. If the parser or checker normalises the spelling, every trial simply passes.

Every trial prints a value that differs when a wrong arm is taken; each `.scout` is derived by hand (last line is the exit status 0).

- `case_atom3_param_no_space`, `case_atom4_binding_no_space`, `case_atom3_record_field_no_space`, `case_atom4_tuple_element_no_space`:
  the sum as a parameter, a binding, a record field, a tuple element.
- `case_atom3_actor_state_no_space`, `case_atom3_actor_message_no_space`: the sum as actor state and as the message.
- `case_atom4_arm_orders_no_space`: `:none` arm first, last, middle; the matching arm last.
- `case_atom4_catch_all_no_space`: `_: atom` catch-all, with and without a `:none` arm.
- `case_atom_tuple_variant_no_space`, `case_atom_record_variant_no_space`: `:none|(:some, int64)`, `:none|:skip|(:some, int64)`,
  `:none|{ n: int64 }`, `:none|:skip|{ n: int64 }`, including `:skip` before `:none`.
- `case_atom4_tail_loop_no_space`: a case inside a tail loop counting each atom over 14 items (2, 4, 6, 2).
- Controls with the spaced spelling: `case_atom4_arm_orders_spaced_control`, `case_atom_tuple_variant_spaced_control`.

No TRIAL_TARGETS file, so the suite runs on every target. Goldens (.ascomp) are not included; generate them with the refresh scripts.
