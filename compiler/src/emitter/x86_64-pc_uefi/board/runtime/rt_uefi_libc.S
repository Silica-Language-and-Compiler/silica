// rt_uefi_libc.S: the C-library services the x86_64 runtime calls, provided by the pc_uefi pack.
//
// The runtime copied from linux_x86_64 (decision D-Q6) calls glibc. On a PC with no operating system the
// pack answers those calls itself (target sheet; design §9). Single core for now: nothing here takes a
// lock; slot 8 (second core) adds them. Constants of the Linux/glibc ABI that the runtime passes in
// (sysconf names, struct sysinfo, struct sigaction, mmap flags) are marked "to check" in the target sheet
// and are confirmed against glibc's headers before the slot that relies on them.
//
// Memory comes from the page allocator, whose free runs are the UEFI memory map's conventional memory
// above 1 MiB (silica_plat_pages_init, called by efi_main after ExitBootServices). Below 1 MiB is kept for
// the application processors' real-mode trampoline (decision D-Q1).

    .intel_syntax noprefix

    .set PAGE, 4096
    .set MAX_RUNS, 1024
    .set EFI_CONVENTIONAL_MEMORY, 7
    .set LOW_LIMIT, 0x100000
    .set SMALL_MAX_CLASS, 16          // 2^16 = 64 KiB: the largest block from a size class
    .set REFILL_BYTES, 0x100000       // a size class refills its bump region 1 MiB at a time
    .set MAX_KEYS, 64
    .set NSIG, 65

    .section .text.silica_plat, "ax", @progbits

// ---- the page allocator ---------------------------------------------------------------------------

// silica_plat_pages_init(rdi = memory map, rsi = map size, rdx = descriptor size): every conventional
// memory descriptor (UEFI 2.10 §7.2; EFI_MEMORY_DESCRIPTOR: Type u32 @0, PhysicalStart u64 @8,
// NumberOfPages u64 @24, checked against EDK2 UefiSpec.h) becomes a free run, clipped to start at 1 MiB.
    .globl silica_plat_pages_init
    .type silica_plat_pages_init, @function
silica_plat_pages_init:
    lea r8, [rdi + rsi]
    lea r9, [rip + silica_plat_runs]
    xor r10d, r10d
1:
    cmp rdi, r8
    jae 4f
    cmp DWORD PTR [rdi], EFI_CONVENTIONAL_MEMORY
    jne 3f
    mov rax, QWORD PTR [rdi + 8]
    mov rcx, QWORD PTR [rdi + 24]
    shl rcx, 12
    add rcx, rax
    cmp rax, LOW_LIMIT
    jae 2f
    mov rax, LOW_LIMIT
2:
    cmp rax, rcx
    jae 3f
    cmp r10, MAX_RUNS
    jae 3f
    sub rcx, rax
    shr rcx, 12
    mov r11, r10
    shl r11, 4
    mov QWORD PTR [r9 + r11], rax
    mov QWORD PTR [r9 + r11 + 8], rcx
    add QWORD PTR [rip + silica_plat_total_pages], rcx
    inc r10
3:
    add rdi, rdx
    jmp 1b
4:
    mov QWORD PTR [rip + silica_plat_run_count], r10
    mov rax, QWORD PTR [rip + silica_plat_total_pages]
    mov QWORD PTR [rip + silica_plat_free_pages], rax
    ret
    .size silica_plat_pages_init, . - silica_plat_pages_init

// silica_plat_page_alloc(rdi = bytes) -> rax: the address of zeroed, page-aligned memory of at least that
// many bytes, or 0. First fit over the free runs.
    .globl silica_plat_page_alloc
    .type silica_plat_page_alloc, @function
silica_plat_page_alloc:
    add rdi, PAGE - 1
    shr rdi, 12
    jz 7f
    lea r9, [rip + silica_plat_runs]
    mov r10, QWORD PTR [rip + silica_plat_run_count]
    xor r11d, r11d
5:
    cmp r11, r10
    jae 7f
    mov rax, r11
    shl rax, 4
    cmp QWORD PTR [r9 + rax + 8], rdi
    jae 6f
    inc r11
    jmp 5b
6:
    mov r8, QWORD PTR [r9 + rax]
    sub QWORD PTR [r9 + rax + 8], rdi
    mov rcx, rdi
    shl rcx, 12
    add QWORD PTR [r9 + rax], rcx
    sub QWORD PTR [rip + silica_plat_free_pages], rdi
    push rdi
    mov rdi, r8
    shr rcx, 3
    xor eax, eax
    cld
    rep stosq
    pop rdi
    mov rax, r8
    ret
