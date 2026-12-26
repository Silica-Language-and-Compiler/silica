# Trial targets: where `make integrate` runs the trials

`make integrate` can run the trials in several places, and in several places at once:

| Target | Compiler | Where the programs run |
| ------ | -------- | ---------------------- |
| `host` | `binaries/silica-compiler` | this machine (the Mac: key `macos_applesilicon`; a Linux machine: its own `linux_*` key) |
| `linux_aarch64` | the compiler built on that machine (`~/silica/binaries/silica-compiler` there) | the Raspberry Pi ("pix"), reached over ssh: remote hosted |
| `linux_x86_64` | the compiler built on that machine | the x86-64 Linux machine ("nix"), reached over ssh: remote hosted |
| `ESP32-S3_raw` | `binaries/silica-compiler-ESP32-S3_raw` | the ESP32-S3 boards on USB (two: whole suites in parallel, one per board), bare metal |
| `STM32-L476RG_raw` | `binaries/silica-compiler-STM32-L476RG_raw` | an ST NUCLEO-L476RG over its ST-LINK, bare metal (see below) |

A board target is defined by `<target>.conf` in this directory. The software each target needs is
listed in [docs/required-software.md](../../docs/required-software.md). A remote hosted target is a
line of `.silica_build_hosts` in the repository root (`<target> <user@host|local> <path>`, gitignored,
mode 600, never committed or printed); `programmer_tools/build_all_platforms.sh` writes it.

## Host skip lists: `<platform>.skip`

`trials/targets/apple_silicon_mac.skip`, `linux_aarch64.skip` and `linux_x86_64.skip` (the emit target
name) skip single trials of a hosted run, in the board `.skip` format: `<suite>/<trial-stem>`, then a
tab and the reason; `#` lines are comments. A listed trial is not compiled, assembled or run on that
platform: `silica_compiler.mk` moves its `<stem>.silica` aside while that directory's integrate runs
(and moves it back, also after an interrupted run), the log prints `SKIPPED trial: ...`, and the report
adds a `skipped trials:` list. It is never counted as a pass or a failure. It applies to a whole-tree run,
`TRIAL_SUITES` and a CI shard (CI runs `make integrate`), and needs a suite whose makefile builds
`silica.config` from the `*.silica` files in its directory. The tree-level report does not repeat the
per-suite lists; they are in each suite's log and report. No file means nothing is skipped.

## Choosing the target

```
make integrate                                   # interactive: asks; Enter = host
make integrate TRIAL_TARGET=host                 # this machine, no question
make integrate TRIAL_TARGET=linux_x86_64         # the nix machine: sync, then its own run there
make integrate TRIAL_TARGET=ESP32-S3_raw         # the board
make integrate TRIAL_TARGET=all                  # host + both remotes + both boards, all at the same time
make integrate TRIAL_TARGET=both                 # host + the boards (the old spelling, now in parallel)
make integrate TRIAL_TARGET="ESP32-S3_raw STM32-L476RG_raw linux_x86_64"    # a list (spaces or commas), in parallel
make -C case_addition integrate TRIAL_TARGET=ESP32-S3_raw     # one suite on the board
make integrate TRIAL_TARGET=ESP32-S3_raw TRIAL_SUITES="base list_addition"   # some suites
make integrate TRIAL_TARGET=linux_aarch64 TRIAL_SUITES="base"                # some suites, on the Pi
```

An interactive `make integrate` (in `trials/` or in a suite) asks first:

```
Select the trial target (make integrate):
  1) host   this Mac (Apple Silicon), binaries/silica-compiler  [default]
  2) linux_aarch64   Linux AArch64 (pix), remote hosted: sync, then its own binaries/silica-compiler
  3) linux_x86_64   Linux x86-64 (nix), remote hosted: sync, then its own binaries/silica-compiler
  4) ESP32-S3_raw   ESP32-S3 board over USB (bare metal), binaries/silica-compiler-ESP32-S3_raw
  5) STM32-L476RG_raw   ST NUCLEO-L476RG over ST-LINK (bare metal), binaries/silica-compiler-STM32-L476RG_raw
  6) all   every target above, at the same time (the host run, the remote runs and the boards)
Number(s) or name(s) [host]:
```

Several numbers or names may be typed. It never asks, and runs on the host, when there is no terminal
(CI, `nohup`, pipes), with `SILICA_TARGET_PROMPT=0`, or when `SILICA_COMPILER=` is given on the command
line (so `make trials-gen1` / `trials-gen2` behave as before).

### Several targets at once

`all`, `both` and a list run every selected target at the same time, each with its own lock, log and
report. Output of the runs goes to `trials/.target/<target>/.all.log` (the host's, to
`.target/macos_applesilicon/.all.log`) instead of the terminal, and a combined summary ends the run:

