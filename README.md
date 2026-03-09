# ghidra-zig

`ghidra-zig` is a greenfield reverse-engineering core written in Zig.

The first milestone targets `x86-64 ELF` and focuses on:

- ELF loading
- x86-64 disassembly
- IR lifting inspired by p-code concepts
- CFG and function discovery
- A CLI plus reusable library API

This repository is intentionally narrower than upstream Ghidra. The goal is a credible native analysis core first, then broader platform features later.

## Status

Usable first milestone.

Implemented today:

- `x86-64 ELF` loader with sections, symbols, and loadable segments
- x86-64 decoder for a useful core instruction subset
- IR lifting for decoded instructions
- basic block discovery, function discovery, and direct call-edge analysis
- CLI commands for `inspect`, `disasm`, `lift`, and `analyze`
- integration tests against a real ELF fixture

## Build

```sh
zig build
zig build test
zig build run -- --help
```

## CLI

```sh
zig build run -- inspect ./sample.elf
zig build run -- disasm ./sample.elf --function caller
zig build run -- lift ./sample.elf --function caller
zig build run -- analyze ./sample.elf --json
```

## References

- Ghidra p-code operation reference: https://ghidra.re/ghidra_docs/languages/html/pcodedescription.html
- System V AMD64 ABI: https://refspecs.linuxbase.org/elf/x86_64-abi-0.99.pdf
- Zig documentation: https://ziglang.org/documentation/master/