7:
    xor eax, eax
    ret
    .size silica_plat_page_alloc, . - silica_plat_page_alloc

// silica_plat_page_free(rdi = address, rsi = bytes): gives pages back. A run that ends at the address or
// starts where the pages end grows to take them; otherwise they become a run of their own.
    .globl silica_plat_page_free
    .type silica_plat_page_free, @function
silica_plat_page_free:
    add rsi, PAGE - 1
    shr rsi, 12
    jz 12f
    add QWORD PTR [rip + silica_plat_free_pages], rsi
    mov rdx, rsi
    shl rdx, 12
    add rdx, rdi
    lea r9, [rip + silica_plat_runs]
    mov r10, QWORD PTR [rip + silica_plat_run_count]
    xor r11d, r11d
8:
    cmp r11, r10
    jae 11f
    mov rax, r11
    shl rax, 4
    cmp QWORD PTR [r9 + rax], rdx
    je 9f
    mov rcx, QWORD PTR [r9 + rax + 8]
    shl rcx, 12
    add rcx, QWORD PTR [r9 + rax]
    cmp rcx, rdi
    je 10f
    inc r11
    jmp 8b
9:
    mov QWORD PTR [r9 + rax], rdi
    add QWORD PTR [r9 + rax + 8], rsi
    ret
10:
    add QWORD PTR [r9 + rax + 8], rsi
    ret
11:
    cmp r10, MAX_RUNS
    jae 12f
    mov rax, r10
    shl rax, 4
    mov QWORD PTR [r9 + rax], rdi
    mov QWORD PTR [r9 + rax + 8], rsi
    inc QWORD PTR [rip + silica_plat_run_count]
12:
    ret
    .size silica_plat_page_free, . - silica_plat_page_free

// ---- malloc ---------------------------------------------------------------------------------------
//
// Every block has a 16-byte header: the size class k (0 for a large block) and the block's capacity in
// bytes. A small block (at most 2^SMALL_MAX_CLASS bytes) belongs to class k, holding 2^k bytes, k >= 4;
// freed blocks of a class form a list linked through their first payload word, so allocating and
// releasing the same sizes never grows the heap (gate of slot 4). A class takes new blocks from its own
// bump region, refilled REFILL_BYTES at a time. A large block is whole pages from the page allocator.

    .globl malloc_unlocked
    .type malloc_unlocked, @function
malloc_unlocked:
    test rdi, rdi
    jnz 13f
    mov edi, 1
13:
    cmp rdi, 1 << SMALL_MAX_CLASS
    ja 18f
    mov eax, 16
    cmp rdi, rax
    cmovb rdi, rax
    dec rdi
    bsr rcx, rdi
    inc ecx                           // ecx = k, the class: 2^k >= size
    lea r9, [rip + silica_plat_free_lists]
    mov rax, QWORD PTR [r9 + rcx * 8]
    test rax, rax
    jz 14f
    mov rdx, QWORD PTR [rax + 16]
    mov QWORD PTR [r9 + rcx * 8], rdx
    add rax, 16
    ret
14:
    mov r10d, 1
    shl r10, cl                       // r10 = 2^k, the capacity
    lea r11, [r10 + 16]               // r11 = the block's whole size
    lea r9, [rip + silica_plat_bump_next]
    lea r8, [rip + silica_plat_bump_end]
    mov rax, QWORD PTR [r9 + rcx * 8]
    lea rdx, [rax + r11]
    test rax, rax
    jz 15f
    cmp rdx, QWORD PTR [r8 + rcx * 8]
    jbe 17f
15:
    push rcx
    push r10
    push r11
    mov rdi, REFILL_BYTES
    cmp rdi, r11
    cmovb rdi, r11
    push rdi
    call silica_plat_page_alloc
    pop rdi
    pop r11
    pop r10
    pop rcx
    test rax, rax
    jz 16f
    lea r9, [rip + silica_plat_bump_next]
    lea r8, [rip + silica_plat_bump_end]
    lea rdx, [rax + rdi]
    mov QWORD PTR [r8 + rcx * 8], rdx
    lea rdx, [rax + r11]
    jmp 17f
16:
    xor eax, eax
    ret
17:
    mov QWORD PTR [r9 + rcx * 8], rdx
    mov QWORD PTR [rax], rcx
    mov QWORD PTR [rax + 8], r10
    add rax, 16
    ret
