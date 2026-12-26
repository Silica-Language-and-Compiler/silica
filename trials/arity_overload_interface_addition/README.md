# arity_overload_interface_addition

A module may define functions with the same name and different parameter counts. A qualified call
`module@g(...)` from another module is resolved from the callee's parsed declarations or, when the callee
was not parsed, from the export blocks of its `.iface`. This suite covers the `.iface` path.

The compiler parses all units in one process when `silica.config` lists 32 or fewer. Past 32 it compiles
one unit per process and parses only the used modules that have no usable `.iface`. The Makefile therefore
generates 30 padding units (`arity_pad_NN.silica`, not committed) and checks in the compiler output that
the process which parsed the caller did not parse the library.

| Trial | Covers | Expect |
|---|---|---|
| `product_call_arity_overload_interface` | `arity_overload_interface_lib@g(1, 2) * 10 + arity_overload_interface_lib@g((1, 2))` = 3 * 10 + 12, with `g/1` and `g/2` found in the library's `.iface` | prints 42, exit 0 |

The `.scout` was derived by hand. No assembly goldens (`.ascomp`) are recorded yet, so the suite fails
with `TRIAL_CHECK_ASCOMP=1` until they are.
