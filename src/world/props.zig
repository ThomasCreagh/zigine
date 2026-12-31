const std = @import("std");
const zalg = @import("zalgebra");

const rooms = @import("rooms.zig");
const Transform = @import("../graphics/Transform.zig");

const pi = std.math.pi;

// standing props have their origin on the floor at the centre of their footprint,
// wall props on the wall surface at floor level sticking out along +z,
// ceiling props on the ceiling hanging down
pub const PropKind = enum {
    pot,
    glass_sphere,
    table_lamp,
    crate,
    tall_vase,
    floor_lamp,
    mirror_head,
    picture,
    mirror_full,
    shelf,
    ceiling_light,
};

pub const Category = enum { small_standing, big_standing, small_hung, big_hung, ceiling };

pub fn category(kind: PropKind) Category {
    return switch (kind) {
        .pot, .glass_sphere, .table_lamp => .small_standing,
        .crate, .tall_vase, .floor_lamp => .big_standing,
        .mirror_head, .picture => .small_hung,
        .mirror_full, .shelf => .big_hung,
        .ceiling_light => .ceiling,
    };
}

pub fn meshPath(kind: PropKind) []const u8 {
    return switch (kind) {
        inline else => |k| "models/props/" ++ @tagName(k) ++ ".obj",
    };
}

// where a light giving prop's light comes from, in the prop's own space
pub const Bulb = struct { offset: zalg.Vec3, intensity: zalg.Vec3 };

pub fn bulb(kind: PropKind) ?Bulb {
    return switch (kind) {
        .ceiling_light => .{ .offset = zalg.Vec3.new(0, -30, 0), .intensity = zalg.Vec3.new(2e5, 1.9e5, 1.6e5) },
        .floor_lamp => .{ .offset = zalg.Vec3.new(0, 150, 0), .intensity = zalg.Vec3.new(8e4, 7e4, 5e4) },
        .table_lamp => .{ .offset = zalg.Vec3.new(0, 24, 0), .intensity = zalg.Vec3.new(3e4, 2.6e4, 1.8e4) },
        else => null,
    };
}

// small standing props on a shelf stand at this height above the shelf's origin
pub const shelf_top: f32 = 114;

// the floor under a point in the room's own space, the tread for stairs
pub fn floorHeight(room: rooms.Room, z: f32) f32 {
    if (rooms.meshFor(room.move) != .stairs) return rooms.floor_height;

    const steps = 10;
    const run = rooms.cell_width / steps;
    const rise = rooms.cell_height / steps;
    // treads start at the south edge (+z) and climb northwards
    const step = std.math.clamp(@floor((rooms.cell_width / 2 - z) / run), 0, steps - 1);
    return (step + 1) * rise;
}

// in the room's own space, the same as its mesh: entering moving north from the south
pub const Prop = struct {
    kind: PropKind,
    position: zalg.Vec3,
    yaw: f32 = 0,
};

pub const max_per_room = 12;

pub const PropList = struct {
    items: [max_per_room]Prop = undefined,
    len: usize = 0,

    pub fn add(self: *PropList, prop: Prop) void {
        std.debug.assert(self.len < max_per_room);
        self.items[self.len] = prop;
        self.len += 1;
    }

    pub fn slice(self: *const PropList) []const Prop {
        return self.items[0..self.len];
    }
};

pub fn worldTransform(room: rooms.Room, prop: Prop) Transform {
    const room_transform = rooms.transformFor(room.node, room.move);
    const local = zalg.Vec4.new(prop.position.x(), prop.position.y(), prop.position.z(), 1);
    const world = room_transform.matrix().mulByVec4(local);
    return .{
        .position = zalg.Vec3.new(world.x(), world.y(), world.z()),
        .rotation = zalg.Vec3.new(0, room_transform.rotation.y() + prop.yaw, 0),
    };
}

pub fn bulbPosition(room: rooms.Room, prop: Prop, light: Bulb) zalg.Vec3 {
    const offset = zalg.Vec4.new(light.offset.x(), light.offset.y(), light.offset.z(), 1);
    const world = worldTransform(room, prop).matrix().mulByVec4(offset);
    return zalg.Vec3.new(world.x(), world.y(), world.z());
}

// facing into the room from the west (-x) and east (+x) walls
pub const west_wall_yaw: f32 = pi / 2.0;
pub const east_wall_yaw: f32 = -pi / 2.0;

// TODO (yours): fill the room's slots from its own rng, following the slot tree.
// at most one prop with a bulb per room, its bulb is the room's light.
// placeholder: one fixed layout per room type, just to show the props
pub fn fill(seed: u64, room: rooms.Room, list: *PropList) void {
    _ = seed;
    const wall_x = rooms.corridor_width / 2;
    switch (rooms.meshFor(room.move)) {
        .straight => {
            list.add(.{ .kind = .ceiling_light, .position = zalg.Vec3.new(0, rooms.cell_height, 0) });
            list.add(.{ .kind = .shelf, .position = zalg.Vec3.new(-wall_x, 0, -80), .yaw = west_wall_yaw });
            list.add(.{ .kind = .pot, .position = zalg.Vec3.new(-wall_x + 12, shelf_top, -110) });
            list.add(.{ .kind = .glass_sphere, .position = zalg.Vec3.new(-wall_x + 12, shelf_top, -60) });
            list.add(.{ .kind = .mirror_full, .position = zalg.Vec3.new(wall_x, 0, 60), .yaw = east_wall_yaw });
            list.add(.{ .kind = .crate, .position = zalg.Vec3.new(wall_x - 32, 0, -100) });
        },
        .turn => {
            list.add(.{ .kind = .floor_lamp, .position = zalg.Vec3.new(-wall_x + 30, 0, -wall_x + 30) });
            list.add(.{ .kind = .tall_vase, .position = zalg.Vec3.new(-wall_x + 25, 0, 120) });
            list.add(.{ .kind = .mirror_head, .position = zalg.Vec3.new(0, 0, -wall_x), .yaw = 0 });
        },
        .stairs => {
            list.add(.{ .kind = .picture, .position = zalg.Vec3.new(-wall_x, 160, 0), .yaw = west_wall_yaw });
        },
    }
}
