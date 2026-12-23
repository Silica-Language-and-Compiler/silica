// rt_uefi_start.S: the start of a Silica program on x86_64-pc_uefi (target sheet, "Boot / start").
//
// The image is a UEFI application (PE32+), made from a static position-independent ELF executable by
// `objcopy --target efi-app-x86_64` (decision D-Q3). The firmware loads it at an address it chooses and
// calls efi_main with the Microsoft x64 convention (RCX = ImageHandle, RDX = SystemTable), in long mode
// with paging on and memory identity-mapped. efi_main:
//
//   1. applies the image's own ELF relocations (R_X86_64_RELATIVE), because the PE relocation table
//      objcopy writes is a placeholder (the gnu-efi method);
//   2. calibrates the TSC against BootServices->Stall, reads the memory map and leaves the firmware
//      (ExitBootServices), turns interrupts off, installs the pack's GDT and SYSCALL entry
//      (rt_uefi_cpu.S) and hands conventional memory to the page allocator (rt_uefi_libc.S);
//   2a. (slot 8) finds the ACPI tables before leaving the firmware, and after its own setup starts every
//      other core (rt_uefi_smp.S); the timer preempts threads on every core (rt_uefi_thread.S);
//   3. sets up thread-local storage for the bootstrap core: a copy of .tdata, a zeroed .tbss, and the
//      FS base (IA32_FS_BASE) pointing at the thread pointer, whose first word points at itself;
//   4. runs .init_array (the runtime installs its fault handlers there);
//   5. calls the program's main(0, argv, envp) with the System V convention, as the hosted crt does;
//   6. ends with main's result through silica_plat_exit (rt_uefi_platform.S).
//
// Slots 1 and 2 of the target sheet. Later slots add the pack's own page tables, the IDT and the other
// cores.

    .intel_syntax noprefix

    .set SILICA_PLAT_TLS_AREA, 65536
    .set MAIN_STACK, 0x800000

    .section .text.silica_plat, "ax", @progbits
    .globl efi_main
    .type efi_main, @function
efi_main:
    push rbp
    mov rbp, rsp
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    and rsp, -16
    mov QWORD PTR [rip + silica_plat_image_handle], rcx
    mov QWORD PTR [rip + silica_plat_system_table], rdx
    call silica_plat_relocate
    lea rdi, [rip + .Lboot_line]
    call silica_plat_puts
    lea rdi, [rip + ImageBase]
    call silica_plat_put_hex
    mov edi, 10
    call silica_plat_putc
    call silica_plat_calibrate_tsc
    call silica_plat_read_wall_clock
    call silica_plat_acpi_find
    call silica_plat_leave_firmware
    cli
    xor edi, edi
    call silica_plat_cpu_init
    lea rdi, [rip + silica_plat_memory_map]
    mov rsi, QWORD PTR [rip + silica_plat_map_size]
    mov rdx, QWORD PTR [rip + silica_plat_desc_size]
    call silica_plat_pages_init
    call silica_plat_paging_init
    call silica_plat_devices_init                    // the device windows (rt_uefi_device.S)
    lea rdi, [rip + .Lpci_line]
    call silica_plat_puts
    mov edi, DWORD PTR [0x7018]                       // the functions recorded (rt_uefi_device.S descriptor)
    call silica_plat_put_decimal
    mov edi, 10
    call silica_plat_putc
    // main's stack: MAIN_STACK bytes from the page allocator, as Linux gives main 8 MiB (the firmware's
    // stack is small and is the firmware's memory), with an unmapped guard page below it: main is not an
    // actor, its stack does not grow, and overflowing it is a fault (SIGSEGV, status 70; spec §15.1.2.2)
    mov edi, MAIN_STACK + 4096
    call silica_plat_page_alloc
    test rax, rax
    jz 12f
    push rax
    mov rdi, rax
    xor esi, esi
    call silica_plat_set_page
    pop rax
    lea rsp, [rax + 4096 + MAIN_STACK]
    call silica_plat_tls_init
    call silica_plat_threads_init
    call silica_plat_run_init_array
    call silica_plat_irq_start                       // the device interrupt delivery thread (rt_uefi_device.S)
    xor edi, edi
    call silica_plat_timer_start
    call silica_plat_smp_start
    lea rdi, [rip + .Lcores_line]
    call silica_plat_puts
    mov rdi, QWORD PTR [rip + silica_plat_ncpu]
    call silica_plat_put_decimal
    mov edi, 10
    call silica_plat_putc
    lea rdi, [rip + .Lstart_marker]
    call silica_plat_puts
    // the same marker on COM2 (standard error), where the firmware writes its own messages first
    lea rbx, [rip + .Lstart_marker]
