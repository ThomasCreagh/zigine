const std = @import("std");
const rooms = @import("zigine").rooms;

const testing = std.testing;

const start: rooms.RoomNode = .{
    .entry = .{ .x = 3, .y = -2, .z = 7 },
    .facing = .north,
};

test "prev undoes next for every facing and move" {
    for (std.enums.values(rooms.Facing)) |facing| {
        for (std.enums.values(rooms.Move)) |move| {
            const node: rooms.RoomNode = .{ .entry = start.entry, .facing = facing };
            try testing.expectEqual(node, rooms.prev(rooms.next(node, move), move));
        }
    }
}

test "walking forward then back returns to the start" {
    const seed: u64 = 42;
    const length: i64 = 100;

    var node = start;
    var n: i64 = 0;
    while (n < length) : (n += 1) {
        node = rooms.next(node, rooms.moveFor(seed, n));
    }

    // going back from room n+1 uses room n's move
    while (n > 0) : (n -= 1) {
        node = rooms.prev(node, rooms.moveFor(seed, n - 1));
    }

    try testing.expectEqual(start, node);
}

test "moveFor is the same for the same seed and n" {
    var n: i64 = -50;
    while (n < 50) : (n += 1) {
        try testing.expectEqual(rooms.moveFor(1, n), rooms.moveFor(1, n));
    }
}

test "moveFor roughly follows the weights" {
    var counts: [5]u32 = @splat(0);
    var n: i64 = 0;
    while (n < 70_000) : (n += 1) {
        counts[@backingInt(rooms.moveFor(42, n))] += 1;
    }

    // weights 2, 2, 1, 1, 1 out of 7, so 20000 or 10000 each, within 5%
    const expected = [_]u32{ 20_000, 20_000, 10_000, 10_000, 10_000 };
    for (counts, expected) |count, want| {
        try testing.expect(count > want * 95 / 100 and count < want * 105 / 100);
    }
}
