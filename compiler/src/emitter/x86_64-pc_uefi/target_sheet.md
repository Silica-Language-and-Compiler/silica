# Target sheet: x86_64-pc_uefi

Status: decisions taken 2026-12-15 (Lee): see "Decisions" at the end. Slot 0 of
`compiler/design_documents/target_platform_packs_design.md` (Appendix A). Facts marked "to check" are confirmed
against their sources before the slot that uses them.

How to read the source column (design §11.3, facts from vendor sources, never from model memory):

- **checked**: probed during this draft, by the command named, on the machine named.
- **to check**: the vendor document and section named are where the fact must be confirmed. The value shown is
  what the draft expects; it is not yet confirmed against that document, and must not be used to write code
  until it is.

## Identity

- ISA layer: `x86_64`, the layer of `emitter/linux_x86_64` (design §9): same instruction selection, register
  model (`regs/`), frame layout and runtime assembly, with `red_zone` off and no OS ABI for FFI.
- Platform kind: raw (no operating system).
- Platform pack: `pc_uefi`. One pack for every UEFI PC, AMD or Intel; the firmware describes the machine at boot
  (design §9), so the name carries no chip. Chip module: none.
- Closest existing packs (design §11.6 registry):
  - `linux_x86_64` for everything ISA-level: instruction selection, runtime assembly for actors, mailboxes,
    state chains, the copier, strings, floats.
  - `STM32-L476RG_raw` and `ESP32-S3_raw` for the raw contract: polled schedulers, the console exit markers
    (`\x02SILICA:START\x03` ... `\x02SILICA:EXIT:<n>\x03`), the first-fit heap (`rt_heap.S`), fault 70 and
    abort 71, the board trial harness (`trials/targets/`).
- Target name: `x86_64-pc_uefi` (design §3.3). If the current directory names are kept (open decision D1), the
  directory is `emitter/x86_64-pc_uefi`, as here.

## Instruction set

| Item | Value | Source |
| --- | --- | --- |
| Baseline | x86-64-v2 plus F16C, the `linux_x86_64` baseline, unchanged | checked: `emitter/linux_x86_64/regs/README.md` §7 |
| First machine's level | x86-64-v3 (AVX2, BMI1, BMI2, FMA, MOVBE, LZCNT) and F16C; the baseline does not use v3 | checked: nix `/proc/cpuinfo` flags and `ld-linux-x86-64.so.2 --help` ("x86-64-v3 (supported)") |
| `red_zone` | off: interrupts and faults arrive on the current stack in ring 0 | design §9 |
| Floating point | SSE enabled by the pack at start (CR0.MP, CR4.OSFXSR, CR4.OSXMMEXCPT); F16C needs AVX state enabled (CR4.OSXSAVE and XCR0) | to check: AMD64 APM vol. 2, "Enabling SSE instructions"; Intel SDM vol. 3A §13.1 and §13.3 |

## Cores

| Item | Value | Source |
| --- | --- | --- |
| First machine | AMD Ryzen 5 PRO 3400G: 1 socket, 4 cores, 2 threads per core, 8 logical CPUs | checked: nix `lscpu` |
| Emulator | as many as QEMU is given (`-smp`); start with 1, then 2 for slot 8 | the QEMU command line |
| Discovery | ACPI MADT, found through the UEFI configuration table (the ACPI 2.0 RSDP GUID) | to check: ACPI 6.5 §5.2.12 (MADT); UEFI 2.10 §4.6 (configuration table) |
| Start-up | INIT, SIPI, SIPI through the local APIC, after leaving boot services, with a 16-bit real-mode trampoline below 1 MiB (application processors start in real mode even though UEFI hands the bootstrap processor over in long mode) (decision D-Q1) | to check: Intel SDM vol. 3A §8.4 (MP initialization) |

## Memory

