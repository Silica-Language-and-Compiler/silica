# compile_defects_collection_arity_ordered_set_two_mem_param_rejected_addition

OrderedSet with two mem(Space) arguments (the count is three) as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "OrderedSet type must be written OrderedSet[ItemType, mem(Space)] (got OrderedSet [ int64 , mem ( normal ) , mem ( normal ) ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
