const c = @import("../../c.zig");
const VertexArray = @import("../opengl/array.zig").VertexArray;

const gl = c.glad;

// one triangle big enough to cover the screen, the corners come from
// gl_VertexID in fullscreen.vert so there are no vertex buffers.
// core 3.3 still needs a VAO bound to draw, so this one stays empty
const FullscreenTriangle = @This();

vao: VertexArray,

pub fn init() FullscreenTriangle {
    const vao = VertexArray.init();
    vao.unbind();
    return .{ .vao = vao };
}

pub fn draw(self: *const FullscreenTriangle) void {
    self.vao.bind();
    gl.glDrawArrays(gl.GL_TRIANGLES, 0, 3);
}

pub fn deinit(self: *const FullscreenTriangle) void {
    self.vao.deinit();
}
