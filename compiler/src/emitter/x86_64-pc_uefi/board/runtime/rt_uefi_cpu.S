// rt_uefi_cpu.S: the processor state the pc_uefi pack owns after leaving the firmware, per core.
//
//   - Each core has a per-core area (PERCPU_BYTES, reached through IA32_GS_BASE; the runtime uses FS only):
//       0 self         8 core index      16 current thread index (-1: none)   24 current TCB (0: none)
//      32 SYSCALL scratch                 40 APIC id         48 round-robin cursor
//      56 top of its scheduler stack      64..127 the resume stack (rt_uefi_thread.S)
//     128 its TSS (104 bytes)            240 its GDT (5 entries)   288 its GDTR
//   - Each core's GDT: null, 64-bit code 0x08, data 0x10, its TSS at 0x18 (a 16-byte system descriptor). The
//     TSS carries two interrupt stacks: IST1 for the timer and device interrupts, IST2 for processor faults.
//     Every interrupt arrives on one of them, never on the interrupted thread's stack, so neither the System
//     V red zone nor an actor's stack chunk is ever written by an interrupt.
//   - One IDT for all cores: vectors 0-31 (processor faults) report and end the program (status 70; slot 9
//     routes them to the runtime's handlers), 32 is the timer, 255 the spurious vector, the rest are
//     acknowledged and ignored.
//   - Each core's local APIC timer, periodic, QUANTUM_US a period, calibrated once against the TSC on the
//     bootstrap core; its interrupt preempts the running thread (rt_uefi_thread.S). The legacy PIC is masked.
//   - Device interrupts: vectors DEVICE_VECTOR_BASE + i (i < DEVICE_VECTORS), one per PCI function of the
//     device descriptor (rt_uefi_device.S), each an MSI-X message its driver programs. The handler only
//     acknowledges the interrupt, marks function i pending and wakes the delivery thread, which casts :irq
//     to the actor that owns the function (device spec §9).
//   - An idle core halts (silica_plat_idle_halt): its timer is shortened to the nearest timed wait, never
//     longer than a quantum, and any core that makes a thread runnable while a core is halted sends the
//     others the wake interrupt (vector WAKE_VECTOR, acknowledged and ignored; silica_plat_wake_idle).
//   - SYSCALL: the runtime makes a few Linux system calls (write 1, writev 20, exit 60, futex 202, exit_group 231, getrandom 318). The
//     dispatcher switches to the calling thread's own kernel stack at once, takes the pack's lock
//     (rt_uefi_lock.S), and returns without touching the caller's stack; around a futex wait (which may
//     switch threads, and cores) it keeps the caller's SSE state, which the kernel preserves on Linux.
//
// Facts to check before slot 9 builds on them (Intel SDM vol. 3A: §5.8.8 SYSCALL/SYSRET, §6.10-6.14 IDT and
// gate descriptors, §7.7 the 64-bit TSS and IST, ch. 11 the local APIC; AMD APM vol. 2): MSR numbers
// IA32_EFER 0xC0000080, IA32_STAR 0xC0000081, IA32_LSTAR 0xC0000082, IA32_FMASK 0xC0000084, IA32_GS_BASE
// 0xC0000101, IA32_APIC_BASE 0x1B; xAPIC registers TPR 0x80, EOI 0xB0, SVR 0xF0, LVT timer 0x320, initial
// count 0x380, current count 0x390, divide configuration 0x3E0.

    .intel_syntax noprefix

    .set KERNEL_CS, 0x08
    .set KERNEL_DS, 0x10
    .set TSS_SEL, 0x18
    .set MSR_EFER, 0xC0000080
    .set MSR_STAR, 0xC0000081
    .set MSR_LSTAR, 0xC0000082
    .set MSR_FMASK, 0xC0000084
    .set MSR_GS_BASE, 0xC0000101
    .set MSR_APIC_BASE, 0x1B
    .set APIC_TPR, 0x80
    .set APIC_EOI, 0xB0
    .set APIC_SVR, 0xF0
    .set APIC_LVT_TIMER, 0x320
    .set APIC_INIT_COUNT, 0x380
    .set APIC_CUR_COUNT, 0x390
    .set APIC_DIVIDE, 0x3E0
    .set TIMER_VECTOR, 32
    .set SPURIOUS_VECTOR, 255
    .set QUANTUM_US, 4000
    .set WAKE_VECTOR, 0xFC
    .set DEVICE_VECTOR_BASE, 0x40                     // function i of the device descriptor: vector 0x40 + i
    .set DEVICE_VECTORS, 63
    .set APIC_ICR_LO, 0x300
    .set IST_BYTES, 16384
    .set SCHED_BYTES, 16384
    .set ENOSYS, 38
    .set MAX_CPUS, 16
    .set PERCPU_BYTES, 512
    .set P_SELF, 0
    .set P_INDEX, 8
    .set P_CURRENT, 16
    .set P_TCB, 24
    .set P_SCRATCH, 32
    .set P_SCHED_TOP, 56
    .set P_TSS, 128
    .set P_GDT, 240
    .set P_GDTR, 288

    .section .text.silica_plat, "ax", @progbits

// silica_plat_avx_enable: the AVX state, which the emitted code's VEX-encoded instructions need (float16 is
// widened and narrowed with the F16C instructions vcvtph2ps and vcvtps2ph; without CR4.OSXSAVE and XCR0.AVX
// they raise #UD). When CPUID.1:ECX has XSAVE (bit 26): CR4.OSXSAVE (bit 18) on, then XCR0 keeps what the
// firmware set and gains x87 (bit 0), SSE (bit 1) and, when CPUID.1:ECX has AVX (bit 28), AVX (bit 2). The
// threads' state is still saved with fxsave: the emitted code uses no ymm register, and VEX-128 instructions
// clear the upper halves, so the upper halves are zero in every thread. Every core runs it (the other cores
// also take the bootstrap core's CR4 and XCR0 from the start trampoline, rt_uefi_smp.S). Keeps rdi.
// Facts: Intel SDM vol. 1 §13.2 and §14.3 (enabling the AVX state), vol. 3A §2.5 (CR4.OSXSAVE), §2.6 (XCR0).
    .type silica_plat_avx_enable, @function
