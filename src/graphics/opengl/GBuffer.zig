const std = @import("std");
const c = @import("../../c.zig");
const Texture = @import("Texture.zig");

const gl = c.glad;

const GBuffer = @This();

pub const Error = error{
    FrameBufferIncomplete,
};

// colour attachments, in the same order as the gbuffer.frag outputs
const Attachment = struct {
    internal_format: gl.GLint,
    format: gl.GLenum,
    data_type: gl.GLenum,
};

// position needs 32 bit floats, 16 bit loses precision far from the origin
const position_format: Attachment = .{ .internal_format = gl.GL_RGBA32F, .format = gl.GL_RGBA, .data_type = gl.GL_FLOAT };
const normal_format: Attachment = .{ .internal_format = gl.GL_RGBA16F, .format = gl.GL_RGBA, .data_type = gl.GL_FLOAT };
const albedo_format: Attachment = .{ .internal_format = gl.GL_RGBA8, .format = gl.GL_RGBA, .data_type = gl.GL_UNSIGNED_BYTE };

id: gl.GLuint = 0,
position: Texture = .{},
normal: Texture = .{},
albedo: Texture = .{},
depth: Texture = .{},
width: gl.GLsizei = 0,
height: gl.GLsizei = 0,

pub fn init(width: gl.GLsizei, height: gl.GLsizei) !GBuffer {
    var self: GBuffer = .{};

    gl.glGenTextures(1, &self.position.id);
    gl.glGenTextures(1, &self.normal.id);
    gl.glGenTextures(1, &self.albedo.id);
    gl.glGenTextures(1, &self.depth.id);
    gl.glGenFramebuffers(1, &self.id);
    errdefer self.deinit();

    self.allocate(width, height);

    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, self.id);
    defer gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, 0);

    attach(gl.GL_COLOR_ATTACHMENT0, self.position);
    attach(gl.GL_COLOR_ATTACHMENT1, self.normal);
    attach(gl.GL_COLOR_ATTACHMENT2, self.albedo);
    attach(gl.GL_DEPTH_STENCIL_ATTACHMENT, self.depth);

    const draw_buffers = [_]gl.GLenum{
        gl.GL_COLOR_ATTACHMENT0,
        gl.GL_COLOR_ATTACHMENT1,
        gl.GL_COLOR_ATTACHMENT2,
    };
    gl.glDrawBuffers(draw_buffers.len, &draw_buffers);

    const status = gl.glCheckFramebufferStatus(gl.GL_FRAMEBUFFER);
    if (status != gl.GL_FRAMEBUFFER_COMPLETE) {
        std.debug.print("GBuffer incomplete: 0x{x}\n", .{status});
        return Error.FrameBufferIncomplete;
    }

    return self;
}

// reallocates the textures when the window size changes, the ids stay the same
pub fn resize(self: *GBuffer, width: gl.GLsizei, height: gl.GLsizei) void {
    if (width == self.width and height == self.height) return;
    if (width == 0 or height == 0) return; // minimised
    self.allocate(width, height);
}

// binds and clears, everything drawn after this goes into the gbuffer
pub fn beginGeometryPass(self: *const GBuffer) void {
    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, self.id);
    gl.glViewport(0, 0, self.width, self.height);

    // zero everywhere, so position.w == 0 means nothing was drawn there
    gl.glClearColor(0, 0, 0, 0);
    gl.glClear(gl.GL_COLOR_BUFFER_BIT | gl.GL_DEPTH_BUFFER_BIT | gl.GL_STENCIL_BUFFER_BIT);
}

pub fn endGeometryPass(self: *const GBuffer) void {
    gl.glBindFramebuffer(gl.GL_FRAMEBUFFER, 0);
    gl.glViewport(0, 0, self.width, self.height);
}

pub fn bindTextures(
    self: *const GBuffer,
    position_unit: u32,
    normal_unit: u32,
    albedo_unit: u32,
) void {
    self.position.bind(position_unit);
    self.normal.bind(normal_unit);
    self.albedo.bind(albedo_unit);
}

pub fn deinit(self: *GBuffer) void {
    gl.glDeleteFramebuffers(1, &self.id);
    self.id = 0;
    self.position.deinit();
    self.normal.deinit();
    self.albedo.deinit();
    self.depth.deinit();
}

fn allocate(self: *GBuffer, width: gl.GLsizei, height: gl.GLsizei) void {
    self.width = width;
    self.height = height;

    allocateTexture(self.position, width, height, position_format);
    allocateTexture(self.normal, width, height, normal_format);
    allocateTexture(self.albedo, width, height, albedo_format);
    allocateTexture(self.depth, width, height, .{
        .internal_format = gl.GL_DEPTH24_STENCIL8,
        .format = gl.GL_DEPTH_STENCIL,
        .data_type = gl.GL_UNSIGNED_INT_24_8,
    });
}

fn allocateTexture(
    texture: Texture,
    width: gl.GLsizei,
    height: gl.GLsizei,
    attachment: Attachment,
) void {
    gl.glBindTexture(gl.GL_TEXTURE_2D, texture.id);
    defer gl.glBindTexture(gl.GL_TEXTURE_2D, 0);

    gl.glTexImage2D(
        gl.GL_TEXTURE_2D,
        0,
        attachment.internal_format,
        width,
        height,
        0,
        attachment.format,
        attachment.data_type,
        null,
    );

    // nearest, blending two pixels' positions or normals makes no sense
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MIN_FILTER, gl.GL_NEAREST);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_MAG_FILTER, gl.GL_NEAREST);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_S, gl.GL_CLAMP_TO_EDGE);
    gl.glTexParameteri(gl.GL_TEXTURE_2D, gl.GL_TEXTURE_WRAP_T, gl.GL_CLAMP_TO_EDGE);
}

fn attach(attachment: gl.GLenum, texture: Texture) void {
    gl.glFramebufferTexture2D(
        gl.GL_FRAMEBUFFER,
        attachment,
        gl.GL_TEXTURE_2D,
        texture.id,
        0,
    );
}
