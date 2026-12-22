// rt_uefi_paging.S: the pack's own page tables (slot 9; target sheet "Memory": "the pack's own 4-level tables,
// built at start over an identity map, replacing the firmware's").
//
// Every address maps to itself, writable, cacheable as the firmware's MTRRs say (PAT entry 0, write-back,
// combined with the MTRRs, which make the firmware's device ranges uncacheable). So that no page spans two
// MTRR memory types, the first 2 MiB use 4 KiB pages (the legacy video range below 1 MiB is uncacheable), the
// rest of the first 64 GiB 2 MiB pages, and 64 GiB to 512 GiB 1 GiB pages.
//
// silica_plat_set_page(addr, present) makes one 4 KiB page below 64 GiB present or not, splitting its 2 MiB
// page into 4 KiB pages the first time: the guard page below main's stack and below every thread's stack, and
// mprotect (PROT_NONE takes pages away; any other protection gives them back). The other cores are told to
// flush their TLBs (vector FLUSH_VECTOR) and are not waited for: a page made present is found by a fresh walk
// anyway, and a page taken away is a guard, whose purpose is only to fault.
//
// Facts (Intel SDM vol. 3A ch. 4.5, 4-level paging; §11.11.9 large pages and MTRRs, to check): entry bits
// P 0, RW 1, PS 7 (in a PDPT or PD entry, a 1 GiB or 2 MiB page); CR3 holds the PML4's address.

    .intel_syntax noprefix

    .set PAGE, 4096
    .set PD_GIB, 64                                   // GiB mapped with 2 MiB pages
    .set P_RW, 0x3
    .set P_RW_PS, 0x83
    .set FLUSH_VECTOR, 0xFD
    .set APIC_ICR_LO, 0x300
    .set APIC_EOI, 0xB0

    .section .text.silica_plat, "ax", @progbits

// silica_plat_paging_init: builds the tables (from the page allocator) and loads CR3.
    .globl silica_plat_paging_init
    .type silica_plat_paging_init, @function
silica_plat_paging_init:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov edi, PAGE
    call silica_plat_page_alloc
    test rax, rax
    jz 9f
    mov r12, rax                                      // PML4
    mov edi, PAGE
    call silica_plat_page_alloc
    test rax, rax
    jz 9f
    mov r13, rax                                      // PDPT, covering 0 .. 512 GiB
    lea rax, [r13 + P_RW]
    mov QWORD PTR [r12], rax
    xor ebx, ebx                                      // the GiB
1:
    cmp ebx, 512
    jae 5f
    mov rax, rbx
    shl rax, 30
    cmp ebx, PD_GIB
    jb 2f
    or rax, P_RW_PS                                   // a 1 GiB page
    mov QWORD PTR [r13 + rbx * 8], rax
    inc ebx
    jmp 1b
2:
    mov r15, rax                                      // the GiB's base
    mov edi, PAGE
    call silica_plat_page_alloc
    test rax, rax
    jz 9f
    mov r14, rax                                      // its PD
    lea rcx, [r14 + P_RW]
    mov QWORD PTR [r13 + rbx * 8], rcx
    xor ecx, ecx
3:
    mov rax, rcx
    shl rax, 21
    add rax, r15
    or rax, P_RW_PS
    mov QWORD PTR [r14 + rcx * 8], rax
    inc ecx
    cmp ecx, 512
    jb 3b
    inc ebx
    jmp 1b
5:
    // the first 2 MiB in 4 KiB pages
    mov rax, QWORD PTR [r13]
    and rax, -PAGE
    mov r14, rax                                      // PD of GiB 0
    mov edi, PAGE
    call silica_plat_page_alloc
    test rax, rax
    jz 9f
    xor ecx, ecx