silica_plat_avx_enable:
    push rbx
    push rdi
    mov eax, 1
    cpuid
    bt ecx, 26                                        // XSAVE
    jnc 1f
    mov ebx, ecx                                      // keep the feature bits
    mov rax, cr4
    bts rax, 18                                       // OSXSAVE
    mov cr4, rax
    xor ecx, ecx
    xgetbv                                            // XCR0 as the firmware left it
    or eax, 3                                         // x87, SSE
    bt ebx, 28                                        // AVX
    jnc 2f
    or eax, 4
2:
    xor ecx, ecx
    xsetbv
1:
    pop rdi
    pop rbx
    ret
    .size silica_plat_avx_enable, . - silica_plat_avx_enable

// silica_plat_cpu_init(edi = core index): this core's per-core area, GDT with its TSS, segments, the IDT
// (built by core 0), SYSCALL, and the AVX state (silica_plat_avx_enable). Interrupts stay off.
    .globl silica_plat_cpu_init
    .type silica_plat_cpu_init, @function
silica_plat_cpu_init:
    push rbx
    push r12
    sub rsp, 8
    mov r12d, edi
    call silica_plat_avx_enable
    mov eax, edi
    imul rax, rax, PERCPU_BYTES
    lea rbx, [rip + silica_plat_percpu]
    add rbx, rax
    mov QWORD PTR [rbx + P_SELF], rbx
    mov QWORD PTR [rbx + P_INDEX], r12
    mov QWORD PTR [rbx + P_CURRENT], -1
    mov QWORD PTR [rbx + P_TCB], 0
    lea rax, [r12 + 1]
    imul rax, rax, SCHED_BYTES
    lea rcx, [rip + silica_plat_sched_stacks]
    add rax, rcx
    mov QWORD PTR [rbx + P_SCHED_TOP], rax
    mov rax, rbx
    mov rdx, rbx
    shr rdx, 32
    mov ecx, MSR_GS_BASE
    wrmsr
    // the TSS: IST1 and IST2 tops
    lea rax, [r12 + 1]
    imul rax, rax, IST_BYTES
    lea rcx, [rip + silica_plat_ist1]
    add rcx, rax
    mov QWORD PTR [rbx + P_TSS + 36], rcx
    lea rcx, [rip + silica_plat_ist2]
    add rcx, rax
    mov QWORD PTR [rbx + P_TSS + 44], rcx
    mov WORD PTR [rbx + P_TSS + 102], 104                    // no I/O permission map
    // the GDT: the three fixed entries, then the TSS descriptor
    mov QWORD PTR [rbx + P_GDT + 0], 0
    mov rax, 0x00AF9A000000FFFF
    mov QWORD PTR [rbx + P_GDT + 8], rax
    mov rax, 0x00CF92000000FFFF
    mov QWORD PTR [rbx + P_GDT + 16], rax
    lea rax, [rbx + P_TSS]
    mov rdx, rax
    and edx, 0xFFFF
    shl rdx, 16
    or rdx, 103
    mov rcx, rax
    shr rcx, 16
    and ecx, 0xFF
    shl rcx, 32
    or rdx, rcx
    mov rcx, 0x89
    shl rcx, 40
    or rdx, rcx
    mov rcx, rax
    shr rcx, 24
    and ecx, 0xFF
    shl rcx, 56
    or rdx, rcx
    mov QWORD PTR [rbx + P_GDT + TSS_SEL], rdx
    shr rax, 32
    mov QWORD PTR [rbx + P_GDT + TSS_SEL + 8], rax
    mov WORD PTR [rbx + P_GDTR], 5 * 8 - 1
    lea rax, [rbx + P_GDT]
    mov QWORD PTR [rbx + P_GDTR + 2], rax
    lgdt [rbx + P_GDTR]
    push KERNEL_CS
    lea rax, [rip + 1f]
    push rax
    .byte 0x48, 0xCB                  // retfq (REX.W RETF): pops RIP, then CS
1:
    mov eax, KERNEL_DS
    mov ds, eax
    mov es, eax
    mov ss, eax
    mov eax, TSS_SEL
    ltr ax
    test r12d, r12d
    jnz 2f
    call silica_plat_idt_build
2:
    lidt [rip + silica_plat_idtr]
    mov ecx, MSR_EFER
    rdmsr
    or eax, 1
    wrmsr
    mov ecx, MSR_STAR
    xor eax, eax
    mov edx, KERNEL_CS
    wrmsr
    mov ecx, MSR_LSTAR
    lea rax, [rip + silica_plat_syscall_entry]
    mov rdx, rax
    shr rdx, 32
    wrmsr
    mov ecx, MSR_FMASK
    mov eax, 0x700
    xor edx, edx
    wrmsr
    add rsp, 8
    pop r12
    pop rbx
    ret
    .size silica_plat_cpu_init, . - silica_plat_cpu_init

// silica_plat_idt_build: 256 interrupt gates, code selector 0x08, faults on IST2, the rest on IST1.
    .type silica_plat_idt_build, @function
silica_plat_idt_build:
    lea r8, [rip + silica_plat_idt]
    xor ecx, ecx
3:
    cmp ecx, 256
    jae 6f
    cmp ecx, 32
    jae 4f
    lea rax, [rip + silica_plat_fault_stubs]
    mov rax, QWORD PTR [rax + rcx * 8]
    mov r9d, 2
    jmp 5f
4:
    lea rax, [rip + silica_plat_isr_other]
    mov r9d, 1
    cmp ecx, TIMER_VECTOR
    jne 41f
    lea rax, [rip + silica_plat_isr_timer]
41:
    cmp ecx, 0xFD
    jne 42f
    lea rax, [rip + silica_plat_isr_flush]
42:
    cmp ecx, DEVICE_VECTOR_BASE
    jb 43f
    cmp ecx, DEVICE_VECTOR_BASE + DEVICE_VECTORS
    jae 43f
    lea rax, [rip + silica_plat_dev_stubs]
    mov rax, QWORD PTR [rax + rcx * 8 - DEVICE_VECTOR_BASE * 8]
43:
    cmp ecx, SPURIOUS_VECTOR
    jne 5f
    lea rax, [rip + silica_plat_isr_spurious]
