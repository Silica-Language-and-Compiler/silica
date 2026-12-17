# compile_defects_collection_arity_ordered_map_too_few_param_rejected_addition

OrderedMap with two bracket arguments, the second mem(Space), as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "OrderedMap type must be written OrderedMap[KeyType, ValueType, mem(Space)] (got OrderedMap [ int64 , mem ( normal ) ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
