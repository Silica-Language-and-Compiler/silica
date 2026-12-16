# compile_defects_collection_arity_tree_missing_mem_param_rejected_addition

Tree with one bracket argument as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "Tree type must be written Tree[ItemType, mem(Space)] (got Tree [ int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
