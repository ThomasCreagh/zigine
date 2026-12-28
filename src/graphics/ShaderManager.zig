const std = @import("std");
const Shader = @import("opengl/Shader.zig");

const Io = std.Io;

const ShaderManager = @This();

axis: Shader,
skybox: Shader,
cornell: Shader,
lit: Shader,
depth: Shader,
gbuffer: Shader,
composite: Shader,

pub fn init(
    io: Io,
    allocator: std.mem.Allocator,
) !ShaderManager {
    var axis = try Shader.init(
        io,
        allocator,
        "assets/shaders/axis.vert",
        "assets/shaders/axis.frag",
    );
    errdefer axis.deinit();

    var skybox = try Shader.init(
        io,
        allocator,
        "assets/shaders/skybox.vert",
        "assets/shaders/skybox.frag",
    );
    errdefer skybox.deinit();

    var cornell = try Shader.init(
        io,
        allocator,
        "assets/shaders/cornell.vert",
        "assets/shaders/cornell.frag",
    );
    errdefer cornell.deinit();

    var lit = try Shader.init(
        io,
        allocator,
        "assets/shaders/lit.vert",
        "assets/shaders/lit.frag",
    );
    errdefer lit.deinit();

    var depth = try Shader.init(
        io,
        allocator,
        "assets/shaders/depth.vert",
        "assets/shaders/depth.frag",
    );
    errdefer depth.deinit();

    var gbuffer = try Shader.init(
        io,
        allocator,
        "assets/shaders/lit.vert",
        "assets/shaders/gbuffer.frag",
    );
    errdefer gbuffer.deinit();

    var composite = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/composite.frag",
    );
    errdefer composite.deinit();

    return .{
        .axis = axis,
        .skybox = skybox,
        .cornell = cornell,
        .lit = lit,
        .depth = depth,
        .gbuffer = gbuffer,
        .composite = composite,
    };
}

pub fn deinit(self: *ShaderManager) void {
    self.axis.deinit();
    self.skybox.deinit();
    self.cornell.deinit();
    self.lit.deinit();
    self.depth.deinit();
    self.gbuffer.deinit();
    self.composite.deinit();
}