5:
    mov rdx, rax
    and edx, 0xFFFF
    mov r10, KERNEL_CS
    shl r10, 16
    or rdx, r10
    mov r10, r9
    shl r10, 32
    or rdx, r10
    mov r10, 0x8E
    shl r10, 40
    or rdx, r10
    mov r10, rax
    shr r10, 16
    and r10d, 0xFFFF
    shl r10, 48
    or rdx, r10
    mov r10, rcx
    shl r10, 4
    mov QWORD PTR [r8 + r10], rdx
    shr rax, 32
    mov QWORD PTR [r8 + r10 + 8], rax
    inc ecx
    jmp 3b
6:
    mov QWORD PTR [rip + silica_plat_idtr + 2], r8
    ret
    .size silica_plat_idt_build, . - silica_plat_idt_build

// silica_plat_timer_start(edi = core index): this core's local APIC on, its timer periodic at QUANTUM_US.
// Core 0 masks the legacy PIC and calibrates the count against the TSC over 10 ms; the others reuse it.
// Interrupts are on afterwards.
    .globl silica_plat_timer_start
    .type silica_plat_timer_start, @function
silica_plat_timer_start:
    push rbx
    push r12
    sub rsp, 8
    mov r12d, edi
    mov ecx, MSR_APIC_BASE
    rdmsr
    and eax, 0xFFFFF000
    shl rdx, 32
    or rax, rdx
    mov rbx, rax
    mov QWORD PTR [rip + silica_plat_apic], rax
    mov DWORD PTR [rbx + APIC_TPR], 0
    mov DWORD PTR [rbx + APIC_SVR], 0x100 | SPURIOUS_VECTOR
    mov DWORD PTR [rbx + APIC_DIVIDE], 0x3
    test r12d, r12d
    jnz 9f
    mov al, 0xFF
    out 0x21, al
    out 0xA1, al
    mov DWORD PTR [rbx + APIC_LVT_TIMER], 0x10000 | TIMER_VECTOR
    mov DWORD PTR [rbx + APIC_INIT_COUNT], 0xFFFFFFFF
    call silica_plat_now_ns
    lea r12, [rax + 10000000]
7:
    call silica_plat_now_ns
    cmp rax, r12
    jb 7b
    mov eax, 0xFFFFFFFF
    sub eax, DWORD PTR [rbx + APIC_CUR_COUNT]
    imul rax, rax, QUANTUM_US
    xor edx, edx
    mov ecx, 10000
    div rcx
    test eax, eax
    jnz 8f
    mov eax, 1
8:
    mov DWORD PTR [rip + silica_plat_timer_count], eax
9:
    mov eax, DWORD PTR [rip + silica_plat_timer_count]
    mov DWORD PTR [rbx + APIC_LVT_TIMER], 0x20000 | TIMER_VECTOR
    mov DWORD PTR [rbx + APIC_INIT_COUNT], eax
    sti
    add rsp, 8
    pop r12
    pop rbx
    ret
    .size silica_plat_timer_start, . - silica_plat_timer_start

// silica_plat_idle_halt(rdi = nanoseconds to sleep at most; 0: a quantum): for the scheduler, the lock let go
// and interrupts off. The core's timer period becomes that time (never longer than a quantum), the core halts
// until an interrupt (its timer, or another core's wake interrupt), and the period is a quantum again.
// Returns with interrupts off. Clobbers rax, rcx, rdx, r8.
    .globl silica_plat_idle_halt
    .type silica_plat_idle_halt, @function
silica_plat_idle_halt:
    mov ecx, DWORD PTR [rip + silica_plat_timer_count]
    mov rax, rdi
    test rax, rax
    jz 2f
    cmp rax, QUANTUM_US * 1000
    jae 2f
    imul rax, rcx
    xor edx, edx
    mov r8d, QUANTUM_US * 1000
    div r8
    test eax, eax
    jnz 1f
    mov eax, 1
1:
    mov ecx, eax
2:
    mov rdx, QWORD PTR [rip + silica_plat_apic]
    mov DWORD PTR [rdx + APIC_INIT_COUNT], ecx
    sti
    hlt
    cli
    mov eax, DWORD PTR [rip + silica_plat_timer_count]
    mov DWORD PTR [rdx + APIC_INIT_COUNT], eax
    ret
    .size silica_plat_idle_halt, . - silica_plat_idle_halt

// silica_plat_wake_idle(): when any core is halted, sends every other core the wake interrupt, so a thread
// just made runnable is taken at once. Called with the lock held. Keeps every register.
    .globl silica_plat_wake_idle
    .type silica_plat_wake_idle, @function
silica_plat_wake_idle:
    cmp QWORD PTR [rip + silica_plat_idle_cores], 0
    je 4f
    push rax
    mov rax, QWORD PTR [rip + silica_plat_apic]
3:
    test DWORD PTR [rax + APIC_ICR_LO], 0x1000
    jz 31f
    pause
    jmp 3b
31:
    mov DWORD PTR [rax + APIC_ICR_LO], 0xC0000 | WAKE_VECTOR   // all but this core
    pop rax
4:
    ret
    .size silica_plat_wake_idle, . - silica_plat_wake_idle

// ---- interrupt handlers -----------------------------------------------------------------------------

    .globl silica_plat_isr_timer
    .type silica_plat_isr_timer, @function
silica_plat_isr_timer:
    push rax
    mov rax, QWORD PTR [rip + silica_plat_apic]
    mov DWORD PTR [rax + APIC_EOI], 0
    lock inc QWORD PTR [rip + silica_plat_ticks]
    pop rax
    jmp silica_plat_preempt
    .size silica_plat_isr_timer, . - silica_plat_isr_timer

// Device interrupts (vector DEVICE_VECTOR_BASE + i, rax = i): acknowledged, function i marked pending
// (silica_plat_irq_pending), the delivery thread woken (silica_plat_irq_kick). Nothing else happens here:
// the interrupted code may hold any lock, so no runtime code runs (device spec §9).
silica_plat_isr_dev_0:
    push rax
    mov eax, 0
    jmp silica_plat_isr_device
