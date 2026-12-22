// rt_uefi_platform.S: the OS services the x86_64 runtime expects, provided by the pc_uefi pack.
//
// The runtime of the x86_64 layer (copied from linux_x86_64, decision D-Q6) calls glibc functions and
// makes Linux system calls. Rather than change that runtime, the pack supplies those services itself,
// one slot at a time (target sheet; design Appendix A). This file holds the console, the exit path and,
// for every service not yet written, a stub that names itself on the console and ends the program with
// abort status 71. A program that reaches a stub says which service the next slot must supply.
//
// Console: COM1, a 16550 UART at I/O port 0x3F8 (target sheet, "Console"; port I/O stays inside the pack,
// decision D-Q7). Exit in the emulator: QEMU's isa-debug-exit device at I/O port 0xF4; writing n makes QEMU
// exit with status (n << 1) | 1.

    .intel_syntax noprefix

    .set COM1_DATA, 0x3F8
    .set COM1_LSR, 0x3FD
    .set COM2_DATA, 0x2F8
    .set COM2_LSR, 0x2FD
    .set LSR_THR_EMPTY, 0x20
    .set EXIT_LOCK_WAIT_NS, 200000000
    .set DEBUG_EXIT_PORT, 0xF4

    .section .text.silica_plat, "ax", @progbits

// silica_plat_putc(dil): one byte to COM1, waiting until the transmitter can take it.
    .globl silica_plat_putc
    .type silica_plat_putc, @function
silica_plat_putc:
    mov r11d, edi
    mov edx, COM1_LSR
1:
    in al, dx
    test al, LSR_THR_EMPTY
    jz 1b
    mov edx, COM1_DATA
    mov eax, r11d
    out dx, al
    ret
    .size silica_plat_putc, . - silica_plat_putc

// silica_plat_err_putc(dil): one byte to COM2, the program's standard error (fd 2): kept apart from standard
// output as on a hosted system, so a harness can compare standard output alone. QEMU writes COM2 to a file
// (run_in_qemu.sh). On a machine without COM2 the bytes are lost after a short wait.
    .globl silica_plat_err_putc
    .type silica_plat_err_putc, @function
silica_plat_err_putc:
    mov r11d, edi
    mov edx, COM2_LSR
    mov ecx, 100000
16:
    in al, dx
    test al, LSR_THR_EMPTY
    jnz 17f
    dec ecx
    jnz 16b
    ret
17:
    mov edx, COM2_DATA
    mov eax, r11d
    out dx, al
    ret
    .size silica_plat_err_putc, . - silica_plat_err_putc

// silica_plat_puts(rdi): a NUL-terminated string to COM1.
    .globl silica_plat_puts
    .type silica_plat_puts, @function
silica_plat_puts:
    push rbx
    mov rbx, rdi
2:
    movzx edi, BYTE PTR [rbx]
    test edi, edi
    jz 3f
    call silica_plat_putc
    inc rbx
    jmp 2b
3:
    pop rbx
    ret
    .size silica_plat_puts, . - silica_plat_puts

// silica_plat_put_decimal(rdi): an unsigned 64-bit number in decimal to COM1.
    .globl silica_plat_put_decimal
    .type silica_plat_put_decimal, @function
silica_plat_put_decimal:
    push rbx
    sub rsp, 32
    mov rax, rdi
    lea rbx, [rsp + 31]
    mov BYTE PTR [rbx], 0
    mov ecx, 10
4:
    xor edx, edx
    div rcx
    add dl, 48
    dec rbx
    mov BYTE PTR [rbx], dl
    test rax, rax
    jnz 4b
    mov rdi, rbx
    call silica_plat_puts
    add rsp, 32
    pop rbx
    ret
    .size silica_plat_put_decimal, . - silica_plat_put_decimal

// silica_plat_put_hex(rdi): an unsigned 64-bit number in hexadecimal, 0x-prefixed, to COM1.
    .globl silica_plat_put_hex
    .type silica_plat_put_hex, @function
