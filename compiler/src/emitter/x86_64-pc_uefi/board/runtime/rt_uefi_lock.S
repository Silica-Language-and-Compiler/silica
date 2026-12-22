// rt_uefi_lock.S: the pack's lock, for several cores (slot 8).
//
// One recursive lock guards every table of the pack (page allocator, malloc, descriptors, threads). It is
// owned by a core (owner word = core index + 1) and counts how deep that core is in it. A thread that gives
// the core up while it holds the lock (in yield) keeps its depth in its TCB, and the core that resumes it
// takes that depth over (rt_uefi_thread.S): the lock passes with the thread from core to core. Interrupts
// never take the lock while the interrupted code holds it: the timer leaves pack code alone.
//
// The runtime reaches the pack only through the functions wrapped below: each takes the lock, calls the
// function's body (<name>_unlocked) and lets the lock go. Bodies call one another freely; the lock is
// recursive.

    .intel_syntax noprefix

    .section .text.silica_plat, "ax", @progbits

// silica_plat_lock(): takes the lock for this core. Keeps every register but RFLAGS.
    .globl silica_plat_lock
    .type silica_plat_lock, @function
silica_plat_lock:
    push rax
    push rdx
    mov rdx, QWORD PTR gs:[8]
    inc rdx
    cmp QWORD PTR [rip + silica_plat_lock_owner], rdx
    je 2f
1:
    xor eax, eax
    lock cmpxchg QWORD PTR [rip + silica_plat_lock_owner], rdx
    je 3f
    pause
    jmp 1b
2:
    inc QWORD PTR [rip + silica_plat_lock_depth]
    pop rdx
    pop rax
    ret
3:
    mov QWORD PTR [rip + silica_plat_lock_depth], 1
    pop rdx
    pop rax
    ret
    .size silica_plat_lock, . - silica_plat_lock

// silica_plat_unlock(): one level less; at depth 0 the lock is free. Keeps every register but RFLAGS.
    .globl silica_plat_unlock
    .type silica_plat_unlock, @function
silica_plat_unlock:
    dec QWORD PTR [rip + silica_plat_lock_depth]
    jnz 4f
    mov QWORD PTR [rip + silica_plat_lock_owner], 0
4:
    ret
    .size silica_plat_unlock, . - silica_plat_unlock

// silica_plat_lock_release_all() -> rax: frees the lock whatever its depth and answers the depth.
// silica_plat_lock_take_depth(rdi = depth): takes the lock for this core at that depth (0: leaves it free).
    .globl silica_plat_lock_release_all
    .type silica_plat_lock_release_all, @function
silica_plat_lock_release_all:
    mov rax, QWORD PTR [rip + silica_plat_lock_depth]
    mov QWORD PTR [rip + silica_plat_lock_depth], 0
    mov QWORD PTR [rip + silica_plat_lock_owner], 0
    ret
    .size silica_plat_lock_release_all, . - silica_plat_lock_release_all

    .globl silica_plat_lock_take_depth
    .type silica_plat_lock_take_depth, @function
silica_plat_lock_take_depth:
    test rdi, rdi
    jz 6f
    push rax
    push rdx
    mov rdx, QWORD PTR gs:[8]
    inc rdx
5:
    xor eax, eax
    lock cmpxchg QWORD PTR [rip + silica_plat_lock_owner], rdx
    je 7f
    pause
    jmp 5b
7:
    mov QWORD PTR [rip + silica_plat_lock_depth], rdi
    pop rdx
    pop rax
6:
    ret
    .size silica_plat_lock_take_depth, . - silica_plat_lock_take_depth

// silica_plat_lock_pause(): a waiting loop's breath: lets the lock go entirely, waits a moment, takes it
// back at the same depth, so other cores can enter the pack meanwhile.
    .globl silica_plat_lock_pause
    .type silica_plat_lock_pause, @function
silica_plat_lock_pause:
    push rdi
    push rax
    call silica_plat_lock_release_all
    mov rdi, rax
    pause
    pause
    call silica_plat_lock_take_depth
    pop rax
    pop rdi
    ret
    .size silica_plat_lock_pause, . - silica_plat_lock_pause

// The wrappers. At entry rsp = 8 mod 16, so one 8-byte adjustment makes the body's entry what a call gives.
    .macro LOCKED name
    .globl \name
    .type \name, @function
\name:
    sub rsp, 8
    call silica_plat_lock
    call \name\()_unlocked
    call silica_plat_unlock
    add rsp, 8
    ret
    .size \name, . - \name
    .endm

    LOCKED malloc
    LOCKED free
    LOCKED calloc
    LOCKED malloc_usable_size
    LOCKED mmap
    LOCKED munmap
    LOCKED mprotect
    LOCKED sigaction
    LOCKED sigaltstack
    LOCKED sysconf
    LOCKED sysinfo
    LOCKED pipe2
    LOCKED close
    LOCKED write
    LOCKED read
    LOCKED poll
    LOCKED select
    LOCKED usleep
    LOCKED pthread_create
    LOCKED pthread_exit
    LOCKED pthread_setaffinity_np

    .data
    .p2align 6
    .globl silica_plat_lock_owner
silica_plat_lock_owner:
    .quad 0
    .p2align 6
    .globl silica_plat_lock_depth
silica_plat_lock_depth:
    .quad 0

    .section .note.GNU-stack, "", @progbits
