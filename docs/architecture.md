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
- `importBinary`, `importElf`, and `importElfFile` for import-stage summaries
- `decodeInstruction` and `disassembleRange` for decoding
- `liftRange` for IR lifting
- `analyze` for CFG/function/call-edge discovery

## Current performance focus

The first performance claim is intentionally narrow: make headless import measurably faster than upstream Ghidra before widening scope.

That phase isolates:

- ELF parsing and owned binary modeling
- initial function seed extraction
- import symbol collection
- a reproducible benchmark harness against upstream `analyzeHeadless`

## References

- Ghidra p-code concepts: https://ghidra.re/ghidra_docs/languages/html/pcodedescription.html
- System V AMD64 ABI: https://refspecs.linuxbase.org/elf/x86_64-abi-0.99.pdf
