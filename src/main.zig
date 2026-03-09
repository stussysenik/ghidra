const std = @import("std");
const cli = @import("cli.zig");

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();

    const allocator = arena.allocator();
    const args = try std.process.argsAlloc(allocator);
    var stdout = std.fs.File.stdout().writer(&.{});
    var stderr = std.fs.File.stderr().writer(&.{});

    cli.run(allocator, &stdout.interface, args[1..]) catch |err| {
        try stderr.interface.print("error: {s}\n\n", .{@errorName(err)});
        try cli.printUsage(&stderr.interface);
        return err;
    };
}

test "main compiles" {
    try std.testing.expect(true);
}
