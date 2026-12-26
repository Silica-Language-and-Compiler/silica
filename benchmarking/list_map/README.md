# list_map: `fast_map` against `map`

Times the two list builtins that apply a function to every element: `fast_map`, which runs the function on the processor's vector unit, and `map`, which calls it once per element. Both return a new list (specification sections 5.6.4 and 5.6.5). The question is how much faster `fast_map` is, and how that depends on the element type, the function and the list length.

![Time per element of fast_map and map, by element type](fast_map_vs_map.svg)

## What is measured

Each program builds a list of N elements, applies one mapping step a number of times in a row (each time to the same source list), then prints the length and three elements. One kernel per program, written as a function literal:

| Element type | Kernels |
| --- | --- |
| `int64` | `x + 1`, `x * 3 + 7`, and a select: `case x > 500 of { true -> x - 500; false -> x }` |
| `float64` | `x * 1.5 + 2.0` |
| `int32`, `int16`, `int8` | `x + 1`, `x * 3 + 7` |

Each case is run at 1,000, 100,000 and 1,000,000 elements. For every case there are five programs that differ only in the mapping step, written by `gen.py`:

- `base`: builds the list and reads it, no mapping;
- `fast` and `map`: `fast_map[T, mem(normal)](xs, f)` or `map[T, T, mem(normal)](xs, f)` in a loop, 10,000,000 element-mappings per run (10,000 repetitions at 1,000 elements, 100 at 100,000, 10 at 1,000,000). These are short; they are used for the check that both builtins give the same results, not for the figures;
- `fastlong` and `maplong`: the same loops with the repetition count multiplied by a factor that depends on the element type. The figures come from these two.

`map` takes about 5 to 8 ns per element and `fast_map` 0.25 to 2 ns, so at 10,000,000 element-mappings both run for a tenth of a second or less, close to the base program, and the subtraction of the base time is swamped by noise. The long programs apply the mapping so often that its time is several times the base time. Nothing is reclaimed inside a program, so every repetition's result stays allocated (about 16.7 bytes per `int64` or `float64` element-mapping, 8.5 for `int32`, 4.5 for `int16`, 2.5 for `int8`); memory therefore limits the factors, and they are kept so that the largest program stays under about 3.5 GB resident.

| Element type | `maplong` factor | `maplong` element-mappings | `fastlong` factor | `fastlong` element-mappings |
| --- | ---: | ---: | ---: | ---: |
| `int64`, `float64` | 15 | 150,000,000 | 18 | 180,000,000 |
| `int32` | 20 | 200,000,000 | 40 | 400,000,000 |
| `int16` | 30 | 300,000,000 | 70 | 700,000,000 |
| `int8` | 40 | 400,000,000 | 150 | 1,500,000,000 |

Repetitions (factor times the short count) at 1,000, 100,000 and 1,000,000 elements: `int64`/`float64` `maplong` 150,000 / 1,500 / 150 and `fastlong` 180,000 / 1,800 / 180; `int8` `maplong` 400,000 / 4,000 / 400 and `fastlong` 1,500,000 / 15,000 / 1,500; the other types in proportion. The factors are in `params.py`, the only place they are set.

Expected run time of one `maplong` program, from the timings of the published run (5 to 8 ns per element): about 0.8 to 1.4 s for `int64` and `float64`, 1 to 1.8 s for `int32`, 1.5 to 2.7 s for `int16`, 2 to 3 s for `int8`. One `fastlong` program runs about 0.3 to 0.6 s. `fast_map` is so quick that one second would need more memory than is reasonable (5 times `int64` 180,000,000 element-mappings is 15 GB), so the `fastlong` mapping time is 3 to 6 times the base time instead of a second; that is enough for the two-spreads rule below but gives the `fast_map` figures a larger relative error than the `map` figures.

The time per element is (wall time of the long mapping program minus wall time of the baseline) divided by the number of element-mappings. Each program is run 11 times, in round-robin order (every program once per round) so a change in machine load hits all programs alike. The 11 wall times of a program are screened with Tukey fences: the quartiles are computed with `statistics.quantiles(w, n=4, method='inclusive')`, and a run outside `[Q1 - 1.5 * IQR, Q3 + 1.5 * IQR]` is dropped. The program's figure is the mean of the kept runs.

`analyze.py` refuses a figure (prints `n/a`, a `WARNING` line naming the case, and a text in the `warning` column of `table.tsv`) when the mapping time (long program minus base) is less than twice the spread (slowest minus fastest kept run) of the base program. A refused row means the machine was too noisy or the factors in `params.py` are too small for it.