18:
    push rdi
    add rdi, 16
    call silica_plat_page_alloc
    pop rdi
    test rax, rax
    jz 19f
    add rdi, 16 + PAGE - 1
    and rdi, -PAGE
    mov QWORD PTR [rax], 0
    mov QWORD PTR [rax + 8], rdi
    add rax, 16
19:
    ret
    .size malloc_unlocked, . - malloc_unlocked

    .globl free_unlocked
    .type free_unlocked, @function
free_unlocked:
    test rdi, rdi
    jz 21f
    lea rax, [rdi - 16]
    mov rcx, QWORD PTR [rax]
    test rcx, rcx
    jz 20f
    lea r9, [rip + silica_plat_free_lists]
    mov rdx, QWORD PTR [r9 + rcx * 8]
    mov QWORD PTR [rax + 16], rdx
    mov QWORD PTR [r9 + rcx * 8], rax
    ret
20:
    mov rdi, rax
    mov rsi, QWORD PTR [rax + 8]
    jmp silica_plat_page_free
21:
    ret
    .size free_unlocked, . - free_unlocked

    .globl malloc_usable_size_unlocked
    .type malloc_usable_size_unlocked, @function
malloc_usable_size_unlocked:
    xor eax, eax
    test rdi, rdi
    jz 23f
    mov rax, QWORD PTR [rdi - 8]
    cmp QWORD PTR [rdi - 16], 0
    jne 23f
    sub rax, 16
23:
    ret
    .size malloc_usable_size_unlocked, . - malloc_usable_size_unlocked

    .globl calloc_unlocked
    .type calloc_unlocked, @function
calloc_unlocked:
    mov rax, rdi
    mul rsi
    jo 24f
    push rax
    mov rdi, rax
    call malloc
    pop rcx
    test rax, rax
    jz 25f
    mov rdi, rax
    mov rdx, rax
    xor eax, eax
    cld
    rep stosb
    mov rax, rdx
    ret
24:
    xor eax, eax
25:
    ret
    .size calloc_unlocked, . - calloc_unlocked

// ---- memory mappings ------------------------------------------------------------------------------

// mmap(addr, length, prot, flags, fd, offset): anonymous mappings only (MAP_ANONYMOUS, 0x20), anywhere
// (an address hint is ignored, MAP_FIXED 0x10 is refused). Memory is zeroed. MAP_FAILED is -1.
    .globl mmap_unlocked
    .type mmap_unlocked, @function
mmap_unlocked:
    test ecx, 0x10
    jnz 26f
    test ecx, 0x20
    jz 26f
    mov rdi, rsi
    call silica_plat_page_alloc
    test rax, rax
    jz 26f
    ret
26:
    mov rax, -1
    ret
    .size mmap_unlocked, . - mmap_unlocked

    .globl munmap_unlocked
    .type munmap_unlocked, @function
munmap_unlocked:
    call silica_plat_page_free
    xor eax, eax
    ret
    .size munmap_unlocked, . - munmap_unlocked

// mprotect is in rt_uefi_paging.S; madvise changes nothing.
    .globl madvise
    .type madvise, @function
madvise:
    xor eax, eax
    ret
    .size madvise, . - madvise

// ---- strings ----------------------------------------------------------------------------------------

    .globl memcpy
    .type memcpy, @function
memcpy:
    mov rax, rdi
    mov rcx, rdx
    cld
    rep movsb
    ret
    .size memcpy, . - memcpy

    .globl memset
    .type memset, @function
memset:
    mov r9, rdi
    mov eax, esi
    mov rcx, rdx
    cld
    rep stosb
    mov rax, r9
    ret
    .size memset, . - memset

// ---- threads: keys and identity ---------------------------------------------------------------------
//
// Thread-specific values live in a thread-local array, so each core (slot 8) has its own.

    .globl pthread_key_create
    .type pthread_key_create, @function
pthread_key_create:
    mov eax, DWORD PTR [rip + silica_plat_next_key]
    cmp eax, MAX_KEYS
    jae 27f
    mov DWORD PTR [rdi], eax
    inc eax
    mov DWORD PTR [rip + silica_plat_next_key], eax
    xor eax, eax
    ret
27:
    mov eax, 11
    ret
    .size pthread_key_create, . - pthread_key_create

    .globl pthread_getspecific
    .type pthread_getspecific, @function
pthread_getspecific:
    xor eax, eax
    cmp edi, MAX_KEYS
    jae 28f
    mov edi, edi
    mov rax, QWORD PTR fs:[rdi * 8 + silica_plat_keys@tpoff]
28:
    ret
    .size pthread_getspecific, . - pthread_getspecific

    .globl pthread_setspecific
    .type pthread_setspecific, @function
