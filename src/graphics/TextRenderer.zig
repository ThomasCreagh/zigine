const std = @import("std");
const zalg = @import("zalgebra");

const c = @import("../c.zig");
const Window = @import("../Window.zig");
const Shader = @import("opengl/Shader.zig");
const VertexArray = @import("opengl/array.zig").VertexArray;

const gl = c.glad;
const glfw = c.glfw;
const stb = c.stb;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const AutoHashMapUnmanaged = std.AutoHashMapUnmanaged;

const TextRenderer = @This();

// stb_easy_font vertex: x, y, z f32 + rgba u8 = 16 bytes, 4 per quad
const vertex_stride = 16;
const bytes_per_quad = 4 * vertex_stride;
// stb averages ~270 bytes per char and truncates if the buffer is too small
const max_bytes_per_char = 16 * bytes_per_quad;

pub const ItemId = enum(usize) { _ };

pub const TextDesc = struct {
    text: [:0]const u8,
    x: f32 = 0.0,
    y: f32 = 0.0,
    scale: f32 = 1.0,
    colour: zalg.Vec3 = zalg.Vec3.new(1.0, 1.0, 1.0),
    visible: bool = true,
};

pub const UpdateTextDesc = struct {
    text: ?[:0]const u8 = null,
    x: ?f32 = null,
    y: ?f32 = null,
    scale: ?f32 = null,
    colour: ?zalg.Vec3 = null,
    visible: ?bool = null,
};

const TextItem = struct {
    text: [:0]u8,
    x: f32,
    y: f32,
    scale: f32,
    colour: zalg.Vec3,
    visible: bool,
    first_quad: usize = 0,
    num_quads: usize = 0,
};

window: *Window,
program: Shader,
vao: VertexArray,
vbo: gl.GLuint = 0,
ebo: gl.GLuint = 0,

text_items: AutoHashMapUnmanaged(ItemId, TextItem) = .empty,
// scratch reused between rebuilds
vertices: ArrayList(u8) = .empty,
indices: ArrayList(u32) = .empty,
total_quads: usize = 0,
dirty: bool = false,
next_id: usize = 0,

// Shader variable IDs
screen_size_id: gl.GLint = 0,
offset_id: gl.GLint = 0,
scale_id: gl.GLint = 0,
colour_id: gl.GLint = 0,

pub fn init(io: Io, allocator: Allocator, window: *Window) !TextRenderer {
    var program = try Shader.init(
        io,
        allocator,
        "assets/shaders/text.vert",
        "assets/shaders/text.frag",
    );
    errdefer program.deinit();

    const vao = VertexArray.init();
    errdefer vao.deinit();

    var vbo: gl.GLuint = 0;
    gl.glGenBuffers(1, &vbo);
    errdefer gl.glDeleteBuffers(1, &vbo);

    var ebo: gl.GLuint = 0;
    gl.glGenBuffers(1, &ebo);
    errdefer gl.glDeleteBuffers(1, &ebo);

    // the element buffer binding is saved in the VAO
    vao.bind();
    gl.glBindBuffer(gl.GL_ARRAY_BUFFER, vbo);
    gl.glBindBuffer(gl.GL_ELEMENT_ARRAY_BUFFER, ebo);

    // only x, y are used; z and colour are skipped by the stride
    gl.glEnableVertexAttribArray(0);
    gl.glVertexAttribPointer(0, 2, gl.GL_FLOAT, gl.GL_FALSE, vertex_stride, null);

    vao.unbind();

    return .{
        .window = window,
        .program = program,
        .vao = vao,
        .vbo = vbo,
        .ebo = ebo,
        .screen_size_id = gl.glGetUniformLocation(program.id, "screenSize"),
        .offset_id = gl.glGetUniformLocation(program.id, "offset"),
        .scale_id = gl.glGetUniformLocation(program.id, "scale"),
        .colour_id = gl.glGetUniformLocation(program.id, "textColour"),
    };
}

pub fn add(self: *TextRenderer, allocator: Allocator, desc: TextDesc) !ItemId {
    const owned = try allocator.dupeSentinel(u8, desc.text, 0);
    errdefer allocator.free(owned);

    const id: ItemId = @fromBackingInt(@intCast(self.next_id));
    try self.text_items.put(allocator, id, .{
        .text = owned,
        .x = desc.x,
        .y = desc.y,
        .scale = desc.scale,
        .colour = desc.colour,
        .visible = desc.visible,
    });

    self.next_id += 1;
    self.dirty = true;
    return id;
}

pub fn update(
    self: *TextRenderer,
    allocator: Allocator,
    item_id: ItemId,
    desc: UpdateTextDesc,
) !void {
    const item = self.text_items.getPtr(item_id) orelse return error.UnknownTextItem;

    // only a text change needs new vertices, the rest are uniforms
    if (desc.text) |text| {
        const owned = try allocator.dupeSentinel(u8, text, 0);
        allocator.free(item.text);
        item.text = owned;
        self.dirty = true;
    }

    if (desc.x) |x| item.x = x;
    if (desc.y) |y| item.y = y;
    if (desc.scale) |scale| item.scale = scale;
    if (desc.colour) |colour| item.colour = colour;
    if (desc.visible) |visible| item.visible = visible;
}

