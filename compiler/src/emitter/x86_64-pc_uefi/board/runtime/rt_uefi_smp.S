// rt_uefi_smp.S: the other cores (slot 8; target sheet "Cores", decision D-Q1: INIT, SIPI, SIPI).
//
//   - silica_plat_acpi_find, before ExitBootServices: the ACPI 2.0 RSDP from the UEFI configuration table.
//   - silica_plat_smp_start, after the bootstrap core is fully set up: the enabled processors of the ACPI
//     MADT; each one other than the bootstrap core is started through the local APIC with INIT, then SIPI
//     twice, at a real-mode trampoline copied to TRAMP_BASE (below 1 MiB, which the page allocator never
//     hands out). The trampoline goes from real mode to protected mode to long mode with the bootstrap core's
//     page tables, CR4 (less PCIDE) and EFER (less LMA), then jumps to silica_plat_ap_entry in the image on a
//     stack of its own. Cores start one at a time; each says it is alive before the next is started.
//   - silica_plat_ap_entry: the core's XCR0 as the bootstrap core's, its per-core area, GDT, TSS and IDT
//     (silica_plat_cpu_init), its timer, and then the scheduler, with nothing of its own to run.
//
// Facts to check before relying on them further (ACPI 6.5 §5.2.5 RSDP, §5.2.8 XSDT, §5.2.12 MADT and
// §5.2.12.2 Processor Local APIC structure; UEFI 2.10 §4.6 EFI_ACPI_20_TABLE_GUID; Intel SDM vol. 3A §8.4.4
// MP initialization and §11.6.1 the ICR): RSDP XsdtAddress @24; table header 36 bytes, Length @4; MADT
// entries from offset 44, each { type u8, length u8 }, type 0 = processor local APIC { acpi id @2, apic id @3,
// flags u32 @4: bit 0 enabled, bit 1 online capable }; ICR low 0x300, high 0x310 (destination << 24);
// INIT 0x4500, SIPI 0x4600 | vector; delivery status bit 12; local APIC id register 0x20 (id << 24).

    .intel_syntax noprefix

    .set TRAMP_BASE, 0x8000
    .set MAX_CPUS, 16                                 // as rt_uefi_cpu.S
    .set TRAMP_VECTOR, TRAMP_BASE >> 12
    .set AP_STACK_BYTES, 16384
// The trampoline's layout: fixed offsets from TRAMP_BASE.
    .set OFF_PM, 0x40
    .set OFF_LM, 0x80
    .set OFF_GDT, 0xC0
    .set OFF_GDTR, 0xE0
    .set OFF_CR3, 0x100
    .set OFF_CR4, 0x108
    .set OFF_EFER, 0x110
    .set OFF_STACK, 0x118
    .set OFF_ENTRY, 0x120
    .set OFF_INDEX, 0x128
    .set OFF_END, 0x130
    .set APIC_ID, 0x20
    .set APIC_ICR_LO, 0x300
    .set APIC_ICR_HI, 0x310
    .set ST_CONFIG_COUNT, 104
    .set ST_CONFIG_TABLE, 112
    .set MSR_EFER, 0xC0000080

    .section .text.silica_plat, "ax", @progbits

// silica_plat_acpi_find: the configuration table entry whose GUID is EFI_ACPI_20_TABLE_GUID
// (8868e871-e4f1-11d3-bc22-0080c73c8881); entries are { GUID, VendorTable pointer }, 24 bytes.
    .globl silica_plat_acpi_find
    .type silica_plat_acpi_find, @function
silica_plat_acpi_find:
    mov rax, QWORD PTR [rip + silica_plat_system_table]
    mov rcx, QWORD PTR [rax + ST_CONFIG_COUNT]
    mov rdx, QWORD PTR [rax + ST_CONFIG_TABLE]
    mov r8, QWORD PTR [rip + .Lacpi20_guid]
    mov r9, QWORD PTR [rip + .Lacpi20_guid + 8]
1:
    test rcx, rcx
    jz 3f
    cmp QWORD PTR [rdx], r8
    jne 2f
    cmp QWORD PTR [rdx + 8], r9
    jne 2f
    mov rax, QWORD PTR [rdx + 16]
    mov QWORD PTR [rip + silica_plat_rsdp], rax
    ret
2:
    add rdx, 24
    dec rcx
    jmp 1b
3:
    ret
    .size silica_plat_acpi_find, . - silica_plat_acpi_find

// silica_plat_acpi_table(edi = signature, 4 ASCII bytes little-endian) -> rax: the first table in the
// XSDT with that signature, or 0. Leaves every register but rax, rcx, rdx, r8 and the flags.
    .globl silica_plat_acpi_table
    .type silica_plat_acpi_table, @function
