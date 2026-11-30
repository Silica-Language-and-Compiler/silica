# dangerous_actor_end_memory_addition

Host trials of the memory a dangerous actor (an FFI worker actor with an OS thread, a mapped stack
reservation and a 64 KiB signal alternate stack of its own) gives back when it ends by a failure. Each trial
starts thousands of dangerous workers one after another, each failing by one kind of exit, under a peak
resident set size ceiling (`<trial>.max_rss_mb`, `trials/README.md` "Peak memory ceiling"). On
apple_silicon_mac, before the fix, the exits below left the reservation and/or the alternate stack mapped for
ever (linux_aarch64 and linux_x86_64 already returned them; the trials run there too).

| trial | exit | leaked before the fix (Mac) | workers | ceiling |
| --- | --- | --- | --- | --- |
| `dangerous_division_by_zero_returns_stack` | integer division by zero (`:language_error`) | reservation + alternate stack | 1,000 | 64 MB |
| `dangerous_no_case_arm_returns_stack` | a case with no matching arm (`:language_error`) | reservation + alternate stack | 1,000 | 64 MB |
| `dangerous_language_error_returns_stack` | `cast_registered` to a name nobody holds (`(:explicit, :actor_not_found)`) | reservation + alternate stack | 1,000 | 64 MB |
| `dangerous_fail_self_returns_stack` | `fail_self(:badarg)` | alternate stack | 20,000 | 64 MB |
| `dangerous_guarded_fault_returns_stack` | guarded foreign call faults (`:foreign_fault`) | alternate stack | 20,000 | 64 MB |

## How a leak becomes visible

Resident memory counts touched pages only. The first three workers recurse 8,192 frames deep (non-tail
`burn`, at least 16 bytes a frame: at least 128 KiB, typically 256-512 KiB, of an 8 MiB reservation) before
they fail, so a leaked reservation keeps at least 128 KiB resident: 1,000 of them leave at least 125 MiB,
against a ceiling of 64 MiB, with a correct run near the process baseline (10-25 MiB, to be measured). The last
two leak only the alternate stack, which a failing thread touches at its top (the delivering phase of the exit
runs on it; the guarded fault's signal frame is on it): at least one 16 KiB page each, so the loops are 20,000
long (at least 312 MiB leaked against 64 MiB). Those two have the thinnest margin; if the first run on the old
compiler stays under 64 MB, the page count per worker is smaller than estimated and the ceiling cannot see
those defects. Nothing printed from Silica shows an unreturned mapping.

At most two workers are alive at once (the driver starts the next on the FailureReporter's note of the
previous one's report), so the 4,096-thread cap is never near; a refused spawn would also fail the golden,
because the final line `N dangerous actors ended, N with the expected reason` is printed after the Nth report.
Failing workers write no root-exit note; the reporter prints nothing per report.

## Running

`make -C dangerous_actor_end_memory_addition integrate` or `make integrate TRIAL_SUITES=dangerous_actor_end_memory_addition`
from `trials/`. `TRIAL_TARGETS` lists `host`; `targets/ESP32-S3_raw.skip` and `targets/STM32-L476RG_raw.skip` skip the
suite on the boards. The Makefile reuses `ffi_addition/common_app.mk` and the FFI fixtures.
