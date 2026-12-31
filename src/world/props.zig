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
        .ceiling_light => .{ .offset = zalg.Vec3.new(0, -30, 0), .intensity = zalg.Vec3.new(1.4e5, 1.33e5, 1.12e5) },
        .floor_lamp => .{ .offset = zalg.Vec3.new(0, 150, 0), .intensity = zalg.Vec3.new(5.5e4, 4.8e4, 3.5e4) },
        .table_lamp => .{ .offset = zalg.Vec3.new(0, 24, 0), .intensity = zalg.Vec3.new(2e4, 1.75e4, 1.2e4) },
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
    // a random number of its own, for later per item variety
    variant: u32 = 0,
};

// 6 wall slots of up to 3 props each, plus the ceiling
pub const max_per_room = 20;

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

const props_salt: u64 = 0x94d049bb133111eb;
const empty_chance: f32 = 1.0 / 3.0;
const dark_chance: f32 = 1.0 / 6.0;
const below_hung_chance: f32 = 0.5;

const wall_categories = [_]Category{ .big_standing, .big_hung, .small_hung };
const hung_categories = [_]Category{ .big_hung, .small_hung };

// a spot on a wall, +z of the slot points into the room
const Slot = struct {
    position: zalg.Vec3,
    yaw: f32,
    allows: []const Category,
};

const wall_x = rooms.corridor_width / 2;

const straight_slots = sideWallSlots(&wall_categories);
const stairs_slots = sideWallSlots(&hung_categories);
const turn_slots = [_]Slot{
    .{ .position = zalg.Vec3.new(-wall_x, 0, -75), .yaw = west_wall_yaw, .allows = &wall_categories },
    .{ .position = zalg.Vec3.new(-wall_x, 0, 75), .yaw = west_wall_yaw, .allows = &wall_categories },
    .{ .position = zalg.Vec3.new(-75, 0, -wall_x), .yaw = 0, .allows = &wall_categories },
    .{ .position = zalg.Vec3.new(75, 0, -wall_x), .yaw = 0, .allows = &wall_categories },
};

// three on each side wall, clear of the arches at either end
fn sideWallSlots(comptime allows: []const Category) [6]Slot {
    var slots: [6]Slot = undefined;
    for ([_]f32{ -100, 0, 100 }, 0..) |z, i| {
        slots[i] = .{ .position = zalg.Vec3.new(-wall_x, 0, z), .yaw = west_wall_yaw, .allows = allows };
        slots[i + 3] = .{ .position = zalg.Vec3.new(wall_x, 0, z), .yaw = east_wall_yaw, .allows = allows };
    }
    return slots;
}

fn slotsFor(mesh: rooms.RoomMesh) []const Slot {
    return switch (mesh) {
        .straight => &straight_slots,
        .turn => &turn_slots,
        .stairs => &stairs_slots,
    };
}

// how far a standing prop stands out from the wall
fn standOff(kind: PropKind) f32 {
    return switch (kind) {
        .crate => 35,
        .tall_vase => 28,
        .floor_lamp => 70,
        else => 20,
    };
}

fn itemsIn(comptime wanted: Category) []const PropKind {
    comptime var items: []const PropKind = &.{};
    inline for (comptime std.enums.values(PropKind)) |kind| {
        if (comptime category(kind) == wanted) items = items ++ &[_]PropKind{kind};
    }
    return items;
}

const Ground = enum { own, slot };

