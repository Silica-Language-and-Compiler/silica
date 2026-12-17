# compile_defects_collection_arity_ordered_set_in_record_field_param_rejected_addition

OrderedSet with one bracket argument written as a record field inside a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "OrderedSet type must be written OrderedSet[ItemType, mem(Space)] (got { n: int64 , s: OrderedSet [ int64 ] })". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
