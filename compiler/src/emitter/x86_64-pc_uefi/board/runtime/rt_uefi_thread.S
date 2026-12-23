// rt_uefi_thread.S: threads for the x86_64 runtime on the pc_uefi pack: preemptive, on every core.
//
// The runtime starts threads with pthread_create (one carrier per core, pinned with pthread_setaffinity_np;
// the timer service; actor threads; 128 KiB stacks), parks them with futex (FUTEX_WAIT_PRIVATE 128, with or
// without a relative timeout; FUTEX_WAKE_PRIVATE 129), and in places spins on a word another thread sets.
// A thread leaves its core in two ways:
//
//   - it gives it up (silica_plat_yield, called with the pack's lock held): in futex, in poll or select with
//     nothing ready and in usleep (silica_plat_sleep: waiting, until a deadline or a wake), when it ends. Its callee-saved registers and RFLAGS go on its own stack and
//     its lock depth into its TCB; it resumes with `ret`, holding the lock at that depth again (rt_uefi_lock.S).
//   - the timer takes it (silica_plat_preempt, from the timer interrupt on the core's IST1): every register,
//     the interrupt frame and the SSE state go into its TCB, nothing onto its stack; it resumes with `iretq`,
//     the lock free. Pack code (section .text.silica_plat) is never preempted.
//
// Scheduling (silica_plat_schedule) runs on the core's own scheduler stack with the lock held and interrupts
// off, so no two cores ever run on one stack. A core takes a thread that is runnable and allowed on it (its
// affinity mask is 0 or has the core's bit); the thread is then RUNNING there until it leaves. An idle core
// halts until its nearest deadline or a wake interrupt (rt_uefi_cpu.S). Each thread has its own stack, its
// own thread-local block (IA32_FS_BASE is switched) and its own kernel stack, on which the SYSCALL
// dispatcher runs (rt_uefi_cpu.S).
//
// A thread control block, TCB_BYTES (1024) each:
//    0 state       0 free, 1 runnable, 2 waiting in futex, 3 ended, 4 running on a core
//    8 rsp         the stack pointer saved by silica_plat_yield
//   16 tp          the thread pointer (FS base); also the thread's pthread_t
//   24 stack, 32 stack size     its stack (0 for the bootstrap thread: efi_main's main stack)
//   40 tls, 48 tls size         its thread-local block (0 for the bootstrap thread)
//   56 futex       the word it waits on
//   64 deadline    when its wait times out, in silica_plat_now_ns nanoseconds (0: never)
//   72 woken       1 when FUTEX_WAKE woke it
//   80 start, 88 arg            its start routine and argument
//   96 kind        how it resumes: 0 `ret` (it yielded), 1 `iretq` (it was preempted)
//  104 kstack      base of its kernel stack; 112 kstack top
//  120 depth       the pack lock depth it holds when it resumes
//  128 .. 240      rax rbx rcx rdx rsi rdi rbp r8 r9 r10 r11 r12 r13 r14 r15 of a preempted thread
//  248 .. 280      rip cs rflags rsp ss of a preempted thread
//  288 affinity    the cores it may run on (bit n: core n; 0: any)
//  296 .. 312      its alternate signal stack: sp, flags, size (sigaltstack, rt_uefi_libc.S)
//  512 .. 1023     its SSE state (fxsave): of a preempted thread, or of one waiting in futex

    .intel_syntax noprefix

    .set MAX_THREADS, 256
    .set TCB_SHIFT, 10
    .set T_STATE, 0
    .set T_RSP, 8
    .set T_TP, 16
    .set T_STACK, 24
    .set T_STACK_SIZE, 32
    .set T_TLS, 40
    .set T_TLS_SIZE, 48
    .set T_FUTEX, 56
    .set T_DEADLINE, 64
    .set T_WOKEN, 72
    .set T_START, 80
    .set T_ARG, 88
    .set T_KIND, 96
    .set T_KSTACK, 104
    .set T_KSTACK_TOP, 112
    .set T_DEPTH, 120
    .set T_REGS, 128
    .set T_FRAME, 248
    .set T_AFFINITY, 288
    .set T_ALT_SP, 296
    .set T_ALT_FLAGS, 304
    .set T_ALT_SIZE, 312
    .set T_FXSAVE, 512
    .set FREE, 0
    .set RUNNABLE, 1
    .set WAITING, 2
    .set ENDED, 3
    .set RUNNING, 4
    .set KIND_YIELDED, 0
    .set KIND_PREEMPTED, 1
    .set DEFAULT_STACK, 0x100000
    .set KSTACK_BYTES, 16384
    .set MSR_FS_BASE, 0xC0000100
    .set EAGAIN, 11
    .set EINVAL, 22
    .set ETIMEDOUT, 110
    .set ENOSYS, 38
    .set P_INDEX, 8
    .set P_CURRENT, 16
    .set P_TCB, 24
    .set P_RR, 48
    .set P_SCHED_TOP, 56
    .set P_RESUME_TOP, 128

    .section .text.silica_plat, "ax", @progbits

