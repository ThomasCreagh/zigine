const c = @import("../c.zig");
const RenderTarget = @import("opengl/RenderTarget.zig");
const Shader = @import("opengl/Shader.zig");
const Texture = @import("opengl/Texture.zig");
const FullscreenTriangle = @import("objects/FullscreenTriangle.zig");

const gl = c.glad;

const Bloom = @This();

const image_unit = 0;

// threshold and strength depend on how bright the scene is
pub const Settings = struct {
    threshold: f32,
    strength: f32,
    blur_passes: usize = 5,
};

const Uniforms = struct {
    bright_colour: gl.GLint,
    bright_threshold: gl.GLint,
    blur_image: gl.GLint,
    blur_horizontal: gl.GLint,
};

// half size, blurred back and forth between the two
targets: [2]RenderTarget,
bright: *Shader,
blur: *Shader,
uniforms: Uniforms,
settings: Settings,

pub fn init(
    width: gl.GLsizei,
    height: gl.GLsizei,
    bright: *Shader,
    blur: *Shader,
    settings: Settings,
) !Bloom {
    const size = halfSize(width, height);

    var first = try RenderTarget.init(size[0], size[1]);
    errdefer first.deinit();

    var second = try RenderTarget.init(size[0], size[1]);
    errdefer second.deinit();

    return .{
        .targets = .{ first, second },
        .bright = bright,
        .blur = blur,
        .settings = settings,
        .uniforms = .{
            .bright_colour = bright.uniform("colour"),
            .bright_threshold = bright.uniform("threshold"),
            .blur_image = blur.uniform("image"),
            .blur_horizontal = blur.uniform("horizontal"),
        },
    };
}

pub fn resize(self: *Bloom, width: gl.GLsizei, height: gl.GLsizei) void {
    const size = halfSize(width, height);
    for (&self.targets) |*target| target.resize(size[0], size[1]);
}

// bright pass into targets[0], then each blur pass goes 0 → 1 → 0
pub fn render(self: *Bloom, source: *const Texture, fullscreen: *const FullscreenTriangle) void {
    gl.glDisable(gl.GL_DEPTH_TEST);
    defer gl.glEnable(gl.GL_DEPTH_TEST);

    const uniforms = self.uniforms;

    self.targets[0].bind();
    self.bright.bind();
    source.bind(image_unit);
    gl.glUniform1i(uniforms.bright_colour, image_unit);
    gl.glUniform1f(uniforms.bright_threshold, self.settings.threshold);
    fullscreen.draw();

    self.blur.bind();
    gl.glUniform1i(uniforms.blur_image, image_unit);
    for (0..self.settings.blur_passes) |_| {
        for ([_]bool{ true, false }) |horizontal| {
            const from: usize = if (horizontal) 0 else 1;
            self.targets[1 - from].bind();
            self.targets[from].colour.bind(image_unit);
            gl.glUniform1i(uniforms.blur_horizontal, @intFromBool(horizontal));
            fullscreen.draw();
        }
    }
}

pub fn texture(self: *const Bloom) *const Texture {
    return &self.targets[0].colour;
}

pub fn deinit(self: *Bloom) void {
    for (&self.targets) |*target| target.deinit();
}

fn halfSize(width: gl.GLsizei, height: gl.GLsizei) [2]gl.GLsizei {
    return .{ @max(@divTrunc(width, 2), 1), @max(@divTrunc(height, 2), 1) };
}
