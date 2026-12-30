const std = @import("std");
const zalg = @import("zalgebra");

const rooms = @import("rooms.zig");
const obj_loader = @import("../graphics/obj_loader.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const RenderContext = @import("../graphics/RenderContext.zig");
const Shader = @import("../graphics/opengl/Shader.zig");
const TextureManager = @import("../graphics/TextureManager.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const RoomNode = rooms.RoomNode;
const Facing = rooms.Facing;
const Cell = rooms.Cell;
const Move = rooms.Move;
const Room = rooms.Room;

const RoomChain = @This();

// most rooms drawn at once, the window rules stop well before this
pub const max_visible = 32;

const Meshes = std.EnumArray(rooms.RoomMesh, *StaticModel);

seed: u64,
// the room the player is in, and where it is
current_n: i64 = 0,
current: RoomNode = .{
    .entry = .{ .x = 0, .y = 0, .z = 0 },
    .facing = .north,
},
// each mesh is loaded once and drawn at every room that uses it
meshes: Meshes,
visible: ArrayList(Room) = .empty,

pub fn init(
    io: Io,
    allocator: Allocator,
    program: *Shader,
    depth_program: *Shader,
    textures: *TextureManager,
    seed: u64,
) !RoomChain {
    var meshes: Meshes = .initUndefined();
    var loaded: usize = 0;
    errdefer for (std.enums.values(rooms.RoomMesh)[0..loaded]) |mesh| {
        meshes.get(mesh).sceneObject().deinit(allocator);
    };

    for (std.enums.values(rooms.RoomMesh)) |mesh| {
        // the meshes are on the GPU after init, so the CPU model can go
        var model = try obj_loader.load(io, allocator, rooms.meshPath(mesh));
        defer model.deinit();

        meshes.set(mesh, try StaticModel.init(allocator, program, depth_program, textures, &model));
        loaded += 1;
    }

    var self: RoomChain = .{
        .seed = seed,
        .meshes = meshes,
    };
    errdefer self.visible.deinit(allocator);

    // reserved up front, so update never allocates
    try self.visible.ensureTotalCapacity(allocator, max_visible);

    self.updateVisible();

    return self;
}

pub fn update(self: *RoomChain, camera_position: zalg.Vec3) void {
    const old_n = self.current_n;
    const camera_cell = rooms.cellAt(camera_position);
    const next_room = Room{
        .n = self.current_n + 1,
        .node = rooms.next(
            self.current,
            rooms.moveFor(self.seed, self.current_n),
        ),
        .move = rooms.moveFor(self.seed, self.current_n + 1),
    };
    const prev_room = Room{
        .n = self.current_n - 1,
        .node = rooms.prev(
            self.current,
            rooms.moveFor(self.seed, self.current_n - 1),
        ),
        .move = rooms.moveFor(self.seed, self.current_n - 1),
    };
    if (rooms.contains(next_room, camera_cell)) {
        self.current = next_room.node;
        self.current_n = next_room.n;
    } else if (rooms.contains(prev_room, camera_cell)) {
        self.current = prev_room.node;
        self.current_n = prev_room.n;
    }

    self.updateVisible();
    // DEBUG
    if (self.current_n != old_n) {
        for (self.visible.items) |room| {
            std.debug.print("{d}: {t} at ({d},{d},{d})\n", .{
                room.n, room.move, room.node.entry.x, room.node.entry.y, room.node.entry.z,
            });
        }
        std.debug.print("--\n", .{});
    }
}

const WalkDir = enum { forward, backward };
const Walker = struct {
    dir: WalkDir,
    n: i64,
    node: RoomNode,
    stop_after: bool = false,
    done: bool = false,
    count: usize = 0,

    fn init(dir: WalkDir, n: i64, node: RoomNode) Walker {
        return .{ .dir = dir, .n = n, .node = node };
    }

    fn step(self: *Walker, chain: *RoomChain) void {
        if (self.count >= max_visible / 2) {
            self.done = true;
            return;
        }
        const move = rooms.moveFor(chain.seed, self.n);

        if (self.dir == .backward) self.node = rooms.prev(self.node, move);

        const this = Room{ .n = self.n, .node = self.node, .move = move };

        for (chain.visible.items) |other| {
            if (rooms.sharesCell(this, other)) {
                self.done = true;
                return;
            }
        }

        chain.visible.appendAssumeCapacity(this);
        self.count += 1;

        if (self.stop_after) {
            self.done = true;
            return;
        }
        if (rooms.meshFor(move) == .turn and this.n != chain.current_n) self.stop_after = true;

        if (self.dir == .forward) self.node = rooms.next(self.node, move);
        if (self.dir == .forward) self.n += 1 else self.n -= 1;
    }
};

fn updateVisible(self: *RoomChain) void {
    self.visible.clearRetainingCapacity();
    var forward = Walker.init(.forward, self.current_n, self.current);
    var backward = Walker.init(.backward, self.current_n - 1, self.current);
    while (!forward.done or !backward.done) {
        if (!forward.done) forward.step(self);
        if (!backward.done) backward.step(self);
    }
}

pub fn render(self: *const RoomChain, ctx: RenderContext) void {
    for (self.visible.items) |room| {
        const model = self.placeMesh(room);
        model.sceneObject().render(ctx);
    }
}

pub fn renderShadow(self: *const RoomChain, ctx: RenderContext) void {
    for (self.visible.items) |room| {
        const model = self.placeMesh(room);
        model.sceneObject().renderShadow(ctx);
    }
}

pub fn deinit(self: *RoomChain, allocator: Allocator) void {
    for (std.enums.values(rooms.RoomMesh)) |mesh| {
        self.meshes.get(mesh).sceneObject().deinit(allocator);
    }
    self.visible.deinit(allocator);
}

fn placeMesh(self: *const RoomChain, room: Room) *StaticModel {
    const model = self.meshes.get(rooms.meshFor(room.move));
    model.transform = rooms.transformFor(room.node, room.move);
    return model;
}
