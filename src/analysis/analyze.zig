const std = @import("std");

const cfg = @import("cfg.zig");
const decoder = @import("../arch/x86_64/decoder.zig");
const instruction = @import("../arch/x86_64/instruction.zig");
const ir = @import("ir.zig");
const lifter = @import("lifter.zig");
const model = @import("../model.zig");

pub const FunctionSource = enum {
    entry_point,
    symbol,
    recursive_call,
};

pub const CallEdge = struct {
    caller: u64,
    callee: u64,
};

pub const ImportSymbol = struct {
    name: []u8,
    address: u64,
};

pub const Function = struct {
    allocator: std.mem.Allocator,
    name: []u8,
    entry_address: u64,
    size: u64,
    source: FunctionSource,
    instructions: []instruction.Instruction,
    basic_blocks: []cfg.BasicBlock,
    ir: []ir.Op,

    pub fn deinit(self: *Function) void {
        self.allocator.free(self.name);
        self.allocator.free(self.instructions);
        self.allocator.free(self.basic_blocks);
        self.allocator.free(self.ir);
        self.* = undefined;
    }
};

pub const AnalysisResult = struct {
    allocator: std.mem.Allocator,
    functions: []Function,
    call_edges: []CallEdge,
    imports: []ImportSymbol,

    pub fn deinit(self: *AnalysisResult) void {
        for (self.functions) |*function| function.deinit();
        for (self.imports) |item| self.allocator.free(item.name);
        self.allocator.free(self.functions);
        self.allocator.free(self.call_edges);
        self.allocator.free(self.imports);
        self.* = undefined;
    }
};

pub fn analyzeBinary(allocator: std.mem.Allocator, binary: *const model.Binary) std.mem.Allocator.Error!AnalysisResult {
    var functions = std.array_list.Managed(Function).init(allocator);
    errdefer {
        for (functions.items) |*function| function.deinit();
        functions.deinit();
    }

    var call_edges = std.array_list.Managed(CallEdge).init(allocator);
    errdefer call_edges.deinit();

    var imports = std.array_list.Managed(ImportSymbol).init(allocator);
    errdefer {
        for (imports.items) |item| allocator.free(item.name);
        imports.deinit();
    }

    try collectImports(allocator, binary, &imports);

    var queue = std.array_list.Managed(FunctionSeed).init(allocator);
    defer queue.deinit();

    var queued = std.AutoHashMap(u64, void).init(allocator);
    defer queued.deinit();

    var visited = std.AutoHashMap(u64, void).init(allocator);
    defer visited.deinit();

    try seedFunctions(binary, &queue, &queued);

    var cursor: usize = 0;
    while (cursor < queue.items.len) {
        const seed = queue.items[cursor];
        cursor += 1;

        if (visited.contains(seed.entry_address)) continue;
        try visited.put(seed.entry_address, {});

        const function = try analyzeFunction(allocator, binary, seed, &queue, &queued, &call_edges);
        try functions.append(function);
    }

    const owned_functions = try functions.toOwnedSlice();
    sortFunctions(owned_functions);

    return .{
        .allocator = allocator,
        .functions = owned_functions,
        .call_edges = try call_edges.toOwnedSlice(),
        .imports = try imports.toOwnedSlice(),
    };
}

const FunctionSeed = struct {
    entry_address: u64,
    source: FunctionSource,
};

fn seedFunctions(
    binary: *const model.Binary,
    queue: *std.array_list.Managed(FunctionSeed),
    queued: *std.AutoHashMap(u64, void),
) std.mem.Allocator.Error!void {
    if (binary.entry_point != 0 and binary.imageOffsetForAddress(binary.entry_point) != null) {
        try enqueueSeed(queue, queued, .{
            .entry_address = binary.entry_point,
            .source = .entry_point,
        });
    }

    for (binary.symbols) |symbol| {
        if (symbol.kind != .function or symbol.address == 0) continue;
        if (binary.imageOffsetForAddress(symbol.address) == null) continue;
        try enqueueSeed(queue, queued, .{
            .entry_address = symbol.address,
            .source = .symbol,
        });
    }
}

fn enqueueSeed(
    queue: *std.array_list.Managed(FunctionSeed),
    queued: *std.AutoHashMap(u64, void),
    seed: FunctionSeed,
) std.mem.Allocator.Error!void {
    if (queued.contains(seed.entry_address)) return;
    try queued.put(seed.entry_address, {});
    try queue.append(seed);
}

