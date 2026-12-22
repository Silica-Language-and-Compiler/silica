// rt_uefi_fd.S: the file descriptors the x86_64 runtime uses, provided by the pc_uefi pack.
//
// The runtime needs three kinds (runtime: silica_rt_exit_request_init, silica_rt_cast_exit and
// wait_for_exit, §15.1.2.5): standard input (the `exit` line), standard output and error, and one private
// pipe from cast_exit to wait_for_exit. Here:
//
//   fd 0       console input: COM1's receiver (16550 LSR bit 0, data ready; RBR at 0x3F8)
//   fd 1       standard output: COM1 (silica_plat_putc)
//   fd 2       standard error: COM2 (silica_plat_err_putc), apart from standard output as on Linux
//   fd 3 ...   pipe ends: in-memory ring buffers of PIPE_BYTES each
//
// Nothing blocks without a reason to wake: read on an empty pipe or with no console input answers -1
// (EAGAIN), and poll and select wait only as long as they are told to. While they wait the thread sleeps
// (silica_plat_sleep, rt_uefi_thread.S): until a pipe is written (silica_plat_fd_event), its timeout, or
// CONSOLE_CHECK_NS, after which it looks again, since console input raises no interrupt here. Every function here is wrapped by rt_uefi_lock.S (the pack's lock).
//
// struct pollfd is { int fd; short events; short revents; }, 8 bytes; POLLIN 1, POLLOUT 4 (to check
// against glibc's sys/poll.h).

    .intel_syntax noprefix

    .set MAX_FDS, 32
    .set MAX_PIPES, 8
    .set PIPE_BYTES, 4096
    .set KIND_FREE, 0
    .set KIND_CONSOLE_IN, 1
    .set KIND_CONSOLE_OUT, 2
    .set KIND_PIPE_READ, 3
    .set KIND_PIPE_WRITE, 4
    .set KIND_CONSOLE_ERR, 5
    .set CONSOLE_CHECK_NS, 10000000
    .set POLLIN, 1
    .set POLLOUT, 4
    .set COM1_DATA, 0x3F8
    .set COM1_LSR, 0x3FD

    .section .text.silica_plat, "ax", @progbits

// silica_plat_fd(edi = fd) -> rax: the fd's entry (kind @0, pipe index @8), or 0 for a bad descriptor.
// Descriptors 0 to 2 are fixed; the rest are in the table.
    .type silica_plat_fd, @function
silica_plat_fd:
    xor eax, eax
    cmp edi, MAX_FDS
    jae 1f
    mov eax, edi
    shl rax, 4
    lea rcx, [rip + silica_plat_fds]
    add rax, rcx
    cmp QWORD PTR [rax], KIND_FREE
    jne 1f
    xor eax, eax
1:
    ret
    .size silica_plat_fd, . - silica_plat_fd

// silica_plat_pipe(rax = entry) -> rax: the pipe's record: head @0 (bytes ever written), tail @8 (bytes
// ever read), buffer @16.
    .type silica_plat_pipe, @function
silica_plat_pipe:
    mov rax, QWORD PTR [rax + 8]
    imul rax, rax, PIPE_BYTES + 16
    lea rcx, [rip + silica_plat_pipes]
    add rax, rcx
    ret
    .size silica_plat_pipe, . - silica_plat_pipe

// pipe2(fds[2], flags): flags (O_CLOEXEC, O_NONBLOCK) change nothing here.
    .globl pipe2_unlocked
    .type pipe2_unlocked, @function
pipe2_unlocked:
    mov r8, QWORD PTR [rip + silica_plat_pipe_count]
    cmp r8, MAX_PIPES
    jae 5f
    lea r9, [rip + silica_plat_fds]
    mov r10d, 3                       // the read end's fd
2:
    cmp r10d, MAX_FDS
    jae 5f
    mov rax, r10
    shl rax, 4
    cmp QWORD PTR [r9 + rax], KIND_FREE
    je 3f
    inc r10d
    jmp 2b