| Item | Value | Source |
| --- | --- | --- |
| Map | none fixed: the UEFI memory map (`GetMemoryMap`) read at start, kept after `ExitBootServices` | to check: UEFI 2.10 §7.2 (`GetMemoryMap`, `ExitBootServices`) |
| Hand-off | long mode, paging on, memory identity-mapped, the image loaded where the firmware chose (relocated) | to check: UEFI 2.10 §2.3.4 (x64 platforms) |
| First machine RAM | 13 GiB usable to Linux | checked: nix `free -h` |
| Emulator RAM | as given (`-m`); 512 MiB is ample to start | the QEMU command line |
| Page tables | the pack's own 4-level tables, built at start over an identity map, replacing the firmware's | design §9 |
| `Space` realization | through PAT entries chosen per page: `normal`/`normal_writeback` = WB, `normal_writethrough` = WT, `normal_noncacheable` = UC, strong (decision D-Q2), `atomic` = WB, `device` = UC. Exact on a real PC; under QEMU/KVM the host's memory type rules apply as well | to check: AMD64 APM vol. 2 §7.8 (PAT); Intel SDM vol. 3A §12.12 (PAT); nix has `pat` and `mtrr` (checked: `/proc/cpuinfo`) |
| 1 GiB pages | available on the first machine | checked: nix `/proc/cpuinfo` flag `pdpe1gb` |

## Boot / start

| Item | Value | Source |
| --- | --- | --- |
| Image | a UEFI application, PE32+, subsystem EFI application, x86-64 machine type | to check: UEFI 2.10 §2.1.1 (UEFI images); PE/COFF spec |
| Entry | `efi_main(ImageHandle, SystemTable)`, Microsoft x64 calling convention (RCX, RDX), 16-byte aligned stack | to check: UEFI 2.10 §2.3.4.1 (x64 calling conventions) |
| Build route | assemble the `.sams` as ELF with clang, link with a linker script, convert with `objcopy --target efi-app-x86_64` (the gnu-efi route) (decision D-Q3). nix's binutils writes `pei-x86-64` | checked: nix `objcopy --info`; to check: gnu-efi documentation (relocations, `.reloc`) |
| Build host | nix, natively: the `x86_64-pc_uefi` compiler is built on nix from the `linux_x86_64` seed, and compiles, links and boots images there (decision D-Q8). The Makefile's rule that raw targets are built by the Mac seed gets an exception for this target | checked: `compiler/src/Makefile` lines 62-65 (the Mac-seed rule) |
| Start sequence | `efi_main` saves the system table, calibrates the TSC with `BootServices->Stall`, finds ACPI tables, reads the memory map, calls `ExitBootServices`, installs the pack's GDT, IDT and page tables, enables SSE and AVX state, zeroes `.bss` and the heap, calls the program's `main` | design §9; each call to check in UEFI 2.10 §7 |
| Emulator firmware | OVMF (`ovmf` package): **not installed on nix yet** | checked: nix `ls /usr/share/OVMF` (absent) |
| Medium | a FAT image or QEMU's `-drive file=fat:rw:<dir>` holding `EFI/BOOT/BOOTX64.EFI`, booted by OVMF with no shell | to check: UEFI 2.10 §3.5.1.1 (removable media boot path); QEMU docs (vvfat) |

## Clock and timers

| Item | Value | Source |
| --- | --- | --- |
| Clock | the TSC, read with `rdtsc` | design §9 |
| TSC rate | constant and non-stop on the first machine | checked: nix `/proc/cpuinfo` flags `constant_tsc`, `nonstop_tsc` |
| Calibration | against `BootServices->Stall` before leaving boot services (decision D-Q4); the HPET or the ACPI PM timer later, if Stall proves too coarse | to check: UEFI 2.10 §7.5 (`Stall`) |
| Timers (`send_after`) | the raw targets' deadline list, fired from each scheduler loop, as `rt_actors.S` does on the boards; no timer interrupt at first | checked: `ESP32-S3_raw/board/runtime/rt_actors.S` (the timer fire loop) |
| Idle | an idle core halts (`sti; hlt`) with its local APIC timer shortened to the nearest timed wait (at most a quantum); a core that makes a thread runnable sends halted cores the wake interrupt (vector 0xFC). `poll`, `select` and `usleep` sleep until a pipe is written, their timeout, or 10 ms (console input raises no interrupt). An idle program costs about 4% of one host core, down from 200% | built: `board/runtime/rt_uefi_thread.S`, `rt_uefi_cpu.S`, `rt_uefi_fd.S`, `rt_uefi_libc.S` (2026-12-16) |

