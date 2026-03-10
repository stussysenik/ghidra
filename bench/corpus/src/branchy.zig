const std = @import("std");

export fn branchScore(value: i64) i64 {
    var total = value;
    var index: usize = 0;
    while (index < 32) : (index += 1) {
        if (index % 3 == 0) {
            total +%= @as(i64, @intCast(index * 5));
        } else if (index % 5 == 0) {
            total -%= @as(i64, @intCast(index * 9));
        } else {
            total ^= @as(i64, @intCast(index * 13));
        }
    }
    return total;
}

fn blend(input: []const u8) u64 {
    var state: u64 = 0x9e3779b97f4a7c15;
    for (input, 0..) |byte, index| {
        state ^= (@as(u64, byte) << @intCast(index % 8));
        state = std.math.rotl(u64, state *% 0xbf58476d1ce4e5b9, 7);
    }
    return state;
}

pub fn main() !void {
    const text = "fast lean zig import benchmark";
    _ = branchScore(41);
    _ = blend(text);
}