```
TARGET               STATUS   PASSED    FAILED    REPORT / REASON
host                 PASS     1234      0         /Volumes/.../trials/.integrate_report.macos_applesilicon
ESP32-S3_raw         FAIL     900       3         .../trials/.integrate_report.ESP32-S3_raw
linux_aarch64        SKIPPED  -         -         ssh key authentication to the linux_aarch64 machine failed ...
```

(one row per target: PASS, FAIL or SKIPPED, the counts from its report, and the report path or the
reason). The exit status is non-zero when any target failed. A target whose prerequisite is missing is
SKIPPED with the reason and does not stop the others: no board attached or the board tools missing, the
board compiler not built, the ssh key rejected (`ssh -o BatchMode=yes`, never a password prompt), a remote
not listed in `.silica_build_hosts`, or another run of that same target in progress. A skip is not a failure.
A single target that cannot run stops with the same message and a non-zero status.

**Memory.** The host run peaks at 6-8 GB of RAM (the compiler units). Two host-compiler runs at once on
one machine would need 12-16 GB, so a host run is never started twice (the lock refuses it); in `all`
only one Mac host run exists, and the remote runs use the remote machines' memory.

## One run per target

Each target has its own lock, the directory `trials/.integrate.lock.<target>`, where `<target>` is the
board target, the remote target, or for the host run the machine's own key (`macos_applesilicon`,
`linux_aarch64`, `linux_x86_64`). The Mac host run, ESP32, Nucleo and the two remote runs can therefore all
run at the same time. A second run of the SAME target, from any terminal, stops at once and names the
holder:

```
❌❌ another trial run of target ESP32-S3_raw is in progress: trials (started 2026-09-13 04:14:15, pid 52309).
```

A lock is released when the run ends, including after Ctrl-C; one whose process no longer exists is
taken over by the next run (an old single `trials/.integrate.lock/` directory from before this scheme is
ignored and can be deleted). A multi-target run takes every selected lock with its own pid and the runs
it starts share them (`SILICA_INTEGRATE_LOCK_PID`). `bash trials/targets/trial_target.sh status` lists the
holders. `run_one_trial.sh` takes its target's lock too, so a one-trial board check can run beside the
other target's integrate run.

## Remote hosted targets

`TRIAL_TARGET=linux_aarch64` (or `linux_x86_64`) does, from the Mac:

1. `ssh -o BatchMode=yes ... true` to the machine; when key authentication fails the run stops (or the
   target is skipped in a multi-target run) with a message, never a hang or a password prompt.
2. Syncs this tree with `programmer_tools/sync_to_hosts.sh --apply --targets <target>` (pulls that
   platform's goldens back, deletes what this tree no longer has, pushes; built artifacts and
   `binaries/` are never touched). `TRIAL_REMOTE_SYNC=0` skips this step.
3. Runs `cd ~/silica/trials && make integrate TRIAL_TARGET=host JOBS=... SDS_JOBS=...` on the machine (with
   `TRIAL_SUITES` when given): the machine's own host run with its own compiler and its own lock there.
   `JOBS` defaults match `programmer_tools/run_trials_all_platforms.sh` (Pi 2/1, nix 3/1; `PI_JOBS`,
   `PI_SDS_JOBS`, `NIX_JOBS`, `NIX_SDS_JOBS` override).
4. Streams the remote output (and keeps it in `trials/.target/<target>/.integrate_log`) and copies the
   remote's `.integrate_report.<target>` to `trials/.integrate_report.<target>` here.

`SILICA_REMOTE_DRY_RUN=1` checks ssh, runs the sync as a dry run (nothing changes anywhere) and prints
the remote command instead of running it. If the Mac run is stopped, a remote run that already started
keeps going on its machine (its own lock there refuses a second one).

## What every run writes

A run's files carry its target's name so no run can overwrite another's:

| File | Written by |
| ---- | ---------- |
| `<trial>.<target>.sout` next to each trial | the host run (`<target>` = `macos_applesilicon`, `linux_aarch64` or `linux_x86_64`, the machine's own) and each board run |
| `.integrate_report.<target>`, `.integrate_log.<target>` in the directory run (the trials root for a whole-tree run; a suite directory also gets its own) | every run; for a remote target the report is the remote's own |
| `trials/.target/<target>/` | a board run's work area, a remote run's log and sync lists, a multi-target run's `.all.log` |

The goldens keep their names (`<trial>.scout`, the unsuffixed `.ascomp` for Apple Silicon,
`<trial>.<platform>.ascomp`). The plain `.integrate_report` / `.integrate_log` / `.integrate_*` files of a
host run are that run's internal bookkeeping (the suites read each other's); the `.<target>` copies are
the ones to read and the ones nothing else writes. Old `<trial>.sout` files from before this scheme are
ignored (gitignored); delete them with `find trials -name '*.sout' -not -name '*.*.sout' -delete`.

## What a board run does

