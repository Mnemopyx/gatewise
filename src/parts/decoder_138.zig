// SPDX-License-Identifier: AGPL-3.0-or-later
//! 138: three address lines to one low output of eight, if all of three
//! enables allow it.

const std = @import("std");
const sim = @import("sim");
const root = @import("root.zig");
const Sim = sim.Sim;
const Level = sim.Level;

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x138",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{ "address to Y", "enable to Y" }, .build = build } },
};

/// SN74HC138, TI SCLS107G, 6.9 and 6.10.
pub const hc = any.in("74HC138", &.{ .same(18, 45), .same(18, 39) });

/// SN74LS138, TI SDLS014, with 15 pF. Inside, a line goes through two or three
/// gates, by the output and the pin; these are the times of three.
pub const ls = any.in("74LS138", &.{ .of(21, 27, 20, 39), .of(14, 26, 13, 38) })
    .loading(.{ .low = 0.4, .others = &.{.{ .ids = &.{ 1, 2, 3 }, .low = 0.2 }} });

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

fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const address, const enable = .{ delays[0], delays[1] };
    if (std.meta.eql(address, enable)) {
        const node = try b.add(whole, address);
        for (in, 0..) |*x, i| x.* = .{ node.in(@intCast(i)), null };
        for (out, 0..) |*x, i| x.* = node.out(@intCast(7 - i));
        return;
    }
    // The address is longer on its way, and meets the enables inside. A
    // line that is chosen goes low.
    const lines = try b.add(decoder, .{ .rise = @max(address.fall -| enable.fall, 1), .fall = @max(address.rise -| enable.rise, 1) });
    const node = try b.add(gated, enable);
    for (in, 0..) |*x, i| x.* = .{ if (i < 3) lines.in(@intCast(i)) else node.in(@intCast(8 + i - 3)), null };
    for (0..8) |i| try b.connect(lines.out(@intCast(i)), node.in(@intCast(i)), 0);
    for (out, 0..) |*x, i| x.* = node.out(@intCast(7 - i));
}

/// Inputs A, B, C, G2A, G2B, G1; outputs Y0 to Y7.
const whole: sim.Kind = .{
    .inputs = 6,
    .outputs = 8,
    .wake = .{ .rise = 0b111111, .fall = 0b111111, .hold = 0b100000, .hold_at = .low },
    .program = runWhole,
};

/// Inputs A, B, C; outputs high for the line they say.
const decoder: sim.Kind = .{
    .inputs = 3,
    .outputs = 8,
    .wake = .{ .rise = 0b111, .fall = 0b111 },
    .program = runDecoder,
};

/// Inputs the eight of `decoder`, G2A, G2B, G1; outputs Y0 to Y7.
const gated: sim.Kind = .{
    .inputs = 11,
    .outputs = 8,
    .wake = .{ .rise = 0x7ff, .fall = 0x7ff, .hold = 1 << 10, .hold_at = .low },
    .program = runGated,
};

/// The lines, a bit each, whose number has that address bit.
const ones = [3]u8{ 0b10101010, 0b11001100, 0b11110000 };

/// Those the address may mean; with all of it known, one.
inline fn linesOf(p: sim.Pins) struct { may: u8, chosen: Level } {
    var may: u8 = 0xff;
    for (ones, 0..) |m, i| {
        const pin = @as(u32, 1) << @intCast(i);
        if (p.unknown & pin == 0) may &= if (p.high & pin != 0) m else ~m;
    }
    return .{ .may = may, .chosen = if (p.unknown & 0b111 == 0) .high else .unknown };
}

inline fn enabled(p: sim.Pins, comptime first: u5) Level {
    return p.level(first + 2).both(p.level(first).not()).both(p.level(first + 1).not());
}

fn runWhole(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        const lines = linesOf(p);
        const chosen = lines.chosen.both(enabled(p, 3)).not();
        for (0..8) |i| s.drive(node, @intCast(i), if (lines.may >> @intCast(i) & 1 == 1) chosen else .high);
    }
}

fn runDecoder(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const lines = linesOf(s.sample(node));
        for (0..8) |i| s.drive(node, @intCast(i), if (lines.may >> @intCast(i) & 1 == 1) lines.chosen else .low);
    }
}

fn runGated(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        const on = enabled(p, 8);
        inline for (0..8) |i| s.drive(node, i, p.level(i).both(on).not());
    }
}
