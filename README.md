# Tuple fixes on this branch (extractable)

This section describes five fixes (four to tuple handling, one to functions of the same name) that live on the `formal_verification` branch. Each is written so it can be lifted into the main compiler without the rest of the branch's formal verification work ("Stage 3": the rule codes E2022 to E2027, `rule_message`, the rule-named diagnostic texts, the E2104 taint change, the region checker texts). The fixes are in the working tree and are not yet committed. All paths are under `compiler/src`. A hunk-by-hunk check is `git diff HEAD -- <file>`; the other hunks in the same files belong to Stage 3 and are named below so they can be left behind.

The rule behind fixes 1 to 4 is spec §4.2.2 (formal verification spec §4.1): a tuple type is `(T1, ..., Tn)` with a fixed shape and is never flattened or regrouped. `(int64, (int64, int64))` is a pair whose second element is a pair; `(int64, int64, int64)` is a triple; a literal fits exactly one of them.

Fix 1 comes first. Fix 3 needs fix 1's parser mark. Fix 2, fix 4 and fix 5 are independent (fix 5 is separate code; see its dependencies).

## Fix 1: tuple literals are checked level by level (element counts), with a parser mark

**Defect.** The checker accepted a literal of the wrong shape and regrouped the expected type to fit it.

```silica
p: (int64, (int64, int64)) <- (1, 2, 3);          // before: accepted. after: E2022 (count)
q: (int64, int64, int64)   <- (1, (2, 3));        // before: accepted. after: E2022
r: (int64, int64, int64)   <- ((1, 2), 3);        // before: accepted. after: E2022
s: ((int64, int64), int64, int64) <- ((1, 2), 3, 4);  // before: REJECTED (wrongly). after: accepted
t: (int64, (int64, int64)) <- (1, (2, 3));        // accepted before and after
```

**Root cause.** The parser builds `(1, 2, 3)` and `(1, (2, 3))` as the same tree (kind 9 { 1, kind 9 { 2, 3 } }). `check_tuple_literal_inline_plain` could not tell a literal that continues from a literal written as an element, so it checked "first element, then the rest" and regrouped the rest of the type to fit the right node (and split the type at its last comma when the first element was a tuple literal).

**Change.**
- `parser/constraint_extract_expr_lits.silica`, `extract_tuple_elements_tail`: the kind-9 node that continues a literal now has value `","` (it was `""`). A tuple literal written as an element, built in `extract_parenthesized_tail`, keeps `""`. Every tree rebuilder copies `value`, so the mark survives later passes. The hunk is one constructor argument plus a comment.
- `type_checker/expressions/type_checker_expressions_tuples.silica`, `check_tuple_literal_inline_plain`: the type is always split at its first top-level comma. The first element is checked against the first element type. The right node and the remaining types must then agree: a continuation node with more than one type left is checked against the tuple of the remaining types; a non-continuation node with exactly one type left is checked against that type; any other pairing is a count error at the right node's location. New private `tuple_literal_continues` (kind 9 and value `","`). `tuple_find_last_top_level_comma` and `tc_tuple_find_last_top_level_comma_from` are deleted (no other user).
- `type_checker/type_checker_recursive_tuples.silica`: new exported `product_intro_count_error/2` (and its export line).

**Dependencies.** Inside `check_tuple_literal_inline_plain` the Stage 3 hunks are the calls to `product_intro_shape_error` and `product_intro_element_error`, which only wrap texts. Leave them out when extracting: keep main's original E2005 "tuple literal requires tuple type, got <T>" calls (sect4.2.2) and return `first_result` and `second_result` unchanged. `product_intro_count_error` calls `type_check_err` through `rule_message` and emits E2022; neither exists in main. Without Stage 3, write it as `type_check_err("E2005", location, concat("tuple literal element count differs from the declared tuple type ", expected), "sect4.2.2")`, the text the `train_tuples_*` goldens already use for too-long literals. If main has no such sentence, use main's "tuple literal requires tuple type, got <T>" with `<T>` the tuple type at the level where the counts part. Only the code and text change; the line and column are the right node's, as before.

**Effect on programs and goldens.** A program that relied on regrouping stops compiling; a legal `((a, b), c, d)` against `((A, B), C, D)` starts compiling. One trial relied on it: `trials/tuples_addition/creation_tuple_in_tuple.silica` bound `(int16, (float64, string), string)` to `((1, (2.0, "world 😱")), " fdaewq5432k 😱")`, a pair for a triple. It is corrected to `(1, (2.0, "world 😱"), " fdaewq5432k 😱")` (the only trial text changed for this fix). Expected-failure goldens move from the element's own text to the count text: the 56 `train_tuples_*` in `trials/error_enforcement_addition` plus `trials/formal_verification_products_errors_addition/product_intro_arity_mismatch` that said "tuple literal requires tuple type, got <T>" (list: `/private/tmp/claude-501/s/494204194395/scratchpad/stage3/fix1_changed_arity_goldens.txt`; scratchpad file, may be cleared). A literal with fewer elements than its type used to report the element's own E2001/E2003 and now reports the count error; these cannot be found by grep, so compare `cur_fail` after a run. Risk: any pass that reads `value` of a kind-9 node generically would see `","`. None was found, but this is the first thing to check if a non-tuple suite fails.

**Trials.** `trials/formal_verification_products_errors_addition/product_intro_flattened_triple` (`(1, 2, 3)` for `(int64, (int64, int64))`, count error; its header comment still names the "requires tuple type" text and should say the count text); `trials/formal_verification_products_addition/product_intro_nested_pair_accepted` (`(1, (2, 3))` accepted, prints 123); the `train_tuples_nested_*` family; `tuples_addition/creation_tuple_in_tuple` (the corrected literal). The inputs `((1, 2), 3)` against a triple (reject), `((1, 2), 3, 4)` against `((int64, int64), int64, int64)` (accept) and `(1, t)` with a tuple-typed `t` against a longer type are not covered by a trial of their own.

## Fix 2: a bare `rec` in a tuple-pattern annotation is checked

**Defect.** `rec` as the annotation of an element of a decomposition pattern was silently dropped.

