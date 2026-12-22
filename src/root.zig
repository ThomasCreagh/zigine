const std = @import("std");
const zalg = @import("zalgebra");
const c = @import("c.zig");

const Window = @import("Window.zig");
const Input = @import("Input.zig");
const FrameStats = @import("FrameStats.zig");
const Scene = @import("scene/Scene.zig");
const BasicAxis = @import("scene/BasicAxis.zig");
const CornellBox = @import("scene/CornellBox.zig");
const FishTower = @import("scene/FishTower.zig");
const FirstAnimation = @import("scene/FirstAnimation.zig");

const Io = std.Io;
const Timestamp = Io.Timestamp;
const ArrayList = std.ArrayList;
const glfw = c.glfw;

pub const obj_loader = @import("graphics/obj_loader.zig");
pub const gltf_loader = @import("graphics/gltf_loader.zig");

pub fn run(io: Io, allocator: std.mem.Allocator) !void {
    var window = try Window.init();
    defer window.deinit();

    window.vsync(true);
    window.culling(true);

    var input: Input = undefined;
    input.init(&window);

    var scenes: ArrayList(Scene) = .empty;
    defer scenes.deinit(allocator);

    var firstanimation_scene: *FirstAnimation = try .init(io, allocator, &window, &input);
    defer firstanimation_scene.scene().deinit(allocator);
    try scenes.append(allocator, firstanimation_scene.scene());

    var fishtower_scene: *FishTower = try .init(io, allocator, &window, &input);
    defer fishtower_scene.scene().deinit(allocator);
    try scenes.append(allocator, fishtower_scene.scene());

    var cornell_scene: *CornellBox = try .init(io, allocator, &window, &input);
    defer cornell_scene.scene().deinit(allocator);
    try scenes.append(allocator, cornell_scene.scene());

    var basic_scene: *BasicAxis = try .init(io, allocator, &window, &input);
    defer basic_scene.scene().deinit(allocator);
    try scenes.append(allocator, basic_scene.scene());

    var scene = firstanimation_scene.scene();
    scene.enter();

    var frame_stats_buffer: [64]u8 = @splat(0);
    var frame_stats: FrameStats = .{ .buf = &frame_stats_buffer };

    var last = Timestamp.now(io, .awake);
    while (!window.shouldClose()) {
        const dt: f32 = getDt(io, &last);
        if (frame_stats.update(dt)) {
            window.setWindowTitle(try frame_stats.format());
        }

        window.clear(scene.getBackground());
        window.poll();

        updateSelectedScene(&input, &scene, scenes);

        scene.update(dt);
        scene.render();

        window.swapBuffers();

        input.endFrame();
    }
}

fn updateSelectedScene(
    input: *const Input,
    scene: *Scene,
    scenes: ArrayList(Scene),
) void {
    if (input.wasPressed(glfw.GLFW_KEY_1)) {
        scene.* = scenes.items[0];
        scene.enter();
    } else if (input.wasPressed(glfw.GLFW_KEY_2)) {
        scene.* = scenes.items[1];
        scene.enter();
    } else if (input.wasPressed(glfw.GLFW_KEY_3)) {
        scene.* = scenes.items[2];
        scene.enter();
    } else if (input.wasPressed(glfw.GLFW_KEY_4)) {
        scene.* = scenes.items[3];
        scene.enter();
    }
}

fn getDt(io: Io, last: *Timestamp) f32 {
    const now = Timestamp.now(io, .awake);

    const elapsed = last.durationTo(now);
    last.* = now;

    return @as(
        f32,
        @floatFromInt(elapsed.toNanoseconds()),
    ) / 1_000_000_000.0;
}
