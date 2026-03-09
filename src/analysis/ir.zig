const instruction = @import("../arch/x86_64/instruction.zig");

pub const Value = union(enum) {
    register: instruction.RegisterOperand,
    immediate: i64,
    memory: instruction.Memory,
    target: u64,
};

pub const Opcode = enum {
    add,
    address_of,
    assign,
    branch,
    call,
    cbranch,
    cmp,
    leave,
    nop,
    pop,
    push,
    ret,
    store,
    sub,
    @"test",
    xor,
};

pub const Op = struct {
    address: u64,
    opcode: Opcode,
    output: ?Value = null,
    args: [3]Value = undefined,
    arg_count: u8 = 0,
    condition: ?instruction.Mnemonic = null,
};

pub fn valueFromOperand(operand: instruction.Operand) Value {
    return switch (operand) {
        .register => |value| .{ .register = value },
        .immediate => |value| .{ .immediate = value.value },
        .memory => |value| .{ .memory = value },
        .relative => |value| .{ .target = value.target },
    };
}

