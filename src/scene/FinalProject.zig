const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;

const zalg = @import("zalgebra");

const c = @import("../c.zig");
const gl = c.glad;
const glfw = c.glfw;
const obj_loader = @import("../graphics/obj_loader.zig");
const Camera = @import("../graphics/Camera.zig");
const Light = @import("../graphics/light.zig").Light;
const ModelManager = @import("../graphics/ModelManager.zig");
const AnimatedModel = @import("../graphics/objects/AnimatedModel.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const Mesh = @import("../graphics/objects/Mesh.zig");
const Skybox = @import("../graphics/objects/Skybox.zig");
const FrameBuffer = @import("../graphics/opengl/FrameBuffer.zig");
const Texture = @import("../graphics/opengl/Texture.zig");
const RenderContext = @import("../graphics/RenderContext.zig");
const SceneObjects = @import("../graphics/SceneObject.zig");
const ShaderManager = @import("../graphics/ShaderManager.zig");
const TextureManager = @import("../graphics/TextureManager.zig");
const Transform = @import("../graphics/Transform.zig");
const Input = @import("../Input.zig");
const Window = @import("../Window.zig");
const Scene = @import("Scene.zig");
const sigmoid = @import("../utils/maths.zig").sigmoid;

const FinalProject = @This();

const vtable: Scene.VTable = .{
    .render = render,
    .update = update,
    .enter = enter,
    .getBackground = getBackground,
    .deinit = deinit,
};

const light_position = zalg.Vec3.new(-254, 600, 0); // (-275, 500, 800);
const light_intensity = zalg.Vec3.new(1e6, 1e6, 1e6); // (5e6, 5e6, 5e6);

const floor_positions: [12]f32 = .{
    -1050.0, -10.6, 800.0,
    550.0,   -10.6, 800.0,
    550.0,   -10.6, -800.0,
    -1050.0, -10.6, -800.0,
};

const floor_indices: [6]u32 = .{
    0, 1, 2,
    0, 2, 3,
};

camera: Camera,
input: *Input,
scene_objects: ArrayList(SceneObjects) = .empty,
shaders: ShaderManager = undefined,
textures: TextureManager = undefined,
models: ModelManager = undefined,
light: Light = undefined,
shadow_map: FrameBuffer = undefined,
background: zalg.Vec3 = zalg.Vec3.new(0, 0, 0),
bot: *AnimatedModel = undefined,
fish: *StaticModel = undefined,
time: f32 = 0.0,

fish_vert_dir: f32 = 1,
fish_vert_sig: f32 = 0,
fish_rot_dir: f32 = 1,
fish_rot_sig: f32 = 0,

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
            .input = null,
        },
        .input = input,
    };

    try self.camera.init();

    self.camera.transform.position = zalg.Vec3.new(-254, 350, 650);
    self.camera.transform.rotation = zalg.Vec3.new(-0.3, 0, 0);
    self.camera.near_plane = 100;
    self.camera.far_plane = 2500;
    self.camera.position_speed = 500;

    self.shaders = try ShaderManager.init(io, allocator);
    errdefer self.shaders.deinit();

    self.textures = TextureManager.init(io, allocator);
    errdefer self.textures.deinit();

    self.models = ModelManager.init(io, allocator);
    errdefer self.models.deinit();

    self.light = .{
        .pointlight = .{
            .position = light_position,
            .intensity = light_intensity,
            .near_plane = 300.0,
            .far_plane = 800.0,
        },
    };

    self.shadow_map = try FrameBuffer.initDepth(2048, 2048);
    errdefer self.shadow_map.deinit();

    errdefer self.deinitObjects(allocator);

    const floor = try Mesh.init(
        allocator,
        &self.shaders.lit,
        &self.shaders.depth,
        .{
            .positions = &floor_positions,
            .indices = &floor_indices,
        },
    );
    errdefer floor.sceneObject().deinit(allocator);
    try self.scene_objects.append(allocator, floor.sceneObject());

    self.bot = try self.addAnimatedModel(allocator, "models/bot/bot.gltf", .{});
    self.bot.play(0);

    const breakdance_dancer = try self.addAnimatedModel(allocator, "models/breakdance/breakdance.glb", .{
        .position = zalg.Vec3.new(-400, -10.6, -100),
        .scale = zalg.Vec3.new(100, 100, 100),
    });
    breakdance_dancer.play(0);

    const flair_dancer = try self.addAnimatedModel(allocator, "models/flair/flair.glb", .{
        .position = zalg.Vec3.new(-200, -10.6, -100),
        .scale = zalg.Vec3.new(100, 100, 100),
    });
    flair_dancer.play(0);

    self.fish = try self.addStaticModel(io, allocator, "models/fish/fish.obj", .{
        .position = zalg.Vec3.new(-200, 250, -250),
        .rotation = zalg.Vec3.new(0, 2.7 * std.math.pi, 0),
        .scale = zalg.Vec3.new(25, 25, 25),
    });

    return self;
}

