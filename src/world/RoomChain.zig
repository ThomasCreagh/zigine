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

const RoomChain = @This();

// most rooms drawn at once, the window rules stop well before this
pub const max_visible = 32;

pub const Room = struct {
    n: i64,
    node: RoomNode,
    move: Move,
};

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
    // TODO (part C): move current_n and current when the camera enters room n+1 or n-1
    _ = camera_position;

    self.updateVisible();
}

// TODO (part B): replace with the window rules, walking forward and back from
// current until one room past a turn or stairs, an occupied cell, or max_visible.
// for now, the first 10 rooms from current, like before
fn updateVisible(self: *RoomChain) void {
    self.visible.clearRetainingCapacity();
    self.walkN(.forward);
    self.walkN(.backwards);
}

const walkDir = enum { forward, backwards };

fn walkN(self: *RoomChain, walk_dir: walkDir) void {
    var n = self.current_n;
    var per_loop: i64 = 1;

    if (walk_dir == .backwards) {
        n -= 1;
        per_loop = -1;
    }

    var node = self.current;
    var stop_after = false;
    var dirs: [4]bool = @splat(false);
    dirs[@backingInt(node.facing)] = true;
    var dir_count: usize = 1;

    while (self.visible.items.len < max_visible) : (n += per_loop) {
        const move = rooms.moveFor(self.seed, n);

        if (walk_dir == .backwards) node = rooms.prev(node, move);
        self.visible.appendAssumeCapacity(.{ .n = n, .node = node, .move = move });

        if (stop_after) break;
        if (rooms.meshFor(move) == .stairs) stop_after = true;

        const d = @backingInt(node.facing);
        if (dirs[d] == false) {
            dirs[d] = true;
            dir_count += 1;
        }
        if (dir_count > 2) break;

        if (walk_dir == .forward) node = rooms.next(node, move);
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

// moves the shared mesh to this room, it is drawn straight after
fn placeMesh(self: *const RoomChain, room: Room) *StaticModel {
    const model = self.meshes.get(rooms.meshFor(room.move));
    model.transform = rooms.transformFor(room.node, room.move);
    return model;
}
