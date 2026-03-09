const std = @import("std");

pub fn main() !void {
    const stdout = std.io.getStdOut().writer();
    try stdout.print(
        \\ghidra-zig
        \\  inspect <file>
        \\  disasm <file> [--function|--addr-range]
        \\  lift <file> [--function|--addr-range]
        \\  analyze <file> [--json]
        \\
    , .{});
}

test "main compiles" {
    try std.testing.expect(true);
}

