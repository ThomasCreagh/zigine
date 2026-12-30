const std = @import("std");
const zalg = @import("zalgebra");

const c = @import("../c.zig");
const rooms = @import("rooms.zig");
const obj_loader = @import("../graphics/obj_loader.zig");
const Mesh = @import("../graphics/objects/Mesh.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const RenderContext = @import("../graphics/RenderContext.zig");
const Shader = @import("../graphics/opengl/Shader.zig");
const TextureManager = @import("../graphics/TextureManager.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const gl = c.glad;
const RoomNode = rooms.RoomNode;
const Facing = rooms.Facing;
const Cell = rooms.Cell;
const Move = rooms.Move;
const Room = rooms.Room;

const RoomChain = @This();

// most rooms drawn at once, the window rules stop well before this
pub const max_visible = 32;

const Meshes = std.EnumArray(rooms.RoomMesh, *StaticModel);

pub const RoomLight = struct { position: zalg.Vec3, intensity: zalg.Vec3 };

const ceiling_intensity = zalg.Vec3.new(2e5, 1.9e5, 1.6e5);
const lamp_intensity = zalg.Vec3.new(6e4, 5e4, 3.5e4);

// the opening into a room that shares a cell with another visible room
// seen through its parent portal, 0 for none
const Portal = struct { id: u8, parent: u8, node: RoomNode };

// one corridor opening on the entry side of a cell, facing back out of it
const portal_x = rooms.corridor_width / 2;
const portal_z = rooms.cell_width / 2;
const portal_positions = [_]f32{
    -portal_x, 0,                 portal_z,
    portal_x,  0,                 portal_z,
    portal_x,  rooms.cell_height, portal_z,
    -portal_x, rooms.cell_height, portal_z,
};
const portal_normals = [_]f32{
    0, 0, 1,
    0, 0, 1,
    0, 0, 1,
    0, 0, 1,
};
const portal_indices = [_]u32{ 0, 1, 2, 0, 2, 3 };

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
portals: ArrayList(Portal) = .empty,
portal_quad: *Mesh,
// one per visible room, in the same order, a zero intensity for no light
light_positions: [max_visible]zalg.Vec3 = @splat(zalg.Vec3.zero()),
light_intensities: [max_visible]zalg.Vec3 = @splat(zalg.Vec3.zero()),
program: *Shader,
room_slot_id: gl.GLint,
has_debug_tint_id: gl.GLint,
debug_tint_id: gl.GLint,
// tints portal rooms red and excluded rooms blue
debug_tint: bool = false,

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

    const portal_quad = try Mesh.init(allocator, program, depth_program, .{
        .positions = &portal_positions,
        .normals = &portal_normals,
        .indices = &portal_indices,
    });
    errdefer portal_quad.sceneObject().deinit(allocator);

    var self: RoomChain = .{
        .seed = seed,
        .meshes = meshes,
        .portal_quad = portal_quad,
        .program = program,
        .room_slot_id = gl.glGetUniformLocation(program.id, "roomSlot"),
        .has_debug_tint_id = gl.glGetUniformLocation(program.id, "hasDebugTint"),
        .debug_tint_id = gl.glGetUniformLocation(program.id, "debugTint"),
    };
    errdefer self.visible.deinit(allocator);
    errdefer self.portals.deinit(allocator);

    // reserved up front, so update never allocates
    try self.visible.ensureTotalCapacity(allocator, max_visible);
    try self.portals.ensureTotalCapacity(allocator, max_visible);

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
    dirs: [4]bool = @splat(false),
    dir_count: usize = 0,
    portal_id: u8 = 0,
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
        const came_from = self.node;

        if (self.dir == .backward) self.node = rooms.prev(self.node, move);

        var this = Room{ .n = self.n, .node = self.node, .move = move };

        if (!self.claimCells(chain, &this, came_from)) {
            self.done = true;
            return;
        }

        chain.visible.appendAssumeCapacity(this);
        self.count += 1;

        if (self.bendsOutOfSight(chain, this, came_from)) {
            self.done = true;
            return;
        }

        if (self.dir == .forward) self.node = rooms.next(self.node, move);
        if (self.dir == .forward) self.n += 1 else self.n -= 1;
    }

    // a third direction between rooms means the chain has bent back out of sight.
    // the link into the current room is behind you when looking forward
    fn bendsOutOfSight(self: *Walker, chain: *RoomChain, this: Room, came_from: RoomNode) bool {
        if (self.dir == .forward and this.n == chain.current_n) return false;

        const link = if (self.dir == .forward) this.node.facing else came_from.facing;
        const d = @backingInt(link);
        if (!self.dirs[d]) {
            self.dirs[d] = true;
            self.dir_count += 1;
        }
        return self.dir_count > 2;
    }

    // a room in an already claimed cell gets its own portal,
    // nested in the walker's current one, unless that cell is already split
    fn claimCells(self: *Walker, chain: *RoomChain, this: *Room, came_from: RoomNode) bool {
        var conflict = false;
        for (chain.visible.items) |other| {
            if (!rooms.sharesCell(this.*, other)) continue;
            if (other.portal_id != 0 or other.exclude_id != 0) return false;
            conflict = true;
        }

        if (conflict) {
            const node = if (self.dir == .forward) this.node else rooms.turnedAround(came_from);
            self.portal_id = chain.addPortal(self.portal_id, node);

            for (chain.visible.items) |*other| {
                if (rooms.sharesCell(this.*, other.*)) other.exclude_id = self.portal_id;
            }
        }

        this.portal_id = self.portal_id;
        return true;
    }
};

