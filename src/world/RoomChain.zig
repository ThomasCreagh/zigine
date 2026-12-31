const std = @import("std");
const zalg = @import("zalgebra");

const c = @import("../c.zig");
const rooms = @import("rooms.zig");
const props = @import("props.zig");
const obj_loader = @import("../graphics/obj_loader.zig");
const Mesh = @import("../graphics/objects/Mesh.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const GBufferUniforms = @import("../graphics/GBufferUniforms.zig");
const RenderContext = @import("../graphics/RenderContext.zig");
const StencilPortals = @import("../graphics/StencilPortals.zig");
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
const PropMeshes = std.EnumArray(props.PropKind, *StaticModel);

pub const RoomLight = struct { position: zalg.Vec3, intensity: zalg.Vec3 };

// the opening into a room that shares a cell with another visible room
// seen through its parent portal, 0 for none
const Portal = struct { id: u8, parent: u8, node: RoomNode };

seed: u64,
// the room the player is in, and where it is
current_n: i64 = 0,
current: RoomNode = .{
    .entry = .{ .x = 0, .y = 0, .z = 0 },
    .facing = .north,
},
meshes: Meshes,
// each room's walls get their own colour, set on this part before the room is drawn
wall_meshes: std.EnumArray(rooms.RoomMesh, ?*Mesh),
prop_meshes: PropMeshes,
// one per visible room, in the same order
room_props: [max_visible]props.PropList = @splat(.{}),
visible: ArrayList(Room) = .empty,
portals: ArrayList(Portal) = .empty,
stencil_portals: StencilPortals,
// one per visible room
light_positions: [max_visible]zalg.Vec3 = @splat(zalg.Vec3.zero()),
light_intensities: [max_visible]zalg.Vec3 = @splat(zalg.Vec3.zero()),
gbuffer_uniforms: GBufferUniforms,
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
    var wall_meshes: std.EnumArray(rooms.RoomMesh, ?*Mesh) = .initUndefined();
    var loaded: usize = 0;
    errdefer for (std.enums.values(rooms.RoomMesh)[0..loaded]) |mesh| {
        meshes.get(mesh).sceneObject().deinit(allocator);
    };

    for (std.enums.values(rooms.RoomMesh)) |mesh| {
        const model = try loadModel(io, allocator, rooms.meshPath(mesh), program, depth_program, textures);
        meshes.set(mesh, model);
        wall_meshes.set(mesh, model.meshNamed("wall"));
        loaded += 1;
    }

    var prop_meshes: PropMeshes = .initUndefined();
    var props_loaded: usize = 0;
    errdefer for (std.enums.values(props.PropKind)[0..props_loaded]) |kind| {
        prop_meshes.get(kind).sceneObject().deinit(allocator);
    };

    for (std.enums.values(props.PropKind)) |kind| {
        prop_meshes.set(kind, try loadModel(io, allocator, props.meshPath(kind), program, depth_program, textures));
        props_loaded += 1;
    }

    // one corridor opening on the entry side of a cell, facing back out of it
    var stencil_portals = try StencilPortals.init(allocator, program, depth_program, .{
        .width = rooms.corridor_width,
        .height = rooms.cell_height,
        .distance = rooms.cell_width / 2,
    });
    errdefer stencil_portals.deinit(allocator);

    var self: RoomChain = .{
        .seed = seed,
        .meshes = meshes,
        .wall_meshes = wall_meshes,
        .prop_meshes = prop_meshes,
        .stencil_portals = stencil_portals,
        .gbuffer_uniforms = GBufferUniforms.init(program),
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

    for (self.visible.items, self.room_props[0..self.visible.items.len]) |room, *list| {
        list.* = .{};
        props.fill(self.seed, room, list);
    }
    self.updateLights();
}

// a room's light comes from its light giving prop, a room without one is dark
fn updateLights(self: *RoomChain) void {
    @memset(&self.light_intensities, zalg.Vec3.zero());

    for (self.visible.items, self.room_props[0..self.visible.items.len], 0..) |room, list, i| {
        for (list.slice()) |prop| {
            const light = props.bulb(prop.kind) orelse continue;
            self.light_positions[i] = props.bulbPosition(room, prop, light);
            self.light_intensities[i] = light.intensity;
            break;
        }
    }
}

pub fn currentLight(self: *const RoomChain) ?RoomLight {
    const intensity = self.light_intensities[0];
    if (intensity.eql(zalg.Vec3.zero())) return null;
    return .{ .position = self.light_positions[0], .intensity = intensity };
}

pub fn render(self: *const RoomChain, ctx: RenderContext) void {
    gl.glDisable(gl.GL_CULL_FACE);
    defer gl.glEnable(gl.GL_CULL_FACE);

    // anything drawn after the rooms is lit as part of the current room
    defer self.gbuffer_uniforms.setLightSlot(0);

    for (self.visible.items, 0..) |room, slot| {
        if (room.portal_id == 0 and room.exclude_id == 0) self.drawRoom(room, slot, ctx);
    }

    if (self.portals.items.len == 0) return;

    StencilPortals.begin();
    defer StencilPortals.end();

    // in id order, so a nested portal is depth tested against its parent's rooms
    for (self.portals.items) |portal| {
        self.stencil_portals.mark(portal.id, portal.parent, rooms.transformFor(portal.node, .straight), ctx);

        StencilPortals.drawInside(portal.id);
        for (self.visible.items, 0..) |room, slot| {
            if (room.portal_id == portal.id) self.drawRoom(room, slot, ctx);
        }
    }

    for (self.visible.items, 0..) |room, slot| {
        if (room.exclude_id == 0) continue;
        StencilPortals.drawOutside(room.exclude_id);
        self.drawRoom(room, slot, ctx);
    }
}

pub fn renderShadow(self: *const RoomChain, ctx: RenderContext) void {
    gl.glDisable(gl.GL_CULL_FACE);
    defer gl.glEnable(gl.GL_CULL_FACE);

    // portal rooms share space with the main view, so they would shadow it
    for (self.visible.items, self.room_props[0..self.visible.items.len]) |room, list| {
        if (room.portal_id != 0) continue;
        self.placeMesh(room).sceneObject().renderShadow(ctx);
        for (list.slice()) |prop| {
            // a lamp would block its own light
            if (props.bulb(prop.kind) != null) continue;
            self.placeProp(room, prop).sceneObject().renderShadow(ctx);
        }
    }
}

fn drawRoom(self: *const RoomChain, room: Room, slot: usize, ctx: RenderContext) void {
    self.gbuffer_uniforms.setLightSlot(slot);
    if (self.debug_tint) self.gbuffer_uniforms.setTint(debugTint(room));
    defer if (self.debug_tint) self.gbuffer_uniforms.setTint(null);

    if (self.wall_meshes.get(rooms.meshFor(room.move))) |wall| {
        wall.material.diffuse_colour = rooms.wallColour(self.seed, room.n);
    }
    self.placeMesh(room).sceneObject().render(ctx);

    for (self.room_props[slot].slice()) |prop| {
        self.placeProp(room, prop).sceneObject().render(ctx);
    }
}

fn debugTint(room: Room) ?zalg.Vec3 {
    if (room.portal_id != 0) return zalg.Vec3.new(1, 0, 0);
    if (room.exclude_id != 0) return zalg.Vec3.new(0, 0, 1);
    return null;
}

pub fn deinit(self: *RoomChain, allocator: Allocator) void {
    for (std.enums.values(rooms.RoomMesh)) |mesh| {
        self.meshes.get(mesh).sceneObject().deinit(allocator);
    }
    for (std.enums.values(props.PropKind)) |kind| {
        self.prop_meshes.get(kind).sceneObject().deinit(allocator);
    }
    self.stencil_portals.deinit(allocator);
    self.visible.deinit(allocator);
    self.portals.deinit(allocator);
}

fn placeMesh(self: *const RoomChain, room: Room) *StaticModel {
    const model = self.meshes.get(rooms.meshFor(room.move));
    model.transform = rooms.transformFor(room.node, room.move);
    return model;
}

fn placeProp(self: *const RoomChain, room: Room, prop: props.Prop) *StaticModel {
    const model = self.prop_meshes.get(prop.kind);
    model.transform = props.worldTransform(room, prop);
    return model;
}

// the meshes are on the GPU after init, so the CPU model can go
fn loadModel(
    io: Io,
    allocator: Allocator,
    path: []const u8,
    program: *Shader,
    depth_program: *Shader,
    textures: *TextureManager,
) !*StaticModel {
    var model = try obj_loader.load(io, allocator, path);
    defer model.deinit();
    return StaticModel.init(allocator, program, depth_program, textures, &model);
}
