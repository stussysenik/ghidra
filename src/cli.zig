const std = @import("std");

const analysis = @import("analysis/analyze.zig");
const decoder = @import("arch/x86_64/decoder.zig");
const instruction_fmt = @import("arch/x86_64/instruction.zig");
const elf_format = @import("formats/elf.zig");
const importer = @import("import.zig");
const ir = @import("analysis/ir.zig");
const lifter = @import("analysis/lifter.zig");
const model = @import("model.zig");

const AddressRange = struct {
    start: u64,
    length: usize,
};

const Selection = union(enum) {
    auto,
    function_name: []const u8,
    addr_range: AddressRange,
};

const ResolvedRange = struct {
    start: u64,
    length: usize,
};

pub fn run(allocator: std.mem.Allocator, writer: anytype, args: []const []const u8) !void {
    if (args.len == 0 or std.mem.eql(u8, args[0], "--help") or std.mem.eql(u8, args[0], "-h")) {
        try printUsage(writer);
        return;
    }

    if (std.mem.eql(u8, args[0], "inspect")) {
        if (args.len != 2) return error.InvalidArguments;
        try inspectCommand(allocator, writer, args[1]);
        return;
    }

    if (std.mem.eql(u8, args[0], "import")) {
        if (args.len < 2 or args.len > 3) return error.InvalidArguments;
        try importCommand(allocator, writer, args[1], args.len == 3 and std.mem.eql(u8, args[2], "--json"));
        return;
    }

    if (std.mem.eql(u8, args[0], "disasm")) {
        if (args.len < 2 or args.len > 4) return error.InvalidArguments;
        try disasmCommand(allocator, writer, args[1], try parseSelection(args[2..]));
        return;
    }

    if (std.mem.eql(u8, args[0], "lift")) {
        if (args.len < 2 or args.len > 4) return error.InvalidArguments;
        try liftCommand(allocator, writer, args[1], try parseSelection(args[2..]));
        return;
    }

    if (std.mem.eql(u8, args[0], "analyze")) {
        if (args.len < 2 or args.len > 3) return error.InvalidArguments;
        try analyzeCommand(allocator, writer, args[1], args.len == 3 and std.mem.eql(u8, args[2], "--json"));
        return;
    }

    return error.UnknownCommand;
}

pub fn printUsage(writer: anytype) !void {
    try writer.writeAll(
        \\ghidra-zig
        \\  inspect <file>
        \\  import <file> [--json]
        \\  disasm <file> [--function <name> | --addr-range <start>:<length>]
        \\  lift <file> [--function <name> | --addr-range <start>:<length>]
        \\  analyze <file> [--json]
        \\
    );
}

fn inspectCommand(allocator: std.mem.Allocator, writer: anytype, path: []const u8) !void {
    var binary = try elf_format.loadFile(allocator, path);
    defer binary.deinit();

    try writer.print("format: {s}\n", .{@tagName(binary.format)});
    try writer.print("type: {s}\n", .{binaryTypeName(binary.binary_type)});
    try writer.print("entry: 0x{x}\n", .{binary.entry_point});
    try writer.print("sections: {d}\n", .{binary.sections.len});
    for (binary.sections) |section| {
        try writer.print(
            "  {s} addr=0x{x} size=0x{x} kind={s}\n",
            .{ section.name, section.address, section.size, @tagName(section.kind) },
        );
    }
    try writer.print("symbols: {d}\n", .{binary.symbols.len});
    for (binary.symbols) |symbol| {
        try writer.print(
            "  {s} addr=0x{x} size=0x{x} kind={s} binding={s}\n",
            .{ symbol.name, symbol.address, symbol.size, @tagName(symbol.kind), @tagName(symbol.binding) },
        );
    }
}