Before compiling anything it checks that the board compiler exists, that the board tools are
installed, and that a board answers on USB: every attached board of the conf's port list (the
ESP32-S3 target lists two, see "Several boards" below), or the one `BOARD_PORT` names, or for a conf
without a list the single USB serial port (an interactive run asks when there are several), and, when
`BOARD_MAC` is set, that the board has that MAC. Any failure stops the run with one line saying what
is missing.

Then, for each suite, [board_suite.sh](board_suite.sh):

1. compiles the suite's sources with the board compiler, all in one run as the host suites do,
   in a work area under `trials/.target/<target>/<suite>/`;
2. for each program trial, builds an image with the board runtime (`board/tools/build_image.sh`),
   loads it into the board's RAM and runs it (`board/tools/run_on_board.py`; nothing is written
   to flash), and compares its output and exit status with the trial's `.scout`, as the host does
   (`diff -Bw`; through the suite's `compare_scout_multiset.sh` for a trial marked
   `<stem>.scout.multiset`, whose actor failure reports are compared as a set with their pointers
   folded (in supervisors_addition, record_shapes_actors_addition and device_actor_addition that
   script is `../compare_scout_unordered.sh`: the FailureReporter prints reports asynchronously, so
   report blocks and the other lines are both compared as multisets, the exit status last and
   exact; the marker is honoured for a `<stem>.<target>.scout` golden too); through the suite's `compare_scout_normalized.sh` when it has one: that folds the
   addresses in a process-fatal report line, `[silica] fault at <PTR>` / `[silica] abort: <reason> at
   <PTR>`, which differ between the board and the host; see
   [runtime_failure_reporting.md](../../compiler/design_documents/runtime_failure_reporting.md)).
   A standard-library module the suite's Makefile adds to its `silica.config`
   (`echo "../../compiler/stdlib/<Module>.silica"`, as `supervisors_addition` does for
   `Supervisor`) is compiled with the programs too;
3. compiles each compile-failure trial (`.golden_fail`) alone and compares the diagnostics.

Suites run in parallel, so compiles overlap; the board runs one trial at a time (with several boards,
each board runs one whole suite at a time: see below). A board trial takes
about 1 to 3 seconds on the board. Most trials compile in a fraction of a second; a few very large
programs (deep_frame_spill_addition) take about 10 seconds each. A whole-tree board run takes hours;
the Mac is kept awake while it runs (`caffeinate`).

If the board stops answering during a run, the remaining trials are reported as not run (one line
per suite) instead of as thousands of failures.

### What it compares, and what it leaves alone

- Program output: the board's output and exit status are compared with the same `.scout` as the
  host. The assembly is not compared on the board target (there are no Xtensa `.ascomp` goldens).
- A real, reviewed difference between the host and the board can be recorded as
  `<trial>.<target>.scout` (or `.golden_fail`) next to the trial; it is used instead of the shared
  golden. Such files are written by hand, never generated.
- A `<trial>.max_rss_mb` peak-memory ceiling (see [../README.md](../README.md), "Peak memory
  ceiling") is host only and is ignored here: the board run compares output only, so a trial
  whose leak shows only in host RSS passes on the board when its output matches.
  The same goes for a `<trial>.slow_stderr` marker (slow standard-error reader); the suite that uses
  it, `actor_end_slow_stderr_addition`, is skipped.
- The board's own outputs are written next to each trial as `<trial>.<target>.sout` and
  `<trial>.<target>.cur_fail`. Nothing the host run writes is touched: the host's `.sams`,
  `<trial>.macos_applesilicon.sout` (its own key), logs and reports stay as they were.
- The report is `trials/.integrate_report.<target>` (a suite run also leaves a copy in the suite);
  the full log is `trials/.target/<target>/.integrate_log`.

### What it does not run

[`<target>.skip`](ESP32-S3_raw.skip) lists the suites and single trials a target skips, each with a
reason (`target:` the board cannot run it; `driver:` the board driver does not handle that suite's
layout yet). Subdirectories with their own Makefile (the multi-file trials under
error_enforcement_addition) are skipped automatically. Skips are reported, never counted as passes.

A suite with a `guest_c_sources` file (transport_ble_board_addition) has programs that call ESP-IDF's
libraries through a Fifi wrapper. The file lists the wrapper's C sources, one path per line relative to
the repository root. On `ESP32-S3_idf` the driver compiles each into every program's image as ESP-IDF
code; for the compile it links each source's directory under `dangerous_exposure_source/` (the `.meta`
files resolve there) and gives every `.meta`'s `link_library` an archive that holds only its symbols,
which the compiler's existence check wants. On a target whose board tools are not the guest's the
suite's programs are skipped: bare metal has no ESP-IDF. Its goldens are `<trial>.ESP32-S3_idf.scout`.

## Several boards