pthread_setspecific:
    mov eax, 22
    cmp edi, MAX_KEYS
    jae 29f
    mov edi, edi
    mov QWORD PTR fs:[rdi * 8 + silica_plat_keys@tpoff], rsi
    xor eax, eax
29:
    ret
    .size pthread_setspecific, . - pthread_setspecific

    .globl pthread_self
    .type pthread_self, @function
pthread_self:
    mov rax, QWORD PTR fs:0
    ret
    .size pthread_self, . - pthread_self

// ---- signals: recorded for the IDT (slot 9) -----------------------------------------------------------
//
// sigaction(sig, act, oldact): glibc's struct sigaction, sa_handler @0, sa_mask (128 bytes) @8, sa_flags
// @136, 152 bytes in all (to check against glibc's bits/sigaction.h). The handler and flags are kept per
// signal; slot 9 routes processor faults to them.
    .globl sigaction_unlocked
    .type sigaction_unlocked, @function
sigaction_unlocked:
    test rdx, rdx
    jz 30f
    push rdi
    mov rdi, rdx
    mov ecx, 152
    xor eax, eax
    cld
    rep stosb
    pop rdi
30:
    test rsi, rsi
    jz 31f
    cmp edi, NSIG
    jae 31f
    mov edi, edi
    lea r9, [rip + silica_plat_sig_handlers]
    mov rax, QWORD PTR [rsi]
    mov QWORD PTR [r9 + rdi * 8], rax
    lea r9, [rip + silica_plat_sig_flags]
    mov eax, DWORD PTR [rsi + 136]
    mov DWORD PTR [r9 + rdi * 4], eax
31:
    xor eax, eax
    ret
    .size sigaction_unlocked, . - sigaction_unlocked

// sigaltstack(ss, old_ss): stack_t is ss_sp @0, ss_flags @8, ss_size @16 (emitter/linux_x86_64/regs/README.md
// §6). The alternate stack is the calling thread's own (its TCB, rt_uefi_thread.S), where silica_plat_fault puts
// a signal's frame (rt_uefi_cpu.S). A thread that set none reads as disabled (SS_DISABLE, 2).
    .set T_ALT_SP, 296
    .set T_ALT_FLAGS, 304
    .set T_ALT_SIZE, 312
    .globl sigaltstack_unlocked
    .type sigaltstack_unlocked, @function
sigaltstack_unlocked:
    mov r9, QWORD PTR gs:[24]                         // the current TCB
    test r9, r9
    jz 33f
    test rsi, rsi
    jz 32f
    mov rax, QWORD PTR [r9 + T_ALT_SP]
    mov QWORD PTR [rsi], rax
    mov rax, QWORD PTR [r9 + T_ALT_FLAGS]
    cmp QWORD PTR [r9 + T_ALT_SIZE], 0
    jne 321f
    mov eax, 2
321:
    mov QWORD PTR [rsi + 8], rax
    mov rax, QWORD PTR [r9 + T_ALT_SIZE]
    mov QWORD PTR [rsi + 16], rax
32:
    test rdi, rdi
    jz 33f
    mov rax, QWORD PTR [rdi]
    mov QWORD PTR [r9 + T_ALT_SP], rax
    mov eax, DWORD PTR [rdi + 8]
    mov QWORD PTR [r9 + T_ALT_FLAGS], rax
    mov rax, QWORD PTR [rdi + 16]
    mov QWORD PTR [r9 + T_ALT_SIZE], rax
33:
    xor eax, eax
    ret
    .size sigaltstack_unlocked, . - sigaltstack_unlocked

// ---- system information -------------------------------------------------------------------------------
//
// sysconf names from glibc's bits/confname.h (to check): _SC_PAGESIZE 30, _SC_NPROCESSORS_CONF 83,
// _SC_NPROCESSORS_ONLN 84, _SC_PHYS_PAGES 85, _SC_AVPHYS_PAGES 86. Any other name answers -1 and is
// reported once on the console, so a name the runtime needs is noticed.
    .globl sysconf_unlocked
    .type sysconf_unlocked, @function
sysconf_unlocked:
    mov eax, 4096
    cmp edi, 30
    je 35f
    mov rax, QWORD PTR [rip + silica_plat_ncpu]
    cmp edi, 83
    je 35f
    cmp edi, 84
    je 35f
    mov rax, QWORD PTR [rip + silica_plat_total_pages]
    cmp edi, 85
    je 35f
    mov rax, QWORD PTR [rip + silica_plat_free_pages]
    cmp edi, 86
    je 35f
    push rdi
    lea rdi, [rip + .Lsysconf_unknown]
    call silica_plat_puts
    pop rdi
    call silica_plat_put_decimal
    mov edi, 10
    call silica_plat_putc
    mov rax, -1
