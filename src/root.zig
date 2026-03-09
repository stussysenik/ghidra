const std = @import("std");
const model = @import("model.zig");
const elf_format = @import("formats/elf.zig");
const x86_decoder = @import("arch/x86_64/decoder.zig");
const x86_instruction = @import("arch/x86_64/instruction.zig");

pub const version = "0.1.0-dev";
pub const Binary = model.Binary;
pub const BinaryFormat = model.BinaryFormat;
pub const BinaryType = model.BinaryType;
pub const Section = model.Section;
pub const SectionKind = model.SectionKind;
pub const Segment = model.Segment;
pub const Symbol = model.Symbol;
pub const SymbolBinding = model.SymbolBinding;
pub const SymbolKind = model.SymbolKind;
pub const ElfLoadError = elf_format.LoadError;
pub const DecodeError = x86_decoder.DecodeError;
pub const DisassembleError = x86_decoder.DisassembleError;
pub const Instruction = x86_instruction.Instruction;
pub const Operand = x86_instruction.Operand;
pub const Register = x86_instruction.Register;
pub const Mnemonic = x86_instruction.Mnemonic;
pub const Width = x86_instruction.Width;

pub fn loadElf(allocator: std.mem.Allocator, source: []const u8) ElfLoadError!Binary {
    return elf_format.load(allocator, source);
}

pub fn loadElfFile(allocator: std.mem.Allocator, path: []const u8) ElfLoadError!Binary {
    return elf_format.loadFile(allocator, path);
}

pub fn decodeInstruction(bytes: []const u8, address: u64) DecodeError!Instruction {
    return x86_decoder.decodeInstruction(bytes, address);
}

pub fn disassembleRange(
    allocator: std.mem.Allocator,
    binary: *const Binary,
    start_address: u64,
    max_bytes: usize,
) DisassembleError![]Instruction {
    return x86_decoder.disassembleRange(allocator, binary, start_address, max_bytes);
}

test "version string is present" {
    try std.testing.expect(version.len > 0);
}