pub fn render(ptr: *anyopaque) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));

    const ctx: RenderContext = .{
        .view = self.camera.viewMatrix(),
        .projection = self.camera.projectionMatrix(),
        .lighting = .{
            .light = &self.light,
            .shadow_view_projection = self.light.viewProjectionMatrix(),
        },
    };

    // for shadows
    self.shadow_map.beginDepthPass();
    for (self.scene_objects.items) |item| {
        item.renderShadow(ctx);
    }
    self.shadow_map.endDepthPass();

    // regular render
    self.shadow_map.depth.bind(RenderContext.shadow_map_unit);
    for (self.scene_objects.items) |item| {
        item.render(ctx);
    }
}

pub fn update(ptr: *anyopaque, dt: f32) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));

    self.time += dt;

    self.updateAnimation();
    self.updateMovingObjects(dt);

    self.camera.update(dt);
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
    return self.background;
}

pub fn deinit(ptr: *anyopaque, allocator: Allocator) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    self.deinitObjects(allocator);
    self.shaders.deinit();
    self.textures.deinit();
    self.models.deinit();
    self.shadow_map.deinit();

    allocator.destroy(self);
}

fn updateAnimation(self: *FinalProject) void {
    if (self.input.wasPressed(glfw.GLFW_KEY_Z)) {
        self.bot.play(0);
    } else if (self.input.wasPressed(glfw.GLFW_KEY_X)) {
        self.bot.play(1);
    }
}

fn updateMovingObjects(self: *FinalProject, dt: f32) void {
    self.updateFishVert(dt);
    self.updateFishRotation(dt);
}

const fish_vert_speed: f32 = 1;
const fish_vert_range: f32 = 50;
const fish_vert_start: f32 = 225;

fn updateFishVert(self: *FinalProject, dt: f32) void {
    self.fish_vert_sig += (dt * (fish_vert_speed)) * self.fish_vert_dir;
    if (-1 > self.fish_vert_sig or self.fish_vert_sig >= 1) {
        self.fish_vert_dir *= -1;
    }
    self.fish.transform.position.data[1] = fish_vert_start + (fish_vert_range * sigmoid(f32, self.fish_vert_sig, 6, 0));
}

const fish_rot_speed: f32 = 0.5;
const fish_rot_range: f32 = 0.6;
const fish_rot_start: f32 = 1.7;

fn updateFishRotation(self: *FinalProject, dt: f32) void {
    self.fish_rot_sig += (dt * (fish_rot_speed)) * self.fish_rot_dir;
    if (-1 > self.fish_rot_sig or self.fish_rot_sig >= 1) {
        self.fish_rot_dir *= -1;
    }
    self.fish.transform.rotation.data[1] = (fish_rot_start + (fish_rot_range * sigmoid(f32, self.fish_rot_sig, 6, 0))) * std.math.pi;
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
        &self.shaders.lit,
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
    // the meshes are on the GPU after init, so the CPU model can go
    var model = try obj_loader.load(io, allocator, path);
    defer model.deinit();

    const static_model = try StaticModel.init(
        allocator,
        &self.shaders.lit,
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