silica_plat_isr_dev_1:
    push rax
    mov eax, 1
    jmp silica_plat_isr_device
silica_plat_isr_dev_2:
    push rax
    mov eax, 2
    jmp silica_plat_isr_device
silica_plat_isr_dev_3:
    push rax
    mov eax, 3
    jmp silica_plat_isr_device
silica_plat_isr_dev_4:
    push rax
    mov eax, 4
    jmp silica_plat_isr_device
silica_plat_isr_dev_5:
    push rax
    mov eax, 5
    jmp silica_plat_isr_device
silica_plat_isr_dev_6:
    push rax
    mov eax, 6
    jmp silica_plat_isr_device
silica_plat_isr_dev_7:
    push rax
    mov eax, 7
    jmp silica_plat_isr_device
silica_plat_isr_dev_8:
    push rax
    mov eax, 8
    jmp silica_plat_isr_device
silica_plat_isr_dev_9:
    push rax
    mov eax, 9
    jmp silica_plat_isr_device
silica_plat_isr_dev_10:
    push rax
    mov eax, 10
    jmp silica_plat_isr_device
silica_plat_isr_dev_11:
    push rax
    mov eax, 11
    jmp silica_plat_isr_device
silica_plat_isr_dev_12:
    push rax
    mov eax, 12
    jmp silica_plat_isr_device
silica_plat_isr_dev_13:
    push rax
    mov eax, 13
    jmp silica_plat_isr_device
silica_plat_isr_dev_14:
    push rax
    mov eax, 14
    jmp silica_plat_isr_device
silica_plat_isr_dev_15:
    push rax
    mov eax, 15
    jmp silica_plat_isr_device
silica_plat_isr_dev_16:
    push rax
    mov eax, 16
    jmp silica_plat_isr_device
silica_plat_isr_dev_17:
    push rax
    mov eax, 17
    jmp silica_plat_isr_device
silica_plat_isr_dev_18:
    push rax
    mov eax, 18
    jmp silica_plat_isr_device
silica_plat_isr_dev_19:
    push rax
    mov eax, 19
    jmp silica_plat_isr_device
silica_plat_isr_dev_20:
    push rax
    mov eax, 20
    jmp silica_plat_isr_device
silica_plat_isr_dev_21:
    push rax
    mov eax, 21
    jmp silica_plat_isr_device
silica_plat_isr_dev_22:
    push rax
    mov eax, 22
    jmp silica_plat_isr_device
silica_plat_isr_dev_23:
    push rax
    mov eax, 23
    jmp silica_plat_isr_device
silica_plat_isr_dev_24:
    push rax
    mov eax, 24
    jmp silica_plat_isr_device
silica_plat_isr_dev_25:
    push rax
    mov eax, 25
    jmp silica_plat_isr_device
silica_plat_isr_dev_26:
    push rax
    mov eax, 26
    jmp silica_plat_isr_device
silica_plat_isr_dev_27:
    push rax
    mov eax, 27
    jmp silica_plat_isr_device
silica_plat_isr_dev_28:
    push rax
    mov eax, 28
    jmp silica_plat_isr_device
silica_plat_isr_dev_29:
    push rax
    mov eax, 29
    jmp silica_plat_isr_device
silica_plat_isr_dev_30:
    push rax
    mov eax, 30
    jmp silica_plat_isr_device
silica_plat_isr_dev_31:
    push rax
    mov eax, 31
    jmp silica_plat_isr_device
silica_plat_isr_dev_32:
    push rax
    mov eax, 32
    jmp silica_plat_isr_device
silica_plat_isr_dev_33:
    push rax
    mov eax, 33
    jmp silica_plat_isr_device
silica_plat_isr_dev_34:
    push rax
    mov eax, 34
    jmp silica_plat_isr_device
silica_plat_isr_dev_35:
    push rax
    mov eax, 35
    jmp silica_plat_isr_device
silica_plat_isr_dev_36:
    push rax
    mov eax, 36
    jmp silica_plat_isr_device
silica_plat_isr_dev_37:
    push rax
    mov eax, 37
    jmp silica_plat_isr_device
silica_plat_isr_dev_38:
    push rax
    mov eax, 38
    jmp silica_plat_isr_device
silica_plat_isr_dev_39:
    push rax
    mov eax, 39
    jmp silica_plat_isr_device
silica_plat_isr_dev_40:
    push rax
    mov eax, 40
    jmp silica_plat_isr_device
silica_plat_isr_dev_41:
    push rax
    mov eax, 41
    jmp silica_plat_isr_device
silica_plat_isr_dev_42:
    push rax
    mov eax, 42
    jmp silica_plat_isr_device
silica_plat_isr_dev_43:
    push rax
    mov eax, 43
    jmp silica_plat_isr_device
silica_plat_isr_dev_44:
    push rax
    mov eax, 44
    jmp silica_plat_isr_device
silica_plat_isr_dev_45:
    push rax
    mov eax, 45
    jmp silica_plat_isr_device
silica_plat_isr_dev_46:
    push rax
    mov eax, 46
    jmp silica_plat_isr_device
silica_plat_isr_dev_47:
    push rax
    mov eax, 47
    jmp silica_plat_isr_device
silica_plat_isr_dev_48:
    push rax
    mov eax, 48
    jmp silica_plat_isr_device
silica_plat_isr_dev_49:
    push rax
    mov eax, 49
    jmp silica_plat_isr_device
silica_plat_isr_dev_50:
    push rax
    mov eax, 50
    jmp silica_plat_isr_device
silica_plat_isr_dev_51:
    push rax
    mov eax, 51
    jmp silica_plat_isr_device
silica_plat_isr_dev_52:
    push rax
    mov eax, 52
    jmp silica_plat_isr_device
silica_plat_isr_dev_53:
    push rax
    mov eax, 53
    jmp silica_plat_isr_device
silica_plat_isr_dev_54:
    push rax
    mov eax, 54
    jmp silica_plat_isr_device
silica_plat_isr_dev_55:
    push rax
    mov eax, 55
    jmp silica_plat_isr_device
silica_plat_isr_dev_56:
    push rax
    mov eax, 56
    jmp silica_plat_isr_device
