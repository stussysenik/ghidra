const std = @import("std");

pub const BinaryFormat = enum {
    elf64_x86_64_little,
};

pub const BinaryType = enum {
    executable,
    shared_object,
    relocatable,
};

pub const SectionKind = enum {
    code,
    data,
    bss,
    string_table,
    symbol_table,
    relocation,
    notes,
    dynamic,
    unknown,
};

pub const SymbolBinding = enum {
    local,
    global,
    weak,
    other,
};

pub const SymbolKind = enum {
    notype,
    object,
    function,
    section,
    file,
    common,
    tls,
    other,
};

pub const SegmentPermissions = packed struct(u3) {
    execute: bool,
    write: bool,
    read: bool,
};

pub const Segment = struct {
    virtual_address: u64,
    offset: u64,
    file_size: u64,
    memory_size: u64,
    permissions: SegmentPermissions,
};

pub const Section = struct {
    name: []const u8,
    address: u64,
    offset: u64,
    size: u64,
    entry_size: u64,
    kind: SectionKind,
    flags: u64,

    pub fn containsAddress(self: Section, address: u64) bool {
        return address >= self.address and address < self.address + self.size;
    }
};

pub const Symbol = struct {
    name: []const u8,
    address: u64,
    size: u64,
    binding: SymbolBinding,
    kind: SymbolKind,
    section_index: u16,
};

pub const Binary = struct {
    allocator: std.mem.Allocator,
    format: BinaryFormat,
    binary_type: BinaryType,
    entry_point: u64,
    image: []u8,
    sections: []Section,
    segments: []Segment,
    symbols: []Symbol,

    pub fn deinit(self: *Binary) void {
        self.allocator.free(self.sections);
        self.allocator.free(self.segments);
        self.allocator.free(self.symbols);
        self.allocator.free(self.image);
        self.* = undefined;
    }

    pub fn sectionByName(self: *const Binary, name: []const u8) ?Section {
        for (self.sections) |section| {
            if (std.mem.eql(u8, section.name, name)) return section;
        }
        return null;
    }

    pub fn symbolByName(self: *const Binary, name: []const u8) ?Symbol {
        for (self.symbols) |symbol| {
            if (std.mem.eql(u8, symbol.name, name)) return symbol;
        }
        return null;
    }

    pub fn imageOffsetForAddress(self: *const Binary, address: u64) ?usize {
        for (self.segments) |segment| {
            if (address < segment.virtual_address) continue;
            const relative = address - segment.virtual_address;
            if (relative >= segment.file_size) continue;
            const offset = segment.offset + relative;
            if (offset > self.image.len) continue;
            return @intCast(offset);
        }

        for (self.sections) |section| {
            if (!section.containsAddress(address)) continue;
            const relative = address - section.address;
            if (relative >= section.size) continue;
            const offset = section.offset + relative;
            if (offset > self.image.len) continue;
            return @intCast(offset);
        }

        return null;
    }

    pub fn virtualSliceAt(self: *const Binary, address: u64, length: usize) ![]const u8 {
        const offset = self.imageOffsetForAddress(address) orelse return error.AddressNotMapped;
        const end = try std.math.add(usize, offset, length);
        if (end > self.image.len) return error.TruncatedMappedRange;
        return self.image[offset..end];
    }
};