35:
    ret
    .size sysconf_unlocked, . - sysconf_unlocked

// sysinfo(info): struct sysinfo on x86-64 (to check against glibc's sys/sysinfo.h): totalram @32,
// freeram @40, procs (u16) @80, mem_unit (u32) @104, 112 bytes in all.
    .globl sysinfo_unlocked
    .type sysinfo_unlocked, @function
sysinfo_unlocked:
    mov rdx, rdi
    mov ecx, 112
    xor eax, eax
    cld
    rep stosb
    mov rax, QWORD PTR [rip + silica_plat_total_pages]
    shl rax, 12
    mov QWORD PTR [rdx + 32], rax
    mov rax, QWORD PTR [rip + silica_plat_free_pages]
    shl rax, 12
    mov QWORD PTR [rdx + 40], rax
    mov WORD PTR [rdx + 80], 1
    mov DWORD PTR [rdx + 104], 1
    xor eax, eax
    ret
    .size sysinfo_unlocked, . - sysinfo_unlocked

    .globl getenv
    .type getenv, @function
getenv:
    xor eax, eax
    ret
    .size getenv, . - getenv

// atexit(fn): fn is called by exit, the last registered first, as the C library does. The runtime registers
// silica_rt_report_drain_at_exit there, which waits for the FailureReporter's reports in flight and writes the
// ones still pending, so a program that ends on a failure still prints its report. At most ATEXIT_MAX: -1 after.
    .set ATEXIT_MAX, 32
    .globl atexit
    .type atexit, @function
atexit:
    mov eax, 1
    lock xadd QWORD PTR [rip + atexit_count], rax
    cmp rax, ATEXIT_MAX
    jae 1f
    lea rcx, [rip + atexit_fns]
    mov QWORD PTR [rcx + rax * 8], rdi
    xor eax, eax
    ret
1:
    lock dec QWORD PTR [rip + atexit_count]
    mov eax, -1
    ret
    .size atexit, . - atexit

// exit(status): the atexit functions, the last registered first, then the end of the program
// (silica_plat_exit). They run on the calling thread, without the pack's lock, so they may sleep and write. A
// second exit while they run (another thread's) waits for the first instead of cutting its handlers short.
    .globl exit
    .type exit, @function
exit:
    mov eax, 1
    xchg QWORD PTR [rip + exit_started], rax
    test rax, rax
    jnz 3f
    and rsp, -16
    mov ebx, edi
    mov r12, QWORD PTR [rip + atexit_count]
    cmp r12, ATEXIT_MAX
    jbe 1f
    mov r12d, ATEXIT_MAX
1:
    test r12, r12
    jz 2f
    dec r12
    lea rax, [rip + atexit_fns]
    call QWORD PTR [rax + r12 * 8]
    jmp 1b
2:
    mov edi, ebx
    jmp silica_plat_exit
3:
    and rsp, -16
4:
    mov edi, 1000000
    call usleep
    jmp 4b
    .size exit, . - exit

    .globl _exit
    .type _exit, @function
_exit:
    jmp silica_plat_exit
    .size _exit, . - _exit

// dladdr(addr, info): the function the address is in, from the table build_image.sh links in (every function's
// offset from ImageBase and name, sorted): the last one at or below the address. Dl_info is dli_fname @0,
// dli_fbase @8, dli_sname @16, dli_saddr @24 (glibc's dlfcn.h; to check). Answers 0 when no function is at or
// below the address, or the address is outside the image's code.
    .globl dladdr
    .type dladdr, @function
dladdr:
    lea r8, [rip + ImageBase]
    mov rax, rdi
    sub rax, r8                                       // the offset
    jb 41f
    lea r9, [rip + __plat_text_start]
    sub r9, r8
    cmp rax, r9
    jb 41f
    lea r9, [rip + _etext]
    sub r9, r8
    cmp rax, r9
    jae 41f
    // binary search: the last entry whose offset is <= rax
    lea r9, [rip + silica_plat_symtab]
    mov r10, QWORD PTR [rip + silica_plat_symtab_count]
    xor ecx, ecx                                      // lo
    mov rdx, r10                                      // hi (exclusive)
39:
    cmp rcx, rdx
    jae 40f
    lea r11, [rcx + rdx]
    shr r11, 1
    mov rdi, r11
    shl rdi, 4
    cmp QWORD PTR [r9 + rdi], rax
    ja 391f
    lea rcx, [r11 + 1]
    jmp 39b
