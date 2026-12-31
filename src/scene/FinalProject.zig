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
const FrameBuffer = @import("../graphics/opengl/FrameBuffer.zig");
const GBuffer = @import("../graphics/opengl/GBuffer.zig");
const RenderTarget = @import("../graphics/opengl/RenderTarget.zig");
const Ssao = @import("../graphics/Ssao.zig");
const FullscreenTriangle = @import("../graphics/objects/FullscreenTriangle.zig");
const RenderContext = @import("../graphics/RenderContext.zig");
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

const light_position = zalg.Vec3.new(0, 280, 0);
const light_intensity = zalg.Vec3.new(2e5, 2e5, 2e5);

const room_seed: u64 = 1;

const bloom_threshold: f32 = 1.25;
const bloom_strength: f32 = 0.25;
const blur_passes = 5;

// only read two textures at once
const post_colour_unit = 0;
const post_bloom_unit = 1;

const PostUniforms = struct {
    bright_colour: gl.GLint,
    bright_threshold: gl.GLint,
    blur_image: gl.GLint,
    blur_horizontal: gl.GLint,
    final_colour: gl.GLint,
    final_bloom: gl.GLint,
    final_strength: gl.GLint,
    bloom_enabled: gl.GLint,
};

// composite.frag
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
    room_light_positions: gl.GLint,
    room_light_intensities: gl.GLint,
    shadow_room: gl.GLint,
    ssao: gl.GLint,
    ssao_enabled: gl.GLint,
};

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
ssao: Ssao = undefined,
ssao_enabled: bool = true,
hdr: RenderTarget = undefined,
bloom: [2]RenderTarget = undefined,
bloom_enabled: bool = true,
post_uniforms: PostUniforms = undefined,
composite_uniforms: CompositeUniforms = undefined,
debug_view: DebugView = .final,
background: zalg.Vec3 = zalg.Vec3.new(0, 0, 0),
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

    self.ssao = try Ssao.init(size[0], size[1], &self.shaders.ssao, &self.shaders.ssao_blur);
    errdefer self.ssao.deinit();

    self.hdr = try RenderTarget.init(size[0], size[1]);
    errdefer self.hdr.deinit();

    const half = bloomSize(size);
    self.bloom[0] = try RenderTarget.init(half[0], half[1]);
    errdefer self.bloom[0].deinit();
    self.bloom[1] = try RenderTarget.init(half[0], half[1]);
    errdefer self.bloom[1].deinit();

    const bright_id = self.shaders.bloom_bright.id;
    const blur_id = self.shaders.blur.id;
    const final_id = self.shaders.final.id;
    self.post_uniforms = .{
        .bright_colour = gl.glGetUniformLocation(bright_id, "colour"),
        .bright_threshold = gl.glGetUniformLocation(bright_id, "threshold"),
        .blur_image = gl.glGetUniformLocation(blur_id, "image"),
        .blur_horizontal = gl.glGetUniformLocation(blur_id, "horizontal"),
        .final_colour = gl.glGetUniformLocation(final_id, "colour"),
        .final_bloom = gl.glGetUniformLocation(final_id, "bloom"),
        .final_strength = gl.glGetUniformLocation(final_id, "bloomStrength"),
        .bloom_enabled = gl.glGetUniformLocation(final_id, "bloomEnabled"),
    };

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
        .room_light_positions = gl.glGetUniformLocation(composite_id, "roomLightPositions"),
        .room_light_intensities = gl.glGetUniformLocation(composite_id, "roomLightIntensities"),
        .shadow_room = gl.glGetUniformLocation(composite_id, "shadowRoom"),
        .ssao = gl.glGetUniformLocation(composite_id, "ssao"),
        .ssao_enabled = gl.glGetUniformLocation(composite_id, "ssaoEnabled"),
    };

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
    self.room_chain.renderShadow(ctx);
    for (self.scene_objects.items) |item| {
        item.renderShadow(ctx);
    }
    self.shadow_map.endDepthPass();

    // geometry pass
    const size = self.framebufferSize();
    self.gbuffer.resize(size[0], size[1]);
    self.gbuffer.beginGeometryPass();
    self.room_chain.render(ctx);
    for (self.scene_objects.items) |item| {
        item.render(ctx);
    }
    self.gbuffer.endGeometryPass();

    self.ssao.resize(size[0], size[1]);
    self.ssao.render(&self.gbuffer, &self.fullscreen, ctx.view, ctx.projection);

    // composite pass, lit but not tone mapped
    self.hdr.resize(size[0], size[1]);
    self.hdr.bind();
    self.renderComposite(ctx);

    if (self.bloom_enabled) self.renderBloom(bloomSize(size));

    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, 0);
    gl.glViewport(0, 0, size[0], size[1]);
    self.renderFinal();
}