// silica_plat_tcb(rdi = index) -> rax: the TCB's address.
    .type silica_plat_tcb, @function
silica_plat_tcb:
    mov rax, rdi
    shl rax, TCB_SHIFT
    lea rcx, [rip + silica_plat_threads]
    add rax, rcx
    ret
    .size silica_plat_tcb, . - silica_plat_tcb

// silica_plat_threads_init(): the running code (on core 0) becomes thread 0, RUNNING, with the FS base
// efi_main set and a kernel stack of its own.
    .globl silica_plat_threads_init
    .type silica_plat_threads_init, @function
silica_plat_threads_init:
    push rbx
    lea rbx, [rip + silica_plat_threads]
    mov QWORD PTR [rbx + T_STATE], RUNNING
    mov QWORD PTR [rbx + T_AFFINITY], 0
    mov ecx, MSR_FS_BASE
    rdmsr
    shl rdx, 32
    or rax, rdx
    mov QWORD PTR [rbx + T_TP], rax
    mov edi, KSTACK_BYTES
    call silica_plat_page_alloc
    test rax, rax
    jz 1f
    mov QWORD PTR [rbx + T_KSTACK], rax
    add rax, KSTACK_BYTES
    mov QWORD PTR [rbx + T_KSTACK_TOP], rax
    mov QWORD PTR gs:[P_CURRENT], 0
    mov QWORD PTR gs:[P_TCB], rbx
    mov QWORD PTR [rip + silica_plat_thread_count], 1
    pop rbx
    ret
1:
    lea rdi, [rip + .Lno_kstack]
    jmp silica_plat_missing
    .size silica_plat_threads_init, . - silica_plat_threads_init

// silica_plat_eligible(rdi = index) -> eax: 1 when the thread may run on this core now (it is runnable, or
// waiting and woken or past its deadline, and its affinity allows this core).
    .type silica_plat_eligible, @function
silica_plat_eligible:
    push rbx
    call silica_plat_tcb
    mov rbx, rax
    mov rax, QWORD PTR [rbx + T_AFFINITY]
    test rax, rax
    jz 2f
    mov rcx, QWORD PTR gs:[P_INDEX]
    bt rax, rcx
    jnc 5f
2:
    mov rax, QWORD PTR [rbx + T_STATE]
    cmp rax, RUNNABLE
    je 4f
    cmp rax, WAITING
    jne 5f
    cmp QWORD PTR [rbx + T_WOKEN], 0
    jne 3f
    mov rax, QWORD PTR [rbx + T_DEADLINE]
    test rax, rax
    jz 5f
    call silica_plat_now_ns
    cmp rax, QWORD PTR [rbx + T_DEADLINE]
    jb 5f
3:
    mov QWORD PTR [rbx + T_STATE], RUNNABLE
4:
    mov eax, 1
    pop rbx
    ret
5:
    xor eax, eax
    pop rbx
    ret
    .size silica_plat_eligible, . - silica_plat_eligible

// silica_plat_yield(): gives the core up (called with the pack's lock held); returns when this thread is
// resumed, on whichever core, holding the lock at the same depth, with its own RFLAGS.
    .globl silica_plat_yield
    .type silica_plat_yield, @function
silica_plat_yield:
    pushfq
    cli
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_RSP], rsp
    mov QWORD PTR [rax + T_KIND], KIND_YIELDED
    mov rcx, QWORD PTR [rip + silica_plat_lock_depth]
    mov QWORD PTR [rax + T_DEPTH], rcx
    mov rsp, QWORD PTR gs:[P_SCHED_TOP]
    cmp QWORD PTR [rax + T_STATE], RUNNING
    jne 6f
    mov QWORD PTR [rax + T_STATE], RUNNABLE
    call silica_plat_wake_idle