`ESP32-S3_raw` has two boards on this Mac. `TARGET_PORTS` in [ESP32-S3_raw.conf](ESP32-S3_raw.conf)
names each board once, by its USB-UART bridge port (`/dev/cu.usbserial-120 /dev/cu.usbserial-110`). A
run (`make integrate TRIAL_TARGET=ESP32-S3_raw`, over `TRIAL_SUITES` or the whole tree, and so also
`programmer_tools/run_trials_all_platforms.sh --board`) uses every one that is attached and answers:

- **Whole suites per board.** The suites are a queue. Each board takes the next unstarted suite, runs
  ALL of its trials, one at a time, and then takes the next. A suite is never split across boards, so
  every `<trial>.ESP32-S3_raw.sout` of a suite comes from one board.
- **Order.** Longest suite first, by the per-suite times of the previous run over several boards
  (`trials/.target/<target>.suite_times`, written at the end of such a run); suites with no recorded
  time follow in the usual order. The queue is handed out in that order (a suite takes a board only
  when every earlier suite has taken one), so the order is the load balance.
- **One run, one lock.** The run lock stays one per target (`.integrate.lock.ESP32-S3_raw`); the one run
  drives both boards. The progress line (`✅✅ n ❌❌ n`) and the watchdog are shared: a mark from either
  board counts, so the watchdog fires only when neither board has finished a check for its period.
- **Own files per board**, under `trials/.target/<target>/.board/<id>/` (`<id>` is the port without
  `/dev/cu.`): the run lock (`lock`), the lost marker (`lost`) and a copy of the assembled runtime
  (`rt/`). Each suite's work directory is the suite's own as before, and the outputs beside the trials
  (`<trial>.ESP32-S3_raw.sout`) are untouched in meaning. `.board_assign` (suite, board, start, end,
  seconds, status) records who ran what.
- **Missing or failing boards.** A listed port that is absent is skipped, a board that fails its check
  (`run_on_board.py --probe`, with `--expect-mac` when its port has a MAC in `TARGET_PORT_MACS` /
  `BOARD_PORT_MACS`) is dropped, and two ports reporting one MAC are one board, used once; each gets
  one `note:` line in the run's header and the run goes on with the rest. A board that stops answering
  mid-run takes no further suites; its current suite is reported failed (trials not run: the board became
  unavailable), exactly as a single-board run reports it, and the other board carries on with the
  queue. Nothing is rerun elsewhere. If every board is lost, the suites still waiting fail at once.
- **One board.** `BOARD_PORT=<port>` uses that board alone, and a run in which only one listed board is
  usable behaves as it always did: suites compile in parallel and queue for the board's run lock, the same
  output, no pool.
