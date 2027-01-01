// SPDX-License-Identifier: AGPL-3.0-or-later
//! 04 and 14: six inverters, those of the 14 with Schmitt inputs.

const sim = @import("sim");
const root = @import("root.zig");

/// In no logic family, both.
pub const plain: root.Type = .{
    .name = "74x04",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{"A to Y"}, .build = build } },
};

pub const schmitt = plain.with("74x14", &.{
    .{ .id = 1, .tags = .{ .schmitt = true } },
    .{ .id = 3, .tags = .{ .schmitt = true } },
    .{ .id = 5, .tags = .{ .schmitt = true } },
    .{ .id = 7, .tags = .{ .schmitt = true } },
    .{ .id = 9, .tags = .{ .schmitt = true } },
    .{ .id = 11, .tags = .{ .schmitt = true } },
});

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{"1A"}, .number = 1, .role = .in },
    .{ .id = 2, .names = &.{"1Y"}, .number = 2, .role = .out },
    .{ .id = 3, .names = &.{"2A"}, .number = 3, .role = .in },
    .{ .id = 4, .names = &.{"2Y"}, .number = 4, .role = .out },
    .{ .id = 5, .names = &.{"3A"}, .number = 5, .role = .in },
    .{ .id = 6, .names = &.{"3Y"}, .number = 6, .role = .out },
    .{ .id = 13, .names = &.{"GND"}, .number = 7, .role = .gnd },
    .{ .id = 8, .names = &.{"4Y"}, .number = 8, .role = .out },
    .{ .id = 7, .names = &.{"4A"}, .number = 9, .role = .in },
    .{ .id = 10, .names = &.{"5Y"}, .number = 10, .role = .out },
    .{ .id = 9, .names = &.{"5A"}, .number = 11, .role = .in },
    .{ .id = 12, .names = &.{"6Y"}, .number = 12, .role = .out },
    .{ .id = 11, .names = &.{"6A"}, .number = 13, .role = .in },
    .{ .id = 14, .names = &.{"VCC"}, .number = 14, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const u32, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    for (in, out) |*x, *y| {
        const node = try b.add(sim.kinds.inverter, .same(delays[0]));
        x.* = .{ node.in(0), null };
        y.* = node.out(0);
    }
}
