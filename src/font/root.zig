// SPDX-License-Identifier: AGPL-3.0-or-later
//! Text: a thin layer over HarfBuzz, which shapes it and encodes the
//! outlines of glyphs so that the GPU draws them at any size. No files and
//! no lines of text here: bytes of a font come in, and positions go out.

const std = @import("std");
const hb = @import("harfbuzz");
const Allocator = std.mem.Allocator;

/// Inter Regular (SIL Open Font License, inter-licence.txt), cut down to
/// Latin letters, digits and a few signs.
pub const inter = @embedFile("inter.otf");

/// All in font units, y upwards.
pub const Placed = struct { glyph: u32, x: i32, y: i32 };

pub const Box = struct { left: i32, bottom: i32, right: i32, top: i32 };

pub const Outline = struct {
    /// As `shader` reads it, until the next `outline`. Empty: no ink.
    texels: []const [4]i16,
    box: Box,
};

pub const Face = struct {
    font: *hb.hb_font_t,
    buffer: *hb.hb_buffer_t,
    encoder: *hb.hb_gpu_draw_t,
    encoded: ?*hb.hb_blob_t = null,
    /// How many font units the size of the text is.
    em: i32,
    ascender: i32,
    descender: i32,

    pub const Error = Allocator.Error || error{InvalidFont};

    /// The bytes must outlive it.
    pub fn init(bytes: []const u8) Error!Face {
        const blob = hb.hb_blob_create(bytes.ptr, @intCast(bytes.len), hb.HB_MEMORY_MODE_READONLY, null, null);
        defer hb.hb_blob_destroy(blob);
        const face = hb.hb_face_create(blob, 0);
        defer hb.hb_face_destroy(face);
        if (hb.hb_face_get_glyph_count(face) == 0) return error.InvalidFont;
        const font = hb.hb_font_create(face) orelse return error.OutOfMemory;
        errdefer hb.hb_font_destroy(font);
        const em: i32 = @intCast(hb.hb_face_get_upem(face));
        hb.hb_font_set_scale(font, em, em);
        const buffer = hb.hb_buffer_create() orelse return error.OutOfMemory;
        errdefer hb.hb_buffer_destroy(buffer);
        const encoder = hb.hb_gpu_draw_create_or_fail() orelse return error.OutOfMemory;
        hb.hb_gpu_draw_set_scale(encoder, em, em);
        var lines: hb.hb_font_extents_t = undefined;
        _ = hb.hb_font_get_h_extents(font, &lines);
        return .{ .font = font, .buffer = buffer, .encoder = encoder, .em = em, .ascender = lines.ascender, .descender = lines.descender };
    }

    pub fn deinit(f: *Face) void {
        hb.hb_blob_destroy(f.encoded);
        hb.hb_gpu_draw_destroy(f.encoder);
        hb.hb_buffer_destroy(f.buffer);
        hb.hb_font_destroy(f.font);
    }

    /// Adds the glyphs of one run of text from x 0 on: how wide it is.
    /// Digits are all as wide as each other.
    pub fn shape(f: *Face, gpa: Allocator, text: []const u8, out: *std.ArrayList(Placed)) Allocator.Error!i32 {
        hb.hb_buffer_reset(f.buffer);
        hb.hb_buffer_add_utf8(f.buffer, text.ptr, @intCast(text.len), 0, @intCast(text.len));
        hb.hb_buffer_guess_segment_properties(f.buffer);
        const digits: hb.hb_feature_t = .{ .tag = tag("tnum"), .value = 1, .start = 0, .end = std.math.maxInt(c_uint) };
        hb.hb_shape(f.font, f.buffer, &digits, 1);
        var len: c_uint = 0;
        const infos = hb.hb_buffer_get_glyph_infos(f.buffer, &len);
        const places = hb.hb_buffer_get_glyph_positions(f.buffer, &len);
        if (hb.hb_buffer_allocation_successful(f.buffer) == 0) return error.OutOfMemory;
        var x: i32 = 0;
        for (0..len) |i| {
            try out.append(gpa, .{ .glyph = infos[i].codepoint, .x = x + places[i].x_offset, .y = places[i].y_offset });
            x += places[i].x_advance;
        }
        return x;
    }

    pub fn outline(f: *Face, glyph: u32) Allocator.Error!Outline {
        hb.hb_blob_destroy(f.encoded);
        f.encoded = null;
        hb.hb_gpu_draw_glyph(f.encoder, f.font, glyph);
        var e: hb.hb_glyph_extents_t = undefined;
        const blob = hb.hb_gpu_draw_encode(f.encoder, &e) orelse return error.OutOfMemory;
        f.encoded = blob;
        var len: c_uint = 0;
        const data = hb.hb_blob_get_data(blob, &len);
        return .{
            .texels = if (len == 0) &.{} else @as([*]const [4]i16, @ptrCast(@alignCast(data)))[0 .. len / 8],
            // Its height is downwards.
            .box = .{ .left = e.x_bearing, .top = e.y_bearing, .right = e.x_bearing + e.width, .bottom = e.y_bearing + e.height },
        };
    }

    fn tag(comptime name: *const [4]u8) u32 {
        return std.mem.readInt(u32, name, .big);
    }
};

pub const Language = enum { wgsl, glsl };

/// Helpers for a fragment shader: `_hb_gpu_slug` says how much of a pixel a
/// glyph covers.
pub fn shader(language: Language) []const u8 {
    return std.mem.span(hb.hb_gpu_shader_source(hb.HB_GPU_SHADER_STAGE_FRAGMENT, switch (language) {
        .wgsl => hb.HB_GPU_SHADER_LANG_WGSL,
        .glsl => hb.HB_GPU_SHADER_LANG_GLSL,
    }));
}

comptime {
    // A page has no C library.
    if (@import("builtin").os.tag == .freestanding) _ = @import("libc.zig");
}

test "digits are as wide as each other" {
    const gpa = std.testing.allocator;
    var f: Face = try .init(inter);
    defer f.deinit();
    var out: std.ArrayList(Placed) = .empty;
    defer out.deinit(gpa);
    const one = try f.shape(gpa, "1", &out);
    try std.testing.expectEqual(one, try f.shape(gpa, "8", &out));
    try std.testing.expectEqual(4 * one, try f.shape(gpa, "1807", &out));
    try std.testing.expectEqual(6, out.items.len);
    try std.testing.expectEqual(3 * one, out.items[5].x);
}

test "an outline has the box of its glyph, and a space has none" {
    const gpa = std.testing.allocator;
    var f: Face = try .init(inter);
    defer f.deinit();
    var out: std.ArrayList(Placed) = .empty;
    defer out.deinit(gpa);
    _ = try f.shape(gpa, "H. ", &out);
    const h = try f.outline(out.items[0].glyph);
    try std.testing.expect(h.texels.len > 0);
    // H stands on the line, and is as high as capitals are.
    try std.testing.expectEqual(0, h.box.bottom);
    try std.testing.expect(h.box.top > @divTrunc(f.em * 2, 3) and h.box.top < f.ascender);
    const dot = try f.outline(out.items[1].glyph);
    try std.testing.expect(dot.box.top < @divTrunc(f.em, 5));
    try std.testing.expectEqual(0, (try f.outline(out.items[2].glyph)).texels.len);
}

test "what is no font is refused" {
    try std.testing.expectError(error.InvalidFont, Face.init("not a font"));
}