pub fn remove(self: *TextRenderer, allocator: Allocator, item_id: ItemId) void {
    if (self.text_items.fetchRemove(item_id)) |kv| {
        allocator.free(kv.value.text);
        self.dirty = true;
    }
}

pub fn render(self: *TextRenderer, allocator: Allocator) !void {
    if (self.dirty) try self.rebuild(allocator);
    if (self.total_quads == 0) return;

    var fb_w: c_int = 0;
    var fb_h: c_int = 0;
    glfw.glfwGetFramebufferSize(self.window.window, &fb_w, &fb_h);

    // text sits on top of everything, and the y flip reverses the winding
    const depth_was_on = gl.glIsEnabled(gl.GL_DEPTH_TEST) == gl.GL_TRUE;
    const cull_was_on = gl.glIsEnabled(gl.GL_CULL_FACE) == gl.GL_TRUE;
    gl.glDisable(gl.GL_DEPTH_TEST);
    gl.glDisable(gl.GL_CULL_FACE);
    defer {
        if (depth_was_on) gl.glEnable(gl.GL_DEPTH_TEST);
        if (cull_was_on) gl.glEnable(gl.GL_CULL_FACE);
    }

    self.program.bind();
    self.vao.bind();
    defer self.vao.unbind();

    gl.glUniform2f(self.screen_size_id, @floatFromInt(fb_w), @floatFromInt(fb_h));

    var it = self.text_items.valueIterator();
    while (it.next()) |item| {
        if (!item.visible or item.num_quads == 0) continue;

        gl.glUniform2f(self.offset_id, item.x, item.y);
        gl.glUniform1f(self.scale_id, item.scale);
        gl.glUniform3f(self.colour_id, item.colour.x(), item.colour.y(), item.colour.z());

        gl.glDrawElements(
            gl.GL_TRIANGLES,
            @intCast(item.num_quads * 6),
            gl.GL_UNSIGNED_INT,
            @ptrFromInt(item.first_quad * 6 * @sizeOf(u32)), // byte offset into the EBO
        );
    }
}

fn rebuild(self: *TextRenderer, allocator: Allocator) !void {
    self.vertices.clearRetainingCapacity();
    var total_quads: usize = 0;

    // every item is generated at (0, 0); position and scale are uniforms
    var it = self.text_items.valueIterator();
    while (it.next()) |item| {
        const max_bytes = (item.text.len + 1) * max_bytes_per_char;
        const start = self.vertices.items.len;
        try self.vertices.resize(allocator, start + max_bytes);

        // stb only reads text, the C signature just isn't const
        const quads = stb.stb_easy_font_print(
            0.0,
            0.0,
            @constCast(item.text.ptr),
            null,
            self.vertices.items[start..].ptr,
            @intCast(max_bytes),
        );

        item.first_quad = total_quads;
        item.num_quads = @intCast(quads);
        total_quads += item.num_quads;

        self.vertices.shrinkRetainingCapacity(start + item.num_quads * bytes_per_quad);
    }

    // no GL_QUADS in core 3.3, so each quad becomes two triangles
    try self.indices.resize(allocator, total_quads * 6);
    for (0..total_quads) |quad| {
        const base: u32 = @intCast(quad * 4);
        const i = quad * 6;
        self.indices.items[i..][0..6].* = .{ base, base + 1, base + 2, base, base + 2, base + 3 };
    }

    self.vao.bind();
    defer self.vao.unbind();

    gl.glBindBuffer(gl.GL_ARRAY_BUFFER, self.vbo);
    gl.glBufferData(
        gl.GL_ARRAY_BUFFER,
        @intCast(self.vertices.items.len),
        self.vertices.items.ptr,
        gl.GL_DYNAMIC_DRAW,
    );

    gl.glBufferData(
        gl.GL_ELEMENT_ARRAY_BUFFER,
        @intCast(self.indices.items.len * @sizeOf(u32)),
        self.indices.items.ptr,
        gl.GL_DYNAMIC_DRAW,
    );

    self.total_quads = total_quads;
    self.dirty = false;
}

pub fn deinit(self: *TextRenderer, allocator: Allocator) void {
    var it = self.text_items.valueIterator();
    while (it.next()) |item| allocator.free(item.text);
    self.text_items.deinit(allocator);

    self.vertices.deinit(allocator);
    self.indices.deinit(allocator);

    gl.glDeleteBuffers(1, &self.ebo);
    gl.glDeleteBuffers(1, &self.vbo);
    self.vao.deinit();
    self.program.deinit();
}
