// SPDX-License-Identifier: AGPL-3.0-or-later
//! What is to be drawn, as one list in order: rectangles and glyphs, which
//! a `Shader` draws in one call. Places are in pixels, y downwards. It
//! knows nothing of who shows it.

const std = @import("std");
const font = @import("font");
const Allocator = std.mem.Allocator;

pub const Glyphs = @import("glyphs.zig").Glyphs;

/// What draws a list, as the GPU's maker of programs takes it. The two
/// languages draw alike: a change to one is made to the other.
pub const Shader = enum(u32) {
    /// Both stages, for WebGPU.
    wgsl,
    /// For WebGL2, which has the outlines in a texture.
    vertex_glsl,
    fragment_glsl,
    _,

    /// Its parts, to be put one after another; none for an unknown one.
    pub fn parts(s: Shader) [3][]const u8 {
        return switch (s) {
            .wgsl => .{ font.shader(.wgsl), @embedFile("shader.wgsl"), "" },
            .vertex_glsl => .{ @embedFile("vertex.glsl"), "", "" },
            .fragment_glsl => .{ glsl_head, font.shader(.glsl), @embedFile("fragment.glsl") },
            _ => .{ "", "", "" },
        };
    }

    const glsl_head =
        \\#version 300 es
        \\#define HB_GPU_ATLAS_2D
        \\precision highp float;
        \\precision highp int;
        \\
    ;
};

/// As the GPU reads it: red in the lowest byte, alpha in the highest.
pub const Color = packed struct(u32) {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub fn hex(rgb: u24) Color {
        return .{ .r = @truncate(rgb >> 16), .g = @truncate(rgb >> 8), .b = @truncate(rgb) };
    }

    pub fn faded(c: Color, a: u8) Color {
        var x = c;
        x.a = a;
        return x;
    }
};

/// One rectangle, and what is in it. The layout is that of the shaders.
pub const Item = extern struct {
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
    /// Where those are in the glyph, in font units.
    u0: f32 = 0,
    v0: f32 = 0,
    u1: f32 = 0,
    v1: f32 = 0,
    color: Color,
    /// Where its outline begins; `solid` for a plain rectangle.
    glyph: u32 = solid,

    pub const solid = std.math.maxInt(u32);
};

pub const List = struct {
    gpa: Allocator,
    items: std.ArrayList(Item) = .empty,
    glyphs: *Glyphs,
    /// Nothing is drawn outside of it.
    clip: Clip = .{},
    /// Memory ran out: some of it is missing.
    failed: bool = false,

    pub const Clip = struct {
        left: f32 = -std.math.inf(f32),
        top: f32 = -std.math.inf(f32),
        right: f32 = std.math.inf(f32),
        bottom: f32 = std.math.inf(f32),
    };

    pub fn deinit(l: *List) void {
        l.items.deinit(l.gpa);
    }

    pub fn clear(l: *List) void {
        l.items.clearRetainingCapacity();
        l.clip = .{};
        l.failed = false;
    }

    pub fn rect(l: *List, left: f32, top: f32, right: f32, bottom: f32, color: Color) void {
        l.put(.{ .left = left, .top = top, .right = right, .bottom = bottom, .color = color });
    }

    /// One line of text from `x` on, standing on `baseline`: how wide it is.
    pub fn text(l: *List, x: f32, baseline: f32, size: f32, color: Color, string: []const u8) f32 {
        const run = l.glyphs.shape(string) catch return l.fail();
        const scale = size / @as(f32, @floatFromInt(l.glyphs.face.em));
        for (run.placed) |p| {
            const e = l.glyphs.entry(p.glyph) catch return l.fail();
            if (e.at == Item.solid) continue;
            const ox = x + scale * @as(f32, @floatFromInt(p.x));
            const oy = baseline - scale * @as(f32, @floatFromInt(p.y));
            // A pixel more all round, for its soft edge.
            const em = 1 / scale;
            const u_0 = @as(f32, @floatFromInt(e.box.left)) - em;
            const u_1 = @as(f32, @floatFromInt(e.box.right)) + em;
            const v_0 = @as(f32, @floatFromInt(e.box.top)) + em;
            const v_1 = @as(f32, @floatFromInt(e.box.bottom)) - em;
            l.put(.{
                .left = ox + scale * u_0,
                .right = ox + scale * u_1,
                .top = oy - scale * v_0,
                .bottom = oy - scale * v_1,
                .u0 = u_0,
                .v0 = v_0,
                .u1 = u_1,
                .v1 = v_1,
                .color = color,
                .glyph = e.at,
            });
        }
        return scale * @as(f32, @floatFromInt(run.width));
    }

    /// How wide it would be.
    pub fn width(l: *List, size: f32, string: []const u8) f32 {
        const run = l.glyphs.shape(string) catch return l.fail();
        return size / @as(f32, @floatFromInt(l.glyphs.face.em)) * @as(f32, @floatFromInt(run.width));
    }

    fn fail(l: *List) f32 {
        l.failed = true;
        return 0;
    }

    fn put(l: *List, whole: Item) void {
        var i = whole;
        i.left = @max(i.left, l.clip.left);
        i.right = @min(i.right, l.clip.right);
        i.top = @max(i.top, l.clip.top);
        i.bottom = @min(i.bottom, l.clip.bottom);
        if (!(i.left < i.right and i.top < i.bottom)) return;
        const across = (whole.u1 - whole.u0) / (whole.right - whole.left);
        const down = (whole.v1 - whole.v0) / (whole.bottom - whole.top);
        i.u0 = whole.u0 + across * (i.left - whole.left);
        i.u1 = whole.u1 - across * (whole.right - i.right);
        i.v0 = whole.v0 + down * (i.top - whole.top);
        i.v1 = whole.v1 - down * (whole.bottom - i.bottom);
        l.items.append(l.gpa, i) catch {
            l.failed = true;
        };
    }
};

test {
    _ = @import("draw_test.zig");
}
