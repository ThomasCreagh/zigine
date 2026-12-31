const std = @import("std");
const zalg = @import("zalgebra");
const c = @import("../c.zig");
const GBuffer = @import("opengl/GBuffer.zig");
const Shader = @import("opengl/Shader.zig");
const Texture = @import("opengl/Texture.zig");
const FullscreenTriangle = @import("objects/FullscreenTriangle.zig");
const RenderContext = @import("RenderContext.zig");

const gl = c.glad;

const Composite = @This();

// same as the light arrays in composite.frag
pub const max_lights = 32;

pub const DebugView = enum(i32) { final, position, normal, albedo };

// each pixel is lit only by the light in its slot, written by gbuffer.frag
pub const LightSet = struct {
    positions: []const zalg.Vec3,
    intensities: []const zalg.Vec3,
    // the slot whose light the shadow map belongs to, -1 for none
    shadow_slot: i32 = -1,
};

pub const Inputs = struct {
    gbuffer: *const GBuffer,
    shadow_map: *const Texture,
    shadow_view_projection: zalg.Mat4,
    ssao: *const Texture,
    ssao_enabled: bool,
    debug_view: DebugView,
    background: zalg.Vec3,
    lights: LightSet,
};

const Uniforms = struct {
    g_position: gl.GLint,
    g_normal: gl.GLint,
    g_albedo: gl.GLint,
    shadow_map: gl.GLint,
    light_vp: gl.GLint,
    background: gl.GLint,
    debug_view: gl.GLint,
    light_positions: gl.GLint,
    light_intensities: gl.GLint,
    shadow_slot: gl.GLint,
    ssao: gl.GLint,
    ssao_enabled: gl.GLint,
};

program: *Shader,
uniforms: Uniforms,

pub fn init(program: *Shader) Composite {
    return .{
        .program = program,
        .uniforms = .{
            .g_position = program.uniform("gPosition"),
            .g_normal = program.uniform("gNormal"),
            .g_albedo = program.uniform("gAlbedo"),
            .shadow_map = program.uniform("shadowMap"),
            .light_vp = program.uniform("lightVP"),
            .background = program.uniform("background"),
            .debug_view = program.uniform("debugView"),
            .light_positions = program.uniform("lightPositions"),
            .light_intensities = program.uniform("lightIntensities"),
            .shadow_slot = program.uniform("shadowSlot"),
            .ssao = program.uniform("ssao"),
            .ssao_enabled = program.uniform("ssaoEnabled"),
        },
    };
}

pub fn render(self: *const Composite, inputs: Inputs, fullscreen: *const FullscreenTriangle) void {
    std.debug.assert(inputs.lights.positions.len <= max_lights);
    std.debug.assert(inputs.lights.intensities.len == inputs.lights.positions.len);

    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    const uniforms = self.uniforms;
    self.program.bind();

    inputs.gbuffer.bindTextures(
        RenderContext.g_position_unit,
        RenderContext.g_normal_unit,
        RenderContext.g_albedo_unit,
    );
    inputs.shadow_map.bind(RenderContext.shadow_map_unit);
    inputs.ssao.bind(RenderContext.ssao_unit);

    gl.glUniform1i(uniforms.g_position, RenderContext.g_position_unit);
    gl.glUniform1i(uniforms.g_normal, RenderContext.g_normal_unit);
    gl.glUniform1i(uniforms.g_albedo, RenderContext.g_albedo_unit);
    gl.glUniform1i(uniforms.shadow_map, RenderContext.shadow_map_unit);
    gl.glUniform1i(uniforms.ssao, RenderContext.ssao_unit);
    gl.glUniform1i(uniforms.ssao_enabled, @intFromBool(inputs.ssao_enabled));
    gl.glUniformMatrix4fv(uniforms.light_vp, 1, gl.GL_FALSE, @ptrCast(&inputs.shadow_view_projection.data[0][0]));
    gl.glUniform3fv(uniforms.background, 1, @ptrCast(&inputs.background.data));
    gl.glUniform1i(uniforms.debug_view, @backingInt(inputs.debug_view));

    const lights = inputs.lights;
    const count: gl.GLsizei = @intCast(lights.positions.len);
    gl.glUniform3fv(uniforms.light_positions, count, @ptrCast(lights.positions.ptr));
    gl.glUniform3fv(uniforms.light_intensities, count, @ptrCast(lights.intensities.ptr));
    gl.glUniform1i(uniforms.shadow_slot, lights.shadow_slot);

    fullscreen.draw();
}
