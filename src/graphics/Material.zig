const zalg = @import("zalgebra");
const std = @import("std");
const Texture = @import("opengl/Texture.zig");

// written to the gbuffer, so later passes know how to treat the pixel
pub const Kind = enum(i32) {
    diffuse,
    emissive,
    mirror,
    glass,

    // material names in the model files pick the kind, anything else is diffuse
    pub fn fromName(name: []const u8) Kind {
        inline for (.{ Kind.emissive, Kind.mirror, Kind.glass }) |kind| {
            if (std.mem.eql(u8, name, @tagName(kind))) return kind;
        }
        return .diffuse;
    }
};

diffuse_colour: zalg.Vec3 = zalg.Vec3.new(1, 1, 1),
diffuse_texture: ?*const Texture = null,
kind: Kind = .diffuse,
