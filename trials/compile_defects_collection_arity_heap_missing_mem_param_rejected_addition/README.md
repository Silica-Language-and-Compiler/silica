# compile_defects_collection_arity_heap_missing_mem_param_rejected_addition

Heap with one bracket argument as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "Heap type must be written Heap[ItemType, mem(Space)] (got Heap [ int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
