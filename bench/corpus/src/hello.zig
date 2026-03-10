fn fib(n: u32) u32 {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}

export fn warmupScore(seed: u32) u32 {
    var total: u32 = 0;
    var value = seed;
    var index: u32 = 0;
    while (index < 16) : (index += 1) {
        value = value *% 1664525 +% 1013904223;
        total +%= (value >> 8) ^ fib(index % 8);
    }
    return total;
}

pub fn main() void {
    _ = warmupScore(7);
}
