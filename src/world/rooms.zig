const std = @import("std");
const zalg = @import("zalgebra");

const Transform = @import("../graphics/Transform.zig");

const asBytes = std.mem.asBytes;
const hash = std.hash.Wyhash.hash;
const pi = std.math.pi;

// same order as Move: left, right, up, down, straight
const weights = [_]u64{ 2, 2, 1, 1, 1 };
// same order as LightKind: none, ceiling, lamp
const light_weights = [_]u64{ 1, 3, 2 };
// a different seed, so lights don't follow the moves
const light_salt: u64 = 0x9e3779b97f4a7c15;

pub const cell_width: f32 = 400;
pub const cell_height: f32 = 300;
// must match the generated room models
pub const corridor_width: f32 = 350;

pub const Move = enum { left, right, up, down, straight };
pub const LightKind = enum { none, ceiling, lamp };
pub const Facing = enum { north, east, south, west };
pub const Cell = struct { x: i32, y: i32, z: i32 };
pub const RoomNode = struct { entry: Cell, facing: Facing };
pub const RoomMesh = enum { straight, turn, stairs };
pub const Room = struct {
    n: i64,
    node: RoomNode,
    move: Move,
    // drawn only through this stencil portal, 0 for none
    portal_id: u8 = 0,
    // shares a cell with that portal's rooms, so drawn everywhere except through it
    exclude_id: u8 = 0,
};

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

// the cell behind the entry, facing back the way it came
pub fn turnedAround(node: RoomNode) RoomNode {
    const facing = opposite(node.facing);
    return .{ .entry = step(node.entry, facing), .facing = facing };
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

pub fn meshFor(move: Move) RoomMesh {
    return switch (move) {
        .straight => .straight,
        .left, .right => .turn,
        .up, .down => .stairs,
    };
}

pub fn meshPath(mesh: RoomMesh) []const u8 {
    return switch (mesh) {
        .straight => "models/rooms/room_straight.obj",
        .turn => "models/rooms/room_turn.obj",
        .stairs => "models/rooms/room_stairs.obj",
    };
}

pub fn transformFor(node: RoomNode, move: Move) Transform {
    var position: zalg.Vec3 = .new(
        @as(f32, @floatFromInt(node.entry.x)) * cell_width,
        @as(f32, @floatFromInt(node.entry.y)) * cell_height,
        @as(f32, @floatFromInt(node.entry.z)) * cell_width,
    );
    if (move == .down) position.data[1] -= cell_height;
    const angle: f32 = switch (node.facing) {
        .north => 0,
        .east => -pi / 2.0,
        .south => pi,
        .west => pi / 2.0,
    };
    const extra: f32 = switch (move) {
        .straight, .right, .up => 0,
        .down => pi,
        .left => -pi / 2.0,
    };
    return .{
        .position = position,
        .rotation = zalg.Vec3.new(0, angle + extra, 0),
    };
}

pub fn sharesCell(a: Room, b: Room) bool {
    var a_buf: [2]Cell = undefined;

    for (cells(a, &a_buf)) |a_cell| {
        if (contains(b, a_cell)) return true;
    }
    return false;
}

pub fn contains(room: Room, cell: Cell) bool {
    var buf: [2]Cell = undefined;
    for (cells(room, &buf)) |room_cell| {
        if (std.meta.eql(cell, room_cell)) return true;
    }
    return false;
}

fn cells(room: Room, buf: *[2]Cell) []Cell {
    buf[0] = room.node.entry;

    var other = room.node.entry;
    switch (room.move) {
        .up => other.y += 1,
        .down => other.y -= 1,
        else => return buf[0..1],
    }
    buf[1] = other;
    return buf[0..2];
}

pub fn cellAt(position: zalg.Vec3) Cell {
    return Cell{
        .x = @intFromFloat(@floor((position.x() + (cell_width / 2)) / cell_width)),
        .y = @intFromFloat(@floor(position.y() / cell_height)),
        .z = @intFromFloat(@floor((position.z() + (cell_width / 2)) / cell_width)),
    };
}

pub fn lightFor(seed: u64, n: i64) LightKind {
    const index = pickWeighted(&light_weights, hash(seed ^ light_salt, asBytes(&n)));
    return @fromBackingInt(@intCast(index));
}

// stairs have no flat floor for a lamp, so theirs hangs from the ceiling too
pub fn lightPosition(room: Room, kind: LightKind) zalg.Vec3 {
    const stairs = meshFor(room.move) == .stairs;
    const height: f32 = if (stairs) 2 * cell_height else cell_height;
    const local = if (kind == .lamp and !stairs)
        zalg.Vec4.new(corridor_width / 2 - 40, 120, 0, 1)
    else
        zalg.Vec4.new(0, height - 20, 0, 1);
    const world = transformFor(room.node, room.move).matrix().mulByVec4(local);
    return zalg.Vec3.new(world.x(), world.y(), world.z());
}

fn pickWeighted(table: []const u64, value: u64) usize {
    var total: u64 = 0;
    for (table) |x| total += x;
    const rand = value % total;

    var p: u64 = 0;
    for (table, 0..) |x, i| {
        if (p + x > rand) return i;
        p += x;
    }
    unreachable;
}