6:
    jmp silica_plat_schedule
    .size silica_plat_yield, . - silica_plat_yield

// silica_plat_sleep(rdi = deadline in ns since start, 0: none; rsi = a word to be woken through, 0: none),
// the lock held: the thread waits, its core given up, until the deadline passes or silica_plat_wake_word is
// called on the word. Every caller passes a deadline or a word, so a sleeper never looks like a deadlock.
    .globl silica_plat_sleep
    .type silica_plat_sleep, @function
silica_plat_sleep:
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_FUTEX], rsi
    mov QWORD PTR [rax + T_DEADLINE], rdi
    mov QWORD PTR [rax + T_WOKEN], 0
    mov QWORD PTR [rax + T_STATE], WAITING
    call silica_plat_yield
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_FUTEX], 0
    ret
    .size silica_plat_sleep, . - silica_plat_sleep

// silica_plat_wake_word(rdi = word), the lock held: wakes every thread sleeping on the word, and any halted
// core (silica_plat_wake_idle) when it woke one. Keeps every register.
    .globl silica_plat_wake_word
    .type silica_plat_wake_word, @function
silica_plat_wake_word:
    push rax
    push rcx
    push rdx
    push rdi
    push rsi
    push r8
    xor edx, edx                      // how many woken
    xor ecx, ecx
    mov rsi, rdi
1:
    cmp rcx, QWORD PTR [rip + silica_plat_thread_count]
    jae 3f
    mov rdi, rcx
    push rcx
    push rdx
    push rsi
    call silica_plat_tcb
    pop rsi
    pop rdx
    pop rcx
    inc rcx
    cmp QWORD PTR [rax + T_STATE], WAITING
    jne 1b
    cmp QWORD PTR [rax + T_FUTEX], rsi
    jne 1b
    cmp QWORD PTR [rax + T_WOKEN], 0
    jne 1b
    mov QWORD PTR [rax + T_WOKEN], 1
    inc edx
    jmp 1b
3:
    test edx, edx
    jz 4f
    call silica_plat_wake_idle
4:
    pop r8
    pop rsi
    pop rdi
    pop rdx
    pop rcx
    pop rax
    ret
    .size silica_plat_wake_word, . - silica_plat_wake_word

// The device interrupt delivery thread (rt_uefi_device.S) sleeps here. silica_plat_irq_pending has bit i
// set for each PCI function whose interrupt has come and not been delivered.
//
// silica_plat_irq_wait(), the lock held: returns at once when a bit is pending, otherwise sleeps until
// silica_plat_irq_kick. The thread is marked not woken before the bits are looked at, and the interrupt
// handler sets the bit before it wakes the thread, so an interrupt between the look and the sleep only
// makes the sleep end at once.
    .globl silica_plat_irq_wait
    .type silica_plat_irq_wait, @function
silica_plat_irq_wait:
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rip + silica_plat_irq_tcb], rax
    mov QWORD PTR [rax + T_DEADLINE], 0
    mov QWORD PTR [rax + T_WOKEN], 0
    mfence
    cmp QWORD PTR [rip + silica_plat_irq_pending], 0
    jne 1f
    mov QWORD PTR [rax + T_STATE], WAITING
    call silica_plat_yield
1:
    ret
    .size silica_plat_irq_wait, . - silica_plat_irq_wait

// silica_plat_irq_kick(): from a device interrupt (any lock may be held): wakes the delivery thread, and any
// halted core. Keeps every register.
    .globl silica_plat_irq_kick
    .type silica_plat_irq_kick, @function
silica_plat_irq_kick:
    push rax
    mov rax, QWORD PTR [rip + silica_plat_irq_tcb]
    test rax, rax
    jz 1f
    mov QWORD PTR [rax + T_WOKEN], 1
    call silica_plat_wake_idle
1:
    pop rax
    ret
    .size silica_plat_irq_kick, . - silica_plat_irq_kick

// silica_plat_preempt: entered from the timer interrupt on the core's IST1, every register as the
// interrupted code left it, the interrupt frame at [rsp]: rip, cs, rflags, rsp, ss. Pack code, or a core with
// no thread, simply goes on; otherwise the thread's whole state goes into its TCB and a thread is scheduled.
    .globl silica_plat_preempt
    .type silica_plat_preempt, @function