13:
    movzx edi, BYTE PTR [rbx]
    test edi, edi
    jz 14f
    call silica_plat_err_putc
    inc rbx
    jmp 13b
14:
    xor edi, edi
    lea rsi, [rip + silica_plat_argv]
    lea rdx, [rip + silica_plat_envp]
    call main
    mov edi, eax
    jmp silica_plat_exit
12:
    lea rdi, [rip + .Lno_main_stack]
    jmp silica_plat_missing
    .size efi_main, . - efi_main

// The boot services this file calls, by their offset in EFI_BOOT_SERVICES (checked against EDK2
// MdePkg/Include/Uefi/UefiSpec.h: the 24-byte header, then one 8-byte pointer per service in order) and
// the system table's BootServices field (offset 96, same source). Calls use the Microsoft x64 convention:
// arguments in rcx, rdx, r8, r9, then the stack above 32 bytes of shadow space; rax is the status, whose
// top bit marks an error.
    .set ST_BOOT_SERVICES, 96
    .set BS_GET_MEMORY_MAP, 56
    .set BS_EXIT_BOOT_SERVICES, 232
    .set BS_STALL, 248
    .set MEMORY_MAP_BYTES, 65536

// silica_plat_calibrate_tsc: counts TSC ticks across BootServices->Stall(10 ms) (decision D-Q4) and
// keeps ticks per second in silica_plat_tsc_hz and the starting count in silica_plat_tsc_start.
    .type silica_plat_calibrate_tsc, @function
silica_plat_calibrate_tsc:
    push rbx
    push r12
    sub rsp, 40
    rdtsc
    shl rdx, 32
    or rax, rdx
    mov rbx, rax
    mov QWORD PTR [rip + silica_plat_tsc_start], rax
    mov rax, QWORD PTR [rip + silica_plat_system_table]
    mov rax, QWORD PTR [rax + ST_BOOT_SERVICES]
    mov ecx, 10000
    call QWORD PTR [rax + BS_STALL]
    rdtsc
    shl rdx, 32
    or rax, rdx
    sub rax, rbx
    imul rax, rax, 100
    mov QWORD PTR [rip + silica_plat_tsc_hz], rax
    add rsp, 40
    pop r12
    pop rbx
    ret
    .size silica_plat_calibrate_tsc, . - silica_plat_calibrate_tsc

// silica_plat_read_wall_clock: RuntimeServices->GetTime (EFI_RUNTIME_SERVICES: the 24-byte header, then GetTime;
// EFI_TIME: Year u16 @0, Month @2, Day @3, Hour @4, Minute @5, Second @6, Nanosecond u32 @8, TimeZone i16 @12, 0x7FF
// unspecified, minutes to add to the local time for UTC; checked against EDK2 UefiSpec.h and UefiBaseType.h), as
// Unix time, kept as an offset from silica_plat_now_ns in silica_plat_epoch_offset_ns (rt_uefi_libc.S). Days
// from the civil date by the usual era algorithm (Howard Hinnant's days_from_civil).
    .set ST_RUNTIME_SERVICES, 88
    .set RS_GET_TIME, 24
    .type silica_plat_read_wall_clock, @function
silica_plat_read_wall_clock:
    push rbx
    push r12
    sub rsp, 56                                       // 32 shadow, 16 EFI_TIME, 8 pad
    mov rax, QWORD PTR [rip + silica_plat_system_table]
    mov rax, QWORD PTR [rax + ST_RUNTIME_SERVICES]
    lea rcx, [rsp + 32]
    xor edx, edx
    call QWORD PTR [rax + RS_GET_TIME]
    test rax, rax
    js 19f
    movzx r8d, WORD PTR [rsp + 32]                    // y
    movzx r9d, BYTE PTR [rsp + 34]                    // m
    movzx r10d, BYTE PTR [rsp + 35]                   // d
    // y -= (m <= 2)
    cmp r9d, 2
    ja 15f
    dec r8
