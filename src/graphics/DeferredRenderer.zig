const std = @import("std");
const zalg = @import("zalgebra");
const c = @import("../c.zig");
const Camera = @import("Camera.zig");
const Composite = @import("Composite.zig");
const Bloom = @import("Bloom.zig");
const Ssao = @import("Ssao.zig");
const Light = @import("light.zig").Light;
const RenderContext = @import("RenderContext.zig");
const ShaderManager = @import("ShaderManager.zig");
const FrameBuffer = @import("opengl/FrameBuffer.zig");
const GBuffer = @import("opengl/GBuffer.zig");
const RenderTarget = @import("opengl/RenderTarget.zig");
const FullscreenTriangle = @import("objects/FullscreenTriangle.zig");
const Input = @import("../Input.zig");
const Window = @import("../Window.zig");

const gl = c.glad;
const glfw = c.glfw;

// shadows → geometry → ssao → composite → bloom → final, a scene draws its objects
// between the begin and end calls and passes its lights to finish
const DeferredRenderer = @This();

const colour_unit = 0;
const bloom_unit = 1;

pub const Settings = struct {
    // around the shadow light, in the scene's world units
    shadow_near: f32,
    shadow_far: f32,
    shadow_map_size: gl.GLsizei = 2048,
    ssao: Ssao.Settings,
    bloom: Bloom.Settings,
};

const FinalUniforms = struct {
    colour: gl.GLint,
    bloom: gl.GLint,
    bloom_strength: gl.GLint,
    bloom_enabled: gl.GLint,
};

window: *Window,
shaders: *ShaderManager,
size: [2]gl.GLsizei,
shadow_map: FrameBuffer,
// the one light with a shadow map, a scene moves it where it is needed
shadow_light: Light,
gbuffer: GBuffer,
hdr: RenderTarget,
fullscreen: FullscreenTriangle,
ssao: Ssao,
bloom: Bloom,
composite: Composite,
final_uniforms: FinalUniforms,
background: zalg.Vec3 = zalg.Vec3.zero(),
debug_view: Composite.DebugView = .final,
ssao_enabled: bool = true,
bloom_enabled: bool = true,

pub fn init(window: *Window, shaders: *ShaderManager, settings: Settings) !DeferredRenderer {
    const size = framebufferSize(window);

    var shadow_map = try FrameBuffer.initDepth(settings.shadow_map_size, settings.shadow_map_size);
    errdefer shadow_map.deinit();

    var gbuffer = try GBuffer.init(size[0], size[1]);
    errdefer gbuffer.deinit();

    var hdr = try RenderTarget.init(size[0], size[1]);
    errdefer hdr.deinit();

    const fullscreen = FullscreenTriangle.init();
    errdefer fullscreen.deinit();

    var ssao = try Ssao.init(size[0], size[1], &shaders.ssao, &shaders.ssao_blur, settings.ssao);
    errdefer ssao.deinit();

    var bloom = try Bloom.init(size[0], size[1], &shaders.bloom_bright, &shaders.blur, settings.bloom);
    errdefer bloom.deinit();

    return .{
        .window = window,
        .shaders = shaders,
        .size = size,
        .shadow_map = shadow_map,
        .shadow_light = .{
            .pointlight = .{
                .intensity = zalg.Vec3.zero(),
                .near_plane = settings.shadow_near,
                .far_plane = settings.shadow_far,
            },
        },
        .gbuffer = gbuffer,
        .hdr = hdr,
        .fullscreen = fullscreen,
        .ssao = ssao,
        .bloom = bloom,
        .composite = Composite.init(&shaders.composite),
        .final_uniforms = .{
            .colour = shaders.final.uniform("colour"),
            .bloom = shaders.final.uniform("bloom"),
            .bloom_strength = shaders.final.uniform("bloomStrength"),
            .bloom_enabled = shaders.final.uniform("bloomEnabled"),
        },
    };
}

pub fn deinit(self: *DeferredRenderer) void {
    self.shadow_map.deinit();
    self.gbuffer.deinit();
    self.hdr.deinit();
    self.fullscreen.deinit();
    self.ssao.deinit();
    self.bloom.deinit();
}

pub fn context(self: *const DeferredRenderer, camera: *Camera) RenderContext {
    return .{
        .view = camera.viewMatrix(),
        .projection = camera.projectionMatrix(),
        .lighting = .{
            .light = &self.shadow_light,
            .shadow_view_projection = self.shadow_light.viewProjectionMatrix(),
        },
    };
}

pub fn beginShadows(self: *DeferredRenderer) void {
    self.shadow_map.beginDepthPass();
}

pub fn endShadows(self: *DeferredRenderer) void {
    self.shadow_map.endDepthPass();
}

pub fn beginGeometry(self: *DeferredRenderer) void {
    self.size = framebufferSize(self.window);
    self.gbuffer.resize(self.size[0], self.size[1]);
    self.hdr.resize(self.size[0], self.size[1]);
    self.ssao.resize(self.size[0], self.size[1]);
    self.bloom.resize(self.size[0], self.size[1]);

    self.gbuffer.beginGeometryPass();
}

pub fn endGeometry(self: *DeferredRenderer) void {
    self.gbuffer.endGeometryPass();
}

pub fn finish(self: *DeferredRenderer, ctx: RenderContext, lights: Composite.LightSet) void {
    self.ssao.render(&self.gbuffer, &self.fullscreen, ctx.view, ctx.projection);

    // lit but not tone mapped yet
    self.hdr.bind();
    self.composite.render(.{
        .gbuffer = &self.gbuffer,
        .shadow_map = &self.shadow_map.depth,
        .shadow_view_projection = ctx.lighting.?.shadow_view_projection.?,
        .ssao = self.ssao.texture(),
        .ssao_enabled = self.ssao_enabled,
        .debug_view = self.debug_view,
        .background = self.background,
        .lights = lights,
    }, &self.fullscreen);

    if (self.bloom_enabled) self.bloom.render(&self.hdr.colour, &self.fullscreen);

    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, 0);
    gl.glViewport(0, 0, self.size[0], self.size[1]);
    self.renderFinal();
}

// G cycles the gbuffer views, O and B turn ssao and bloom on and off
pub fn handleDebugKeys(self: *DeferredRenderer, input: *const Input) void {
    if (input.wasPressed(glfw.GLFW_KEY_O)) self.ssao_enabled = !self.ssao_enabled;
    if (input.wasPressed(glfw.GLFW_KEY_B)) self.bloom_enabled = !self.bloom_enabled;
    if (input.wasPressed(glfw.GLFW_KEY_G)) {
        const count: i32 = std.enums.values(Composite.DebugView).len;
        const next = @mod(@backingInt(self.debug_view) + 1, count);
        self.debug_view = @fromBackingInt(@intCast(next));
    }
}

fn renderFinal(self: *DeferredRenderer) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    const uniforms = self.final_uniforms;
    self.shaders.final.bind();
    self.hdr.colour.bind(colour_unit);
    self.bloom.texture().bind(bloom_unit);
    gl.glUniform1i(uniforms.colour, colour_unit);
    gl.glUniform1i(uniforms.bloom, bloom_unit);
    gl.glUniform1f(uniforms.bloom_strength, self.bloom.settings.strength);
    gl.glUniform1i(uniforms.bloom_enabled, @intFromBool(self.bloom_enabled));
    self.fullscreen.draw();
}

fn framebufferSize(window: *Window) [2]gl.GLsizei {
    var width: c_int = 0;
    var height: c_int = 0;
    glfw.glfwGetFramebufferSize(window.window, &width, &height);
    return .{ width, height };
}