fn importCommand(allocator: std.mem.Allocator, writer: anytype, path: []const u8, emit_json: bool) !void {
    var result = try importer.importElfFile(allocator, path);
    defer result.deinit();

    if (emit_json) {
        try writeImportJson(writer, result);
        try writer.writeByte('\n');
        return;
    }

    try writer.print("format: {s}\n", .{@tagName(result.format)});
    try writer.print("type: {s}\n", .{binaryTypeName(result.binary_type)});
    try writer.print("entry: 0x{x}\n", .{result.entry_point});
    try writer.print("sections: {d}\n", .{result.section_count});
    try writer.print("segments: {d}\n", .{result.segment_count});
    try writer.print("symbols: {d}\n", .{result.symbol_count});
    try writer.print("function-seeds: {d}\n", .{result.function_seeds.len});
    for (result.function_seeds) |seed| {
        try writer.print("  0x{x} source={s}", .{ seed.entry_address, @tagName(seed.source) });
        if (seed.name) |name| {
            try writer.print(" name={s}", .{name});
        }
        try writer.writeByte('\n');
    }
    try writer.print("imports: {d}\n", .{result.imports.len});
    for (result.imports) |item| {
        try writer.print(
            "  {s} addr=0x{x} kind={s} binding={s}\n",
            .{ item.name, item.address, @tagName(item.kind), @tagName(item.binding) },
        );
    }
}

fn disasmCommand(allocator: std.mem.Allocator, writer: anytype, path: []const u8, selection: Selection) !void {
    var binary = try elf_format.loadFile(allocator, path);
    defer binary.deinit();

    const range = try resolveRange(&binary, selection);
    const instructions = try decoder.disassembleRange(allocator, &binary, range.start, range.length);
    defer allocator.free(instructions);

    for (instructions) |item| {
        try instruction_fmt.formatInstruction(writer, item);
        try writer.writeByte('\n');
    }
}

fn liftCommand(allocator: std.mem.Allocator, writer: anytype, path: []const u8, selection: Selection) !void {
    var binary = try elf_format.loadFile(allocator, path);
    defer binary.deinit();

    const range = try resolveRange(&binary, selection);
    const ops = try lifter.liftRange(allocator, &binary, range.start, range.length);
    defer allocator.free(ops);

    for (ops) |op| {
        try formatIrOp(writer, op);
        try writer.writeByte('\n');
    }
}

fn analyzeCommand(allocator: std.mem.Allocator, writer: anytype, path: []const u8, emit_json: bool) !void {
    var binary = try elf_format.loadFile(allocator, path);
    defer binary.deinit();

    var result = try analysis.analyzeBinary(allocator, &binary);
    defer result.deinit();

    if (emit_json) {
        try writeAnalysisJson(writer, result);
        try writer.writeByte('\n');
        return;
    }

    try writer.print("functions: {d}\n", .{result.functions.len});
    for (result.functions) |function| {
        try writer.print(
            "  {s} entry=0x{x} size=0x{x} source={s} blocks={d} instructions={d}\n",
            .{
                function.name,
                function.entry_address,
                function.size,
                @tagName(function.source),
                function.basic_blocks.len,
                function.instructions.len,
            },
        );
    }

    try writer.print("call-edges: {d}\n", .{result.call_edges.len});
    for (result.call_edges) |edge| {
        try writer.print("  0x{x} -> 0x{x}\n", .{ edge.caller, edge.callee });
    }

    if (result.imports.len != 0) {
        try writer.print("imports: {d}\n", .{result.imports.len});
        for (result.imports) |item| {
            try writer.print("  {s} addr=0x{x}\n", .{ item.name, item.address });
        }
    }
}

fn parseSelection(args: []const []const u8) !Selection {
    if (args.len == 0) return .auto;
    if (args.len != 2) return error.InvalidArguments;

    if (std.mem.eql(u8, args[0], "--function")) {
        return .{ .function_name = args[1] };
    }
    if (std.mem.eql(u8, args[0], "--addr-range")) {
        return .{ .addr_range = try parseAddrRange(args[1]) };
    }
    return error.InvalidArguments;
}

fn parseAddrRange(input: []const u8) !AddressRange {
    var parts = std.mem.splitScalar(u8, input, ':');
    const start_text = parts.next() orelse return error.InvalidAddressRange;
    const length_text = parts.next() orelse return error.InvalidAddressRange;
    if (parts.next() != null) return error.InvalidAddressRange;

    return .{
        .start = try parseInteger(u64, start_text),
        .length = try parseInteger(usize, length_text),
    };
}