fn addPortal(self: *RoomChain, parent: u8, node: RoomNode) u8 {
    const id: u8 = @intCast(self.portals.items.len + 1);
    self.portals.appendAssumeCapacity(.{ .id = id, .parent = parent, .node = node });
    return id;
}

fn updateVisible(self: *RoomChain) void {
    self.visible.clearRetainingCapacity();
    self.portals.clearRetainingCapacity();
    var forward = Walker.init(.forward, self.current_n, self.current);
    var backward = Walker.init(.backward, self.current_n - 1, self.current);
    while (!forward.done or !backward.done) {
        if (!forward.done) forward.step(self);
        if (!backward.done) backward.step(self);
    }
    self.updateLights();
}

fn updateLights(self: *RoomChain) void {
    for (self.visible.items, 0..) |room, i| {
        const kind = rooms.lightFor(self.seed, room.n);
        self.light_positions[i] = rooms.lightPosition(room, kind);
        self.light_intensities[i] = switch (kind) {
            .none => zalg.Vec3.zero(),
            .ceiling => ceiling_intensity,
            .lamp => lamp_intensity,
        };
    }
    for (self.visible.items.len..max_visible) |i| {
        self.light_intensities[i] = zalg.Vec3.zero();
    }
}

// the current room is always the first one the forward walker adds
pub fn currentLight(self: *const RoomChain) ?RoomLight {
    const intensity = self.light_intensities[0];
    if (intensity.eql(zalg.Vec3.zero())) return null;
    return .{ .position = self.light_positions[0], .intensity = intensity };
}

// two-sided, so a wrong room seen through a loop shows a wall, not a hole
pub fn render(self: *const RoomChain, ctx: RenderContext) void {
    gl.glDisable(gl.GL_CULL_FACE);
    defer gl.glEnable(gl.GL_CULL_FACE);

    // anything drawn after the rooms is lit as part of the current room
    defer self.setRoomSlot(0);

    for (self.visible.items, 0..) |room, slot| {
        if (room.portal_id == 0 and room.exclude_id == 0) self.drawRoom(room, slot, ctx);
    }

    if (self.portals.items.len == 0) return;

    gl.glEnable(gl.GL_STENCIL_TEST);
    defer gl.glDisable(gl.GL_STENCIL_TEST);

    // in id order, so a nested portal is depth tested against its parent's rooms
    for (self.portals.items) |portal| {
        self.markPortal(portal, ctx);

        gl.glStencilFunc(gl.GL_EQUAL, portal.id, 0xFF);
        for (self.visible.items, 0..) |room, slot| {
            if (room.portal_id == portal.id) self.drawRoom(room, slot, ctx);
        }
    }

    for (self.visible.items, 0..) |room, slot| {
        if (room.exclude_id == 0) continue;
        gl.glStencilFunc(gl.GL_NOTEQUAL, room.exclude_id, 0xFF);
        self.drawRoom(room, slot, ctx);
    }
}