silica_plat_acpi_table:
    mov rax, QWORD PTR [rip + silica_plat_rsdp]
    test rax, rax
    jz 6f
    mov rax, QWORD PTR [rax + 24]                    // XsdtAddress
    test rax, rax
    jz 6f
    mov ecx, DWORD PTR [rax + 4]                     // the XSDT's length
    lea rdx, [rax + 36]
    add rcx, rax
4:
    cmp rdx, rcx
    jae 6f
    mov r8, QWORD PTR [rdx]
    cmp DWORD PTR [r8], edi
    je 5f
    add rdx, 8
    jmp 4b
5:
    mov rax, r8
    ret
6:
    xor eax, eax
    ret
    .size silica_plat_acpi_table, . - silica_plat_acpi_table

// silica_plat_madt() -> rax: the MADT (signature "APIC"), or 0.
    .type silica_plat_madt, @function
silica_plat_madt:
    push rdi
    mov edi, 0x43495041                              // "APIC"
    call silica_plat_acpi_table
    pop rdi
    ret
    .size silica_plat_madt, . - silica_plat_madt

// silica_plat_icr(edi = destination APIC id, esi = command): one interprocessor interrupt, after the last one
// was delivered.
    .type silica_plat_icr, @function
silica_plat_icr:
    mov rax, QWORD PTR [rip + silica_plat_apic]
7:
    test DWORD PTR [rax + APIC_ICR_LO], 0x1000
    jnz 7b
    shl edi, 24
    mov DWORD PTR [rax + APIC_ICR_HI], edi
    mov DWORD PTR [rax + APIC_ICR_LO], esi
    ret
    .size silica_plat_icr, . - silica_plat_icr

// silica_plat_wait_us(edi = microseconds), on the TSC.
    .type silica_plat_wait_us, @function
silica_plat_wait_us:
    push rbx
    mov ebx, edi
    imul rbx, rbx, 1000
    call silica_plat_now_ns
    add rbx, rax
8:
    pause
    call silica_plat_now_ns
    cmp rax, rbx
    jb 8b
    pop rbx
    ret
    .size silica_plat_wait_us, . - silica_plat_wait_us

// silica_plat_smp_start: starts every other enabled processor of the MADT. silica_plat_ncpu becomes the
// number of cores running.
    .globl silica_plat_smp_start
    .type silica_plat_smp_start, @function
silica_plat_smp_start:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call silica_plat_madt
    test rax, rax
    jz 20f
    mov r12, rax                                      // the MADT
    mov rax, QWORD PTR [rip + silica_plat_apic]
    mov r13d, DWORD PTR [rax + APIC_ID]
    shr r13d, 24                                      // the bootstrap core's APIC id
    // the trampoline and its fixed data: page tables, CR4, EFER, XCR0, entry point
    mov rdi, TRAMP_BASE
    lea rsi, [rip + silica_plat_tramp_start]
    lea rcx, [rip + silica_plat_tramp_end]
    sub rcx, rsi
    cld
    rep movsb
    mov rax, cr3
    mov ecx, TRAMP_BASE
    mov QWORD PTR [rcx + OFF_CR3], rax
    mov rax, cr4
    and eax, ~(1 << 17)                               // PCIDE may be set only in long mode
    mov ecx, TRAMP_BASE
    mov QWORD PTR [rcx + OFF_CR4], rax
    mov ecx, MSR_EFER
    rdmsr
    and eax, ~(1 << 10)                               // LMA is the processor's to set
    mov ecx, TRAMP_BASE
    mov DWORD PTR [rcx + OFF_EFER], eax
    lea rax, [rip + silica_plat_ap_entry]
    mov ecx, TRAMP_BASE
    mov QWORD PTR [rcx + OFF_ENTRY], rax
    mov rax, cr4
    bt rax, 18                                        // OSXSAVE: keep XCR0 for the others
    jnc 9f
    xor ecx, ecx
    xgetbv
    mov DWORD PTR [rip + silica_plat_xcr0], eax
    mov DWORD PTR [rip + silica_plat_xcr0 + 4], edx
    mov BYTE PTR [rip + silica_plat_xcr0_valid], 1
9:
    // the MADT's processor entries
    mov r14d, DWORD PTR [r12 + 4]
    add r14, r12                                      // the MADT's end
    lea rbx, [r12 + 44]