const Filler = struct {
    room: rooms.Room,
    random: std.Random,
    list: *PropList,
    allow_light: bool,

    // an equal chance of each item in the category, lights only while the room still allows one
    fn pick(self: *Filler, wanted: Category) ?PropKind {
        var candidates: [max_per_room]PropKind = undefined;
        var count: usize = 0;
        switch (wanted) {
            inline else => |c| for (itemsIn(c)) |kind| {
                if (bulb(kind) != null and !self.allow_light) continue;
                if (kind == .mirror_full and self.onStairs()) continue;
                candidates[count] = kind;
                count += 1;
            },
        }
        if (count == 0) return null;

        const kind = candidates[self.random.uintLessThan(usize, count)];
        if (bulb(kind) != null) self.allow_light = false;
        return kind;
    }

    // offset is in the slot's space. y is measured up from the floor, under the prop itself
    // when standing on the floor, or under the slot when on the wall, so a shelf's items line up
    fn place(self: *Filler, slot: Slot, kind: PropKind, offset: zalg.Vec3, yaw: f32, ground: Ground) void {
        const sin = @sin(slot.yaw);
        const cos = @cos(slot.yaw);
        const x = slot.position.x() + offset.x() * cos + offset.z() * sin;
        const z = slot.position.z() - offset.x() * sin + offset.z() * cos;
        const ground_z = if (ground == .own) z else slot.position.z();
        const y = floorHeight(self.room, ground_z) + offset.y();
        self.list.add(.{
            .kind = kind,
            .position = zalg.Vec3.new(x, y, z),
            .yaw = yaw,
            .variant = self.random.int(u32),
        });
    }

    fn fillSlot(self: *Filler, slot: Slot) void {
        if (self.random.float(f32) < empty_chance) return;

        const wanted = slot.allows[self.random.uintLessThan(usize, slot.allows.len)];
        const kind = self.pick(wanted) orelse return;

        switch (wanted) {
            .big_standing => self.place(slot, kind, zalg.Vec3.new(0, 0, standOff(kind)), self.standingYaw(slot, kind), .own),
            .big_hung => {
                self.place(slot, kind, zalg.Vec3.zero(), slot.yaw, .slot);
                if (kind == .shelf) self.fillShelf(slot);
            },
            .small_hung => {
                self.place(slot, kind, zalg.Vec3.zero(), slot.yaw, .slot);
                if (self.random.float(f32) < below_hung_chance and !self.onStairs()) {
                    const below = self.pick(.small_standing) orelse return;
                    self.place(slot, below, zalg.Vec3.new(0, 0, standOff(below)), self.standingYaw(slot, below), .own);
                }
            },
            .small_standing, .ceiling => unreachable,
        }
    }

    // a shelf always has room for a small item at each end
    fn fillShelf(self: *Filler, slot: Slot) void {
        for ([_]f32{ -35, 35 }) |x| {
            if (self.random.float(f32) < empty_chance) continue;
            const kind = self.pick(.small_standing) orelse continue;
            self.place(slot, kind, zalg.Vec3.new(x, shelf_top, 12), self.standingYaw(slot, kind), .slot);
        }
    }

    // square props face the wall so their corners stay out of it, round ones turn freely
    fn standingYaw(self: *Filler, slot: Slot, kind: PropKind) f32 {
        if (kind == .crate) return slot.yaw;
        return self.random.float(f32) * 2 * pi;
    }

    fn onStairs(self: *const Filler) bool {
        return rooms.meshFor(self.room.move) == .stairs;
    }
};

// fills the room's slots from its own rng, so a room is the same every time it is seen.
// a dark room gets no light giving props, a lit one keeps its lamp or gets a ceiling light
pub fn fill(seed: u64, room: rooms.Room, list: *PropList) void {
    var prng = std.Random.DefaultPrng.init(std.hash.Wyhash.hash(seed ^ props_salt, std.mem.asBytes(&room.n)));
    const random = prng.random();

    const dark = random.float(f32) < dark_chance;
    var filler: Filler = .{ .room = room, .random = random, .list = list, .allow_light = !dark };

    for (slotsFor(rooms.meshFor(room.move))) |slot| filler.fillSlot(slot);

    if (filler.allow_light) {
        const ceiling: f32 = if (filler.onStairs()) 2 * rooms.cell_height else rooms.cell_height;
        list.add(.{ .kind = .ceiling_light, .position = zalg.Vec3.new(0, ceiling, 0), .variant = random.int(u32) });
    }
}