```silica
w: (int64, ref?(L, normal, rec)) <- read_ref(t);
(v: int64, _: rec) <- w     // before: compiled (element took the right side's ref?(...) type)
                            // after: rejected, "rec is valid only inside tuple types, got rec"
```

**Root cause.** In the parser, `is_type_keyword` lists the `rec` keyword but `kind_to_type_name_inner` had no name for it and returned `""`. The pattern reader `extract_tuple_decompose_type_inline` records `kind_to_type_name(kind)` as the annotation, and an empty annotation means "untyped element": the existing `pattern_annotations_rec_bound` skips it and `fill_empty_binding_types_from_rhs` gives the element the right side's type. The discard name `_` is not involved; `(v: int64, n: rec)` behaved the same.

**Change.** `parser/parser_tuples.silica`, `kind_to_type_name_inner`: return `"rec"` for `lexer_token_kind@token_kind_rec_keyword()` (the `false -> ""` arm becomes `false -> case token_kind == lexer_token_kind@token_kind_rec_keyword() of { true -> "rec"; false -> "" }`). Nothing else changes: the annotation now reaches the existing `pattern_annotations_rec_bound` / `validate_rec_bound` path. The same line also fixes `extract_type_head_from_slots` (a lone type keyword as a whole type). The other copy, `constraint_extract_slots@kind_to_type_name`, is not touched.

**Dependencies.** None on fixes 1 and 3. The diagnostic is whatever `validate_rec_bound` already says for an unbound `rec`; on main that is E2010 "rec is valid only inside tuple types, got rec" (E2024 with the rule text on this branch, a Stage 3 change). The lone-`rec` annotation gets the "unbound" text, not the "only as the element of ref?(...) or ref(...)" text, because a pattern's parentheses are not a tuple type.

**Effect.** Only programs that wrote `rec` as a pattern annotation change, and they were already wrong. No golden other than the new trial moves.

**Trial.** `trials/formal_verification_recursive_types_errors_addition/rec_formation_bare_tuple_pattern`. Not covered: `fn f(n: rec)` as a lone parameter type (expected to be a parse error, unverified). The same hole exists for `device_actor_ref` in `parser_tuples@kind_to_type_name_inner` and is not fixed.

## Fix 3: inference no longer flattens nested literals (type checker, SIR, convention descriptor)

**Defect.** An unannotated `(1, (2, 3))` was inferred as the triple `(int64,int64,int64)`, in the type checker and in the SIR generator, so a nested literal in an untyped position was laid out as flat words.

```silica
(a: int64, q: (int64, int64)) <- (1, (2, 3));      // before: E2023-style mismatch. after: accepted
(a: int64, b: int64, c: int64) <- (1, (2, 3));     // before: compiled. after: rejected
cast(sink, (:put, (4, 2)));                        // before: three flat words sent to a behaviour that
                                                   //   reads a pair (word 1 is a pointer). after: nested
```

**Root cause.** The inference walked every kind-9 right child as more elements of the same literal. Fix 1's mark tells a continuation from a nested literal, but the inference ignored it. The emitters lay out an untyped `tuple_make` chain one word per link, so `tuple_make(a, tuple_make(b, c))` means both `(a, b, c)` and `(a, (b, c))`.

**Change.**
- `type_checker/expressions/type_checker_tuple_decompose_helpers.silica`: `infer_tuple_chain_elems` walks the right child through new `infer_tuple_chain_rest`, which continues only on a node with kind 9 and value `","` and otherwise infers the child as the last element.
- `sir_generator/terms/terms_helpers.silica`: the same rule in `sir_infer_tuple_chain` and new `sir_infer_tuple_chain_rest`. `tuple_formal_fixes_arity` takes a third parameter; its caller `expected_or_inferred_call_arg_type` passes new `tuple_literal_ends_in_tuple(expr)` (helpers `tuple_chain_ends_in_tuple`, `element_is_tuple_literal`, export `tuple_literal_ends_in_tuple/1`). The old arity comparison recognised call arguments that take the callee's formal only because the inference was wrong; this keeps exactly that set, so working calls do not change.
- `sir_generator/terms/terms_tuple_lowering.silica`: new `tuple_literal_lowering_type` and `tuple_type_text_is_whole`; `expr_to_sir_tuple_inline` computes `variant_type` through them, so an untyped literal whose last element is a tuple literal is lowered with its inferred type and every emitter uses its typed path. No emitter file changes. If the inference cannot type an element, the literal stays untyped and flat as before.
- `type_checker/type_checker_cast_convention.silica`, `cc_walk_tuple`: `is_link` also requires `first or node.value == ","`, so `(a, (b, c))` is described `(d0,(d1,d2))`, matching a `/t1/t0` projection of its type.
- Optional cleanup in `sir_generator/terms/tuple_decompose.silica`: the dead, wrong `expr_type_of` (an unused third inference) and its helpers `sir_env_lookup_type_name` and `tuple_needs_parens` and the export line are deleted. Not needed for the fix.

**Dependencies.** Needs fix 1's parser mark (`","` value) and nothing else; fixes 1 and 3 must be extracted together or in that order, and the type checker and SIR halves of fix 3 must go together (fixing only one turns a compile error into a wrong layout). In `type_checker_tuple_decompose_helpers.silica` the hunks that are Stage 3 and stay behind: the E2010 to E2024 comment and the `product_elim_mismatch_error` call in `pattern_types_match_rhs`. Without Stage 3 the mismatch stays main's E2005 "tuple decomposition pattern type ... does not match RHS type ..." (sect4.2.2); read E2023 above as that. The cast-convention change uses E2237/E2238, already in main.

**Effect on programs and goldens.** No `.sams` change is expected for annotated bindings, function returns, single-argument calls, calls with concrete formals, or literals with no tuple literal in last position. Expect changes for: `trials/copy_abandon_addition/copy_abandon_sender_ended_inside_copy` (its `cast(sink, (:deep, ...))` message was three flat words and is now one level deeper and one block larger; `.sams`, possibly `.sout`); any cast, call, `send_after`, spawn state or reply written as a literal ending in a tuple literal where no type is expected; record fields and list elements of that shape; multi-argument calls to callees with no known formals. A program whose receiver was wrongly declared flat to match now misreads, and messages are not type-checked against behaviours, so the compiler would not have caught either form. A `.sams` change in a passing trial outside this list is a finding. The compiler's own sources and `compiler/stdlib` have no nested tuple literal, so a self-build is unaffected.

