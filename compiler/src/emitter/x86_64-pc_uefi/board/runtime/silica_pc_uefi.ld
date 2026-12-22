/* silica_pc_uefi.ld: link a Silica program as a static position-independent ELF executable that
   `objcopy --target efi-app-x86_64` turns into a UEFI application (target sheet, decision D-Q3; the
   section plan of gnu-efi's elf_x86_64_efi.lds).

   - Everything objcopy keeps lives in .text, .data, .rela and .reloc. Read-only data, .bss and the
     init array go into .data, so the PE image has one writable data section the start code may
     relocate in place and that the loader zero-fills where the ELF file has zeros.
   - .tdata and .tbss form the TLS segment. .tdata is aligned to 64 so the segment's alignment is 64,
     which rt_uefi_start.S assumes when it builds the thread-local block. .tbss takes no file space;
     its size is known from __tbss_end. .tdata's bytes are copied out of the image, so it is kept.
   - ImageBase is 0: every address in the image is an offset from wherever the firmware loads it. */

OUTPUT_FORMAT("elf64-x86-64")
OUTPUT_ARCH(i386:x86-64)
ENTRY(efi_main)

SECTIONS
{
  . = 0;
  ImageBase = .;
  .hash : { *(.hash) }
  .gnu.hash : { *(.gnu.hash) }

  . = ALIGN(4096);
  .text : {
    _text = .;
    /* the pack's own code: the timer never preempts a thread inside it (rt_uefi_thread.S) */
    __plat_text_start = .;
    *(.text.silica_plat)
    __plat_text_end = .;
    *(.text .text.*)
    _etext = .;
  }

  . = ALIGN(4096);
  .reloc : { *(.reloc) }

  . = ALIGN(4096);
  .data : {
    _data = .;
    *(.rodata .rodata.*)
    *(.data.rel.ro .data.rel.ro.*)
    *(.data .data.*)
    *(.got .got.plt)
    . = ALIGN(8);
    __init_array_start = .;
    KEEP(*(.init_array .init_array.*))
    __init_array_end = .;
    . = ALIGN(16);
    *(.bss .bss.*)
    *(COMMON)
    . = ALIGN(16);
    _edata = .;
  }

  . = ALIGN(64);
  .tdata : ALIGN(64) {
    __tdata_start = .;
    *(.tdata .tdata.*)
    __tdata_end = .;
  }
  .tbss : {
    *(.tbss .tbss.*)
    . = ALIGN(8);
    __tbss_end = .;
  }
  . = __tdata_end;

  . = ALIGN(4096);
  .dynamic : { *(.dynamic) }

  . = ALIGN(4096);
  .rela : {
    __rela_start = .;
    *(.rela.dyn) *(.rela.data*) *(.rela.got) *(.rela.init_array) *(.rela.*)
    __rela_end = .;
  }

  . = ALIGN(4096);
  .dynsym : { *(.dynsym) }
  . = ALIGN(4096);
  .dynstr : { *(.dynstr) }

  /DISCARD/ : {
    *(.note.GNU-stack) *(.comment) *(.note.gnu.property) *(.eh_frame) *(.interp)
  }
}