silica_plat_preempt:
    push rax
    push rcx
    mov rax, QWORD PTR [rsp + 16]                     // the interrupted rip
    lea rcx, [rip + __plat_text_start]
    cmp rax, rcx
    jb 7f
    lea rcx, [rip + __plat_text_end]
    cmp rax, rcx
    jb 8f                                             // pack code: not now
7:
    cmp QWORD PTR gs:[P_TCB], 0
    je 8f
    pop rcx
    pop rax
    call silica_plat_lock_preempt                     // the lock, keeping every register
    push rax
    mov rax, QWORD PTR gs:[P_TCB]
    pop QWORD PTR [rax + T_REGS + 0]                  // rax
    mov QWORD PTR [rax + T_REGS + 8], rbx
    mov QWORD PTR [rax + T_REGS + 16], rcx
    mov QWORD PTR [rax + T_REGS + 24], rdx
    mov QWORD PTR [rax + T_REGS + 32], rsi
    mov QWORD PTR [rax + T_REGS + 40], rdi
    mov QWORD PTR [rax + T_REGS + 48], rbp
    mov QWORD PTR [rax + T_REGS + 56], r8
    mov QWORD PTR [rax + T_REGS + 64], r9
    mov QWORD PTR [rax + T_REGS + 72], r10
    mov QWORD PTR [rax + T_REGS + 80], r11
    mov QWORD PTR [rax + T_REGS + 88], r12
    mov QWORD PTR [rax + T_REGS + 96], r13
    mov QWORD PTR [rax + T_REGS + 104], r14
    mov QWORD PTR [rax + T_REGS + 112], r15
    mov rcx, QWORD PTR [rsp]
    mov QWORD PTR [rax + T_FRAME + 0], rcx            // rip
    mov rcx, QWORD PTR [rsp + 8]
    mov QWORD PTR [rax + T_FRAME + 8], rcx            // cs
    mov rcx, QWORD PTR [rsp + 16]
    mov QWORD PTR [rax + T_FRAME + 16], rcx           // rflags
    mov rcx, QWORD PTR [rsp + 24]
    mov QWORD PTR [rax + T_FRAME + 24], rcx           // rsp
    mov rcx, QWORD PTR [rsp + 32]
    mov QWORD PTR [rax + T_FRAME + 32], rcx           // ss
    fxsave [rax + T_FXSAVE]
    mov QWORD PTR [rax + T_KIND], KIND_PREEMPTED
    mov QWORD PTR [rax + T_DEPTH], 0
    mov rsp, QWORD PTR gs:[P_SCHED_TOP]
    mov QWORD PTR [rax + T_STATE], RUNNABLE
    call silica_plat_wake_idle
    jmp silica_plat_schedule
8:
    pop rcx
    pop rax
    iretq
    .size silica_plat_preempt, . - silica_plat_preempt

// silica_plat_lock_preempt: silica_plat_lock for the timer path, keeping every register (the lock routine
// keeps them already; this only gives it a name in this file's terms).
    .type silica_plat_lock_preempt, @function
silica_plat_lock_preempt:
    jmp silica_plat_lock
    .size silica_plat_lock_preempt, . - silica_plat_lock_preempt

// silica_plat_schedule: on the core's scheduler stack, the lock held, interrupts off: picks the next thread
// allowed here, round robin from the core's cursor, and resumes it. With none ready the core lets the lock go
// and halts until the nearest deadline or a wake interrupt, then looks again; when no thread runs anywhere
// and every one waits with no deadline, nothing can ever wake one, and the program ends (abort 71).
    .globl silica_plat_schedule
    .type silica_plat_schedule, @function
silica_plat_schedule:
    mov QWORD PTR gs:[P_TCB], 0
    mov QWORD PTR gs:[P_CURRENT], -1
9:
    mov r12, QWORD PTR gs:[P_RR]
    mov r13, QWORD PTR [rip + silica_plat_thread_count]
    xor r14d, r14d
10:
    inc r14
    cmp r14, r13
    ja 11f
    mov rax, r12
    add rax, r14
    xor edx, edx
    div r13
    mov rbx, rdx
    mov rdi, rbx
    call silica_plat_eligible
    test eax, eax
    jnz 14f
    jmp 10b
