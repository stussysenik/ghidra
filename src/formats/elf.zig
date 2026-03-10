const std = @import("std");
const elf = std.elf;

const model = @import("../model.zig");

pub const LoadError = error{
    InvalidMagic,
    UnsupportedClass,
    UnsupportedEndian,
    UnsupportedMachine,
    UnsupportedType,
    TruncatedFile,
    InvalidStringTable,
    InvalidSectionTable,
    InvalidProgramTable,
    InvalidSymbolTable,
} || std.fs.File.OpenError || std.fs.File.ReadError || std.mem.Allocator.Error;

pub fn load(allocator: std.mem.Allocator, source: []const u8) LoadError!model.Binary {
    const owned = try allocator.dupe(u8, source);
    errdefer allocator.free(owned);

    var binary = try parseOwnedImage(allocator, owned);
    binary.allocator = allocator;
    return binary;
}

pub fn loadFile(allocator: std.mem.Allocator, path: []const u8) LoadError!model.Binary {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();

    const stat = try file.stat();
    const max_bytes = std.math.cast(usize, stat.size) orelse return error.TruncatedFile;
    const bytes = try file.readToEndAlloc(allocator, max_bytes);
    errdefer allocator.free(bytes);

    var binary = try parseOwnedImage(allocator, bytes);
    binary.allocator = allocator;
    return binary;
}

fn parseOwnedImage(allocator: std.mem.Allocator, image: []u8) LoadError!model.Binary {
    if (image.len < @sizeOf(elf.Elf64_Ehdr)) return error.TruncatedFile;

    const header: *align(1) const elf.Elf64_Ehdr = @ptrCast(image.ptr);
    if (!std.mem.eql(u8, header.e_ident[0..elf.MAGIC.len], elf.MAGIC)) return error.InvalidMagic;
    if (header.e_ident[elf.EI_CLASS] != elf.ELFCLASS64) return error.UnsupportedClass;
    if (header.e_ident[elf.EI_DATA] != elf.ELFDATA2LSB) return error.UnsupportedEndian;
    if (header.e_machine != .X86_64) return error.UnsupportedMachine;

    const binary_type: model.BinaryType = switch (header.e_type) {
        .EXEC => .executable,
        .DYN => .shared_object,
        .REL => .relocatable,
        else => return error.UnsupportedType,
    };

    const section_headers = try readSectionHeaders(image, header.*);
    const section_name_table = try readSectionNameTable(image, header.*, section_headers);

    var sections = std.array_list.Managed(model.Section).init(allocator);
    errdefer sections.deinit();
    try sections.ensureTotalCapacity(section_headers.len);

    var segments = std.array_list.Managed(model.Segment).init(allocator);
    errdefer segments.deinit();
    try segments.ensureTotalCapacity(countLoadableSegments(header.*, image));

    var symbols = std.array_list.Managed(model.Symbol).init(allocator);
    errdefer symbols.deinit();
    try symbols.ensureTotalCapacity(estimateSymbolCapacity(section_headers));

    try parseSections(&sections, image, section_headers, section_name_table);
    try parseSegments(&segments, image, header.*);
    try parseSymbols(&symbols, image, section_headers);

    return .{
        .allocator = allocator,
        .format = .elf64_x86_64_little,
        .binary_type = binary_type,
        .entry_point = header.e_entry,
        .image = image,
        .sections = try sections.toOwnedSlice(),
        .segments = try segments.toOwnedSlice(),
        .symbols = try symbols.toOwnedSlice(),
    };
}

fn countLoadableSegments(header: elf.Elf64_Ehdr, image: []const u8) usize {
    if (header.e_phnum == 0) return 0;
    const segment_size = @sizeOf(elf.Elf64_Phdr);
    const start: usize = header.e_phoff;
    const total = std.math.mul(usize, @intCast(header.e_phnum), segment_size) catch return 0;
    const end = std.math.add(usize, start, total) catch return 0;
    if (end > image.len) return 0;

    const headers = @as([*]align(1) const elf.Elf64_Phdr, @ptrCast(image.ptr + start))[0..header.e_phnum];
    var count: usize = 0;
    for (headers) |segment| {
        if (segment.p_type == elf.PT_LOAD) count += 1;
    }
    return count;
}

