# compile_defects_collection_arity_ordered_map_too_many_result_rejected_addition

OrderedMap with four bracket arguments as a result type.

Expected: E2015 (sect10.3.7) at line 4, column 23: "OrderedMap type must be written OrderedMap[KeyType, ValueType, mem(Space)] (got OrderedMap [ int64 , int64 , int64 , mem ( normal ) ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