## Console

| Item | Value | Source |
| --- | --- | --- |
| Emulator | COM1, a 16550 UART at I/O port 0x3F8, carried to QEMU's standard output with `-serial stdio`. Reached with `in`/`out` instructions inside the pack's runtime only (decision D-Q7, design D4) | to check: QEMU `hw/i386/pc.c` (ISA serial I/O bases); PC16550D data sheet (registers) |
| Exit status in the emulator | QEMU's `isa-debug-exit` device (`-device isa-debug-exit,iobase=0xf4,iosize=0x04`): a write of n makes QEMU exit with `(n << 1) | 1`; the harness reads the exit status from the `SILICA:EXIT:<n>` marker as on the boards, and from QEMU's status as a check | to check: QEMU `hw/misc/debugexit.c` |
| Before `ExitBootServices` | UEFI `ConOut` (simple text output), for start-up failures only | to check: UEFI 2.10 §12.4 |
| Real PCs | COM1 only where the board has one; the UEFI framebuffer (GOP) otherwise (design §9). Not in the first slots | design §9 |

## Interrupts and faults

| Item | Value | Source |
| --- | --- | --- |
| Controller | the local APIC (xAPIC MMIO at the base in `IA32_APIC_BASE`), I/O APIC from the MADT; interrupts masked at first (the raw schedulers poll) | to check: Intel SDM vol. 3A ch. 11; ACPI 6.5 §5.2.12 |
| Fault entry | the pack's IDT: #PF, #GP, #UD, #DE and the rest route to the fault report (status 70); runtime checks call the abort path (status 71); a fault inside an actor ends only that actor, as on the boards | design §9; Intel SDM vol. 3A ch. 6 (vectors) |
| Stack overflow | guard pages in the pack's page tables, reported as #PF on the guard | to check against the chained actor stacks of `linux_x86_64` (`prims_actors_stack_asm.silica` grows stacks from a SIGSEGV handler; here the #PF handler takes that role) |

## Devices (raw)

| Item | Value | Source |
| --- | --- | --- |
| Discovery | PCIe configuration through ECAM, its base in the ACPI MCFG table; device windows are the BARs found at start (design §9: windows found at run time) | to check: ACPI 6.5 (MCFG is defined by the PCI Firmware spec 3.3 §4.1.2) |
| `map_device` check | at run time against the discovered windows (`silica_rt_map_device_check`): the range must lie in one window; a window other than the shared descriptor page belongs to the first actor that maps it, another actor's map ends the program (status 71), and the owner's windows are released when it ends, so a restarted `:device` child can map them again | built: `board/runtime/rt_uefi_device.S`; fork `b121893c79` |
| Access widths | `Register8` to `Register64` (`peek`/`poke` are single loads and stores) | built: `terms/prims/prims_device.silica` (slot 12) |
| First device | `virtio-net` (modern, PCI), its driver is Silica code outside this pack | to check: virtio 1.2 spec §4.1 (PCI transport) and §5.1 (network device) |
| Hosted or raw | raw: a UEFI application with no operating system, so its emitter compiles `map_device`, `peek` and `poke`. Linux x86-64 is hosted and refuses them (E2220) | device spec §10 |
| Windows | each PCIe function's 4 KiB configuration space, each memory BAR, the descriptor page at 0x7000 (shared, read by any actor) and a 2 MiB DMA area, ordinary write-back memory (PCI DMA is cache-coherent on x86); the register windows are mapped strong uncacheable | built: `board/runtime/rt_uefi_device.S` (slot 12) |
| Interrupts | MSI-X, vector 0x40 + i for the descriptor's function i (descriptor v3: vector base at 40, MSI address at 44 and 48). The handler acknowledges, marks the function pending and wakes a delivery thread, which casts the atom `:irq` to the actor owning the function's configuration-space window (device spec §9). The owner is read and held inside a lock that `silica_plat_actor_ended` also takes, so a driver ending meanwhile is never cast to after its control block goes | built: `board/runtime/rt_uefi_cpu.S`, `rt_uefi_thread.S`, `rt_uefi_device.S` (2026-12-16); a virtio-net driver module, `device_virtio_net`, uses it |
| Vendor file to generate from | none: a PC describes itself through ACPI and PCI at start (design §11.3) | design §11.3 |

