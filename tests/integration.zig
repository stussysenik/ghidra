const std = @import("std");

const ghidra_zig = @import("ghidra_zig");
const sample_binary = @import("sample_binary.zig");

test "library exports a version" {
    try std.testing.expect(ghidra_zig.version.len > 0);
}

test "inspect reads a real ELF executable fixture" {
    const allocator = std.testing.allocator;
    const path = try writeFixture(allocator);
    defer cleanupFixture(allocator, path);

    var output = std.array_list.Managed(u8).init(allocator);
    defer output.deinit();

    try ghidra_zig.cli.run(allocator, output.writer(), &.{ "inspect", path });
    try std.testing.expect(std.mem.indexOf(u8, output.items, "type: executable") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "caller") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "callee") != null);
}

test "import API and CLI expose import-stage summaries" {
    const allocator = std.testing.allocator;
    const path = try writeFixture(allocator);
    defer cleanupFixture(allocator, path);

    var summary = try ghidra_zig.importElfFile(allocator, path);
    defer summary.deinit();

    try std.testing.expectEqual(ghidra_zig.BinaryFormat.elf64_x86_64_little, summary.format);
    try std.testing.expect(summary.function_seeds.len >= 2);
    try std.testing.expect(summary.symbol_count >= summary.function_seeds.len);

    var output = std.array_list.Managed(u8).init(allocator);
    defer output.deinit();

    try ghidra_zig.cli.run(allocator, output.writer(), &.{ "import", path, "--json" });
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"schema_version\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"function_seed_count\":") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"name\":\"caller\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"name\":\"callee\"") != null);
}

test "disasm and lift work on named functions" {
    const allocator = std.testing.allocator;
    const path = try writeFixture(allocator);
    defer cleanupFixture(allocator, path);

    var disasm_output = std.array_list.Managed(u8).init(allocator);
    defer disasm_output.deinit();
    try ghidra_zig.cli.run(allocator, disasm_output.writer(), &.{ "disasm", path, "--function", "caller" });
    try std.testing.expect(std.mem.indexOf(u8, disasm_output.items, "call 0x100112c") != null);
    try std.testing.expect(std.mem.indexOf(u8, disasm_output.items, "jne 0x100112a") != null);

    var lift_output = std.array_list.Managed(u8).init(allocator);
    defer lift_output.deinit();
    try ghidra_zig.cli.run(allocator, lift_output.writer(), &.{ "lift", path, "--function", "caller" });
    try std.testing.expect(std.mem.indexOf(u8, lift_output.items, "call 0x100112c") != null);
    try std.testing.expect(std.mem.indexOf(u8, lift_output.items, "cbranch 0x100112a when jne") != null);
}

test "analyze emits machine-readable JSON" {
    const allocator = std.testing.allocator;
    const path = try writeFixture(allocator);
    defer cleanupFixture(allocator, path);

    var output = std.array_list.Managed(u8).init(allocator);
    defer output.deinit();

    try ghidra_zig.cli.run(allocator, output.writer(), &.{ "analyze", path, "--json" });
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"schema_version\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"name\":\"caller\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "\"callee\":16781612") != null);
}

fn writeFixture(allocator: std.mem.Allocator) ![]u8 {
    const file_name = try std.fmt.allocPrint(allocator, ".zig-cache/sample-{x}.elf", .{std.time.microTimestamp()});
    errdefer allocator.free(file_name);

    try std.fs.cwd().writeFile(.{
        .sub_path = file_name,
        .data = &sample_binary.executable,
    });
    return file_name;
}

fn cleanupFixture(allocator: std.mem.Allocator, path: []u8) void {
    std.fs.cwd().deleteFile(path) catch {};
    allocator.free(path);
}