391:
    mov rdx, r11
    jmp 39b
40:
    test rcx, rcx
    jz 41f
    dec rcx
    shl rcx, 4
    lea rax, [rip + .Ldl_fname]
    mov QWORD PTR [rsi], rax
    mov QWORD PTR [rsi + 8], r8
    mov rax, QWORD PTR [r9 + rcx + 8]
    mov QWORD PTR [rsi + 16], rax
    mov rax, QWORD PTR [r9 + rcx]
    add rax, r8
    mov QWORD PTR [rsi + 24], rax
    mov eax, 1
    ret
41:
    xor eax, eax
    ret
    .size dladdr, . - dladdr

// dl_iterate_phdr(callback, data): no loaded object is reported; the callback is never called and the answer
// is 0. The emitted runtime (silica_rt_stack_runtime_init, shared text with linux_x86_64) calls it to add the
// program's static TLS to the stack size of a :dangerous actor's thread, because glibc carves the TLS out of
// a thread's stack. This pack gives every thread its own thread-local block outside its stack
// (pthread_create_unlocked, T_TLS), so nothing is to be added: the thread's stack is 128 KB plus the
// runtime's fixed 16 KB and one page of margin.
    .globl dl_iterate_phdr
    .type dl_iterate_phdr, @function
dl_iterate_phdr:
    xor eax, eax
    ret
    .size dl_iterate_phdr, . - dl_iterate_phdr

// ---- time ---------------------------------------------------------------------------------------------
//
// The TSC, calibrated by efi_main against BootServices->Stall (decision D-Q4) into silica_plat_tsc_hz.
// The monotonic clocks read nanoseconds since that calibration; CLOCK_REALTIME adds the Unix time the firmware's
// clock gave at start (rt_uefi_start.S, silica_plat_read_wall_clock).

// silica_plat_now_ns() -> rax
    .globl silica_plat_now_ns
    .type silica_plat_now_ns, @function
silica_plat_now_ns:
    rdtsc
    shl rdx, 32
    or rax, rdx
    sub rax, QWORD PTR [rip + silica_plat_tsc_start]
    mov ecx, 1000000000
    mul rcx
    div QWORD PTR [rip + silica_plat_tsc_hz]
    ret
    .size silica_plat_now_ns, . - silica_plat_now_ns

// clock_gettime(clock, ts): CLOCK_REALTIME (0) and CLOCK_REALTIME_COARSE (5) are Unix time (the firmware's clock
// read at start, then the TSC); every other clock is the TSC since the calibration.
    .globl clock_gettime
    .type clock_gettime, @function
clock_gettime:
    push rsi
    push rdi
    call silica_plat_now_ns
    pop rdi
    pop rsi
    cmp edi, 0
    je 361f
    cmp edi, 5
    jne 362f
361:
    add rax, QWORD PTR [rip + silica_plat_epoch_offset_ns]
362:
    xor edx, edx
    mov ecx, 1000000000
    div rcx
    mov QWORD PTR [rsi], rax
    mov QWORD PTR [rsi + 8], rdx
    xor eax, eax
    ret
    .size clock_gettime, . - clock_gettime

    .globl time
    .type time, @function
time:
    push rdi
    call silica_plat_now_ns
    add rax, QWORD PTR [rip + silica_plat_epoch_offset_ns]
    pop rdi
    xor edx, edx
    mov ecx, 1000000000
    div rcx
    test rdi, rdi
    jz 36f
    mov QWORD PTR [rdi], rax
36:
    ret
    .size time, . - time

// usleep(us): sleeps until us microseconds have passed (silica_plat_sleep), its core given to other threads.
    .globl usleep_unlocked
    .type usleep_unlocked, @function
usleep_unlocked:
    push rbx
    mov ebx, edi
    call silica_plat_now_ns
    imul rbx, rbx, 1000
    add rbx, rax
37:
    mov rdi, rbx
    xor esi, esi
    call silica_plat_sleep
    call silica_plat_now_ns
    cmp rax, rbx
    jb 37b
    xor eax, eax
    pop rbx
    ret
    .size usleep_unlocked, . - usleep_unlocked

// ---- setjmp / longjmp -----------------------------------------------------------------------------------
//
// The pack's own jump buffer: rbx, rbp, r12, r13, r14, r15, rsp, return address. The runtime only passes
// the buffer between these two functions.
    .globl __sigsetjmp
    .type __sigsetjmp, @function