## Emulator

| Item | Value | Source |
| --- | --- | --- |
| Name | QEMU, machine `q35`, accelerated with KVM (`-accel kvm -cpu host`), firmware OVMF | design §11.5 |
| Host | nix (Ubuntu 24.04.3, kernel 6.8.0-88, AMD Ryzen 5 PRO 3400G) | checked: nix `uname -a`, `/etc/os-release`, `lscpu` |
| Installed | `qemu-system-aarch64` 8.2.2 only. **Needed:** `qemu-system-x86` and `ovmf` (`sudo apt install qemu-system-x86 ovmf`) | checked: nix `command -v`, `dpkg -l` |
| KVM access | `/dev/kvm` is `root:kvm 0660`; user `lee` is not in group `kvm`. **Needed:** `sudo usermod -aG kvm lee`, then a new login | checked: nix `ls -l /dev/kvm`, `id -nG` |
| Without KVM | QEMU's software emulation (TCG) works, slower; also the only route from an Apple Silicon Mac | the QEMU command line |
| Networking for later slots | a tap device on a host bridge (`QEMU_NET=tap:<interface>`), so the raw Silica image shares an Ethernet segment with other machines on that bridge | to check: the host bridge and tap setup |
| Trial harness | a `trials/targets/x86_64-pc_uefi.conf` with `TARGET_EMULATOR_*` set to the QEMU command; trials run through `board_suite.sh` like the board targets under `SILICA_BOARD_EMULATOR=qemu` | checked: `trials/targets/README.md` |

## Decisions

Taken by Lee on 2026-12-15.

| # | Question | Decision | Why, and what it costs |
| --- | --- | --- | --- |
| D-Q6 | Order against design §14 | **Copy now, share later.** Copy `emitter/linux_x86_64` into this pack and start the slots now; fold the copy into a shared `x86_64` layer at §14 step 5 | The risky parts (UEFI start, ACPI, page tables) are proven first. Cost: a second copy of about 166 x86 files until step 5 |
| D-Q3 | Build route | **ELF plus `objcopy --target efi-app-x86_64`** | The emitter's ELF assembly is unchanged and the tools are on nix. Cost: GNU binutils, and relocations need care |
| D-Q8 | Build host | **nix, natively** | One machine builds, links and boots, with KVM at hand. Cost: an exception to the Makefile's Mac-seed rule for raw targets; work happens over ssh |
| D-Q1 | Other cores | **INIT, SIPI, SIPI** with a real-mode trampoline | Independent of the firmware; the pack owns every core. Cost: a small 16-bit trampoline below 1 MiB |
| D-Q4 | TSC calibration | **UEFI `Stall` first** | A few instructions. Cost: accuracy set by the firmware; replaceable by the HPET or the ACPI PM timer |
| D-Q2 | `normal_noncacheable` | **UC, strong** | What the spec promises: no caching, no write-combining. Cost: the slowest type, fine for descriptor rings |
| D-Q5 | Location | **`emitter/x86_64-pc_uefi`** | Works with today's target discovery. Cost: moves if D2 later picks `compiler/src/platforms/` |
| D-Q7 | Port I/O | **Inside the pack's runtime** (design D4) | No language change. Cost: a Silica driver for a port device would need one later |

## Commits

Lee accepts AI as a co-contributor on the commits of this work (2026-12-15), overriding `AI_POLICY.md` for it.
