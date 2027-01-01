// SPDX-License-Identifier: AGPL-3.0-or-later
//! 374: the register of the 574, with each input next to its output.

const sim = @import("sim");
const root = @import("root.zig");
const register = @import("register_574.zig");

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x374",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = register.any.body.chip.ways, .enable = register.any.body.chip.enable, .build = build } },
};

/// SN74LS374, TI SDLS165B, with 45 pF, and 5 pF to let go.
pub const ls = any.in("74LS374", &.{ .of(15, 28, 19, 28), .of(20, 26, 21, 28), .of(15, 28, 12, 20) }).loading(.{ .low = 0.4 });

const three_state: root.Pin.Tags = .{ .three_state = true };

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{ "OE", "OC" }, .number = 1, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 11, .names = &.{ "1Q", "Q0" }, .number = 2, .role = .out, .tags = three_state },
    .{ .id = 2, .names = &.{ "1D", "D0" }, .number = 3, .role = .in },
    .{ .id = 3, .names = &.{ "2D", "D1" }, .number = 4, .role = .in },
    .{ .id = 12, .names = &.{ "2Q", "Q1" }, .number = 5, .role = .out, .tags = three_state },
    .{ .id = 13, .names = &.{ "3Q", "Q2" }, .number = 6, .role = .out, .tags = three_state },
    .{ .id = 4, .names = &.{ "3D", "D2" }, .number = 7, .role = .in },
    .{ .id = 5, .names = &.{ "4D", "D3" }, .number = 8, .role = .in },
    .{ .id = 14, .names = &.{ "4Q", "Q3" }, .number = 9, .role = .out, .tags = three_state },
    .{ .id = 19, .names = &.{"GND"}, .number = 10, .role = .gnd },
    .{ .id = 10, .names = &.{ "CLK", "CP" }, .number = 11, .role = .in, .tags = .{ .clock = true } },
    .{ .id = 15, .names = &.{ "5Q", "Q4" }, .number = 12, .role = .out, .tags = three_state },
    .{ .id = 6, .names = &.{ "5D", "D4" }, .number = 13, .role = .in },
    .{ .id = 7, .names = &.{ "6D", "D5" }, .number = 14, .role = .in },
    .{ .id = 16, .names = &.{ "6Q", "Q5" }, .number = 15, .role = .out, .tags = three_state },
    .{ .id = 17, .names = &.{ "7Q", "Q6" }, .number = 16, .role = .out, .tags = three_state },
    .{ .id = 8, .names = &.{ "7D", "D6" }, .number = 17, .role = .in },
    .{ .id = 9, .names = &.{ "8D", "D7" }, .number = 18, .role = .in },
    .{ .id = 18, .names = &.{ "8Q", "Q7" }, .number = 19, .role = .out, .tags = three_state },
    .{ .id = 20, .names = &.{"VCC"}, .number = 20, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const node = try register.add(b, delays);
    const order = [_]u32{ register.oe, 0, 1, 2, 3, register.clk, 4, 5, 6, 7 };
    for (in, order) |*x, i| x.* = .{ node.in(i), null };
    for (out, 0..) |*x, i| x.* = node.out(@intCast(i));
}
