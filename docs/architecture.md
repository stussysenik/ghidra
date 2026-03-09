# Architecture Notes

## V1 target

The first meaningful milestone is a native `x86-64 ELF` reverse-engineering core with a CLI and reusable Zig API.

## Subsystems

- `formats`: binary loading and file-format parsing
- `arch`: architecture-specific decoding and semantics
- `analysis`: IR, CFG, function discovery, and analysis passes
- `cli`: command parsing and presentation

## Current API surface

- `loadElf` and `loadElfFile` for ELF parsing
- `decodeInstruction` and `disassembleRange` for decoding
- `liftRange` for IR lifting
- `analyze` for CFG/function/call-edge discovery

## References

- Ghidra p-code concepts: https://ghidra.re/ghidra_docs/languages/html/pcodedescription.html
- System V AMD64 ABI: https://refspecs.linuxbase.org/elf/x86_64-abi-0.99.pdf