`analyze.py` checks, when it is given the work directory, that `fast_map` and `map` printed identical results in all 30 cases (10 kernel and type combinations at 3 lengths), for the short and for the long programs (60 comparisons).

## Running it

```sh
./run.sh            # results stay in work/
./run.sh --publish  # the same, then copies them into data/ and the chart into this directory
```

Hosted hosts only: `apple_silicon_mac` and `linux_aarch64` (NEON), `linux_x86_64` (SSE2); `fast_map` is rejected with E2220 on the board targets and UEFI, so there is nothing to compare there. Run on the machine being measured, with as little else running as possible. The largest program peaks at about 3.5 GB resident (`int64`/`float64` `fastlong` at 1,000,000 elements: 180,000,000 element-mappings at 16.7 bytes plus the 0.4 GB the base program needs; `maplong` for the same types about 2.9 GB), so the machine needs at least 4 GB free. The programs run one at a time.

Expected total time: about 70 s per round (the 60 long programs about 60 s, the 90 short ones about 10 s), 11 rounds, so about 13 minutes of timing, plus a few minutes to compile and link 150 programs; about 15 to 20 minutes in all on an unloaded machine.

`SILICA_COMPILER` names the compiler (default `binaries/silica-compiler` at the repository root). `ROUNDS` sets the runs per program (default 11, from `params.py`) and `WORK` the work directory (default `work/` here, which is not committed). The steps, each usable alone:

| Script | Does |
| --- | --- |
| `params.py` | the lengths, repetition counts, per-type factors and default rounds, shared by `gen.py` and `analyze.py` |
| `gen.py OUTDIR MODES` | writes the programs (`base`, `fast`, `map`, `fastlong`, `maplong`) and `names.txt` |
| `build.sh WORKDIR` | copies `compiler/stdlib/Supervisor.silica` and `trials/lib_trial_support/trial_support_int64.silica` in, compiles every program (re-running the compiler while it exits 75 or 76), assembles and links |
| `timeit.py OUT.json ROUNDS DIR...` | runs every program ROUNDS times and writes the raw timings |
| `analyze.py TIMING.json OUT.tsv [WORKDIR]` | derives the table (outlier-removed, with the refusal rule above), prints it as Markdown, checks that both builtins printed the same |
| `chart.py [TABLE.tsv] [OUT.svg]` | draws the chart from the table (standard library only, no compiler needed); it fails if a row it needs was refused |

`run.sh` leaves its results in `work/` and does not touch `data/`; its last lines print the commands that copy `timing.json` and `table.tsv` into `data/` and the SVG here, or `./run.sh --publish` does the copy itself (overwriting the published run).

## Data

`data/timing.json` is the raw result: for each program, one entry per run of `[wall seconds, user seconds, system seconds, maximum resident set size in bytes, exit status]`. `data/table.tsv` is the derived table below plus peak memory, the spread of the kept runs (`(max - min) / min`, in percent), the number of runs dropped for the baseline, `fast_map` and `map` programs and, in a run made with the long programs, the mapping times, the base spread and the `warning` column. The published run is 11 runs per program with the `fastlong` and `maplong` programs, on an Apple silicon Mac.

## Results

Nanoseconds per element per mapping (mean of the kept runs, base subtracted), one Apple silicon Mac, one run of the benchmark (11 runs per program):