fn estimateSymbolCapacity(section_headers: []align(1) const elf.Elf64_Shdr) usize {
    var total: usize = 0;
    for (section_headers) |section_header| {
        switch (section_header.sh_type) {
            elf.SHT_SYMTAB, elf.SHT_DYNSYM => {},
            else => continue,
        }
        if (section_header.sh_entsize == 0 or section_header.sh_size < section_header.sh_entsize) continue;

        const entry_count = std.math.divFloor(u64, section_header.sh_size, section_header.sh_entsize) catch 0;
        const usable_count = entry_count -| 1;
        total = std.math.add(usize, total, @intCast(usable_count)) catch return total;
    }
    return total;
}

fn parseSections(
    sections: *std.array_list.Managed(model.Section),
    image: []const u8,
    section_headers: []align(1) const elf.Elf64_Shdr,
    section_name_table: []const u8,
) LoadError!void {
    for (section_headers) |section_header| {
        const name = try stringAt(section_name_table, section_header.sh_name);
        try sections.append(.{
            .name = name,
            .address = section_header.sh_addr,
            .offset = section_header.sh_offset,
            .size = section_header.sh_size,
            .entry_size = section_header.sh_entsize,
            .kind = classifySection(section_header),
            .flags = section_header.sh_flags,
        });

        const end = std.math.add(u64, section_header.sh_offset, section_header.sh_size) catch return error.TruncatedFile;
        if (section_header.sh_type != elf.SHT_NOBITS and end > image.len) return error.TruncatedFile;
    }
}

fn parseSegments(
    segments: *std.array_list.Managed(model.Segment),
    image: []const u8,
    header: elf.Elf64_Ehdr,
) LoadError!void {
    if (header.e_phnum == 0) return;
    const segment_size = @sizeOf(elf.Elf64_Phdr);
    const start: usize = header.e_phoff;
    const total = std.math.mul(usize, @intCast(header.e_phnum), segment_size) catch return error.InvalidProgramTable;
    const end = std.math.add(usize, start, total) catch return error.InvalidProgramTable;
    if (end > image.len) return error.InvalidProgramTable;

    const headers = @as([*]align(1) const elf.Elf64_Phdr, @ptrCast(image.ptr + start))[0..header.e_phnum];
    for (headers) |segment| {
        if (segment.p_type != elf.PT_LOAD) continue;
        try segments.append(.{
            .virtual_address = segment.p_vaddr,
            .offset = segment.p_offset,
            .file_size = segment.p_filesz,
            .memory_size = segment.p_memsz,
            .permissions = .{
                .execute = segment.p_flags & 0x1 != 0,
                .write = segment.p_flags & 0x2 != 0,
                .read = segment.p_flags & 0x4 != 0,
            },
        });
    }
}

fn parseSymbols(
    symbols: *std.array_list.Managed(model.Symbol),
    image: []const u8,
    section_headers: []align(1) const elf.Elf64_Shdr,
) LoadError!void {
    for (section_headers) |section_header| {
        switch (section_header.sh_type) {
            elf.SHT_SYMTAB, elf.SHT_DYNSYM => {},
            else => continue,
        }

        if (section_header.sh_entsize == 0) continue;
        if (section_header.sh_link >= section_headers.len) return error.InvalidSymbolTable;

        const string_table_section = section_headers[section_header.sh_link];
        const string_table = try readSectionData(image, string_table_section);
        const symbol_bytes = try readSectionData(image, section_header);
        if (symbol_bytes.len % @sizeOf(elf.Elf64_Sym) != 0) return error.InvalidSymbolTable;

        const entries = @divExact(symbol_bytes.len, @sizeOf(elf.Elf64_Sym));
        const slice = @as([*]align(1) const elf.Elf64_Sym, @ptrCast(symbol_bytes.ptr))[0..entries];
        for (slice, 0..) |entry, index| {
            if (index == 0) continue;
            const name = try stringAt(string_table, entry.st_name);
            if (name.len == 0) continue;

            const binding_raw = entry.st_info >> 4;
            const type_raw = entry.st_info & 0xf;
            try symbols.append(.{
                .name = name,
                .address = entry.st_value,
                .size = entry.st_size,
                .binding = classifyBinding(binding_raw),
                .kind = classifySymbol(type_raw),
                .section_index = entry.st_shndx,
            });
        }
    }
}