__sigsetjmp:
    mov QWORD PTR [rdi], rbx
    mov QWORD PTR [rdi + 8], rbp
    mov QWORD PTR [rdi + 16], r12
    mov QWORD PTR [rdi + 24], r13
    mov QWORD PTR [rdi + 32], r14
    mov QWORD PTR [rdi + 40], r15
    lea rax, [rsp + 8]
    mov QWORD PTR [rdi + 48], rax
    mov rax, QWORD PTR [rsp]
    mov QWORD PTR [rdi + 56], rax
    xor eax, eax
    ret
    .size __sigsetjmp, . - __sigsetjmp

    .globl siglongjmp
    .type siglongjmp, @function
siglongjmp:
    mov eax, esi
    test eax, eax
    jnz 38f
    mov eax, 1
38:
    mov rbx, QWORD PTR [rdi]
    mov rbp, QWORD PTR [rdi + 8]
    mov r12, QWORD PTR [rdi + 16]
    mov r13, QWORD PTR [rdi + 24]
    mov r14, QWORD PTR [rdi + 32]
    mov r15, QWORD PTR [rdi + 40]
    mov rsp, QWORD PTR [rdi + 48]
    jmp QWORD PTR [rdi + 56]
    .size siglongjmp, . - siglongjmp

// ---- snprintf -------------------------------------------------------------------------------------------
//
// snprintf(buf, size, fmt, ...): %s %c %d %i %u %x %p %%, with l, ll, z and h length letters and field
// widths read and ignored. Without l/ll/z, %d and %i take a 32-bit int and %u and %x an unsigned int.
// Answers the length the whole text has, writing at most size - 1 bytes and a NUL when size > 0.
//
// Registers through the loop: rbx = format, r12 = output, r13 = bytes left (room for text, size - 1),
// r14 = length so far, r15 = 1 after a 64-bit length letter. Locals: the register arguments rcx, r8, r9
// at [rsp], the next argument's index at [rsp + 24], the buffer's size at [rsp + 32].
    .globl snprintf
    .type snprintf, @function
snprintf:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72
    // the variable arguments in order: rcx, r8, r9, then the caller's stack at [rbp + 16]
    mov QWORD PTR [rsp + 0], rcx
    mov QWORD PTR [rsp + 8], r8
    mov QWORD PTR [rsp + 16], r9
    mov QWORD PTR [rsp + 24], 0      // the index of the next argument
    mov QWORD PTR [rsp + 32], rsi     // the buffer's size, for the NUL
    mov rbx, rdx
    mov r12, rdi
    mov r13, rsi
    test r13, r13
    jz 40f
    dec r13
40:
    xor r14d, r14d
41:
    movzx eax, BYTE PTR [rbx]
    inc rbx
    test eax, eax
    jz 60f
    cmp eax, '%'
    je 42f
    mov edi, eax
    call .Lsn_put
    jmp 41b
42:
    xor r15d, r15d                    // r15 = 1 when a 64-bit length letter was seen
43:
    movzx eax, BYTE PTR [rbx]
    inc rbx
    cmp eax, 'l'
    je 44f
    cmp eax, 'z'
    je 44f
    cmp eax, 'h'
    je 43b
    cmp eax, '-'
    je 43b
    cmp eax, '.'
    je 43b
    cmp eax, '0'
    jb 45f
    cmp eax, '9'
    jbe 43b
    jmp 45f
44:
    mov r15d, 1
    jmp 43b
45:
    cmp eax, '%'
    jne 46f
    mov edi, '%'
    call .Lsn_put
    jmp 41b
46:
    push rax
    sub rsp, 8
    call .Lsn_arg
    add rsp, 8
    mov rdx, rax
    pop rax
    cmp eax, 's'
    je 50f
    cmp eax, 'c'
    je 51f
    cmp eax, 'p'
    je 52f
    cmp eax, 'x'
    je 53f
    cmp eax, 'u'
    je 54f
    cmp eax, 'd'
    je 55f
    cmp eax, 'i'
    je 55f
    jmp 41b
50:
    test rdx, rdx
    jnz 56f
    lea rdx, [rip + .Lsn_null]
56:
    movzx edi, BYTE PTR [rdx]
    test edi, edi
    jz 41b
    push rdx
    sub rsp, 8
    call .Lsn_put
    add rsp, 8
    pop rdx
    inc rdx
    jmp 56b
51:
    movzx edi, dl
    call .Lsn_put
    jmp 41b
52:
    mov edi, '0'
    push rdx
    sub rsp, 8
    call .Lsn_put
    mov edi, 'x'
    call .Lsn_put
    add rsp, 8
    pop rdi
    mov esi, 16
    call .Lsn_number
    jmp 41b