11:
    // nothing here: is anything still able to make progress? r14: the nearest deadline (-1: none)
    xor r15d, r15d
    xor ebx, ebx
    mov r14, -1
12:
    cmp rbx, r13
    jae 13f
    mov rdi, rbx
    call silica_plat_tcb
    mov rcx, QWORD PTR [rax + T_STATE]
    cmp rcx, RUNNING
    je 121f
    cmp rcx, RUNNABLE
    je 121f
    cmp rcx, WAITING
    jne 122f
    cmp QWORD PTR [rax + T_WOKEN], 0
    jne 121f
    mov rcx, QWORD PTR [rax + T_DEADLINE]
    test rcx, rcx
    jz 122f
    cmp rcx, r14
    jae 121f
    mov r14, rcx
121:
    mov r15d, 1
122:
    inc rbx
    jmp 12b
13:
    test r15d, r15d
    jnz 131f
    lea rdi, [rip + .Ldeadlock]
    jmp silica_plat_missing
131:
    // halt until the nearest deadline (at most a quantum) or a wake interrupt; counted as halted first, with
    // the lock held, so a core that makes a thread runnable after this look sends the interrupt (one sent
    // before the sti below waits pending and ends the hlt at once)
    lock inc QWORD PTR [rip + silica_plat_idle_cores]
    call silica_plat_lock_release_all
    xor edi, edi
    cmp r14, -1
    je 132f
    call silica_plat_now_ns
    mov rdi, r14
    sub rdi, rax
    jbe 133f
132:
    call silica_plat_idle_halt
133:
    lock dec QWORD PTR [rip + silica_plat_idle_cores]
    mov edi, 1
    call silica_plat_lock_take_depth
    jmp 9b
14:
    mov QWORD PTR gs:[P_RR], rbx
    mov QWORD PTR gs:[P_CURRENT], rbx
    mov rdi, rbx
    call silica_plat_tcb
    mov QWORD PTR gs:[P_TCB], rax
    mov rbx, rax
    mov QWORD PTR [rbx + T_STATE], RUNNING
    mov rax, QWORD PTR [rbx + T_TP]
    mov rdx, rax
    shr rdx, 32
    mov ecx, MSR_FS_BASE
    wrmsr
    cmp QWORD PTR [rbx + T_KIND], KIND_PREEMPTED
    je 15f
    // a thread that yielded: the lock at its depth; its own stack holds its registers and RFLAGS
    mov rax, QWORD PTR [rbx + T_DEPTH]
    mov QWORD PTR [rip + silica_plat_lock_depth], rax
    mov rsp, QWORD PTR [rbx + T_RSP]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    popfq
    ret
15:
    // a preempted thread: the lock free; everything from its TCB, the interrupt frame on the resume stack
    mov QWORD PTR [rbx + T_KIND], KIND_YIELDED
    call silica_plat_lock_release_all
    fxrstor [rbx + T_FXSAVE]
    mov rsp, QWORD PTR gs:[0]
    add rsp, P_RESUME_TOP
    push QWORD PTR [rbx + T_FRAME + 32]               // ss
    push QWORD PTR [rbx + T_FRAME + 24]               // rsp
    push QWORD PTR [rbx + T_FRAME + 16]               // rflags
    push QWORD PTR [rbx + T_FRAME + 8]                // cs
    push QWORD PTR [rbx + T_FRAME + 0]                // rip
    mov rax, rbx
    mov rbx, QWORD PTR [rax + T_REGS + 8]
    mov rcx, QWORD PTR [rax + T_REGS + 16]
    mov rdx, QWORD PTR [rax + T_REGS + 24]
    mov rsi, QWORD PTR [rax + T_REGS + 32]
    mov rdi, QWORD PTR [rax + T_REGS + 40]
    mov rbp, QWORD PTR [rax + T_REGS + 48]
    mov r8, QWORD PTR [rax + T_REGS + 56]
    mov r9, QWORD PTR [rax + T_REGS + 64]
    mov r10, QWORD PTR [rax + T_REGS + 72]
    mov r11, QWORD PTR [rax + T_REGS + 80]
    mov r12, QWORD PTR [rax + T_REGS + 88]
    mov r13, QWORD PTR [rax + T_REGS + 96]
    mov r14, QWORD PTR [rax + T_REGS + 104]
    mov r15, QWORD PTR [rax + T_REGS + 112]
    mov rax, QWORD PTR [rax + T_REGS + 0]
    iretq
    .size silica_plat_schedule, . - silica_plat_schedule