**Trials.** In `trials/formal_verification_products_addition`: `product_nested_literal_generic_argument`, `_list`, `_message_cast`, `_message_call`, `_message_send_after`, `_message_three_elements`, `_call_element_message`, `_record_field_message`, `_initial_state`, `_initial_state_registered`, `_inferred_forms`, `_case_pattern` (with `gtuple_keep.silica` and `nested_elem_lib.silica` as support files). In `trials/formal_verification_products_errors_addition`: `product_elim_flattened_pattern_against_nested_literal` and `product_elim_nested_pattern_against_flat_literal`. In `trials/error_enforcement_addition`: `call_check_cast_only_nested_tuple_param` (E2238, convention descriptor). Their golden files are placeholders until a first real run.

## Fix 4: no regrouping at a call (arguments match parameters one for one)

**Defect.** A call whose argument count differed from the parameter count was accepted when the arguments could be regrouped into the parameters' tuple shape, in both directions.

```silica
fn sum(p: (int64, int64)) -> int64 { ... }
fn add(a: int64, b: int64) -> int64 { ... }

sum(1, 2)       // before: accepted (two arguments built into one tuple). after: E2022
add((1, 2))     // before: accepted (one tuple read as two arguments).     after: E2022
sum((1, 2))     // accepted before and after
add(1, 2)       // accepted before and after
```

The same holds through a function value: `f: fn((int64, int64)) -> int64` called `f(1, 2)`, and `g: fn(int64, int64) -> int64` called `g((1, 2))`.

**Root cause.** In `check_user_defined_call_parsed`, the arm for `arg_count != expected_arg_count` called two regrouping checkers (`check_user_call_two_args_as_tuple`, `check_user_call_one_tuple_as_two_args`) before reporting E2005. In the SIR generator the three two-argument call lowerings (body, top level, tail) had an arm keyed on `user_call_expects_single_tuple_param`, which looked at the callee's NAME only, and built a tuple from the two arguments. In a module with both `f/1` taking a tuple and `f/2`, a correct two-argument call could have been lowered as a tuple. There was no emitter support for either form.

**Change.** (All paths under `compiler/src`.)
- `type_checker/expressions/type_checker_expressions_user_call_check_defined_parsed.silica`, `check_user_defined_call_parsed`: the two arms that called the regrouping checkers now return the error from new `product_intro_call_error`. The conditions are the ones that used to regroup (form A: one parameter whose type text is parenthesised and two arguments; form B: two parameters and one argument that is a tuple literal); every other count mismatch stays E2005 "argument count mismatch". `use type_checker_expressions_user_call_check_args_tuple` is replaced by `use type_checker_recursive_tuples`.
- `type_checker/type_checker_recursive_tuples.silica`: new exported `product_intro_call_error/4`, the two texts below.
- `sir_generator/terms/terms_user_call_lowering.silica`: in the three two-argument call lowerings the `user_call_expects_single_tuple_param` arm is removed; the ordinary two-argument lowering that was its `false` arm stays.
- `sir_generator/terms/terms_helpers.silica`: `user_call_expects_single_tuple_param` and its export are deleted (no caller left).
- Dead and left in place: `type_checker/expressions/type_checker_expressions_user_call_check_args_tuple.silica` (nothing imports it). Delete the file and take it out of the unit lists (`silica.config`, `silica.config.compiler`, `.silica.config.units`) in a build step.

