const std = @import("std");
const model = @import("model.zig");
const elf_format = @import("formats/elf.zig");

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

pub fn loadElf(allocator: std.mem.Allocator, source: []const u8) ElfLoadError!Binary {
    return elf_format.load(allocator, source);
}

pub fn loadElfFile(allocator: std.mem.Allocator, path: []const u8) ElfLoadError!Binary {
    return elf_format.loadFile(allocator, path);
}

test "version string is present" {
    try std.testing.expect(version.len > 0);
}