15:
    // era = y / 400 (y >= 0 here), yoe = y - era * 400
    mov rax, r8
    xor edx, edx
    mov ecx, 400
    div rcx
    mov r11, rax                                      // era
    mov rbx, rdx                                      // yoe
    // doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
    lea rax, [r9 - 3]
    cmp r9d, 2
    ja 16f
    lea rax, [r9 + 9]
16:
    imul rax, rax, 153
    add rax, 2
    xor edx, edx
    mov ecx, 5
    div rcx
    add rax, r10
    dec rax
    mov r12, rax                                      // doy
    // doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    imul rax, rbx, 365
    mov rcx, rbx
    shr rcx, 2
    add rax, rcx
    push rax
    mov rax, rbx
    xor edx, edx
    mov ecx, 100
    div rcx
    mov rcx, rax
    pop rax
    sub rax, rcx
    add rax, r12
    // days = era * 146097 + doe - 719468
    imul r11, r11, 146097
    add rax, r11
    sub rax, 719468
    // seconds
    imul rax, rax, 86400
    movzx ecx, BYTE PTR [rsp + 36]
    imul rcx, rcx, 3600
    add rax, rcx
    movzx ecx, BYTE PTR [rsp + 37]
    imul rcx, rcx, 60
    add rax, rcx
    movzx ecx, BYTE PTR [rsp + 38]
    add rax, rcx
    movsx rcx, WORD PTR [rsp + 44]
    cmp rcx, 0x7FF
    je 17f
    imul rcx, rcx, 60
    add rax, rcx
17:
    imul rax, rax, 1000000000
    mov ecx, DWORD PTR [rsp + 40]
    add rax, rcx
    mov rbx, rax
    call silica_plat_now_ns
    sub rbx, rax
    mov QWORD PTR [rip + silica_plat_epoch_offset_ns], rbx
19:
    add rsp, 56
    pop r12
    pop rbx
    ret
    .size silica_plat_read_wall_clock, . - silica_plat_read_wall_clock

// silica_plat_leave_firmware: reads the memory map and calls ExitBootServices with its key (UEFI 2.10
// §7.4), retrying when the map changed in between, as the specification allows. Nothing may call the
// firmware between the two calls; the console is COM1, reached directly. Afterwards the map is the
// pack's: conventional memory becomes the page allocator's (rt_uefi_libc.S).
    .type silica_plat_leave_firmware, @function
silica_plat_leave_firmware:
    push rbx
    push r12
    push r13
    sub rsp, 48
    mov r12d, 8                       // attempts
9:
    mov QWORD PTR [rip + silica_plat_map_size], MEMORY_MAP_BYTES
    mov rax, QWORD PTR [rip + silica_plat_system_table]
    mov rbx, QWORD PTR [rax + ST_BOOT_SERVICES]
    lea rcx, [rip + silica_plat_map_size]
    lea rdx, [rip + silica_plat_memory_map]
    lea r8, [rip + silica_plat_map_key]
    lea r9, [rip + silica_plat_desc_size]
    lea rax, [rip + silica_plat_desc_version]
    mov QWORD PTR [rsp + 32], rax
    call QWORD PTR [rbx + BS_GET_MEMORY_MAP]
    test rax, rax
    js 10f
    mov rcx, QWORD PTR [rip + silica_plat_image_handle]
    mov rdx, QWORD PTR [rip + silica_plat_map_key]
    call QWORD PTR [rbx + BS_EXIT_BOOT_SERVICES]
    test rax, rax
    jns 11f
    dec r12d
    jnz 9b
10:
    lea rdi, [rip + .Lfirmware_failed]
    jmp silica_plat_missing
11:
    add rsp, 48
    pop r13
    pop r12
    pop rbx
    ret
    .size silica_plat_leave_firmware, . - silica_plat_leave_firmware

// Applies every R_X86_64_RELATIVE entry of the image's .rela section: *(base + offset) = base + addend.
// Any other relocation type means the link went wrong; it is reported and the program ends.
    .type silica_plat_relocate, @function
silica_plat_relocate:
    lea r8, [rip + ImageBase]
    lea rsi, [rip + __rela_start]
    lea r9, [rip + __rela_end]
