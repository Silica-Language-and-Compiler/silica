# compile_defects_collection_arity_directed_graph_missing_mem_param_rejected_addition

DirectedGraph with two bracket arguments (no mem(Space)) as a parameter type.

Expected: E2015 (sect10.3.7) at line 4, column 10: "DirectedGraph type must be written DirectedGraph[NodeType, EdgeType, mem(Space)] (got DirectedGraph [ int64 , int64 ])". The column and offset are computed from the source, not taken from a compiler run; re-derive the golden from real output after the build.
