const std = @import("std");

pub const Width = enum {
    byte,
    word,
    dword,
    qword,
};

pub const Register = enum(u8) {
    rax,
    rcx,
    rdx,
    rbx,
    rsp,
    rbp,
    rsi,
    rdi,
    r8,
    r9,
    r10,
    r11,
    r12,
    r13,
    r14,
    r15,
    rip,
};

pub const RegisterOperand = struct {
    register: Register,
    width: Width,
};

pub const Immediate = struct {
    value: i64,
    width: Width,
};

pub const RelativeTarget = struct {
    target: u64,
    width: Width,
};

pub const Memory = struct {
    base: ?Register,
    index: ?Register,
    scale: u8,
    displacement: i64,
    width: Width,
    rip_relative: bool,
};

pub const Operand = union(enum) {
    register: RegisterOperand,
    immediate: Immediate,
    memory: Memory,
    relative: RelativeTarget,
};

pub const Mnemonic = enum {
    add,
    call,
    cmp,
    ja,
    jae,
    jb,
    jbe,
    je,
    jg,
    jge,
    jl,
    jle,
    jmp,
    jne,
    jno,
    jo,
    jns,
    js,
    lea,
    leave,
    mov,
    nop,
    pop,
    push,
    ret,
    sub,
    @"test",
    xor,
};

pub const Instruction = struct {
    address: u64,
    size: u8,
    bytes: [15]u8,
    mnemonic: Mnemonic,
    operands: [3]Operand,
    operand_count: u8,

    pub fn endAddress(self: Instruction) u64 {
        return self.address + self.size;
    }

    pub fn bytesSlice(self: *const Instruction) []const u8 {
        return self.bytes[0..self.size];
    }

    pub fn isConditionalBranch(self: Instruction) bool {
        return switch (self.mnemonic) {
            .ja, .jae, .jb, .jbe, .je, .jg, .jge, .jl, .jle, .jne, .jno, .jo, .jns, .js => true,
            else => false,
        };
    }

    pub fn isUnconditionalBranch(self: Instruction) bool {
        return self.mnemonic == .jmp;
    }

    pub fn isCall(self: Instruction) bool {
        return self.mnemonic == .call;
    }

    pub fn isReturn(self: Instruction) bool {
        return self.mnemonic == .ret;
    }

    pub fn branchTarget(self: Instruction) ?u64 {
        if (self.operand_count == 0) return null;
        return switch (self.operands[0]) {
            .relative => |target| target.target,
            else => null,
        };
    }
};

pub fn mnemonicName(mnemonic: Mnemonic) []const u8 {
    return @tagName(mnemonic);
}

pub fn registerName(register: Register) []const u8 {
    return @tagName(register);
}

pub fn widthName(width: Width) []const u8 {
    return switch (width) {
        .byte => "byte",
        .word => "word",
        .dword => "dword",
        .qword => "qword",
    };
}

pub fn formatInstruction(writer: anytype, instruction: Instruction) !void {
    try writer.print("{x:0>8}: {s}", .{ instruction.address, mnemonicName(instruction.mnemonic) });
    if (instruction.operand_count == 0) return;

    try writer.writeAll(" ");
    for (instruction.operands[0..instruction.operand_count], 0..) |operand, index| {
        if (index != 0) try writer.writeAll(", ");
        try formatOperand(writer, operand);
    }
}

pub fn formatOperand(writer: anytype, operand: Operand) !void {
    switch (operand) {
        .register => |reg| try writer.print("{s}", .{registerName(reg.register)}),
        .immediate => |imm| try writer.print("0x{x}", .{@as(u64, @bitCast(imm.value))}),
        .relative => |rel| try writer.print("0x{x}", .{rel.target}),
        .memory => |mem| {
            try writer.print("{s} ptr [", .{widthName(mem.width)});
            var wrote_any = false;
            if (mem.rip_relative) {
                try writer.writeAll("rip");
                wrote_any = true;
            } else if (mem.base) |base| {
                try writer.print("{s}", .{registerName(base)});
                wrote_any = true;
            }
            if (mem.index) |index| {
                if (wrote_any) try writer.writeAll(" + ");
                try writer.print("{s}", .{registerName(index)});
                if (mem.scale > 1) try writer.print("*{d}", .{mem.scale});
                wrote_any = true;
            }
            if (mem.displacement != 0 or !wrote_any) {
                if (wrote_any and mem.displacement >= 0) {
                    try writer.writeAll(" + ");
                } else if (wrote_any and mem.displacement < 0) {
                    try writer.writeAll(" - ");
                }
                const value = if (mem.displacement < 0) -mem.displacement else mem.displacement;
                try writer.print("0x{x}", .{@as(u64, @intCast(value))});
            }
            try writer.writeAll("]");
        },
    }
}