- **The report.** `trials/.integrate_report.<target>` is one merged report in the usual format and totals;
  a `boards:` section before the `log:` line says which board ran each suite and each board's time on the
  board (the same section ends the run's terminal output):

```
boards: 2 used; every suite ran whole on one board, one suite at a time per board
  usbserial-120 (/dev/cu.usbserial-120): 3 suites, 2m 31s on the board
      monitors_addition                              1m 20s
  usbserial-110 (/dev/cu.usbserial-110): 2 suites, 2m 05s on the board
  wall clock from the first suite to the last: 2m 33s
```

Settings: `TARGET_PORTS` (the list), `TARGET_PORT_MACS` (`"<port>=<mac> ..."`), `TARGET_PORT_ALIASES` (other
ports of listed boards, such as the first board's native USB-C connector `/dev/cu.usbmodem1401`, which has
the same MAC as its UART bridge; never taken as a board), overridden by `BOARD_PORTS`, `BOARD_PORT_MACS`,
`BOARD_PORT`. `BOARD_MAC` names one board's MAC, so it is accepted only with a single port; use
`BOARD_PORT_MACS` for several. With a port list, ports are never auto-detected. For a target without one
(the Nucleo), auto-detection skips every port another conf lists, aliases included, so the second ESP32-S3
or the first one's native USB never counts as the Nucleo's `/dev/cu.usbmodem*`.
`bash trials/targets/trial_target.sh boards <target>` lists a target's boards and whether each is attached
(`run_trials_all_platforms.sh --list` prints it). [gen_board_ascomp.sh](gen_board_ascomp.sh) uses no board;
[run_one_trial.sh](run_one_trial.sh) takes the first listed board that is attached and answers (or `BOARD_PORT`).
The mechanism is a port list per board target, nothing ESP32-specific; [board_pool.sh](board_pool.sh) is the pool.

## Target STM32-L476RG_raw (ST NUCLEO-L476RG)

```
make integrate TRIAL_TARGET=STM32-L476RG_raw TRIAL_SUITES=base      # stage 1: base only
bash trials/targets/run_one_trial.sh STM32-L476RG_raw base test     # one trial, same code path
```

- Prerequisites: Homebrew `openocd`, `stlink` (`st-info`) and `arm-none-eabi-gcc` (which brings
  `arm-none-eabi-nm`), plus a Python with pyserial (the ESP-IDF environment, as for the ESP32).
  The preflight checks them, then `st-info --probe` must show exactly one ST-LINK (serial
  `066CFF343654393143174720`, or `BOARD_ST_SERIAL`); the probe line is `port chip serial`.
- Port: `BOARD_PORT`, else `/dev/cu.usbmodem1303` when it exists, else the single `/dev/cu.usbmodem*` that no other target's conf claims.
  `/dev/cu.usbserial*` (the ESP32 board) is never a candidate, and `run_on_board.py` refuses it even
  when named, so a stale `BOARD_PORT` meant for the ESP32 stops the run instead of reaching that board.
- RAM only: `board/tools/run_on_board.py` opens the console, then runs OpenOCD (`reset halt`,
  `load_image <elf>`, the wall clock `mww`, `resume <_start>`, `shutdown`). Nothing is written to flash.
  Images are `.elf` (`TARGET_IMAGE_EXT=elf` in the conf; the ESP32 uses `.bin`).
- Assembly goldens are `<trial>.st_nucleo.ascomp` (the `TARGET_ASCOMP_PLATFORM` of the conf, and the
  `silica_golden_name_for_target` row of `project_makefiles/platform/platforms.mk`, which
  `trials/silica_compiler.mk` uses for `ASCOMP_EXT`). They do not exist until `gen_board_ascomp.sh
  STM32-L476RG_raw` writes them after a green run; before that every trial also reports
  "has no .st_nucleo.ascomp file". The assembly check is off by default (output only); `TRIAL_CHECK_ASCOMP=1` on the make command line (or `run_one_trial.sh --check-ascomp`) turns it on, and then the missing-golden failure above applies. `BOARD_ASCOMP=off` still removes the check even when it is on.
- [STM32-L476RG_raw.skip](STM32-L476RG_raw.skip) skips every suite but `base` for now (the runtime has no
  message copier, call, failure reports yet); delete a suite's line to widen the run.

### STM32-L476RG_raw in QEMU (no board)

```
SILICA_BOARD_EMULATOR=qemu make integrate TRIAL_TARGET=STM32-L476RG_raw                     # every suite, no board
SILICA_BOARD_EMULATOR=qemu bash trials/targets/run_one_trial.sh STM32-L476RG_raw base test  # one trial
```

- With `SILICA_BOARD_EMULATOR=qemu` (as for `STM32-L476RG_raw` in CI; CI builds the ESP32-S3_raw compiler but runs no ESP32 trials, because Espressif QEMU lacks a CPU behaviour the runtime uses, so those run locally on the boards) the same target builds every image for
  QEMU's STM32L4x5 model and runs it in `qemu-system-arm` instead of on the Nucleo: same compiler, goldens
  and skip list. The conf's `TARGET_EMULATOR_*` settings replace the board's preflight (any Python 3,
  `qemu-system-arm` and the Arm toolchain instead of pyserial, OpenOCD and stlink); the port is the pseudo
  port `qemu` and the probe checks that QEMU has the `b-l475e-iot01a` machine.
- It is the same target as the board run: one lock, mirror, `<trial>.STM32-L476RG_raw.sout` and report, so the
  two never run at once; the report's `board:` line says which one ran.
- Programs run `TARGET_EMULATOR_RUN_SLOTS` (4) at a time, one QEMU each (`BOARD_RUN_SLOTS=N` overrides; the
  board keeps one). How the image is loaded and what the model leaves out:
  [compiler/src/emitter/STM32-L476RG_raw/board/QEMU.md](../../compiler/src/emitter/STM32-L476RG_raw/board/QEMU.md).

`run_one_trial.sh <target> <suite> <stem>` runs one program or compile-failure trial through
`board_suite.sh` (`BOARD_ONLY_STEM`), prints the diff on a mismatch, keeps its work area (`--work <dir>`
or a new directory under `$TMPDIR`) and works for both board targets. It refuses to start while a
`make integrate` run of the same target holds that target's lock.
- An emulator-only run skips the suites and trials of `STM32-L476RG_raw.hardware_only` (reported as `SKIP`, with the
  reason); CI's board shards are such runs. `SILICA_BOARD_RUN_HARDWARE_ONLY=1` runs them in the emulator anyway.

## Mixed pools: boards and emulators in one run

`SILICA_BOARD_POOLS=mixed` makes one run of a board target use BOTH environments at once: its physical board and its
emulator (`qemu-system-arm` for `STM32-L476RG_raw`). **Only `STM32-L476RG_raw` has an emulator pool.** Every ESP32-S3 image faults
in Espressif QEMU at start (owner's decision), so ESP32-S3 trials are never run there: `SILICA_BOARD_POOLS=mixed` with
`TRIAL_TARGET=ESP32-S3_raw` alone is refused with that message (run it in the ordinary hardware mode, both boards: unset the variable);
inside `all`, a list, or `run_trials_all_platforms.sh --board --board-pools mixed` the ESP32-S3 runs in its ordinary hardware mode
on both boards while the Nucleo runs mixed. The owner's rule: the emulators and the
boards are both to be used; what an emulator cannot model runs on hardware; and when a trial fails in an emulator the board is asked.
There is still ONE set of trials: the same sources, the same goldens and the same `<target>.skip` in both pools. No file here
adds, removes or changes a trial for the emulator.

```
make integrate TRIAL_TARGET=STM32-L476RG_raw SILICA_BOARD_POOLS=mixed             # the whole tree, the Nucleo + QEMU
make integrate TRIAL_TARGET=STM32-L476RG_raw SILICA_BOARD_POOLS=mixed TRIAL_SUITES="base timers_addition int8_addition"
bash programmer_tools/run_trials_all_platforms.sh --board --board-pools mixed [--compiler STM32-L476RG_raw=<path>]   # ESP32-S3 hardware, Nucleo mixed
```

Unset (or `hardware`) everything works as before: hardware only, or `SILICA_BOARD_EMULATOR=qemu` for the emulator only. In mixed
mode `SILICA_BOARD_EMULATOR` and `BOARD_RUN_SLOTS` are ignored (each pool sets its own); `BOARD_PORT(S)`, `BOARD_SILICA_COMPILER` and
`BOARD_NORMAL_COMPILER` apply to both pools; `TRIAL_SUITES` restricts the run first, then the suites are routed.

**Routing: `<target>.hardware_only`.** [STM32-L476RG_raw.hardware_only](STM32-L476RG_raw.hardware_only) lists, in the `.skip` format (`<suite>` or `<suite>/<trial-stem>`, a tab,
a reason), what must run on the board because the emulator does not model it: peripherals (GPIO, USART2, RCC), timers and clocks, memory ordering. Everything not listed runs in the emulator. A listed suite
still runs, on hardware; nothing leaves the set. A `<suite>/<trial>` entry sends only that trial to the board and its suite's other
trials to the emulator (both pools compile the whole suite, so atoms and code are the suite's). Where the evidence that an emulator
is faithful is unclear the entry is on the board. Typos are errors (every entry must name an existing suite or trial). A target with no
`.hardware_only` has no emulator pool (`ESP32-S3_raw`, `ESP32-S3_idf`): alone it is an error, inside `all` or a list it runs on its boards and says so.

**What runs.** After the preflight of both pools, the hardware pool (the Nucleo) and the emulator pool start together. The emulator pool runs
`SILICA_MIXED_EMULATOR_SLOTS` programs at once, default half the logical CPUs. A suite's programs are not run one after the other in
this pool: a window of that many programs of each suite is in flight, and a set of that many work slots shared by all suites bounds
the image builds and QEMUs together (`BOARD_PARALLEL_PROGRAMS=1`, set by the pool; `board_suite.sh run_programs`). Before this, only
as many programs ran as there were suites in flight, so 4 slots were mostly idle. Each is the ordinary board run with its own work directory, `trials/.target/<target>/pool_hardware/` and
`pool_emulator/` (own make, locks `.board.lock*`, runtime cache `.rt`, queue, progress marks, watchdog), and its log
`pool_hardware.log`, `pool_emulator.log`; a terminal shows one combined line. Locks: the target's own `.integrate.lock.<target>` plus
`.integrate.lock.<target>.hardware` and `.emulator` (`trial_target.sh status`). The emulator's output is written beside the trial
as `<trial>.<target>.qemu.sout`, the board's as `<trial>.<target>.sout`: a suite (or trial) belongs to exactly one pool in a run, so
no output file or work directory is written by two pools; the board's `.sout` is never overwritten by an emulator run.

**Emulator failures are verified on the board.** When the pools are done, every program trial that failed in the emulator (output
mismatch, hang or timeout, runner failure, image-build failure, not run because QEMU was lost; not golden or compile problems) is
rerun on the board, through the same pool logic (`pool_verify/`), with its whole suite compiled as in a full
run. The queue is the hardware pool's end: the boards are busy with the hardware-only suites until then (starting a verification
while that pool still runs is a possible refinement). `SILICA_MIXED_VERIFY=0` turns the rerun off: emulator failures then count as failures.
The list is kept in `trials/.target/<target>/emulator_failures.list`.

**The merged report** (`trials/.integrate_report.<target>`, `trials/.target/<target>/.integrate_report`; written by
[mixed_report.sh](mixed_report.sh)) has the usual `success:` and `fail:` lines, a `pools:` block, `failures:` and `suites by pool:` which
names the pool that ran every suite (and trial split). For each trial that failed in the emulator it shows both results:

- `failed in QEMU, PASSED on board`: an emulator difference. Listed in its own section, NOT in `fail:`; the board's pass counts as a
  success. The emulator's output is kept (`<trial>.<target>.qemu.sout`) next to the board's, and a suggestion line says that the
  trial may belong in the target's `.hardware_only`.
- `failed in QEMU, FAILED on board`: a real failure. Counted once, with the board's expected/actual (diff) under `failures:`.
- no board result (the verification could not run it): counted as the emulator failure.

**Preflight.** Before anything is built or started (before the host run too, with `run_trials_all_platforms.sh --board-pools mixed`,
and for every selected board target) both pools are checked: the compiler, the board tools, EVERY listed board attached and answering
(a missing listed board is an error, not a note; name the boards you have with `BOARD_PORTS`), and the emulator
(`qemu-system-arm` 9.1+ given by `SILICA_QEMU_ARM`, else on `PATH`, with the `b-l475e-iot01a` machine, and the Arm tools). A failure names what is missing and where to install it, exits 1 (never SKIPPED) and nothing runs; there is no fallback to one
pool. `bash trials/targets/trial_target.sh mixed-check STM32-L476RG_raw` does just that check (it probes the boards).

### Rerunning trials on the board after a fix

```
make integrate TRIAL_TARGET=STM32-L476RG_raw BOARD_RERUN_TRIALS=trials/.target/STM32-L476RG_raw/emulator_failures.list
make integrate TRIAL_TARGET=STM32-L476RG_raw BOARD_RERUN_TRIALS=my_trials.txt      # suite/trial per line, # comments, a bare suite = all of it
bash trials/targets/run_one_trial.sh STM32-L476RG_raw timers_addition send_after_fires_once_not_early   # one trial
```

`BOARD_RERUN_TRIALS=<file>` runs only the listed trials, on the physical boards (it refuses `SILICA_BOARD_EMULATOR=qemu`), each with its
suite compiled whole, and writes `<trial>.<target>.sout` and its own report, `trials/.integrate_report.<target>.rerun` (it never replaces the report of a full or
mixed run, `trials/.integrate_report.<target>`; the rerun says so when it ends). The file is searched as given, then from the
repository root and from `trials/`. Work directory: `trials/.target/<target>/pool_rerun/`.

### The emulator (`qemu-system-arm`)

It needs `qemu-system-arm` 9.1 or later (the STM32L4x5 model; machine `b-l475e-iot01a`) and the Arm toolchain. The preflight, the
trial runner (`run_in_qemu.py`) and `run_one_trial.sh` all take it from `SILICA_QEMU_ARM`, and only without it from `PATH`.
**On this Mac the emulators are already installed under `/Volumes/2T/tools`; nothing is installed with Homebrew:**

```
export SILICA_QEMU_ARM=/Volumes/2T/tools/qemu-arm/install/bin/qemu-system-arm      # the Nucleo emulator (mixed and emulator-only runs)
export SILICA_QEMU=/Volumes/2T/tools/qemu-esp32/qemu/bin/qemu-system-xtensa        # Espressif's: only SILICA_BOARD_EMULATOR=qemu on ESP32-S3_raw, which faults at start
bash trials/targets/trial_target.sh mixed-check STM32-L476RG_raw                   # boards and emulator, no trial
```

Elsewhere (a CI-like machine) the emulators come from the CI install scripts, which are the way to obtain them:
`.github/scripts/install_stm32_emulator.sh` (Homebrew on macOS, a pinned build on Linux) and `.github/scripts/install_esp32_emulator.sh`
(unused by CI now; `SILICA_ESP32_TOOLS`, `RUNNER_TEMP` and `GITHUB_ENV` set; it writes `SILICA_QEMU=` there).

## Settings

| Variable | Default | Meaning |
| -------- | ------- | ------- |
| `TRIAL_TARGET` | ask, or `host` | `host`, `linux_aarch64`, `linux_x86_64`, a board target, `all`, `both`, or a space/comma list of them (several run in parallel) |
| `TRIAL_SUITES` | every suite | limit a tree run (host or board) to these suites, e.g. `make integrate TRIAL_TARGET=host TRIAL_SUITES="actors_addition base"`; a name that is not a suite is an error, and a named suite runs even if it has `INTEGRATE_PENDING` (whole-tree runs skip those). A suite with a `TRIAL_TARGETS` file (target names, or `host`; no file = every target) is skipped by a whole-tree host run on a target the file does not list (the CI shard builder `.github/scripts/trial_matrix.py` applies the same file; the board driver does not read it yet, the `.skip` files do that work). A suite with a `BOARD_ONLY` marker file is skipped by whole-tree host runs (Mac, pix, nix) because its goldens are a board's, and is included by the board run of the target whose `.skip` file does not list it. On the host the report and failure list cover only the named suites |
| `BOARD_PORT` | the conf's ports (`ESP32-S3_raw`: both boards), else the single USB serial port | the board's serial port; one port means that board alone |
| `BOARD_PORTS` | the conf's `TARGET_PORTS` | a list of ports (spaces or commas): every attached one that answers is used, a whole suite at a time each ("Several boards") |
| `BOARD_PORT_MACS` | the conf's `TARGET_PORT_MACS` | `"<port>=<mac> ..."`: refuse a board on that port with another MAC |
| `BOARD_MAC` | (none) | refuse any board with another MAC (ESP32; the STM32 driver ignores it); one port only |
| `BOARD_ST_SERIAL` | the lab Nucleo's | STM32 target: the ST-LINK serial `--probe` must find |
| `TRIAL_CHECK_ASCOMP` | (off) | make command line only: `1`/`true`/`yes` compares the generated assembly with `<trial>.<platform>.ascomp` (an environment variable is ignored); `run_one_trial.sh --check-ascomp` is the single-trial form |
| `BOARD_ASCOMP` | (on) | `off`: skip the `<trial>.<platform>.ascomp` check even when `TRIAL_CHECK_ASCOMP=1` |
| `BOARD_SILICA_COMPILER` | `binaries/silica-compiler-<target>` | the board compiler |
| `BOARD_NORMAL_COMPILER` | `compiler/build/<emit>/silica-compiler`, else `binaries/silica-compiler-<emit>` | the normal compiler for the error_enforcement_addition trials that expect the normal build's E2007; `run_trials_all_platforms.sh --normal-compiler <board>=<path>` sets it per board |
| `BOARD_PYTHON` | from `<target>.conf` | Python with esptool and pyserial (pyserial only for the STM32) |
| `TRIAL_REMOTE_SYNC` | 1 | `0`: a remote run skips the sync step |
| `SILICA_REMOTE_DRY_RUN` | (off) | `1`: a remote run checks ssh, dry-runs the sync, prints the remote command |
| `SILICA_BUILD_HOSTS` | `.silica_build_hosts` in the repository root | the machine list |
| `BOARD_TRIAL_TIMEOUT` | 300 | seconds a program may run on the board before it counts as hung |
| `BOARD_FAIL_JOBS` | 4 | compile-failure trials compiled at once |
| `BOARD_RUN_SLOTS` | the conf's `TARGET_RUN_SLOTS` (1), or `TARGET_EMULATOR_RUN_SLOTS` under `SILICA_BOARD_EMULATOR=qemu` (4 for `STM32-L476RG_raw`) | programs run at once; more than 1 only in an emulator |
| `SILICA_BOARD_EMULATOR` | (off) | `qemu`: `ESP32-S3_raw` (with `SILICA_QEMU`) and `STM32-L476RG_raw` run in QEMU instead of on the board |
| `SILICA_BOARD_POOLS` | (unset = hardware, or the emulator with `SILICA_BOARD_EMULATOR`) | `mixed`: one run uses the boards AND the emulator ("Mixed pools") |
| `SILICA_MIXED_EMULATOR_SLOTS` | half the logical CPUs | mixed: programs run at once in the emulator pool |
| `SILICA_MIXED_VERIFY` | 1 | mixed: `0` does not rerun emulator failures on the board |
| `BOARD_RERUN_TRIALS` | (none) | a file of `suite/trial` lines: run only those, on the physical board(s) |
| `SILICA_QEMU_ARM` | `qemu-system-arm` on `PATH` | the Nucleo emulator (preflight, runner, `run_one_trial.sh`) |
| `SILICA_QEMU` | (none) | the ESP32-S3 emulator, `qemu-system-xtensa` (emulator-only runs; never mixed) |

## Files

| File | Role |
| ---- | ---- |
| [trial_target.sh](trial_target.sh) | the per-target locks, the menu, the selection (`all`, lists), the preflight checks, the board and remote runs, the combined summary |
| [board_root.mk](board_root.mk), [board_suite.mk](board_suite.mk) | the board run's top level and one suite, on top of the shared integrate wrapper (`../silica_compiler.mk`): same progress line, watchdog, logs and report as a host run |
| [board_suite.sh](board_suite.sh) | one suite on the board |
| [board_pool.sh](board_pool.sh) | the boards of a run over several boards: the suite queue, which board runs which suite, the `boards:` report section, the suite times |
| [run_one_trial.sh](run_one_trial.sh) | one trial on the board, through board_suite.sh |
| [mixed_report.sh](mixed_report.sh) | the merged report of a mixed run: which pool ran each suite, emulator-vs-board results of every emulator failure |
| `<target>.hardware_only` | mixed mode's routing list (STM32-L476RG_raw only): suites and trials that run on the physical board because the emulator cannot model them |
| `<target>.conf`, `<target>.skip` | a board target and what it skips |
