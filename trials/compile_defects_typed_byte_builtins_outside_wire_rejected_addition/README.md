# compile_defects_typed_byte_builtins_outside_wire_rejected_addition

The typed forms of `byte_at` and `bytes_of` exist only inside the built-in wire modules (compiler/stdlib/wire_*). In user code `b: uint8 <- byte_at(s, 0)` and `bytes_of` of a `List[uint8]` are rejected.

The .golden_fail files were derived by hand from the format of existing goldens (the message text and the offset are expected values, not compiler output): re-derive them from a real compiler run before they are trusted.