Texts (E2022, sect4.2.2, at the call's location):
- Form A: `product introduction: element count mismatch: <f> is called with 2 arguments and takes 1 parameter of tuple type <(A, B)>; pass one tuple (formal verification spec §4.1; spec §4.2.2)`
- Form B: `product introduction: element count mismatch: <f> is called with 1 tuple argument and takes 2 parameters (<A, B>); pass each element as its own argument (formal verification spec §4.1; spec §4.2.2)`

The rule applies to a callee typed from the environment: a bare call to a function of the calling module, or a call through a function value. Calls resolved through the world (`module@name`, trait operations, generic library calls) already matched argument i to parameter i; built-ins have their own checkers.

**Dependencies.** Independent of fixes 1 to 3. `product_intro_call_error` uses `rule_message` and E2022, which are Stage 3. Without Stage 3, substitute main's E2005 "argument count mismatch": either delete the two new arms so the `arg_count != expected_arg_count` case falls to its existing E2005, or write the helper as `type_check_err("E2005", location, <the text above without the "product introduction: " prefix and the spec reference>, "sect4.2.2")`. To keep main's current behaviour instead (regrouping accepted), leave this fix out; nothing else depends on it. The dead file's deletion is not needed.

**Effect on programs and goldens.** A program that used either form stops compiling. No use was found: a text scan of `compiler/src` (all trees, board apps, `lib`), `compiler/stdlib` and the 25,083 files under `trials` found none, so no golden changes and the compiler's own sources are unaffected. The scan cannot see a callee whose function type is not written beside its name in the same file; such a use would show as a new E2022 in a full run (report it, do not refresh). `.sams` of passing trials should not change; the removed SIR arm was reached only through form A.

**Trials.** `trials/formal_verification_products_errors_addition`: `product_call_two_args_for_tuple_param`, `product_call_tuple_for_two_params`, `product_call_two_args_for_tuple_function_value`, `product_call_tuple_for_two_params_function_value` (E2022 each; empty placeholder goldens until a first real run). `trials/formal_verification_products_addition`: `product_call_tuple_param_accepted` (3), `product_call_two_params_accepted` (3), `product_call_function_value_accepted` (46; the result is main's return value, so it must stay below 256), `product_call_arity_overload_own_function` (42; one module holds `f(p: (int64, int64))` and `f(a: int64, b: int64)`; guards the removed name-keyed lowering). Scouts are derived by hand and have not been run. Rerun with it: `functions_addition`, `case_addition`, `tuples_addition`, every `*_wrong_arg_count` and E2005 trial in `error_enforcement_addition` (they must keep E2005), `ffi_addition` (pointer-plus-length pair calls share the count dispatch), `traits_addition`, `float64_addition`, `native_emitter_*_addition`.

## Fix 5: functions of one module with the same name and different parameter counts

**Defect.** Spec §19.6.2 allows two functions of one module with the same name and different parameter counts; only the same name and the same count is E4015. The compiler treated the name alone as the identity of a function, so such a module did not compile.

```silica
fn f(p: (int64, int64)) -> int64 { ... }
fn f(a: int64, b: int64) -> int64 { ... }

f(1, 2)      // before: checked against the first f found, E2022, or "symbol already defined" from the assembler
f((1, 2))    // after: each call reaches the f whose parameter count equals the argument count
```

Fix 4 (no regrouping) exposed it: the old regrouping accepted `f((1, 2))` and `f(1, 2)` against whichever `f` was found first, which hid the defect. The fix itself is independent code.

**Root cause.** After the parser every phase finds a function by name: the type checker's function environment (one row per declaration, lookups return the first row of the name), the effect, region and FFI taint checkers, the interface writer and reader, the inliner and the SIR generator's environment. The SIR function name, and from it the assembly symbol `<module>_<name>`, was the declaration name (the existing mangling adds a suffix only for the same name and the same count, the trait `impl fn` case), so both functions were emitted as `<module>_f`. There was no single lookup to repair.

**Fix: tell the functions apart once, straight after parsing.** A function whose name is used with two or more parameter counts in its module is renamed in the parsed tree to `<name>.arity<N>` (N = its parameter count). The rename is applied to the declaration, its `export` item, its `inline_fn` / `con_time_fn` marker and every call that names it; the call's argument count selects the function (a tuple written as one argument is one argument; nothing is regrouped). From then on every phase sees two functions with two names, so no checker, interface code, SIR code or emitter changed.
- Names: internal, SIR and interface export name `f.arity1`, `f.arity2`; assembly symbol `<module>_f.arity1`, `<module>_f.arity2` on every target. `.` cannot appear in a Silica identifier, so no program can write a colliding name; `.` is already used in symbols by lifted function literals (`<fn>.__lam<N>`), so the assemblers and linkers accept it.
- Only a name used with two or more counts is renamed. A function with a unique name keeps its name and symbol, and a unit without such a pair is returned from the pass as parsed. A scan of every `.silica` file under `compiler/src`, `compiler/stdlib`, `lib`, `docs` and `trials` found exactly one such pair (the covering trial), so no existing symbol, golden, FFI name or entry point changes.
- Qualified calls `module@f(...)` are resolved once all units of a process are parsed: the callee module's functions come from its parsed declarations, or, for a module that was not parsed (its interface is fresh), from the export blocks of its `.iface` (a raw text test for `.arity` first, so normally the file is read and nothing more).
- A call stays as written when the calling function binds the same name itself (parameter, binding, tuple-pattern name), when it has bracket text, or when no function of the name takes that argument count (the type checker then reports E2007).
- Required trait methods (tag 7) are renamed by the same rule as functions, so a trait's signature and its `impl fn`s stay under one name.

**Diagnostics changed.**
- E4015 prints the name as written: "duplicate function definition f with same arity" (not `f.arity2`).
- E2020: a call bound to a shared name that is also a builtin keeps the existing text; a new text when the calling function also has a local of that name the parser pass could not see (a case-pattern name). Only for the unit under check.
- E2007 "unknown function": when the unit defines the name only with other parameter counts, the text says so and lists the counts ("this module defines `f` with 1, 2 parameters ...").
- E2002 "undefined identifier: f; `f` names functions of this module with different parameter counts (1, 2), so the bare name does not say which one is meant: write a function literal that calls it, for example fn(x: T) -> R { f(x) }".

**Two approved choices.**
1. An overloaded name used as a value (`g: fn(int64, int64) -> int64 <- f`, `apply(f, 1, 2)`, `spawn(..., f)`) is always E2002; the fix is a function literal. A bare name carries no argument count, and resolving it from the expected type would have to be repeated by the SIR generator and the effect and region checkers with weaker type information, so a disagreement would be a wrong-function call instead of an error.
2. A local name (parameter, binding, pattern) shadows the module's functions of that name inside its function, per function, not per scope: if the function binds `f` anywhere, none of its bare `f(...)` calls reach the module's functions. A call outside the local's scope is then E2007, and `module@f(...)` reaches the module's function.

**Known limits.**
- Diagnostics from later phases (E2022, E2003, effect errors, E1011, ...) print the function as `f.arityN`; only the four above print the written name.
- `inline_fn` / `con_time_fn` markers carry only a name, so with a shared name both functions are treated as marked.
- A foreign binding (tag 9) sharing its name with Silica functions of other counts is not handled (the C symbol cannot change); not tested.
- Bracket instantiations with the same bracket text and different counts still collide.
- `main` with no parameter keeps its name (the entry point) even if another `main/N` exists. Lifted function literals are not renamed.

**Change.** (All paths under `compiler/src`.)
- `parser/arity_overload.silica`: new unit, module `arity_overload`, uses only `parser_ast`. `resolve_program/1`, `resolve_parse_result/1` (the per-unit pass: `shared_names`, `rename_decls`, `rename_nodes`, a one-to-one copy of the node list so every node index holds); `resolve_parsed_files/2` (qualified calls of all parsed units; with no suffixed function anywhere the list is returned untouched); `link_name/2`, `source_name/1`, `has_arity_suffix/1`, `arity_marker/0` (the name scheme); `env_overload_arities/2` (the counts for diagnostics).
- `parser/parser_runner.silica`: `parse_program` passes its result through `arity_overload@resolve_parse_result` after the inline markers are added (the one parser entry point: `main_parse`, `parse_in_actor`, `transport_pipeline`).
- `main_parse.silica`: both parse drivers (`parse_use_closure_work`, `parse_all_files_recursive`) pass the finished parsed list through `arity_overload@resolve_parsed_files` (the closure driver with the config list so interfaces can be found; the all-files driver with an empty list).
- `type_checker/type_checker_modules.silica`: the E4015 message prints `arity_overload@source_name`.
- `type_checker/expressions/type_checker_expressions_user_call_check_defined.silica`: `check_call_name_unambiguous` sends a call bound to a shared name to new `check_shared_name_unambiguous` (the E2020 cases); `unknown_function_err` (E2007) lists the other counts.
- `type_checker/expressions/type_checker_expressions_identifiers.silica`: the E2002 text for a bare shared name used as a value.
- No change: effect, region and FFI taint checkers, module checker, `module_iface`, the SIR generator, all emitters, the runtime. Add `arity_overload` to the unit lists (`silica.config`, `silica.config.compiler`, `.silica.config.units`) in a build step if the build does not generate them.

**Dependencies and extraction.** No code depends on fixes 1 to 4 or on Stage 3: the new unit uses only `parser_ast`, and the five edited units' hunks are separate from the fix 1 to 4 hunks (the hunks are named above; leave the others behind). It can go first, last or alone. Without fix 4 the covering trial's `f((1, 2))` is still accepted by the old regrouping, so run the trials with fix 4 present, or drop that trial's tuple call. The E2002, E2007, E2020 and E4015 texts use no Stage 3 helper.

**Effect on programs and goldens.** None known: only the covering trial has such a pair, so no symbol or `.sams` of an existing trial should change (confirm with `TRIAL_CHECK_ASCOMP=1` on a few large suites). The pass runs in the parser for every unit, so every unit recompiles.

**Trials.** `trials/formal_verification_products_addition` (each prints 42, exit 0): `product_call_arity_overload_own_function`, `product_call_arity_overload_cross_module` (+ `arity_overload_lib`: `g/1`, `g/2` exported; the suite compiles the library and the caller in one run, so the library is parsed; the interface path is not exercised by this trial), `product_call_arity_overload_private_other_arity` (+ `arity_overload_private_lib`: exported `h/1`, private `h/2`), `product_call_arity_overload_accumulator` (`sum/1`, `sum/2` recursion), `product_call_arity_overload_self_qualified` (`<module>@f(...)`), `product_call_arity_overload_function_literal` (the literal form of choice 1), `product_call_arity_overload_local_name` (choice 2). `trials/formal_verification_products_errors_addition` (empty placeholder goldens until a first real run): `product_call_arity_overload_duplicate` (E4015), `product_call_arity_overload_function_value` (E2002), `product_call_arity_overload_wrong_count` (E2007), `product_call_arity_overload_tuple_for_two` (E2007). Scouts are derived by hand and have not been run. Rerun with it: `error_enforcement_addition`, `traits_addition`, one FFI suite, one actor suite.

## Extraction order

1. Fix 1 (parser mark, `check_tuple_literal_inline_plain`, count error with main's code and text), then fix 3 (both inferences, the SIR lowering and call-argument handling, `cc_walk_tuple`). Fix 2 and fix 4 can go first, last or alone; fix 4 touches only the call check and the call lowering, so it also does not need fix 1. Fix 5 (parser pass) can go first, last or alone too; land it after fix 4 so its covering trial's `f((1, 2))` behaves as written, and build it on its own the same way (the parser changed, so every unit recompiles).
2. Build on the Mac with `make build INSTALL_SELFHOST=0 SILICA_RAM_PROFILE=0 SILICA_TARGET_PROMPT=0` in `compiler/src` (the parser changed, so every unit recompiles). Run, in order: the fix trials above, then `tuples_addition` (expect exactly one new failure before `creation_tuple_in_tuple` is corrected), `error_enforcement_addition` with subdirectories (compare the `train_tuples_*` goldens), the actor and message suites (`actors_addition`, `supervisors_addition`, `state_segments_addition`, `copy_abandon_addition`, `device_actor_addition`), the call and literal suites (`case_addition`, `functions_addition`, `native_emitter_*_addition`, `float64_addition`), then a full Mac integrate run. Refresh only the goldens named in each fix's effects paragraph; any other `.sams` difference is a finding.

---

![Silica](./silica_icon_small.png)

# Silica

> **This repository is for developing Silica:** the compiler, its runtimes, the specification and the trials. If you just want to use Silica, go to [silica-cli](https://github.com/Silica-Language-and-Compiler/silica-cli), the command line tool that downloads the latest compiler and builds and runs Silica programs.

Silica is a memory-safe, functional systems language. The compiler rejects unsafe or accidental behavior at compile time, with errors you can act on. Effects are explicit, actors pass messages, and memory is region-based with no garbage collector.

Silica is designed for bare metal systems development, but also supports applications hosted by operating systems. The toolchain builds and reproduces itself today on macOS (Apple Silicon), Linux on AArch64 and Linux on x86-64, and cross-compiles for the OS-free ESP32-S3.

[Why Silica](https://silica-language-and-compiler.github.io/silica/) — language goals and how to get involved.

```silica
module main;

fn add(a: int64, b: int64) -> int64 {
    a + b
}

fn main() -> atom {
    case add(20, 1) * 2 of {
        42: int64 -> :ok;
        _: int64 -> :error
    }
}
```

- [Build the compiler](#building-the-compiler) for every platform, some of them, or just this machine, and [run the trials](#running-the-continuous-integration-trials)
- [Language specification](compiler/design_documents/silica-specification.md)
- [Tutorials](compiler/tutorials_and_howtos/)
- [Roadmap](ROADMAP.md)
- [Contributing](CONTRIBUTING.md)

---

![](./silica_icon_emoji.png)**Motto: Secure by default at compile time — fail soft, never fail silent**

---



## Language and runtime

- Effects live in the type system. Memory is organized with regions and per-actor stacks: no shared heap, no GC. See the [language specification](compiler/design_documents/silica-specification.md), [actor stack architecture](compiler/design_documents/silica-specification.md#spec-actor-stack-architecture), and [region handles](compiler/design_documents/silica-specification.md#spec-region-handles-actor-spawn).
- Dead bindings, duplicate work, redundant arithmetic, and similar “the optimizer will fix it” patterns are compile-time errors. See [additional compiler rules](compiler/design_documents/silica-specification-additional.md).
- FFI goes through Fifi, the compiler’s outbound foreign-function layer. Think of a cute poodle that bites: non-Silica code looks approachable and lives outside Silica’s guarantees. Wrappers and anything that depends on them must be named `dangerous_*` all the way to the app root. See the [FFI wrapper specification](compiler/design_documents/silica_ffi_wrapper_specification.md), the [dangerous FFI security model](compiler/design_documents/dangerous_ffi_security_model.md), and [designing apps with foreign functions](compiler/tutorials_and_howtos/designing_apps_with_foreign_functions.md).
- The runtime is lightweight actors, message passing, and let-it-crash isolation (BEAM-like, native), with hardware help such as MTE on AArch64. See [crash containment](compiler/design_documents/runtime_failure_reporting.md). Brokered IPC for untrusted C is proposed as an alternative to in-process FFI; that path would not need `dangerous_*` names. See [brokered IPC](compiler/design_documents/brokered_ipc_isolation_architecture.md).
- Types and syntax stay explicit. There are no generics; polymorphism is traits plus concrete types. Language-level crypto labels and richer proof tooling are proposed: [crypto proposal](compiler/design_documents/crypto-proposal-introduction.md), [formal verification](compiler/design_documents/silica-formal-verification-specification.md).

Related notes: [actor capabilities](compiler/design_documents/silica_actor_capabilities_specification.md) (draft), [memory effects on AArch64 / OS-free targets](compiler/design_documents/memory-effects-aarch64-implementation-plan.md).

## Contributing and roadmap

Working on a self-hosted toolchain plus the runtime around it, in the open, with the spec and the errors meant to stay aligned. How to open issues and PRs is in [CONTRIBUTING.md](CONTRIBUTING.md). [Code organization](compiler/design_documents/silica-compiler-code-organization.md) is a map of the tree.

Development is organised by emitter path — Apple Silicon leads, Linux AArch64 is in lock-step, ESP32-S3 follows at its own pace — and delivered in chunks between milestones: fixed points on the hosted paths, board releases on the raw ones, which cannot host a compiler. See the [roadmap](ROADMAP.md).

## Documentation

Design docs are working documents and change with the implementation. Start here:

- [Required software](docs/required-software.md): what to install to build the compiler and run the trials, on a host machine and on an ESP32-S3 board

- [Language specification](compiler/design_documents/silica-specification.md) and [additional compiler rules](compiler/design_documents/silica-specification-additional.md)
- Fifi: [§26.3](compiler/design_documents/silica-specification.md#spec-fifi), [FFI wrapper specification](compiler/design_documents/silica_ffi_wrapper_specification.md), [dangerous FFI security model](compiler/design_documents/dangerous_ffi_security_model.md), [macOS guarded FFI crash handling](compiler/design_documents/macos_crash_handling_for_silica.md)
- [Actor capabilities](compiler/design_documents/silica_actor_capabilities_specification.md), [memory effects (AArch64 / OS-free)](compiler/design_documents/memory-effects-aarch64-implementation-plan.md)
- Full index: [design_documents/](compiler/design_documents/)
- Hosted vs OS-free: on a mainstream OS, kernel policy limits what you can assume about memory spaces and core pinning. Short overview: [execution environments](compiler/design_documents/execution-environments-hosted-vs-bare-metal.md).

Tutorials (actors, regions, lists, blocks, and related topics) are in [tutorials_and_howtos/](compiler/tutorials_and_howtos/). Useful starting points:

- Foreign functions: [designing apps with foreign functions](compiler/tutorials_and_howtos/designing_apps_with_foreign_functions.md), then [FFI wrappers and Makefiles](compiler/tutorials_and_howtos/ffi_wrappers_and_makefiles.md)
- App builds: [building apps with project Makefiles](compiler/tutorials_and_howtos/building_apps_with_project_makefiles.md) (drop-in files in `[project_makefiles/](project_makefiles/)`)
- Large apps: [compiling with less RAM](compiler/tutorials_and_howtos/compiling_with_less_ram.md)



## Building the compiler

**You probably do not need to build the compiler.** Building is for people who change the compiler's own code in [compiler/src/](compiler/src/), or who port it to a new platform. To write Silica programs, use the compiler already in [binaries/](binaries/) or download a released one; see [Use the compiler that is already here](https://silica-language-and-compiler.github.io/silica/build-and-test/#use-the-compiler-that-is-already-here) and [Get a released compiler from GitHub](https://silica-language-and-compiler.github.io/silica/build-and-test/#get-a-released-compiler-from-github).

These steps build the self-hosted toolchain ([roadmap](ROADMAP.md) Track 1). The same instructions, with more detail, are on the project site: [Build and test the compiler](https://silica-language-and-compiler.github.io/silica/build-and-test/).

The compiler is written in Silica and builds itself. There is no bootstrap compiler to build and no separate seed source tree: a compiler binary already in `binaries/` (an ordinary build uses the latest built compiler: `binaries/silica-compiler` on macOS, `binaries/silica-compiler-linux_<arch>` on Linux; a fixed-point run starts from `binaries/seed-compiler`) compiles the sources in [compiler/src/](compiler/src/), and the compiler that comes out compiles them again until the two agree byte for byte — the **fixed point**. Nothing in the build path is written in Rust and nothing needs `cargo`; the retired Rust bootstrap lives only in the repository's history.

### Platforms

A platform is an **emit target**: the directory under [compiler/src/emitter/](compiler/src/emitter/) whose backend a compiler bakes in. The table of record is [project_makefiles/platform/platforms.mk](project_makefiles/platform/platforms.mk).

| Emit target | Runs on | How it is built |
| ----------- | ------- | --------------- |
| `apple_silicon_mac` | macOS on Apple Silicon (`macos-applesilicon`) | OS-hosted: built natively on an Apple Silicon Mac |
| `linux_aarch64` | Linux on AArch64 (`linux-aarch64`) | OS-hosted: built natively on a Linux AArch64 machine |
| `linux_x86_64` | Linux on x86-64 (`linux-x86_64`) | OS-hosted: built natively on a Linux x86-64 machine |
| `ESP32-S3_raw` | nothing — the ESP32-S3 has no OS | Raw: its cross compiler is built on whichever machine you start from |

An OS-hosted platform can run a compiler, so it builds its own and reaches its own fixed point on its own machine. A raw platform cannot run a compiler at all, so the compiler that emits its code is built elsewhere and published as `binaries/silica-compiler-<emit target>`.

### Changing the compiler

The order to work in, from your first edit to a new fixed point, is in
[A change, end to end](https://silica-language-and-compiler.github.io/silica/build-and-test/#a-change-end-to-end).

### The scripts

> **All of them are documented in [programmer_tools/README.md](programmer_tools/README.md)**, including the machine file they share, the key-based ssh they need, and the tools not listed here: the golden refresher and the rebuild-and-verify run.


| Script | What it does |
| ------ | ------------ |
| [`programmer_tools/build_all_platforms.sh`](programmer_tools/build_all_platforms.sh) | Builds Silica for every platform you name, from whatever machine you start on. |
| [`programmer_tools/run_trials_all_platforms.sh`](programmer_tools/run_trials_all_platforms.sh) | Runs the full trial tree on each platform with that platform's own compiler. It never builds a compiler. A full local run asks first (`--full` skips the question); the pre-push check is only the suites a change adds or affects, and CI runs the whole set (`programmer_tools/dispatch_ci.sh`). |
| [`programmer_tools/build_and_trial_all_platforms.sh`](programmer_tools/build_and_trial_all_platforms.sh) | Both, in one command: build every indicated platform, then run the full trial tree on each one. |

Each prints its own manual with `-h`, and shows what a run would do — without doing it — with `--list`.

```bash
bash programmer_tools/build_all_platforms.sh --list                    # the plan, then stop
bash programmer_tools/build_all_platforms.sh                           # every platform
bash programmer_tools/build_all_platforms.sh --targets "apple_silicon_mac linux_x86_64"
bash programmer_tools/build_all_platforms.sh --local-only              # this machine, plus raw cross compilers
bash programmer_tools/build_all_platforms.sh --targets ESP32-S3_raw    # one raw device's cross compiler
bash programmer_tools/build_all_platforms.sh \
    --remote linux_aarch64=admin@pix.local \
    --remote linux_x86_64=lee@nix.local:~/silica                       # hosted platforms, each on its own machine
```

The machine you start from always builds its own native compiler first, whatever the list says; the list chooses which *other* platforms are built, and which raw cross compilers are built here. An OS-hosted platform is never cross-built: the script builds it natively on its own machine, over ssh, and takes it to its fixed point there. The one exception is a hosted machine with no compiler of its own yet — the script builds that target's compiler here, emits the assembly here, copies it over, and links the first binary there.

**Which machines, remembered once.** `build_all_platforms.sh` writes the platforms and their machines to `.silica_build_hosts` in the repository root, one line per platform: `<emit target> <user@host|local> <repository path>`. The first run asks; later runs read it silently, and the other two scripts read the same file. **It is gitignored and must never be committed**: it names your machines. `--targets "<list>"` overrides it for one run, `--set_targets "<list>"` replaces it, and `--refresh_targets` asks again for the platforms already in it.

**ssh must be key-based.** The scripts run `ssh` in batch mode and never type a password. Set a key up with `ssh-keygen` and `ssh-copy-id user@host`, and check it with `ssh -o BatchMode=yes user@host true`.

**Per machine** the work is: build, gen1, gen2, the fixed-point check, and publish. `--no-fixpoint` stops after the build. `--trials` also runs the trial tree, `--jobs N` sets the parallelism, and `--log-dir DIR` sets where the logs go (default `../silica_builds/<timestamp>` beside the repository). One compiler build runs at a time per machine; the heaviest unit needs 6–8 GB of RAM.

The Makefile targets the scripts drive (`make gen1`, `make gen2`, `make fixpoint`, `make TARGET=…` and the rest, in `compiler/src/`) are documented on the site page: [Build and test the compiler](https://silica-language-and-compiler.github.io/silica/build-and-test/).

### Use the compiler that is already here

Nothing above is needed to compile Silica programs. A checkout already carries built compilers in [`binaries/`](binaries/), reached through stable links: `binaries/silica-compiler` is the newest compiler that runs on **this** machine and emits code for it — the one applications use — `binaries/silica-compiler-<emit target>` is the newest compiler that runs here and emits code for another target, for example `binaries/silica-compiler-ESP32-S3_raw`, and `binaries/seed-compiler` is the one a fixed-point run starts from. The links never cross.

A compiler binary is named `silica-<NNNNNN>-<platform>` (a cross compiler carries the emit target as an extra token, `silica-<NNNNNN>-<emit_target>-<platform>`). `<platform>` is where the binary **runs**. `<NNNNNN>` is a generation counter that counts **down**: the lowest number is the newest build. Each kind is numbered independently and their links never cross.

The compiler takes no `--version` flag, and the strings inside the binary do not identify it. A build is identified by its file name, so ask the link what it resolves to: `ls -l binaries/silica-compiler`.

- [`binaries/install_compiler.bash`](binaries/install_compiler.bash) installs a freshly built binary into `binaries/` and repoints its stable link at it: `install_compiler.bash selfhost <binary>` for this host, `install_compiler.bash target <emit-target> <binary>` for a cross compiler, `install_compiler.bash seed <binary>` for the compiler that builds the compiler. It works out the next number itself. It then prunes older numbered files of the same kind and platform (`binaries/prune_compilers.bash`; newest two kept, link targets always kept, `SILICA_KEEP_COMPILERS` to change). The build scripts call it for you.
- [`binaries/update_silica_compiler_link.bash`](binaries/update_silica_compiler_link.bash) is the repair path for a missing or stale link. Run it with no arguments: it scans `binaries/`, detects your host platform, picks the newest binary built for it, makes it executable and points `binaries/silica-compiler` at it. If it cannot tell which platform you want it lists what it found and asks. It only ever selects a compiler that runs on this host and emits for it: never a cross compiler and never a `-seed-` build.

### Get a released compiler from GitHub

Published compilers appear on the repository's releases page: [github.com/Silica-Language-and-Compiler/silica/releases](https://github.com/Silica-Language-and-Compiler/silica/releases). The Compiler workflow builds all five targets from source on every push to `main` that changes `compiler/`, `trials/` or `binaries/`, and publishes a `vX.Y.Z` release with the compilers, `SHA256SUMS`, the bill of materials and CBOM files, and the specification. A release's compilers are built by that workflow, so their numbers are not those of the compilers committed in `binaries/`; check a download against `SHA256SUMS` before you use it.

A release asset is a compiler binary under the same naming rule as the ones in `binaries/`, so pick the one whose `<platform>` matches the machine you will run it on — `macos-applesilicon`, `linux-aarch64` or `linux-x86_64` — and, for a cross compiler, whose emit-target token matches the device you are building for. Download it into `binaries/`, make it executable, and point the link at it:

```bash
curl -L -o binaries/<asset-name> <the asset's download URL>
chmod +x binaries/<asset-name>
bash binaries/update_silica_compiler_link.bash      # picks the newest for this host platform
ln -sfn <asset-name> binaries/silica-compiler       # or point the link at that exact file
```

Use a relative name in the `ln`, not a path: the link lives in `binaries/` and must resolve inside it.

### Runtime (Track 2): no single documented build yet

[Track 2](ROADMAP.md) is foreign interoperability and, later, brokered IPC. Exact build and link steps for that path are still to be defined. Until then, the self-hosted compiler build above is the supported path.

## Running the Continuous Integration trials

CI trials live under [trials/](trials/). Each suite directory (for example `atoms_addition`, `case_addition`, `error_enforcement_addition`, `ordered_data_structures`) holds Silica sources and golden files: `.ascomp` (expected assembly), `.scout` (expected stdout followed by the exit code), and `.golden_fail` (expected compiler diagnostics for programs that must not compile). The [trials Makefile](trials/Makefile) compiles every trial with the chosen compiler, compares the assembly to `.ascomp`, assembles and links, runs the binary, and compares its output to `.scout` (or the diagnostics to `.golden_fail`). Suites run in parallel; a counter line at the bottom of the terminal shows passes and failures as they happen.

### Run the tree on every platform

```bash
bash programmer_tools/run_trials_all_platforms.sh --list      # what it would run
bash programmer_tools/run_trials_all_platforms.sh             # every platform it knows (asks first; --full skips the question)
bash programmer_tools/run_trials_all_platforms.sh --targets linux_x86_64
bash programmer_tools/run_trials_all_platforms.sh --sync --board
```

This script never builds a compiler: each machine must already have its own native compiler at `<repo>/binaries/silica-compiler`, and a raw target is driven from this machine with the cross compiler this machine built for it. It reads the same `.silica_build_hosts`. `--targets` also takes the short names `mac`, `pi`, `nix`, `esp32`, `all` and `hosted`; `--board` adds an attached board's run (off by default); `--sync` copies trials, stdlib and project makefiles to each remote machine first; `--compiler <path>` (or `<target>=<path>`) tests a compiler other than `binaries/silica-compiler`, which must be named `silica-compiler`. Remote machines run at the same time; this machine runs its own trials and then the board, because both take `trials/.integrate.lock`. One summary table is printed at the end, and the exit status is 0 only when every platform passed.

To build and then trial in one command, use [`programmer_tools/build_and_trial_all_platforms.sh`](programmer_tools/build_and_trial_all_platforms.sh); the trials do not run if the builds fail.

### Run the tree or one suite with any compiler

```bash
cd trials
make integrate                                    # default: binaries/silica-compiler (the newest build for this host)
make integrate SILICA_COMPILER=/path/to/compiler  # any binary
make -C case_addition integrate SILICA_COMPILER=/path/to/compiler   # one suite
```

`make integrate` is the Makefile default, so plain `make` in `trials/` does the same. A few suites are not part of the tree run and must be run directly: any suite with an `INTEGRATE_PENDING` marker is skipped (see its README).

### Run the trials on an ESP32-S3 board

The same trials can run on an ESP32-S3 board over USB: compiled by `binaries/silica-compiler-ESP32-S3_raw`, loaded into the board's RAM one at a time, and compared with the same `.scout` goldens. An interactive `make integrate` asks where to run (Enter = this machine); set `TRIAL_TARGET` to skip the question:

```bash
cd trials
make integrate TRIAL_TARGET=ESP32-S3_raw          # the whole tree on the board (takes hours)
make integrate TRIAL_TARGET=both                  # this machine, then the board
make -C case_addition integrate TRIAL_TARGET=ESP32-S3_raw   # one suite on the board
```

Only one trial run PER TARGET can be in progress (`trials/.integrate.lock.<target>`); a second run of the same target stops and names the holder, and runs of different targets (this machine, the board, the remote Linux machines) overlap. The board run writes its report to `trials/.integrate_report.ESP32-S3_raw` and leaves the host's results untouched. How it works, what it skips and its settings: [trials/targets/README.md](trials/targets/README.md). What it needs installed: [Required software](docs/required-software.md).

### Reading a report

`trials/.integrate_report` (a copy is kept as `.integrate_report.<target>`, e.g. `.integrate_report.macos_applesilicon`) starts with the totals and then lists each failing trial with its reason (`.sams differs from .ascomp`, `.sout differs from .scout`, `.cur_fail differs from .golden_fail`, `compilation failed`, `missing executable`, and so on).

- **Trust the totals.** If the `fail:` count is higher than the number of listed lines, a suite failed as a whole (for example its batch compile aborted on one trial) and has no per-trial lines; open that suite's `.integrate_log` for the reason.
- **`missing executable (assemble/link failed earlier)`** on hundreds of trials in one suite usually means a single `.sams` in that suite failed to assemble; the `assemble failed` line names it.
- **Assembly drift** (`.sams differs from .ascomp`) with matching runtime output is expected after an emitter change; the report prints the first differing lines. Goldens are never regenerated automatically: copy a trial's `.sams` over its `.ascomp` only after confirming the runtime result, and use `make record-golden SUB_TRIALS=<leaf>` in `ordered_data_structures/` for those leaves.
- `trials/count_trial_files.sh` prints how many golden files (`.scout`, `.golden_fail`) the tree holds.

Other useful targets in `trials/`:

- `make clean` — remove generated executables, `.sams`, `.o`, `.sout`, and per-suite counters (keeps the goldens).
- `make help` — list targets and suites.
- `make integrate-ffi` — the success-path FFI application trials only.

The harness needs the same toolchain as the compiler build on whichever machine it runs (see [Required software](docs/required-software.md)). Some suites have their own READMEs.

## License

This project is licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for copyright attribution.