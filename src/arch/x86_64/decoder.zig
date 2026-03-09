const std = @import("std");

const model = @import("../../model.zig");
pub const instruction = @import("instruction.zig");

pub const DecodeError = error{
    AddressNotMapped,
    TruncatedInstruction,
    UnsupportedPrefix,
    UnsupportedOpcode,
    InvalidModRm,
    InvalidSib,
};

pub const DisassembleError = DecodeError || std.mem.Allocator.Error;

const ModRm = struct {
    mod: u2,
    reg: u4,
    rm: u4,
    raw_rm: u3,
};

const Rex = struct {
    present: bool = false,
    w: bool = false,
    r: bool = false,
    x: bool = false,
    b: bool = false,
};

const DecodeContext = struct {
    address: u64,
    bytes: []const u8,
    cursor: usize = 0,
    rex: Rex = .{},

    fn currentAddress(self: DecodeContext) u64 {
        return self.address + self.cursor;
    }

    fn readByte(self: *DecodeContext) DecodeError!u8 {
        if (self.cursor >= self.bytes.len) return error.TruncatedInstruction;
        defer self.cursor += 1;
        return self.bytes[self.cursor];
    }

    fn readI8(self: *DecodeContext) DecodeError!i8 {
        return @bitCast(try self.readByte());
    }

    fn readU32(self: *DecodeContext) DecodeError!u32 {
        if (self.cursor + 4 > self.bytes.len) return error.TruncatedInstruction;
        const value = std.mem.readInt(u32, self.bytes[self.cursor..][0..4], .little);
        self.cursor += 4;
        return value;
    }

    fn readI32(self: *DecodeContext) DecodeError!i32 {
        return @bitCast(try self.readU32());
    }

    fn readU64(self: *DecodeContext) DecodeError!u64 {
        if (self.cursor + 8 > self.bytes.len) return error.TruncatedInstruction;
        const value = std.mem.readInt(u64, self.bytes[self.cursor..][0..8], .little);
        self.cursor += 8;
        return value;
    }

    fn parsePrefixes(self: *DecodeContext) DecodeError!void {
        while (self.cursor < self.bytes.len) {
            const byte = self.bytes[self.cursor];
            if (byte >= 0x40 and byte <= 0x4f) {
                self.rex = .{
                    .present = true,
                    .w = byte & 0x8 != 0,
                    .r = byte & 0x4 != 0,
                    .x = byte & 0x2 != 0,
                    .b = byte & 0x1 != 0,
                };
                self.cursor += 1;
                continue;
            }

            switch (byte) {
                0x66, 0x67, 0xf2, 0xf3 => return error.UnsupportedPrefix,
                else => return,
            }
        }
    }
};

