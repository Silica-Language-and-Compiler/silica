# million_default_spawns

How long does it take to start a million actors with the **default** spawn, and what does it cost?

Until hosted actors started small, each hosted spawn reserved a whole-machine range of address space, so a
million actors only worked when the program passed an explicit small stack policy
(`benchmarking/run_million_actors.sh`, `docs/examples/idle_actor_capacity`: 5.48 s and a 1,262 MB peak on the
Mac on 2026-10-20, with `stack_policy(65536, ...)`). With chained stack chunks (spec §12, "Chunks") a default
spawn is small, and these programs measure that.

## Programs

Both start `target_count()` actors with `spawn(..., stack_policy(0, :keep_last_message),
state_policy(:keep_state_area))`: the language defaults, no declared size. (There is no shorter spelling
today; `spawn` takes the two policies.) Each actor is idle after init and, on its first message, casts once to
a registered collector. The spawner starts the actors in batches of 1000, casting each its first message and
itself the next batch, so `main` stays small (start the reporter, the collector and the spawner, one cast,
`wait_for_exit()`). The collector counts the reports, prints the count and ends the program with
`cast_exit(0)`.

| Program | Actor state |
| ------- | ----------- |
| `million_default_spawns.silica` | one `int64` |
| `million_one_record_actors.silica` | one small record `{ a, b }`, so each actor has a state segment |

`target_count()` is a literal in the source (the language has no way to read it from the command line or the
environment, and no string-to-integer builtin), so `build.sh` builds one program per size by replacing it.
The sizes are 1000, 100,000 and 1,000,000 (pix: 1000 and 100,000; override with `SIZES`). A size must be a
multiple of 1000.

The program prints, each time as `monotonic_time()` nanoseconds (spec §22.14; the origin is the runtime's,
only differences mean anything):

```
T_FIRST_SPAWN <ns>      the spawner got its first message
T_SPAWN_DONE <ns>       the last spawn returned
T_ALL_CONFIRMED <ns>    every actor has been heard from
<n> actors alive
```

## What is measured

Per run (`run.sh` row): process wall, user and system time and peak resident memory from `/usr/bin/time -l`
(macOS) or `-v` (Linux); `spawn_ms` (T_SPAWN_DONE - T_FIRST_SPAWN, the time to spawn); `confirm_ms`
(T_ALL_CONFIRMED - T_FIRST_SPAWN, until all N are confirmed alive); `startup_exit_s` (wall - confirm_ms:
process start, loading, and process exit with a million actors to tear down, which the program cannot
timestamp because the clock stops being readable once it ends); on Linux `maps_peak` (highest line count of
`/proc/<pid>/maps` seen by a 20 ms sampler, so a lower bound) and `max_map_count` (`vm.max_map_count`). Wall
time from `/usr/bin/time` has 10 ms resolution on macOS.

A run counts as good when the exit status is 0 and the program printed `<n> actors alive`; otherwise the
`note` column holds the exit status, the count reached and the first line of standard error.

## How to run

On the machine being measured (the Mac, nix `~/silica`, pix `~/silica`), after building a compiler there:

```
cd benchmarking/million_default_spawns
./build.sh /path/to/silica-compiler            # builds every program at every size into build/<host>/
./run.sh                                       # REPEATS=5 per program and size; rows on standard output
./record.sh "after slice D, gen1"              # runs run.sh and appends to data/<host>.tsv
SIZES=1000000 REPEATS=1 ./run.sh               # one size
```

`build.sh` takes the compiler path explicitly and never uses the published compiler; it records the path and
its md5, which `record.sh` copies into every row. `data/<host>.tsv` rows: `date_utc host hostname cpu
page_size ram_mb compiler_md5 git record_note` followed by the `run.sh` columns. Nothing is committed for you.
`RUN_TIMEOUT` (seconds, default 600) caps each run.

## Linux needs

Every actor holds at least one mapping (its first stack chunk), and the record version holds a second one (the
state segment), so a million actors need more than one million mappings, two million for the record version,
plus the runtime's own. The program needs `vm.max_map_count` above that: the default is 65,530, and nix
reports 1,048,576 (read 2026-12-04), which a million default actors already exceed. These scripts change no
system setting. When the limit stops a run, a mapping fails, the actor ends with `(:explicit, :out_of_memory)`,
and the runtime writes a line naming the limit on standard error (§12); the run is recorded as failed with
that line in `note`, and the failure is the result to report, with `maps_peak` showing how far it got.

## Results so far

One run each at 1,000,000 actors, every actor having run one message (its first, which casts to the
collector). Times in seconds, peak resident in MB from `/usr/bin/time`.

| Host | Program | spawn | confirm | wall | peak resident |
| ---- | ------- | ----: | ------: | ---: | ------------: |
| Mac (Apple M4, 16 GB, 16 KiB pages) | scalar (`million_default_spawns`) | 3.17 | 3.47 | 3.70 | 4,292 |
| Mac (Apple M4, 16 GB, 16 KiB pages) | one record (`million_one_record_actors`) | 6.16 | - | 6.57 | 4,184 |
| nix (Ryzen 5 PRO 3400G, 13.9 GB, 4 KiB pages) | scalar | 10.06 | 10.11 | 10.99 | 8,612 |
| nix (Ryzen 5 PRO 3400G, 13.9 GB, 4 KiB pages) | one record | 16.63 | - | 18.00 | 12,334 |

On macOS the resident figure understates the footprint: a million 16 KiB first chunks is about 16 GB, far
more than the 4.3 GB reported, and the idle zeroed chunks appear to be compressed by the OS (this was not
measured). The figures are for actors that have each run one message.