fn parseInteger(comptime T: type, text: []const u8) !T {
    if (std.mem.startsWith(u8, text, "0x")) {
        return std.fmt.parseUnsigned(T, text[2..], 16);
    }
    return std.fmt.parseUnsigned(T, text, 10);
}

fn resolveRange(binary: *const model.Binary, selection: Selection) !ResolvedRange {
    return switch (selection) {
        .auto => {
            const start = defaultAddress(binary) orelse return error.NoMappedEntryPoint;
            return .{
                .start = start,
                .length = defaultRangeLength(binary, start),
            };
        },
        .function_name => |name| {
            for (binary.symbols) |symbol| {
                if (symbol.kind != .function) continue;
                if (!std.mem.eql(u8, symbol.name, name)) continue;
                return .{
                    .start = symbol.address,
                    .length = if (symbol.size != 0) @intCast(symbol.size) else defaultRangeLength(binary, symbol.address),
                };
            }
            return error.SymbolNotFound;
        },
        .addr_range => |range| return .{
            .start = range.start,
            .length = range.length,
        },
    };
}

fn defaultAddress(binary: *const model.Binary) ?u64 {
    if (binary.entry_point != 0 and binary.imageOffsetForAddress(binary.entry_point) != null) return binary.entry_point;
    for (binary.symbols) |symbol| {
        if (symbol.kind == .function and binary.imageOffsetForAddress(symbol.address) != null) return symbol.address;
    }
    return null;
}

fn defaultRangeLength(binary: *const model.Binary, start: u64) usize {
    for (binary.symbols) |symbol| {
        if (symbol.kind == .function and symbol.address == start and symbol.size != 0) {
            return @intCast(symbol.size);
        }
    }

    for (binary.sections) |section| {
        if (section.kind != .code) continue;
        if (!section.containsAddress(start)) continue;
        return @intCast((section.address + section.size) - start);
    }

    return 64;
}

fn binaryTypeName(kind: model.BinaryType) []const u8 {
    return switch (kind) {
        .executable => "executable",
        .shared_object => "shared-object",
        .relocatable => "relocatable",
    };
}

fn formatIrOp(writer: anytype, op: ir.Op) !void {
    try writer.print("{x:0>8}: {s}", .{ op.address, @tagName(op.opcode) });

    if (op.output) |output| {
        try writer.writeAll(" ");
        try formatIrValue(writer, output);
        if (op.arg_count != 0) try writer.writeAll(" <- ");
    } else if (op.arg_count != 0) {
        try writer.writeAll(" ");
    }

    for (op.args[0..op.arg_count], 0..) |arg, index| {
        if (index != 0) try writer.writeAll(", ");
        try formatIrValue(writer, arg);
    }

    if (op.condition) |condition| {
        try writer.print(" when {s}", .{@tagName(condition)});
    }
}

fn formatIrValue(writer: anytype, value: ir.Value) !void {
    switch (value) {
        .register => |item| try writer.print("{s}", .{instruction_fmt.registerName(item.register)}),
        .immediate => |item| try writer.print("0x{x}", .{@as(u64, @bitCast(item))}),
        .target => |item| try writer.print("0x{x}", .{item}),
        .memory => |item| {
            try writer.print("{s} ptr [", .{instruction_fmt.widthName(item.width)});
            var wrote = false;
            if (item.rip_relative) {
                try writer.writeAll("rip");
                wrote = true;
            } else if (item.base) |base| {
                try writer.print("{s}", .{instruction_fmt.registerName(base)});
                wrote = true;
            }
            if (item.index) |index| {
                if (wrote) try writer.writeAll(" + ");
                try writer.print("{s}", .{instruction_fmt.registerName(index)});
                if (item.scale > 1) try writer.print("*{d}", .{item.scale});
                wrote = true;
            }
            if (item.displacement != 0 or !wrote) {
                if (wrote and item.displacement >= 0) {
                    try writer.writeAll(" + ");
                } else if (wrote and item.displacement < 0) {
                    try writer.writeAll(" - ");
                }
                const displacement = if (item.displacement < 0) -item.displacement else item.displacement;
                try writer.print("0x{x}", .{@as(u64, @intCast(displacement))});
            }
            try writer.writeAll("]");
        },
    }
}