10:
    cmp rbx, r14
    jae 20f
    movzx eax, BYTE PTR [rbx + 1]
    test eax, eax
    jz 20f
    cmp BYTE PTR [rbx], 0
    jne 19f
    test DWORD PTR [rbx + 4], 3
    jz 19f
    movzx r15d, BYTE PTR [rbx + 3]                    // its APIC id
    cmp r15d, r13d
    je 19f
    mov rax, QWORD PTR [rip + silica_plat_ncpu]
    cmp rax, MAX_CPUS
    jae 20f
    // its stack and index, then INIT, SIPI, SIPI, and wait up to 100 ms for it to say it is alive
    mov edi, AP_STACK_BYTES
    call silica_plat_page_alloc
    test rax, rax
    jz 20f
    add rax, AP_STACK_BYTES
    mov ecx, TRAMP_BASE
    mov QWORD PTR [rcx + OFF_STACK], rax
    mov rax, QWORD PTR [rip + silica_plat_ncpu]
    mov ecx, TRAMP_BASE
    mov QWORD PTR [rcx + OFF_INDEX], rax
    mov r12, QWORD PTR [rip + silica_plat_alive]
    mov edi, r15d
    mov esi, 0x4500
    call silica_plat_icr
    mov edi, 10000
    call silica_plat_wait_us
    mov edi, r15d
    mov esi, 0x4600 | TRAMP_VECTOR
    call silica_plat_icr
    mov edi, 200
    call silica_plat_wait_us
    mov edi, r15d
    mov esi, 0x4600 | TRAMP_VECTOR
    call silica_plat_icr
    call silica_plat_now_ns
    lea r15, [rax + 100000000]
11:
    cmp QWORD PTR [rip + silica_plat_alive], r12
    jne 12f
    call silica_plat_now_ns
    cmp rax, r15
    jb 11b
    jmp 18f
12:
    inc QWORD PTR [rip + silica_plat_ncpu]
18:
    call silica_plat_madt
    mov r12, rax
19:
    movzx eax, BYTE PTR [rbx + 1]
    add rbx, rax
    jmp 10b
20:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
    .size silica_plat_smp_start, . - silica_plat_smp_start

// silica_plat_ap_entry: a started core, in long mode on its own stack, interrupts off.
    .type silica_plat_ap_entry, @function
silica_plat_ap_entry:
    and rsp, -16
    cmp BYTE PTR [rip + silica_plat_xcr0_valid], 0
    je 21f
    xor ecx, ecx
    mov eax, DWORD PTR [rip + silica_plat_xcr0]
    mov edx, DWORD PTR [rip + silica_plat_xcr0 + 4]
    xsetbv
21:
    mov edi, TRAMP_BASE
    mov rdi, QWORD PTR [rdi + OFF_INDEX]
    push rdi
    sub rsp, 8
    call silica_plat_cpu_init
    add rsp, 8
    pop rdi
    lock inc QWORD PTR [rip + silica_plat_alive]
    call silica_plat_timer_start
    cli
    call silica_plat_lock
    mov rsp, QWORD PTR gs:[56]                        // the core's scheduler stack
    jmp silica_plat_schedule
    .size silica_plat_ap_entry, . - silica_plat_ap_entry

    .section .rodata
    .p2align 3
.Lacpi20_guid:
    .long 0x8868e871
    .word 0xe4f1, 0x11d3
    .byte 0xbc, 0x22, 0x00, 0x80, 0xc7, 0x3c, 0x88, 0x81

// The trampoline: copied to TRAMP_BASE and run from there, so every address in it is TRAMP_BASE + its offset.
    .data
    .p2align 4
silica_plat_tramp_start:
    .code16
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    lgdt [TRAMP_BASE + OFF_GDTR]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    .byte 0x66, 0xEA                                  // jmp far 0x08:OFF_PM (32-bit offset)
    .long TRAMP_BASE + OFF_PM
    .word 0x08
    .org silica_plat_tramp_start + OFF_PM
    .code32
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov eax, DWORD PTR [TRAMP_BASE + OFF_CR4]
    mov cr4, eax
    mov eax, DWORD PTR [TRAMP_BASE + OFF_CR3]
    mov cr3, eax
    mov ecx, MSR_EFER
    mov eax, DWORD PTR [TRAMP_BASE + OFF_EFER]
    xor edx, edx
    wrmsr
    mov eax, cr0
    or eax, 0x80000001
    mov cr0, eax
    .byte 0xEA                                        // jmp far 0x18:OFF_LM
    .long TRAMP_BASE + OFF_LM
    .word 0x18
    .org silica_plat_tramp_start + OFF_LM
    .code64
    mov eax, TRAMP_BASE + OFF_STACK
    mov rsp, QWORD PTR [rax]
    mov eax, TRAMP_BASE + OFF_ENTRY
    mov rax, QWORD PTR [rax]
    jmp rax
    .org silica_plat_tramp_start + OFF_GDT
    .quad 0
    .quad 0x00CF9A000000FFFF                          // 0x08: 32-bit code
    .quad 0x00CF92000000FFFF                          // 0x10: data
    .quad 0x00AF9A000000FFFF                          // 0x18: 64-bit code
    .org silica_plat_tramp_start + OFF_GDTR
    .word 4 * 8 - 1
    .long TRAMP_BASE + OFF_GDT
    .org silica_plat_tramp_start + OFF_END
silica_plat_tramp_end:

    .p2align 3
silica_plat_rsdp:
    .quad 0
silica_plat_alive:
    .quad 0
silica_plat_xcr0:
    .quad 0
silica_plat_xcr0_valid:
    .byte 0

    .section .note.GNU-stack, "", @progbits
