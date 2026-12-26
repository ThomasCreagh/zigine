const std = @import("std");

const Transform = @import("../Transform.zig");
const Shader = @import("../opengl/Shader.zig");
const SceneObject = @import("../SceneObject.zig");
const RenderContext = @import("../RenderContext.zig");
const Mesh = @import("Mesh.zig");
const TextureManager = @import("../TextureManager.zig");
const Texture = @import("../opengl/Texture.zig");
const obj_loader = @import("../obj_loader.zig");

const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;

const StaticModel = @This();

const vtable: SceneObject.VTable = .{
    .render = render,
    .renderShadow = renderShadow,
    .getTransform = getTransform,
    .deinit = deinit,
};

transform: Transform = .{},
enable: bool = true,
meshes: ArrayList(*Mesh) = .empty,

pub fn init(
    allocator: Allocator,
    program: *Shader,
    depth_program: *Shader,
    textures: *TextureManager,
    model: *const obj_loader.Model,
) !*StaticModel {
    const self = try allocator.create(StaticModel);
    errdefer allocator.destroy(self);

    self.* = .{};

    errdefer self.deinitMeshes(allocator);

    for (model.parts) |part| {
        const mesh = try Mesh.init(
            allocator,
            program,
            depth_program,
            part.data,
        );
        errdefer mesh.sceneObject().deinit(allocator);

        mesh.material = .{
            .diffuse_colour = part.diffuse_colour,
            .diffuse_texture = try loadTexture(textures, part),
        };

        try self.meshes.append(allocator, mesh);
    }

    return self;
}

pub fn render(ptr: *anyopaque, ctx: RenderContext) void {
    const self: *StaticModel = @ptrCast(@alignCast(ptr));

    if (self.enable == false) return;

    for (self.meshes.items) |mesh| {
        mesh.transform = self.transform;
        mesh.sceneObject().render(ctx);
    }
}

pub fn renderShadow(ptr: *anyopaque, ctx: RenderContext) void {
    const self: *StaticModel = @ptrCast(@alignCast(ptr));

    if (self.enable == false) return;

    for (self.meshes.items) |mesh| {
        mesh.transform = self.transform;
        mesh.sceneObject().renderShadow(ctx);
    }
}

pub fn getTransform(ptr: *anyopaque) *Transform {
    const self: *StaticModel = @ptrCast(@alignCast(ptr));
    return &self.transform;
}

pub fn sceneObject(self: *StaticModel) SceneObject {
    return .{
        .ptr = self,
        .vtable = &vtable,
    };
}

pub fn deinit(ptr: *anyopaque, allocator: Allocator) void {
    const self: *StaticModel = @ptrCast(@alignCast(ptr));
    self.deinitMeshes(allocator);
    allocator.destroy(self);
}

fn loadTexture(textures: *TextureManager, part: obj_loader.Part) !?*const Texture {
    const path = part.texture_path orelse return null;

    return textures.get(path, .material) catch |err| switch (err) {
        error.TextureLoadFailed => null,
        else => |other| return other,
    };
}

fn deinitMeshes(self: *StaticModel, allocator: Allocator) void {
    for (self.meshes.items) |mesh| {
        mesh.sceneObject().deinit(allocator);
    }
    self.meshes.deinit(allocator);
}
