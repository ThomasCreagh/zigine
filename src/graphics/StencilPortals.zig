const std = @import("std");
const c = @import("../c.zig");
const Mesh = @import("objects/Mesh.zig");
const RenderContext = @import("RenderContext.zig");
const Shader = @import("opengl/Shader.zig");
const Transform = @import("Transform.zig");

const gl = c.glad;
const Allocator = std.mem.Allocator;

// draws things only where they are seen through an opening, using the stencil buffer.
// each portal gets an id, marked inside its parent portal's pixels (0 for the main view),
// then whatever is behind it is drawn with drawInside(id)
const StencilPortals = @This();

pub const Opening = struct {
    width: f32,
    height: f32,
    // from the transform's origin to the opening, along +z
    distance: f32,
};

quad: *Mesh,

pub fn init(allocator: Allocator, program: *Shader, depth_program: *Shader, opening: Opening) !StencilPortals {
    const x = opening.width / 2;
    const z = opening.distance;
    const positions = [_]f32{
        -x, 0,              z,
        x,  0,              z,
        x,  opening.height, z,
        -x, opening.height, z,
    };
    const normals = [_]f32{
        0, 0, 1,
        0, 0, 1,
        0, 0, 1,
        0, 0, 1,
    };
    const indices = [_]u32{ 0, 1, 2, 0, 2, 3 };

    return .{
        .quad = try Mesh.init(allocator, program, depth_program, .{
            .positions = &positions,
            .normals = &normals,
            .indices = &indices,
        }),
    };
}

pub fn deinit(self: *StencilPortals, allocator: Allocator) void {
    self.quad.sceneObject().deinit(allocator);
}

pub fn begin() void {
    gl.glEnable(gl.GL_STENCIL_TEST);
}

pub fn end() void {
    gl.glDisable(gl.GL_STENCIL_TEST);
}

// writes id into the stencil where the opening is visible inside its parent.
// one-sided, so it only counts when seen from the front (+z)
pub fn mark(self: *const StencilPortals, id: u8, parent: u8, transform: Transform, ctx: RenderContext) void {
    std.debug.assert(id > parent);

    const cull_was_on = gl.glIsEnabled(gl.GL_CULL_FACE) == gl.GL_TRUE;
    gl.glEnable(gl.GL_CULL_FACE);
    defer if (!cull_was_on) gl.glDisable(gl.GL_CULL_FACE);
    gl.glColorMask(gl.GL_FALSE, gl.GL_FALSE, gl.GL_FALSE, gl.GL_FALSE);
    defer gl.glColorMask(gl.GL_TRUE, gl.GL_TRUE, gl.GL_TRUE, gl.GL_TRUE);
    gl.glDepthMask(gl.GL_FALSE);
    defer gl.glDepthMask(gl.GL_TRUE);
    defer gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_KEEP);

    self.quad.transform = transform;

    // replace can only write the value it tests against, so invert the parent's
    // pixels first, which lifts them above every id, then replace those with the id
    gl.glStencilFunc(gl.GL_EQUAL, parent, 0xFF);
    gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_INVERT);
    self.quad.sceneObject().render(ctx);

    gl.glStencilFunc(gl.GL_LEQUAL, id, 0xFF);
    gl.glStencilOp(gl.GL_KEEP, gl.GL_KEEP, gl.GL_REPLACE);
    self.quad.sceneObject().render(ctx);
}

pub fn drawInside(id: u8) void {
    gl.glStencilFunc(gl.GL_EQUAL, id, 0xFF);
}

pub fn drawOutside(id: u8) void {
    gl.glStencilFunc(gl.GL_NOTEQUAL, id, 0xFF);
}
