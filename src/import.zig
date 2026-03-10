const std = @import("std");

const elf_format = @import("formats/elf.zig");
const model = @import("model.zig");

pub const SeedSource = enum {
    entry_point,
    function_symbol,
};

pub const FunctionSeed = struct {
    entry_address: u64,
    source: SeedSource,
    name: ?[]u8,
};

pub const ImportedSymbol = struct {
    name: []u8,
    address: u64,
    binding: model.SymbolBinding,
    kind: model.SymbolKind,
};

pub const ImportResult = struct {
    allocator: std.mem.Allocator,
    format: model.BinaryFormat,
    binary_type: model.BinaryType,
    entry_point: u64,
    section_count: usize,
    segment_count: usize,
    symbol_count: usize,
    function_seeds: []FunctionSeed,
    imports: []ImportedSymbol,

    pub fn deinit(self: *ImportResult) void {
        for (self.function_seeds) |seed| {
            if (seed.name) |name| self.allocator.free(name);
        }
        for (self.imports) |item| {
            self.allocator.free(item.name);
        }
        self.allocator.free(self.function_seeds);
        self.allocator.free(self.imports);
        self.* = undefined;
    }
};

pub fn importElf(allocator: std.mem.Allocator, source: []const u8) elf_format.LoadError!ImportResult {
    var binary = try elf_format.load(allocator, source);
    defer binary.deinit();

    return importBinary(allocator, &binary);
}

pub fn importElfFile(allocator: std.mem.Allocator, path: []const u8) elf_format.LoadError!ImportResult {
    var binary = try elf_format.loadFile(allocator, path);
    defer binary.deinit();

    return importBinary(allocator, &binary);
}

pub fn importBinary(allocator: std.mem.Allocator, binary: *const model.Binary) std.mem.Allocator.Error!ImportResult {
    var seeds = std.array_list.Managed(FunctionSeed).init(allocator);
    errdefer deinitSeeds(allocator, &seeds);

    var imports = std.array_list.Managed(ImportedSymbol).init(allocator);
    errdefer deinitImports(allocator, &imports);

    const seed_capacity = binary.symbols.len + @as(usize, @intFromBool(binary.entry_point != 0));
    try seeds.ensureTotalCapacity(seed_capacity);
    try imports.ensureTotalCapacity(binary.symbols.len);

    var seed_index = std.AutoHashMap(u64, usize).init(allocator);
    defer seed_index.deinit();

    var import_names = std.StringHashMap(void).init(allocator);
    defer import_names.deinit();

    if (binary.entry_point != 0 and binary.imageOffsetForAddress(binary.entry_point) != null) {
        try appendSeed(allocator, &seeds, &seed_index, binary.entry_point, .entry_point, null);
    }

    for (binary.symbols) |symbol| {
        if (symbol.kind == .function and symbol.address != 0 and binary.imageOffsetForAddress(symbol.address) != null) {
            try appendSeed(allocator, &seeds, &seed_index, symbol.address, .function_symbol, symbol.name);
        }

        if (symbol.section_index != 0) continue;
        if (symbol.binding == .local) continue;
        if (symbol.name.len == 0) continue;
        if (import_names.contains(symbol.name)) continue;

        try import_names.put(symbol.name, {});
        try imports.append(.{
            .name = try allocator.dupe(u8, symbol.name),
            .address = symbol.address,
            .binding = symbol.binding,
            .kind = symbol.kind,
        });
    }

    const owned_seeds = try seeds.toOwnedSlice();
    errdefer freeOwnedSeeds(allocator, owned_seeds);
    sortSeeds(owned_seeds);

    const owned_imports = try imports.toOwnedSlice();
    errdefer freeOwnedImports(allocator, owned_imports);
    sortImports(owned_imports);

    return .{
        .allocator = allocator,
        .format = binary.format,
        .binary_type = binary.binary_type,
        .entry_point = binary.entry_point,
        .section_count = binary.sections.len,
        .segment_count = binary.segments.len,
        .symbol_count = binary.symbols.len,
        .function_seeds = owned_seeds,
        .imports = owned_imports,
    };
}

fn appendSeed(
    allocator: std.mem.Allocator,
    seeds: *std.array_list.Managed(FunctionSeed),
    seed_index: *std.AutoHashMap(u64, usize),
    address: u64,
    source: SeedSource,
    name: ?[]const u8,
) std.mem.Allocator.Error!void {
    if (seed_index.get(address)) |index| {
        const existing = &seeds.items[index];
        if (source == .entry_point) {
            existing.source = .entry_point;
        }
        if (existing.name == null and name != null and name.?.len != 0) {
            existing.name = try allocator.dupe(u8, name.?);
        }
        return;
    }

    var owned_name: ?[]u8 = null;
    errdefer if (owned_name) |item| allocator.free(item);

    if (name) |value| {
        if (value.len != 0) {
            owned_name = try allocator.dupe(u8, value);
        }
    }

    const new_index = seeds.items.len;
    try seeds.append(.{
        .entry_address = address,
        .source = source,
        .name = owned_name,
    });
    try seed_index.put(address, new_index);
}

fn sortSeeds(items: []FunctionSeed) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j = i;
        while (j > 0 and lessSeed(items[j], items[j - 1])) : (j -= 1) {
            std.mem.swap(FunctionSeed, &items[j - 1], &items[j]);
        }
    }
}

fn lessSeed(left: FunctionSeed, right: FunctionSeed) bool {
    if (left.entry_address != right.entry_address) return left.entry_address < right.entry_address;
    return @intFromEnum(left.source) < @intFromEnum(right.source);
}

fn sortImports(items: []ImportedSymbol) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j = i;
        while (j > 0 and lessImport(items[j], items[j - 1])) : (j -= 1) {
            std.mem.swap(ImportedSymbol, &items[j - 1], &items[j]);
        }
    }
}

fn lessImport(left: ImportedSymbol, right: ImportedSymbol) bool {
    if (left.address != right.address) return left.address < right.address;
    return std.mem.order(u8, left.name, right.name) == .lt;
}

fn deinitSeeds(allocator: std.mem.Allocator, seeds: *std.array_list.Managed(FunctionSeed)) void {
    for (seeds.items) |seed| {
        if (seed.name) |name| allocator.free(name);
    }
    seeds.deinit();
}

fn deinitImports(allocator: std.mem.Allocator, imports: *std.array_list.Managed(ImportedSymbol)) void {
    for (imports.items) |item| {
        allocator.free(item.name);
    }
    imports.deinit();
}

fn freeOwnedSeeds(allocator: std.mem.Allocator, seeds: []FunctionSeed) void {
    for (seeds) |seed| {
        if (seed.name) |name| allocator.free(name);
    }
    allocator.free(seeds);
}

fn freeOwnedImports(allocator: std.mem.Allocator, imports: []ImportedSymbol) void {
    for (imports) |item| {
        allocator.free(item.name);
    }
    allocator.free(imports);
}