fn writeAnalysisJson(writer: anytype, result: analysis.AnalysisResult) !void {
    try writer.writeAll("{\"schema_version\":1,\"functions\":[");
    for (result.functions, 0..) |function, function_index| {
        if (function_index != 0) try writer.writeByte(',');
        try writer.writeAll("{\"name\":");
        try writeJsonString(writer, function.name);
        try writer.print(
            ",\"entry_address\":{d},\"size\":{d},\"source\":",
            .{ function.entry_address, function.size },
        );
        try writeJsonString(writer, @tagName(function.source));
        try writer.writeAll(",\"basic_blocks\":[");
        for (function.basic_blocks, 0..) |block, block_index| {
            if (block_index != 0) try writer.writeByte(',');
            try writer.print(
                "{{\"start_address\":{d},\"end_address\":{d},\"successors\":[",
                .{ block.start_address, block.end_address },
            );
            for (block.successors[0..block.successor_count], 0..) |successor, successor_index| {
                if (successor_index != 0) try writer.writeByte(',');
                try writer.print("{d}", .{successor});
            }
            try writer.writeAll("]}");
        }
        try writer.writeAll("]}");
    }

    try writer.writeAll("],\"call_edges\":[");
    for (result.call_edges, 0..) |edge, index| {
        if (index != 0) try writer.writeByte(',');
        try writer.print("{{\"caller\":{d},\"callee\":{d}}}", .{ edge.caller, edge.callee });
    }

    try writer.writeAll("],\"imports\":[");
    for (result.imports, 0..) |item, index| {
        if (index != 0) try writer.writeByte(',');
        try writer.writeAll("{\"name\":");
        try writeJsonString(writer, item.name);
        try writer.print(",\"address\":{d}}}", .{item.address});
    }
    try writer.writeAll("]}");
}

fn writeImportJson(writer: anytype, result: importer.ImportResult) !void {
    try writer.writeAll("{\"schema_version\":1,\"format\":");
    try writeJsonString(writer, @tagName(result.format));
    try writer.writeAll(",\"type\":");
    try writeJsonString(writer, binaryTypeName(result.binary_type));
    try writer.print(
        ",\"entry_point\":{d},\"section_count\":{d},\"segment_count\":{d},\"symbol_count\":{d},\"function_seed_count\":{d},\"import_count\":{d},\"function_seeds\":[",
        .{
            result.entry_point,
            result.section_count,
            result.segment_count,
            result.symbol_count,
            result.function_seeds.len,
            result.imports.len,
        },
    );
    for (result.function_seeds, 0..) |seed, index| {
        if (index != 0) try writer.writeByte(',');
        try writer.print("{{\"entry_address\":{d},\"source\":", .{seed.entry_address});
        try writeJsonString(writer, @tagName(seed.source));
        try writer.writeAll(",\"name\":");
        if (seed.name) |name| {
            try writeJsonString(writer, name);
        } else {
            try writer.writeAll("null");
        }
        try writer.writeByte('}');
    }

    try writer.writeAll("],\"imports\":[");
    for (result.imports, 0..) |item, index| {
        if (index != 0) try writer.writeByte(',');
        try writer.writeAll("{\"name\":");
        try writeJsonString(writer, item.name);
        try writer.print(",\"address\":{d},\"kind\":", .{item.address});
        try writeJsonString(writer, @tagName(item.kind));
        try writer.writeAll(",\"binding\":");
        try writeJsonString(writer, @tagName(item.binding));
        try writer.writeByte('}');
    }
    try writer.writeAll("]}");
}

fn writeJsonString(writer: anytype, value: []const u8) !void {
    try writer.writeByte('"');
    for (value) |byte| {
        switch (byte) {
            '\\' => try writer.writeAll("\\\\"),
            '"' => try writer.writeAll("\\\""),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => {
                if (byte < 0x20) {
                    try writer.print("\\u00{x:0>2}", .{byte});
                } else {
                    try writer.writeByte(byte);
                }
            },
        }
    }
    try writer.writeByte('"');
}