6:
    mov rdx, rcx
    shl rdx, 12
    or rdx, P_RW
    mov QWORD PTR [rax + rcx * 8], rdx
    inc ecx
    cmp ecx, 512
    jb 6b
    or rax, P_RW
    mov QWORD PTR [r14], rax
    mov QWORD PTR [rip + silica_plat_pml4], r12
    mov QWORD PTR [rip + silica_plat_pdpt], r13
    mov cr3, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
9:
    lea rdi, [rip + .Lno_tables]
    jmp silica_plat_missing
    .size silica_plat_paging_init, . - silica_plat_paging_init

// silica_plat_set_page(rdi = address, esi = 1 present / 0 not) -> eax: 0, or -1 for an address at or above
// 64 GiB or no memory for a page table.
    .globl silica_plat_set_page
    .type silica_plat_set_page, @function
silica_plat_set_page:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov rax, r12
    shr rax, 30
    cmp rax, PD_GIB
    jae 13f
    mov rcx, QWORD PTR [rip + silica_plat_pdpt]
    mov rbx, QWORD PTR [rcx + rax * 8]
    and rbx, -PAGE                                    // the PD
    mov rax, r12
    shr rax, 21
    and eax, 511
    lea rbx, [rbx + rax * 8]                          // the PD entry
    mov rax, QWORD PTR [rbx]
    test eax, 0x80
    jz 11f
    // a 2 MiB page: split it into a page table of 4 KiB pages with its flags
    push rax
    mov edi, PAGE
    call silica_plat_page_alloc
    pop rdx
    test rax, rax
    jz 13f
    mov r8, rdx
    and r8, -0x200000                                 // the 2 MiB page's base
    and edx, 0xFFF
    and edx, ~0x80                                    // its flags, without PS
    xor ecx, ecx
10:
    mov r9, rcx
    shl r9, 12
    add r9, r8
    or r9, rdx
    mov QWORD PTR [rax + rcx * 8], r9
    inc ecx
    cmp ecx, 512
    jb 10b
    or rax, P_RW
    mov QWORD PTR [rbx], rax
11:
    mov rax, QWORD PTR [rbx]
    and rax, -PAGE                                    // the PT
    mov rcx, r12
    shr rcx, 12
    and ecx, 511
    lea rax, [rax + rcx * 8]
    mov rdx, QWORD PTR [rax]
    and rdx, ~1
    or edx, r13d
    mov QWORD PTR [rax], rdx
    invlpg [r12]
    // the other cores: flush, not waited for
    cmp QWORD PTR [rip + silica_plat_ncpu], 1
    jbe 12f
    mov rax, QWORD PTR [rip + silica_plat_apic]
    test rax, rax
    jz 12f
14:
    test DWORD PTR [rax + APIC_ICR_LO], 0x1000
    jnz 14b
    mov DWORD PTR [rax + APIC_ICR_LO], 0xC0000 | FLUSH_VECTOR   // all but this core
12:
    xor eax, eax
    pop r13
    pop r12
    pop rbx
    ret
13:
    mov eax, -1
    pop r13
    pop r12
    pop rbx
    ret
    .size silica_plat_set_page, . - silica_plat_set_page

// silica_plat_map_uncached(rdi = base, rsi = size): makes [base, base + size) strong uncacheable (PCD and PWT
// set: PAT entry 3, UC by default, which overrides the MTRRs; decision D-Q2 for device memory), for the device
// windows found at start. Below 64 GiB the 2 MiB pages (or the 4 KiB pages of a split one) of the range are
// marked; from 64 GiB to 512 GiB the 1 GiB pages; above 512 GiB, where no table maps anything yet, a new PDPT
// of uncacheable 1 GiB pages is made for each 512 GiB the range touches. Called at start, before the other
// cores run, so only this core's TLB is flushed. Returns eax 0, or -1 for no memory for a table.
    .set UC_BITS, 0x18
    .globl silica_plat_map_uncached
    .type silica_plat_map_uncached, @function
silica_plat_map_uncached:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    and r12, -PAGE                                    // the address
    lea r13, [rdi + rsi]                              // the end