53:
    mov rdi, rdx
    test r15d, r15d
    jnz 57f
    mov edi, edx
57:
    mov esi, 16
    call .Lsn_number
    jmp 41b
54:
    mov rdi, rdx
    test r15d, r15d
    jnz 58f
    mov edi, edx
58:
    mov esi, 10
    call .Lsn_number
    jmp 41b
55:
    mov rdi, rdx
    test r15d, r15d
    jnz 59f
    movsxd rdi, edx
59:
    test rdi, rdi
    jns 58b
    push rdi
    sub rsp, 8
    mov edi, '-'
    call .Lsn_put
    add rsp, 8
    pop rdi
    neg rdi
    jmp 58b
60:
    // the terminating NUL: r12 is at most buf + size - 1, inside the buffer, when size > 0
    cmp QWORD PTR [rsp + 32], 0
    je 61f
    test r12, r12
    jz 61f
    mov BYTE PTR [r12], 0
61:
    mov rax, r14
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

// .Lsn_put(edi = byte): one byte of output: stored while there is room, always counted.
.Lsn_put:
    inc r14
    test r13, r13
    jz 62f
    test r12, r12
    jz 62f
    mov BYTE PTR [r12], dil
    inc r12
    dec r13
62:
    ret

// .Lsn_arg() -> rax: the next variable argument. Called with one extra frame (the caller's return
// address and the 8-byte pad, plus .Lsn_arg's own return address) above snprintf's locals.
.Lsn_arg:
    lea r10, [rsp + 24]               // snprintf's locals: rsp at the call site + pad + return address
    mov rax, QWORD PTR [r10 + 24]     // the index
    inc QWORD PTR [r10 + 24]
    cmp rax, 3
    jae 63f
    mov rax, QWORD PTR [r10 + rax * 8]
    ret
63:
    sub rax, 3
    mov rax, QWORD PTR [rbp + 16 + rax * 8]
    ret

// .Lsn_number(rdi = value, esi = base): the unsigned value in that base, lowercase.
.Lsn_number:
    push rbx
    sub rsp, 32
    mov rax, rdi
    mov ecx, esi
    lea rbx, [rsp + 31]
    mov BYTE PTR [rbx], 0
64:
    xor edx, edx
    div rcx
    lea r10, [rip + .Lsn_digits]
    movzx edx, BYTE PTR [r10 + rdx]
    dec rbx
    mov BYTE PTR [rbx], dl
    test rax, rax
    jnz 64b
65:
    movzx edi, BYTE PTR [rbx]
    test edi, edi
    jz 66f
    call .Lsn_put
    inc rbx
    jmp 65b
66:
    add rsp, 32
    pop rbx
    ret
    .size snprintf, . - snprintf

    .section .rodata
.Lsysconf_unknown:
    .asciz "SILICA pc_uefi: sysconf answers -1 for name "
.Ldl_fname:
    .asciz "silica"
.Lsn_null:
    .asciz "(null)"
.Lsn_digits:
    .ascii "0123456789abcdef"

    .data
    .p2align 3
silica_plat_next_key:
    .long 0
    .long 0
    .globl silica_plat_tsc_hz
silica_plat_tsc_hz:
    .quad 1000000000
    .globl silica_plat_tsc_start
silica_plat_tsc_start:
    .quad 0
    .globl silica_plat_epoch_offset_ns
silica_plat_epoch_offset_ns:
    .quad 0

    .bss
    .p2align 3
atexit_count:
    .zero 8
exit_started:
    .zero 8
atexit_fns:
    .zero 8 * 32
    .p2align 4
silica_plat_runs:
    .zero MAX_RUNS * 16
silica_plat_run_count:
    .zero 8
    .globl silica_plat_total_pages
silica_plat_total_pages:
    .zero 8
silica_plat_free_pages:
    .zero 8
silica_plat_free_lists:
    .zero (SMALL_MAX_CLASS + 1) * 8
silica_plat_bump_next:
    .zero (SMALL_MAX_CLASS + 1) * 8
silica_plat_bump_end:
    .zero (SMALL_MAX_CLASS + 1) * 8
    .globl silica_plat_sig_handlers
silica_plat_sig_handlers:
    .zero NSIG * 8
    .globl silica_plat_sig_flags
silica_plat_sig_flags:
    .zero NSIG * 4
    .p2align 3

    .section .tbss, "awT", @nobits
    .p2align 3
silica_plat_keys:
    .zero MAX_KEYS * 8

    .section .note.GNU-stack, "", @progbits