fn renderBloom(self: *FinalProject, size: [2]gl.GLsizei) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    for (&self.bloom) |*target| target.resize(size[0], size[1]);
    const uniforms = self.post_uniforms;

    self.bloom[0].bind();
    self.shaders.bloom_bright.bind();
    self.hdr.colour.bind(post_colour_unit);
    gl.glUniform1i(uniforms.bright_colour, post_colour_unit);
    gl.glUniform1f(uniforms.bright_threshold, bloom_threshold);
    self.fullscreen.draw();

    self.shaders.blur.bind();
    gl.glUniform1i(uniforms.blur_image, post_colour_unit);
    for (0..blur_passes) |_| {
        for ([_]bool{ true, false }) |horizontal| {
            const from: usize = if (horizontal) 0 else 1;
            self.bloom[1 - from].bind();
            self.bloom[from].colour.bind(post_colour_unit);
            gl.glUniform1i(uniforms.blur_horizontal, @intFromBool(horizontal));
            self.fullscreen.draw();
        }
    }
}

fn renderFinal(self: *FinalProject) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    const uniforms = self.post_uniforms;
    self.shaders.final.bind();
    self.hdr.colour.bind(post_colour_unit);
    self.bloom[0].colour.bind(post_bloom_unit);
    gl.glUniform1i(uniforms.final_colour, post_colour_unit);
    gl.glUniform1i(uniforms.final_bloom, post_bloom_unit);
    gl.glUniform1f(uniforms.final_strength, bloom_strength);
    gl.glUniform1i(uniforms.bloom_enabled, @intFromBool(self.bloom_enabled));
    self.fullscreen.draw();
}

fn bloomSize(size: [2]gl.GLsizei) [2]gl.GLsizei {
    return .{ @max(@divTrunc(size[0], 2), 1), @max(@divTrunc(size[1], 2), 1) };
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
    self.ssao.texture().bind(RenderContext.ssao_unit);
    gl.glUniform1i(uniforms.ssao, RenderContext.ssao_unit);
    gl.glUniform1i(uniforms.ssao_enabled, @intFromBool(self.ssao_enabled));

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

    const chain = &self.room_chain;
    gl.glUniform3fv(uniforms.room_light_positions, RoomChain.max_visible, @ptrCast(&chain.light_positions));
    gl.glUniform3fv(uniforms.room_light_intensities, RoomChain.max_visible, @ptrCast(&chain.light_intensities));
    // only the current room's light has a shadow map
    gl.glUniform1i(uniforms.shadow_room, if (chain.currentLight() != null) 0 else -1);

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

    self.updateDebugView();

    self.camera.update(dt);
    self.room_chain.update(self.camera.transform.position);

    if (self.room_chain.currentLight()) |light| {
        self.light.setPosition(light.position);
        self.light.pointlight.intensity = light.intensity;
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
    return self.background;
}

pub fn deinit(ptr: *anyopaque, allocator: Allocator) void {
    const self: *FinalProject = @ptrCast(@alignCast(ptr));
    self.deinitObjects(allocator);
    self.room_chain.deinit(allocator);
    self.shaders.deinit();
    self.textures.deinit();
    self.models.deinit();
    self.shadow_map.deinit();
    self.gbuffer.deinit();
    self.fullscreen.deinit();
    self.ssao.deinit();
    self.hdr.deinit();
    for (&self.bloom) |*target| target.deinit();

    allocator.destroy(self);
}

fn updateDebugView(self: *FinalProject) void {
    if (self.input.wasPressed(glfw.GLFW_KEY_O)) {
        self.ssao_enabled = !self.ssao_enabled;
    }
    if (self.input.wasPressed(glfw.GLFW_KEY_B)) {
        self.bloom_enabled = !self.bloom_enabled;
    }
    if (self.input.wasPressed(glfw.GLFW_KEY_T)) {
        self.room_chain.debug_tint = !self.room_chain.debug_tint;
    }
    if (!self.input.wasPressed(glfw.GLFW_KEY_G)) return;
    const count: i32 = std.enums.values(DebugView).len;
    const next = @mod(@backingInt(self.debug_view) + 1, count);
    self.debug_view = @fromBackingInt(@intCast(next));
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
