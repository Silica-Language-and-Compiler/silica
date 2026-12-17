# compile_defects_ambiguous_float_width_addition

An untyped float literal (or literal-only arithmetic, optionally parenthesised) as the first argument of a module-qualified trait call whose implementations cover two or more float widths is E2021 (sect3.4.12). `lib/ScaledBothFloats.silica` is a copy of `traits_addition/traits/ScaledBothFloats.silica` (float32 and float64 impls), linked into each trial's temporary directory by the Makefile. The positive case (a typed float64 binding selects the float64 impl) is `traits_addition/trait_call_float_literal_both_widths`.

Expected message: `ambiguous float width: ScaledBothFloats@twice has float32 and float64 implementations; give the argument a typed binding`

The `.golden_fail` files are PENDING: derive them from real compiler output once the compiler with E2021 is built.