20:
    cmp r12, r13
    jae 29f
    mov rax, r12
    shr rax, 39
    jnz 25f                                           // above 512 GiB
    mov rax, r12
    shr rax, 30
    mov rcx, QWORD PTR [rip + silica_plat_pdpt]
    lea rbx, [rcx + rax * 8]                          // the PDPT entry
    cmp rax, PD_GIB
    jb 21f
    or QWORD PTR [rbx], UC_BITS                       // a 1 GiB page
    mov rax, 0x40000000
    jmp 28f
21:
    mov rbx, QWORD PTR [rbx]
    and rbx, -PAGE                                    // the PD
    mov rax, r12
    shr rax, 21
    and eax, 511
    lea rbx, [rbx + rax * 8]                          // the PD entry
    test QWORD PTR [rbx], 0x80
    jz 22f
    or QWORD PTR [rbx], UC_BITS                       // a 2 MiB page
    mov rax, 0x200000
    jmp 28f
22:
    mov rbx, QWORD PTR [rbx]
    and rbx, -PAGE                                    // the PT
    mov rax, r12
    shr rax, 12
    and eax, 511
    or QWORD PTR [rbx + rax * 8], UC_BITS             // a 4 KiB page
    mov rax, PAGE
    jmp 28f
25:
    // above 512 GiB: the PML4 entry, made the first time with uncacheable 1 GiB pages
    mov r14, QWORD PTR [rip + silica_plat_pml4]
    and eax, 511
    lea r14, [r14 + rax * 8]
    test QWORD PTR [r14], 1
    jnz 27f
    mov edi, PAGE
    call silica_plat_page_alloc
    test rax, rax
    jz 30f
    mov rdx, r12
    shr rdx, 39
    shl rdx, 39                                       // the 512 GiB's base
    xor ecx, ecx
26:
    mov r8, rcx
    shl r8, 30
    add r8, rdx
    or r8, P_RW_PS | UC_BITS
    mov QWORD PTR [rax + rcx * 8], r8
    inc ecx
    cmp ecx, 512
    jb 26b
    or rax, P_RW
    mov QWORD PTR [r14], rax
27:
    movabs rax, 0x8000000000
28:
    // to the next page of the size just marked
    mov rcx, rax
    dec rcx
    or r12, rcx
    inc r12
    jmp 20b
29:
    mov rax, cr3
    mov cr3, rax
    xor eax, eax
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
30:
    mov eax, -1
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
    .size silica_plat_map_uncached, . - silica_plat_map_uncached

// The flush interrupt: reload CR3 (the whole TLB but global pages, which the pack does not use).
    .globl silica_plat_isr_flush
    .type silica_plat_isr_flush, @function
silica_plat_isr_flush:
    push rax
    mov rax, cr3
    mov cr3, rax
    mov rax, QWORD PTR [rip + silica_plat_apic]
    mov DWORD PTR [rax + APIC_EOI], 0
    pop rax
    iretq
    .size silica_plat_isr_flush, . - silica_plat_isr_flush

// mprotect(addr, len, prot): PROT_NONE (0) takes the pages away, anything else gives them back.
    .globl mprotect_unlocked
    .type mprotect_unlocked, @function
mprotect_unlocked:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    and rbx, -PAGE
    lea r12, [rdi + rsi + PAGE - 1]
    and r12, -PAGE
    xor r13d, r13d
    test edx, edx
    setnz r13b
15:
    cmp rbx, r12
    jae 16f
    mov rdi, rbx
    mov esi, r13d
    call silica_plat_set_page
    add rbx, PAGE
    jmp 15b
16:
    xor eax, eax
    pop r13
    pop r12
    pop rbx
    ret
    .size mprotect_unlocked, . - mprotect_unlocked

    .section .rodata
.Lno_tables:
    .asciz "no memory for the page tables"

    .data
    .p2align 3
silica_plat_pml4:
    .quad 0
silica_plat_pdpt:
    .quad 0

    .section .note.GNU-stack, "", @progbits