silica_plat_isr_dev_57:
    push rax
    mov eax, 57
    jmp silica_plat_isr_device
silica_plat_isr_dev_58:
    push rax
    mov eax, 58
    jmp silica_plat_isr_device
silica_plat_isr_dev_59:
    push rax
    mov eax, 59
    jmp silica_plat_isr_device
silica_plat_isr_dev_60:
    push rax
    mov eax, 60
    jmp silica_plat_isr_device
silica_plat_isr_dev_61:
    push rax
    mov eax, 61
    jmp silica_plat_isr_device
silica_plat_isr_dev_62:
    push rax
    mov eax, 62
    jmp silica_plat_isr_device
    .type silica_plat_isr_device, @function
silica_plat_isr_device:
    push rcx
    mov rcx, QWORD PTR [rip + silica_plat_apic]
    mov DWORD PTR [rcx + APIC_EOI], 0
    lock bts QWORD PTR [rip + silica_plat_irq_pending], rax
    call silica_plat_irq_kick
    pop rcx
    pop rax
    iretq
    .size silica_plat_isr_device, . - silica_plat_isr_device

    .type silica_plat_isr_other, @function
silica_plat_isr_other:
    push rax
    mov rax, QWORD PTR [rip + silica_plat_apic]
    test rax, rax
    jz 10f
    mov DWORD PTR [rax + APIC_EOI], 0
10:
    pop rax
    iretq
    .size silica_plat_isr_other, . - silica_plat_isr_other

    .type silica_plat_isr_spurious, @function
silica_plat_isr_spurious:
    iretq
    .size silica_plat_isr_spurious, . - silica_plat_isr_spurious

// Processor faults. Vectors 8, 10-14, 17, 21, 29 and 30 push an error code; the stubs push 0 for the others
// so every fault reaches silica_plat_fault with [rsp] = vector, [rsp + 8] = error code, [rsp + 16] = RIP.
    .macro FAULT_NOERR v
    .type silica_plat_fault_\v, @function
silica_plat_fault_\v:
    push 0
    push \v
    jmp silica_plat_fault
    .endm
    .macro FAULT_ERR v
    .type silica_plat_fault_\v, @function
silica_plat_fault_\v:
    push \v
    jmp silica_plat_fault
    .endm

    FAULT_NOERR 0
    FAULT_NOERR 1
    FAULT_NOERR 2
    FAULT_NOERR 3
    FAULT_NOERR 4
    FAULT_NOERR 5
    FAULT_NOERR 6
    FAULT_NOERR 7
    FAULT_ERR 8
    FAULT_NOERR 9
    FAULT_ERR 10
    FAULT_ERR 11
    FAULT_ERR 12
    FAULT_ERR 13
    FAULT_ERR 14
    FAULT_NOERR 15
    FAULT_NOERR 16
    FAULT_ERR 17
    FAULT_NOERR 18
    FAULT_NOERR 19
    FAULT_NOERR 20
    FAULT_ERR 21
    FAULT_NOERR 22
    FAULT_NOERR 23
    FAULT_NOERR 24
    FAULT_NOERR 25
    FAULT_NOERR 26
    FAULT_NOERR 27
    FAULT_NOERR 28
    FAULT_ERR 29
    FAULT_ERR 30
    FAULT_NOERR 31

// silica_plat_fault: a processor fault, on the core's IST2, [rsp] = vector, [rsp + 8] = error code, then the
// interrupt frame (rip, cs, rflags, rsp, ss). As on Linux, a fault in the program is delivered as a signal to
// the handler the runtime installed with sigaction (SA_SIGINFO; on the thread's alternate stack with
// SA_ONSTACK): #PF and #GP as SIGSEGV, #DE and the floating-point faults as SIGFPE, #UD as SIGILL, #AC as
// SIGBUS. The handler gets (sig, &siginfo, &ucontext) in a Linux signal frame and returns to
// silica_plat_sigreturn, which resumes the (possibly changed) context. A fault in the pack's own code, or one
// whose signal has no handler, gets the pack's fault report and ends the program (status 70).
//
// Layouts (verified on nix for the runtime, emitter/linux_x86_64/regs/README.md §6): siginfo_t 128 bytes,
// si_signo 0, si_errno 4, si_code 8, si_addr 16; ucontext_t 968 bytes, uc_stack 16 (stack_t: sp, flags, size),
// gregs from 40 in the order R8 R9 R10 R11 R12 R13 R14 R15 RDI RSI RBP RBX RDX RAX RCX RSP RIP EFL CSGSFS ERR
// TRAPNO OLDMASK CR2, the FPU state pointer at 224; struct sigaction's SA_ONSTACK 0x08000000.
    .set SA_ONSTACK, 0x08000000
    .set SS_DISABLE, 2
    .set T_ALT_SP, 296
    .set T_ALT_FLAGS, 304
    .set T_ALT_SIZE, 312
    // after the 15 pushes below: the saved registers, then the vector, error and interrupt frame
    .set F_R15, 0
    .set F_R14, 8
    .set F_R13, 16
    .set F_R12, 24
    .set F_R11, 32
    .set F_R10, 40
    .set F_R9, 48
    .set F_R8, 56
    .set F_RBP, 64
    .set F_RDI, 72
    .set F_RSI, 80
    .set F_RDX, 88
    .set F_RCX, 96
    .set F_RBX, 104
    .set F_RAX, 112
    .set F_VEC, 120
    .set F_ERR, 128
    .set F_RIP, 136
    .set F_CS, 144
    .set F_RFLAGS, 152
    .set F_RSP, 160
    .set F_SS, 168
    .type silica_plat_fault, @function
silica_plat_fault:
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    mov rbx, rsp                                      // the fault frame
    mov rax, QWORD PTR [rbx + F_RIP]
    lea rcx, [rip + __plat_text_start]
    cmp rax, rcx
    jb 20f
    lea rcx, [rip + __plat_text_end]
    cmp rax, rcx
    jb .Lfatal                                        // a fault in the pack itself