// A new thread starts here (its first resume pops r15 r14 r13 r12 rbp rbx and RFLAGS, then returns here)
// with r12 = start routine, r13 = argument, interrupts on, the lock held at depth 1, which it lets go.
    .type silica_plat_thread_start, @function
silica_plat_thread_start:
    and rsp, -16
    call silica_plat_lock_release_all
    mov rdi, r13
    call r12
    mov rdi, rax
    call pthread_exit
    ud2
    .size silica_plat_thread_start, . - silica_plat_thread_start

    .type silica_plat_tls_aligned_size, @function
silica_plat_tls_aligned_size:
    lea rax, [rip + __tbss_end]
    lea rcx, [rip + __tdata_start]
    sub rax, rcx
    add rax, 63
    and rax, -64
    ret
    .size silica_plat_tls_aligned_size, . - silica_plat_tls_aligned_size

// silica_plat_release(rdi = TCB): gives back an ended thread's stack, block and kernel stack.
    .type silica_plat_release, @function
silica_plat_release:
    push rbx
    mov rbx, rdi
    mov rdi, QWORD PTR [rbx + T_STACK]
    mov esi, 1
    call silica_plat_set_page                         // the guard page, mapped again
    mov rdi, QWORD PTR [rbx + T_STACK]
    mov rsi, QWORD PTR [rbx + T_STACK_SIZE]
    call silica_plat_page_free
    mov rdi, QWORD PTR [rbx + T_TLS]
    mov rsi, QWORD PTR [rbx + T_TLS_SIZE]
    call silica_plat_page_free
    mov rdi, QWORD PTR [rbx + T_KSTACK]
    mov esi, KSTACK_BYTES
    call silica_plat_page_free
    mov QWORD PTR [rbx + T_STATE], FREE
    pop rbx
    ret
    .size silica_plat_release, . - silica_plat_release

// pthread_create(thread, attr, start, arg), the lock held (rt_uefi_lock.S wraps it).
    .globl pthread_create_unlocked
    .type pthread_create_unlocked, @function
pthread_create_unlocked:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rdx
    mov r14, rcx
    mov r15, DEFAULT_STACK
    test rsi, rsi
    jz 16f
    mov rax, QWORD PTR [rsi]
    test rax, rax
    cmovnz r15, rax
16:
    xor ebx, ebx
17:
    cmp rbx, MAX_THREADS
    jae 30f
    mov rdi, rbx
    call silica_plat_tcb
    mov rcx, QWORD PTR [rax + T_STATE]
    cmp rcx, FREE
    je 19f
    cmp rcx, ENDED
    jne 18f
    push rax
    sub rsp, 8
    mov rdi, rax
    call silica_plat_release
    add rsp, 8
    pop rax
    jmp 19f
18:
    inc rbx
    jmp 17b