3:
    lea r11d, [r10d + 1]              // the write end's fd
4:
    cmp r11d, MAX_FDS
    jae 5f
    mov rcx, r11
    shl rcx, 4
    cmp QWORD PTR [r9 + rcx], KIND_FREE
    je 6f
    inc r11d
    jmp 4b
5:
    mov eax, -1
    ret
6:
    mov QWORD PTR [r9 + rax], KIND_PIPE_READ
    mov QWORD PTR [r9 + rax + 8], r8
    mov QWORD PTR [r9 + rcx], KIND_PIPE_WRITE
    mov QWORD PTR [r9 + rcx + 8], r8
    inc QWORD PTR [rip + silica_plat_pipe_count]
    mov DWORD PTR [rdi], r10d
    mov DWORD PTR [rdi + 4], r11d
    xor eax, eax
    ret
    .size pipe2_unlocked, . - pipe2_unlocked

    .globl close_unlocked
    .type close_unlocked, @function
close_unlocked:
    cmp edi, 3
    jb 7f
    call silica_plat_fd
    test rax, rax
    jz 8f
    mov QWORD PTR [rax], KIND_FREE
7:
    xor eax, eax
    ret
8:
    mov eax, -1
    ret
    .size close_unlocked, . - close_unlocked

    .globl open
    .type open, @function
open:
    mov eax, -1
    ret
    .size open, . - open

// write(fd, buf, count) -> bytes written, or -1.
    .globl write_unlocked
    .type write_unlocked, @function
write_unlocked:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call silica_plat_fd
    test rax, rax
    jz 14f
    mov rcx, QWORD PTR [rax]
    cmp rcx, KIND_CONSOLE_OUT
    je 10f
    cmp rcx, KIND_CONSOLE_ERR
    je 33f
    cmp rcx, KIND_PIPE_WRITE
    jne 14f
    call silica_plat_pipe
    // a pipe: as many bytes as there is room for
    mov rcx, QWORD PTR [rax]
    sub rcx, QWORD PTR [rax + 8]      // bytes in the pipe
    mov rdx, PIPE_BYTES
    sub rdx, rcx                      // room
    cmp r13, rdx
    cmova r13, rdx
    xor ebx, ebx
9:
    cmp rbx, r13
    jae 12f
    mov rcx, QWORD PTR [rax]
    and rcx, PIPE_BYTES - 1
    movzx edx, BYTE PTR [r12 + rbx]
    mov BYTE PTR [rax + 16 + rcx], dl
    inc QWORD PTR [rax]
    inc rbx
    jmp 9b
10:
    xor ebx, ebx
11:
    cmp rbx, r13
    jae 13f
    movzx edi, BYTE PTR [r12 + rbx]
    call silica_plat_putc
    inc rbx
    jmp 11b
    jmp 13f
33:
    xor ebx, ebx
34:
    cmp rbx, r13
    jae 13f
    movzx edi, BYTE PTR [r12 + rbx]
    call silica_plat_err_putc
    inc rbx
    jmp 34b
12:
    lea rdi, [rip + silica_plat_fd_event]   // a reader may be sleeping in poll or select
    call silica_plat_wake_word
13:
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret
14:
    mov rax, -1
    pop r13
    pop r12
    pop rbx
    ret
    .size write_unlocked, . - write_unlocked

// read(fd, buf, count) -> bytes read (at least 1), or -1 when nothing is there (EAGAIN) or fd is bad.
    .globl read_unlocked
    .type read_unlocked, @function
read_unlocked:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call silica_plat_fd
    test rax, rax
    jz 20f
    xor ebx, ebx
    mov rcx, QWORD PTR [rax]
    cmp rcx, KIND_CONSOLE_IN
    je 17f
    cmp rcx, KIND_PIPE_READ
    jne 20f
    call silica_plat_pipe
15:
    cmp rbx, r13
    jae 19f
    mov rcx, QWORD PTR [rax + 8]
    cmp rcx, QWORD PTR [rax]
    je 19f
    and rcx, PIPE_BYTES - 1
    movzx edx, BYTE PTR [rax + 16 + rcx]
    mov BYTE PTR [r12 + rbx], dl
    inc QWORD PTR [rax + 8]
    inc rbx
    jmp 15b