20:
    // the signal, its code and address
    mov rax, QWORD PTR [rbx + F_VEC]
    xor r12d, r12d                                    // signal
    xor r13d, r13d                                    // si_code
    mov r14, QWORD PTR [rbx + F_RIP]                  // si_addr
    cmp eax, 14
    jne 21f
    mov r12d, 11
    mov r13d, 1                                       // SEGV_MAPERR
    test QWORD PTR [rbx + F_ERR], 1
    jz 211f
    mov r13d, 2                                       // SEGV_ACCERR
211:
    mov r14, cr2
    jmp 29f
21:
    cmp eax, 13
    jne 22f
    mov r12d, 11
    mov r13d, 0x80                                    // SI_KERNEL
    xor r14d, r14d
    jmp 29f
22:
    cmp eax, 0
    jne 23f
    mov r12d, 8
    mov r13d, 1                                       // FPE_INTDIV
    jmp 29f
23:
    cmp eax, 6
    jne 24f
    mov r12d, 4
    mov r13d, 2                                       // ILL_ILLOPN
    jmp 29f
24:
    cmp eax, 17
    jne 25f
    mov r12d, 7
    mov r13d, 1                                       // BUS_ADRALN
    mov r14, cr2
    jmp 29f
25:
    cmp eax, 16
    je 26f
    cmp eax, 19
    jne .Lfatal
26:
    mov r12d, 8                                       // SIGFPE
29:
    lea rcx, [rip + silica_plat_sig_handlers]
    mov r15, QWORD PTR [rcx + r12 * 8]               // the handler
    cmp r15, 1
    jbe .Lfatal                                       // SIG_DFL (0) or SIG_IGN (1)
    // the stack the frame goes on: the thread's alternate stack, or below the red zone
    mov rdi, QWORD PTR [rbx + F_RSP]
    sub rdi, 128
    lea rcx, [rip + silica_plat_sig_flags]
    test DWORD PTR [rcx + r12 * 4], SA_ONSTACK
    jz 30f
    mov rcx, QWORD PTR gs:[P_TCB]
    test rcx, rcx
    jz 30f
    mov rax, QWORD PTR [rcx + T_ALT_SIZE]
    test rax, rax
    jz 30f
    test QWORD PTR [rcx + T_ALT_FLAGS], SS_DISABLE
    jnz 30f
    mov rdx, QWORD PTR [rcx + T_ALT_SP]
    mov rsi, QWORD PTR [rbx + F_RSP]
    cmp rsi, rdx
    jb 291f
    lea r8, [rdx + rax]
    cmp rsi, r8
    jb 30f                                            // already on it: stay
291:
    lea rdi, [rdx + rax]
30:
    and rdi, -64
    sub rdi, 512                                      // the FPU state (64-aligned)
    mov r8, rdi                                       // F
    fxsave [r8]
    sub rdi, 128
    mov r9, rdi                                       // siginfo
    sub rdi, 968
    and rdi, -16
    mov r10, rdi                                      // ucontext
    lea r11, [r10 - 8]                                // the handler's rsp: the return address
    // zero siginfo and ucontext
    push rdi
    mov rdi, r10
    mov rcx, r8
    sub rcx, r10
    xor eax, eax
    cld
    rep stosb
    pop rdi
    // siginfo
    mov DWORD PTR [r9 + 0], r12d
    mov DWORD PTR [r9 + 8], r13d
    mov QWORD PTR [r9 + 16], r14
    // ucontext: uc_stack, gregs, FPU pointer
    mov rcx, QWORD PTR gs:[P_TCB]
    test rcx, rcx
    jz 31f
    mov rax, QWORD PTR [rcx + T_ALT_SP]
    mov QWORD PTR [r10 + 16], rax
    mov rax, QWORD PTR [rcx + T_ALT_FLAGS]
    mov DWORD PTR [r10 + 24], eax
    mov rax, QWORD PTR [rcx + T_ALT_SIZE]
    mov QWORD PTR [r10 + 32], rax
31:
    mov rax, QWORD PTR [rbx + F_R8]
    mov QWORD PTR [r10 + 40], rax
    mov rax, QWORD PTR [rbx + F_R9]
    mov QWORD PTR [r10 + 48], rax
    mov rax, QWORD PTR [rbx + F_R10]
    mov QWORD PTR [r10 + 56], rax
    mov rax, QWORD PTR [rbx + F_R11]
    mov QWORD PTR [r10 + 64], rax
    mov rax, QWORD PTR [rbx + F_R12]
    mov QWORD PTR [r10 + 72], rax
    mov rax, QWORD PTR [rbx + F_R13]
    mov QWORD PTR [r10 + 80], rax
    mov rax, QWORD PTR [rbx + F_R14]
    mov QWORD PTR [r10 + 88], rax
    mov rax, QWORD PTR [rbx + F_R15]
    mov QWORD PTR [r10 + 96], rax
    mov rax, QWORD PTR [rbx + F_RDI]
    mov QWORD PTR [r10 + 104], rax
    mov rax, QWORD PTR [rbx + F_RSI]
    mov QWORD PTR [r10 + 112], rax
    mov rax, QWORD PTR [rbx + F_RBP]
    mov QWORD PTR [r10 + 120], rax
    mov rax, QWORD PTR [rbx + F_RBX]
    mov QWORD PTR [r10 + 128], rax
    mov rax, QWORD PTR [rbx + F_RDX]
    mov QWORD PTR [r10 + 136], rax
    mov rax, QWORD PTR [rbx + F_RAX]
    mov QWORD PTR [r10 + 144], rax
    mov rax, QWORD PTR [rbx + F_RCX]
    mov QWORD PTR [r10 + 152], rax
    mov rax, QWORD PTR [rbx + F_RSP]
    mov QWORD PTR [r10 + 160], rax
    mov rax, QWORD PTR [rbx + F_RIP]
    mov QWORD PTR [r10 + 168], rax
    mov rax, QWORD PTR [rbx + F_RFLAGS]
    mov QWORD PTR [r10 + 176], rax
    mov rax, QWORD PTR [rbx + F_CS]
    mov QWORD PTR [r10 + 184], rax
    mov rax, QWORD PTR [rbx + F_ERR]
    mov QWORD PTR [r10 + 192], rax
    mov rax, QWORD PTR [rbx + F_VEC]
    mov QWORD PTR [r10 + 200], rax
    mov rax, cr2
    mov QWORD PTR [r10 + 216], rax
    mov QWORD PTR [r10 + 224], r8
    // the return address: silica_plat_sigreturn
    lea rax, [rip + silica_plat_sigreturn]
    mov QWORD PTR [r11], rax
    // into the handler: (sig, &siginfo, &ucontext) on the frame, RFLAGS as before less TF, DF and AC
    mov QWORD PTR [rbx + F_RIP], r15
    mov QWORD PTR [rbx + F_RSP], r11
    and QWORD PTR [rbx + F_RFLAGS], ~0x40500
    mov QWORD PTR [rbx + F_RDI], r12
    mov QWORD PTR [rbx + F_RSI], r9
    mov QWORD PTR [rbx + F_RDX], r10
    mov QWORD PTR [rbx + F_RAX], 0
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
    add rsp, 16                                       // the vector and error code
    iretq