fn analyzeFunction(
    allocator: std.mem.Allocator,
    binary: *const model.Binary,
    seed: FunctionSeed,
    function_queue: *std.array_list.Managed(FunctionSeed),
    queued: *std.AutoHashMap(u64, void),
    call_edges: *std.array_list.Managed(CallEdge),
) std.mem.Allocator.Error!Function {
    var instructions = std.array_list.Managed(instruction.Instruction).init(allocator);
    errdefer instructions.deinit();

    var blocks = std.array_list.Managed(cfg.BasicBlock).init(allocator);
    errdefer blocks.deinit();

    var seen_instruction = std.AutoHashMap(u64, void).init(allocator);
    defer seen_instruction.deinit();

    var pending_blocks = std.array_list.Managed(u64).init(allocator);
    defer pending_blocks.deinit();
    try pending_blocks.append(seed.entry_address);

    var visited_blocks = std.AutoHashMap(u64, void).init(allocator);
    defer visited_blocks.deinit();

    const budget = functionBudget(binary, seed.entry_address);
    const function_limit = seed.entry_address + budget;

    var block_cursor: usize = 0;
    while (block_cursor < pending_blocks.items.len) {
        const block_start = pending_blocks.items[block_cursor];
        block_cursor += 1;

        if (visited_blocks.contains(block_start)) continue;
        if (block_start < seed.entry_address or block_start >= function_limit) continue;
        if (binary.imageOffsetForAddress(block_start) == null) continue;
        try visited_blocks.put(block_start, {});

        var block = cfg.BasicBlock{
            .start_address = block_start,
            .end_address = block_start,
        };

        var cursor = block_start;
        while (cursor < function_limit) {
            const offset = binary.imageOffsetForAddress(cursor) orelse break;
            const max_len = @min(binary.image.len - offset, @as(usize, @intCast(function_limit - cursor)));
            const decoded = decoder.decodeInstruction(binary.image[offset .. offset + @min(max_len, 15)], cursor) catch break;

            if (!seen_instruction.contains(cursor)) {
                try seen_instruction.put(cursor, {});
                try instructions.append(decoded);
            }

            const next = decoded.endAddress();
            block.end_address = next;

            if (decoded.isCall()) {
                if (decoded.branchTarget()) |target| {
                    try appendCallEdge(call_edges, .{
                        .caller = decoded.address,
                        .callee = target,
                    });
                    if (binary.imageOffsetForAddress(target) != null) {
                        try enqueueSeed(function_queue, queued, .{
                            .entry_address = target,
                            .source = .recursive_call,
                        });
                    }
                }
            }

            if (decoded.isConditionalBranch()) {
                if (decoded.branchTarget()) |target| {
                    block.addSuccessor(target);
                    if (target >= seed.entry_address and target < function_limit) {
                        try pending_blocks.append(target);
                    }
                }
                if (next < function_limit) {
                    block.addSuccessor(next);
                    try pending_blocks.append(next);
                }
                break;
            }

            if (decoded.isUnconditionalBranch()) {
                if (decoded.branchTarget()) |target| {
                    block.addSuccessor(target);
                    if (target >= seed.entry_address and target < function_limit) {
                        try pending_blocks.append(target);
                    }
                }
                break;
            }

            if (decoded.isReturn()) break;
            cursor = next;
        }

        try blocks.append(block);
    }

    const function_instructions = try instructions.toOwnedSlice();
    errdefer allocator.free(function_instructions);
    sortInstructions(function_instructions);

    const function_blocks = try blocks.toOwnedSlice();
    errdefer allocator.free(function_blocks);
    sortBlocks(function_blocks);

    const lifted = try lifter.liftInstructions(allocator, function_instructions);
    errdefer allocator.free(lifted);

    return .{
        .allocator = allocator,
        .name = try functionName(allocator, binary, seed.entry_address),
        .entry_address = seed.entry_address,
        .size = functionSize(function_instructions, budget),
        .source = seed.source,
        .instructions = function_instructions,
        .basic_blocks = function_blocks,
        .ir = lifted,
    };
}

fn functionName(allocator: std.mem.Allocator, binary: *const model.Binary, address: u64) std.mem.Allocator.Error![]u8 {
    if (findFunctionSymbol(binary, address)) |symbol| {
        return allocator.dupe(u8, symbol.name);
    }
    return std.fmt.allocPrint(allocator, "sub_{x}", .{address});
}

fn functionBudget(binary: *const model.Binary, address: u64) u64 {
    if (findFunctionSymbol(binary, address)) |symbol| {
        if (symbol.size != 0) return symbol.size;
    }

    for (binary.sections) |section| {
        if (section.kind != .code) continue;
        if (!section.containsAddress(address)) continue;
        return (section.address + section.size) - address;
    }

    return 256;
}

fn functionSize(instructions: []const instruction.Instruction, default_size: u64) u64 {
    if (instructions.len == 0) return default_size;
    const last = instructions[instructions.len - 1];
    return last.endAddress() - instructions[0].address;
}

