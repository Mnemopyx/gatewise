// SPDX-License-Identifier: AGPL-3.0-or-later
//! 138: three address lines to one low output of eight, if all of three
//! enables allow it.

const sim = @import("sim");
const root = @import("root.zig");
const Sim = sim.Sim;
const Level = sim.Level;

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x138",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{"address or enable to Y"}, .build = build } },
};

/// SN74HC138, TI SCLS107G, 6.9 and 6.10. The longest from an enable is
/// 39, and is taken to be that from the address.
pub const hc = any.in("74HC138", &.{.{ .typ = 18, .max = 45 }});

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{ "A", "A0" }, .number = 1, .role = .in },
    .{ .id = 2, .names = &.{ "B", "A1" }, .number = 2, .role = .in },
    .{ .id = 3, .names = &.{ "C", "A2" }, .number = 3, .role = .in },
    .{ .id = 4, .names = &.{ "G2A", "E1" }, .number = 4, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 5, .names = &.{ "G2B", "E2" }, .number = 5, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 6, .names = &.{ "G1", "E3" }, .number = 6, .role = .in },
    .{ .id = 14, .names = &.{"Y7"}, .number = 7, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 15, .names = &.{"GND"}, .number = 8, .role = .gnd },
    .{ .id = 13, .names = &.{"Y6"}, .number = 9, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 12, .names = &.{"Y5"}, .number = 10, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 11, .names = &.{"Y4"}, .number = 11, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 10, .names = &.{"Y3"}, .number = 12, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 9, .names = &.{"Y2"}, .number = 13, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 8, .names = &.{"Y1"}, .number = 14, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 7, .names = &.{"Y0"}, .number = 15, .role = .out, .tags = .{ .active_low = true } },
    .{ .id = 16, .names = &.{"VCC"}, .number = 16, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const u32, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const node = try b.add(kind, .same(delays[0]));
    for (in, 0..) |*x, i| x.* = .{ node.in(@intCast(i)), null };
    for (out, 0..) |*x, i| x.* = node.out(@intCast(7 - i));
}

/// Inputs A, B, C, G2A, G2B, G1; outputs Y0 to Y7.
const kind: sim.Kind = .{
    .inputs = 6,
    .outputs = 8,
    .wake = .{ .rise = 0b111111, .fall = 0b111111, .hold = 0b100000, .hold_at = .low },
    .program = run,
};

/// The outputs, a bit each, whose number has that address bit.
const ones = [3]u8{ 0b10101010, 0b11001100, 0b11110000 };

fn run(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        // Those the address may mean; with all of it known, one.
        var may: u8 = 0xff;
        for (ones, 0..) |m, i| {
            const pin = @as(u32, 1) << @intCast(i);
            if (p.unknown & pin == 0) may &= if (p.high & pin != 0) m else ~m;
        }
        const enabled = p.level(5).both(p.level(3).not()).both(p.level(4).not());
        const chosen: Level = switch (enabled) {
            .low => .high,
            .high => if (p.unknown & 0b111 == 0) .low else .unknown,
            .unknown, .none => .unknown,
        };
        for (0..8) |i| s.drive(node, @intCast(i), if (may >> @intCast(i) & 1 == 1) chosen else .high);
    }
}