// The pack's fault report: vector, error code, rip, cr2, core and thread; the program ends with status 70.
.Lfatal:
    and rsp, -16
    lea rdi, [rip + .Lfault_line]
    call silica_plat_puts
    mov rdi, QWORD PTR [rbx + F_VEC]
    call silica_plat_put_decimal
    lea rdi, [rip + .Lfault_error]
    call silica_plat_puts
    mov rdi, QWORD PTR [rbx + F_ERR]
    call silica_plat_put_hex
    lea rdi, [rip + .Lfault_rip]
    call silica_plat_puts
    mov rdi, QWORD PTR [rbx + F_RIP]
    call silica_plat_put_hex
    lea rdi, [rip + .Lfault_cr2]
    call silica_plat_puts
    mov rdi, cr2
    call silica_plat_put_hex
    lea rdi, [rip + .Lfault_core]
    call silica_plat_puts
    mov rdi, QWORD PTR gs:[P_INDEX]
    call silica_plat_put_decimal
    lea rdi, [rip + .Lfault_thread]
    call silica_plat_puts
    mov rdi, QWORD PTR gs:[P_CURRENT]
    call silica_plat_put_decimal
    mov edi, 10
    call silica_plat_putc
    mov edi, 70
    jmp silica_plat_exit
    .size silica_plat_fault, . - silica_plat_fault

// silica_plat_sigreturn: where a signal handler returns, rsp = the ucontext. Resumes the context it holds
// (the handler may have changed it): the FPU state, then every register and the interrupt frame, as iretq
// wants it, built on the core's resume stack.
    .globl silica_plat_sigreturn
    .type silica_plat_sigreturn, @function
silica_plat_sigreturn:
    cli
    mov rax, rsp
    mov rcx, QWORD PTR [rax + 224]
    fxrstor [rcx]
    mov rsp, QWORD PTR gs:[0]
    add rsp, 128
    push 0x10                                         // ss
    push QWORD PTR [rax + 160]                        // rsp
    push QWORD PTR [rax + 176]                        // rflags
    push 0x08                                         // cs
    push QWORD PTR [rax + 168]                        // rip
    mov r8, QWORD PTR [rax + 40]
    mov r9, QWORD PTR [rax + 48]
    mov r10, QWORD PTR [rax + 56]
    mov r11, QWORD PTR [rax + 64]
    mov r12, QWORD PTR [rax + 72]
    mov r13, QWORD PTR [rax + 80]
    mov r14, QWORD PTR [rax + 88]
    mov r15, QWORD PTR [rax + 96]
    mov rdi, QWORD PTR [rax + 104]
    mov rsi, QWORD PTR [rax + 112]
    mov rbp, QWORD PTR [rax + 120]
    mov rbx, QWORD PTR [rax + 128]
    mov rdx, QWORD PTR [rax + 136]
    mov rcx, QWORD PTR [rax + 152]
    mov rax, QWORD PTR [rax + 144]
    iretq
    .size silica_plat_sigreturn, . - silica_plat_sigreturn

// ---- SYSCALL ------------------------------------------------------------------------------------------
//
// In: rax = number, rdi, rsi, rdx, r10, r8, r9 = arguments, rcx = return address, r11 = the caller's RFLAGS;
// interrupts off (FMASK). Out: rax = result (a negative errno on failure); every other register is kept, rcx
// and r11 aside, as on Linux.
    .globl silica_plat_syscall_entry
    .type silica_plat_syscall_entry, @function
silica_plat_syscall_entry:
    mov QWORD PTR gs:[P_SCRATCH], rsp
    mov rsp, QWORD PTR gs:[P_TCB]
    mov rsp, QWORD PTR [rsp + 112]                           // this thread's kernel stack (T_KSTACK_TOP)
    push QWORD PTR gs:[P_SCRATCH]                            // the caller's rsp
    push rcx
    push r11
    push rdi
    push rsi
    push rdx
    push r8
    push r9
    push r10
    push rbx                          // 10 pushes from a 16-aligned top
    sub rsp, 8
    call silica_plat_lock
    cmp eax, 1
    je .Lsys_write
    cmp eax, 20
    je .Lsys_writev
    cmp eax, 202
    je .Lsys_futex
    cmp eax, 318
    je .Lsys_getrandom
    cmp eax, 231
    je .Lsys_exit
    cmp eax, 60
    je .Lsys_exit
    mov rbx, rax
    lea rdi, [rip + .Lsys_unknown]
    call silica_plat_puts
    mov rdi, rbx
    call silica_plat_put_decimal
    mov edi, 10
    call silica_plat_putc
    mov rax, -ENOSYS
    jmp .Lsys_return

// exit_group(status) and exit(status): the program ends (one process: both end it).
.Lsys_exit:
    jmp silica_plat_exit

.Lsys_write:
    call write_unlocked
    jmp .Lsys_return

// writev(fd, iov, iovcnt): each struct iovec { void *base; size_t len; } through write (rt_uefi_fd.S).
.Lsys_writev:
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    xor r15d, r15d
    xor ebx, ebx
11:
    cmp ebx, r14d
    jae 12f
    mov rax, rbx
    shl rax, 4
    mov edi, r12d
    mov rsi, QWORD PTR [r13 + rax]
    mov rdx, QWORD PTR [r13 + rax + 8]
    call write_unlocked
    test rax, rax
    js 13f
    add r15, rax
    inc ebx
    jmp 11b
