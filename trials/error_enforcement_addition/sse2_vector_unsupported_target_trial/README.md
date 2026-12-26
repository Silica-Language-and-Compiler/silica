# sse2_vector_unsupported_target_trial

Compile-failure trials for the SSE2 direct vector functions on the compilers that do not lower them: E2220 (`compiler/design_documents/direct_vector_functions_design.md` §9; specification §21.2), raised in the pre-emit pass before anything is emitted. SSE2 functions compile for linux_x86_64. A vector function is never lowered to another instruction set or to scalar code.

| Trial | Program |
| --- | --- |
| `sse2_vector_unsupported_nested_calls` | `sse2_ram_add_int32x4(sse2_ram_broadcast_int32x4(1), sse2_ram_broadcast_int32x4(2))` in one function; the golden names the outer function (a guess: the reported function may be an inner `sse2_ram_broadcast_int32x4`) |
| `sse2_vector_unsupported_single_call` | one call, `sse2_ram_broadcast_int32x4(1)`, so the reported function name is unambiguous |
| `sse2_vector_unsupported_load_list` | one memory function, `sse2_load_list_int32x4(xs)` in a function `load`: the memory functions are rejected like the arithmetic ones (goldens are guesses derived from the `single_call` goldens: same text with the function name, the vector function name and the position changed) |
| `sse2_vector_unsupported_register_map` | one whole loop, `sse2_register_map_buffer_int32x4` with a literal kernel, in a function `run`: the register forms are rejected like the value functions (goldens are guesses: the same text with the loop name, the function `run` and the positions; which function and prim the pre-emit check names for a literal kernel is not known) |
| `sse2_vector_unsupported_register_fused` | one fused function, `sse2_register_add_buffers_int32x4`, in a function `run` (goldens are guesses, as above) |

Per target, the text after "`sse2_...` is an SSE2 function and":

| Target | Text |
| --- | --- |
| `apple_silicon_mac` | this compiler's instruction set is NEON |
| `linux_aarch64` | this compiler's instruction set is NEON |
| `x86_64-pc_uefi` | the x86_64-pc_uefi compiler has no lowering for vector functions yet (its processor has SSE2) |
| `ESP32-S3_raw` | this compiler's instruction set is PIE (the ESP32-S3's vector instructions) |
| `STM32-L476RG_raw` | this target's processor has no vector unit |

**Golden status: the plain `<stem>.golden_fail` goldens are apple_silicon_mac output before the rename; the other targets' goldens are GUESSES that differ from it only in the target name and the instruction-set note** (message from the design note §9, positions computed from the sources: the function declaration's name; error class `CodegenError` and `spec:sect4.7` assumed from the fast_map E2220 goldens). Re-derive each from the `.cur_fail` of a real run.

**After the `ram_` rename (2026-12-26) every golden in this suite counts as a GUESS again, including those that were real compiler output before it: the function names in the messages and the file-name lines were renamed by hand, and the column and byte offset were recomputed from the renamed source (4 characters more per renamed name earlier on the line, 4 bytes more per renamed name earlier in the file). Re-derive each golden from the next run after the `ram_` rename; the stale `.cur_fail` files were deleted.**


Golden names: `<stem>.<target>.golden_fail` for each target above. Host goldens follow the same rule as boards (`GOLDEN_FAIL_EXT` in `trials/silica_compiler.mk`): the extension is `.<emit target>` for every compiler except `apple_silicon_mac`, whose golden is the plain `<stem>.golden_fail`; a hosted compiler is named `silica-compiler`, and its emit target is the host's (`linux_aarch64` on pix, `linux_x86_64` on nix). `TRIAL_TARGETS` lists the rejecting compilers only, so the parent `error_enforcement_addition` run skips this directory on the others. The board driver skips `*_trial` directories, so run the cross-compiler forms with:

    make -C trials/error_enforcement_addition/sse2_vector_unsupported_target_trial integrate SILICA_COMPILER=<path>/silica-compiler-<target> SILICA_NORMAL_COMPILER=<path>/silica-compiler-<target>
