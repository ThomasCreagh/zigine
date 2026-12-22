const std = @import("std");
const Window = @import("Window.zig");

const bufPrintSentinel = std.fmt.bufPrintSentinel;
const Io = std.Io;

const FrameStats = @This();

const name = "zigine";

fps_timer: f32 = 0.0,
frame_count: u32 = 0,
fps: f32 = 0.0,
frame_ms: f32 = 0.0,
buf: []u8,

pub fn update(self: *FrameStats, dt: f32) bool {
    self.fps_timer += dt;
    self.frame_count += 1;

    if (self.fps_timer >= 1.0) {
        self.calcFps();
        return true;
    }
    return false;
}

fn calcFps(self: *FrameStats) void {
    self.fps = @as(f32, @floatFromInt(self.frame_count)) / self.fps_timer;
    self.frame_ms = 1000 / self.fps;

    self.fps_timer = 0.0;
    self.frame_count = 0;
}

pub fn format(self: *FrameStats) ![:0]u8 {
    return try bufPrintSentinel(self.buf, "{s} | {d:.1} FPS | {d:.1}", .{ name, self.fps, self.frame_ms }, 0);
}