// writes the portal's id into the stencil where its opening is visible inside its parent,
// one-sided so it only counts when seen from the room leading into it
fn markPortal(self: *const RoomChain, portal: Portal, ctx: RenderContext) void {
    gl.glEnable(gl.GL_CULL_FACE);
    defer gl.glDisable(gl.GL_CULL_FACE);
    gl.glColorMask(gl.GL_FALSE, gl.GL_FALSE, gl.GL_FALSE, gl.GL_FALSE);
    defer gl.glColorMask(gl.GL_TRUE, gl.GL_TRUE, gl.GL_TRUE, gl.GL_TRUE);
    gl.glDepthMask(gl.GL_FALSE);
    defer gl.glDepthMask(gl.GL_TRUE);

    self.portal_quad.transform = rooms.transformFor(portal.node, .straight);
    defer gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_KEEP);

    // replace can only write the value it tests against, so invert the parent's
    // pixels first, which lifts them above every id, then replace those with the id
    gl.glStencilFunc(gl.GL_EQUAL, portal.parent, 0xFF);
    gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_INVERT);
    self.portal_quad.sceneObject().render(ctx);

    gl.glStencilFunc(gl.GL_LEQUAL, portal.id, 0xFF);
    gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_REPLACE);
    self.portal_quad.sceneObject().render(ctx);
}

pub fn renderShadow(self: *const RoomChain, ctx: RenderContext) void {
    gl.glDisable(gl.GL_CULL_FACE);
    defer gl.glEnable(gl.GL_CULL_FACE);

    // portal rooms share space with the main view, so they would shadow it
    for (self.visible.items) |room| {
        if (room.portal_id != 0) continue;
        self.placeMesh(room).sceneObject().renderShadow(ctx);
    }
}

fn drawRoom(self: *const RoomChain, room: Room, slot: usize, ctx: RenderContext) void {
    self.setRoomSlot(slot);
    if (self.debug_tint) self.setTint(room);
    defer if (self.debug_tint) self.clearTint();

    self.placeMesh(room).sceneObject().render(ctx);
}

fn setRoomSlot(self: *const RoomChain, slot: usize) void {
    self.program.bind();
    gl.glUniform1i(self.room_slot_id, @intCast(slot));
}

fn setTint(self: *const RoomChain, room: Room) void {
    self.program.bind();
    if (room.portal_id != 0) {
        gl.glUniform1i(self.has_debug_tint_id, 1);
        gl.glUniform3f(self.debug_tint_id, 1, 0, 0);
    } else if (room.exclude_id != 0) {
        gl.glUniform1i(self.has_debug_tint_id, 1);
        gl.glUniform3f(self.debug_tint_id, 0, 0, 1);
    } else {
        gl.glUniform1i(self.has_debug_tint_id, 0);
    }
}

fn clearTint(self: *const RoomChain) void {
    self.program.bind();
    gl.glUniform1i(self.has_debug_tint_id, 0);
}

pub fn deinit(self: *RoomChain, allocator: Allocator) void {
    for (std.enums.values(rooms.RoomMesh)) |mesh| {
        self.meshes.get(mesh).sceneObject().deinit(allocator);
    }
    self.portal_quad.sceneObject().deinit(allocator);
    self.visible.deinit(allocator);
    self.portals.deinit(allocator);
}

fn placeMesh(self: *const RoomChain, room: Room) *StaticModel {
    const model = self.meshes.get(rooms.meshFor(room.move));
    model.transform = rooms.transformFor(room.node, room.move);
    return model;
}
