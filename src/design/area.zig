// SPDX-License-Identifier: AGPL-3.0-or-later
//! Places on the grid of a sheet.

const std = @import("std");

/// With its edges: two that only touch do meet.
pub const Area = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,

    pub fn meets(a: Area, b: Area) bool {
        return a.left <= b.right and b.left <= a.right and a.top <= b.bottom and b.top <= a.bottom;
    }
};

test "areas that touch meet" {
    const a: Area = .{ .left = 0, .top = 0, .right = 4, .bottom = 4 };
    try std.testing.expect(a.meets(.{ .left = 4, .top = 4, .right = 9, .bottom = 9 }));
    try std.testing.expect(!a.meets(.{ .left = 5, .top = 0, .right = 9, .bottom = 4 }));
    try std.testing.expect(!a.meets(.{ .left = 0, .top = -3, .right = 4, .bottom = -1 }));
}
