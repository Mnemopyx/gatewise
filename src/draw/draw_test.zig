// SPDX-License-Identifier: AGPL-3.0-or-later
const std = @import("std");
const font = @import("font");
const draw = @import("root.zig");
const gpa = std.testing.allocator;

test "a glyph that is cut off keeps its place and its scale" {
    var face: font.Face = try .init(font.inter);
    defer face.deinit();
    var glyphs: draw.Glyphs = .{ .gpa = gpa, .face = &face };
    defer glyphs.deinit();
    var l: draw.List = .{ .gpa = gpa, .glyphs = &glyphs };
    defer l.deinit();
    const w = l.text(10, 50, 32, .hex(0xffffff), "H H");
    try std.testing.expectApproxEqAbs(w, l.width(32, "H H"), 1e-4);
    // The space has no ink, and the second H the outline of the first.
    try std.testing.expectEqual(2, l.items.items.len);
    const whole = l.items.items[0];
    try std.testing.expectEqual(whole.glyph, l.items.items[1].glyph);
    try std.testing.expectApproxEqAbs(51, whole.bottom, 1e-3);

    l.clip = .{ .left = whole.left + 5, .bottom = 40 };
    _ = l.text(10, 50, 32, .hex(0xffffff), "H");
    const cut = l.items.items[2];
    const em = (whole.u1 - whole.u0) / (whole.right - whole.left);
    try std.testing.expectApproxEqAbs(whole.u0 + 5 * em, cut.u0, 1e-2);
    try std.testing.expectApproxEqAbs(em, (cut.u1 - cut.u0) / (cut.right - cut.left), 1e-2);
    try std.testing.expectApproxEqAbs(-em, (cut.v1 - cut.v0) / (cut.bottom - cut.top), 1e-2);

    l.clip = .{ .right = 0 };
    l.rect(0, 0, 10, 10, .hex(0));
    try std.testing.expectEqual(3, l.items.items.len);
}