fn findFunctionSymbol(binary: *const model.Binary, address: u64) ?model.Symbol {
    for (binary.symbols) |symbol| {
        if (symbol.kind == .function and symbol.address == address) return symbol;
    }
    return null;
}

fn collectImports(
    allocator: std.mem.Allocator,
    binary: *const model.Binary,
    imports: *std.array_list.Managed(ImportSymbol),
) std.mem.Allocator.Error!void {
    for (binary.symbols) |symbol| {
        if (symbol.section_index != 0) continue;
        if (symbol.binding == .local) continue;
        if (symbol.name.len == 0) continue;
        if (containsImport(imports.items, symbol.name)) continue;

        try imports.append(.{
            .name = try allocator.dupe(u8, symbol.name),
            .address = symbol.address,
        });
    }
}

fn containsImport(imports: []const ImportSymbol, name: []const u8) bool {
    for (imports) |item| {
        if (std.mem.eql(u8, item.name, name)) return true;
    }
    return false;
}

fn appendCallEdge(edges: *std.array_list.Managed(CallEdge), edge: CallEdge) std.mem.Allocator.Error!void {
    for (edges.items) |existing| {
        if (existing.caller == edge.caller and existing.callee == edge.callee) return;
    }
    try edges.append(edge);
}

fn sortFunctions(items: []Function) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j = i;
        while (j > 0 and items[j - 1].entry_address > items[j].entry_address) : (j -= 1) {
            std.mem.swap(Function, &items[j - 1], &items[j]);
        }
    }
}

fn sortInstructions(items: []instruction.Instruction) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j = i;
        while (j > 0 and items[j - 1].address > items[j].address) : (j -= 1) {
            std.mem.swap(instruction.Instruction, &items[j - 1], &items[j]);
        }
    }
}

fn sortBlocks(items: []cfg.BasicBlock) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j = i;
        while (j > 0 and items[j - 1].start_address > items[j].start_address) : (j -= 1) {
            std.mem.swap(cfg.BasicBlock, &items[j - 1], &items[j]);
        }
    }
}

test "analyze discovers blocks and call edges" {
    const allocator = std.testing.allocator;

    const bytes = [_]u8{
        0xe8, 0x0b, 0x00, 0x00, 0x00,
        0x85, 0xc0,
        0x75, 0x01,
        0xc3,
        0x90,
        0xc3,
        0x90, 0x90, 0x90, 0x90,
        0x31, 0xc0,
        0xc3,
    };

    var binary = try makeSyntheticBinary(allocator, &bytes);
    defer binary.deinit();

    var result = try analyzeBinary(allocator, &binary);
    defer result.deinit();

    try std.testing.expectEqual(@as(usize, 2), result.functions.len);
    try std.testing.expectEqualStrings("caller", result.functions[0].name);
    try std.testing.expect(result.functions[0].basic_blocks.len >= 2);
    try std.testing.expectEqual(@as(usize, 1), result.call_edges.len);
    try std.testing.expectEqual(@as(u64, 0x1000), result.call_edges[0].caller);
    try std.testing.expectEqual(@as(u64, 0x1010), result.call_edges[0].callee);
}

fn makeSyntheticBinary(allocator: std.mem.Allocator, bytes: []const u8) !model.Binary {
    const image = try allocator.dupe(u8, bytes);
    errdefer allocator.free(image);

    const sections = try allocator.dupe(model.Section, &[_]model.Section{
        .{
            .name = ".text",
            .address = 0x1000,
            .offset = 0,
            .size = bytes.len,
            .entry_size = 0,
            .kind = .code,
            .flags = 0,
        },
    });
    errdefer allocator.free(sections);

    const segments = try allocator.dupe(model.Segment, &[_]model.Segment{
        .{
            .virtual_address = 0x1000,
            .offset = 0,
            .file_size = bytes.len,
            .memory_size = bytes.len,
            .permissions = .{
                .execute = true,
                .write = false,
                .read = true,
            },
        },
    });
    errdefer allocator.free(segments);

    const symbols = try allocator.dupe(model.Symbol, &[_]model.Symbol{
        .{
            .name = "caller",
            .address = 0x1000,
            .size = 12,
            .binding = .global,
            .kind = .function,
            .section_index = 1,
        },
        .{
            .name = "callee",
            .address = 0x1010,
            .size = 3,
            .binding = .global,
            .kind = .function,
            .section_index = 1,
        },
        .{
            .name = "puts",
            .address = 0,
            .size = 0,
            .binding = .global,
            .kind = .function,
            .section_index = 0,
        },
    });
    errdefer allocator.free(symbols);

    return .{
        .allocator = allocator,
        .format = .elf64_x86_64_little,
        .binary_type = .executable,
        .entry_point = 0x1000,
        .image = image,
        .sections = sections,
        .segments = segments,
        .symbols = symbols,
    };
}
