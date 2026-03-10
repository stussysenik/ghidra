# ghidra-zig

`ghidra-zig` is an experimental Zig port direction for Ghidra ideas, focused on a fast, lean native reverse-engineering core.

This is not a line-for-line port of upstream Ghidra and it is not an argument that Ghidra is bad software. Ghidra is a mature, high-value reverse-engineering platform. This project exists as an experimental Zig-driven direction for the parts of the stack where a native implementation can be materially faster, leaner, easier to embed, and easier to ship.

The first milestone targets `x86-64 ELF` and focuses on:

- ELF loading
- x86-64 disassembly
- IR lifting inspired by p-code concepts
- CFG and function discovery
- A CLI plus reusable library API

This repository is intentionally narrower than upstream Ghidra. The goal is to prove that a Zig-based core can be fast, lean, explicit, and operationally simple before worrying about full platform parity.

## Intention

The purpose of this rewrite is to build the part of the reverse-engineering stack where a native systems language is a real advantage:

- parsing and owning binary data with allocator-explicit APIs
- decoding instructions and lifting them into an IR without hidden runtime cost
- exposing the result as both a CLI and a reusable library
- keeping the core portable, scriptable, and easy to distribute as a native tool

In other words, the intent is not "rewrite Ghidra because Zig is newer". The intent is "use Zig to prove a fast, lean, native RE core where control, packaging, and systems-level correctness improve in ways that matter."

## Why Zig

Zig is a good fit for this project because it gives the reverse-engineering core properties that are hard to treat as second-order concerns:

- explicit allocation and ownership, which matters for loaders, disassemblers, IR pipelines, and long-running analysis
- predictable low-level data layout and direct control over bytes, structs, and calling conventions
- strong C interop for future ISA support, decoders, binary utilities, and OS integration
- a built-in build system and cross-compilation story for shipping native tooling without a large runtime dependency chain
- small operational surface area for embedding the core in other tools or distributing it as a single native binary
- a practical path toward a faster and leaner analysis core than a JVM-centered deployment model

That makes Zig more than a stylistic change here. It is part of the product direction: native-first, dependency-light, allocator-aware reverse-engineering infrastructure with a strong bias toward being fast and lean.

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