17:
    cmp rbx, r13
    jae 19f
    mov edx, COM1_LSR
    in al, dx
    test al, 1
    jz 19f
    mov edx, COM1_DATA
    in al, dx
    mov BYTE PTR [r12 + rbx], al
    inc rbx
    jmp 17b
19:
    mov rax, rbx
    test rbx, rbx
    jnz 21f
20:
    mov rax, -1
21:
    pop r13
    pop r12
    pop rbx
    ret
    .size read_unlocked, . - read_unlocked

// silica_plat_fd_ready(edi = fd, esi = events) -> eax: the events that are ready now.
    .type silica_plat_fd_ready, @function
silica_plat_fd_ready:
    push rbx
    mov ebx, esi
    call silica_plat_fd
    test rax, rax
    jz 26f
    mov rcx, QWORD PTR [rax]
    cmp rcx, KIND_CONSOLE_IN
    je 22f
    cmp rcx, KIND_PIPE_READ
    je 23f
    // the write ends and console output can always take bytes
    mov eax, ebx
    and eax, POLLOUT
    pop rbx
    ret
22:
    mov edx, COM1_LSR
    in al, dx
    and eax, 1
    jmp 24f
23:
    call silica_plat_pipe
    mov rcx, QWORD PTR [rax]
    cmp rcx, QWORD PTR [rax + 8]
    setne al
    movzx eax, al
24:
    test eax, eax
    jz 26f
    mov eax, ebx
    and eax, POLLIN
    pop rbx
    ret
26:
    xor eax, eax
    pop rbx
    ret
    .size silica_plat_fd_ready, . - silica_plat_fd_ready

// poll(fds, nfds, timeout_ms): sets each revents; answers how many are ready. Waits up to timeout_ms
// (forever when negative) for one to be ready, checking all of them in turn.
    .globl poll_unlocked
    .type poll_unlocked, @function
poll_unlocked:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    movsxd r14, edx
    call silica_plat_now_ns
    mov r15, rax                      // when the wait began
27:
    xor ebx, ebx                      // how many are ready
    xor ecx, ecx
28:
    cmp ecx, r13d
    jae 29f
    push rcx
    mov edi, DWORD PTR [r12 + rcx * 8]
    movsx esi, WORD PTR [r12 + rcx * 8 + 4]
    call silica_plat_fd_ready
    pop rcx
    mov WORD PTR [r12 + rcx * 8 + 6], ax
    test eax, eax
    jz 30f
    inc ebx
30:
    inc ecx
    jmp 28b
29:
    test ebx, ebx
    jnz 31f
    test r14, r14
    jz 31f
    js 32f
    call silica_plat_now_ns
    sub rax, r15
    mov rcx, r14
    imul rcx, rcx, 1000000
    cmp rax, rcx
    jae 31f
32:
    // sleep until a pipe is written, the timeout (r14 ms after r15) or CONSOLE_CHECK_NS
    call silica_plat_now_ns
    lea rdi, [rax + CONSOLE_CHECK_NS]
    test r14, r14
    js 33f
    mov rcx, r14
    imul rcx, rcx, 1000000
    add rcx, r15
    cmp rcx, rdi
    jae 33f
    mov rdi, rcx
33:
    lea rsi, [rip + silica_plat_fd_event]
    call silica_plat_sleep
    jmp 27b
31:
    mov eax, ebx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
    .size poll_unlocked, . - poll_unlocked

// select(nfds, readfds, writefds, exceptfds, timeout): fd_set is 1024 bits in 64-bit words, struct timeval
// is { tv_sec, tv_usec } (to check against glibc's sys/select.h); a null timeout waits forever. The sets
// are rewritten to the ready descriptors; exceptfds is cleared (nothing here has exceptional conditions).
// Answers how many bits are set, waiting as poll does.
    .globl select_unlocked
    .type select_unlocked, @function