19:
    push rax                                          // [rsp + 8] = the TCB below
    sub rsp, 8
    add r15, 4095
    and r15, -4096
    add r15, 4096                                     // and a guard page below the stack
    mov rdi, r15
    call silica_plat_page_alloc
    test rax, rax
    jz 31f
    mov rcx, QWORD PTR [rsp + 8]
    mov QWORD PTR [rcx + T_STACK], rax
    mov QWORD PTR [rcx + T_STACK_SIZE], r15
    mov rdi, rax
    xor esi, esi
    call silica_plat_set_page                         // a stack overflow faults there (SIGSEGV)
    mov edi, KSTACK_BYTES
    call silica_plat_page_alloc
    test rax, rax
    jz 31f
    mov rcx, QWORD PTR [rsp + 8]
    mov QWORD PTR [rcx + T_KSTACK], rax
    add rax, KSTACK_BYTES
    mov QWORD PTR [rcx + T_KSTACK_TOP], rax
    call silica_plat_tls_aligned_size
    mov r15, rax
    lea rdi, [rax + 64]
    call silica_plat_page_alloc
    test rax, rax
    jz 31f
    mov rcx, QWORD PTR [rsp + 8]
    mov QWORD PTR [rcx + T_TLS], rax
    lea rdx, [r15 + 64]
    mov QWORD PTR [rcx + T_TLS_SIZE], rdx
    mov rdi, rax
    lea rsi, [rip + __tdata_start]
    lea rcx, [rip + __tdata_end]
    sub rcx, rsi
    cld
    rep movsb
    lea rdx, [rax + r15]
    mov QWORD PTR [rdx], rdx
    mov rcx, QWORD PTR [rsp + 8]
    mov QWORD PTR [rcx + T_TP], rdx
    mov rax, QWORD PTR [rcx + T_STACK]
    add rax, QWORD PTR [rcx + T_STACK_SIZE]
    and rax, -16
    sub rax, 64
    mov QWORD PTR [rax + 0], 0                        // r15
    mov QWORD PTR [rax + 8], 0                        // r14
    mov QWORD PTR [rax + 16], r14                     // r13 = arg
    mov QWORD PTR [rax + 24], r13                     // r12 = start
    mov QWORD PTR [rax + 32], 0                       // rbp
    mov QWORD PTR [rax + 40], 0                       // rbx
    mov QWORD PTR [rax + 48], 0x202                   // RFLAGS: IF
    lea rdx, [rip + silica_plat_thread_start]
    mov QWORD PTR [rax + 56], rdx
    mov QWORD PTR [rcx + T_RSP], rax
    mov QWORD PTR [rcx + T_KIND], KIND_YIELDED
    mov QWORD PTR [rcx + T_DEPTH], 1
    mov QWORD PTR [rcx + T_AFFINITY], 0
    mov QWORD PTR [rcx + T_ALT_SP], 0
    mov QWORD PTR [rcx + T_ALT_FLAGS], 0
    mov QWORD PTR [rcx + T_ALT_SIZE], 0
    mov QWORD PTR [rcx + T_START], r13
    mov QWORD PTR [rcx + T_ARG], r14
    mov QWORD PTR [rcx + T_WOKEN], 0
    mov QWORD PTR [rcx + T_DEADLINE], 0
    mov QWORD PTR [rcx + T_STATE], RUNNABLE
    mov rdx, QWORD PTR [rcx + T_TP]
    mov QWORD PTR [r12], rdx
    lea rax, [rbx + 1]
    cmp rax, QWORD PTR [rip + silica_plat_thread_count]
    jbe 20f
    mov QWORD PTR [rip + silica_plat_thread_count], rax
20:
    call silica_plat_wake_idle
    add rsp, 16
    xor eax, eax
    jmp 32f
30:
    mov eax, EAGAIN
    jmp 32f
31:
    add rsp, 16
    mov eax, EAGAIN
32:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
    .size pthread_create_unlocked, . - pthread_create_unlocked

// pthread_exit(value), the lock held: the thread ends; its memory is given back when its TCB is reused.
    .globl pthread_exit_unlocked
    .type pthread_exit_unlocked, @function
pthread_exit_unlocked:
    cli
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_STATE], ENDED
    call silica_plat_yield
    ud2
    .size pthread_exit_unlocked, . - pthread_exit_unlocked

// pthread_setaffinity_np(thread, size, cpuset), the lock held: the thread may run only on the cores the first
// 64 bits of the set name, among the cores started (silica_plat_ncpu). A set naming none of them is EINVAL. A
// thread that sets its own affinity away from the core it runs on moves at once.
    .globl pthread_setaffinity_np_unlocked
    .type pthread_setaffinity_np_unlocked, @function
pthread_setaffinity_np_unlocked:
    push rbx
    mov rcx, QWORD PTR [rip + silica_plat_ncpu]
    mov rax, -1
    cmp rcx, 64
    jae 21f
    mov eax, 1
    shl rax, cl
    dec rax
21:
    and rax, QWORD PTR [rdx]
    jz 24f
    mov r8, rax
    xor ebx, ebx
22:
    cmp rbx, QWORD PTR [rip + silica_plat_thread_count]
    jae 24f
    push rdi
    mov rdi, rbx
    call silica_plat_tcb
    pop rdi
    inc rbx
    cmp QWORD PTR [rax + T_STATE], FREE
    je 22b
    cmp QWORD PTR [rax + T_TP], rdi
    jne 22b
    mov QWORD PTR [rax + T_AFFINITY], r8
    cmp rax, QWORD PTR gs:[P_TCB]
    jne 23f
    mov rcx, QWORD PTR gs:[P_INDEX]
    bt r8, rcx
    jc 23f
    call silica_plat_yield
23:
    xor eax, eax
    pop rbx
    ret
