# compile_defects_collection_arity_search_tree_missing_mem_param_rejected_addition

SearchTree with one bracket argument as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "SearchTree type must be written SearchTree[ItemType, mem(Space)] (got SearchTree [ int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
