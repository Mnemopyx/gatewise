// SPDX-License-Identifier: AGPL-3.0-or-later
//! Single logical gates, latches and flip-flops.

const std = @import("std");
const sim = @import("sim");
const kinds = sim.kinds;

const Type = @import("root.zig").Type;
const Pin = @import("root.zig").Pin;

/// Of all gates that differ only in what they do and how many inputs they
/// have: one definition, of which each has the first few. So a part may be
/// changed from one to another and keep its nets.
const shared = [_]Pin{
    .{ .id = 1, .names = &.{"Y"}, .role = .out },
    .{ .id = 2, .names = &.{"A"}, .role = .in },
    .{ .id = 3, .names = &.{"B"}, .role = .in },
    .{ .id = 4, .names = &.{"C"}, .role = .in },
    .{ .id = 5, .names = &.{"D"}, .role = .in },
    .{ .id = 6, .names = &.{"E"}, .role = .in },
    .{ .id = 7, .names = &.{"F"}, .role = .in },
    .{ .id = 8, .names = &.{"G"}, .role = .in },
    .{ .id = 9, .names = &.{"H"}, .role = .in },
};

/// The inputs of each stand in the order of its kind's.
pub const all: []const Type = &([_]Type{
    .{ .name = "inverter", .pins = shared[0..2], .body = .{ .gate = kinds.inverter } },
    .{ .name = "buffer", .pins = shared[0..2], .body = .{ .gate = kinds.buffer } },
    .{ .name = "tristate", .pins = &.{
        .{ .id = 1, .names = &.{"Y"}, .role = .out, .tags = .{ .three_state = true } },
        .{ .id = 2, .names = &.{"A"}, .role = .in },
        .{ .id = 3, .names = &.{"EN"}, .role = .in },
    }, .body = .{ .gate = kinds.tristate } },
    // A pull that is switched: as weak as a resistor, to the level of A.
    .{ .name = "pull", .pins = &.{
        .{ .id = 1, .names = &.{"Y"}, .role = .out, .weak = true, .tags = .{ .three_state = true } },
        .{ .id = 2, .names = &.{"A"}, .role = .in },
        .{ .id = 3, .names = &.{"EN"}, .role = .in },
    }, .body = .{ .gate = kinds.tristate } },
    .{ .name = "latch", .pins = &.{
        .{ .id = 1, .names = &.{"Q"}, .role = .out },
        .{ .id = 2, .names = &.{"D"}, .role = .in },
        .{ .id = 3, .names = &.{"G"}, .role = .in },
    }, .body = .{ .gate = kinds.latch } },
    .{ .name = "flipflop", .pins = &.{
        .{ .id = 1, .names = &.{"Q"}, .role = .out },
        .{ .id = 2, .names = &.{"D"}, .role = .in },
        .{ .id = 3, .names = &.{"CP"}, .role = .in, .tags = .{ .clock = true } },
    }, .body = .{ .gate = kinds.flip_flop } },
} ++ with_inputs);

/// and2 to and8, and so on.
const with_inputs = blk: {
    const ops = std.enums.values(kinds.Op);
    const most = shared.len - 1;
    var list: [ops.len * (most - 1)]Type = undefined;
    var i: usize = 0;
    for (ops) |op| for (2..most + 1) |n| {
        list[i] = .{ .name = @tagName(op) ++ .{'0' + @as(u8, n)}, .pins = shared[0 .. n + 1], .body = .{ .gate = kinds.gate(op, n) } };
        i += 1;
    };
    break :blk list;
};
