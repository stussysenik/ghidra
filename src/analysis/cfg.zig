pub const BasicBlock = struct {
    start_address: u64,
    end_address: u64,
    successors: [2]u64 = .{ 0, 0 },
    successor_count: u8 = 0,

    pub fn addSuccessor(self: *BasicBlock, target: u64) void {
        for (self.successors[0..self.successor_count]) |existing| {
            if (existing == target) return;
        }
        if (self.successor_count < self.successors.len) {
            self.successors[self.successor_count] = target;
            self.successor_count += 1;
        }
    }
};