24:
    mov eax, EINVAL
    pop rbx
    ret
    .size pthread_setaffinity_np_unlocked, . - pthread_setaffinity_np_unlocked

// silica_plat_futex(rdi = uaddr, esi = op, edx = val, r10 = timeout) -> rax: the futex system call (from the
// SYSCALL dispatcher, the lock held). FUTEX_WAIT (op 0) parks the thread while the word still holds val, until
// FUTEX_WAKE or the relative timeout; FUTEX_WAKE (op 1) wakes up to val threads parked on the word.
    .globl silica_plat_futex
    .type silica_plat_futex, @function
silica_plat_futex:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, edx
    mov eax, esi
    and eax, 0x7f
    jz 25f
    cmp eax, 1
    je 28f
    mov rax, -ENOSYS
    jmp 31f
25:
    mov rax, -EAGAIN
    cmp DWORD PTR [rbx], r12d
    jne 31f
    xor r13d, r13d
    test r10, r10
    jz 26f
    imul r13, QWORD PTR [r10], 1000000000
    add r13, QWORD PTR [r10 + 8]
    call silica_plat_now_ns
    add r13, rax
26:
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_FUTEX], rbx
    mov QWORD PTR [rax + T_DEADLINE], r13
    mov QWORD PTR [rax + T_WOKEN], 0
    mov QWORD PTR [rax + T_STATE], WAITING
    call silica_plat_yield
    mov rax, QWORD PTR gs:[P_TCB]
    mov QWORD PTR [rax + T_FUTEX], 0
    mov rcx, QWORD PTR [rax + T_WOKEN]
    xor eax, eax
    test rcx, rcx
    jnz 31f
    mov rax, -ETIMEDOUT
    jmp 31f
28:
    xor r13d, r13d
    xor ecx, ecx
29:
    cmp r13d, r12d
    jae 30f
    cmp rcx, QWORD PTR [rip + silica_plat_thread_count]
    jae 30f
    push rcx
    mov rdi, rcx
    call silica_plat_tcb
    pop rcx
    inc rcx
    cmp QWORD PTR [rax + T_STATE], WAITING
    jne 29b
    cmp QWORD PTR [rax + T_FUTEX], rbx
    jne 29b
    cmp QWORD PTR [rax + T_WOKEN], 0
    jne 29b
    mov QWORD PTR [rax + T_WOKEN], 1
    inc r13d
    jmp 29b
30:
    test r13d, r13d
    jz 301f
    call silica_plat_wake_idle
301:
    mov eax, r13d
31:
    pop r13
    pop r12
    pop rbx
    ret
    .size silica_plat_futex, . - silica_plat_futex

// The attribute object is the pack's own: its first word is the stack size (0: the default).
    .globl pthread_attr_init
    .type pthread_attr_init, @function
pthread_attr_init:
    mov QWORD PTR [rdi], 0
    xor eax, eax
    ret
    .size pthread_attr_init, . - pthread_attr_init

    .globl pthread_attr_setstacksize
    .type pthread_attr_setstacksize, @function
pthread_attr_setstacksize:
    mov QWORD PTR [rdi], rsi
    xor eax, eax
    ret
    .size pthread_attr_setstacksize, . - pthread_attr_setstacksize

    .globl pthread_attr_destroy
    .type pthread_attr_destroy, @function
pthread_attr_destroy:
    xor eax, eax
    ret
    .size pthread_attr_destroy, . - pthread_attr_destroy

    .globl pthread_detach
    .type pthread_detach, @function
pthread_detach:
    xor eax, eax
    ret
    .size pthread_detach, . - pthread_detach

    .section .rodata
.Ldeadlock:
    .asciz "every thread waits in futex with no timeout: nothing can wake one"
.Lno_kstack:
    .asciz "no memory for the bootstrap thread's kernel stack"

    .data
    .p2align 3
silica_plat_thread_count:
    .quad 0
    .globl silica_plat_ncpu
silica_plat_ncpu:
    .quad 1

    .bss
    .p2align 12
silica_plat_threads:
    .zero MAX_THREADS << TCB_SHIFT

    .data
    .p2align 3
    .globl silica_plat_irq_pending
silica_plat_irq_pending:
    .quad 0
    .globl silica_plat_irq_tcb
silica_plat_irq_tcb:
    .quad 0

    .section .note.GNU-stack, "", @progbits
