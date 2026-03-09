const std = @import("std");

pub const version = "0.1.0-dev";

test "version string is present" {
    try std.testing.expect(version.len > 0);
}
