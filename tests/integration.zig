const std = @import("std");
const ghidra_zig = @import("ghidra_zig");

test "library exports a version" {
    try std.testing.expect(ghidra_zig.version.len > 0);
}
