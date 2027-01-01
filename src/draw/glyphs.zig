// SPDX-License-Identifier: AGPL-3.0-or-later
//! The outlines of the glyphs seen so far, one after another as the GPU
//! reads them. It only grows, so that the GPU needs just what is new.

const std = @import("std");
const font = @import("font");
const Allocator = std.mem.Allocator;
const solid = @import("root.zig").Item.solid;

pub const Glyphs = struct {
    gpa: Allocator,
    face: *font.Face,
    texels: std.ArrayList([4]i32) = .empty,
    known: std.AutoHashMapUnmanaged(u32, Entry) = .empty,
    placed: std.ArrayList(font.Placed) = .empty,

    pub const Entry = struct {
        /// Index in `texels`; `solid` where it has no ink.
        at: u32,
        box: font.Box,
    };

    pub const Run = struct { placed: []const font.Placed, width: i32 };

    pub fn deinit(g: *Glyphs) void {
        g.texels.deinit(g.gpa);
        g.known.deinit(g.gpa);
        g.placed.deinit(g.gpa);
    }

    /// Until the next one.
    pub fn shape(g: *Glyphs, text: []const u8) Allocator.Error!Run {
        g.placed.clearRetainingCapacity();
        const width = try g.face.shape(g.gpa, text, &g.placed);
        return .{ .placed = g.placed.items, .width = width };
    }

    pub fn entry(g: *Glyphs, glyph: u32) Allocator.Error!Entry {
        if (g.known.get(glyph)) |e| return e;
        const o = try g.face.outline(glyph);
        const e: Entry = .{ .at = if (o.texels.len == 0) solid else @intCast(g.texels.items.len), .box = o.box };
        try g.known.ensureUnusedCapacity(g.gpa, 1);
        try g.texels.ensureUnusedCapacity(g.gpa, o.texels.len);
        for (o.texels) |t| g.texels.appendAssumeCapacity(.{ t[0], t[1], t[2], t[3] });
        g.known.putAssumeCapacity(glyph, e);
        return e;
    }
};