pub fn decodeInstruction(bytes: []const u8, address: u64) DecodeError!instruction.Instruction {
    var ctx = DecodeContext{
        .address = address,
        .bytes = bytes[0..@min(bytes.len, 15)],
    };
    try ctx.parsePrefixes();

    const opcode = try ctx.readByte();
    var operands: [3]instruction.Operand = undefined;
    var operand_count: u8 = 0;
    var mnemonic: instruction.Mnemonic = undefined;

    switch (opcode) {
        0x50...0x57 => {
            mnemonic = .push;
            operands[0] = registerOperand(opcode - 0x50 + rexBit(ctx.rex.b, 8), .qword);
            operand_count = 1;
        },
        0x58...0x5f => {
            mnemonic = .pop;
            operands[0] = registerOperand(opcode - 0x58 + rexBit(ctx.rex.b, 8), .qword);
            operand_count = 1;
        },
        0x68 => {
            mnemonic = .push;
            operands[0] = .{ .immediate = .{ .value = try ctx.readI32(), .width = .dword } };
            operand_count = 1;
        },
        0x6a => {
            mnemonic = .push;
            operands[0] = .{ .immediate = .{ .value = try ctx.readI8(), .width = .byte } };
            operand_count = 1;
        },
        0x01, 0x03, 0x29, 0x2b, 0x31, 0x33, 0x39, 0x3b, 0x85, 0x89, 0x8b, 0x8d => {
            const modrm = try parseModRm(&ctx);
            const width = operandWidth(ctx.rex);
            const reg = registerOperand(modrm.reg, width);
            const rm = try decodeRmOperand(&ctx, modrm, if (opcode == 0x8d) .qword else width);

            switch (opcode) {
                0x01 => {
                    mnemonic = .add;
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x03 => {
                    mnemonic = .add;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                0x29 => {
                    mnemonic = .sub;
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x2b => {
                    mnemonic = .sub;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                0x31 => {
                    mnemonic = .xor;
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x33 => {
                    mnemonic = .xor;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                0x39 => {
                    mnemonic = .cmp;
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x3b => {
                    mnemonic = .cmp;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                0x85 => {
                    mnemonic = .@"test";
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x89 => {
                    mnemonic = .mov;
                    operands[0] = rm;
                    operands[1] = reg;
                },
                0x8b => {
                    mnemonic = .mov;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                0x8d => {
                    mnemonic = .lea;
                    operands[0] = reg;
                    operands[1] = rm;
                },
                else => unreachable,
            }
            operand_count = 2;
        },
        0x70...0x7f => {
            mnemonic = conditionalMnemonic(opcode - 0x70);
            operands[0] = .{ .relative = .{
                .target = addRelative(address, ctx.cursor + 1, try ctx.readI8()),
                .width = .byte,
            } };
            operand_count = 1;
        },
        0x81, 0x83 => {
            const modrm = try parseModRm(&ctx);
            const width = operandWidth(ctx.rex);
            const rm = try decodeRmOperand(&ctx, modrm, width);

            mnemonic = switch (modrm.reg) {
                0 => .add,
                5 => .sub,
                7 => .cmp,
                else => return error.UnsupportedOpcode,
            };

            operands[0] = rm;
            operands[1] = .{ .immediate = .{
                .value = if (opcode == 0x81) try ctx.readI32() else try ctx.readI8(),
                .width = if (opcode == 0x81) .dword else .byte,
            } };
            operand_count = 2;
        },
        0x90 => {
            mnemonic = .nop;
            operand_count = 0;
        },
        0xb8...0xbf => {
            mnemonic = .mov;
            operands[0] = registerOperand(opcode - 0xb8 + rexBit(ctx.rex.b, 8), operandWidth(ctx.rex));
            operands[1] = .{ .immediate = .{
                .value = if (ctx.rex.w) @bitCast(try ctx.readU64()) else @as(i64, @intCast(try ctx.readU32())),
                .width = if (ctx.rex.w) .qword else .dword,
            } };
            operand_count = 2;
        },
        0xc3 => {
            mnemonic = .ret;
            operand_count = 0;
        },
        0xc7 => {
            const modrm = try parseModRm(&ctx);
            if (modrm.reg != 0) return error.UnsupportedOpcode;
            mnemonic = .mov;
            operands[0] = try decodeRmOperand(&ctx, modrm, operandWidth(ctx.rex));
            operands[1] = .{ .immediate = .{ .value = try ctx.readI32(), .width = .dword } };
            operand_count = 2;
        },
        0xc9 => {
            mnemonic = .leave;
            operand_count = 0;
        },
        0xe8 => {
            mnemonic = .call;
            operands[0] = .{ .relative = .{
                .target = addRelative(address, ctx.cursor + 4, try ctx.readI32()),
                .width = .dword,
            } };
            operand_count = 1;
        },
        0xe9 => {
            mnemonic = .jmp;
            operands[0] = .{ .relative = .{
                .target = addRelative(address, ctx.cursor + 4, try ctx.readI32()),
                .width = .dword,
            } };
            operand_count = 1;
        },
        0xeb => {
            mnemonic = .jmp;
            operands[0] = .{ .relative = .{
                .target = addRelative(address, ctx.cursor + 1, try ctx.readI8()),
                .width = .byte,
            } };
            operand_count = 1;
        },
        0xff => {
            const modrm = try parseModRm(&ctx);
            switch (modrm.reg) {
                2 => mnemonic = .call,
                4 => mnemonic = .jmp,
                else => return error.UnsupportedOpcode,
            }
            operands[0] = try decodeRmOperand(&ctx, modrm, .qword);
            operand_count = 1;
        },
        0x0f => {
            const second = try ctx.readByte();
            switch (second) {
                0x1f => {
                    mnemonic = .nop;
                    _ = try decodeRmOperand(&ctx, try parseModRm(&ctx), .dword);
                    operand_count = 0;
                },
                0x80...0x8f => {
                    mnemonic = conditionalMnemonic(second - 0x80);
                    operands[0] = .{ .relative = .{
                        .target = addRelative(address, ctx.cursor + 4, try ctx.readI32()),
                        .width = .dword,
                    } };
                    operand_count = 1;
                },
                else => return error.UnsupportedOpcode,
            }
        },
        else => return error.UnsupportedOpcode,
    }

    return finalizeInstruction(address, ctx.bytes[0..ctx.cursor], mnemonic, operands, operand_count);
}

pub fn disassembleRange(
    allocator: std.mem.Allocator,
    binary: *const model.Binary,
    start_address: u64,
    max_bytes: usize,
) DisassembleError![]instruction.Instruction {
    const start_offset = binary.imageOffsetForAddress(start_address) orelse return error.AddressNotMapped;
    const tail = binary.image[start_offset..];
    const usable_len = if (max_bytes == 0) tail.len else @min(tail.len, max_bytes);
    const source = tail[0..usable_len];

    var items = std.array_list.Managed(instruction.Instruction).init(allocator);
    errdefer items.deinit();

    var cursor: usize = 0;
    while (cursor < source.len) {
        const decoded = try decodeInstruction(source[cursor..], start_address + cursor);
        try items.append(decoded);
        cursor += decoded.size;
        if (decoded.isReturn()) break;
        if (decoded.isUnconditionalBranch()) break;
    }

    return items.toOwnedSlice();
}

fn finalizeInstruction(
    address: u64,
    bytes: []const u8,
    mnemonic: instruction.Mnemonic,
    operands: [3]instruction.Operand,
    operand_count: u8,
) instruction.Instruction {
    var stored: [15]u8 = [_]u8{0} ** 15;
    std.mem.copyForwards(u8, stored[0..bytes.len], bytes);
    return .{
        .address = address,
        .size = @intCast(bytes.len),
        .bytes = stored,
        .mnemonic = mnemonic,
        .operands = operands,
        .operand_count = operand_count,
    };
}

fn parseModRm(ctx: *DecodeContext) DecodeError!ModRm {
    const byte = try ctx.readByte();
    return .{
        .mod = @intCast((byte >> 6) & 0x3),
        .reg = @intCast(((byte >> 3) & 0x7) | rexBit(ctx.rex.r, 0x8)),
        .rm = @intCast((byte & 0x7) | rexBit(ctx.rex.b, 0x8)),
        .raw_rm = @intCast(byte & 0x7),
    };
}

fn decodeRmOperand(ctx: *DecodeContext, modrm: ModRm, width: instruction.Width) DecodeError!instruction.Operand {
    if (modrm.mod == 0b11) {
        return registerOperand(modrm.rm, width);
    }

    var base: ?instruction.Register = null;
    var index: ?instruction.Register = null;
    var scale: u8 = 1;
    var displacement: i64 = 0;
    var rip_relative = false;

    if (modrm.raw_rm == 0b100) {
        const sib = try ctx.readByte();
        const sib_scale: u8 = @intCast((sib >> 6) & 0x3);
        const raw_index: u3 = @intCast((sib >> 3) & 0x7);
        const raw_base: u3 = @intCast(sib & 0x7);
        const index_code: u4 = @intCast(@as(u4, raw_index) | rexBit(ctx.rex.x, 0x8));
        const base_code: u4 = @intCast(@as(u4, raw_base) | rexBit(ctx.rex.b, 0x8));

        scale = switch (sib_scale) {
            0 => 1,
            1 => 2,
            2 => 4,
            3 => 8,
            else => unreachable,
        };

        if (!(raw_index == 0b100 and !ctx.rex.x)) {
            index = registerForCode(index_code);
        }

        if (modrm.mod == 0 and raw_base == 0b101 and !ctx.rex.b) {
            displacement = try ctx.readI32();
        } else {
            base = registerForCode(base_code);
            displacement = switch (modrm.mod) {
                0 => 0,
                1 => try ctx.readI8(),
                2 => try ctx.readI32(),
                else => return error.InvalidSib,
            };
        }
    } else if (modrm.mod == 0 and modrm.raw_rm == 0b101 and !ctx.rex.b) {
        rip_relative = true;
        displacement = try ctx.readI32();
    } else {
        base = registerForCode(modrm.rm);
        displacement = switch (modrm.mod) {
            0 => 0,
            1 => try ctx.readI8(),
            2 => try ctx.readI32(),
            else => return error.InvalidModRm,
        };
    }

    return .{ .memory = .{
        .base = base,
        .index = index,
        .scale = scale,
        .displacement = displacement,
        .width = width,
        .rip_relative = rip_relative,
    } };
}

fn operandWidth(rex: Rex) instruction.Width {
    return if (rex.w) .qword else .dword;
}

fn registerOperand(code: u8, width: instruction.Width) instruction.Operand {
    return .{ .register = .{
        .register = registerForCode(@intCast(code)),
        .width = width,
    } };
}

fn registerForCode(code: u4) instruction.Register {
    return switch (code) {
        0 => .rax,
        1 => .rcx,
        2 => .rdx,
        3 => .rbx,
        4 => .rsp,
        5 => .rbp,
        6 => .rsi,
        7 => .rdi,
        8 => .r8,
        9 => .r9,
        10 => .r10,
        11 => .r11,
        12 => .r12,
        13 => .r13,
        14 => .r14,
        15 => .r15,
    };
}

fn conditionalMnemonic(index: u8) instruction.Mnemonic {
    return switch (index) {
        0x0 => .jo,
        0x1 => .jno,
        0x2 => .jb,
        0x3 => .jae,
        0x4 => .je,
        0x5 => .jne,
        0x6 => .jbe,
        0x7 => .ja,
        0xc => .jl,
        0xd => .jge,
        0xe => .jle,
        0xf => .jg,
        0x8 => .js,
        0x9 => .jns,
        else => .jne,
    };
}

fn addRelative(base_address: u64, consumed: usize, displacement: anytype) u64 {
    const base_signed: i128 = base_address;
    const consumed_signed: i128 = @intCast(consumed);
    const disp_signed: i128 = displacement;
    return @intCast(base_signed + consumed_signed + disp_signed);
}

fn rexBit(set: bool, value: u8) u8 {
    return if (set) value else 0;
}

test "decodes a typical function prologue" {
    const bytes = [_]u8{
        0x55,
        0x48, 0x89, 0xe5,
        0x48, 0x83, 0xec, 0x20,
        0x90,
        0xc9,
        0xc3,
    };

    const push = try decodeInstruction(bytes[0..], 0x401000);
    try std.testing.expectEqual(instruction.Mnemonic.push, push.mnemonic);
    try std.testing.expectEqual(@as(u8, 1), push.size);

    const mov = try decodeInstruction(bytes[1..], 0x401001);
    try std.testing.expectEqual(instruction.Mnemonic.mov, mov.mnemonic);
    try std.testing.expectEqual(@as(u8, 3), mov.size);

    const sub = try decodeInstruction(bytes[4..], 0x401004);
    try std.testing.expectEqual(instruction.Mnemonic.sub, sub.mnemonic);
    try std.testing.expectEqual(@as(u8, 4), sub.size);
}

test "decodes relative control flow" {
    const call_bytes = [_]u8{ 0xe8, 0x05, 0x00, 0x00, 0x00 };
    const call = try decodeInstruction(&call_bytes, 0x1000);
    try std.testing.expectEqual(instruction.Mnemonic.call, call.mnemonic);
    try std.testing.expectEqual(@as(u64, 0x100a), call.branchTarget().?);

    const jne_bytes = [_]u8{ 0x75, 0xfa };
    const jne = try decodeInstruction(&jne_bytes, 0x2008);
    try std.testing.expectEqual(instruction.Mnemonic.jne, jne.mnemonic);
    try std.testing.expectEqual(@as(u64, 0x2004), jne.branchTarget().?);
}
