// SPDX-License-Identifier: AGPL-3.0-or-later
//! Parts that have no function of their own: what there is to them is in
//! their pins.

const root = @import("root.zig");

/// A jumper that is in place, or a wire link.
pub const link: root.Type = .{ .name = "link", .pins = &link_pins, .body = .passive };

/// A shunt in a 16-pin DIP: each A to the B across from it.
pub const shunt: root.Type = .{ .name = "shunt8", .pins = &shunt_pins, .body = .passive };

/// Holds its net at the level it had last, when nothing drives it.
pub const keeper: root.Type = .{ .name = "keeper", .pins = &.{
    .{ .id = 1, .names = &.{"A"}, .number = 1, .role = .passive, .pull = .hold },
}, .body = .passive };

const link_pins = [_]root.Pin{
    .{ .id = 1, .names = &.{"A"}, .number = 1, .role = .passive, .conductor = 1 },
    .{ .id = 2, .names = &.{"B"}, .number = 2, .role = .passive, .conductor = 1 },
};

const shunt_pins = blk: {
    var pins: [16]root.Pin = undefined;
    for (0..8) |i| {
        const digit = [1]u8{'1' + i};
        pins[i] = .{ .id = i + 1, .names = &.{"A" ++ digit}, .number = i + 1, .role = .passive, .conductor = i + 1 };
        pins[15 - i] = .{ .id = i + 9, .names = &.{"B" ++ digit}, .number = 16 - i, .role = .passive, .conductor = i + 1 };
    }
    break :blk pins;
};
