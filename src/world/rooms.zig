const std = @import("std");
const asBytes = std.mem.asBytes;
const hash = std.hash.Wyhash.hash;

// same order as Move: left, right, up, down, straight
const weights = [_]u64{ 2, 2, 1, 1, 1 };

pub const Move = enum { left, right, up, down, straight };
pub const Facing = enum { north, east, south, west };
pub const Cell = struct { x: i32, y: i32, z: i32 };
pub const RoomNode = struct { entry: Cell, facing: Facing };

pub fn moveFor(seed: u64, n: i64) Move {
    const hash_value = hash(seed, asBytes(&n));
    var total: u64 = 0;
    for (weights) |x| total += x;
    const rand: u64 = hash_value % total;

    var p: u64 = 0;
    for (weights, 0..) |x, i| {
        if (p + x > rand) {
            return @fromBackingInt(@intCast(i));
        } else p += x;
    }
    unreachable;
}

fn turnLeft(current: Facing) Facing {
    return switch (current) {
        .north => .west,
        .west => .south,
        .south => .east,
        .east => .north,
    };
}

fn turnRight(current: Facing) Facing {
    return switch (current) {
        .north => .east,
        .east => .south,
        .south => .west,
        .west => .north,
    };
}

fn opposite(current: Facing) Facing {
    return switch (current) {
        .north => .south,
        .east => .west,
        .south => .north,
        .west => .east,
    };
}

fn step(cell: Cell, facing: Facing) Cell {
    var moved = cell;
    switch (facing) {
        .north => moved.z -= 1,
        .east => moved.x += 1,
        .south => moved.z += 1,
        .west => moved.x -= 1,
    }
    return moved;
}

pub fn next(prev_node: RoomNode, move: Move) RoomNode {
    const facing = switch (move) {
        .left => turnLeft(prev_node.facing),
        .right => turnRight(prev_node.facing),
        else => prev_node.facing,
    };

    var entry = step(prev_node.entry, facing);

    switch (move) {
        .up => entry.y += 1,
        .down => entry.y -= 1,
        else => {},
    }
    return .{ .entry = entry, .facing = facing };
}

pub fn prev(next_node: RoomNode, move: Move) RoomNode {
    const opp_facing = opposite(next_node.facing);
    var entry = step(next_node.entry, opp_facing);
    switch (move) {
        .up => entry.y -= 1,
        .down => entry.y += 1,
        else => {},
    }

    const facing = switch (move) {
        .left => turnRight(next_node.facing),
        .right => turnLeft(next_node.facing),
        else => next_node.facing,
    };

    return .{ .entry = entry, .facing = facing };
}
