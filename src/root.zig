const std = @import("std");
const model = @import("model.zig");
const analysis = @import("analysis/analyze.zig");
pub const cli = @import("cli.zig");
const cfg = @import("analysis/cfg.zig");
const ir = @import("analysis/ir.zig");
const importer = @import("import.zig");
const lifter = @import("analysis/lifter.zig");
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
pub const AnalysisResult = analysis.AnalysisResult;
pub const AnalyzeResult = AnalysisResult;
pub const AnalysisFunction = analysis.Function;
pub const AnalyzeFunction = AnalysisFunction;
pub const ImportResult = importer.ImportResult;
pub const ImportFunctionSeed = importer.FunctionSeed;
pub const ImportSeedSource = importer.SeedSource;
pub const ImportedSymbol = importer.ImportedSymbol;
pub const BasicBlock = cfg.BasicBlock;
pub const CallEdge = analysis.CallEdge;
pub const ImportSymbol = analysis.ImportSymbol;
pub const FunctionSource = analysis.FunctionSource;
pub const IrOp = ir.Op;
pub const IrOpcode = ir.Opcode;

pub fn loadElf(allocator: std.mem.Allocator, source: []const u8) ElfLoadError!Binary {
    return elf_format.load(allocator, source);
}

pub fn loadElfFile(allocator: std.mem.Allocator, path: []const u8) ElfLoadError!Binary {
    return elf_format.loadFile(allocator, path);
}

pub fn importBinary(allocator: std.mem.Allocator, binary: *const Binary) std.mem.Allocator.Error!ImportResult {
    return importer.importBinary(allocator, binary);
}

pub fn importElf(allocator: std.mem.Allocator, source: []const u8) ElfLoadError!ImportResult {
    return importer.importElf(allocator, source);
}

pub fn importElfFile(allocator: std.mem.Allocator, path: []const u8) ElfLoadError!ImportResult {
    return importer.importElfFile(allocator, path);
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

pub fn liftRange(
    allocator: std.mem.Allocator,
    binary: *const Binary,
    start_address: u64,
    max_bytes: usize,
) lifter.LiftError![]IrOp {
    return lifter.liftRange(allocator, binary, start_address, max_bytes);
}

pub fn analyze(allocator: std.mem.Allocator, binary: *const Binary) std.mem.Allocator.Error!AnalyzeResult {
    return analysis.analyzeBinary(allocator, binary);
}

test "version string is present" {
    try std.testing.expect(version.len > 0);
}