fn readSectionHeaders(image: []const u8, header: elf.Elf64_Ehdr) LoadError![]align(1) const elf.Elf64_Shdr {
    if (header.e_shnum == 0) return &[0]elf.Elf64_Shdr{};
    const section_size = @sizeOf(elf.Elf64_Shdr);
    const start: usize = header.e_shoff;
    const total = std.math.mul(usize, @intCast(header.e_shnum), section_size) catch return error.InvalidSectionTable;
    const end = std.math.add(usize, start, total) catch return error.InvalidSectionTable;
    if (end > image.len) return error.InvalidSectionTable;

    return @as([*]align(1) const elf.Elf64_Shdr, @ptrCast(image.ptr + start))[0..header.e_shnum];
}

fn readSectionNameTable(
    image: []const u8,
    header: elf.Elf64_Ehdr,
    section_headers: []align(1) const elf.Elf64_Shdr,
) LoadError![]const u8 {
    if (section_headers.len == 0) return &[0]u8{};
    if (header.e_shstrndx >= section_headers.len) return error.InvalidStringTable;
    return readSectionData(image, section_headers[header.e_shstrndx]);
}

fn readSectionData(image: []const u8, section: elf.Elf64_Shdr) LoadError![]const u8 {
    if (section.sh_type == elf.SHT_NOBITS) return &[0]u8{};
    const start: usize = section.sh_offset;
    const end = std.math.add(usize, start, @intCast(section.sh_size)) catch return error.TruncatedFile;
    if (end > image.len) return error.TruncatedFile;
    return image[start..end];
}

fn stringAt(table: []const u8, offset: u32) LoadError![]const u8 {
    if (offset >= table.len) return error.InvalidStringTable;
    const tail = table[offset..];
    const zero = std.mem.indexOfScalar(u8, tail, 0) orelse return error.InvalidStringTable;
    return tail[0..zero];
}

fn classifySection(section: elf.Elf64_Shdr) model.SectionKind {
    if (section.sh_flags & elf.SHF_EXECINSTR != 0) return .code;

    return switch (section.sh_type) {
        elf.SHT_PROGBITS => .data,
        elf.SHT_NOBITS => .bss,
        elf.SHT_STRTAB => .string_table,
        elf.SHT_SYMTAB, elf.SHT_DYNSYM => .symbol_table,
        elf.SHT_RELA, elf.SHT_REL => .relocation,
        elf.SHT_NOTE => .notes,
        elf.SHT_DYNAMIC => .dynamic,
        else => .unknown,
    };
}

fn classifyBinding(binding: u8) model.SymbolBinding {
    return switch (binding) {
        elf.STB_LOCAL => .local,
        elf.STB_GLOBAL => .global,
        elf.STB_WEAK => .weak,
        else => .other,
    };
}

fn classifySymbol(symbol_type: u8) model.SymbolKind {
    return switch (symbol_type) {
        elf.STT_NOTYPE => .notype,
        elf.STT_OBJECT => .object,
        elf.STT_FUNC => .function,
        elf.STT_SECTION => .section,
        elf.STT_FILE => .file,
        elf.STT_COMMON => .common,
        elf.STT_TLS => .tls,
        else => .other,
    };
}

test "rejects invalid magic" {
    var bytes: [@sizeOf(elf.Elf64_Ehdr)]u8 = [_]u8{0} ** @sizeOf(elf.Elf64_Ehdr);
    try std.testing.expectError(error.InvalidMagic, load(std.testing.allocator, &bytes));
}
