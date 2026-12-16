# compile_defects_collection_arity_binary_tree_missing_mem_param_rejected_addition

BinaryTree with one bracket argument as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "BinaryTree type must be written BinaryTree[ItemType, mem(Space)] (got BinaryTree [ int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