silica_plat_put_hex:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov edi, '0'
    call silica_plat_putc
    mov edi, 'x'
    call silica_plat_putc
    mov r12d, 60
6:
    mov rax, rbx
    mov ecx, r12d
    shr rax, cl
    and eax, 15
    lea rcx, [rip + .Lhex_digits]
    movzx edi, BYTE PTR [rcx + rax]
    call silica_plat_putc
    sub r12d, 4
    jns 6b
    add rsp, 8
    pop r12
    pop rbx
    ret
    .size silica_plat_put_hex, . - silica_plat_put_hex

// silica_plat_exit(edi): ends the program with status edi. Writes the raw targets' exit marker
// (\x02SILICA:EXIT:<n>\x03) to the console, then asks QEMU to exit; on a machine without the debug-exit
// device the write is ignored and the core halts.
//
// It takes the pack's lock first, as Linux ends a process only between system calls: a write in progress on
// another core (a FailureReporter's report, say) finishes before the program ends. The runtime ends through
// the C library's exit and _exit, which reach here without the SYSCALL dispatcher's lock. A core that holds
// the lock and never lets it go (one that faulted inside the pack) cannot keep the program from ending: after
// EXIT_LOCK_WAIT_NS the exit goes on without it.
    .globl silica_plat_exit
    .type silica_plat_exit, @function
silica_plat_exit:
    and rsp, -16
    mov ebx, edi
    mov r12, QWORD PTR gs:[8]
    inc r12                                           // the lock's owner word for this core
    cmp QWORD PTR [rip + silica_plat_lock_owner], r12
    je 3f
    call silica_plat_now_ns
    lea r13, [rax + EXIT_LOCK_WAIT_NS]
1:
    xor eax, eax
    lock cmpxchg QWORD PTR [rip + silica_plat_lock_owner], r12
    je 2f
    pause
    call silica_plat_now_ns
    cmp rax, r13
    jb 1b
    jmp 3f
2:
    mov QWORD PTR [rip + silica_plat_lock_depth], 1
3:
    lea rdi, [rip + .Lexit_marker]
    call silica_plat_puts
    mov edi, ebx
    call silica_plat_put_decimal
    mov edi, 3
    call silica_plat_putc
    mov edx, DEBUG_EXIT_PORT
    mov eax, ebx
    out dx, eax
5:
    cli
    hlt
    jmp 5b
    .size silica_plat_exit, . - silica_plat_exit

// silica_plat_missing(rdi): a service the pack does not provide yet was called; rdi names it.
    .globl silica_plat_missing
    .type silica_plat_missing, @function
silica_plat_missing:
    and rsp, -16
    push rdi
    sub rsp, 8
    lea rdi, [rip + .Lmissing_line]
    call silica_plat_puts
    add rsp, 8
    pop rdi
    call silica_plat_puts
    mov edi, 10
    call silica_plat_putc
    mov edi, 71
    jmp silica_plat_exit
    .size silica_plat_missing, . - silica_plat_missing

// One stub per service the runtime needs and the pack does not provide yet.
    .macro MISSING name
    .globl \name
    .type \name, @function
\name:
    lea rdi, [rip + .Lname_\name]
    jmp silica_plat_missing
    .size \name, . - \name
    .section .rodata
.Lname_\name:
    .asciz "\name"
    .section .text.silica_plat, "ax", @progbits
    .endm

    // C library (the rest is in rt_uefi_libc.S)
    // files and descriptors (the rest are in rt_uefi_fd.S)
    // memory
    // clock
    // threads: rt_uefi_thread.S
    // signals (faults through the IDT, slot 9)

    .section .rodata
.Lhex_digits:
    .ascii "0123456789abcdef"
.Lexit_marker:
    .asciz "\002SILICA:EXIT:"
.Lmissing_line:
    .asciz "\nSILICA pc_uefi: not provided yet: "

    .section .note.GNU-stack, "", @progbits
