const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;

const zalg = @import("zalgebra");

const c = @import("../c.zig");
const glfw = c.glfw;
const obj_loader = @import("../graphics/obj_loader.zig");
const Camera = @import("../graphics/Camera.zig");
const ModelManager = @import("../graphics/ModelManager.zig");
const AnimatedModel = @import("../graphics/objects/AnimatedModel.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const Composite = @import("../graphics/Composite.zig");
const DeferredRenderer = @import("../graphics/DeferredRenderer.zig");
const SceneObjects = @import("../graphics/SceneObject.zig");
const ShaderManager = @import("../graphics/ShaderManager.zig");
const TextureManager = @import("../graphics/TextureManager.zig");
const Transform = @import("../graphics/Transform.zig");
const Input = @import("../Input.zig");
const Window = @import("../Window.zig");
const RoomChain = @import("../world/RoomChain.zig");
const Scene = @import("Scene.zig");

const FinalProject = @This();

const vtable: Scene.VTable = .{
    .render = render,
    .update = update,
    .enter = enter,
    .getBackground = getBackground,
    .deinit = deinit,
};

const room_seed: u64 = 1;

const render_settings: DeferredRenderer.Settings = .{
    .shadow_near = 10,
    .shadow_far = 400,
    .ssao = .{ .radius = 80, .bias = 2 },
    .bloom = .{ .threshold = 1.25, .strength = 0.25 },
};

comptime {
    std.debug.assert(RoomChain.max_visible <= Composite.max_lights);
}

camera: Camera,
window: *Window,
input: *Input,
scene_objects: ArrayList(SceneObjects) = .empty,
shaders: ShaderManager = undefined,
textures: TextureManager = undefined,
models: ModelManager = undefined,
renderer: DeferredRenderer = undefined,
room_chain: RoomChain = undefined,
time: f32 = 0.0,

pub fn init(
    io: Io,
    allocator: Allocator,
    window: *Window,
    input: *Input,
) !*FinalProject {
    const self = try allocator.create(FinalProject);
    errdefer allocator.destroy(self);

    self.* = .{
        .camera = .{
            .window = window,
            .input = input,
        },
        .window = window,
        .input = input,
    };

    try self.camera.init();

    self.camera.transform.position = zalg.Vec3.new(0, 160, 300);
    self.camera.transform.rotation = zalg.Vec3.new(0, 0, 0);
    self.camera.near_plane = 1;
    self.camera.far_plane = 2500;
    self.camera.position_speed = 300;

    self.shaders = try ShaderManager.init(io, allocator);
    errdefer self.shaders.deinit();

    self.textures = TextureManager.init(io, allocator);
    errdefer self.textures.deinit();

    self.models = ModelManager.init(io, allocator);
    errdefer self.models.deinit();

    self.renderer = try DeferredRenderer.init(window, &self.shaders, render_settings);
    errdefer self.renderer.deinit();

    self.room_chain = try RoomChain.init(
        io,
        allocator,
        &self.shaders.gbuffer,
        &self.shaders.depth,
        &self.textures,
        room_seed,
    );
    errdefer self.room_chain.deinit(allocator);

    errdefer self.deinitObjects(allocator);

    return self;
}

pub fn render(ptr: *anyopaque) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    const renderer = &self.renderer;
    const ctx = renderer.context(&self.camera);

    renderer.beginShadows();
    self.room_chain.renderShadow(ctx);
    for (self.scene_objects.items) |item| {
        item.renderShadow(ctx);
    }
    renderer.endShadows();

    renderer.beginGeometry();
    self.room_chain.render(ctx);
    for (self.scene_objects.items) |item| {
        item.render(ctx);
    }
    renderer.endGeometry();

    renderer.finish(ctx, self.roomLights());
}

// only the current room's light has the shadow map, and it is always slot 0
fn roomLights(self: *const FinalProject) Composite.LightSet {
    const chain = &self.room_chain;
    return .{
        .positions = &chain.light_positions,
        .intensities = &chain.light_intensities,
        .shadow_slot = if (chain.currentLight() != null) 0 else -1,
    };
}

pub fn update(ptr: *anyopaque, dt: f32) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));

    self.time += dt;

    self.renderer.handleDebugKeys(self.input);
    if (self.input.wasPressed(glfw.GLFW_KEY_T)) {
        self.room_chain.debug_tint = !self.room_chain.debug_tint;
    }

    self.camera.update(dt);
    self.room_chain.update(self.camera.transform.position);

    if (self.room_chain.currentLight()) |light| {
        self.renderer.shadow_light.setPosition(light.position);
        self.renderer.shadow_light.pointlight.intensity = light.intensity;
    }

    for (self.scene_objects.items) |item| {
        item.update(dt);
    }
}

pub fn enter(ptr: *anyopaque) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    self.input.captureCursor(self.camera.input != null);
}

pub fn scene(self: *FinalProject) Scene {
    return .{
        .ptr = self,
        .vtable = &vtable,
    };
}

pub fn getBackground(ptr: *anyopaque) zalg.Vec3 {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    return self.renderer.background;
}

pub fn deinit(ptr: *anyopaque, allocator: Allocator) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    self.deinitObjects(allocator);
    self.room_chain.deinit(allocator);
    self.renderer.deinit();
    self.shaders.deinit();
    self.textures.deinit();
    self.models.deinit();

    allocator.destroy(self);
}

fn addAnimatedModel(
    self: *FinalProject,
    allocator: Allocator,
    path: []const u8,
    transform: Transform,
) !*AnimatedModel {
    const model = try self.models.get(path);

    const animated_model = try AnimatedModel.init(
        allocator,
        &self.shaders.gbuffer,
        &self.shaders.depth,
        model,
    );
    errdefer animated_model.sceneObject().deinit(allocator);

    try self.addSceneObject(allocator, animated_model.sceneObject(), transform);

    return animated_model;
}

fn addStaticModel(
    self: *FinalProject,
    io: Io,
    allocator: Allocator,
    path: []const u8,
    transform: Transform,
) !*StaticModel {
    var model = try obj_loader.load(io, allocator, path);
    defer model.deinit();

    const static_model = try StaticModel.init(
        allocator,
        &self.shaders.gbuffer,
        &self.shaders.depth,
        &self.textures,
        &model,
    );
    errdefer static_model.sceneObject().deinit(allocator);

    try self.addSceneObject(allocator, static_model.sceneObject(), transform);

    return static_model;
}

fn addSceneObject(
    self: *FinalProject,
    allocator: Allocator,
    object: SceneObjects,
    transform: Transform,
) !void {
    object.getTransform().* = transform;
    try self.scene_objects.append(allocator, object);
}

fn deinitObjects(self: *FinalProject, allocator: Allocator) void {
    for (self.scene_objects.items) |item| {
        item.deinit(allocator);
    }
    self.scene_objects.deinit(allocator);
}