select_unlocked:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 296                      // [0, 128): read result, [128, 256): write result, 256: deadline
    mov r12d, edi                     // nfds
    mov r13, rsi                      // readfds
    mov r14, rdx                      // writefds
    test rcx, rcx
    jz 40f
    push r8
    mov rdi, rcx
    xor esi, esi
    mov edx, 128
    call memset
    pop r8
40:
    xor eax, eax
    test r8, r8
    jz 41f
    imul rax, QWORD PTR [r8], 1000000000
    imul rcx, QWORD PTR [r8 + 8], 1000
    add rax, rcx
    mov QWORD PTR [rsp + 256], rax
    call silica_plat_now_ns
    add QWORD PTR [rsp + 256], rax
    mov r15d, 1                       // 1: there is a deadline
    jmp 42f
41:
    xor r15d, r15d
42:
    // one pass: the ready descriptors into the result sets
    lea rdi, [rsp]
    xor esi, esi
    mov edx, 256
    call memset
    xor ebp, ebp                      // bits set
    xor ebx, ebx                      // fd
43:
    cmp ebx, r12d
    jae 47f
    mov eax, ebx
    shr eax, 6
    mov ecx, ebx
    and ecx, 63
    test r13, r13
    jz 44f
    bt QWORD PTR [r13 + rax * 8], rcx
    jnc 44f
    mov edi, ebx
    mov esi, POLLIN
    call silica_plat_fd_ready
    test eax, eax
    jz 44f
    mov eax, ebx
    shr eax, 6
    mov ecx, ebx
    and ecx, 63
    bts QWORD PTR [rsp + rax * 8], rcx
    inc ebp
44:
    mov eax, ebx
    shr eax, 6
    mov ecx, ebx
    and ecx, 63
    test r14, r14
    jz 46f
    bt QWORD PTR [r14 + rax * 8], rcx
    jnc 46f
    mov edi, ebx
    mov esi, POLLOUT
    call silica_plat_fd_ready
    test eax, eax
    jz 46f
    mov eax, ebx
    shr eax, 6
    mov ecx, ebx
    and ecx, 63
    bts QWORD PTR [rsp + 128 + rax * 8], rcx
    inc ebp
46:
    inc ebx
    jmp 43b
47:
    test ebp, ebp
    jnz 49f
    test r15d, r15d
    jz 48f
    call silica_plat_now_ns
    cmp rax, QWORD PTR [rsp + 256]
    jae 49f
    // a zero timeout returns at once
48:
    // sleep until a pipe is written, the deadline or CONSOLE_CHECK_NS
    call silica_plat_now_ns
    lea rdi, [rax + CONSOLE_CHECK_NS]
    test r15d, r15d
    jz 481f
    mov rcx, QWORD PTR [rsp + 256]
    cmp rcx, rdi
    jae 481f
    mov rdi, rcx
481:
    lea rsi, [rip + silica_plat_fd_event]
    call silica_plat_sleep
    jmp 42b
49:
    test r13, r13
    jz 50f
    mov rdi, r13
    lea rsi, [rsp]
    mov edx, 128
    call memcpy
50:
    test r14, r14
    jz 51f
    mov rdi, r14
    lea rsi, [rsp + 128]
    mov edx, 128
    call memcpy
51:
    mov eax, ebp
    add rsp, 296
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
    .size select_unlocked, . - select_unlocked

    .data
    .p2align 4
silica_plat_fds:
    .quad KIND_CONSOLE_IN, 0
    .quad KIND_CONSOLE_OUT, 0
    .quad KIND_CONSOLE_ERR, 0
    .zero (MAX_FDS - 3) * 16
silica_plat_pipe_count:
    .quad 0
// the word poll and select sleep on; its value is never read
silica_plat_fd_event:
    .quad 0

    .bss
    .p2align 4
silica_plat_pipes:
    .zero MAX_PIPES * (PIPE_BYTES + 16)

    .section .note.GNU-stack, "", @progbits
