// screen space ambient occlution
const std = @import("std");
const zalg = @import("zalgebra");
const c = @import("../c.zig");
const GBuffer = @import("opengl/GBuffer.zig");
const RenderTarget = @import("opengl/RenderTarget.zig");
const Shader = @import("opengl/Shader.zig");
const Texture = @import("opengl/Texture.zig");
const FullscreenTriangle = @import("objects/FullscreenTriangle.zig");
const RenderContext = @import("RenderContext.zig");

const gl = c.glad;

const Ssao = @This();

pub const kernel_size = 32;
const noise_size = 4;
const noise_unit = 0;

// world units, rooms are 400 wide
const radius: f32 = 80;
const bias: f32 = 2;

const Uniforms = struct {
    g_position: gl.GLint,
    g_normal: gl.GLint,
    noise: gl.GLint,
    samples: gl.GLint,
    view: gl.GLint,
    projection: gl.GLint,
    noise_scale: gl.GLint,
    radius: gl.GLint,
    bias: gl.GLint,
    blur_image: gl.GLint,
};

ao: RenderTarget,
blurred: RenderTarget,
noise: Texture,
kernel: [kernel_size]zalg.Vec3,
program: *Shader,
blur_program: *Shader,
uniforms: Uniforms,

pub fn init(width: gl.GLsizei, height: gl.GLsizei, program: *Shader, blur_program: *Shader) !Ssao {
    var ao = try RenderTarget.init(width, height);
    errdefer ao.deinit();

    var blurred = try RenderTarget.init(width, height);
    errdefer blurred.deinit();

    // fixed seed, pattern same every run
    var prng = std.Random.DefaultPrng.init(44052);
    const random = prng.random();

    return .{
        .ao = ao,
        .blurred = blurred,
        .noise = initNoise(random),
        .kernel = initKernel(random),
        .program = program,
        .blur_program = blur_program,
        .uniforms = .{
            .g_position = gl.glGetUniformLocation(program.id, "gPosition"),
            .g_normal = gl.glGetUniformLocation(program.id, "gNormal"),
            .noise = gl.glGetUniformLocation(program.id, "noise"),
            .samples = gl.glGetUniformLocation(program.id, "samples"),
            .view = gl.glGetUniformLocation(program.id, "view"),
            .projection = gl.glGetUniformLocation(program.id, "projection"),
            .noise_scale = gl.glGetUniformLocation(program.id, "noiseScale"),
            .radius = gl.glGetUniformLocation(program.id, "radius"),
            .bias = gl.glGetUniformLocation(program.id, "bias"),
            .blur_image = gl.glGetUniformLocation(blur_program.id, "image"),
        },
    };
}

pub fn resize(self: *Ssao, width: gl.GLsizei, height: gl.GLsizei) void {
    self.ao.resize(width, height);
    self.blurred.resize(width, height);
}

pub fn render(
    self: *Ssao,
    gbuffer: *const GBuffer,
    fullscreen: *const FullscreenTriangle,
    view: zalg.Mat4,
    projection: zalg.Mat4,
) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    const uniforms = self.uniforms;

    self.ao.bind();
    self.program.bind();
    gbuffer.bindTextures(RenderContext.g_position_unit, RenderContext.g_normal_unit, RenderContext.g_albedo_unit);
    self.noise.bind(noise_unit);
    gl.glUniform1i(uniforms.g_position, RenderContext.g_position_unit);
    gl.glUniform1i(uniforms.g_normal, RenderContext.g_normal_unit);
    gl.glUniform1i(uniforms.noise, noise_unit);
    gl.glUniform3fv(uniforms.samples, kernel_size, @ptrCast(&self.kernel));
    gl.glUniformMatrix4fv(uniforms.view, 1, gl.GL_FALSE, @ptrCast(&view.data[0][0]));
    gl.glUniformMatrix4fv(uniforms.projection, 1, gl.GL_FALSE, @ptrCast(&projection.data[0][0]));
    gl.glUniform2f(
        uniforms.noise_scale,
        @as(f32, @floatFromInt(self.ao.width)) / noise_size,
        @as(f32, @floatFromInt(self.ao.height)) / noise_size,
    );
    gl.glUniform1f(uniforms.radius, radius);
    gl.glUniform1f(uniforms.bias, bias);
    fullscreen.draw();

    self.blurred.bind();
    self.blur_program.bind();
    self.ao.colour.bind(noise_unit);
    gl.glUniform1i(uniforms.blur_image, noise_unit);
    fullscreen.draw();
}

pub fn texture(self: *const Ssao) *const Texture {
    return &self.blurred.colour;
}

pub fn deinit(self: *Ssao) void {
    self.ao.deinit();
    self.blurred.deinit();
    self.noise.deinit();
}

// points in the +z hemisphere, packed closer to the centre so near geometry counts most
fn initKernel(random: std.Random) [kernel_size]zalg.Vec3 {
    var kernel: [kernel_size]zalg.Vec3 = undefined;
    for (&kernel, 0..) |*sample, i| {
        const direction = zalg.Vec3.new(
            random.float(f32) * 2 - 1,
            random.float(f32) * 2 - 1,
            random.float(f32),
        ).norm();

        const t = @as(f32, @floatFromInt(i)) / kernel_size;
        const scale = 0.1 + 0.9 * t * t;
        sample.* = direction.scale(random.float(f32) * scale);
    }
    return kernel;
}

// random rotations around the normal, tiled over the screen and blurred away after
fn initNoise(random: std.Random) Texture {
    var data: [noise_size * noise_size * 3]f32 = undefined;
    for (0..noise_size * noise_size) |i| {
        data[i * 3] = random.float(f32) * 2 - 1;
        data[i * 3 + 1] = random.float(f32) * 2 - 1;
        data[i * 3 + 2] = 0;
    }

    var noise: Texture = .{};
    gl.glGenTextures(1, &noise.id);
    gl.glBindTexture(gl.GL_TEXTURE_2D, noise.id);
    defer gl.glBindTexture(gl.GL_TEXTURE_2D, 0);

    gl.glTexImage2D(gl.GL_TEXTURE_2D, 0, gl.GL_RGB16F, noise_size, noise_size, 0, gl.GL_RGB, gl.GL_FLOAT, &data);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MIN_FILTER, gl.GL_NEAREST);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MAG_FILTER, gl.GL_NEAREST);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_S, gl.GL_REPEAT);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_T, gl.GL_REPEAT);
    return noise;
}
