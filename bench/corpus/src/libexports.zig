export fn add(a: i64, b: i64) i64 {
    return a + b;
}

export fn mul(a: i64, b: i64) i64 {
    return a * b;
}

export fn mix(a: u64, b: u64) u64 {
    var state = a ^ (b << 7);
    state *%= 0x9e3779b97f4a7c15;
    state ^= state >> 29;
    state *%= 0xbf58476d1ce4e5b9;
    state ^= state >> 31;
    return state;
}