1:
    cmp rsi, r9
    jae 3f
    mov eax, DWORD PTR [rsi + 8]
    test eax, eax
    jz 2f
    cmp eax, 8
    jne 4f
    mov rcx, QWORD PTR [rsi]
    mov rax, QWORD PTR [rsi + 16]
    add rax, r8
    mov QWORD PTR [r8 + rcx], rax
2:
    add rsi, 24
    jmp 1b
3:
    ret
4:
    lea rdi, [rip + .Lbad_relocation]
    jmp silica_plat_missing
    .size silica_plat_relocate, . - silica_plat_relocate

// Thread-local storage for the bootstrap core, variant II (the thread pointer at the block's end). The
// linker script gives .tdata a 64-byte alignment, so the TLS segment's alignment is 64 and the block's
// size is the segment's size rounded up to 64 (tools/build_image.sh checks both against readelf).
    .type silica_plat_tls_init, @function
silica_plat_tls_init:
    lea rsi, [rip + __tdata_start]
    lea rcx, [rip + __tdata_end]
    sub rcx, rsi
    lea r8, [rip + __tbss_end]
    lea rax, [rip + __tdata_start]
    sub r8, rax
    add r8, 63
    and r8, -64
    cmp r8, SILICA_PLAT_TLS_AREA
    ja 5f
    lea rdi, [rip + silica_plat_tls_area]
    mov r10, rdi
    cld
    rep movsb
    lea rcx, [r10 + r8]
    sub rcx, rdi
    xor eax, eax
    rep stosb
    lea rax, [r10 + r8]
    mov QWORD PTR [rax], rax
    mov rdx, rax
    shr rdx, 32
    mov ecx, 0xC0000100
    wrmsr
    ret
5:
    lea rdi, [rip + .Ltls_too_big]
    jmp silica_plat_missing
    .size silica_plat_tls_init, . - silica_plat_tls_init

    .type silica_plat_run_init_array, @function
silica_plat_run_init_array:
    push rbx
    push r12
    sub rsp, 8
    lea rbx, [rip + __init_array_start]
    lea r12, [rip + __init_array_end]
6:
    cmp rbx, r12
    jae 7f
    call QWORD PTR [rbx]
    add rbx, 8
    jmp 6b
7:
    add rsp, 8
    pop r12
    pop rbx
    ret
    .size silica_plat_run_init_array, . - silica_plat_run_init_array


    .data
    .p2align 3
    .globl silica_plat_image_handle
silica_plat_image_handle:
    .quad 0
    .globl silica_plat_system_table
silica_plat_system_table:
    .quad 0
silica_plat_map_size:
    .quad 0
silica_plat_map_key:
    .quad 0
silica_plat_desc_size:
    .quad 0
silica_plat_desc_version:
    .quad 0
silica_plat_argv:
    .quad .Lprogram_name
    .quad 0
silica_plat_envp:
    .quad 0

    .bss
    .p2align 12
silica_plat_memory_map:
    .zero MEMORY_MAP_BYTES
    .p2align 6
silica_plat_tls_area:
    .zero SILICA_PLAT_TLS_AREA + 64

    .section .rodata
.Lprogram_name:
    .asciz "silica"
// The raw targets' console protocol (as STM32-L476RG_raw/board/runtime/rt_start.S): this marker before
// main, \x02SILICA:EXIT:<status>\x03 at the end (rt_uefi_platform.S). Everything between is the program's.
.Lpci_line:
    .asciz "pci functions: "
.Lcores_line:
    .asciz "SILICA pc_uefi: cores running: "
.Lstart_marker:
    .byte 0x02
    .ascii "SILICA:START"
    .byte 0x03, 0
.Lboot_line:
    .asciz "SILICA pc_uefi: efi_main, image at "
.Lbad_relocation:
    .asciz "relocation type other than R_X86_64_RELATIVE"
.Lno_main_stack:
    .asciz "no memory for main's stack"
.Lfirmware_failed:
    .asciz "GetMemoryMap or ExitBootServices failed"
.Ltls_too_big:
    .asciz "thread-local block larger than SILICA_PLAT_TLS_AREA"

// The PE base relocation table objcopy needs to mark the image relocatable: one block, one no-op entry.
// The real relocations are the ELF ones applied above.
    .section .reloc, "a"
    .long 0
    .long 10
    .word 0

    .section .note.GNU-stack, "", @progbits
