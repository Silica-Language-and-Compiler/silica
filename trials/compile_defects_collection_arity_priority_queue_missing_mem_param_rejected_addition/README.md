# compile_defects_collection_arity_priority_queue_missing_mem_param_rejected_addition

PriorityQueue with two bracket arguments (no mem(Space)) as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "PriorityQueue type must be written PriorityQueue[PriorityType, ItemType, mem(Space)] (got PriorityQueue [ int64 , int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
