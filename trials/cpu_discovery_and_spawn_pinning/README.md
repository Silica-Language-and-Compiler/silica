# cpu_discovery trials

Silica sources covering **CPU topology / affinity** from `cpu_topology_implementation_plan` (parser Phase C onward): optional third `spawn` argument, nullary topology list helpers, `get_cpu_topology`, unary `get_core_capabilities`. A core id is a `uint64` throughout: the core lists are `List[uint64, mem(normal)]`, `get_core_capabilities` takes a `uint64` and answers `:no_such_core | core_info` (an inline sum; the `core_info` record's `id` is a `uint64`), and the atom `:no_such_core` is its failure result.

**Design index:** [compiler/design_documents/README.md](../../design_documents/README.md) — working specs and plans (including [actor_spawn_core_affinity_os_semantics.md](../../design_documents/actor_spawn_core_affinity_os_semantics.md) for OS affinity semantics). Where those documents disagree with each other or with the code, treat it as documentation catching up unless a doc explicitly claims to be normative for that area.

| File | Intent |
|------|--------|
| `cpu_spawn_third_arg_affinity.silica` | `spawn(..., ..., uint64)` third argument (two spawns with literal core ids). |
| `cpu_spawn_third_nonliteral_affinity.silica` | Third argument is a non-literal `uint64` expression (`2 + 3`). |
| `cpu_topology_runtime_queries.silica` | `get_efficiency_cores`, `get_performance_cores`, `get_cpu_topology`, `get_core_capabilities(0)`; walks the two `List[uint64, mem(normal)]` core id lists with `head`/`remove_head` and prints each id with `print_uint64`. |
| `cpu_topology_phase_h_verify.silica` | Phase H **fixture**: five `print_int64` lines (checks a–e) plus process exit: `get_core_capabilities(18446744073709551615)` and `get_core_capabilities(999999)` both answer `:no_such_core` (a, b), `get_cpu_topology()` reports cores (c), `get_core_capabilities(0)` answers `id == 0` (d), and it reports NUMA nodes (e). |
| `cpu_topology_runtime_queries_portable.silica` | The two `List[uint64, mem(normal)]` core-id lists checked without naming a core count (performance ids `0..P-1`, efficiency ids `P..P+E-1`, `get_core_capabilities` answering its own id for the last of them and `:no_such_core` one past it); one `.scout` for every host. |
| `cpu_topology_walk_lists.silica` | Walks every list `get_cpu_topology()` answers (cores, capabilities, numa_nodes, memory_ranges, cache levels, shared_cores) with `head`/`remove_head`; 1/0 outcomes only. |
| `cpu_topology_x28_live_across_capabilities.silica` | Ten live `uint64` bindings (X19..X28) summed across `get_core_capabilities`: the runtime must save X28. |
| `get_core_capabilities_no_such_core.silica` | `get_core_capabilities(0)` answers the record with `id == 0` on every target; `get_core_capabilities(1000000)` answers `:no_such_core`. One `.scout` for every host. |

## Note (golden `.scout` files)

`make integrate` records **`{ ./<binary> 2>&1; echo $?; }`** into `<name>.scout`. Those goldens are **not portable**:

- **`cpu_topology_runtime_queries`**: printed lengths and core ids depend on this machine’s topology (sysctl / runtime lists).
- **`cpu_topology_phase_h_verify`**: lines **c** and **e** are `1` only when `get_cpu_topology()` reports non-empty cores and NUMA metadata; otherwise they may be `0` while other checks still pass.
- **`cpu_spawn_*`**: stdout and exit code depend on **actor runtime** actually executing the `sequence` body; refresh `.scout` after spawn/runtime or emitter changes.

After intentional source or environment changes, regenerate from this directory, for example:

```bash
{ ./cpu_topology_runtime_queries 2>&1; echo $?; } > cpu_topology_runtime_queries.scout
# repeat for each binary, or rely on manual `make integrate` iteration```

## ESP32-S3 expected output

`cpu_topology_runtime_queries`, `cpu_topology_walk_lists` and `cpu_topology_phase_h_verify` have their own expected output for the ESP32-S3, `<trial>.ESP32-S3_raw.scout`. The board suite uses a `<trial>.<target>.scout` in place of the shared `<trial>.scout` when one exists; the other targets keep using the shared file.

The ESP32-S3 runtime reports two uniform cores (both LX7 cores run actors), both `:performance`, with ids 0 and 1, no efficiency cores, no capability names, frequency 0, no NUMA nodes and no cache levels. So `get_efficiency_cores()` is empty and `get_performance_cores()` is `0, 1`; `get_core_capabilities(0)` answers a record with an empty capabilities list and `get_core_capabilities(2)` answers `:no_such_core`. The checks that need capability names (`every core has an id in range and capability names`, `get_core_capabilities(0) names capabilities`) or a NUMA node (`at least one NUMA node`, line **e** of `cpu_topology_phase_h_verify`) therefore print `0` there. See [esp32s3_port_status.md](../../compiler/design_documents/ports/esp32s3_port_status.md) (Actors: cores) and [esp32s3_xtensa_port.md](../../compiler/design_documents/ports/esp32s3_xtensa_port.md) (section 8).

## Phase H (verification)

**Static checks** (no binary): from `compiler`, run:

```bash
make -C trials/cpu_discovery_and_spawn_pinning phase-h
```

This runs `phase_h_static.sh`, which asserts that `compiler/src/emitter/apple_silicon_mac/terms/prims/prims_actors_runtime_asm.silica` still defines the sysctl-backed topology/capability symbols and the **`get_core_capabilities`** `:no_such_core` answer for an id that names no core (the `L_cap_none` label).

## Build

From this directory (with `binaries/silica-compiler` installed):

```bash
make
# or
make integrate   # diffs .sams vs .ascomp when present; runs and checks .scout
```

## Top-level `trials/Makefile integrate`

While **`INTEGRATE_PENDING`** is present in this directory, the parent integrate target **skips** this folder so missing assembly goldens do not fail the tree. After you add `.ascomp` files for each trial (copy from generated `.sams` when codegen is stable) and confirm `.scout` files, **delete `INTEGRATE_PENDING`** so this directory participates in the full integrate run.
