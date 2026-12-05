# compile_defects_buffer_element_width_addition

Valid programs whose buffer elements the emitters size, index or load at the wrong width (found 2026-12-04,
trial_fix14 `float32_buf_element_repro`). A `buf(L, S, float32, N)` was allocated, indexed and stored at 8 bytes an
element but loaded 4 bytes wide (`LDR S0, [X1, X2, LSL #3]`, rejected by the AArch64 assembler; float16: `LDR H0`
and 2 bytes). The fix packs float32 at 4 bytes and float16 at 2 (a float32 buffer is a C `float[]`). None of these
trials stops the compile, so the suite shares one directory. Each `.scout` is the correct result; the header of each
`.silica` states the pattern and the arithmetic.

- `buffer_element_<type>_roundtrip` (13 element types): a 5-element buffer, the pattern written at every index first
  (in the order 3,1,4,0,2), then read back. Narrow integers carry a negative and the type's maximum.
- `buffer_element_float{16,32,64}_four_placements`: a buffer inside a small function, a region buffer held across a
  call, on the main thread, and inside an actor.
- `buffer_element_{float32,float16,int32}_neighbour_overrun`: two buffers of one type (counts 3 and 5) from one
  region, each filled with a sentinel while every index of the other is written, in both directions and both
  allocation orders. `int32` is the control. The elements are visited by recursive helpers (one per buffer and phase)
  rather than unrolled, so each program fits the Nucleo image (the unrolled form was 34 KB of code there and left
  less than 16 KiB for the heap).
- `buffer_element_mixed_float{32,16}_int64_overrun`: the same with a float buffer (3) and an int64 buffer (5).
- `buffer_element_float{32,16}_bounds_index_{n,minus_one}`: index N-1 works; index N and index -1 end in the runtime
  abort `buffer index out of bounds` (status 71), compared through `compare_scout_normalized.sh`.

Not here: a float32 buffer in a message or in actor state (the specification, section 12.1.6, says a buffer is never
part of a message, a reply or a spawn's initial state; a retained buffer in a dangerous actor's state is uint8 only),
and a float32 buffer passed to foreign code (the wrapper boundary takes `buf(L, S, uint8, N)` only, section 6.2 of
silica_ffi_wrapper_specification.md).

The trials keep no float in a local across a later call and turn each comparison into 0 or 1 at once: ten float64
locals live across calls corrupt the later ones on the current compiler, a separate defect (see the report of the
session that wrote this suite).
