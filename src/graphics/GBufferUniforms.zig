const zalg = @import("zalgebra");
const c = @import("../c.zig");
const Shader = @import("opengl/Shader.zig");

const gl = c.glad;

// per draw values on the gbuffer shader, they stay set until changed
const GBufferUniforms = @This();

program: *Shader,
light_slot: gl.GLint,
has_debug_tint: gl.GLint,
debug_tint: gl.GLint,

pub fn init(program: *Shader) GBufferUniforms {
    return .{
        .program = program,
        .light_slot = program.uniform("lightSlot"),
        .has_debug_tint = program.uniform("hasDebugTint"),
        .debug_tint = program.uniform("debugTint"),
    };
}

// which light in the composite's LightSet lights what is drawn next
pub fn setLightSlot(self: *const GBufferUniforms, slot: usize) void {
    self.program.bind();
    gl.glUniform1i(self.light_slot, @intCast(slot));
}

pub fn setTint(self: *const GBufferUniforms, tint: ?zalg.Vec3) void {
    self.program.bind();
    const colour = tint orelse return gl.glUniform1i(self.has_debug_tint, 0);
    gl.glUniform1i(self.has_debug_tint, 1);
    gl.glUniform3fv(self.debug_tint, 1, @ptrCast(&colour.data));
}