12:
    mov rax, r15
    jmp 14f
13:
    mov rax, -9
14:
    pop r15
    pop r14
    pop r13
    pop r12
    jmp .Lsys_return

// futex(uaddr, op, val, timeout): to the thread layer, which may switch threads and cores; the caller's SSE
// state is kept in its thread control block meanwhile (T_FXSAVE).
.Lsys_futex:
    mov rbx, QWORD PTR gs:[P_TCB]
    fxsave [rbx + 512]
    call silica_plat_futex
    mov rbx, QWORD PTR gs:[P_TCB]
    fxrstor [rbx + 512]
    jmp .Lsys_return

// getrandom(buf, count, flags): bytes from RDRAND (the target sheet's machine has it), retried on failure.
.Lsys_getrandom:
    mov rbx, rsi
    lea r8, [rsi + rdx]
15:
    cmp rbx, r8
    jae 17f
16:
    rdrand rax
    jnc 16b
    mov BYTE PTR [rbx], al
    inc rbx
    jmp 15b
17:
    mov rax, QWORD PTR [rsp + 40]     // the saved rdx: the count
    jmp .Lsys_return

.Lsys_return:
    call silica_plat_unlock
    add rsp, 8
    pop rbx
    pop r10
    pop r9
    pop r8
    pop rdx
    pop rsi
    pop rdi
    pop r11                           // the caller's RFLAGS
    pop rcx                           // the return address
    push r11
    popfq                             // still on the kernel stack; the timer never preempts pack code
    pop r11                           // the caller's rsp
    mov rsp, r11
    jmp rcx
    .size silica_plat_syscall_entry, . - silica_plat_syscall_entry

    .section .rodata
.Lsys_unknown:
    .asciz "SILICA pc_uefi: system call not provided: "
.Lfault_line:
    .asciz "\nSILICA pc_uefi: processor fault, vector "
.Lfault_error:
    .asciz ", error "
.Lfault_rip:
    .asciz ", rip "
.Lfault_cr2:
    .asciz ", cr2 "
.Lfault_core:
    .asciz ", core "
.Lfault_thread:
    .asciz ", thread "

    .data
    .p2align 3
silica_plat_fault_stubs:
    .irp v, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    .quad silica_plat_fault_\v
    .endr
silica_plat_dev_stubs:
    .quad silica_plat_isr_dev_0
    .quad silica_plat_isr_dev_1
    .quad silica_plat_isr_dev_2
    .quad silica_plat_isr_dev_3
    .quad silica_plat_isr_dev_4
    .quad silica_plat_isr_dev_5
    .quad silica_plat_isr_dev_6
    .quad silica_plat_isr_dev_7
    .quad silica_plat_isr_dev_8
    .quad silica_plat_isr_dev_9
    .quad silica_plat_isr_dev_10
    .quad silica_plat_isr_dev_11
    .quad silica_plat_isr_dev_12
    .quad silica_plat_isr_dev_13
    .quad silica_plat_isr_dev_14
    .quad silica_plat_isr_dev_15
    .quad silica_plat_isr_dev_16
    .quad silica_plat_isr_dev_17
    .quad silica_plat_isr_dev_18
    .quad silica_plat_isr_dev_19
    .quad silica_plat_isr_dev_20
    .quad silica_plat_isr_dev_21
    .quad silica_plat_isr_dev_22
    .quad silica_plat_isr_dev_23
    .quad silica_plat_isr_dev_24
    .quad silica_plat_isr_dev_25
    .quad silica_plat_isr_dev_26
    .quad silica_plat_isr_dev_27
    .quad silica_plat_isr_dev_28
    .quad silica_plat_isr_dev_29
    .quad silica_plat_isr_dev_30
    .quad silica_plat_isr_dev_31
    .quad silica_plat_isr_dev_32
    .quad silica_plat_isr_dev_33
    .quad silica_plat_isr_dev_34
    .quad silica_plat_isr_dev_35
    .quad silica_plat_isr_dev_36
    .quad silica_plat_isr_dev_37
    .quad silica_plat_isr_dev_38
    .quad silica_plat_isr_dev_39
    .quad silica_plat_isr_dev_40
    .quad silica_plat_isr_dev_41
    .quad silica_plat_isr_dev_42
    .quad silica_plat_isr_dev_43
    .quad silica_plat_isr_dev_44
    .quad silica_plat_isr_dev_45
    .quad silica_plat_isr_dev_46
    .quad silica_plat_isr_dev_47
    .quad silica_plat_isr_dev_48
    .quad silica_plat_isr_dev_49
    .quad silica_plat_isr_dev_50
    .quad silica_plat_isr_dev_51
    .quad silica_plat_isr_dev_52
    .quad silica_plat_isr_dev_53
    .quad silica_plat_isr_dev_54
    .quad silica_plat_isr_dev_55
    .quad silica_plat_isr_dev_56
    .quad silica_plat_isr_dev_57
    .quad silica_plat_isr_dev_58
    .quad silica_plat_isr_dev_59
    .quad silica_plat_isr_dev_60
    .quad silica_plat_isr_dev_61
    .quad silica_plat_isr_dev_62
    .globl silica_plat_apic
silica_plat_apic:
    .quad 0
    .globl silica_plat_ticks
silica_plat_ticks:
    .quad 0
silica_plat_timer_count:
    .quad 0
    .globl silica_plat_idle_cores
silica_plat_idle_cores:
    .quad 0
silica_plat_idtr:
    .word 256 * 16 - 1
    .quad 0

    .bss
    .p2align 12
silica_plat_idt:
    .zero 256 * 16
    .p2align 6
    .globl silica_plat_percpu
silica_plat_percpu:
    .zero MAX_CPUS * PERCPU_BYTES
    .p2align 4
silica_plat_ist1:
    .zero (MAX_CPUS + 1) * IST_BYTES
    .p2align 4
silica_plat_ist2:
    .zero (MAX_CPUS + 1) * IST_BYTES
    .p2align 4
silica_plat_sched_stacks:
    .zero (MAX_CPUS + 1) * SCHED_BYTES

    .section .note.GNU-stack, "", @progbits
