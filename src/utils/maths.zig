const std = @import("std");
const pow = std.math.pow;
const e = std.math.e;

pub fn sigmoid(comptime T: type, x: T, c1: T, c2: T) T {
    return 1 / (1 + pow(T, e, (-c1 * (x - c2))));
}