| element | kernel | length | fast_map ns/element | map ns/element | map / fast_map |
| --- | --- | ---: | ---: | ---: | ---: |
| int64 | `x + 1` | 1,000 | not measured¹ | 6.41 | not measured¹ |
| int64 | `x + 1` | 100,000 | 1.84 | 6.25 | 3.4x |
| int64 | `x + 1` | 1,000,000 | 1.98 | 6.53 | 3.3x |
| int64 | `x * 3 + 7` | 1,000 | 1.99 | 7.66 | 3.8x |
| int64 | `x * 3 + 7` | 100,000 | 1.87 | 7.13 | 3.8x |
| int64 | `x * 3 + 7` | 1,000,000 | 1.93 | 6.67 | 3.4x |
| int64 | `select on x > 500` | 1,000 | not measured¹ | 7.10 | not measured¹ |
| int64 | `select on x > 500` | 100,000 | 1.87 | 7.02 | 3.8x |
| int64 | `select on x > 500` | 1,000,000 | 2.02 | 6.85 | 3.4x |
| float64 | `x * 1.5 + 2.0` | 1,000 | 1.98 | 7.38 | 3.7x |
| float64 | `x * 1.5 + 2.0` | 100,000 | 1.97 | 6.80 | 3.5x |
| float64 | `x * 1.5 + 2.0` | 1,000,000 | 1.98 | 6.74 | 3.4x |
| int32 | `x + 1` | 1,000 | 1.13 | 5.87 | 5.2x |
| int32 | `x + 1` | 100,000 | 0.94 | 5.43 | 5.8x |
| int32 | `x + 1` | 1,000,000 | 0.91 | 5.74 | 6.3x |
| int32 | `x * 3 + 7` | 1,000 | 1.20 | 6.91 | 5.8x |
| int32 | `x * 3 + 7` | 100,000 | 1.27 | 6.18 | 4.9x |
| int32 | `x * 3 + 7` | 1,000,000 | 0.97 | 6.01 | 6.2x |
| int16 | `x + 1` | 1,000 | 0.63 | 5.20 | 8.3x |
| int16 | `x + 1` | 100,000 | 0.53 | 4.86 | 9.2x |
| int16 | `x + 1` | 1,000,000 | 0.47 | 4.85 | 10.3x |
| int16 | `x * 3 + 7` | 1,000 | 0.61 | 6.82 | 11.1x |
| int16 | `x * 3 + 7` | 100,000 | 0.60 | 6.12 | 10.2x |
| int16 | `x * 3 + 7` | 1,000,000 | 0.52 | 5.87 | 11.4x |
| int8 | `x + 1` | 1,000 | 0.36 | 5.17 | 14.4x |
| int8 | `x + 1` | 100,000 | 0.33 | 5.05 | 15.4x |
| int8 | `x + 1` | 1,000,000 | 0.23 | 4.90 | 21.2x |
| int8 | `x * 3 + 7` | 1,000 | 0.42 | 6.93 | 16.3x |
| int8 | `x * 3 + 7` | 100,000 | 0.32 | 6.57 | 20.4x |
| int8 | `x * 3 + 7` | 1,000,000 | 0.25 | 5.82 | 23.4x |

¹ Not measured. For these two cases the mapping time of the `fast_map` program (0.307 s and 0.372 s) was under twice the spread of the baseline program's runs (0.271 s), because the machine was under load, so the analysis refused the figure instead of printing a number that noise could account for. The `map` figure for the same cases is shown; the ratio cannot be formed.

The chart shows the `x + 1` kernel at 100,000 elements (float64: its own kernel).

## What the numbers show

- `fast_map` is faster in every case where it was measured (28 of 30), and the factor grows as the element gets narrower: 3.3 to 3.8 times for `int64`, 3.4 to 3.7 for `float64`, 4.9 to 6.3 for `int32`, 8.3 to 11.4 for `int16` and 14.4 to 23.4 for `int8`.
- `map` takes about the same time per element for every type, 4.85 to 7.66 ns. `fast_map` takes about 2 ns per element at 64 bits (1.84 to 2.02), 0.91 to 1.27 ns at 32 bits, 0.47 to 0.63 at 16 and 0.23 to 0.42 at 8. A 16-byte vector holds 2 elements of 64 bits, 4 of 32, 8 of 16 or 16 of 8, so each vector instruction handles more elements as the element narrows.
- The gap to `map` is now roughly a tenth of what it was (30 to 35 times for 64-bit elements and 150 to 250 for `int8` before). The old `map` spent most of its time allocating about 160 bytes per element; the new `map` builds its result in one block with one loop. What is left is the difference that specification section 5.6.4 gives: `map` calls the function once for every element, and each call costs a call and a return, while `fast_map` never calls the function but compiles its body into the loop as vector instructions, and each instruction works on 2 to 16 elements at once. At 64 bits that is a factor of about 3 to 4 (two elements per instruction, no call); at narrower widths the lane count adds to it.
- The kernel matters little for `fast_map` within a type. For `map` the heavier kernel `x * 3 + 7` costs about 0.3 to 1.8 ns more than `x + 1` for the narrow types (for example `int16` at 100,000 elements: 4.86 against 6.12) and up to about 1.3 ns more for `int64`. `float64` is the same as `int64`.
- Length matters little. The `fast_map` time per element for `int8` falls as the list gets longer (`x + 1`: 0.36, 0.33 and 0.23 ns at 1,000, 100,000 and 1,000,000 elements), as it does for `int16` (0.63, 0.53, 0.47); that is consistent with a fixed cost per `fast_map` call spread over more elements. `map` is flat or slightly lower at the longer lengths.

