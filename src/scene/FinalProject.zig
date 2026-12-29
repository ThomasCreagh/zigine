const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;

const zalg = @import("zalgebra");

const c = @import("../c.zig");
const gl = c.glad;
const glfw = c.glfw;
const rooms = @import("../world/rooms.zig");
const obj_loader = @import("../graphics/obj_loader.zig");
const Camera = @import("../graphics/Camera.zig");
const Light = @import("../graphics/light.zig").Light;
const ModelManager = @import("../graphics/ModelManager.zig");
const AnimatedModel = @import("../graphics/objects/AnimatedModel.zig");
const StaticModel = @import("../graphics/objects/StaticModel.zig");
const Mesh = @import("../graphics/objects/Mesh.zig");
const Skybox = @import("../graphics/objects/Skybox.zig");
const FrameBuffer = @import("../graphics/opengl/FrameBuffer.zig");
const GBuffer = @import("../graphics/opengl/GBuffer.zig");
const FullscreenTriangle = @import("../graphics/objects/FullscreenTriangle.zig");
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

// just under the test room's ceiling (y = 300), until rooms get their own lights
const light_position = zalg.Vec3.new(0, 280, 0);
const light_intensity = zalg.Vec3.new(2e5, 2e5, 2e5);

const seed: u64 = 1;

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

// uniform locations in composite.frag
const CompositeUniforms = struct {
    g_position: gl.GLint,
    g_normal: gl.GLint,
    g_albedo: gl.GLint,
    shadow_map: gl.GLint,
    light_position: gl.GLint,
    light_intensity: gl.GLint,
    light_vp: gl.GLint,
    background: gl.GLint,
    debug_view: gl.GLint,
};

// what the composite pass shows, G cycles through them
const DebugView = enum(i32) { final, position, normal, albedo };

camera: Camera,
window: *Window,
input: *Input,
scene_objects: ArrayList(SceneObjects) = .empty,
shaders: ShaderManager = undefined,
textures: TextureManager = undefined,
models: ModelManager = undefined,
light: Light = undefined,
shadow_map: FrameBuffer = undefined,
gbuffer: GBuffer = undefined,
fullscreen: FullscreenTriangle = undefined,
composite_uniforms: CompositeUniforms = undefined,
debug_view: DebugView = .final,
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
            .input = input,
        },
        .window = window,
        .input = input,
    };

    try self.camera.init();

    // at the test room's south opening, eye height, looking north into it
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

    self.light = .{
        .pointlight = .{
            .position = light_position,
            .intensity = light_intensity,
            .near_plane = 10.0,
            .far_plane = 400.0,
        },
    };

    self.shadow_map = try FrameBuffer.initDepth(2048, 2048);
    errdefer self.shadow_map.deinit();

    const size = self.framebufferSize();
    self.gbuffer = try GBuffer.init(size[0], size[1]);
    errdefer self.gbuffer.deinit();

    self.fullscreen = FullscreenTriangle.init();
    errdefer self.fullscreen.deinit();

    const composite_id = self.shaders.composite.id;
    self.composite_uniforms = .{
        .g_position = gl.glGetUniformLocation(composite_id, "gPosition"),
        .g_normal = gl.glGetUniformLocation(composite_id, "gNormal"),
        .g_albedo = gl.glGetUniformLocation(composite_id, "gAlbedo"),
        .shadow_map = gl.glGetUniformLocation(composite_id, "shadowMap"),
        .light_position = gl.glGetUniformLocation(composite_id, "lightPosition"),
        .light_intensity = gl.glGetUniformLocation(composite_id, "lightIntensity"),
        .light_vp = gl.glGetUniformLocation(composite_id, "lightVP"),
        .background = gl.glGetUniformLocation(composite_id, "background"),
        .debug_view = gl.glGetUniformLocation(composite_id, "debugView"),
    };

    errdefer self.deinitObjects(allocator);

    //const floor = try Mesh.init(
    //    allocator,
    //    &self.shaders.gbuffer,
    //    &self.shaders.depth,
    //    .{
    //        .positions = &floor_positions,
    //        .indices = &floor_indices,
    //    },
    //);
    //errdefer floor.sceneObject().deinit(allocator);
    //try self.scene_objects.append(allocator, floor.sceneObject());

    //_ = try self.addStaticModel(
    //    io,
    //    allocator,
    //    "models/rooms/room_turn.obj",
    //    rooms.transformFor(.{ .entry = .{
    //        .x = 0,
    //        .y = 0,
    //        .z = 0,
    //    }, .facing = .north }, .right),
    //);
    //node = room 0 (cell 0,0,0, facing north)
    var node: rooms.RoomNode = .{
        .entry = .{ .x = 0, .y = 0, .z = 0 },
        .facing = .north,
    };
    for (0..10) |n| {
        const move = rooms.moveFor(seed, @intCast(n));
        _ = try self.addStaticModel(
            io,
            allocator,
            rooms.meshPath(rooms.meshFor(move)),
            rooms.transformFor(node, move),
        );
        node = rooms.next(node, move);
    }

    //self.bot = try self.addAnimatedModel(allocator, "models/bot/bot.gltf", .{});
    //self.bot.play(0);

    //const breakdance_dancer = try self.addAnimatedModel(allocator, "models/breakdance/breakdance.glb", .{
    //    .position = zalg.Vec3.new(-400, -10.6, -100),
    //    .scale = zalg.Vec3.new(100, 100, 100),
    //});
    //breakdance_dancer.play(0);

    //const flair_dancer = try self.addAnimatedModel(allocator, "models/flair/flair.glb", .{
    //    .position = zalg.Vec3.new(-200, -10.6, -100),
    //    .scale = zalg.Vec3.new(100, 100, 100),
    //});
    //flair_dancer.play(0);

    //self.fish = try self.addStaticModel(io, allocator, "models/fish/fish.obj", .{
    //    .position = zalg.Vec3.new(-200, 250, -250),
    //    .rotation = zalg.Vec3.new(0, 2.7 * std.math.pi, 0),
    //    .scale = zalg.Vec3.new(25, 25, 25),
    //});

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

    // shadows pass
    self.shadow_map.beginDepthPass();
    for (self.scene_objects.items) |item| {
        item.renderShadow(ctx);
    }
    self.shadow_map.endDepthPass();

    // geometry pass
    const size = self.framebufferSize();
    self.gbuffer.resize(size[0], size[1]);
    self.gbuffer.beginGeometryPass();
    for (self.scene_objects.items) |item| {
        item.render(ctx);
    }
    self.gbuffer.endGeometryPass();

    // composite pass
    self.renderComposite(ctx);
}

