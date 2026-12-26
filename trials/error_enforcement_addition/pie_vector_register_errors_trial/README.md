# pie_vector_register_errors_trial

Compile-failure trials for the register forms of the PIE direct vector functions: the kernel rules (E4059), a kernel operation used outside a kernel and the name rules (E2234), argument and element-type errors (E2005, E2003), an unknown function (E2007: `pie_register_reduce_buffer_int8x16` is not implemented and not a name) and a kernel that needs more vector registers than the set has (E2220). `compiler/design_documents/direct_vector_functions_design.md` §9 and §14; specification §4.7 and §21.2. They run on ESP32-S3_raw only (`TRIAL_TARGETS`).

**Golden status: every golden is a GUESS (not yet run on ESP32-S3_raw).** On 2026-12-26 they were re-derived from the real output of `neon_vector_register_errors_trial` on apple_silicon_mac: the same message wording, error class (`TypeError` for the type checker, `CodegenError` for the kernel pass and the emitter), compile-stage lines and spec sections, with the names of the pie set substituted, and the line, column and byte offset recomputed from each trial's own source (the type checker reports at the call's name, the kernel pass and the emitter at the declaration's name; the offset is the 0-based byte offset of the line and column). The E2220 text names the target (`cannot be compiled for ESP32-S3_raw`: a guess of the target's name as the compiler prints it) and the register counts of the set. The trials changed like their neon twins (unused `b` bound to `_`, `case true`, the buffer of the memory-function trial given after the function, the function binding moved out of the sequence). Re-derive each golden from the `.cur_fail` of a real run.

Known doubts: which function an E4059 or E2220 names when the kernel is a literal (the literal becomes a function of its own); whether a type-correct dead binding of another set's or lane type's kernel operation reaches the kernel pass (a kernel operation of another set used for a real operand is E2003 before it); the exact "<used>" words for a memory function, `extract`, `insert` and a scalar operation; the register counts in the E2220 text (the loaded vector and each distinct constant count; the number of intermediate values is a guess of 0 for a chain of adds); and `v + v` on two vectors (a scalar operator on vectors), which is presumably refused by the type checker before the kernel pass and so is not written here (the scalar operation trial uses `k + 1` on a lane value inside `broadcast`).

| Trial | Program | Expected |
| --- | --- | --- |
| `e2003_pie_fused_wrong_element_type` | E2003: pie_register_add_buffers_int8x16 needs buffers whose element type is the lane type, exactly (int8); the buffers here hold int16. | E2003 (guess) |
| `e2003_pie_map_buffer_wrong_element_type` | E2003: pie_register_map_buffer_int8x16 needs buffers whose element type is the lane type, exactly (int8); the buffers here hold int16. | E2003 (guess) |
| `e2005_pie_fused_argument_count` | E2005: pie_register_add_buffers_int8x16 takes six arguments (out, out index, a, a index, b, b index); here it is given five. | E2005 (guess) |
| `e2005_pie_map2_buffer_argument_count` | E2005: pie_register_map2_buffer_int8x16 takes out, a, b, n and the function (five arguments); here it is given four. | E2005 (guess) |
| `e2005_pie_map_buffer_argument_count` | E2005: pie_register_map_buffer_int8x16 takes out, src, n and the function (four arguments); here it is given three. | E2005 (guess) |
| `e2005_pie_not_buffers_argument_count` | E2005: pie_register_not_buffers_int8x16 takes four arguments (out, out index, a, a index); here it is given three. | E2005 (guess) |
| `e2007_pie_register_reduce_buffer` | E2007: reduce_buffer is designed and not implemented, so pie_register_reduce_buffer_int8x16 is not a name: an ordinary unknown function. | E2007 (guess) |
| `e2220_pie_too_many_constants` | E2220: a kernel with 7 different constants and one loaded vector holds 8 vectors at once; PIE has 7 vector registers for a kernel. | E2220 (guess) |
| `e2234_pie_bare_unmarked_name` | E2234: a bare unmarked name is not a function; the error names both marked forms. | E2234 (guess) |
| `e2234_pie_ordinary_function_calls_kernel` | E2234: an ordinary function calls a kernel function (one whose body is built from pie_register_ operations). | E2234 (guess) |
| `e2234_pie_register_add_buffers_int64x2` | E2234: the ESP32-S3 vector instructions work on 8-, 16- and 32-bit lanes, so there is no pie_register_add_buffers_int64x2. | E2234 (guess) |
| `e2234_pie_register_op_outside_kernel` | E2234: a register_ kernel operation in an ordinary function that is never passed to a whole-loop function. | E2234 (guess) |
| `e4059_pie_call_of_ordinary_function` | E4059: the kernel calls an ordinary function of the module (it can be seen through), and that function holds its vector in memory. | E4059 (guess) |
| `e4059_pie_captured_vector` | E4059: the kernel uses w, a vector of the enclosing function: a vector cannot be captured (a value of the lane type can). | E4059 (guess) |
| `e4059_pie_case_in_kernel` | E4059: a case inside the kernel (its condition is a literal, so that nothing is captured): a kernel has no branches, every lane takes the same instructions. | E4059 (guess) |
| `e4059_pie_extract_in_kernel` | E4059: the kernel uses pie_ram_extract_int8x16: a lane is read out of a vector, which a kernel never does (extract has no register form). | E4059 (guess) |
| `e4059_pie_insert_in_kernel` | E4059: the kernel uses pie_ram_insert_int8x16: a lane is replaced in a vector, which a kernel never does (insert has no register form). | E4059 (guess) |
| `e4059_pie_kernel_as_parameter` | E4059: the kernel is a parameter of the enclosing function, so it cannot be seen from the call. | E4059 (guess) |
| `e4059_pie_kernel_in_binding` | E4059: the kernel is a function value held in a binding, so it cannot be seen from the call. | E4059 (guess) |
| `e4059_pie_kernel_op_of_another_lane_type` | E4059: the kernel of an int8x16 loop uses pie_register_add_int32x4, a kernel operation of another lane type (here in a binding that is never used). | E4059 (guess) |
| `e4059_pie_kernel_op_of_another_set` | E4059: the kernel uses neon_register_add_int8x16, a kernel operation of another instruction set (here in a binding that is never used). | E4059 (guess) |
| `e4059_pie_memory_function_in_kernel` | E4059: the kernel uses pie_load_buffer_int8x16, a memory function (it reads a buffer; the buffer is given after the function, as an extra parameter, because a kernel cannot name a buffer of the enclosing function). | E4059 (guess) |
| `e4059_pie_ram_function_in_kernel` | E4059: the kernel uses pie_ram_add_int8x16, which keeps its vector in memory; inside a kernel the register form is written. | E4059 (guess) |
| `e4059_pie_scalar_operation` | E4059: a scalar + inside the kernel (k + 1 is computed on a lane value, not on vectors); the kernel is built from vector operations only. | E4059 (guess) |

24 trials.
