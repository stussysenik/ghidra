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

Early bootstrap. The project builds as a Zig package and will grow through parallel workstreams for the loader, decoder, IR/analysis, and CLI.

## Build

```sh
zig build
zig build test
zig build run -- --help
```

## References

- Ghidra p-code operation reference: https://ghidra.re/ghidra_docs/languages/html/pcodedescription.html
- System V AMD64 ABI: https://refspecs.linuxbase.org/elf/x86_64-abi-0.99.pdf
- Zig documentation: https://ziglang.org/documentation/master/