fn renderComposite(self: *FinalProject, ctx: RenderContext) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    self.shaders.composite.bind();
    const uniforms = self.composite_uniforms;

    self.gbuffer.bindTextures(
        RenderContext.g_position_unit,
        RenderContext.g_normal_unit,
        RenderContext.g_albedo_unit,
    );
    self.shadow_map.depth.bind(RenderContext.shadow_map_unit);

    gl.glUniform1i(uniforms.g_position, RenderContext.g_position_unit);
    gl.glUniform1i(uniforms.g_normal, RenderContext.g_normal_unit);
    gl.glUniform1i(uniforms.g_albedo, RenderContext.g_albedo_unit);
    gl.glUniform1i(uniforms.shadow_map, RenderContext.shadow_map_unit);

    switch (self.light) {
        .pointlight => |light| {
            gl.glUniform3fv(uniforms.light_position, 1, @ptrCast(&light.position.data));
            gl.glUniform3fv(uniforms.light_intensity, 1, @ptrCast(&light.intensity.data));
        },
    }

    const light_vp = ctx.lighting.?.shadow_view_projection.?;
    gl.glUniformMatrix4fv(uniforms.light_vp, 1, gl.GL_FALSE, @ptrCast(&light_vp.data[0][0]));
    gl.glUniform3fv(uniforms.background, 1, @ptrCast(&self.background.data));
    gl.glUniform1i(uniforms.debug_view, @backingInt(self.debug_view));

    self.fullscreen.draw();
}

fn framebufferSize(self: *const FinalProject) [2]gl.GLsizei {
    var width: c_int = 0;
    var height: c_int = 0;
    glfw.glfwGetFramebufferSize(self.window.window, &width, &height);
    return .{ width, height };
}

pub fn update(ptr: *anyopaque, dt: f32) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));

    self.time += dt;

    //self.updateAnimation();
    self.updateDebugView();
    //self.updateMovingObjects(dt);

    self.camera.update(dt);

    // debug: the light rides along with the camera until rooms have their own lights
    self.light.setPosition(self.camera.transform.position);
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
    self.gbuffer.deinit();
    self.fullscreen.deinit();

    allocator.destroy(self);
}

fn updateDebugView(self: *FinalProject) void {
    if (!self.input.wasPressed(glfw.GLFW_KEY_G)) return;
    const count: i32 = std.enums.values(DebugView).len;
    const next = @mod(@backingInt(self.debug_view) + 1, count);
    self.debug_view = @fromBackingInt(@intCast(next));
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
    // the meshes are on the GPU after init, so the CPU model can go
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