### `map` before and after

The two runs used the same cases. The old table is the run made before `map` was reimplemented.

| element | `x + 1` at 100,000 elements, old `map` ns/element | new `map` ns/element | old memory per element mapped | new memory per element mapped |
| --- | ---: | ---: | ---: | ---: |
| int64 | 68.83 | 6.25 | about 160 bytes | about 16 bytes |
| int32 | 64.12 | 5.43 | about 145 bytes | about 8 bytes |
| int16 | 61.33 | 4.86 | about 140 bytes | about 4 bytes |
| int8 | 58.21 | 5.05 | about 135 bytes | about 2.5 bytes |

Time per element fell by a factor of 11 to 13 for every type (old 54 to 75 ns, new 4.9 to 7.7 ns over the whole table). `fast_map` did not change (old 0.24 to 2.29 ns, new 0.23 to 2.02).

Memory per element mapped is computed as (peak resident memory of the mapping program minus peak resident memory of the baseline program of the same case) divided by the number of element-mappings in the program, with 1 MB taken as 1,048,576 bytes. The new run's counts are the repetition counts of `params.py` times the list length (for `int64` at 100,000 elements: 1,500 repetitions of `maplong`, 150,000,000 element-mappings); the old run did 10,000,000 element-mappings in every `map` program. The old run's baseline peaks were not saved, so the new run's baseline peaks (the same programs) were used for the subtraction; this is an approximation, and since the old programs mapped only 10,000,000 elements the 1,000,000-element cases, where the baseline is 250 to 400 MB and the subtraction matters most, come out up to 15 bytes higher than the 1,000- and 100,000-element cases, which agree with each other; the old figures in the table are from the 100,000-element cases. The new figures agree across lengths to within about 1 byte. The new `map` and `fast_map` use the same memory per element mapped, which is the size of the result list: 16 to 17 bytes for `int64`, 8 to 9 for `int32`, 4 for `int16`, 2 to 3 for `int8`. The old `map` used 10 times as much for `int64` and about 18 to 56 times as much for the narrower types. The absolute peaks in the table are larger than in the old table only because the new programs repeat the mapping more times (150 to 400 million element-mappings for `map` against 10 million) and nothing is reclaimed inside a program.

## Caveats

- Load. The machine was not idle: the load average was about 4.9 at the start of the run and 2.7 at the end, from another job unrelated to this one. The run took about 14 minutes.
- Two cases are not measured. `fast_map` for `int64` `x + 1` and for the `int64` select, both at 1,000 elements, was refused by the rule above (mapping time under twice the baseline spread, here 0.271 s), a consequence of that load. The other 28 cases passed it. The nearby cases (the same kernels at 100,000 and 1,000,000 elements, and `x * 3 + 7` at 1,000) give 1.84 to 2.02 ns, so nothing suggests those two would be different, but the table does not claim it.
- Spread. The kept runs of the `map` programs differ by 1 to 26 percent between slowest and fastest (columns `*_spread_pct` in `data/table.tsv`; 25 of 30 under 20 percent). The `fast_map` programs differ by 7 to 133 percent, 11 of 30 by 45 percent or more, mostly the narrow types where the mapping is only 0.3 to 0.6 s of a longer run and the baseline spread (up to 0.27 s) is a large part of it. A `fast_map` figure is therefore good to tens of percent in the worst rows, and so is its ratio; the `map` figures are good to roughly 10 to 25 percent. The differences between types (a factor of 3 to 23) are far larger than that, and the order of the types is the same in every row, but differences of 10 or 20 percent between single rows (for example between two lengths or two kernels) are not significant.
- Nothing is reclaimed inside the programs, so every repetition's result stays allocated, for `map` and `fast_map` alike. The time includes allocating and first touching the result lists, not only the arithmetic, so the ratios are lower bounds on the speed-up of the arithmetic itself. The memory limits the repetition counts, which is why `fast_map` programs run only 0.3 to 0.6 s.
- One machine, one run of the benchmark. Other processors, memory systems and loads will give other numbers, and the SSE2 lowering on `linux_x86_64` and the ESP32-S3 lowering were not measured. Apple silicon Mac only.
- The kernels are short. A function with more arithmetic per element would make the `map` time grow with the work and the `fast_map` time grow with the work divided by the lanes, and `map` would also pay for whatever the function calls.
- Results: `fast_map` and `map` printed identical results in 60 of 60 comparisons (30 cases, short and long programs).
