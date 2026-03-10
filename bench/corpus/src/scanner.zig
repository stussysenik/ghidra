const std = @import("std");

const Token = enum(u8) {
    digit,
    lower,
    upper,
    space,
    other,
};

fn classify(byte: u8) Token {
    if (byte >= '0' and byte <= '9') return .digit;
    if (byte >= 'a' and byte <= 'z') return .lower;
    if (byte >= 'A' and byte <= 'Z') return .upper;
    if (byte == ' ' or byte == '\n' or byte == '\t') return .space;
    return .other;
}

fn scanScoreSlice(bytes: []const u8) u64 {
    var counts = [_]u64{0} ** 5;
    for (bytes) |byte| {
        counts[@intFromEnum(classify(byte))] += 1;
    }
    return counts[0] * 3 + counts[1] * 5 + counts[2] * 7 + counts[3] * 11 + counts[4] * 13;
}

export fn scanScore(ptr: [*]const u8, len: usize) u64 {
    return scanScoreSlice(ptr[0..len]);
}

pub fn main() void {
    const sample =
        "ghidra-zig keeps the import path native, allocator-aware, and predictable.";
    _ = scanScoreSlice(sample);
}
