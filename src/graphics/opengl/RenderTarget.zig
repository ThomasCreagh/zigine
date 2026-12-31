const std = @import("std");
const c = @import("../../c.zig");
const Texture = @import("Texture.zig");

const gl = c.glad;

// one HDR colour texture to render a fullscreen pass into
const RenderTarget = @This();

pub const Error = error{
    FrameBufferIncomplete,
};

id: gl.GLuint = 0,
colour: Texture = .{},
width: gl.GLsizei = 0,
height: gl.GLsizei = 0,

pub fn init(width: gl.GLsizei, height: gl.GLsizei) !RenderTarget {
    var self: RenderTarget = .{};

    gl.glGenTextures(1, &self.colour.id);
    gl.glGenFramebuffers(1, &self.id);
    errdefer self.deinit();

    self.allocate(width, height);

    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, self.id);
    defer gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, 0);

    gl.glFramebufferTexture2D(
        gl.GL_FRAMEBUFFER,
        gl.GL_COLOR_ATTACHMENT0,
        gl.GL_TEXTURE_2D,
        self.colour.id,
        0,
    );

    const status = gl.glCheckFramebufferStatus(gl.GL_FRAMEBUFFER);
    if (status != gl.GL_FRAMEBUFFER_COMPLETE) {
        std.debug.print("RenderTarget incomplete: 0x{x}\n", .{status});
        return Error.FrameBufferIncomplete;
    }

    return self;
}

pub fn resize(self: *RenderTarget, width: gl.GLsizei, height: gl.GLsizei) void {
    if (width == self.width and height == self.height) return;
    if (width == 0 or height == 0) return;
    self.allocate(width, height);
}

pub fn bind(self: *const RenderTarget) void {
    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, self.id);
    gl.glViewport(0, 0, self.width, self.height);
}

pub fn deinit(self: *RenderTarget) void {
    gl.glDeleteFramebuffers(1, &self.id);
    self.id = 0;
    self.colour.deinit();
}

fn allocate(self: *RenderTarget, width: gl.GLsizei, height: gl.GLsizei) void {
    self.width = width;
    self.height = height;

    gl.glBindTexture(gl.GL_TEXTURE_2D, self.colour.id);
    defer gl.glBindTexture(gl.GL_TEXTURE_2D, 0);

    gl.glTexImage2D(
        gl.GL_TEXTURE_2D,
        0,
        gl.GL_RGBA16F,
        width,
        height,
        0,
        gl.GL_RGBA,
        gl.GL_FLOAT,
        null,
    );

    // linear, so the half size bloom blurs smoothly when it is scaled back up
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MIN_FILTER, gl.GL_LINEAR);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MAG_FILTER, gl.GL_LINEAR);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_S, gl.GL_CLAMP_TO_EDGE);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_T, gl.GL_CLAMP_TO_EDGE);
}
