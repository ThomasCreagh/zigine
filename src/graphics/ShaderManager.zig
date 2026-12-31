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
bloom_bright: Shader,
blur: Shader,
final: Shader,
ssao: Shader,
ssao_blur: Shader,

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

    var bloom_bright = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/bloom_bright.frag",
    );
    errdefer bloom_bright.deinit();

    var blur = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/blur.frag",
    );
    errdefer blur.deinit();

    var final = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/final.frag",
    );
    errdefer final.deinit();

    var ssao = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/ssao.frag",
    );
    errdefer ssao.deinit();

    var ssao_blur = try Shader.init(
        io,
        allocator,
        "assets/shaders/fullscreen.vert",
        "assets/shaders/ssao_blur.frag",
    );
    errdefer ssao_blur.deinit();

    return .{
        .axis = axis,
        .skybox = skybox,
        .cornell = cornell,
        .lit = lit,
        .depth = depth,
        .gbuffer = gbuffer,
        .composite = composite,
        .bloom_bright = bloom_bright,
        .blur = blur,
        .final = final,
        .ssao = ssao,
        .ssao_blur = ssao_blur,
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
    self.bloom_bright.deinit();
    self.blur.deinit();
    self.final.deinit();
    self.ssao.deinit();
    self.ssao_blur.deinit();
}
