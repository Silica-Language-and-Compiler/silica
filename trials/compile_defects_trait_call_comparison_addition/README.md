# compile_defects_trait_call_comparison_addition (INTEGRATE_PENDING)

In a trait module, a provided method whose body compares two trait-typed calls directly,
`Shape@area(s) > Shape@area(other)`, compiles but the emitted `.sams` contains `.error "unsupported prim type: "`,
so assembly fails. Binding both calls first (`x: int64 <- Shape@area(s); y: int64 <- Shape@area(other); x > y`) works.

- `trait_call_comparison`: `Shape.silica` is the trait with the direct comparison in `is_larger_than`; `main` builds two
  strips of length 7 and -4 and prints their areas and whether the first is larger.
  `.scout`: `21` (area of length 7), `0` (negative length clamps to 0), `1` (21 > 0). Taken from the run of the bind-first variant.

See `../compile_defects_case_512_arms_addition/README.md` for the INTEGRATE_PENDING convention.
