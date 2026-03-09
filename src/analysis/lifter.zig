const std = @import("std");

const decoder = @import("../arch/x86_64/decoder.zig");
const instruction = @import("../arch/x86_64/instruction.zig");
const ir = @import("ir.zig");
const model = @import("../model.zig");

pub const LiftError = std.mem.Allocator.Error || decoder.DisassembleError;

pub fn liftInstructions(
    allocator: std.mem.Allocator,
    instructions: []const instruction.Instruction,
) std.mem.Allocator.Error![]ir.Op {
    var ops = std.array_list.Managed(ir.Op).init(allocator);
    errdefer ops.deinit();

    for (instructions) |item| {
        try appendInstruction(&ops, item);
    }

    return ops.toOwnedSlice();
}

pub fn liftRange(
    allocator: std.mem.Allocator,
    binary: *const model.Binary,
    start_address: u64,
    max_bytes: usize,
) LiftError![]ir.Op {
    const instructions = try decoder.disassembleRange(allocator, binary, start_address, max_bytes);
    defer allocator.free(instructions);
    return liftInstructions(allocator, instructions);
}

fn appendInstruction(ops: *std.array_list.Managed(ir.Op), item: instruction.Instruction) !void {
    switch (item.mnemonic) {
        .mov => {
            const dst = ir.valueFromOperand(item.operands[0]);
            const src = ir.valueFromOperand(item.operands[1]);
            try ops.append(.{
                .address = item.address,
                .opcode = switch (item.operands[0]) {
                    .memory => .store,
                    else => .assign,
                },
                .output = switch (item.operands[0]) {
                    .memory => null,
                    else => dst,
                },
                .args = .{ dst, src, undefined },
                .arg_count = switch (item.operands[0]) {
                    .memory => 2,
                    else => 1,
                },
            });
        },
        .lea => {
            try ops.append(.{
                .address = item.address,
                .opcode = .address_of,
                .output = ir.valueFromOperand(item.operands[0]),
                .args = .{ ir.valueFromOperand(item.operands[1]), undefined, undefined },
                .arg_count = 1,
            });
        },
        .add, .sub, .xor => {
            const dst = ir.valueFromOperand(item.operands[0]);
            try ops.append(.{
                .address = item.address,
                .opcode = switch (item.mnemonic) {
                    .add => .add,
                    .sub => .sub,
                    .xor => .xor,
                    else => unreachable,
                },
                .output = dst,
                .args = .{ dst, ir.valueFromOperand(item.operands[1]), undefined },
                .arg_count = 2,
            });
        },
        .cmp => {
            try ops.append(.{
                .address = item.address,
                .opcode = .cmp,
                .args = .{
                    ir.valueFromOperand(item.operands[0]),
                    ir.valueFromOperand(item.operands[1]),
                    undefined,
                },
                .arg_count = 2,
            });
        },
        .@"test" => {
            try ops.append(.{
                .address = item.address,
                .opcode = .@"test",
                .args = .{
                    ir.valueFromOperand(item.operands[0]),
                    ir.valueFromOperand(item.operands[1]),
                    undefined,
                },
                .arg_count = 2,
            });
        },
        .push => {
            try ops.append(.{
                .address = item.address,
                .opcode = .push,
                .args = .{ ir.valueFromOperand(item.operands[0]), undefined, undefined },
                .arg_count = 1,
            });
        },
        .pop => {
            try ops.append(.{
                .address = item.address,
                .opcode = .pop,
                .output = ir.valueFromOperand(item.operands[0]),
                .arg_count = 0,
            });
        },
        .leave => {
            try ops.append(.{
                .address = item.address,
                .opcode = .leave,
                .arg_count = 0,
            });
        },
        .call => {
            try ops.append(.{
                .address = item.address,
                .opcode = .call,
                .args = .{ ir.valueFromOperand(item.operands[0]), undefined, undefined },
                .arg_count = 1,
            });
        },
        .jmp => {
            try ops.append(.{
                .address = item.address,
                .opcode = .branch,
                .args = .{ ir.valueFromOperand(item.operands[0]), undefined, undefined },
                .arg_count = 1,
            });
        },
        .ja, .jae, .jb, .jbe, .je, .jg, .jge, .jl, .jle, .jne, .jno, .jo, .jns, .js => {
            try ops.append(.{
                .address = item.address,
                .opcode = .cbranch,
                .args = .{ ir.valueFromOperand(item.operands[0]), undefined, undefined },
                .arg_count = 1,
                .condition = item.mnemonic,
            });
        },
        .ret => {
            try ops.append(.{
                .address = item.address,
                .opcode = .ret,
                .arg_count = 0,
            });
        },
        .nop => {
            try ops.append(.{
                .address = item.address,
                .opcode = .nop,
                .arg_count = 0,
            });
        },
    }
}

test "lifts instructions into IR" {
    const bytes = [_]u8{
        0x48, 0xc7, 0xc0, 0x01, 0x00, 0x00, 0x00,
        0x48, 0x83, 0xc0, 0x02,
        0xc3,
    };

    var instructions = [_]instruction.Instruction{
        try decoder.decodeInstruction(bytes[0..], 0x1000),
        try decoder.decodeInstruction(bytes[7..], 0x1007),
        try decoder.decodeInstruction(bytes[11..], 0x100b),
    };

    const ops = try liftInstructions(std.testing.allocator, &instructions);
    defer std.testing.allocator.free(ops);

    try std.testing.expectEqual(ir.Opcode.assign, ops[0].opcode);
    try std.testing.expectEqual(ir.Opcode.add, ops[1].opcode);
    try std.testing.expectEqual(ir.Opcode.ret, ops[2].opcode);
}
